import BackstageGoogle
import SwiftData
import SwiftUI

// The entry point, and the ONE file the pure test target cannot compile in,
// because it carries @main. Everything the tests need lives elsewhere so that
// the pure suite is not dragged behind the entry point (project.yml).
//
// Ovation is single window ON PURPOSE (PRD 41b). A flag on shared application
// state is presented once per SURFACE bound to it, so a second window would put
// up a second copy of every launch notice and dismissing one would leave the
// other standing (L238). The menu bar item and any URL handler bring THIS window
// forward rather than opening another.
@main
struct OvationApp: App {
    @NSApplicationDelegateAdaptor private var quitting: QuittingOvation
    @State private var store: ProblemsStore
    @State private var presenter: LaunchPresenter
    /// ovation#162. The control behind the staleness notice. It is held here
    /// because it must be the SAME object the whole time the app is open: a fresh
    /// one per press could not know that a run is already going, and two exports
    /// over one folder write the same three files over each other.
    @State private var exportCommand: YearEndExportCommand
    /// ovation#461. The control that turns what Downbeat has queued into drafts,
    /// which is the shortcut ovation#32's drain replaces.
    @State private var draftCommand: BookingDraftCommand
    /// ovation#655. The launch day, ONE object read by the draft command and
    /// written by Settings, so confirming it there opens the menu entry at once.
    @State private var launchCutoff: LaunchCutoffSetting
    /// The store the launch sequence opened, handed on rather than opened again:
    /// two containers over one file are two writers (ovation#84).
    @State private var opened: ModelContainer?
    /// ovation#40, PRD 44a. The roster pass and the rail around it. Both nil
    /// where no store was opened, and where the client list could not be read,
    /// which raises its own problem. A disposable launch opens no store until a
    /// hosted test asks for one kept in memory (ovation#604), and then has both.
    @State private var roster: RosterPresenter?
    @State private var shell: ShellPresenter?
    /// The invoice list, which is the screen the window opens on (ovation#49),
    /// and the thing that keeps it true (ovation#451).
    ///
    /// IT IS THE SOURCE THAT IS HELD, not the two figures it derives. Those used
    /// to be two pieces of state here, built once inside the launch and never
    /// rebuilt, so the list, the card's counts and the rail's held money figure
    /// were a photograph of the store taken at launch (L14). The source re-reads
    /// on every write to the store, and holding it rather than its output is what
    /// makes that reach the window.
    @State private var invoiceList: InvoiceListSource?
    /// ovation#185, PRD 14h. The pass that puts a client's held money on their one
    /// open invoice, run when the store opens and after every write to it. Held
    /// for the life of the window, because the listening lives as long as it does.
    @State private var heldMoneyPass: HeldMoneyPass?
    @State private var sentMatch = SentMatchPasses(SentMatchProbePass(defaults: .standard))
    @State private var sentFolderCheck: SentFolderCheck?
    @State private var unconfirmedSends: UnconfirmedSends?
    #if DEBUG
    /// ovation#318 B5. Which review sheet sample is on screen, in the Debug build
    /// only. Real invoices reach the sheet with ovation#42.
    @State private var samples = ReviewSamplesCommand()
    #endif
    /// ovation#457. What the Edit menu may offer about the invoice on screen.
    /// The shell publishes into it and the menu below reads it.
    ///
    /// OUTSIDE THE DEBUG BLOCK, which is where it first landed: the Edit menu
    /// ships, so a declaration only the Debug build has compiles on this Mac and
    /// fails the Release build. `scripts/build-products.sh` builds both for
    /// exactly this reason.
    @State private var edits = InvoiceEditCommand()
    /// ovation#914. File > New invoice. The menu below presses it and the shell
    /// opens the draft it makes.
    @State private var newInvoice = NewInvoiceCommand()
    /// ovation#246. What the window shows while the launch runs behind it.
    @State private var progress = LaunchProgress(now: Date.init)
    /// Whether the second copy check said this one may run, carried from init so
    /// the launch can read it once the window exists.
    @State private var secondInstance: SecondInstance.Verdict = .theOnlyCopy
    /// IT RUNS EXACTLY ONCE. A re-entered launch would open a second container
    /// over one file, which is two writers (ovation#84).
    @State private var hasLaunched = false
    /// ovation#231. The Backups pane's own state, built here because the window
    /// that shows it is a Scene rather than a view with a lifetime.
    @State private var backupSettings: BackupSettingsPresenter

    init() {
        // A disposable launch gets a journal that writes nowhere, so nothing a
        // test or a throwaway run reports can reach Dan's real history
        // (plan 1.9). The refusal lives where the path is resolved, so this is
        // the only decision made here.
        let journal: ProblemsJournal = FileProblemsJournal.liveURL()
            .map { FileProblemsJournal(url: $0) } ?? InMemoryProblemsJournal()

        let store = ProblemsStore(journal: journal)
        store.load(now: Date())

        // A SECOND RUNNING COPY STANDS ASIDE, BEFORE ANYTHING IS OPENED
        // (ovation#84, plan 1.3, PRD 5.37). Two copies over one store are two
        // writers of Dan's invoices, and the serialized writers that make the
        // rules enforceable serialize within ONE process: nothing in them can
        // see a second one, so an invoice number issued twice is reachable only
        // this way.
        //
        // It is checked HERE, before the launch sequence, because that sequence
        // writes: it checkpoints, backs up and opens. Standing aside afterwards
        // would be standing aside after doing the dangerous part.
        //
        // The refusal reaches Dan through the one launch presenter below, never
        // as an independent alert (L242).
        let ownExecutable = Bundle.main.executableURL?.resolvingSymlinksInPath().path
        let secondInstance = ownExecutable.map {
            SecondInstance.check(executablePath: $0, runningPIDs: SecondInstance.pidsRunning)
        } ?? .theOnlyCopy

        if let sentence = SecondInstance.sentence(for: secondInstance),
           case .standingAsideFor(let pid, _) = secondInstance {
            _ = store.raise(kind: .secondRunningCopy, subject: String(pid),
                            sentence: sentence, now: Date(), ifOpenAndRead: .showAgain)
        }

        // THE LAUNCH SEQUENCE RUNS HERE, BEFORE THE PRESENTER REFRESHES, so a
        // refusal it raises is in the store by the time the first screen asks
        // what is wrong. Identify, checkpoint, back up, then open (plan 1.2).
        //
        // A disposable launch does none of it. `StoreLocation.liveStoreURL`
        // refuses under one, so there is nothing to identify and nothing to back
        // up, and running the sequence against a fabricated path would raise
        // problems about a store nobody has (plan 1.9, the isolation floor).
        // The container the sequence opens, caught on its way past so the export
        // command can read the store Dan is actually looking at (ovation#162).
        let openedStore = OpenedStore()

        let presenter = LaunchPresenter(store: store)
        presenter.refresh()

        _store = State(initialValue: store)
        _presenter = State(initialValue: presenter)
        // NOTHING IS OPEN YET, and that is the change ovation#246 made. The
        // launch sequence used to run HERE, before any window existed, so a slow
        // backup and a failure to start looked identical and there was no surface
        // to tell them apart. It now runs from a task once the window is up, in
        // the same order, and these are filled in when it finishes.
        _opened = State(initialValue: nil)
        _roster = State(initialValue: nil)
        _shell = State(initialValue: nil)
        _secondInstance = State(initialValue: secondInstance)
        // The Backups pane, built with the live setting and the real data
        // directory, so the folder it refuses is the one it would damage.
        let dataDirectory = StoreLocation.liveStoreURL()?.deletingLastPathComponent()
            ?? StoreLocation.appSupport
        _backupSettings = State(initialValue: BackupSettingsPresenter(
            setting: BackupFolderSetting(
                defaults: .standard,
                isDisposableLaunch: { AppEnvironment.isDisposableLaunch() }),
            dataDirectory: dataDirectory,
            problems: store,
            now: Date.init,
            askForAFolder: { SettingsFolderPanel.ask() }))
        // THE COMMAND IS BUILT EVEN WHEN THERE IS NOWHERE TO WRITE, and answers
        // why rather than being absent. A menu item that vanishes on a throwaway
        // launch teaches nothing; one that is there and says what is missing is
        // the difference between a dead control and a refusal (L109).
        _exportCommand = State(initialValue: YearEndExportCommand.forThisLaunch())
        let launchCutoff = LaunchCutoffSetting(defaults: .standard)
        _launchCutoff = State(initialValue: launchCutoff)
        _draftCommand = State(initialValue: BookingDraftCommand.forThisLaunch(launchCutoff: launchCutoff))
    }


