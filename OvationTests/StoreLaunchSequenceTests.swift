import Foundation
import SQLite3
import SwiftData
import Testing

/// Plan 1.2, ovation#88. The four steps in order: identify, checkpoint, back up,
/// then open.
///
/// WHY A SEQUENCE RATHER THAN FOUR CALLS. ovation#52 built the identify step and
/// ovation#57 built the backup step, and both closed with nothing running them,
/// so `StoreSchemaGuard` was written, tested, and called by NOTHING. A refusal
/// that runs nowhere is not a safeguard, and every check in it read as one
/// (L3, L98). The ordering is the requirement: each step exists to protect the
/// one after it, so a sequence that runs them in the wrong order, or that
/// carries on past a refusal, has the parts and none of the protection.
@MainActor
struct StoreLaunchSequenceTests {

    // MARK: the order is the requirement

    @Test("a clean launch runs all four steps, in order, and opens")
    func theHappyPathRunsEverything() async throws {
        let world = try World()

        let outcome = await world.sequence.run(now: world.instant)

        #expect(outcome == .opened)
        #expect(world.recorder.steps == ["identify", "checkpoint", "prepare", "backup", "currency", "reverify", "open", "version", "seed", "import-clients", "export-notices"])
        #expect(world.store.open.isEmpty)
    }

    @Test("a foreign store REFUSES, and nothing after the identify step runs")
    func aForeignStoreStopsTheSequence() async throws {
        // The failure the guard exists for, and the reason the order matters.
        // Core Data does not throw on a foreign file: it creates its missing
        // tables inside whatever it is handed and opens what looks like an empty
        // store, destroying the other app's data. Checkpointing or backing up
        // first would also be writing to a file that is not ours.
        let world = try World(foreignStore: true)

        let outcome = await world.sequence.run(now: world.instant)

        guard case .refused = outcome else {
            Issue.record("a foreign store was not refused, it returned \(outcome)")
            return
        }
        #expect(world.recorder.steps == ["identify"])
        #expect(world.store.open.contains { $0.kind == .foreignStore })
    }

    @Test("the refusal says what was found and that nothing was touched")
    func theRefusalIsSpecific() async throws {
        let world = try World(foreignStore: true)

        _ = await world.sequence.run(now: world.instant)

        let problem = try #require(world.store.open.first { $0.kind == .foreignStore })
        // A message may claim only what its check actually measured (L11), and
        // the claim that nothing was touched is only true because the sequence
        // stops here rather than after the backup.
        #expect(problem.sentence.contains("Nothing has been opened or changed."))
    }

    @Test("a checkpoint that could not complete stops the sequence BEFORE the backup")
    func aFailedCheckpointStopsTheBackup() async throws {
        // This is the whole reason the checkpoint sits where it does. Backing up
        // a store whose log still holds the rows produces an archive that
        // restores an empty database and verifies clean, so carrying on past a
        // failed checkpoint would manufacture exactly the reassuring corrupt
        // backup the verification cannot see (L63).
        let world = try World(checkpoint: { _ in .failed(detail: "a reader is holding it open") })

        let outcome = await world.sequence.run(now: world.instant)

        guard case .refused = outcome else {
            Issue.record("a failed checkpoint did not stop the sequence, it returned \(outcome)")
            return
        }
        #expect(world.recorder.steps == ["identify", "checkpoint"])
        #expect(!world.recorder.steps.contains("backup"))
    }

    @Test("a first launch with no store yet checkpoints nothing and still opens")
    func aFirstLaunchIsOrdinary() async throws {
        // A fresh install has no store. Treating that as a failed checkpoint
        // would raise a problem on every first run, which is a guard firing on
        // the commonest case rather than the dangerous one (L11).
        let world = try World(withStore: false)

        let outcome = await world.sequence.run(now: world.instant)

        #expect(outcome == .opened)
        #expect(world.store.open.isEmpty)
    }

    @Test("a first launch with no store yet does not attempt a backup at all")
    func aFirstLaunchDoesNotBackUp() async throws {
        // ovation#137. `Ovation.store` is a REQUIRED member, so a backup taken
        // before the store exists throws `requiredMemberMissing` and the sequence
        // raises "the backup was refused because Ovation.store is missing" about
        // a database that has simply never been created. That fires on the one
        // launch where a person is most likely to conclude the app is broken.
        //
        // A first launch has nothing to back up, which is a state rather than a
        // failure, so the step does not run. The distinction comes from the
        // CHECKPOINT's own `noStoreFile`, the measurement the sequence has
        // already taken, rather than from a second existence check that could
        // disagree with it (L70).
        //
        // The backup here throws the real error, so a sequence that still called
        // it would fail this rather than pass on a lenient seam.
        let world = try World(withStore: false,
                              backup: { _ in throw BackupError.requiredMemberMissing("Ovation.store") })

        let outcome = await world.sequence.run(now: world.instant)

        #expect(outcome == .opened)
        #expect(!world.recorder.steps.contains("backup"))
        #expect(world.recorder.steps == ["identify", "checkpoint", "open", "version", "seed", "import-clients", "export-notices"])
        #expect(world.store.open.isEmpty)
    }

    @Test("a store that IS there and cannot be backed up still says so")
    func aMissingMemberBesideAStoreIsStillRaised() async throws {
        // The positive control for the test above, and the case it must not
        // swallow. A required member missing while the store is present is the
        // genuinely alarming one: something was deleted from the data folder.
        // Without this, a change that simply stopped backing up would pass
        // (L159, L98).
        let world = try World(backup: { _ in throw BackupError.requiredMemberMissing("documents") })

        _ = await world.sequence.run(now: world.instant)

        #expect(world.recorder.steps.contains("backup"))
        // RETARGETED IN ovation#229, NOT DELETED. This asserted `.backupFailed`
        // for every backup failure, which was the defect: one kind meant one
        // record whose sentence was whichever condition spoke last (L53, L430).
        // The claim is unchanged; the kind it names is the one that now carries
        // this cause.
        let problem = try #require(world.store.open.first { $0.kind == .backupCouldNotBeWritten })
        #expect(problem.sentence.contains("documents"))
    }

    // MARK: a failed backup is reported, and does not lock Dan out

    @Test("a backup that fails is RAISED but the app still opens")
    func aFailedBackupIsReportedNotFatal() async throws {
        // Deliberate, and the reason is stated because the opposite is also
        // defensible. Refusing to open would leave Dan unable to invoice
        // because a folder on a Synology was unreachable, which is a worse
        // failure than the one being guarded against. So it is reported.
        //
        // THIS IS AN ORDINARY OPEN, the same version, so nothing is rewritten.
        // An open that would upgrade the store is the case where opening without
        // a backup can lose data, and that one REFUSES (ovation#505, below).
        let world = try World(backup: { _ in throw BackupError.couldNotWrite("Backups") })

        let outcome = await world.sequence.run(now: world.instant)

        #expect(outcome == .opened)
        // RETARGETED IN ovation#229, NOT DELETED. This asserted `.backupFailed`
        // for every backup failure, which was the defect: one kind meant one
        // record whose sentence was whichever condition spoke last (L53, L430).
        // The claim is unchanged; the kind it names is the one that now carries
        // this cause.
        #expect(world.store.open.contains { $0.kind == .backupCouldNotBeWritten })
        #expect(world.recorder.steps == ["identify", "checkpoint", "prepare", "backup", "currency", "reverify", "open", "version", "seed", "import-clients", "export-notices"])
    }

    @Test("the backup failure names which half failed")
    func theBackupFailureNamesItsHalf() async throws {
        // ovation#87 asks for two labels, not one: an archive that could not be
        // WRITTEN and one that was written and did not VERIFY are different
        // failures needing different sentences (L11).
        let world = try World(backup: { _ in throw BackupError.couldNotWrite("Backups") })

        _ = await world.sequence.run(now: world.instant)

        // RETARGETED IN ovation#229, NOT DELETED. This asserted `.backupFailed`
        // for every backup failure, which was the defect: one kind meant one
        // record whose sentence was whichever condition spoke last (L53, L430).
        // The claim is unchanged; the kind it names is the one that now carries
        // this cause.
        let problem = try #require(world.store.open.first { $0.kind == .backupCouldNotBeWritten })
        #expect(problem.sentence.lowercased().contains("could not be written"))
    }

    // MARK: one kind per backup condition (ovation#229)

    /// `ProblemsStore.raise` keys a record on kind PLUS subject and OVERWRITES
    /// its sentence, so several backup conditions under one kind were ONE record
    /// whose text was whichever spoke last. Two backup conditions can be true in
    /// the same launch, and the second silently erased the first (L53, L260).
    /// Four sentences under one kind satisfies L11 and is not enough.
    @Test("an archive that could not be written and one that did not verify are different kinds")
    func theTwoBackupFailuresAreDifferentKinds() async throws {
        let couldNotWrite = try World(backup: { _ in
            throw BackupError.couldNotWrite("/Volumes/Backups")
        })
        _ = await couldNotWrite.sequence.run(now: couldNotWrite.instant)

        let didNotVerify = try World(backup: { _ in
            throw BackupError.verificationFailed([])
        })
        _ = await didNotVerify.sequence.run(now: didNotVerify.instant)

        #expect(couldNotWrite.store.open.contains { $0.kind == .backupCouldNotBeWritten })
        #expect(!couldNotWrite.store.open.contains { $0.kind == .backupFailed })
        #expect(didNotVerify.store.open.contains { $0.kind == .backupFailed })
        #expect(!didNotVerify.store.open.contains { $0.kind == .backupCouldNotBeWritten })
    }

    /// THE CASE THAT PROVES IT MATTERS. Two conditions raised in one launch must
    /// leave TWO open problems, not one. Under a single kind the second call
    /// overwrote the first and the panel showed one card.
    @Test("two backup conditions in one launch leave two problems, not one")
    func twoConditionsLeaveTwoProblems() async throws {
        let world = try World(backup: { _ in throw BackupError.couldNotWrite("/Volumes/Backups") })

        _ = await world.sequence.run(now: world.instant)
        // The second condition, raised the way a later phase will raise it.
        _ = world.store.raise(kind: .backupsAreStale, subject: world.storeURL.path,
                              sentence: "The newest archive is older than your data.",
                              now: world.instant, ifOpenAndRead: .showAgain)

        let backupProblems = world.store.open.filter { $0.kind.rawValue.hasPrefix("backup.") }
        #expect(backupProblems.count == 2)
    }

    /// A REFUSAL MAY CLAIM ONLY WHAT IT MEASURED (L11). `BackupService` threw
    /// `couldNotWrite(path)` with the underlying error discarded, so a volume that
    /// is gone, a disk that is full and a permission macOS withdrew rendered one
    /// sentence. Those are the three likeliest causes on this configuration and
    /// they need three different actions.
    @Test("a write failure carries the cause it was given")
    func aWriteFailureCarriesItsCause() async throws {
        let world = try World(backup: { _ in
            throw BackupError.couldNotWrite("/Volumes/Backups: the volume is not mounted")
        })

        _ = await world.sequence.run(now: world.instant)

        let problem = try #require(world.store.open.first { $0.kind == .backupCouldNotBeWritten })
        #expect(problem.sentence.contains("the volume is not mounted"))
    }

