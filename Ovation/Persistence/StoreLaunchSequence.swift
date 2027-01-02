// Plan 1.2, ovation#88. IDENTIFY, CHECKPOINT, BACK UP, THEN OPEN, in that order,
// with a refusal at each point that must not be walked past.
//
// WHY THIS FILE EXISTS AT ALL. ovation#52 built the identify step and ovation#57
// built the backup step, and both closed with nothing running them. So
// `StoreSchemaGuard` was written, tested, and called by NOTHING: the check that
// stops Core Data creating its tables inside another app's database was inert
// while reading, to anyone auditing the repository, exactly like a live
// safeguard. Built is not wired, and wired is not proven (L3).
//
// THE ORDER IS THE REQUIREMENT, not an implementation detail, because each step
// exists to protect the one after it.
//
//   IDENTIFY first, because every later step WRITES. Core Data does not throw on
//   a foreign file: it creates its missing tables inside whatever it is handed
//   and opens what looks like an empty store, so the other app's data is gone
//   and nothing reports a fault. That has happened twice on this Mac.
//
//   CHECKPOINT second, because a store whose write ahead log still holds the
//   rows produces an archive that restores an EMPTY database and verifies clean
//   (measured, see StoreCheckpoint). Backing up first would manufacture the
//   reassuring corrupt backup the verification cannot see (L63).
//
//   BACK UP third, because opening can migrate, and a migration is the moment
//   the only copy of Dan's invoices is at risk (L5).
//
//   OPEN last.
//
// EVERY COLLABORATOR IS INJECTED. Not for tidiness: a test that had to make a
// real backup fail would have to damage the machine to do it, and a sequence
// that constructed its own collaborators would be beyond every refusal they
// could offer (L196).
import Foundation
import SwiftData

@MainActor
struct StoreLaunchSequence {

    /// What the launch did. A refusal names the step that refused, because the
    /// remedies are unrelated: a foreign store is a file to move, and a blocked
    /// checkpoint is another process to close (L11).
    enum Outcome: Equatable {
        case opened
        case refused(step: Step, detail: String)

        enum Step: String, Equatable {
            case identify
            case checkpoint
            /// ovation#505. The open would have rewritten the store and there was
            /// no backup from before it.
            case backup
        }
    }

    let storeURL: URL
    let problems: ProblemsStore
    let checkpoint: @Sendable (URL) -> StoreCheckpoint.Outcome
    /// ovation#222. Makes the directories `BackupPlan` requires, immediately
    /// before the backup that refuses without them. Injected like every other
    /// step, so a test can make it fail without damaging anything (L196).
    let prepareDataDirectory: @Sendable () throws -> Void
    /// FOUR OUTCOMES, NOT TWO AND AN EXCEPTION (ovation#228). A launch that
    /// SKIPPED because today's backup was already taken was indistinguishable
    /// from one that backed up, and a folder that could not be read looked like
    /// either (L98, L11).
    ///
    /// TOLD WHAT THE LAUNCH NEEDS (ovation#592): today's backup on an ordinary
    /// open, and one taken now before an open that rewrites the store.
    let takeBackup: @Sendable (Date, BackupService.Demand) async throws -> BackupService.Attempt
    /// ovation#230. Whether the archives have kept up with the store, asked after
    /// the backup so that today's counts. Injected like every other step.
    let backupCurrency: @Sendable (Date) -> BackupService.Currency
    /// ovation#233. One OLDER archive, checked again. Nothing looked at an archive
    /// after the day it was written, while monthly keepers are kept indefinitely
    /// on a folder that may sync to a NAS (L336, L557).
    let reverifyAnArchive: @Sendable (Date) async -> BackupService.Reverification
    /// ovation#613. Every archive an OPEN "Old backup broken" problem is about,
    /// checked again by name, one answer each. The rotation above reaches a given
    /// archive once in as many launches as there are archives, and never reaches
    /// one retention has deleted, so without this a problem the next build had
    /// disproved stood for weeks, and one about a deleted archive for ever.
    let recheckArchives: @Sendable (Date, [String]) async -> [BackupService.Reverification]
    let openContainer: @Sendable (URL) throws -> ModelContainer
    let identify: @Sendable (URL) -> StoreSchemaGuard.Verdict
    let seed: @Sendable (ModelContainer) throws -> Int
    let countServiceTypes: @Sendable (ModelContainer) throws -> Int
    /// ovation#116. Records the schema version that has just opened the store,
    /// beside it, so the next launch can refuse a downgrade before opening
    /// anything. Injected like every other step.
    let recordVersion: @Sendable (URL) throws -> Void
    /// ovation#64. What is true about the year end export at this moment, read
    /// from the durable run record and from the store that has just opened.
    ///
    /// INJECTED WITH NO DEFAULT, like every other step. A default of "no notices"
    /// would be indistinguishable from a healthy export history, which is this
    /// feature's own failure mode (L168, L98).
    let exportNotices: @MainActor @Sendable (ModelContainer, Date) -> [ExportNotice]
    /// ovation#208. Brings Downbeat's client roster across, and says what it did.
    ///
    /// INJECTED WITH NO DEFAULT, like every other step. A default of "no notices"
    /// would be indistinguishable from an import that ran and correctly found
    /// nothing to do, which is this feature's own commonest outcome (L168, L98).
    let importClients: @MainActor @Sendable (ModelContainer) -> [ClientImportNotice]