    /// THE LAUNCH, RUN ONCE THE WINDOW EXISTS (ovation#246).
    ///
    /// The ORDER is unchanged and is still the requirement: identify,
    /// checkpoint, prepare, back up, check the backups, then open. What changed
    /// is only WHEN it starts: before, it ran inside `init`, so nothing was on
    /// screen while it worked and a slow backup was indistinguishable from an app
    /// that would not start. Dan's standing rule wants started, still alive and
    /// failed to be three different things, and none of them can be shown from a
    /// place with no window.
    ///
    /// IT RUNS EXACTLY ONCE. `.task` is tied to the view's lifetime and a
    /// re-entered launch would open a second container over one file, which is
    /// two writers (ovation#84).
    @MainActor
    private func startLaunch() async {
        guard !hasLaunched else { return }
        hasLaunched = true

        let store = self.store
        let secondInstance = self.secondInstance
        let openedStore = OpenedStore()
        if secondInstance.mayRun, let storeURL = StoreLocation.liveStoreURL() {
            var sequence = StoreLaunchSequence(
                storeURL: storeURL,
                problems: store,
                checkpoint: { StoreCheckpoint.run(storeURL: $0) },
                // ovation#222. The directories BackupPlan requires, made before
                // the backup that refuses without them. Measured on this Mac:
                // the real data directory had no `documents` at all, and nothing
                // in the app created one until a receipt is filed (ovation#78).
                prepareDataDirectory: { try DataDirectory.prepare(storeURL.deletingLastPathComponent()) },
                takeBackup: { now, demand in
                    // ovation#225 and ovation#228. The folder Dan chose, and one
                    // backup a day taken from it.
                    //
                    // The Debug build is given no folder at all, decided in
                    // `BackupFolderSetting.folderToBackUpInto` where both branches
                    // are testable (ovation#228).
                    //
                    // OFF THE MAIN ACTOR (ovation#246). Copying and hashing
                    // everything Ovation holds is the slowest thing a launch
                    // does. The folder Dan chose is on this Mac's own disk and the
                    // Synology uploads it afterwards, outside the backup, but a
                    // folder on another volume would be a real copy rather than a
                    // clone (L522). Run on the main actor
                    // it would leave the window up and frozen, which is a
                    // different defect from the one showing a window fixed.
                    //
                    // NOTHING CROSSES THE BOUNDARY but a URL and a Date: the
                    // service is built INSIDE the task, so no non-Sendable value
                    // has to travel.
                    //
                    // THROUGH BlockingWork, NOT Task.detached. The cooperative
                    // pool is about one thread per core and does not grow, so
                    // work that BLOCKS a thread never gives it back and enough of
                    // them starve every other await (L241). Copying and hashing a
                    // whole data directory is exactly that shape.
                    // `check-forbidden-constructs.sh` refuses the wrong one, and
                    // it caught this in the writing.
                    //
                    // THROUGH LaunchBackupOutcome.run, which is BlockingWork with
                    // the backup's own error carried out intact (ovation#505).
                    // Through BlockingWork alone, the throw below arrived as text
                    // and was read as a write failure.
                    //
                    // FOR AS LONG AS WHAT IT COPIES CALLS FOR (ovation#507). The
                    // data folder is measured first and the wait sized from it,
                    // rather than inheriting a deadline chosen for keychain reads.
                    @Sendable func service() throws -> BackupService {
                        // WHY THERE IS NO FOLDER IS THROWN AS THE REASON. Saying
                        // so through the Problems store is honest, where a silent
                        // no-op would leave the sequence reporting a backup it
                        // never took (L98). "Nothing chosen" is its own error
                        // (ovation#262), and so is "this build never backs up"
                        // (ovation#505), because on a launch about to upgrade the
                        // store the first refuses and the second does not.
                        let folder = try BackupFolderSetting.liveBackupDestination.get()
                        return BackupService(
                            dataDirectory: storeURL.deletingLastPathComponent(),
                            backupsDirectory: folder,
                            dailyKeep: BackupService.defaultDailyKeep,
                            referencedDocuments: { try StoreDocumentReferences.readCopy(ofStoreAt: $0) })
                    }
                    //
                    // AND EVERY RUN LEAVES A LINE saying how big it was, how long
                    // it took and the deadline it was given (ovation#557), so the
                    // allowances can be re-judged from these launches.
                    return try await LaunchBackupOutcome.run(
                        at: now,
                        measuring: { try service().sizeOfWhatIsBackedUp() },
                        recording: { LaunchBackupLog.record($0) }
                    ) {
                        try service().attemptBackup(demand, now: now)
                    }
                },
                // ovation#230. Whether the archives have kept up with the store,
                // read from the folder Dan chose. A build that never backs up has
                // nothing to judge, and neither does a launch with no folder, so
                // both answer `current` rather than raising a notice about a
                // feature that is not on.
                backupCurrency: { now in
                    guard let folder = BackupFolderSetting.liveBackupsDirectory else {
                        return .current
                    }
                    let service = BackupService(
                        dataDirectory: storeURL.deletingLastPathComponent(),
                        backupsDirectory: folder,
                        dailyKeep: BackupService.defaultDailyKeep,
                        referencedDocuments: { try StoreDocumentReferences.readCopy(ofStoreAt: $0) })
                    return BackupService.currency(
                        newestArchive: try? service.newestArchiveCreatedAt(),
                        dataChanged: BackupService.dataChangedAt(storeURL: storeURL),
                        now: now)
                },
                // ovation#233. One older archive, checked again, so bit rot in a
                // months old archive is found rather than assumed. A build with no
                // folder has nothing to check.
                reverifyAnArchive: { now in
                    // OFF THE MAIN ACTOR, for the same reason as the backup
                    // above: re-verifying reads and hashes every file in an
                    // archive, which is the same cost over the same network
                    // volume (ovation#246).
                    //
                    // FOR AS LONG AS THE DATA FOLDER'S SIZE CALLS FOR (ovation#507),
                    // like the backup: an archive is a copy of it.
                    await LaunchBackupOutcome.reverify(
                        measuring: {
                            try OvationApp.archiveService(storeURL)?.sizeOfWhatIsBackedUp()
                                ?? BackupSize(files: 0, bytes: 0)
                        }
                    ) {
                        guard let service = OvationApp.archiveService(storeURL) else {
                            return BackupService.Reverification.nothingToCheck
                        }
                        return (try? service.reverifyOneArchive(now: now)) ?? .nothingToCheck
                    }
                },
                // ovation#613. Each archive an open problem is about, checked again
                // by name, off the main actor and sized like the re-check above.
                recheckArchives: { now, names in
                    await LaunchBackupOutcome.recheck(
                        names, now: now,
                        measuring: {
                            try OvationApp.archiveService(storeURL)?.sizeOfWhatIsBackedUp()
                                ?? BackupSize(files: 0, bytes: 0)
                        }
                    ) { name in
                        guard let service = OvationApp.archiveService(storeURL) else {
                            return BackupService.Reverification.nothingToCheck
                        }
                        return service.reverify(archiveNamed: name)
                    }
                },
                openContainer: { try OvationSchema.container(at: $0) },
                identify: {
                    StoreSchemaGuard.inspect(
                        storeURL: $0,
                        ownEntityTables: StoreSchemaGuard.entityTableNames(
                            for: OvationSchema.schema),
                        runningVersion: OvationSchema.versionedSchema.versionIdentifier)
                },
                // ovation#107. PRD 5.4's starting service types, into a store
                // that holds none. It runs here rather than anywhere a screen
                // could reach, because it must happen exactly once on an empty
                // store and never again: a rename Dan makes from inside an
                // invoice must not be undone by the next launch.
                seed: { try ServiceTypeSeed.seedIfEmpty($0) },
                // ovation#116. Written after the open that established it, so the
                // next launch can refuse a downgrade before opening anything.
                recordVersion: {
                    try StoreVersionMarker.write(
                        OvationSchema.versionedSchema.versionIdentifier, besideStoreAt: $0)
                },
                // ovation#64. What is true about the year end export, derived at
                // every launch from the durable run record rather than stored as
                // a conclusion (L175). Both notices reach Dan through the same
                // presenter as everything else (L242).
                //
                // A RUN RECORD THAT EXISTS AND CANNOT BE READ IS ITS OWN PROBLEM,
                // never an empty history: an unreadable log would otherwise raise
                // staleness, which is a true sentence for the wrong reason and
                // sends Dan to run an export rather than to look at a damaged
                // file (L11, L215).
                exportNotices: { container, now in
                    guard let url = ExportRunLog.liveExportRunRecord() else { return [] }
                    let log = ExportRunLog(url: url)
                    let loaded: (runs: [ExportRun], skipped: Int)
                    do {
                        loaded = try log.load()
                    } catch {
                        _ = store.raise(
                            kind: .exportRunRecordUnreadable, subject: url.lastPathComponent,
                            sentence: "Ovation could not read its record of past exports at "
                                + "\(url.path): \(error.localizedDescription). Until it can, it "
                                + "cannot tell you when an export was last run.",
                            now: now, ifOpenAndRead: .showAgain)
                        return []
                    }
                    if loaded.skipped > 0 {
                        _ = store.raise(
                            kind: .exportRunRecordDamaged, subject: url.lastPathComponent,
                            sentence: "\(loaded.skipped) line(s) of Ovation's record of past "
                                + "exports could not be read. The runs they describe are lost "
                                + "from that history, and a staleness notice may name an older "
                                + "run than the one that actually happened.",
                            now: now, ifOpenAndRead: .showAgain)
                    }
                    return ExportRunLog.notices(
                        from: loaded.runs, now: now,
                        storeHasEverHeldSomethingToExport:
                            ExportRunLog.storeHasSomethingToExport(container))
                },
                // ovation#208. Downbeat's client roster, brought across and kept
                // in step. Nothing in Ovation created a client before this, so
                // the roster screen was correct and drew nothing.
                //
                // THE PATH IS PASSED IN RATHER THAN DEFAULTED, which is Downbeat's
                // own rule about this same file (downbeat#133): whether a launch
                // may read it is a decision made here, once, and not something a
                // convenient default makes for every caller.
                //
                // A READ OR A SAVE THAT FAILS IS A NOTICE, never a silent empty
                // roster. An import that returned nothing because it could not
                // read anything would be indistinguishable from one that ran and
                // found nothing to do, which is the outcome that happens on almost
                // every launch (L98).
                importClients: { container in
                    let support = FileManager.default.urls(
                        for: .applicationSupportDirectory, in: .userDomainMask)[0]
                    return ClientImportRunner.importAtLaunch(
                        into: container,
                        file: ClientImportRunner.productionURL(applicationSupportDirectory: support),
                        contentsOf: { try Data(contentsOf: $0) })
                }
            )
            sequence.onOpened = { openedStore.container = $0 }
            sequence.onStep = { [progress] step in progress.stepStarted(step) }
            progress.finished(await sequence.run(now: Date()))
        } else {
            // ovation#604. A disposable launch opens a store in memory when a
            // hosted test asks, so the real window can reach the shell.
            let waited = await DisposableLaunchStore.openWhenAsked()
            if waited.launchIsStillToRun {
                // Let go while it waited, having opened nothing: the next .task
                // runs the launch rather than finding it already run.
                hasLaunched = false
                return
            }
            if let opening = waited.opening {
                openedStore.container = opening.container
                progress.finished(opening.outcome)
            }
        }

        // ovation#40. The roster is read BEFORE the presenter refreshes, so that
        // a client list it could not read is already in the store by the time
        // the first screen asks what is wrong. Same ordering, and the same
        // reason, as the launch sequence above.
        //
        // THE ROSTER ONLY READS, each time through a context made for that read,
        // and never writes through one (ovation#481). Its answers are recorded by
        // `ClientTaxStatusWriter`, the actor the invoice screen records the same
        // fact with, so there is one writer for a client's tax status rather than
        // two (ovation#84's two writers over one file, closed from the other side).
        var rosterPair: (roster: RosterPresenter, shell: ShellPresenter)?
        var list: InvoiceListSource?
        var placing: HeldMoneyPass?
        var checking: SentFolderCheck?
        var unconfirmed: UnconfirmedSends?
        if let container = openedStore.container {
            // ovation#362. Before any screen has the store, so no review is open yet.
            await AbandonedReviewNumbers.giveBack(over: container, problems: store, now: Date())
            // ovation#952. Before any screen has the store and before held money is
            // placed: a correction Gmail accepted is put on its invoice first.
            await AcceptedCorrections.apply(over: container, problems: store, now: Date())
            // ovation#914. Before any screen has the store, for the same reason: a
            // draft from scratch a quit left with no client and nothing on it is open
            // on no screen.
            await BlankDraftsLeftAtQuit.discard(over: container, problems: store, now: Date())
            // ovation#1119. A launch that may touch nothing real has no documents
            // folder, and so nothing kept to look for.
            if let documentsRoot = DocumentStore.liveRoot() {
                await MissingSentPDFs.check(over: container, documentsRoot: documentsRoot, problems: store,
                                            now: Date())
                // ovation#1124. Before any screen has the store, so no send is
                // between keeping a PDF and saving the record naming it.
                await UnusedPDFs.sweep(over: container, documentsRoot: documentsRoot, problems: store,
                                       now: Date())
            }
            // ovation#1054. Before any screen has the store, so a client's page first
            // draws with the past addresses found from its sends. A build that may not
            // send has no sending settings to tell Dan's addresses from a client's, so
            // it leaves its clients to be read by one that has.
            let yourAddresses = await PastAddressesFromSends.find(
                over: container, settingsFile: StoreLocation.liveSendingSettingsFile(),
                problems: store, now: Date.init)
            rosterPair = RosterLaunch.presenters(
                fetchClients: { try container.reading { try $0.fetch(FetchDescriptor<Client>()) } },
                write: RosterPresenter.writer(over: container),
                problems: store,
                now: Date())
            // THE CONTAINER, NOT A HELD CONTEXT (ovation#451). `SwiftDataBehaviourTests`
            // measures that a dirty context re-reading does NOT see another
            // context's write, and a held one is one change away from dirty. The
            // list only ever reads, so it makes a fresh context per read and sees
            // whatever is committed.
            // ovation#1055, PRD 38e. The address Dan's sends are from, so a
            // client's address used before that is his own says so. Read through
            // the launch pass's reading, so sending settings that cannot be read
            // are the one problem the pass's reading raised.
            list = InvoiceListSource(over: container, problems: store, sendsUnderWay: .shared,
                                     sentMatch: sentMatch, now: Date.init,
                                     sendingAddress: { yourAddresses?.sendingAddress() })
            placing = HeldMoneyPass(over: container, problems: store, now: Date.init)
            checking = SentFolderCheck(over: container, problems: store, now: Date.init, sentMatch: sentMatch)
            unconfirmed = UnconfirmedSends(over: container, problems: store, sentMatch: sentMatch, now: Date.init)
        }
        opened = openedStore.container
        roster = rosterPair?.roster
        shell = rosterPair?.shell
        invoiceList = list
        heldMoneyPass = placing
        sentFolderCheck = checking
        unconfirmedSends = unconfirmed
        presenter.refresh()
        checking?.start()
    }