    /// THE STANDING CONDITION HAS AN EXIT. `ProblemsStore` never retracts on its
    /// own, `raise` clears `acknowledgedAt`, and the presenter shows the oldest
    /// first, so a condition re-raised on every launch sits at the head of the
    /// queue for ever and pushes every more urgent notice behind it. It is
    /// resolved when a folder is chosen.
    @Test("the standing no folder condition is resolved once a folder exists")
    func theStandingConditionIsResolvable() async throws {
        let world = try World()
        let raised = world.store.raise(
            kind: .backupFolderNotChosen, subject: "backups",
            sentence: "No backup folder has been chosen yet.", now: world.instant, ifOpenAndRead: .showAgain)
        #expect(world.store.open.contains { $0.id == raised.id })

        let resolved = world.store.resolve(raised.id,
                                           because: "a backup folder was chosen",
                                           now: world.instant)

        #expect(resolved)
        #expect(!world.store.open.contains { $0.id == raised.id })
    }

    /// A FOLDER THAT COULD NOT BE READ IS REPORTED (ovation#228). It is not a
    /// skip: "there is no archive for today" and "I could not look" are the same
    /// silence otherwise, and the silence is the one that means no backups are
    /// happening at all (L98).
    @Test("a backup folder that cannot be read is reported and the app still opens")
    func anUnreachableFolderIsReported() async throws {
        let world = try World(backup: { _ in
            .folderUnreachable("/Volumes/Backups: the volume is not mounted")
        })

        let outcome = await world.sequence.run(now: world.instant)

        #expect(outcome == .opened)
        let problem = try #require(world.store.open.first { $0.kind == .backupCouldNotBeWritten })
        #expect(problem.sentence.contains("the volume is not mounted"))
    }

    /// A SKIP SAYS NOTHING, which is the commonest case: a second launch on the
    /// same day. A notice there is one Dan learns to click past, and then the
    /// ones that matter go past with it (L36).
    @Test("a backup already taken today raises nothing")
    func aSkipRaisesNothing() async throws {
        let world = try World(backup: { _ in
            .alreadyTakenToday(URL(fileURLWithPath: "/dev/null"))
        })

        _ = await world.sequence.run(now: world.instant)

        #expect(!world.store.open.contains { $0.kind.rawValue.hasPrefix("backup.") })
    }

    /// THE STANDING CONDITION CLEARS ITSELF AT LAUNCH, not only when the Settings
    /// pane happens to be used (L33). The pane does two writes, remembering the
    /// folder and resolving the notice, and anything between them leaves the
    /// folder set and the notice open FOR EVER, because nothing else retracts it
    /// and `ProblemsStore` never retracts on its own. A launch that took a backup
    /// is proof a folder exists, so it settles the question every time rather
    /// than once.
    @Test("a launch that backed up clears any standing no folder notice")
    func aBackupClearsTheStandingCondition() async throws {
        let world = try World()
        _ = world.store.raise(kind: .backupFolderNotChosen, subject: "backups",
                              sentence: "No backup folder has been chosen yet.",
                              now: world.instant, ifOpenAndRead: .showAgain)

        _ = await world.sequence.run(now: world.instant)

        #expect(!world.store.open.contains { $0.kind == .backupFolderNotChosen })
    }

    /// AND A LAUNCH WHOSE BACKUP FAILED LEAVES IT STANDING, because a failure is
    /// no proof a folder exists (L98).
    ///
    /// REWRITTEN IN ovation#262, NOT DELETED. It threw
    /// `couldNotWrite("no backup folder has been chosen yet")`, the exact mislabel
    /// the app threw, and raised the notice by hand first, so it passed while
    /// nothing in the app ever raised that notice. Its claim is that a failed
    /// backup must not settle the no folder question, so a genuine write failure
    /// now drives it (L430).
    @Test("a launch whose backup failed leaves the standing no folder notice alone")
    func aFailedBackupLeavesTheStandingCondition() async throws {
        let world = try World(backup: { _ in
            throw BackupError.couldNotWrite("/Volumes/Backups: the volume is not mounted")
        })
        _ = world.store.raise(kind: .backupFolderNotChosen, subject: "backups",
                              sentence: "No backup folder has been chosen yet.",
                              now: world.instant, ifOpenAndRead: .showAgain)

        _ = await world.sequence.run(now: world.instant)

        #expect(world.store.open.contains { $0.kind == .backupFolderNotChosen })
    }

    /// A LAUNCH WITH NO FOLDER RAISES THE NO FOLDER NOTICE (ovation#262).
    ///
    /// It raised a write failure instead, under a kind nothing resolves, so the
    /// notice from a first launch stayed open after a folder was chosen and after
    /// backups worked, while both places built to clear the no folder notice
    /// cleared a kind nothing ever raised.
    @Test("a launch with no folder chosen raises the no folder notice, not a write failure")
    func noFolderChosenRaisesItsOwnKind() async throws {
        let world = try World(backup: { _ in throw BackupError.noFolderChosen })

        let outcome = await world.sequence.run(now: world.instant)

        #expect(outcome == .opened)
        #expect(world.store.open.contains { $0.kind == .backupFolderNotChosen })
        #expect(!world.store.open.contains { $0.kind == .backupCouldNotBeWritten })
    }

    /// THE WHOLE LIFE OF THE NOTICE, raised and cleared by the app alone. Every
    /// earlier test raised this kind by hand before resolving it, which is exactly
    /// how a kind nothing in the app raised went unseen (L159).
    @Test("the no folder notice a launch raises is cleared by a later launch that backs up")
    func theNoFolderNoticeClearsOnceABackupIsTaken() async throws {
        let launches = LaunchCounter()
        let world = try World(backup: { _ in
            if launches.next() == 1 { throw BackupError.noFolderChosen }
            return .taken(URL(fileURLWithPath: "/dev/null"), retention: .ran(.init()))
        })

        let first = await world.sequence.run(now: world.instant)
        #expect(first == .opened)
        #expect(world.store.open.contains { $0.kind == .backupFolderNotChosen })

        // THE SECOND LAUNCH HAS TO HAVE OPENED for the last line to mean anything.
        // It was discarded, so a launch that REFUSED before it reached the backup
        // left the notice open and read as the notice failing to clear.
        //
        // AND IT IS A LATER LAUNCH, so the first one's container has let go
        // (ovation#279). Reproduced 2026-09-26, the whole suite repeated under a
        // load average of about 46: the second launch refused at CHECKPOINT with
        // "database is locked", on repetition 8, because the container the first
        // launch opened was still releasing the file. A real second launch is a
        // new process, and the old one's hold ended with it.
        #expect(await world.waitUntilTheStoreIsLetGo() == .checkpointed)
        let second = await world.sequence.run(now: world.instant.addingTimeInterval(86_400))
        #expect(second == .opened)
        #expect(!world.store.open.contains { $0.kind == .backupFolderNotChosen })
    }

    /// THE SENTENCE NAMES WHERE THE ANSWER IS. A standing notice carrying no remedy
    /// is one Dan can only dismiss (L111).
    @Test("the no folder notice says where to choose a folder")
    func theNoFolderNoticeNamesTheRemedy() {
        let condition = StoreLaunchSequence.backupCondition(for: BackupError.noFolderChosen)

        #expect(condition.kind == .backupFolderNotChosen)
        #expect(condition.sentence.contains("Settings"))
    }

    // MARK: an upgrade is never opened without a backup (ovation#505)

    /// Every way the backup step can come back without a backup, as the launch
    /// sees it. The folder that could not be read is an ANSWER rather than a
    /// throw, so it is in here as its own case rather than folded into the others.
    enum NoBackup: String, CaseIterable {
        case noFolderChosen, couldNotWrite, didNotVerify, memberMissing, folderUnreachable, gaveUp

        func attempt() throws -> BackupService.Attempt {
            switch self {
            case .noFolderChosen: throw BackupError.noFolderChosen
            case .couldNotWrite: throw BackupError.couldNotWrite("/Volumes/Backups: the disk is full")
            case .didNotVerify: throw BackupError.verificationFailed([])
            case .memberMissing: throw BackupError.requiredMemberMissing("Ovation.store.version")
            case .folderUnreachable: return .folderUnreachable("/Volumes/Backups: not mounted")
            case .gaveUp: return try LaunchBackupOutcome.attempt(from: .gaveUp(after: .seconds(5)))
            }
        }
    }

    /// THE OPEN THAT REWRITES THE FILE, with no copy of it anywhere. A migration
    /// rewrites the store in place, is the operation most able to lose rows, and
    /// once it has run the previous build cannot open the result (L267), so this
    /// is the one launch where the backup decides whether data is recoverable.
    /// Dan's decision, 2026-09-23: refuse, rather than open or copy it aside.
    @Test("an upgrade whose backup did not happen REFUSES, and the store is never opened",
          arguments: NoBackup.allCases)
    func anUpgradeWithoutABackupRefuses(failure: NoBackup) async throws {
        let world = try World(recordedVersion: Schema.Version(1, 0, 0),
                              runningVersion: Schema.Version(2, 0, 0),
                              backup: { _ in try failure.attempt() })

        let outcome = await world.sequence.run(now: world.instant)

        guard case .refused(let step, _) = outcome else {
            Issue.record("\(failure.rawValue): the launch opened, got \(outcome)")
            return
        }
        #expect(step == .backup)
        #expect(!world.recorder.steps.contains("open"), "\(failure.rawValue) opened the store")
        #expect(!world.recorder.steps.contains("version"))
        #expect(!world.recorder.steps.contains("seed"))
        // THE MARKER STILL SAYS WHAT WROTE THE STORE, because nothing did.
        #expect(StoreVersionMarker.read(besideStoreAt: world.storeURL) == .version(Schema.Version(1, 0, 0)))
    }