    /// ovation#162. Hands the opened store to whoever has to act on it later.
    ///
    /// IT EXISTS BECAUSE A CONTROL NEEDS ONE. `YearEndExportCommand` runs an
    /// export over this store, and until now the container was a local inside
    /// this method: the app opened it, used it, and dropped it, so nothing after
    /// launch could read the store at all. Opening a SECOND container would be a
    /// second writer over one file, which is the thing the second instance check
    /// exists to prevent (ovation#84), so the one that is already open is handed
    /// on instead.
    ///
    /// It runs LAST, after every step above, so nothing downstream sees a store
    /// that has not been checkpointed, identified, seeded and version stamped.
    /// It defaults to doing nothing, which is what every test wants.
    var onOpened: @Sendable (ModelContainer) -> Void = { _ in }

    /// Told as each step STARTS, so something can say what is happening
    /// (ovation#246). Nil where nobody is watching, which is every test that
    /// predates it.
    ///
    /// IT REPORTS THE START, NOT THE FINISH. A surface that only hears about
    /// completed steps says nothing during the one that is slow, which is the
    /// only one worth saying anything about.
    var onStep: (@MainActor (Step) -> Void)?

    /// What the launch is doing, in the order it does it. Each case is a thing a
    /// person can be told, in their words rather than the code's.
    enum Step: String, Equatable, CaseIterable {
        case identifying
        case checkpointing
        case preparing
        case backingUp
        case checkingBackups
        case opening
        case seeding
        case readingClients

        /// What to say while it is happening. Domain, never interface (L604).
        var sentence: String {
            switch self {
            case .identifying: return "Checking the database is Ovation's"
            case .checkpointing: return "Settling the database"
            case .preparing: return "Preparing the data folder"
            case .backingUp: return "Backing up"
            case .checkingBackups: return "Checking the backups"
            case .opening: return "Opening the database"
            case .seeding: return "Setting up"
            case .readingClients: return "Reading your clients"
            }
        }
    }