    /// Gmail for one send, or why it cannot be had (ovation#42).
    ///
    /// BUILT AT THE PRESS AND CONNECTED ONLY AFTER EVERY REFUSAL, by the send itself,
    /// so an ordinary refusal never opens a browser. The first send with no stored grant opens Google's consent page
    /// once; the grant is kept in the credentials folder for every send after. The one
    /// construction of the manager stays in `OvationGmail` (ovation#426).
    static func gmailSender(for settings: SendingSettings,
                            signature: MessageSignature) -> Result<SendingRoute, SenderUnavailable> {
        OvationGmail.sender(for: settings, signature: signature,
                            connection: { try OvationGmail.authManager() })
    }

    /// Hands a file to whatever opens its kind on this Mac (ovation#949), and
    /// answers with a sentence where macOS could not, so a press that opened
    /// nothing has something to say.
    ///
    /// `ask` is the call to macOS itself, which answers once with the error or
    /// with nil. It is a parameter so that what an error comes to can be seen
    /// without opening anything on the Mac that runs the tests.
    @MainActor
    static func openWithTheMac(_ file: URL, asking ask: MacOpener = OvationApp.askTheWorkspace) async -> String? {
        await withCheckedContinuation { continuation in
            ask(file) { error in
                continuation.resume(returning: error.map {
                    "This PDF is the one that was sent, but macOS could not open it: \($0.localizedDescription)"
                })
            }
        }
    }