    /// WHAT IT SAYS: that nothing was changed, which is true this time, and never
    /// that nothing is lost, which is the sentence of the launch that opens (L11,
    /// L680).
    @Test("the refusal says the upgrade waits for a backup, and never that nothing is lost",
          arguments: NoBackup.allCases)
    func theRefusalSaysWhy(failure: NoBackup) async throws {
        let world = try World(recordedVersion: Schema.Version(1, 0, 0),
                              runningVersion: Schema.Version(2, 0, 0),
                              backup: { _ in try failure.attempt() })

        _ = await world.sequence.run(now: world.instant)

        let sentences = world.store.open.map(\.sentence)
        #expect(!sentences.isEmpty, "\(failure.rawValue) refused and said nothing")
        #expect(sentences.allSatisfy { !$0.contains("nothing is lost") },
                "\(failure.rawValue): \(sentences)")
        #expect(sentences.contains { $0.contains("upgrade") && $0.contains("Nothing has been changed") },
                "\(failure.rawValue): \(sentences)")
    }

    /// ovation#507. A BACKUP STILL RUNNING WHEN THE LAUNCH STOPPED WAITING is not a
    /// backup that could not be written: nothing refused, and it may yet finish.
    /// It has its own kind, and its sentence says what was measured and nothing
    /// about opening, because the launch decides that part and it differs (L11).
    @Test("a backup still running is its own notice, true whether the launch opened or refused")
    func aStillRunningBackupSaysSo() async throws {
        let refused = try World(recordedVersion: Schema.Version(1, 0, 0),
                                runningVersion: Schema.Version(2, 0, 0),
                                backup: { _ in throw BackupError.stillRunning(after: .seconds(12)) })
        let opened = try World(backup: { _ in throw BackupError.stillRunning(after: .seconds(12)) })

        _ = await refused.sequence.run(now: refused.instant)
        _ = await opened.sequence.run(now: opened.instant)

        for (world, path) in [(refused, "refused"), (opened, "opened")] {
            let notices = world.store.open.filter { $0.kind == .backupStillRunning }
            #expect(notices.count == 1, "\(path): \(world.store.open.map(\.kind))")
            let sentence = notices.first?.sentence ?? ""
            #expect(sentence.contains("12 seconds"), "\(path): \(sentence)")
            #expect(!sentence.contains("could not be written"), "\(path): \(sentence)")
            #expect(!world.store.open.contains { $0.kind == .backupCouldNotBeWritten })
        }
        let refusal = refused.store.open.first { $0.kind == .backupStillRunning }?.sentence ?? ""
        #expect(!refusal.contains("and opened"), "\(refusal)")
        #expect(refusal.contains("has not opened"), "\(refusal)")
    }

    /// AND THE LAUNCH THAT FINDS THAT BACKUP FINISHED CLEARS IT. The abandoned copy
    /// usually completes, so the next launch reads today's archive as already
    /// taken, which is the backup measured again and present (L152).
    @Test("a still running notice is resolved by the launch that finds today's backup")
    func aStillRunningNoticeClearsOnceTheBackupIsThere() async throws {
        let world = try World(backup: { _ in .alreadyTakenToday(URL(fileURLWithPath: "/dev/null")) })
        _ = world.store.raise(kind: .backupStillRunning, subject: world.storeURL.path,
                              sentence: "an earlier launch stopped waiting", now: world.instant, ifOpenAndRead: .showAgain)

        _ = await world.sequence.run(now: world.instant.addingTimeInterval(60))

        #expect(!world.store.open.contains { $0.kind == .backupStillRunning })
    }

    /// THE KIND IS THE CAUSE'S, so the notice ends when its cause does. A refusal
    /// under a kind of its own would be one nothing ever resolves, and the launch
    /// that finally backs up would leave it standing over a working app (L152).
    @Test("a refused upgrade's notice clears itself on the launch that backs up and upgrades")
    func aRefusedUpgradeClearsOnceBackedUp() async throws {
        let launches = LaunchCounter()
        let world = try World(recordedVersion: Schema.Version(1, 0, 0),
                              runningVersion: Schema.Version(2, 0, 0),
                              backup: { _ in
            if launches.next() == 1 { throw BackupError.noFolderChosen }
            return .taken(URL(fileURLWithPath: "/dev/null"), retention: .ran(.init()))
        })

        let first = await world.sequence.run(now: world.instant)
        #expect(first != .opened)
        #expect(world.store.open.contains { $0.kind == .backupFolderNotChosen })

        // A later launch, for the same reason as the no folder test (ovation#279).
        // The first refused before opening anything, so nothing should be held,
        // and asking costs one checkpoint.
        #expect(await world.waitUntilTheStoreIsLetGo() == .checkpointed)
        let second = await world.sequence.run(now: world.instant.addingTimeInterval(86_400))
        #expect(second == .opened)
        #expect(!world.store.open.contains { $0.kind == .backupFolderNotChosen })
        #expect(StoreVersionMarker.read(besideStoreAt: world.storeURL) == .version(Schema.Version(2, 0, 0)))
    }

    @Test("an upgrade whose backup was taken opens and upgrades")
    func anUpgradeWithABackupOpens() async throws {
        let world = try World(recordedVersion: Schema.Version(1, 0, 0),
                              runningVersion: Schema.Version(2, 0, 0))

        let outcome = await world.sequence.run(now: world.instant)

        #expect(outcome == .opened)
        #expect(world.store.open.isEmpty)
    }

    // MARK: an upgrade takes its own backup, whatever today already has (ovation#592)

    /// WHAT EACH KIND OF OPEN ASKS FOR. On 2026-09-27 the installed app upgraded
    /// Dan's store at 16:45 on the strength of a 10:59 backup, so nothing written
    /// in between was in any copy from before the rewrite. An upgrade asks for a
    /// backup of the store as it is now; an ordinary open keeps once a day.
    @Test("an upgrade asks for a backup taken now, and an ordinary open for today's")
    func eachOpenAsksForItsOwnBackup() async throws {
        let upgrade = try World(recordedVersion: Schema.Version(1, 0, 0),
                                runningVersion: Schema.Version(2, 0, 0))
        let ordinary = try World()

        _ = await upgrade.sequence.run(now: upgrade.instant)
        _ = await ordinary.sequence.run(now: ordinary.instant)

        #expect(upgrade.recorder.demands == [.beforeARewrite])
        #expect(ordinary.recorder.demands == [.onceToday])
    }

    /// FAIL CLOSED ON THE SEAM'S ANSWER (L42). An upgrade handed today's earlier
    /// backup has no copy of what was written since it, which is exactly the loss
    /// ovation#505 exists to prevent, so it refuses as it would with no backup.
    @Test("an upgrade answered with an earlier backup from today REFUSES, and the store is never opened")
    func anUpgradeAnsweredWithTodaysEarlierBackupRefuses() async throws {
        let world = try World(recordedVersion: Schema.Version(1, 0, 0),
                              runningVersion: Schema.Version(2, 0, 0),
                              backup: { _ in .alreadyTakenToday(URL(fileURLWithPath: "/dev/null")) })

        let outcome = await world.sequence.run(now: world.instant)

        guard case .refused(let step, let detail) = outcome else {
            Issue.record("the launch upgraded on this morning's backup, got \(outcome)")
            return
        }
        #expect(step == .backup)
        #expect(detail.contains("Nothing has been changed"), "\(detail)")
        #expect(!world.recorder.steps.contains("open"))
        #expect(StoreVersionMarker.read(besideStoreAt: world.storeURL) == .version(Schema.Version(1, 0, 0)))
    }

    /// THE ISSUE'S OWN CASE, THROUGH THE REAL BACKUP SERVICE. A store with a
    /// backup from this morning and work written since, opened by a build that
    /// upgrades it, gets a new backup holding that work before anything opens.
    @Test("a store backed up this morning and written since gets a new backup before an upgrade opens it")
    func aSameDayBackupOlderThanTheStoreIsNotEnough() async throws {
        // The archives each hold a copy of the store, so their folder is the
        // helper's to delete. The file it names inside is never written.
        try await ScratchStore.with("launch-backups") { unused in
            let backups = unused.deletingLastPathComponent()
            // The data directory is the World's, which exists only once it is built,
            // so the step reads it from here. A service is built per call, as the
            // app builds one per launch.
            let dataDirectory = DataDirectoryBox()
            let world = try World(recordedVersion: Schema.Version(1, 0, 0),
                                  runningVersion: Schema.Version(2, 0, 0),
                                  backupAsked: { now, demand in
                guard let data = dataDirectory.url else { throw FixtureFailure.noDataDirectory }
                return try Self.backupService(of: data, into: backups).attemptBackup(demand, now: now)
            })
            dataDirectory.url = world.directory
            try DataDirectory.prepare(world.directory)
            let service = Self.backupService(of: world.directory, into: backups)

            // This morning's backup, then the afternoon's work written after it.
            let morning = try service.takeBackup(now: world.instant).archive
            let schema = Schema([Client.self])
            do {
                let container = try ModelContainer(
                    for: schema, configurations: ModelConfiguration(schema: schema, url: world.storeURL))
                let context = ModelContext(container)
                context.insert(Client(name: "Riverside Chorale", taxStatus: .exempt))
                try context.save()
            }
            #expect(await world.waitUntilTheStoreIsLetGo() == .checkpointed)
            let afternoon = try Data(contentsOf: world.storeURL)
            #expect(try Data(contentsOf: morning.appending(path: "Ovation.store")) != afternoon,
                    "the afternoon's work has to be missing from the morning backup for this to prove anything")

            let outcome = await world.sequence.run(now: world.instant.addingTimeInterval(6 * 3600))

            #expect(outcome == .opened)
            let archives = try service.archives()
            #expect(archives.count == 2, "\(archives.map(\.lastPathComponent))")
            let fresh = try #require(archives.last)
            #expect(fresh != morning)
            #expect(try Data(contentsOf: fresh.appending(path: "Ovation.store")) == afternoon,
                    "the upgrade's backup holds the store as it was just before the rewrite")
        }
    }

    /// A BUILD THAT NEVER BACKS UP UPGRADES ANYWAY, AND SAYS SO (Dan, 2026-09-23).
    /// The Debug build's store is throwaway by decision (2026-09-11) and it can
    /// never take a backup, so refusing would stop it opening after every schema
    /// change for ever. What it must not do is claim nothing is lost.
    @Test("a build that never backs up upgrades, and says it did so without a backup")
    func aBuildThatNeverBacksUpUpgrades() async throws {
        let world = try World(recordedVersion: Schema.Version(1, 0, 0),
                              runningVersion: Schema.Version(2, 0, 0),
                              backup: { _ in throw BackupError.thisBuildDoesNotBackUp })

        let outcome = await world.sequence.run(now: world.instant)

        #expect(outcome == .opened)
        let problem = try #require(world.store.open.first { $0.kind == .backupNotTakenByThisBuild })
        #expect(problem.sentence.contains("upgrade"))
        #expect(!problem.sentence.contains("nothing is lost"))
        #expect(!world.store.open.contains { $0.kind == .backupFolderNotChosen },
                "this build cannot be given a folder, so it must not be told to choose one")
    }

    /// AND ON AN ORDINARY OPEN IT SAYS NOTHING: never backing up is what the build
    /// is for, and a notice on every launch is one nobody reads (L36).
    @Test("a build that never backs up raises nothing on an ordinary open")
    func aBuildThatNeverBacksUpIsQuiet() async throws {
        let world = try World(backup: { _ in throw BackupError.thisBuildDoesNotBackUp })

        let outcome = await world.sequence.run(now: world.instant)

        #expect(outcome == .opened)
        #expect(world.store.open.isEmpty)
    }

    /// NOTHING RECORDED WHICH BUILD WROTE IT, so opening may rewrite it, and it is
    /// treated as the case that can (L648).
    @Test("a store whose version cannot be told is not opened without a backup")
    func anUnknownVersionIsTreatedAsAnUpgrade() async throws {
        let world = try World(recordedVersion: nil,
                              backup: { _ in throw BackupError.noFolderChosen })

        let outcome = await world.sequence.run(now: world.instant)

        #expect(outcome != .opened)
        #expect(!world.recorder.steps.contains("open"))
    }

    /// AND THE ORDINARY OPEN IS UNCHANGED: the same version, nothing rewritten, so
    /// a folder on a Synology being unreachable must not stop Dan invoicing.
    @Test("an open that upgrades nothing still opens when the backup did not happen",
          arguments: NoBackup.allCases)
    func anOrdinaryOpenStillOpens(failure: NoBackup) async throws {
        let world = try World(backup: { _ in try failure.attempt() })

        let outcome = await world.sequence.run(now: world.instant)

        #expect(outcome == .opened, "\(failure.rawValue)")
    }

    // MARK: what a launch proves, it clears (ovation#503)

    /// A LAUNCH THAT OPENS THE STORE HAS PROVED THE OLD REFUSAL WRONG. A store that
    /// would not open raised `store.unreadable`; the next launch opened it, and the
    /// entry stayed on the list word for word behind the working app, because
    /// nothing a launch does resolves anything (L152, L269).
    @Test("a store refusal from an earlier launch is resolved by the launch that opens the store")
    func anOpenResolvesAnEarlierStoreRefusal() async throws {
        let world = try World()
        for kind in [ProblemKind.unreadableStore, .unidentifiableStore, .storeVersionUnreadable,
                     .storeFromANewerVersion, .foreignStore, .storeIsNotADatabase] {
            _ = world.store.raise(kind: kind, subject: world.storeURL.path,
                                  sentence: "an earlier launch refused", now: world.instant, ifOpenAndRead: .showAgain)
        }

        let outcome = await world.sequence.run(now: world.instant.addingTimeInterval(60))

        #expect(outcome == .opened)
        #expect(world.store.open.isEmpty, "\(world.store.open.map(\.kind))")
    }

    /// THE CONTROL: a launch that refuses leaves them standing, because it proved
    /// nothing, and the one it raises now is the current answer (L159).
    @Test("a launch that refuses resolves nothing")
    func aRefusalResolvesNothing() async throws {
        let world = try World(checkpoint: { _ in .failed(detail: "database is locked") })
        _ = world.store.raise(kind: .foreignStore, subject: world.storeURL.path,
                              sentence: "an earlier launch refused", now: world.instant, ifOpenAndRead: .showAgain)

        _ = await world.sequence.run(now: world.instant.addingTimeInterval(60))

        #expect(world.store.open.contains { $0.kind == .foreignStore })
    }

    /// A BACKUP TAKEN ANSWERS "THE BACKUP COULD NOT BE WRITTEN" the way it already
    /// answers "no folder chosen": the condition was measured again and is clear.
    @Test("a backup taken resolves an earlier backup that could not be written or did not verify")
    func aBackupResolvesEarlierBackupFailures() async throws {
        let world = try World()
        _ = world.store.raise(kind: .backupCouldNotBeWritten, subject: world.storeURL.path,
                              sentence: "the disk was full", now: world.instant, ifOpenAndRead: .showAgain)
        _ = world.store.raise(kind: .backupFailed, subject: world.storeURL.path,
                              sentence: "did not verify", now: world.instant, ifOpenAndRead: .showAgain)

        _ = await world.sequence.run(now: world.instant.addingTimeInterval(86_400))

        #expect(!world.store.open.contains { $0.kind == .backupCouldNotBeWritten })
        #expect(!world.store.open.contains { $0.kind == .backupFailed })
    }

    /// Counts launches from inside the backup closure, so one fixture can play a
    /// launch with no folder and then a launch that backs up against ONE problems
    /// store.
    private final class LaunchCounter: @unchecked Sendable {
        private let lock = NSLock()
        private var count = 0
        func next() -> Int { lock.withLock { count += 1; return count } }
    }

    // MARK: something can say what is happening (ovation#246)

    /// THE WHOLE SEQUENCE RUNS BEFORE ANY WINDOW EXISTS, which is deliberate:
    /// identify, checkpoint, back up, and only then open, because opening is the
    /// risky moment. The consequence was that a launch had nowhere to say
    /// anything, so a slow backup and a failure to start looked identical, and
    /// Dan's standing rule wants started, still alive and failed to be three
    /// different things.
    ///
    /// IT REPORTS THE START OF EACH STEP, not the finish. A surface told only
    /// about completed steps says nothing during the one that is slow, which is
    /// the only one worth saying anything about.
    @Test("the launch says what it is doing, in the order it does it")
    func theLaunchReportsItsSteps() async throws {
        let world = try World()
        final class Seen: @unchecked Sendable { var steps: [StoreLaunchSequence.Step] = [] }
        let seen = Seen()
        var sequence = world.sequence
        sequence.onStep = { seen.steps.append($0) }

        _ = await sequence.run(now: world.instant)

        #expect(seen.steps.first == .identifying)
        // EACH STEP IS REPORTED ONCE. A duplicate is not cosmetic: the progress
        // surface restarts its "taking a while" clock on every step it is told
        // about, so a step reported twice resets the one signal that says a slow
        // step is still slow (ovation#246). Found by the push gate, which
        // noticed a second `onStep?(.readingClients)` an edit had left behind.
        #expect(seen.steps.count == Set(seen.steps).count,
                "a step was reported more than once: \(seen.steps)")
        let backingUp = try #require(seen.steps.firstIndex(of: .backingUp))
        let opening = try #require(seen.steps.firstIndex(of: .opening))
        // The backup must be reported before the open, because that is the order
        // that protects the store.
        #expect(backingUp < opening)
    }

    /// EVERY STEP HAS SOMETHING TO SAY, and it is about the DOMAIN rather than
    /// the interface: a person is told what Ovation is doing to their records,
    /// never what a function is called (L604).
    @Test("every step has a sentence, and none of them names a function")
    func everyStepHasASentence() {
        for step in StoreLaunchSequence.Step.allCases {
            #expect(!step.sentence.isEmpty, "\(step) has nothing to say")
            #expect(step.sentence.first?.isUppercase == true,
                    "\(step) does not read as a sentence: \(step.sentence)")
        }
    }

    /// A LAUNCH NOBODY IS WATCHING IS UNCHANGED. The reporting is optional, and
    /// every case in this file that predates it runs without one.
    @Test("a launch with nobody watching still opens")
    func aLaunchWithNoWatcherIsUnchanged() async throws {
        let world = try World()

        #expect(await world.sequence.run(now: world.instant) == .opened)
    }

    // MARK: are the backups behind the data (ovation#230)

    @Test("a folder holding no backups at all is said out loud")
    func anEmptyFolderIsSaid() async throws {
        let world = try World(backupCurrency: { _ in .noArchivesAtAll })

        _ = await world.sequence.run(now: world.instant)

        #expect(world.store.open.contains { $0.kind == .backupFolderIsEmpty })
    }

    @Test("work that no backup has followed is said out loud, with both dates")
    func staleBackupsAreSaid() async throws {
        let worked = Date(timeIntervalSinceReferenceDate: 800_000_000)
        let world = try World(backupCurrency: { _ in
            .stale(newestArchive: worked.addingTimeInterval(-3 * 86_400), dataChangedOn: worked)
        })

        _ = await world.sequence.run(now: world.instant)

        let problem = try #require(world.store.open.first { $0.kind == .backupsAreStale })
        #expect(problem.sentence.contains(BusinessCalendar.dayKey(for: worked)))
    }

    /// COULD NOT TELL IS NOT FINE (L98). A check that cannot measure must not
    /// report a pass, and it must not claim staleness either, which is something
    /// it did not measure (L11).
    @Test("backups whose currency could not be judged say so, as their own thing")
    func currencyThatCouldNotBeJudgedIsSaid() async throws {
        let world = try World(backupCurrency: { _ in .cannotTell("the store's dates") })

        _ = await world.sequence.run(now: world.instant)

        #expect(world.store.open.contains { $0.kind == .backupCurrencyCouldNotBeJudged })
        #expect(!world.store.open.contains { $0.kind == .backupsAreStale })
    }

    /// AND A HEALTHY LAUNCH SAYS NOTHING, which is the commonest case by far
    /// (L36).
    @Test("backups that have kept up raise nothing")
    func currentBackupsRaiseNothing() async throws {
        let world = try World(backupCurrency: { _ in .current })

        _ = await world.sequence.run(now: world.instant)

        #expect(!world.store.open.contains { $0.kind.rawValue.hasPrefix("backup.") })
    }

    // MARK: what retention could not do is said (ovation#583)

    /// A rotation outcome carrying the failure a case is about, and nothing else.
    nonisolated private static func rotation(couldNotDelete: [String] = [],
                                 refusedOnAShortRead: Bool = false) -> BackupService.Retention {
        var outcome = BackupService.RotationOutcome()
        outcome.couldNotDelete = couldNotDelete
        outcome.refusedOnAShortRead = refusedOnAShortRead
        return .ran(outcome)
    }

    /// RAISED BY THE APP, NOT BY THE TEST (L159). Both kinds were declared for
    /// ovation#227 and nothing raised either, so a folder where deletions fail
    /// grew with nothing said.
    @Test("an archive retention decided to remove and could not is said, by name")
    func aFailedRetentionDeletionIsSaid() async throws {
        let world = try World(backup: { _ in
            .taken(URL(fileURLWithPath: "/dev/null"),
                   retention: Self.rotation(couldNotDelete: ["Ovation-backup-2026-03-02-090000"]))
        })

        let outcome = await world.sequence.run(now: world.instant)

        #expect(outcome == .opened)
        let problem = try #require(world.store.open.first { $0.kind == .archiveCouldNotBeRemoved })
        #expect(problem.sentence.contains("Ovation-backup-2026-03-02-090000"))
        // TODAY'S BACKUP IS FINE, and the sentence says so, because a notice that
        // reads like the backups are broken sends Dan to the wrong place (L11).
        #expect(problem.sentence.hasPrefix("Today's backup was taken"))
        #expect(!world.store.open.contains { $0.kind == .retentionCouldNotRun })
        #expect(!world.store.open.contains { $0.kind == .backupFailed })
    }

    @Test("retention that could not read the backup folder is said, as its own kind")
    func retentionThatCouldNotRunIsSaid() async throws {
        let world = try World(backup: { _ in
            .taken(URL(fileURLWithPath: "/dev/null"),
                   retention: .couldNotRun("/Volumes/Backups could not be read."))
        })

        let outcome = await world.sequence.run(now: world.instant)

        #expect(outcome == .opened)
        let problem = try #require(world.store.open.first { $0.kind == .retentionCouldNotRun })
        #expect(problem.sentence.contains("/Volumes/Backups could not be read."))
        #expect(problem.sentence.contains("Nothing was removed"))
        #expect(!world.store.open.contains { $0.kind == .archiveCouldNotBeRemoved })
        #expect(!world.store.open.contains { $0.kind == .backupFailed })
        #expect(!world.store.open.contains { $0.kind == .backupCouldNotBeWritten })
    }

    /// A SHORT LISTING IS RETENTION THAT DID NOT RUN, not a clean one: nothing was
    /// judged, so nothing that should have gone went (L211, L98).
    @Test("a rotation refused on a short listing is retention that could not run")
    func aShortListingIsRetentionThatCouldNotRun() async throws {
        let world = try World(backup: { _ in
            .taken(URL(fileURLWithPath: "/dev/null"),
                   retention: Self.rotation(refusedOnAShortRead: true))
        })

        _ = await world.sequence.run(now: world.instant)

        let problem = try #require(world.store.open.first { $0.kind == .retentionCouldNotRun })
        #expect(problem.sentence.contains("could not be listed completely"))
    }

    /// THE TWO SENTENCES DIFFER, because the two facts do: one is a deletion that
    /// failed, the other is a judgement never made (L11).
    @Test("the two retention problems say different things")
    func theTwoRetentionSentencesDiffer() throws {
        let removed = try #require(StoreLaunchSequence.retentionCondition(
            for: Self.rotation(couldNotDelete: ["Ovation-backup-2026-03-02-090000"])))
        let notRun = try #require(StoreLaunchSequence.retentionCondition(
            for: .couldNotRun("/Volumes/Backups could not be read.")))
        let short = try #require(StoreLaunchSequence.retentionCondition(
            for: Self.rotation(refusedOnAShortRead: true)))

        #expect(removed.kind == .archiveCouldNotBeRemoved)
        #expect(notRun.kind == .retentionCouldNotRun)
        #expect(short.kind == .retentionCouldNotRun)
        #expect(Set([removed.sentence, notRun.sentence, short.sentence]).count == 3)
        #expect(StoreLaunchSequence.retentionCondition(for: Self.rotation()) == nil)
    }

    /// AND A LATER BACKUP WHOSE RETENTION WORKED CLEARS THEM, because the
    /// condition was measured again and is gone; left open, the list says the
    /// folder is failing while it is not (L152).
    @Test("a retention problem is cleared by a later backup whose retention worked")
    func retentionProblemsClearOnceRetentionWorks() async throws {
        let launches = LaunchCounter()
        let world = try World(backup: { _ in
            if launches.next() == 1 {
                return .taken(URL(fileURLWithPath: "/dev/null"),
                              retention: Self.rotation(couldNotDelete: ["Ovation-backup-2026-03-02-090000"]))
            }
            return .taken(URL(fileURLWithPath: "/dev/null"), retention: Self.rotation())
        })

        let first = await world.sequence.run(now: world.instant)
        #expect(first == .opened)
        #expect(world.store.open.contains { $0.kind == .archiveCouldNotBeRemoved })

        // A later launch, once the first one's container has let go (ovation#279).
        #expect(await world.waitUntilTheStoreIsLetGo() == .checkpointed)
        let second = await world.sequence.run(now: world.instant.addingTimeInterval(86_400))
        #expect(second == .opened)
        #expect(!world.store.open.contains { $0.kind == .archiveCouldNotBeRemoved })
        #expect(!world.store.open.contains { $0.kind == .retentionCouldNotRun })
    }

    // MARK: an older archive is checked again (ovation#233)

    @Test("an older archive that no longer verifies is said out loud, by name")
    func aDamagedOlderArchiveIsSaid() async throws {
        let world = try World(reverify: { _ in
            .failed("Ovation-backup-2026-03-02-090000",
                    [.init(path: "Ovation.store", verdict: .absent)])
        })

        _ = await world.sequence.run(now: world.instant)

        let problem = try #require(
            world.store.open.first { $0.kind == .archiveNoLongerVerifies })
        #expect(problem.sentence.contains("Ovation-backup-2026-03-02-090000"))
        // IT SAYS TODAY'S BACKUP IS FINE, because it is, and a notice that reads
        // like the backups are broken when one old one is damaged sends Dan
        // looking in the wrong place (L11).
        // Worded "is fine" since Dan's plainer wording of 2026-09-28 (ovation#610).
        #expect(problem.sentence.contains("Today's backup is fine"))
    }

    /// ovation#610. THE SENTENCE SAYS WHICH DAY'S BACKUP, WHICH FILE, AND WHETHER
    /// ANYTHING IN THE BACKUP CHANGED. "1 problem(s) with what is in it" sent Dan to
    /// the folder when the cause was a rule change and every file was exactly as
    /// written. Asserted whole, because this is the wording Dan approved on
    /// 2026-09-28. The day comes from the manifest, never the folder name, which a
    /// sync or a rename can change.
    @Test("an older archive's problem says the day, the file it never had, and that nothing changed")
    func anOlderArchiveProblemNamesTheDayAndFile() async throws {
        let world = try World(reverify: { _ in
            .failed("Ovation-backup-2026-03-02-090000",
                    [.init(path: "launch-backups.jsonl", verdict: .memberMissing)],
                    writtenAt: BackupTests.noon(2026, 9, 17))
        })

        _ = await world.sequence.run(now: world.instant)

        let problem = try #require(
            world.store.open.first { $0.kind == .archiveNoLongerVerifies })
        #expect(problem.sentence
                == "The backup from 17 Sep failed its check because Ovation expected a file "
                + "(launch-backups.jsonl) that it never had. Nothing in that backup has "
                + "changed. Today's backup is fine.")
    }

    /// And when the files DID change, it says that instead, since the remedies
    /// are opposite: a file damaged on the disk is about the folder, and a rule
    /// that changed is about Ovation (L11).
    @Test("an older archive whose files changed says so, file by file")
    func anOlderArchiveWhoseFilesChangedSaysSo() async throws {
        let world = try World(reverify: { _ in
            .failed("Ovation-backup-2026-09-17-091500",
                    [.init(path: "Ovation.store", verdict: .mismatch),
                     .init(path: "custody/note.txt", verdict: .absent)],
                    writtenAt: BackupTests.noon(2026, 9, 17))
        })

        _ = await world.sequence.run(now: world.instant)

        let problem = try #require(
            world.store.open.first { $0.kind == .archiveNoLongerVerifies })
        #expect(problem.sentence
                == "The backup from 17 Sep has changed since it was made: Ovation.store is "
                + "different and custody/note.txt is missing. Today's backup is fine.")
    }

    @Test("an older archive of an earlier year is said with its year")
    func anArchiveOfAnEarlierYearSaysIt() throws {
        let sentence = StoreLaunchSequence.archiveNoLongerVerifiesSentence(
            name: "Ovation-backup-2026-09-17-091500",
            failures: [.init(path: "Ovation.store", verdict: .mismatch)],
            writtenAt: BackupTests.noon(2026, 9, 17),
            readOn: try #require(BusinessCalendar.day(forKey: "2027-01-05")))

        #expect(sentence
                == "The backup from 17 Sep 2026 has changed since it was made: Ovation.store is "
                + "different. Today's backup is fine.")
    }

    @Test("a notice about an archive that has been read stays read when the new year only adds the archive's year to it")
    func theNewYearDoesNotShowItAgain() async throws {
        let broken = BackupService.Reverification.failed(
            Self.brokenName, [.init(path: "launch-backups.jsonl", verdict: .memberMissing)],
            writtenAt: BackupTests.noon(2026, 5, 1))
        let world = try World(reverify: { $0 == Self.firstLaunch ? broken : .verified("Ovation-backup-2026-09-20-091500") },
                              recheck: { _, _ in [broken] })
        _ = await world.sequence.run(now: Self.firstLaunch)
        let raised = try #require(world.store.open.first { $0.kind == .archiveNoLongerVerifies })
        world.store.acknowledge(raised.id, now: Self.firstLaunch)
        #expect(await world.waitUntilTheStoreIsLetGo() == .checkpointed)
        _ = await world.sequence.run(now: BackupTests.noon(2027, 1, 5))

        let after = try #require(world.store.open.first { $0.kind == .archiveNoLongerVerifies })
        #expect(after.sentence.contains("The backup from 1 May 2026 "), "\(after.sentence)")
        #expect(after.acknowledgedAt != nil, "a notice already read was put back up for its year alone")
    }

    @Test("a date that could not be read falls back to the backup's folder name")
    func anUnreadableDateFallsBackToTheName() {
        let sentence = StoreLaunchSequence.archiveNoLongerVerifiesSentence(
            name: "Ovation-backup-2026-09-17-091500",
            failures: [.init(path: "launch-backups.jsonl", verdict: .memberMissing)],
            writtenAt: nil, readOn: .inTheFixturesYear)

        #expect(sentence
                == "The backup Ovation-backup-2026-09-17-091500 failed its check because "
                + "Ovation expected a file (launch-backups.jsonl) that it never had. Nothing "
                + "in that backup has changed. Today's backup is fine.")
    }

    /// Three are named and the rest counted, so one damaged archive cannot fill
    /// the panel.
    @Test("past three changed files, the rest are counted")
    func manyChangedFilesAreCounted() {
        let sentence = StoreLaunchSequence.archiveNoLongerVerifiesSentence(
            name: "Ovation-backup-2026-09-17-091500",
            failures: [.init(path: "a.jsonl", verdict: .absent),
                       .init(path: "b.jsonl", verdict: .mismatch),
                       .init(path: "c.jsonl", verdict: .unreadable),
                       .init(path: "d.jsonl", verdict: .absent),
                       .init(path: "e.jsonl", verdict: .absent)],
            writtenAt: BackupTests.noon(2026, 9, 17), readOn: .inTheFixturesYear)

        #expect(sentence
                == "The backup from 17 Sep has changed since it was made: a.jsonl is missing, "
                + "b.jsonl is different, c.jsonl cannot be read and 2 more. Today's backup "
                + "is fine.")
    }

    /// "NOTHING IN THAT BACKUP HAS CHANGED" IS SAID ONLY WHEN IT IS TRUE of every
    /// reason given (L11, L440). No recorded file failed its hash here, but the
    /// backup's copy of a document Ovation refers to is different, and the
    /// sentence must not contradict itself by calling the backup unchanged.
    @Test("a backup whose referenced document differs is never called unchanged")
    func aDifferingDocumentIsNeverCalledUnchanged() {
        let sentence = StoreLaunchSequence.archiveNoLongerVerifiesSentence(
            name: "Ovation-backup-2026-09-17-091500",
            failures: [.init(path: "ab/receipt.pdf", verdict: .referencedDocumentMismatch)],
            writtenAt: BackupTests.noon(2026, 9, 17), readOn: .inTheFixturesYear)

        #expect(!sentence.contains("Nothing in that backup has changed"))
        #expect(sentence
                == "The backup from 17 Sep failed its check because its copy of ab/receipt.pdf, "
                + "a document Ovation refers to, is different. Today's backup is fine.")
    }

    /// And one reason that allows it beside one that does not leaves it out too.
    @Test("an expected file beside a secret copy is not called unchanged either")
    func aMixOfReasonsIsNotCalledUnchanged() {
        let sentence = StoreLaunchSequence.archiveNoLongerVerifiesSentence(
            name: "Ovation-backup-2026-09-17-091500",
            failures: [.init(path: "launch-backups.jsonl", verdict: .memberMissing),
                       .init(path: "notes.txt", verdict: .secretPresent)],
            writtenAt: BackupTests.noon(2026, 9, 17), readOn: .inTheFixturesYear)

        #expect(!sentence.contains("Nothing in that backup has changed"))
    }

    /// A file Ovation now requires that backups did not need when this one was
    /// made is neither damage nor a pass, so it is said in its own words.
    @Test("a file required only since the backup was made is said in its own words")
    func aLaterRequiredFileIsSaidPlainly() {
        let sentence = StoreLaunchSequence.archiveNoLongerVerifiesSentence(
            name: "Ovation-backup-2026-09-07-210000",
            failures: [.init(path: "Ovation.store.version", verdict: .requiredAfterItWasWritten)],
            writtenAt: BackupTests.noon(2026, 9, 7), readOn: .inTheFixturesYear)

        #expect(sentence
                == "The backup from 7 Sep failed its check because it does not hold "
                + "Ovation.store.version, which backups have had to hold only since it was "
                + "made. Nothing in that backup has changed. Today's backup is fine.")
    }

    /// THE PROBLEM CLEARS ITSELF when the same archive verifies on a later
    /// re-check (ovation#610). Nothing resolved it before, so once the rule was
    /// fixed Dan's three would have stood until he dismissed them, and a notice
    /// the app itself has disproved teaches him to dismiss everything (L152).
    @Test("an older archive's problem is resolved when that archive verifies again")
    func anOlderArchiveProblemClearsWhenItVerifies() async throws {
        let name = "Ovation-backup-2026-09-17-091500"
        // The instant every World launches at, held here because the closure is
        // built before the World it is handed to.
        let firstLaunch = Date(timeIntervalSinceReferenceDate: 800_000_000)
        let world = try World(reverify: { now in
            now == firstLaunch
                ? .failed(name, [.init(path: "launch-backups.jsonl", verdict: .memberMissing)])
                : .verified(name)
        })

        try #require(world.instant == firstLaunch)

        _ = await world.sequence.run(now: firstLaunch)
        #expect(world.store.open.contains { $0.kind == .archiveNoLongerVerifies })

        #expect(await world.waitUntilTheStoreIsLetGo() == .checkpointed)
        _ = await world.sequence.run(now: firstLaunch.addingTimeInterval(86_400))

        #expect(!world.store.open.contains { $0.kind == .archiveNoLongerVerifies })
    }

    // MARK: a problem about an older archive is asked again by name (ovation#613)

    /// The first launch finds the archive broken; every later one's rotation
    /// reaches some other archive, so only the check by name can settle it.
    nonisolated private static let brokenName = "Ovation-backup-2026-09-17-091500"
    nonisolated private static let firstLaunch = Date(timeIntervalSinceReferenceDate: 800_000_000)
    nonisolated private static let broken = BackupService.Reverification.failed(
        brokenName, [.init(path: "launch-backups.jsonl", verdict: .memberMissing)])

    nonisolated private static func rotationFindsItBrokenOnce(_ now: Date) -> BackupService.Reverification {
        now == firstLaunch ? broken : .verified("Ovation-backup-2026-09-20-091500")
    }

    /// THE RULE CHANGED AND THE ROTATION IS ELSEWHERE. Since ovation#610 the problem
    /// cleared only when the day rotated re-check next reached that archive, which
    /// can take as many launches as there are archives (L152).
    @Test("an open archive problem is checked again by name at the next launch, and clears")
    func anOpenArchiveProblemIsCheckedAtTheNextLaunch() async throws {
        let world = try World(reverify: Self.rotationFindsItBrokenOnce,
                              recheck: { _, names in names.map { .verified($0) } })
        try #require(world.instant == Self.firstLaunch)

        _ = await world.sequence.run(now: Self.firstLaunch)
        #expect(world.store.open.contains { $0.kind == .archiveNoLongerVerifies })
        #expect(await world.waitUntilTheStoreIsLetGo() == .checkpointed)
        _ = await world.sequence.run(now: Self.firstLaunch.addingTimeInterval(86_400))

        #expect(!world.store.open.contains { $0.kind == .archiveNoLongerVerifies })
        #expect(world.recorder.steps.filter { $0.hasPrefix("recheck") }
                == ["recheck \(Self.brokenName)"])
    }

    /// RETENTION DELETED IT, SO NOTHING WAS EVER GOING TO CHECK IT AGAIN, and the
    /// problem stood for ever about a backup that is not there (L200, L38). It is
    /// resolved with a reason that says why.
    @Test("a problem about an archive no longer in the folder is resolved, saying so")
    func aProblemAboutADeletedArchiveIsResolved() async throws {
        let world = try World(reverify: Self.rotationFindsItBrokenOnce,
                              recheck: { _, names in names.map { .gone($0) } })

        _ = await world.sequence.run(now: Self.firstLaunch)
        #expect(await world.waitUntilTheStoreIsLetGo() == .checkpointed)
        _ = await world.sequence.run(now: Self.firstLaunch.addingTimeInterval(86_400))

        let problem = try #require(world.store.all.first { $0.kind == .archiveNoLongerVerifies })
        #expect(!problem.isOpen)
        #expect(problem.resolutionReason
                == "the backup is no longer in the backups folder, so there is nothing left "
                + "to check")
    }

    /// A FOLDER THAT COULD NOT BE READ SAYS NOTHING ABOUT THE ARCHIVE, so it
    /// resolves nothing: a share that is not mounted must never read as the
    /// archive having been deleted (L119).
    @Test("a re-check that could not read the folder leaves the problem open")
    func anUnreadableRecheckLeavesTheProblem() async throws {
        let world = try World(reverify: Self.rotationFindsItBrokenOnce,
                              recheck: { _, names in names.map { _ in .couldNotRead("a share") } })

        _ = await world.sequence.run(now: Self.firstLaunch)
        #expect(await world.waitUntilTheStoreIsLetGo() == .checkpointed)
        _ = await world.sequence.run(now: Self.firstLaunch.addingTimeInterval(86_400))

        #expect(world.store.open.contains { $0.kind == .archiveNoLongerVerifies })
    }

    /// FOUND BROKEN IN THE SAME WAY, IT IS NOT RAISED AGAIN. Raising re-presents a
    /// problem Dan has already seen, and a check by name runs on every launch while
    /// one is open, so raising the same sentence would put it back in front of him
    /// every time for nothing new.
    @Test("an archive found broken the same way again is not presented again")
    func theSameFailureIsNotRaisedAgain() async throws {
        let world = try World(reverify: Self.rotationFindsItBrokenOnce,
                              recheck: { _, _ in [Self.broken] })

        _ = await world.sequence.run(now: Self.firstLaunch)
        let raised = try #require(world.store.open.first { $0.kind == .archiveNoLongerVerifies })
        world.store.acknowledge(raised.id, now: Self.firstLaunch)
        #expect(await world.waitUntilTheStoreIsLetGo() == .checkpointed)
        _ = await world.sequence.run(now: Self.firstLaunch.addingTimeInterval(86_400))

        let after = try #require(world.store.open.first { $0.kind == .archiveNoLongerVerifies })
        #expect(after.occurrences == 1)
        #expect(after.acknowledgedAt != nil)
    }

    /// And one found broken DIFFERENTLY is raised, because that is new.
    @Test("an archive found broken in a new way is raised again")
    func aNewFailureIsRaised() async throws {
        let world = try World(reverify: Self.rotationFindsItBrokenOnce,
                              recheck: { _, names in
                                  names.map { .failed($0, [.init(path: "Ovation.store",
                                                                 verdict: .mismatch)]) }
                              })

        _ = await world.sequence.run(now: Self.firstLaunch)
        #expect(await world.waitUntilTheStoreIsLetGo() == .checkpointed)
        _ = await world.sequence.run(now: Self.firstLaunch.addingTimeInterval(86_400))

        let after = try #require(world.store.open.first { $0.kind == .archiveNoLongerVerifies })
        #expect(after.occurrences == 2)
        #expect(after.sentence.contains("Ovation.store is different"))
    }

    /// NOTHING OPEN, NOTHING ASKED, and the archive the rotation has just checked
    /// is not asked twice in one launch.
    @Test("with no open archive problem nothing is checked by name, nor the one just rotated")
    func nothingOpenMeansNothingRechecked() async throws {
        let world = try World(reverify: { _ in Self.broken },
                              recheck: { _, names in names.map { .verified($0) } })

        _ = await world.sequence.run(now: Self.firstLaunch)

        #expect(!world.recorder.steps.contains { $0.hasPrefix("recheck") })
        #expect(world.store.open.contains { $0.kind == .archiveNoLongerVerifies })
    }

    /// A RE-CHECK THAT FOUND NOTHING TO CHECK SAYS NOTHING, and neither does one
    /// that could not read an archive: neither is a finding Dan can act on, and
    /// the archives it did not reach come round on later launches (L36).
    @Test("a re-check with nothing to check raises nothing")
    func aQuietReverificationRaisesNothing() async throws {
        let world = try World(reverify: { _ in .nothingToCheck })

        _ = await world.sequence.run(now: world.instant)

        #expect(!world.store.open.contains { $0.kind == .archiveNoLongerVerifies })
    }

    // MARK: what is true about the export is said at launch (ovation#64)

    @Test("an export notice is raised through the one launch presenter")
    func exportNoticesReachTheProblemsStore() async throws {
        // Both notices reach Dan through this presenter rather than as
        // independent alerts (L242), and they are derived at launch rather than
        // stored as a conclusion (L175).
        let world = try World(exportNotices: { _, _ in [.stale(days: 41)] })

        let outcome = await world.sequence.run(now: world.instant)

        #expect(outcome == .opened)
        let problem = try #require(world.store.open.first { $0.kind == .exportStale })
        #expect(problem.sentence.contains("41 days"))
    }

    @Test("with nothing to say it raises nothing, because that is every ordinary launch")
    func noExportNoticeRaisesNothing() async throws {
        let world = try World(exportNotices: { _, _ in [] })

        _ = await world.sequence.run(now: world.instant)

        #expect(world.store.open.isEmpty)
    }

    @Test("the notices are asked for AFTER the store opened, because one is about its contents")
    func exportNoticesComeAfterTheOpen() async throws {
        let world = try World(exportNotices: { _, _ in [] })

        _ = await world.sequence.run(now: world.instant)

        let steps = world.recorder.steps
        let open = try #require(steps.firstIndex(of: "open"))
        let notices = try #require(steps.firstIndex(of: "export-notices"))
        #expect(open < notices)
    }

    @Test("a store refused at IDENTIFY is never asked about its export history")
    func arefusedStoreRaisesNoExportNotice() async throws {
        // Asking would mean reading a store the sequence has just refused to
        // open, and answering "nobody has exported" about a database Ovation
        // could not identify is a claim the check never measured (L11).
        let world = try World(foreignStore: true, exportNotices: { _, _ in [.stale(days: 99)] })

        _ = await world.sequence.run(now: world.instant)

        #expect(!world.recorder.steps.contains("export-notices"))
        #expect(world.store.open.allSatisfy { $0.kind != .exportStale })
    }

    // MARK: fixtures

    /// A real store directory, a recorder that says which steps ran, and seams
    /// for the checkpoint and the backup so a test never has to make a real one
    /// fail by damaging the machine.
    @MainActor
    // MARK: recording the version, which is what makes the next launch safe

    @Test("the version is recorded straight after the open that established it")
    func theversionIsRecordedAfterOpening() async throws {
        // ovation#116. It must be written by whatever ESTABLISHES the version
        // rather than by a surface that happens to notice (L319), and it goes
        // before the seed so a store that opened is marked even if seeding fails.
        let world = try World()

        _ = await world.sequence.run(now: world.instant)

        let steps = world.recorder.steps
        // REQUIRED RATHER THAN FORCE UNWRAPPED. A `!` here does not fail the
        // test, it TRAPS: the whole test process dies, the run reports exit 65
        // with no failing test named, and the steps that did run are lost with
        // it. That happened on CI on 2026-09-09, and the diagnosis cost a push
        // because the one thing that would have said which step was missing was
        // the thing the trap destroyed.
        let versionAt = try #require(steps.firstIndex(of: "version"),
                                     Comment(rawValue: "steps were \(steps)"))
        let openAt = try #require(steps.firstIndex(of: "open"),
                                  Comment(rawValue: "steps were \(steps)"))
        let seedAt = try #require(steps.firstIndex(of: "seed"),
                                  Comment(rawValue: "steps were \(steps)"))
        #expect(versionAt > openAt)
        #expect(versionAt < seedAt)
    }

    @Test("a store refused at IDENTIFY has no version recorded")
    func arefusedLaunchRecordsNoVersion() async throws {
        // Writing beside a file that is not ours is still writing beside somebody
        // else's file.
        let world = try World(foreignStore: true)

        _ = await world.sequence.run(now: world.instant)

        #expect(!world.recorder.steps.contains("version"))
    }

    @Test("a version that could not be written is RAISED and the app still opens")
    func afailedVersionRecordIsReported() async throws {
        // The store is open and correct. What is lost is the ability to refuse a
        // downgrade NEXT time, which is worth saying and is not worth refusing to
        // open over (L10).
        let world = try World(recordVersion: { _ in throw VersionFailure.refused })

        let outcome = await world.sequence.run(now: world.instant)

        #expect(outcome == .opened)
        let problem = try #require(world.store.open.first {
            (p: Problem) in p.kind == ProblemKind.storeVersionNotRecorded })
        #expect(problem.sentence.contains("older build"))
        #expect(problem.sentence.contains("opened normally"))
    }

    private enum VersionFailure: Error { case refused }

    // MARK: seeding, which happens AFTER the store is open

    @Test("the starting service types are seeded, and only after the store opened")
    func seedingRunsLast() async throws {
        // ovation#107. It cannot run before `open`, because there is no container
        // to write into until then, and it must not run before the BACKUP either:
        // seeding writes, and a write before the backup is a write the backup
        // does not carry.
        let world = try World()

        _ = await world.sequence.run(now: world.instant)

        // Asserted as the two ORDERINGS this test is about rather than as "seed
        // is last", which was only ever a proxy for them: ovation#64 added a step
        // after it that writes nothing, and the proxy went red for a reason that
        // has nothing to do with what this test defends (L430).
        let steps = world.recorder.steps
        let seedAt = try #require(steps.firstIndex(of: "seed"),
                                  Comment(rawValue: "steps were \(steps)"))
        let openAt = try #require(steps.firstIndex(of: "open"),
                                  Comment(rawValue: "steps were \(steps)"))
        let backupAt = try #require(steps.firstIndex(of: "backup"),
                                    Comment(rawValue: "steps were \(steps)"))
        #expect(seedAt > openAt)
        #expect(seedAt > backupAt)
    }

    @Test("a store that refuses at IDENTIFY is never seeded")
    func arefusedLaunchSeedsNothing() async throws {
        // Seeding is a WRITE, and the whole reason identify comes first is that
        // every later step writes. A foreign file must not gain any service types.
        let world = try World(foreignStore: true)

        _ = await world.sequence.run(now: world.instant)

        #expect(!world.recorder.steps.contains("seed"))
    }

    @Test("a seed that fails is RAISED and the app still opens")
    func afailedSeedIsReportedRatherThanFatal() async throws {
        // Same choice as the backup, for a weaker reason and so a weaker
        // consequence: an empty service type picker is an annoyance Dan can fix
        // by typing a name, where refusing to open would leave him unable to
        // invoice at all. It is still SAID, because a picker that is silently
        // empty on a fresh install reads as a product with no service types
        // rather than as a step that failed (L10).
        let world = try World(seed: { _ in throw SeedFailure.refused })

        let outcome = await world.sequence.run(now: world.instant)

        #expect(outcome == .opened)
        let problem = try #require(
            world.store.open.first { (p: Problem) in p.kind == ProblemKind.startingDataNotSeeded })
        #expect(problem.sentence.contains("starting service type list into a new store"))
        #expect(problem.sentence.contains("opened anyway"))
        #expect(problem.sentence.contains("will be empty until a type is added"))
    }

    @Test("a store that already holds types and could not be topped up says so, and that its own are still there")
    func aFailedTopUpSaysTheEarlierTypesRemain() async throws {
        let world = try World(seed: { container in
            let context = ModelContext(container)
            context.insert(ServiceType(name: "Photography", role: .hourlyPhotography, defaultUnitAmount: nil))
            try context.save()
            throw SeedFailure.refused
        })

        let outcome = await world.sequence.run(now: world.instant)

        #expect(outcome == .opened)
        #expect(!world.store.open.contains { $0.kind == .startingDataNotSeeded })
        let problem = try #require(world.store.open.first { $0.kind == .laterServiceTypesNotAdded })
        #expect(problem.sentence.contains("could not bring its service types up to date"))
        #expect(problem.sentence.contains("It opened anyway, and the types that were there before are still there."))
        #expect(!problem.sentence.contains("empty"))
    }

    private final class FailsOnce: @unchecked Sendable {
        private var hasFailed = false
        func run() throws {
            if hasFailed { return }
            hasFailed = true
            throw SeedFailure.refused
        }
    }

    @Test("a launch that writes the service types clears what an earlier launch said about not writing them",
          arguments: [(0, ProblemKind.startingDataNotSeeded), (3, .laterServiceTypesNotAdded)])
    func aLaterSeedClearsTheProblem(held: Int, kind: ProblemKind) async throws {
        let seed = FailsOnce()
        let world = try World(seed: { container in
            try seed.run()
            return try ServiceTypeSeed.seedIfEmpty(container)
        }, countServiceTypes: { _ in held })

        _ = await world.sequence.run(now: world.instant)
        try #require(world.store.open.map(\.kind) == [kind])
        try #require(await world.waitUntilTheStoreIsLetGo() == .checkpointed)

        let second = await world.sequence.run(now: world.instant.addingTimeInterval(86_400))

        #expect(second == .opened)
        #expect(world.store.open.isEmpty)
        #expect(world.store.all.first { $0.kind == kind }?.resolvedAt != nil)
    }

    @Test("a seed that fails again once a type was made by hand stops saying the list is empty")
    func aSecondFailureReplacesTheFirst() async throws {
        let launches = LaunchCounter()
        let world = try World(seed: { _ in throw SeedFailure.refused },
                              countServiceTypes: { _ in launches.next() == 1 ? 0 : 1 })

        _ = await world.sequence.run(now: world.instant)
        try #require(world.store.open.map(\.kind) == [.startingDataNotSeeded])
        try #require(await world.waitUntilTheStoreIsLetGo() == .checkpointed)

        let second = await world.sequence.run(now: world.instant.addingTimeInterval(86_400))

        #expect(second == .opened)
        #expect(world.store.open.map(\.kind) == [.laterServiceTypesNotAdded])
    }

    @Test("a seed that failed on a store whose types cannot be counted does not say whether there are any")
    func aFailedSeedOnAStoreThatCannotBeCounted() async throws {
        let world = try World(seed: { _ in throw SeedFailure.refused },
                              countServiceTypes: { _ in throw SeedFailure.refused })

        let outcome = await world.sequence.run(now: world.instant)

        #expect(outcome == .opened)
        let problem = try #require(world.store.open.first)
        #expect(world.store.open.count == 1)
        #expect(problem.kind == .laterServiceTypesNotAdded)
        #expect(problem.sentence.hasPrefix("Ovation could not add its starting service types: "))
        #expect(problem.sentence.hasSuffix(". It opened anyway, and could not check which types it already has, "
            + "so some may be missing from the list on an invoice. It tries again the next time it opens."))
    }

    @Test("a launch that seeded nothing raises nothing, because that is the ordinary case")
    func asecondLaunchIsQuiet() async throws {
        // Every launch after the first seeds zero, and a notice on that would
        // fire forever on the commonest case.
        let world = try World(seed: { _ in 0 })

        _ = await world.sequence.run(now: world.instant)

        #expect(world.store.open.isEmpty)
    }

    private enum SeedFailure: Error { case refused }

    private struct World {
        let directory: URL
        let storeURL: URL
        let store: ProblemsStore
        let recorder: Recorder
        let sequence: StoreLaunchSequence
        let instant = Date(timeIntervalSinceReferenceDate: 800_000_000)

        final class Recorder: @unchecked Sendable {
            private(set) var steps: [String] = []
            /// What each launch asked the backup step for (ovation#592).
            private(set) var demands: [BackupService.Demand] = []
            func record(_ step: String) { steps.append(step) }
            func record(_ demand: BackupService.Demand) { demands.append(demand) }
        }

        @MainActor
        /// `recordedVersion` is what the marker beside the store says, and nil
        /// writes no marker. `runningVersion` is the build doing the launch. The
        /// defaults AGREE, so a fixture that names neither is an ordinary open that
        /// rewrites nothing, which is what every test written before ovation#505
        /// was describing. `foreignStore` makes the store there somebody else's
        /// from the start, so no case has to delete Ovation's own to put one in.
        init(withStore: Bool = true,
             foreignStore: Bool = false,
             recordedVersion: Schema.Version? = Schema.Version(1, 0, 0),
             runningVersion: Schema.Version = Schema.Version(1, 0, 0),
             checkpoint: (@Sendable (URL) -> StoreCheckpoint.Outcome)? = nil,
             backup: (@Sendable (Date) throws -> BackupService.Attempt)? = nil,
             backupAsked: (@Sendable (Date, BackupService.Demand) throws -> BackupService.Attempt)? = nil,
             prepareDataDirectory: (@Sendable () throws -> Void)? = nil,
             backupCurrency: (@Sendable (Date) -> BackupService.Currency)? = nil,
             reverify: (@Sendable (Date) -> BackupService.Reverification)? = nil,
             recheck: (@Sendable (Date, [String]) -> [BackupService.Reverification])? = nil,
             seed: (@Sendable (ModelContainer) throws -> Int)? = nil,
             countServiceTypes: (@Sendable (ModelContainer) throws -> Int)? = nil,
             recordVersion: (@Sendable (URL) throws -> Void)? = nil,
             exportNotices: (@Sendable (ModelContainer, Date) -> [ExportNotice])? = nil,
             importClients: (@Sendable (ModelContainer) -> [ClientImportNotice])? = nil) throws {
            directory = URL.temporaryDirectory
                .appending(path: "ovation-launch-\(UUID().uuidString)",
                           directoryHint: .isDirectory)
            try FileManager.default.createDirectory(at: directory,
                                                    withIntermediateDirectories: true)
            storeURL = directory.appending(path: "Ovation.store")
            if withStore, foreignStore {
                try Self.writeForeignStore(at: storeURL)
            } else if withStore {
                let schema = Schema([Client.self])
                let container = try ModelContainer(
                    for: schema,
                    configurations: ModelConfiguration(schema: schema, url: storeURL))
                let context = ModelContext(container)
                context.insert(Client(name: "Ashgrove Chamber Players", taxStatus: .neverRecorded))
                try context.save()

                // AND WAIT UNTIL THE FIXTURE'S OWN WRITER HAS LET GO.
                //
                // Measured on CI, 2026-09-09 (ovation#159): the sequence refused
                // at CHECKPOINT with "database is locked", because the container
                // above still held the file when the checkpoint ran. It passes
                // here every time and failed twice on a runner, which is what a
                // window that only opens under load looks like.
                //
                // WAITING ON THE CONDITION, NOT ON A DURATION. A fixed sleep here
                // would be an assertion about how busy the machine is, and it
                // would be the suite's slowest test on a quiet one (L290, L524).
                // The bound exists so a genuinely stuck file fails the test rather
                // than hanging it (L110).
                var attempts = 0
                while attempts < 200, StoreCheckpoint.run(storeURL: storeURL) != .checkpointed {
                    attempts += 1
                }
            }
            if withStore, let recordedVersion {
                try StoreVersionMarker.write(recordedVersion, besideStoreAt: storeURL)
            }

            store = ProblemsStore(journal: InMemoryProblemsJournal())
            let recorder = Recorder()
            self.recorder = recorder

            sequence = StoreLaunchSequence(
                storeURL: storeURL,
                problems: store,
                checkpoint: { url in
                    recorder.record("checkpoint")
                    return checkpoint?(url) ?? StoreCheckpoint.run(storeURL: url)
                },
                prepareDataDirectory: {
                    recorder.record("prepare")
                    if let prepareDataDirectory { return try prepareDataDirectory() }
                },
                takeBackup: { now, demand in
                    recorder.record("backup")
                    recorder.record(demand)
                    if let backupAsked { return try backupAsked(now, demand) }
                    if let backup { return try backup(now) }
                    return .taken(URL(fileURLWithPath: "/dev/null"), retention: .ran(.init()))
                },
                backupCurrency: { now in
                    recorder.record("currency")
                    return backupCurrency?(now) ?? .current
                },
                reverifyAnArchive: { now in
                    recorder.record("reverify")
                    return reverify?(now) ?? .nothingToCheck
                },
                recheckArchives: { now, names in
                    recorder.record("recheck " + names.joined(separator: ","))
                    return recheck?(now, names) ?? []
                },
                openContainer: { url in
                    recorder.record("open")
                    let schema = Schema([Client.self])
                    return try ModelContainer(
                        for: schema,
                        configurations: ModelConfiguration(schema: schema, url: url))
                },
                identify: { url in
                    recorder.record("identify")
                    return StoreSchemaGuard.inspect(
                        storeURL: url,
                        ownEntityTables: StoreSchemaGuard.entityTableNames(
                            for: Schema([Client.self])),
                        runningVersion: runningVersion)
                },
                seed: { container in
                    recorder.record("seed")
                    if let seed { return try seed(container) }
                    return try ServiceTypeSeed.seedIfEmpty(container)
                },
                countServiceTypes: { container in
                    if let countServiceTypes { return try countServiceTypes(container) }
                    return try ServiceTypeSeed.count(in: container)
                },
                recordVersion: { url in
                    recorder.record("version")
                    if let recordVersion { return try recordVersion(url) }
                    try StoreVersionMarker.write(runningVersion, besideStoreAt: url)
                },
                exportNotices: { container, now in
                    recorder.record("export-notices")
                    return exportNotices?(container, now) ?? []
                },
                importClients: { container in
                    recorder.record("import-clients")
                    return importClients?(container) ?? []
                })
        }

        /// Waits until nothing in this process still holds the store, which is
        /// what a LATER launch can take for granted and a second run in one test
        /// cannot (ovation#279).
        ///
        /// A container the sequence opened is released when the last reference
        /// goes, and Core Data finishes letting go of the file after that, so a
        /// second run straight after the first can find it "locked" by the first.
        /// A real second launch is a new process. So this waits on THE CONDITION,
        /// a checkpoint that completes, never on a duration (L290), up to a bound
        /// so a file that is genuinely stuck fails the test rather than hanging it
        /// (L110). It suspends between attempts rather than spinning, because
        /// the release may need this actor to run.
        func waitUntilTheStoreIsLetGo() async -> StoreCheckpoint.Outcome {
            let clock = ContinuousClock()
            let giveUpAt = clock.now.advanced(by: .seconds(30))
            var outcome = StoreCheckpoint.run(storeURL: storeURL)
            while outcome != .checkpointed, clock.now < giveUpAt {
                try? await Task.sleep(for: .milliseconds(20))
                outcome = StoreCheckpoint.run(storeURL: storeURL)
            }
            return outcome
        }

        /// A database that is plainly somebody else's: real SQLite, carrying
        /// tables Ovation has never heard of.
        ///
        /// EVERY STATEMENT IS CHECKED. A first version renamed Ovation's own
        /// table and ignored the result, so when the rename matched nothing the
        /// fixture silently produced Ovation's own store and the test failed
        /// against a case it had never built (L100).
        private static func writeForeignStore(at storeURL: URL) throws {
            var handle: OpaquePointer?
            guard sqlite3_open_v2(storeURL.path, &handle,
                                  SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE, nil) == SQLITE_OK,
                  let handle else {
                sqlite3_close(handle)
                throw FixtureFailure.couldNotBuildForeignStore
            }
            defer { sqlite3_close(handle) }
            for table in ["ZBOOKING", "ZPROSPECT"] {
                guard sqlite3_exec(handle, "CREATE TABLE \(table) (Z_PK INTEGER PRIMARY KEY);",
                                   nil, nil, nil) == SQLITE_OK else {
                    throw FixtureFailure.couldNotBuildForeignStore
                }
            }
        }
    }

    enum FixtureFailure: Error {
        case couldNotBuildForeignStore
        case noDataDirectory
    }

    /// Where a real backup step finds the data directory of a World built after
    /// the step was written.
    final class DataDirectoryBox: @unchecked Sendable {
        var url: URL?
    }

    /// A real backup service over a World's data directory, referencing no
    /// documents, as a store with no receipts filed does.
    nonisolated static func backupService(of data: URL, into backups: URL) -> BackupService {
        BackupService(dataDirectory: data, backupsDirectory: backups,
                      dailyKeep: BackupService.defaultDailyKeep, referencedDocuments: { _ in [] })
    }
    // MARK: the data directory is prepared before the backup (ovation#222)

    /// BUILT IS NOT WIRED (L3). `DataDirectory.prepare` makes the directories
    /// `BackupPlan` requires, and until something ran it a backup of the real
    /// data directory refused on its first member.
    @Test("the launch prepares the data directory before it backs up")
    func theLaunchPreparesBeforeBackingUp() async throws {
        let world = try World()

        await world.sequence.run(now: world.instant)

        let steps = world.recorder.steps
        let prepareIndex = try #require(steps.firstIndex(of: "prepare"))
        let backupIndex = try #require(steps.firstIndex(of: "backup"))
        #expect(prepareIndex < backupIndex)
    }

    /// AFTER IDENTIFY AND CHECKPOINT, never before them. The identify step's
    /// refusal says "Nothing has been opened or changed", and making directories
    /// beside a store that turned out to be somebody else's would make that
    /// sentence false (L11).
    @Test("a foreign store is refused before anything is created beside it")
    func aForeignStoreIsRefusedBeforePreparing() async throws {
        let world = try World(foreignStore: true)

        await world.sequence.run(now: world.instant)

        #expect(!world.recorder.steps.contains("prepare"))
    }

    /// A PREPARATION THAT FAILED MEANS NO BACKUP, so the backup is not attempted
    /// after it: attempting it would fail for the same cause and raise a second
    /// problem under the same kind and subject, which `ProblemsStore.raise`
    /// merges into one whose sentence is whichever spoke last (L53).
    @Test("a preparation that fails stops the backup and says so once")
    func aFailedPreparationIsReportedOnce() async throws {
        let world = try World(prepareDataDirectory: {
            throw BackupError.couldNotWrite("/nowhere/documents")
        })

        let outcome = await world.sequence.run(now: world.instant)

        #expect(!world.recorder.steps.contains("backup"))
        let raised = world.store.open.filter { $0.kind == .backupCouldNotBeWritten }
        #expect(raised.count == 1)
        #expect(raised.first?.sentence.contains("/nowhere/documents") == true)
        // THE APP STILL OPENS. A missing backup is a thing to fix; refusing to
        // open would leave Dan unable to invoice, which is the same weighing the
        // seed and import steps already made.
        #expect(outcome == .opened)
    }

    // MARK: the opened store is handed on (ovation#162)

    @Test("a sequence that opened hands the store it opened to whoever needs it")
    func handsOnTheOpenedStore() async throws {
        // A control that runs after launch cannot open its own container: two
        // containers over one file are two writers, which is what the second
        // instance check exists to prevent (ovation#84). So the one already open
        // is handed on, and this is what proves it happens at all (L3).
        let world = try World()
        // A counter the @Sendable hook can raise. The existing Recorder in this
        // file is the same shape and for the same reason.
        final class Box: @unchecked Sendable { var count = 0 }
        let box = Box()
        var sequence = world.sequence
        sequence.onOpened = { _ in box.count += 1 }

        #expect(await sequence.run(now: world.instant) == .opened)
        #expect(box.count == 1)
    }

    @Test("a sequence that refused hands on nothing, because nothing opened")
    func handsOnNothingWhenItRefused() async throws {
        // Handing on a store the sequence refused to open would give the control
        // a container nobody checked, which is the opposite of what the sequence
        // is for (L98).
        let world = try World(foreignStore: true)
        // A counter the @Sendable hook can raise. The existing Recorder in this
        // file is the same shape and for the same reason.
        final class Box: @unchecked Sendable { var count = 0 }
        let box = Box()
        var sequence = world.sequence
        sequence.onOpened = { _ in box.count += 1 }

        #expect(await sequence.run(now: world.instant) != .opened)
        #expect(box.count == 0)
    }

    // MARK: the client import (ovation#208)

    /// BUILT IS NOT WIRED (L3). ovation#52 and ovation#57 both closed with nothing
    /// running them, which is why this whole sequence exists, so the import gets
    /// the same assertion: that the launch actually calls it.
    @Test("the launch runs the client import")
    func theLaunchRunsTheClientImport() async throws {
        let world = try World()
        await world.sequence.run(now: world.instant)
        #expect(world.recorder.steps.contains("import-clients"))
    }

    /// IT RUNS AFTER THE BACKUP, and that is the requirement rather than a detail:
    /// the import WRITES, and a write made before the backup is a write the backup
    /// does not carry (L5). Same reason the seed runs where it does.
    @Test("the import runs after the store is open and backed up")
    func theImportRunsAfterTheBackup() async throws {
        let world = try World()
        await world.sequence.run(now: world.instant)
        let steps = world.recorder.steps
        let importIndex = try #require(steps.firstIndex(of: "import-clients"))
        let backupIndex = try #require(steps.firstIndex(of: "backup"))
        let openIndex = try #require(steps.firstIndex(of: "open"))
        #expect(importIndex > backupIndex)
        #expect(importIndex > openIndex)
    }

    @Test("what the import has to say reaches Dan through the one presenter")
    func importNoticesAreRaised() async throws {
        let world = try World(importClients: { _ in [.broughtAcross(count: 31)] })
        await world.sequence.run(now: world.instant)
        #expect(world.store.open.contains { $0.kind == .clientImportBroughtClientsAcross })
    }

    /// AN IMPORT THAT FOUND NOTHING TO SAY RAISES NOTHING, which is every launch
    /// after the first. A notice on the commonest case is one Dan learns to click
    /// past, and then the ones that matter go past with it (L36).
    @Test("an import with nothing to say raises nothing")
    func aQuietImportRaisesNothing() async throws {
        let world = try World(importClients: { _ in [] })
        await world.sequence.run(now: world.instant)
        #expect(!world.store.open.contains { $0.kind == .clientImportBroughtClientsAcross })
        #expect(!world.store.open.contains { $0.kind == .clientImportNeedsAnAnswer })
    }

    /// THE LAUNCH STILL OPENS. A roster that could not be refreshed is an
    /// annoyance; refusing to open would leave Dan unable to invoice at all, which
    /// is the same weighing the seed step already made, for the same reason.
    @Test("an import that cannot read the export still lets the app open")
    func aFailedImportStillOpens() async throws {
        let world = try World(importClients: { _ in
            [.exportMissing(file: "downbeat-export.json")]
        })
        #expect(await world.sequence.run(now: world.instant) == .opened)
        #expect(world.store.open.contains { $0.kind == .clientImportExportMissing })
    }
}