    @discardableResult
    func run(now: Date) async -> Outcome {
        // 1. IDENTIFY.
        onStep?(.identifying)
        let verdict = identify(storeURL)
        if !StoreSchemaGuard.mayOpenForWriting(verdict) {
            let sentence = StoreSchemaGuard.refusalSentence(for: verdict, at: storeURL.path)
                ?? "The store at \(storeURL.path) could not be identified."
            _ = problems.raise(kind: kind(for: verdict), subject: storeURL.path,
                               sentence: sentence, now: now, ifOpenAndRead: .showAgain)
            return .refused(step: .identify, detail: sentence)
        }

        // WHETHER THIS OPEN REWRITES THE STORE (ovation#505), read from the verdict
        // the identify step already reached rather than asked a second time: two
        // readings of one marker can disagree, one cannot (L70).
        let opensRewriteTheStore: Bool
        if case .ovation(let upgrade) = verdict {
            opensRewriteTheStore = upgrade.mayRewriteTheStore
        } else {
            opensRewriteTheStore = false
        }

        // 2. CHECKPOINT. `noStoreFile` is the ordinary first launch and is not a
        // failure: raising one here would fire on every fresh install, which is
        // a guard speaking on the commonest case rather than the dangerous one.
        //
        // WHAT IT ANSWERS IS ALSO WHAT STEP 3 NEEDS. `noStoreFile` is the one
        // measurement that says this installation has never had a database, and
        // the backup step below reads it rather than asking the filesystem a
        // second time: two lookups can disagree, and a check whose two sides come
        // from one lookup is the only kind that cannot (L70).
        var thereIsAStoreFile = true
        onStep?(.checkpointing)
        switch checkpoint(storeURL) {
        case .checkpointed:
            break
        case .noStoreFile:
            thereIsAStoreFile = false
        case .failed(let detail):
            let sentence = "The store could not be consolidated before backing up, "
                + "so the backup was not taken: \(detail). Nothing has been opened or changed."
            _ = problems.raise(kind: .unreadableStore, subject: storeURL.path,
                               sentence: sentence, now: now, ifOpenAndRead: .showAgain)
            return .refused(step: .checkpoint, detail: detail)
        }

        // 3. BACK UP. On an ordinary open a failure here is REPORTED and the
        // launch continues, which is a deliberate choice against the defensible
        // opposite. Refusing to open would leave Dan unable to invoice because a
        // folder on a Synology was unreachable, which is a worse failure than the
        // one being guarded against: the store is read, not rewritten.
        //
        // ON AN OPEN THAT REWRITES THE STORE IT IS A REFUSAL (ovation#505). A
        // migration rewrites the file in place, is the operation most able to lose
        // rows, and afterwards the previous build cannot open the result (L267),
        // so it is the one launch where the backup decides whether the data is
        // recoverable. Dan's decision, 2026-09-23: refuse, over opening anyway or
        // copying the store aside. The notice is raised under the CAUSE's kind,
        // so the launch that finally backs up resolves it (L152).
        //
        // A FIRST LAUNCH DOES NOT BACK UP AT ALL (ovation#137). `Ovation.store`
        // and `Ovation.store.version` are required members, so a backup taken
        // before the store exists throws `requiredMemberMissing` and this step
        // raises "the backup was refused because Ovation.store is missing" about
        // a database that has simply never been created. That would fire on the
        // one launch where a person is most likely to conclude the app is broken,
        // and "there was nothing here yet" and "the database is missing" must not
        // be the same sentence (L11).
        //
        // The skip is deliberately narrow: it is the absence of the STORE, not
        // the absence of any member. A required member missing while the store is
        // present is the genuinely alarming case, something removed from the data
        // folder, and it is still taken, still fails, and is still said out loud.
        //
        // Nothing reports the skip, and that is not the absence being swallowed:
        // an installation with no archives at all is a standing condition rather
        // than an event, and ovation#87 raises it from the backup folder, where it
        // stays true on every later launch. Saying it here would say it once, on
        // the launch where it is least informative.
        if thereIsAStoreFile {
            // WHY THERE IS NO BACKUP FROM TODAY, when there is not one. Said once,
            // below, in the sentence for whichever kind of open this is.
            var noBackup: (kind: ProblemKind, cause: String)?
            do {
                // PREPARE FIRST, INSIDE THE SAME ATTEMPT (ovation#222). The
                // directories `BackupPlan` requires were created by nothing, so a
                // backup of the real data directory refused on its first member,
                // for ever, on a machine where no receipt has been filed yet.
                //
                // It is one step with the backup rather than two, because the two
                // fail for one reason. Preparing, failing, and then attempting the
                // backup anyway would raise a SECOND problem under the same kind
                // and subject, and `ProblemsStore.raise` merges those into one
                // record whose sentence is whichever spoke last (L53).
                onStep?(.preparing)
                try prepareDataDirectory()
                onStep?(.backingUp)
                // AN UPGRADE ASKS FOR A BACKUP TAKEN NOW (ovation#592). Today's
                // earlier one is from before whatever was written since, which is
                // exactly what the rewrite could lose.
                let demand: BackupService.Demand = opensRewriteTheStore ? .beforeARewrite : .onceToday
                let attempt = try await takeBackup(now, demand)
                if demand == .beforeARewrite, case .alreadyTakenToday = attempt {
                    // FAIL CLOSED ON THE ANSWER (L42): a step that handed back an
                    // earlier backup did not take the one this upgrade needs, so
                    // it refuses exactly as it would with none.
                    noBackup = (.backupFailed,
                                "Ovation found an earlier backup from today and did not take a new "
                                    + "one, so nothing written since that backup has been copied.")
                }
                switch attempt {
                case .alreadyTakenToday where noBackup != nil:
                    break
                case .taken, .alreadyTakenToday:
                    // A BACKUP HAPPENING IS PROOF A FOLDER EXISTS, so the standing
                    // "no folder chosen" notice is settled here rather than only
                    // where it is chosen (L33). The Settings pane does two writes,
                    // remembering the folder and resolving that notice, and
                    // anything between them would otherwise leave the folder set
                    // and the notice open for ever: nothing else retracts it, and
                    // `ProblemsStore` never retracts on its own. Doing it every
                    // launch makes it self healing rather than a single chance.
                    for standing in problems.open
                    where standing.kind == .backupFolderNotChosen {
                        _ = problems.resolve(standing.id,
                                             because: "a backup was taken, so a folder exists",
                                             now: now)
                    }
                    // AND A BACKUP THAT COULD NOT BE WRITTEN OR DID NOT VERIFY is
                    // answered the same way (ovation#503): the condition was
                    // measured again on this launch and is clear, so leaving it for
                    // Dan to dismiss teaches him to dismiss everything (L152).
                    for standing in problems.open
                    where Self.clearedByABackup.contains(standing.kind) {
                        _ = problems.resolve(standing.id,
                                             because: "a backup was taken on a later launch",
                                             now: now)
                    }
                    // WHAT RETENTION DID AFTER A BACKUP TAKEN NOW (ovation#583).
                    // Only a backup taken runs retention, so a launch that found
                    // today's already taken says nothing either way.
                    if case .taken(_, let retention) = attempt {
                        for standing in problems.open
                        where Self.clearedByRetention(retention).contains(standing.kind) {
                            _ = problems.resolve(standing.id,
                                                 because: "retention ran again on a later backup",
                                                 now: now)
                        }
                        if let condition = Self.retentionCondition(for: retention) {
                            _ = problems.raise(kind: condition.kind, subject: storeURL.path,
                                               sentence: condition.sentence, now: now, ifOpenAndRead: .showAgain)
                        }
                    }
                    // Nothing to say. A notice on the commonest case is one Dan
                    // learns to click past (L36).
                    break
                case .folderUnreachable(let detail):
                    // The same KIND as a write that could not happen, because the
                    // remedy is the same: make the folder reachable. A different
                    // sentence, because the cause is not (L11).
                    noBackup = (.backupCouldNotBeWritten,
                                "The backup folder could not be read: \(detail).")
                }
            } catch {
                noBackup = Self.backupCause(for: error)
            }

            if let noBackup, noBackup.kind == .backupNotTakenByThisBuild {
                // A BUILD THAT NEVER BACKS UP (Dan, 2026-09-23). Its store is
                // throwaway by decision and it can never take a backup, so it
                // upgrades anyway rather than refusing for ever, and says it did
                // so without one. On an ordinary open there is nothing to say.
                if opensRewriteTheStore {
                    _ = problems.raise(
                        kind: noBackup.kind, subject: storeURL.path,
                        sentence: noBackup.cause + " It has upgraded this build's data without "
                            + "a backup, so nothing from before the upgrade has been kept.",
                        now: now, ifOpenAndRead: .showAgain)
                }
            } else if let noBackup {
                let then: WithoutABackup = opensRewriteTheStore ? .refusedTheUpgrade : .openedAnyway
                let sentence = Self.sentence(for: noBackup, then: then)
                _ = problems.raise(kind: noBackup.kind, subject: storeURL.path,
                                   sentence: sentence, now: now, ifOpenAndRead: .showAgain)
                if then == .refusedTheUpgrade {
                    return .refused(step: .backup, detail: sentence)
                }
            }

            // WHETHER THE ARCHIVES HAVE KEPT UP, asked after the backup so that
            // today's counts (ovation#230). It is a STANDING condition about the
            // folder rather than an event about this launch, which is why it is
            // asked every time rather than only when a backup was taken.
            onStep?(.checkingBackups)
            switch backupCurrency(now) {
            case .current:
                break
            case .noArchivesAtAll:
                _ = problems.raise(
                    kind: .backupFolderIsEmpty, subject: storeURL.path,
                    sentence: "A backup folder is chosen and holds no backups at all. "
                        + "Nothing has been copied out of Ovation yet.", now: now, ifOpenAndRead: .showAgain)
            case .stale(let newest, let changed):
                _ = problems.raise(
                    kind: .backupsAreStale, subject: storeURL.path,
                    sentence: "Your work on \(BusinessCalendar.dayKey(for: changed)) is in no "
                        + "backup: the newest was taken on "
                        + "\(BusinessCalendar.dayKey(for: newest)).", now: now, ifOpenAndRead: .showAgain)
            case .cannotTell(let detail):
                _ = problems.raise(
                    kind: .backupCurrencyCouldNotBeJudged, subject: storeURL.path,
                    sentence: "Whether the backups are up to date could not be judged: "
                        + "\(detail).", now: now, ifOpenAndRead: .showAgain)
            }

            // ONE OLDER ARCHIVE, CHECKED AGAIN (ovation#233). Its own kind,
            // because nothing is wrong with today's backup: what has gone is an
            // older one, and the action is about the folder rather than about
            // Ovation. A re-check that examined nothing, or could not read one,
            // says nothing: neither is a finding Dan can act on, and the archives
            // it did not reach come round on later launches. What each answer
            // means for the problems about it is `settle`'s.
            let rotated = await reverifyAnArchive(now)
            settle(rotated, now: now)

            // AND EVERY ARCHIVE A PROBLEM IS STILL OPEN ABOUT, by name
            // (ovation#613), after the rotation, so one it has just settled is not
            // asked twice. Only while one is open: on the ordinary launch there is
            // nothing to ask and nothing is paid. What it finds unchanged is left
            // as it stands rather than raised again, because raising re-presents
            // a problem Dan has already seen, on every launch, while nothing about
            // it is new.
            let stillOpen = problems.open
                .filter { $0.kind == .archiveNoLongerVerifies }
                .compactMap(\.subject)
                .filter { $0 != rotated.archiveName }
            if !stillOpen.isEmpty {
                for found in await recheckArchives(now, stillOpen) {
                    settle(found, now: now, raisingOnlyWhatIsNew: true)
                }
            }
        }

        // 4. OPEN.
        let container: ModelContainer
        do {
            onStep?(.opening)
            container = try openContainer(storeURL)
        } catch {
            let sentence = "The store was identified as Ovation's and still would not open: "
                + "\(error.localizedDescription)"
            _ = problems.raise(kind: .unreadableStore, subject: storeURL.path,
                               sentence: sentence, now: now, ifOpenAndRead: .showAgain)
            return .refused(step: .identify, detail: sentence)
        }

        // WHAT THIS OPEN PROVED, IT CLEARS (ovation#503). Every refusal an earlier
        // launch raised about opening the store was a measurement this launch has
        // just taken again, and it came out the other way. Left standing, the list
        // says the store would not open while the app is running on it.
        for standing in problems.open where Self.clearedByAnOpen.contains(standing.kind) {
            _ = problems.resolve(standing.id,
                                 because: "a later launch identified and opened the store",
                                 now: now)
        }

        // 5. RECORD THE VERSION, immediately after the open that established it,
        // because the marker must be written by whatever ESTABLISHES the version
        // rather than by a surface that happens to notice (L319). It goes before
        // the seed so that a store which opened is marked even if seeding fails.
        //
        // A failure here is REPORTED and the launch continues. The store is open
        // and correct; what is lost is the ability to refuse a downgrade NEXT
        // time, which is worth saying and is not worth refusing to open over.
        do {
            try recordVersion(storeURL)
        } catch {
            _ = problems.raise(
                kind: .storeVersionNotRecorded, subject: storeURL.path,
                sentence: "Ovation could not record which version of itself opened this "
                    + "database: \(error.localizedDescription). It opened normally, but until "
                    + "this is written Ovation cannot warn you if an older build opens it later, "
                    + "which would remove anything a newer one added.",
                now: now, ifOpenAndRead: .showAgain)
        }

        // 6. SEED, and it is LAST for two reasons rather than one. There is no
        // container to write into until the store is open, and seeding WRITES,
        // so putting it before the backup would be a write the backup does not
        // carry.
        //
        // A failure here is REPORTED and the launch continues, the same choice
        // as the backup and for a weaker reason, so with a weaker consequence: an
        // empty service type picker is an annoyance Dan can fix by typing a name,
        // where refusing to open would leave him unable to invoice at all. It is
        // still said out loud, because a picker silently empty on a fresh install
        // reads as a product with no service types rather than as a step that
        // failed (L10).
        //
        // A launch that seeded NOTHING raises nothing. That is every launch after
        // the first, and a notice on the commonest case is one Dan learns to
        // click past (L36).
        do {
            onStep?(.seeding)
            _ = try seed(container)
            for standing in problems.open where Self.clearedByASeed.contains(standing.kind) {
                _ = problems.resolve(standing.id, because: "a later launch wrote the service types", now: now)
            }
        } catch {
            let kind: ProblemKind
            let sentence: String
            switch try? countServiceTypes(container) {
            case nil:
                kind = .laterServiceTypesNotAdded
                sentence = "Ovation could not add its starting service types: "
                    + "\(error.localizedDescription). It opened anyway, and could not check which types "
                    + "it already has, so some may be missing from the list on an invoice. It tries "
                    + "again the next time it opens."
            case 0?:
                kind = .startingDataNotSeeded
                sentence = "Ovation could not write its starting service type list into a new "
                    + "store: \(error.localizedDescription). It opened anyway, and the service "
                    + "type picker on a new invoice will be empty until a type is added."
            case _?:
                for standing in problems.open where standing.kind == .startingDataNotSeeded {
                    _ = problems.resolve(standing.id, because: "the store holds service types now", now: now)
                }
                kind = .laterServiceTypesNotAdded
                sentence = "Ovation could not bring its service types up to date: "
                    + "\(error.localizedDescription). It opened anyway, and the types that were "
                    + "there before are still there. It tries again the next time it opens."
            }
            _ = problems.raise(kind: kind, subject: storeURL.path, sentence: sentence,
                               now: now, ifOpenAndRead: .showAgain)
        }

        // 7. BRING THE CLIENT ROSTER ACROSS (ovation#208).
        //
        // IT RUNS HERE, AFTER THE BACKUP, because it WRITES, and a write made
        // before the backup is a write the backup does not carry (L5). That is
        // the same reason the seed sits where it does.
        //
        // A FAILURE IS REPORTED AND THE LAUNCH CONTINUES, the same weighing as
        // the backup and the seed: a roster that could not be refreshed is an
        // annoyance Dan can work around, and refusing to open would leave him
        // unable to invoice at all. The runner has already turned every way this
        // can fail into a notice that says which one it was, so there is nothing
        // to catch here; what would be wrong is saying nothing.
        //
        // A RUN THAT CHANGED NOTHING RAISES NOTHING, which is every launch after
        // the first. That decision lives in the runner rather than here, so the
        // rule has one home (L83).
        onStep?(.readingClients)
        for notice in importClients(container) {
            _ = problems.raise(kind: notice.kind, subject: notice.subject,
                               sentence: notice.sentence, now: now, ifOpenAndRead: .showAgain)
        }

        // 8. SAY WHAT IS TRUE ABOUT THE EXPORT (ovation#64). Both notices reach
        // Dan through this one presenter rather than as independent alerts
        // (L242), and both are DERIVED here rather than stored as a conclusion,
        // because a recorded fact about something outside the app is only true on
        // the day it was written (L175).
        //
        // It runs last, after the store is open, because one of the two questions
        // it answers is about what the store holds.
        for notice in exportNotices(container, now) {
            _ = problems.raise(kind: notice.kind, subject: notice.subject,
                               sentence: notice.sentence, now: now, ifOpenAndRead: .showAgain)
        }

        onOpened(container)
        return .opened
    }