    /// The one call that opens a file for real.
    typealias MacOpener = @MainActor (URL, @escaping @Sendable (Error?) -> Void) -> Void

    @MainActor
    static func askTheWorkspace(_ file: URL, _ answered: @escaping @Sendable (Error?) -> Void) {
        NSWorkspace.shared.open(file, configuration: NSWorkspace.OpenConfiguration()) { _, error in
            answered(error)
        }
    }

    /// The service the launch re-checks older archives through, or nil when no
    /// folder is chosen and there is nothing to check. One recipe for both
    /// re-checks, so they cannot come to read different folders (L70).
    private nonisolated static func archiveService(_ storeURL: URL) -> BackupService? {
        guard let folder = BackupFolderSetting.liveBackupsDirectory else { return nil }
        return BackupService(
            dataDirectory: storeURL.deletingLastPathComponent(),
            backupsDirectory: folder,
            dailyKeep: BackupService.defaultDailyKeep,
            referencedDocuments: { try StoreDocumentReferences.readCopy(ofStoreAt: $0) })
    }

    /// The restore control, or nil when there is no folder to restore from.
    ///
    /// NIL RATHER THAN AN EMPTY LIST, because "no folder chosen" and "a folder
    /// with nothing in it" are different things to say (L10).
    @MainActor
    private static func restorePresenter(for store: ProblemsStore) -> RestorePresenter? {
        guard let storeURL = StoreLocation.liveStoreURL(),
              let folder = BackupFolderSetting.liveBackupsDirectory else { return nil }
        return RestorePresenter(
            dataDirectory: storeURL.deletingLastPathComponent(),
            backupsDirectory: folder,
            dailyKeep: BackupService.defaultDailyKeep,
            referencedDocuments: { try StoreDocumentReferences.readCopy(ofStoreAt: $0) },
            now: Date.init,
            fileManager: { .default })
    }

    /// A box, because the launch sequence's hook is `@Sendable` and this runs
    /// before `self` exists.
    private final class OpenedStore: @unchecked Sendable {
        var container: ModelContainer?
    }