    /// What one re-check of an older archive means for the problems about it.
    ///
    /// ONE THAT VERIFIES NOW CLEARS WHAT AN EARLIER CHECK RAISED about it
    /// (ovation#610). The condition was measured again and is gone, and a notice
    /// the app has itself disproved, left for Dan to dismiss, teaches him to
    /// dismiss everything (L152). ONE THAT IS GONE CLEARS IT TOO, saying so
    /// (ovation#613): there is nothing left in the folder for it to be about
    /// (L200). A re-check that examined nothing, or could not read the archive,
    /// says nothing: neither is a finding, and the problem stands.
    private func settle(_ found: BackupService.Reverification, now: Date,
                        raisingOnlyWhatIsNew: Bool = false) {
        switch found {
        case .failed(let name, let failures, let writtenAt):
            let sentence = Self.archiveNoLongerVerifiesSentence(
                name: name, failures: failures, writtenAt: writtenAt, readOn: .stamping(now))
            let standing = problems.open.first {
                $0.kind == .archiveNoLongerVerifies && $0.subject == name
            }
            if raisingOnlyWhatIsNew, standing?.sentence == sentence { return }
            let saidInItsOwnYear = writtenAt.map {
                Self.archiveNoLongerVerifiesSentence(
                    name: name, failures: failures, writtenAt: $0, readOn: .stamping($0))
            }
            let onlyTheYearIsNew = standing.map { $0.sentence == saidInItsOwnYear && $0.sentence != sentence } ?? false
            _ = problems.raise(kind: .archiveNoLongerVerifies, subject: name, sentence: sentence, now: now,
                               ifOpenAndRead: onlyTheYearIsNew ? .updateQuietly : .showAgain)
        case .verified(let name):
            resolveArchiveProblems(about: name,
                                   because: "the backup was checked again and verifies",
                                   now: now)
        case .gone(let name):
            resolveArchiveProblems(
                about: name,
                because: "the backup is no longer in the backups folder, so there is "
                    + "nothing left to check",
                now: now)
        case .nothingToCheck, .couldNotRead:
            break
        }
    }

    private func resolveArchiveProblems(about name: String, because reason: String, now: Date) {
        for standing in problems.open
        where standing.kind == .archiveNoLongerVerifies && standing.subject == name {
            _ = problems.resolve(standing.id, because: reason, now: now)
        }
    }

    /// What Dan reads when an older archive no longer verifies (ovation#610).
    ///
    /// IT SAYS WHICH DAY'S BACKUP, WHICH FILES, AND WHETHER ANYTHING IN THE
    /// BACKUP CHANGED. It said "1 problem(s) with what is in it", which sent Dan
    /// to the folder when the cause was a rule that had changed in Ovation and
    /// every file was exactly as written. The two need opposite actions, so the
    /// sentence tells them apart (L11). Wording approved by Dan on 2026-09-28.
    ///
    /// THE DAY IS THE MANIFEST'S, never the folder name's, which a sync or a
    /// rename can change; the name stands in only when the date could not be
    /// read. "Nothing in that backup has changed" is said only when every reason
    /// is a file Ovation expected or requires since, and no recorded file failed
    /// its hash, so it never sits beside a reason that contradicts it (L11).
    /// Three are named and the rest counted, so one damaged archive cannot fill
    /// the panel. The parts are `BackupFailureSentences`, shared with the restore's
    /// refusal (ovation#614).
    static func archiveNoLongerVerifiesSentence(name: String,
                                                failures: [BackupReport.Failure],
                                                writtenAt: Date?,
                                                readOn today: BusinessDate) -> String {
        (BackupFailureSentences.whatIsWrong(
            with: BackupFailureSentences.which(name: name, writtenAt: writtenAt, readOn: today),
            failures: failures) + ["Today's backup is fine."])
            .joined(separator: " ")
    }