    var body: some Scene {
        Window(OvationBuild.displayName, id: OvationBuild.mainWindowID) {
            RootView(presenter: presenter, store: store, now: Date.init, exportCommand: exportCommand,
                     roster: roster, shell: shell, signIn: sentFolderCheck?.signIn, invoices: invoiceList?.list,
                     heldMoney: invoiceList?.heldMoney,
                     // ovation#457. The SOURCE resolves an invoice, because it
                     // owns the container and a view may not (PRD 51l).
                     //
                     // THE FOOTER IS SETTINGS', READ AT THE MOMENT OF OPENING, never
                     // the shipped text (ovation#319). Two of the reasons an invoice
                     // may not go out live in Settings, so a screen judged against
                     // the shipped footer would offer Review on an invoice whose page
                     // cannot say how to pay, and refuse one whose Settings are fine.
                     // `check-invoice-footer-source.sh` refused the first version,
                     // which passed `.fixed` here. Read per opening rather than once,
                     // because Dan can change Settings between two invoices.
                     //
                     // THE LAUNCH DAY IS SETTINGS' TOO, for the same reason: work
                     // before it is billed in QuickBooks, so a screen judged without
                     // it would offer Review on an invoice that would bill twice.
                     openInvoice: { [invoiceList, launchCutoff] id in
                         // THE DOCUMENTS FOLDER IS THE ONE THE SENDER KEEPS PDFS IN
                         // (ovation#949), so the history opens what a send kept. Nil
                         // in a launch that may touch nothing real, where a kept PDF
                         // says it cannot be opened.
                         invoiceList?.screen(
                             for: id,
                             footer: InvoiceFooterSetting(defaults: .standard).footer,
                             launch: launchCutoff.cutoff,
                             documentsRoot: DocumentStore.liveRoot())
                     },
                     // ovation#457. THE WRITE IS AN ACTOR'S, never the view's
                     // (PRD 51l). It answers with a sentence when it refuses, which
                     // on this screen can only be a race, because the field is not
                     // offered on an invoice that may not be edited.
                     writeTime: opened.map { container in
                         { shoot, edge, time in
                             let writer = ShootTimesWriter(modelContainer: container)
                             do {
                                 switch edge {
                                 case .start:
                                     try await writer.setStart(time, on: shoot, on: .stamping(Date()),
                                                               foundNotRecorded: store.sendFound)
                                 case .end:
                                     try await writer.setEnd(time, on: shoot, on: .stamping(Date()),
                                                             foundNotRecorded: store.sendFound)
                                 }
                                 return nil
                             } catch let went as GmailShowsItWent {
                                 return went.sentence
                             } catch let refusal as ShootTimesRefusal {
                                 return refusal.sentence
                             } catch {
                                 return "That time could not be saved: \(error)"
                             }
                         }
                     },
                     // ovation#473. The same shape for the due date, which PRD 5.7
                     // makes overridable per invoice and nothing could change.
                     writeDueDate: opened.map { container in
                         { invoice, due in
                             let writer = InvoiceDueDateWriter(modelContainer: container)
                             do {
                                 try await writer.setDueDate(due, on: invoice, on: .stamping(Date()),
                                                             foundNotRecorded: store.sendFound)
                                 return nil
                             } catch let went as GmailShowsItWent {
                                 return went.sentence
                             } catch let refusal as InvoiceDueDateRefusal {
                                 return refusal.sentence
                             } catch {
                                 return "That date could not be saved: \(error)"
                             }
                         }
                     },
                     // ovation#457, PRD 5.5. The one write on the invoice screen
                     // that changes a fact about the CLIENT rather than the
                     // invoice, and the reason the screen can now answer the
                     // thing its own foot says it is waiting on.
                     writeTaxStatus: opened.map { container in
                         { client, status in
                             let writer = ClientTaxStatusWriter(modelContainer: container)
                             do {
                                 try await writer.setTaxStatus(status, on: client)
                                 return nil
                             } catch let refusal as ClientTaxStatusRefusal {
                                 return refusal.sentence
                             } catch {
                                 return "That tax status could not be saved: \(error)"
                             }
                         }
                     },
                     // ovation#457, PRD 5.4. Adding a line, and making a
                     // service type from inside the invoice.
                     writeLine: opened.map { container in
                         { invoice, type, amount in
                             let writer = InvoiceLineWriter(modelContainer: container)
                             do {
                                 try await writer.addLine(ofType: type, amount: amount,
                                                          to: invoice, on: .stamping(Date()),
                                                          foundNotRecorded: store.sendFound)
                                 return nil
                             } catch let went as GmailShowsItWent {
                                 return went.sentence
                             } catch let refusal as InvoiceLineRefusal {
                                 return refusal.sentence
                             } catch {
                                 return "That line could not be added: \(error)"
                             }
                         }
                     },
                     writeServiceType: opened.map { container in
                         { name, usual in
                             let writer = ServiceTypeWriter(modelContainer: container)
                             do {
                                 _ = try await writer.create(named: name, usualAmount: usual)
                                 return nil
                             } catch let refusal as ServiceTypeRefusal {
                                 return refusal.sentence
                             } catch {
                                 return "That service type could not be created: \(error)"
                             }
                         }
                     },
                     // ovation#457, PRD 5.4a. Changing the discount, and the
                     // object the Edit menu reads to know what is open.
                     writeDiscount: opened.map { container in
                         { invoice, discount in
                             let writer = InvoiceDiscountWriter(modelContainer: container)
                             do {
                                 try await writer.setDiscount(discount, on: invoice, on: .stamping(Date()),
                                                              foundNotRecorded: store.sendFound)
                                 return nil
                             } catch let went as GmailShowsItWent {
                                 return went.sentence
                             } catch let refusal as InvoiceDiscountRefusal {
                                 return refusal.sentence
                             } catch {
                                 return "That discount could not be saved: \(error)"
                             }
                         }
                     },
                     // ovation#457, PRD 5.8. Spending the client's referral
                     // credit on this invoice, or giving it back.
                     //
                     // THE DAY IS READ HERE AND NOWHERE DEEPER. The writer takes
                     // it, so the one place that asks the clock is the app's own
                     // edge and every layer beneath it can be tested across a
                     // date (L524).
                     writeReferralCredit: opened.map { container in
                         { invoice, change in
                             let writer = InvoiceReferralCreditWriter(modelContainer: container)
                             let today = BusinessDate.stamping(Date())
                             do {
                                 switch change {
                                 case .apply:
                                     try await writer.applyReferralCredit(on: invoice, on: today,
                                                                          foundNotRecorded: store.sendFound)
                                 case .remove:
                                     try await writer.removeReferralCredit(on: invoice, on: today,
                                                                           foundNotRecorded: store.sendFound)
                                 }
                                 return nil
                             } catch let went as GmailShowsItWent {
                                 return went.sentence
                             } catch let refusal as InvoiceReferralCreditRefusal {
                                 return refusal.sentence
                             } catch {
                                 return "That referral credit could not be saved: \(error)"
                             }
                         }
                     },
                     // ovation#510, PRD 51m and 51n. Recording a payment and
                     // clearing a check. THE DAY A CHECK CLEARS IS READ HERE AND
                     // NOWHERE DEEPER, the one place that asks the clock (L524).
                     writePayment: opened.map { container in
                         { invoice, entry in
                             let recorder = PaymentAllocator(modelContainer: container)
                             do {
                                 try await recorder.record(entry.amount, method: entry.method,
                                                           receivedOn: entry.received,
                                                           onto: invoice, press: entry.press)
                                 return nil
                             } catch let refusal as PaymentRecordingRefusal {
                                 return refusal.sentence
                             } catch {
                                 return "That payment could not be recorded: \(error)"
                             }
                         }
                     },
                     writeCleared: opened.map { container in
                         { check in
                             let recorder = PaymentAllocator(modelContainer: container)
                             do {
                                 try await recorder.markCleared(check, on: .stamping(Date()))
                                 return nil
                             } catch let refusal as PaymentRecordingRefusal {
                                 return refusal.sentence
                             } catch {
                                 return "That check could not be marked cleared: \(error)"
                             }
                         }
                     },
                     // ovation#185, PRD 14i and 14j. Use it here, Use it and
                     // Remove on the held money line. THE DAY IS READ HERE AND
                     // NOWHERE DEEPER, the one place that asks the clock (L524).
                     writeHeldMoney: opened.map { container in
                         { invoice, change in
                             let allocator = PaymentAllocator(modelContainer: container)
                             let today = BusinessDate.stamping(Date())
                             do {
                                 switch change {
                                 case .apply:
                                     try await allocator.applyHeldMoney(to: invoice, on: today)
                                 case .remove:
                                     try await allocator.removeHeldMoney(from: invoice, on: today)
                                 }
                                 return nil
                             } catch let refusal as HeldMoneyRefusal {
                                 return refusal.sentence
                             } catch {
                                 return "That held money could not be moved: \(error)"
                             }
                         }
                     },
                     // ovation#96 and ovation#692, PRD 1b and 14o. Deleting the
                     // draft on screen, with the panel's answer about any money on
                     // it. The day is read here and nowhere deeper. The panel asks
                     // for no reason, so none is recorded.
                     writeDeletion: opened.map { container in
                         { invoice, money in
                             await DraftDeletion.sentence {
                                 try await InvoiceCloser(modelContainer: container)
                                     .delete(invoice, reason: "", money: money,
                                             on: .stamping(Date()), foundNotRecorded: store.sendFound)
                             }
                         }
                     },
                     // ovation#47, PRD 13 and 13a. Cancelling a sent invoice, or
                     // cancelling and redrafting it. THE CLOCK IS READ HERE AND
                     // NOWHERE DEEPER: the day recorded and the tax year judged
                     // both come from this one reading.
                     writeCancellation: opened.map { container in
                         { invoice, choice in
                             await CancelInvoice.run(choice, on: invoice,
                                                     container: container, now: Date(),
                                                     foundNotRecorded: store.sendFound)
                         }
                     },
                     // ovation#1017, PRD 1f. Deleting a test invoice outright, with
                     // the PDFs kept for its sends, from the folder the sender keeps
                     // them in. Nil only where there is no store. Where the documents
                     // folder is unknown the writer is still given and runs with no
                     // folder, so its sentence says the kept PDFs stayed.
                     writeTestInvoiceDeletion: opened.map { container in
                         { invoice in
                             await DeleteTestInvoice.run(on: invoice, container: container,
                                                         documentsRoot: DocumentStore.liveRoot())
                         }
                     },
                     // ovation#951, PRD 11a to 11e. Opening the correction to a sent
                     // invoice, every change to it, and discarding it, through the
                     // one corrector. The clock is read here and nowhere deeper.
                     writeCorrection: opened.map { container in
                         { invoice, change in
                             await CorrectInvoice.run(change, on: invoice,
                                                      container: container, now: Date())
                         }
                     },
                     // ovation#1053, PRD 11r and 11s. A draft's lines and shoots,
                     // changed by the correction's rules through the draft's own
                     // writer. The clock is read here and nowhere deeper.
                     writeDraft: opened.map { container in
                         { invoice, change in
                             await DraftChargesWriter.run(change, on: invoice,
                                                          container: container, now: Date(),
                                                          foundNotRecorded: store.sendFound)
                         }
                     },
                     // ovation#1018, PRD 11m. Putting on an accepted correction's
                     // charges when its invoice opens and at Try again. The clock
                     // read here is the time the band says it last tried.
                     applyAccepted: opened.map { container in
                         { invoice in
                             await AcceptedCorrections.apply(invoice, over: container,
                                                             problems: store, now: Date())
                         }
                     },
                     writeWhichSend: opened.map { container in
                         { invoice, send in
                             await WhichSendSettler(
                                 container: container,
                                 mailbox: { OvationGmail.mailbox(connection: { try OvationGmail.authManager() }) },
                                 saySignedOut: { [sentFolderCheck] in Task { await sentFolderCheck?.pass() } },
                                 firstSendsAreLookedFor: { sentMatch.hasPassed(.firstSend) }, now: Date.init)
                                 .clientHas(send, on: invoice)
                         }
                     },
                     // ovation#568. The Clients screen, from the same read as the
                     // list, and the two facts its pages record besides the tax
                     // status, each through the actor that owns the write (PRD 51l).
                     clients: invoiceList?.clients,
                     writePaymentTerm: opened.map { container in
                         { client, term in
                             do {
                                 try await ClientStandingWriter(modelContainer: container)
                                     .setPaymentTerm(term, on: client)
                                 return nil
                             } catch let refusal as ClientStandingRefusal {
                                 return refusal.sentence
                             } catch {
                                 return "Those payment terms could not be saved: \(error)"
                             }
                         }
                     },
                     // THE DAY IS READ HERE AND NOWHERE DEEPER (L524).
                     acknowledgeSharedAddress: opened.map { container in
                         { client in
                             do {
                                 try await ClientStandingWriter(modelContainer: container)
                                     .acknowledgeSharedAddress(on: client, day: .stamping(Date()))
                                 return nil
                             } catch let refusal as ClientStandingRefusal {
                                 return refusal.sentence
                             } catch {
                                 return "That could not be saved: \(error)"
                             }
                         }
                     },
                     writePastAddressRemoval: opened.map { container in
                         { client, address in
                             do {
                                 try await ClientStandingWriter(modelContainer: container)
                                     .removePastAddress(address, from: client)
                                 return nil
                             } catch let refusal as ClientStandingRefusal {
                                 return refusal.sentence
                             } catch {
                                 return "That address could not be removed: \(error)"
                             }
                         }
                     },
                     writeDeposit: opened.map { container in
                         { client, entry in
                             await RecordDeposit.run(entry, for: client, container: container)
                         }
                     },
                     writeDraftAgain: opened.map { [launchCutoff] container in
                         { invoice in
                             await DraftAgain.run(on: invoice, container: container,
                                                  launch: launchCutoff.cutoff, now: Date())
                         }
                     },
                     edits: edits,
                     // ovation#42. The review of a real invoice, and its send. The
                     // sending settings file is nil in a Debug build and a test run,
                     // which may not reach live Google, so they cannot send whatever
                     // file is on the Mac.
                     reviewer: opened.map { container in
                         InvoiceReviewer(container: container,
                                         footer: { InvoiceFooterSetting(defaults: .standard).footer },
                                         launch: { [launchCutoff] in launchCutoff.cutoff },
                                         foundNotRecorded: store.sendFound,
                                         sentMatch: sentMatch,
                                         settingsFile: StoreLocation.liveSendingSettingsFile(),
                                         makeSender: { settings, signature in
                                             Self.gmailSender(for: settings, signature: signature)
                                         },
                                         loadSignature: { [sentFolderCheck] mayAskToSignIn in
                                             let signature = await OvationGmail.signature(
                                                 mayAskToSignIn: mayAskToSignIn,
                                                 connection: { try OvationGmail.authManager() })
                                             Task { await sentFolderCheck?.lookIfSignedInSince() }
                                             return signature
                                         },
                                         documentsRoot: DocumentStore.liveRoot(),
                                         clock: { Date() })
                     },
                     // ovation#914. The client, the kind and the date of the work on
                     // a draft made from scratch, and its leaving, through the one
                     // actor that makes such a draft.
                     writeFromScratch: opened.map { container in
                         { invoice, change in
                             do {
                                 try await FromScratchDrafter(modelContainer: container)
                                     .apply(change, to: invoice, on: .stamping(Date()),
                                            foundNotRecorded: store.sendFound)
                                 return nil
                             } catch let went as GmailShowsItWent {
                                 return went.sentence
                             } catch let refusal as FromScratchChangeRefusal {
                                 return refusal.sentence
                             } catch {
                                 return "That could not be saved: \(error)"
                             }
                         }
                     },
                     newInvoice: newInvoice,
                     // ovation#949, PRD 11j. Open PDF in an invoice's history hands
                     // its verified copy to whatever opens PDFs on this Mac.
                     openFile: { copy in await Self.openWithTheMac(copy) },
                     quitting: quitting.saves,
                     progress: progress)
                // THE WINDOW IS UP BEFORE ANY OF THIS RUNS (ovation#246). The
                // order inside the launch is unchanged; what changed is that
                // there is now somewhere for it to say what it is doing.
                .task { await startLaunch() }
                // NO TITLE IN THE TITLE BAR (ovation#123, Dan 2026-09-23). The
                // Instrument Serif heading in the content names the screen, so the
                // window's own title is hidden, as macOS apps with a large content
                // heading do. HIDDEN, NOT REMOVED: the Window menu and a screen
                // reader still read it. Only the text goes; `MainWindowTitleTests`
                // holds the title bar's height, style and lack of a toolbar at what
                // they measured before this line existed.
                .toolbar(removing: .title)
                // LIGHT FROM THE WINDOW'S FIRST FRAME, whatever screen is in it
                // (ovation#593, PRD 43). The pin used to live only on the screens,
                // so the window the Starting screen opens in had no appearance of
                // its own and its title bar drew in the Mac's Dark mode: measured in
                // the test host, appearance nil and the title bar VibrantDark. Set
                // here it covers Starting, the problems window and the shell alike.
                .ovationAppearance()
                // ovation#318 B5, PRD 52a: the sheet belongs to the WINDOW, so it is
                // presented from the window's content above RootView and a launch
                // finishing does not dismiss it. Debug only until ovation#42 gives
                // real invoices a way here.
                #if DEBUG
                .reviewSamples(samples)
                #endif
                .typeRoot()
        }
        // THE TITLE BAR DRAWS NOTHING OF ITS OWN (ovation#593, the design record's
        // window top). The rail runs the full height with the traffic lights on it
        // and the shell draws the 38 point `--chrome` bar over the content, which is
        // what macOS does whenever the sidebar carries a colour. The system's title
        // bar material across the whole width was the dark bar Dan saw.
        .windowStyle(.hiddenTitleBar)

        // ovation#231 and ovation#247. WHERE THE FOLDER IS CHOSEN AND A BACKUP IS
        // PUT BACK. Both presenters existed with tests and NOTHING PRESENTED
        // EITHER, so a folder could not be chosen and no backup had ever been
        // taken: built is not wired (L3).
        Settings {
            // A FACTORY, not a built one: the restore control only exists once a
            // folder does, and on the launch where Dan first chooses one there
            // was none when this window was made (ovation#247).
            SettingsView(backups: backupSettings,
                         makeRestore: { Self.restorePresenter(for: store) },
                         invoiceFooter: InvoiceFooterSetting(defaults: .standard),
                         launchCutoff: launchCutoff,
                         today: { BusinessDate.stamping(Date()) })
                .typeRoot()
        }
        // ovation#162. THE CONTROL THE STALENESS NOTICE NAMES. Until this existed
        // `YearEndExport.run` was called by nothing, so that notice named a
        // remedy nobody could reach and pressing on was the only diagnosis
        // available (L109, L111, L148).
        //
        // IT IS NEVER HIDDEN, only disabled with a reason said out loud, because
        // a control that is not there cannot be asked why (L49).
        .commands {
            CommandGroup(after: .newItem) {
                // ovation#914, PRD 2. An invoice with no booking behind it. First in
                // the group and on Command N, where a Mac app's New is looked for.
                // Never hidden, disabled with its reason, as the entries below are.
                Button(NewInvoiceCommand.title) {
                    newInvoice.press(now: Date(), container: opened, problems: store)
                }
                .keyboardShortcut("n", modifiers: .command)
                .disabled(newInvoice.whyItCannotRun(container: opened) != nil)
                if let why = newInvoice.whyItCannotRun(container: opened) {
                    Text(why).font(OvationType.menuNote.font)
                }
                Button(YearEndExportCommand.title) { runExport() }
                    .disabled(whyTheExportCannotRun != nil)
                if let why = whyTheExportCannotRun {
                    Text(why).font(OvationType.menuNote.font)
                }
                // ovation#461. Nothing in Ovation created an invoice before
                // this, so ovation#42 had nothing to send. Same shape as the
                // export above and for the same reason: never hidden, disabled
                // with the reason said out loud (L49, L109).
                Button(BookingDraftCommand.title) { runDraftFromTheQueue() }
                    .disabled(whyTheDraftCannotRun != nil)
                if let why = whyTheDraftCannotRun {
                    Text(why).font(OvationType.menuNote.font)
                }
            }
            // ovation#457, PRD 5.4a. The rare actions on an invoice live in the
            // Edit menu, which is round 5 of the design record: space on the
            // screen is earned by frequency and 5 of 130 issued invoices carry a
            // discount.
            //
            // IT ADDS ONE AND NEVER REMOVES ONE. Once there is a discount the
            // row carries its own controls, so a Remove here would be the same
            // action offered twice on one screen, and this is the copy further
            // from the thing it acts on (L605).
            //
            // DRAWN ONLY WHILE THERE IS NO DISCOUNT, hidden rather than disabled
            // where one exists, which is the design record's round 5 and Dan's
            // decision of 2026-09-23 (ovation#495). It is the one exception to
            // this menu's never hidden rule above, and it is his. Where there is
            // no discount and one still cannot be added, the rule above holds:
            // disabled, with its reason said out loud.
            //
            // DRAWN FROM `InvoiceEditCommand.Entry`, in its order, each where its
            // own rule there says (ovation#1015): a sent invoice's foot is held to
            // that same list (PRD 13e), so an entry added here outside it would be
            // one the test cannot see. Each is greyed by the command's own answer,
            // which also asks whether the screen registered anything to run, so an
            // entry that would do nothing says why rather than pressing silently
            // (ovation#657).
            CommandGroup(after: .pasteboard) {
                ForEach(InvoiceEditCommand.Entry.allCases, id: \.self) { entry in
                    if InvoiceEditCommand.draws(entry, edits.open) {
                        let why = edits.whyTheEntryIsDisabled(entry, container: opened)
                        Button(InvoiceEditCommand.title(entry, edits.open)) { press(entry) }
                            .disabled(why != nil)
                        if let why {
                            Text(why).font(OvationType.menuNote.font)
                        }
                    }
                }
                // ovation#1017, PRD 1f. DRAWN WHERE `offersToDeleteTheTestInvoice`
                // SAYS: an invoice whose every send missed its client, canceled or
                // not. It writes nothing: the press opens the screen's asking panel,
                // which is also where a test invoice that may not be deleted is told
                // why.
                if InvoiceEditCommand.offersToDeleteTheTestInvoice(edits.open) {
                    Button(InvoiceEditCommand.deleteTestInvoiceTitle) { deleteTheTestInvoice() }
                        .disabled(edits.whyTheDeleteTestInvoiceEntryIsDisabled(container: opened) != nil)
                    if let why = edits.whyTheDeleteTestInvoiceEntryIsDisabled(container: opened) {
                        Text(why).font(OvationType.menuNote.font)
                    }
                }
            }
            #if DEBUG
            CommandMenu(ReviewSamplesCommand.title) {
                ForEach(ReviewSample.allCases) { sample in
                    Button(sample.says) { samples.press(sample) }
                }
            }
            #endif
        }
    }

    /// Runs the Edit menu entry pressed.
    private func press(_ entry: InvoiceEditCommand.Entry) {
        switch entry {
        case .addDiscount: addADiscount()
        case .referralCredit: changeTheReferralCredit()
        case .deleteDraft: askToDeleteTheDraft()
        case .editAndResend: editAndResend()
        case .cancel: cancelTheInvoice()
        }
    }

    /// Adds the discount the menu offers, which is a tenth off: round 5's own
    /// measurement, the commonest of the five in the whole history.
    ///
    /// GATED ON THE SAME ANSWER THAT DISABLES THE ENTRY (ovation#657), which
    /// also asks whether the writer read below is there, so a press can never
    /// return silently where the entry looked pressable (L70, L109). READ HERE,
    /// where the menu is declared, because that is the hop no test can drive and
    /// `check-writers-wired.sh` judges it in this file (ovation#485).
    private func addADiscount() {
        guard let open = edits.open,
              InvoiceEditCommand.offersToAddADiscount(open),
              edits.whyTheDiscountEntryIsDisabled(container: opened) == nil,
              let add = edits.addDiscount else { return }
        add(open.id, InvoiceEditCommand.whatItAdds)
    }

    /// Presses the one credit entry the way its word is currently pointing.
    ///
    /// THE STATE DECIDES, NEVER THE CALLER. The title and this both read
    /// `hasReferralCredit` off the same published facts, so the entry cannot say
    /// Remove and apply one (L70). Gated like the discount, on the answer that
    /// also asks whether the writer its word points at is there (ovation#657).
    private func changeTheReferralCredit() {
        guard let open = edits.open,
              edits.whyTheReferralCreditEntryIsDisabled(container: opened) == nil else { return }
        if open.hasReferralCredit {
            edits.removeReferralCredit?(open.id)
        } else {
            edits.applyReferralCredit?(open.id)
        }
    }