    /// The kinds a launch that OPENS the store has disproved (ovation#503): each
    /// is raised by a step above that refuses to open, so reaching the open is
    /// that step measuring again and passing.
    static let clearedByAnOpen: Set<ProblemKind> = [
        .foreignStore, .storeIsNotADatabase, .unreadableStore, .unidentifiableStore,
        .storeFromANewerVersion, .storeVersionUnreadable,
    ]

    static let clearedByASeed: Set<ProblemKind> = [.startingDataNotSeeded, .laterServiceTypesNotAdded]

    /// The kinds a backup TAKEN has disproved (ovation#503), beside the no folder
    /// notice, which was already cleared the same way.
    ///
    /// A backup the launch stopped waiting for is among them (ovation#507): the
    /// abandoned copy usually finishes, and the next launch finding today's archive
    /// is that backup measured again and present.
    static let clearedByABackup: Set<ProblemKind> = [
        .backupCouldNotBeWritten, .backupFailed, .backupStillRunning,
    ]

    /// What happens without a backup from today, which decides how the notice
    /// ends (ovation#505). The CAUSE is the same sentence either way; what differs
    /// is whether the store was opened, and a notice may only say nothing is lost
    /// on the path that knows the store was not rewritten (L11, L680).
    enum WithoutABackup: Equatable {
        case openedAnyway
        case refusedTheUpgrade
    }

    static func sentence(for noBackup: (kind: ProblemKind, cause: String),
                         then: WithoutABackup) -> String {
        switch then {
        case .openedAnyway:
            // THE NO FOLDER NOTICE IS WHOLE AS IT STANDS. It is a standing
            // condition rather than a failure of this launch (ovation#262): it says
            // what is not happening and where the remedy is, and on an ordinary
            // open nothing was attempted that could have been lost.
            if noBackup.kind == .backupFolderNotChosen { return noBackup.cause }
            return noBackup.cause + " Ovation opened anyway, so nothing is lost, "
                + "but there is no backup from today."
        case .refusedTheUpgrade:
            return noBackup.cause + " This version of Ovation has to upgrade your data before "
                + "it can open it, and it will not do that without a backup, so it has not "
                + "opened. Nothing has been changed. Once a backup can be taken, open Ovation "
                + "again and it will back up and then upgrade."
        }
    }

    /// A KIND AND A SENTENCE, not a sentence alone (ovation#229), for the launch
    /// that opens anyway.
    ///
    /// ovation#87 asked for two labels, not one, and distinct sentences under ONE
    /// kind is not two labels: `ProblemsStore.raise` keys a record on kind plus
    /// subject and overwrites its sentence, so two backup conditions true in one
    /// launch were one record whose text was whichever spoke last (L53, L260).
    ///
    /// The person reading these does different things about each: a write that
    /// could not happen is about reaching the folder, a verification that failed
    /// is about what landed in it, and a required member missing is about the data
    /// directory rather than the backup folder at all.
    static func backupCondition(for error: Error) -> (kind: ProblemKind, sentence: String) {
        let cause = backupCause(for: error)
        return (cause.kind, sentence(for: cause, then: .openedAnyway))
    }