    /// Opens the panel that asks before the draft on screen is deleted. Nothing is
    /// deleted here: the panel's own button does that, once any money on the draft
    /// is answered for. Gated on the answer that disables the entry, as the two
    /// above are.
    private func askToDeleteTheDraft() {
        guard let open = edits.open,
              InvoiceEditCommand.offersToDeleteTheDraft(open),
              edits.whyTheDeleteEntryIsDisabled(container: opened) == nil,
              let ask = edits.askToDeleteTheDraft else { return }
        ask(open.id)
    }

    /// Asks about cancelling the invoice the menu is describing. Gated on the
    /// answers that draw and disable the entry, so a press can never return
    /// silently where the entry looked pressable.
    private func cancelTheInvoice() {
        guard let open = edits.open,
              InvoiceEditCommand.offersToCancel(open),
              edits.whyTheCancelEntryIsDisabled(container: opened) == nil,
              let ask = edits.cancelInvoice else { return }
        ask(open.id)
    }

    /// Asks about deleting the test invoice the menu is describing. Gated on the
    /// answers that draw and disable the entry, as the entries above are.
    private func deleteTheTestInvoice() {
        guard let open = edits.open,
              InvoiceEditCommand.offersToDeleteTheTestInvoice(open),
              edits.whyTheDeleteTestInvoiceEntryIsDisabled(container: opened) == nil,
              let ask = edits.deleteTestInvoice else { return }
        ask(open.id)
    }