    /// WHAT RETENTION COULD NOT DO, as a kind and a sentence, or nil when it did
    /// everything it decided to (ovation#583).
    ///
    /// Both kinds were declared for ovation#227 and raised by nothing, so a folder
    /// where deletions fail grew with nothing said, and a rotation that could not
    /// judge anything was indistinguishable from one that had nothing to remove
    /// (L90, L98). Each sentence starts from today's backup being taken, because
    /// it was, and a notice reading like the backups are broken sends Dan to the
    /// wrong place (L11).
    static func retentionCondition(for retention: BackupService.Retention)
        -> (kind: ProblemKind, sentence: String)? {
        switch retention {
        case .couldNotRun(let detail):
            return (.retentionCouldNotRun,
                    "Today's backup was taken, but Ovation could not tidy the backup folder "
                        + "afterwards: \(detail) Nothing was removed, so older backups are kept "
                        + "until the folder can be read.")
        case .ran(let outcome) where outcome.refusedOnAShortRead:
            return (.retentionCouldNotRun,
                    "Today's backup was taken, but the backup folder could not be listed "
                        + "completely afterwards, so Ovation removed nothing from it. Deleting "
                        + "from a partial list could remove backups that are still wanted.")
        case .ran(let outcome) where !outcome.couldNotDelete.isEmpty:
            let names = outcome.couldNotDelete.joined(separator: ", ")
            let one = outcome.couldNotDelete.count == 1
            return (.archiveCouldNotBeRemoved,
                    "Today's backup was taken, but Ovation could not delete "
                        + (one ? "an old backup" : "\(outcome.couldNotDelete.count) old backups")
                        + " it had decided to remove: \(names). "
                        + (one ? "It is" : "They are")
                        + " still in the backup folder, which keeps growing until "
                        + (one ? "it" : "they") + " can be deleted.")
        case .ran:
            return nil
        }
    }

    /// The retention kinds a rotation that RAN has measured again and found clear
    /// (ovation#583), so they end when their cause does rather than waiting to be
    /// dismissed (L152). A rotation that could not judge clears nothing.
    static func clearedByRetention(_ retention: BackupService.Retention) -> Set<ProblemKind> {
        guard case .ran(let outcome) = retention, !outcome.refusedOnAShortRead else { return [] }
        return outcome.couldNotDelete.isEmpty
            ? [.archiveCouldNotBeRemoved, .retentionCouldNotRun]
            : [.retentionCouldNotRun]
    }

    /// Which kind, and what went wrong, without saying what happened next.
    static func backupCause(for error: Error) -> (kind: ProblemKind, cause: String) {
        switch error {
        case BackupError.noFolderChosen:
            // A STANDING CONDITION, not a failure of this launch (ovation#262). It
            // is raised under the kind that choosing a folder and a launch that
            // backs up both resolve, so the notice ends when its cause does. It
            // names where the answer is, because a standing notice with no remedy
            // in it is one Dan can only dismiss (L111).
            return (.backupFolderNotChosen,
                    "No backup folder has been chosen yet, so Ovation is not backing up. "
                        + "Choose one in Ovation's Settings, under Backups.")
        case BackupError.thisBuildDoesNotBackUp:
            return (.backupNotTakenByThisBuild, "This build of Ovation never backs up.")
        case BackupError.couldNotWrite(let detail):
            // The detail carries the CAUSE where the thrower had one, because a
            // volume that is gone, a disk that is full and a permission macOS
            // withdrew need three different actions and rendered one sentence
            // until now (L11).
            return (.backupCouldNotBeWritten, "The backup could not be written to \(detail).")
        case BackupError.stillRunning(let after):
            // WHAT WAS MEASURED, AND NOTHING ABOUT OPENING (ovation#507). Whether
            // the launch then opened or refused is said by `sentence(for:then:)`,
            // and it differs; this sentence used to say "and opened" on the launch
            // that went on to say it had not.
            return (.backupStillRunning,
                    "Today's backup was still running after \(Self.seconds(after)), so "
                        + "Ovation stopped waiting for it. It may still finish, and the next "
                        + "launch will find it if it does.")
        case BackupError.requiredMemberMissing(let path):
            return (.backupCouldNotBeWritten,
                    "The backup was refused because \(path) is missing from the data folder.")
        case BackupError.verificationFailed:
            return (.backupFailed,
                    "The backup was written and did NOT verify, so it is not a backup. "
                        + "It has been kept as the evidence of what went wrong.")
        default:
            return (.backupFailed, "The backup did not complete: \(error.localizedDescription).")
        }
    }

    /// A wait as Dan reads it: whole seconds, never "12.0 seconds".
    static func seconds(_ duration: Duration) -> String {
        let whole = duration.components.seconds
        return whole == 1 ? "1 second" : "\(whole) seconds"
    }

    /// One verdict, one kind. The four already exist for exactly this, and a
    /// single collapsed "could not open the store" would lose the distinction
    /// the guard went to the trouble of measuring (L11).
    private func kind(for verdict: StoreSchemaGuard.Verdict) -> ProblemKind {
        switch verdict {
        case .foreign: return .foreignStore
        case .notADatabase: return .storeIsNotADatabase
        case .unreadable: return .unreadableStore
        case .unidentifiable: return .unidentifiableStore
        case .fromANewerVersion: return .storeFromANewerVersion
        case .versionUnreadable: return .storeVersionUnreadable
        case .noStoreFile, .empty, .ovation: return .unidentifiableStore
        }
    }
}