    /// Opens the correction to the invoice the menu is describing. Gated on the
    /// answers that draw and disable the entry, as the entries above are.
    private func editAndResend() {
        guard let open = edits.open,
              InvoiceEditCommand.offersToEditAndResend(open),
              edits.whyTheEditAndResendEntryIsDisabled(container: opened) == nil,
              let correct = edits.editAndResend else { return }
        correct(open.id)
    }

    /// Why the menu item would do nothing, in Dan's words rather than the code's
    /// (L399). A disabled control with no reason is a dead control (L109).
    ///
    /// WHETHER IT IS DISABLED AND WHAT IT SAYS COME FROM THIS ONE ANSWER. They
    /// were two conditions written beside each other, and two conditions about
    /// one thing are two things that can disagree (L70).
    private var whyTheExportCannotRun: String? {
        exportCommand.whyItCannotRun(container: opened)
    }

    private var whyTheDraftCannotRun: String? {
        draftCommand.whyItCannotRun(container: opened)
    }

    /// Reads the booking queue and drafts what is in it, then refreshes the
    /// launch notices so what it reported is on screen rather than waiting for
    /// the next launch.
    private func runDraftFromTheQueue() {
        draftCommand.press(clock: Date.init, container: opened, problems: store) {
            presenter.refresh()
        }
    }

    /// Runs one export through the command, which is the one place that marks a
    /// run started and finished and reports what it came to.
    private func runExport() {
        // NO GUARD THAT RETURNS SILENTLY. A press with no open store is a refusal
        // the command states, not a press that quietly does nothing (L109).
        exportCommand.press(clock: Date.init, container: opened, problems: store) {
            presenter.refresh()
        }
    }
}
