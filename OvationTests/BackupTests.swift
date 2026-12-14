import Foundation
import SQLite3
import Testing

/// A file manager that refuses ONE copy, so a restore can be made to fail partway
/// without damaging a disk (ovation#258, L196).
///
/// It refuses by the destination's NAME and the folder it is going INTO, so the
/// pre restore snapshot, which copies the same names into a folder under the
/// backups directory, is not refused by accident. Every other operation is the
/// real one. Shared by `RestorePresenterTests`, which is in this target, rather
/// than copied there.
///
/// NOT DECLARED SENDABLE. `FileManager` is not, and CI's compiler ignores an
/// `@unchecked Sendable` claim on a subclass of it, so a closure that must be
/// Sendable creates one of these inside itself instead of capturing one.
final class RefusingFileManager: FileManager {
    private let refusedName: String
    private let refusedParent: URL

    init(refusing name: String, in parent: URL) {
        refusedName = name
        refusedParent = parent.standardizedFileURL
        super.init()
    }

    override func copyItem(at srcURL: URL, to dstURL: URL) throws {
        if dstURL.lastPathComponent == refusedName,
           dstURL.deletingLastPathComponent().standardizedFileURL == refusedParent {
            throw CocoaError(.fileWriteNoPermission)
        }
        try super.copyItem(at: srcURL, to: dstURL)
    }
}

/// A file manager that refuses to LIST one directory, so a restore can be stopped
/// partway by a refusal Ovation raises itself rather than one Foundation raises
/// (ovation#269). Every other operation is the real one.
final class UnlistableFileManager: FileManager {
    private let refusedPath: String

    init(refusing directory: URL) {
        refusedPath = directory.standardizedFileURL.path
        super.init()
    }

    override func contentsOfDirectory(atPath path: String) throws -> [String] {
        if URL(fileURLWithPath: path).standardizedFileURL.path == refusedPath {
            throw CocoaError(.fileReadNoPermission)
        }
        return try super.contentsOfDirectory(atPath: path)
    }
}

/// A file manager that refuses to REMOVE one item, by name, so a retention
/// deletion can be made to fail without damaging a disk (ovation#583). Every other
/// operation is the real one.
final class UndeletableFileManager: FileManager {
    private let refusedName: String

    init(refusing name: String) {
        refusedName = name
        super.init()
    }

    override func removeItem(at url: URL) throws {
        if url.lastPathComponent == refusedName {
            throw CocoaError(.fileWriteNoPermission)
        }
        try super.removeItem(at: url)
    }
}

/// A file manager whose listing of a folder LEAVES OUT one name, and can refuse
/// to say anything about a path it is asked of directly, as a NAS share or a sync
/// folder part way through a sync can (ovation#613). Every other operation is the
/// real one.
final class MisreportingFileManager: FileManager {
    private let hiddenName: String
    private let refusesToStat: Bool

    init(hiding name: String, refusingToStat: Bool = false) {
        hiddenName = name
        refusesToStat = refusingToStat
        super.init()
    }

    override func contentsOfDirectory(atPath path: String) throws -> [String] {
        try super.contentsOfDirectory(atPath: path).filter { $0 != hiddenName }
    }

    override func attributesOfItem(atPath path: String) throws -> [FileAttributeKey: Any] {
        if refusesToStat && (path as NSString).lastPathComponent == hiddenName {
            throw CocoaError(.fileReadNoPermission)
        }
        return try super.attributesOfItem(atPath: path)
    }
}

/// Plan 1.8, ovation#57. Dated backups, verified by enumerating every referenced
/// document rather than by asking whether anything opens.
struct BackupTests {

    // MARK: taking one

    /// ovation#507. THE SIZE THE LAUNCH SETS ITS DEADLINE FROM IS WHAT THE BACKUP
    /// THEN COPIES, asserted against the manifest the backup itself writes rather
    /// than a count of the fixture (L63). A file in the data folder that is not a
    /// member, and the credential store the plan excludes, are in the folder and
    /// must not be counted, because the backup never touches them.
    @Test("the size measured before a backup is exactly what that backup copies")
    func theSizeIsWhatTheBackupCopies() throws {
        let world = try World()
        try Data(repeating: 7, count: 50_000).write(
            to: world.dataDirectory.appendingPathComponent("installed-build.json"))
        try Data(repeating: 8, count: 60_000).write(
            to: world.dataDirectory.appendingPathComponent("gmail-tokens.json"))
        try Data(repeating: 9, count: 40_000).write(
            to: world.dataDirectory.appendingPathComponent("documents/scan.pdf"))

        let size = try world.service.sizeOfWhatIsBackedUp()
        let manifest = try world.manifest(of: try world.service.takeBackup(now: world.instant).archive)

        #expect(size.files == manifest.files.count)
        #expect(size.bytes == manifest.files.reduce(0) { $0 + $1.byteCount })
        #expect(size.bytes > 40_000)
        #expect(size.bytes < 90_000)
    }

    @Test("a backup copies every member that exists and records the ones that do not")
    func theArchiveSaysWhatItHolds() throws {
        let world = try World()
        let archive = try world.service.takeBackup(now: world.instant).archive

        let manifest = try world.manifest(of: archive)
        #expect(manifest.dayKey == BusinessCalendar.dayKey(for: world.instant))

        let copied = manifest.members.filter { $0.status == .copied }.map(\.path).sorted()
        #expect(copied == ["Ovation.store", "Ovation.store.version", "custody", "documents",
                           "problems.jsonl"])

        // An archive is HONEST about what it could not contain. A member nothing
        // has built yet is recorded with the issue that will build it, rather
        // than being silently absent (L98).
        //
        // TWO, AND THE COUNT HAS COME DOWN TWICE FOR TWO DIFFERENT REASONS.
        // `referral-ledger.jsonl` left the plan when ovation#38 shipped, because
        // the ledger is a model INSIDE the store rather than a file beside it, so
        // the file it named will never exist: a member whose issue is closed
        // reads as work outstanding forever and makes every archive report itself
        // short of a file nothing writes. `export-runs.jsonl` left it when
        // ovation#64 BUILT it, and moved to the absent-for-a-good-reason list
        // below rather than out of the plan, because a fresh installation has
        // never run an export and legitimately has no file.
        let pending = manifest.members.filter { $0.status == .notYetBuilt }
        #expect(pending.count == 2)
        #expect(!pending.contains { $0.path.contains("referral") })
        #expect(pending.allSatisfy { $0.issue?.hasPrefix("ovation#") == true })

        // And a member that is legitimately absent says SO, in its own word,
        // rather than borrowing the one that means nobody has built it (L11).
        // The two need opposite responses: one is normal, the other is a
        // reminder that the archive is short.
        let absent = manifest.members.filter { $0.status == .legitimatelyAbsent }
        // The booking queue and Downbeat's record of it join this list (ovation#253):
        // neither exists until Downbeat has queued its first booking. So does the
        // launch backup record (ovation#557), which the first launch that backs up
        // writes, and this backup is not one.
        #expect(absent.map(\.path).sorted()
                == ["Ovation.store-shm", "Ovation.store-wal", "booking-queue",
                    "downbeat-queued-bookings.json", "export-runs.jsonl",
                    "launch-backups.jsonl"])
        #expect(absent.allSatisfy { $0.issue == nil })
    }

    @Test("an archive with no database is REFUSED, not verified clean")
    func aMissingStoreRefuses() throws {
        // ovation#88. The store holds the only copy of every invoice, and
        // BackupPlan went on listing it as not yet built long after ovation#60
        // shipped it. The consequence was not that archives lacked it: the
        // staging step copies whatever exists. It was that the VERIFICATION
        // only checks members marked required, so a failed copy, or a backup
        // taken before the store existed, recorded it as not yet built and
        // verified clean. That is the exact shape BackupPlan's own header warns
        // about, in the file written to prevent it (L98, L63).
        let world = try World()
        try FileManager.default.removeItem(
            at: world.dataDirectory.appendingPathComponent("Ovation.store"))

        #expect(throws: BackupError.requiredMemberMissing("Ovation.store")) {
            try world.service.takeBackup(now: world.instant)
        }
    }

    @Test("a write ahead log that is absent because the store was checkpointed is not a failure")
    func anAbsentLogVerifiesClean() throws {
        // The other half of the same change, and the reason the log cannot
        // simply be required alongside the database. A checkpointed SQLite
        // store legitimately has no log beside it, so requiring one would
        // refuse every healthy backup, which is a guard failing in the
        // direction nobody expects.
        let world = try World()
        let archive = try world.service.takeBackup(now: world.instant).archive

        let report = try world.service.verify(archive: archive)
        #expect(report.failures.isEmpty)
    }

    @Test("a write ahead log that IS there is carried, since it holds committed pages")
    func aPresentLogIsCarried() throws {
        // The pair only reconstructs the database if both halves travel. This
        // is what makes ovation#88's checkpoint the safe path rather than an
        // optimisation: without it, an archive can hold a store whose newest
        // pages are in a log that was never copied.
        let world = try World()
        try Data("fabricated log".utf8).write(
            to: world.dataDirectory.appendingPathComponent("Ovation.store-wal"))

        let archive = try world.service.takeBackup(now: world.instant).archive

        let manifest = try world.manifest(of: archive)
        let log = try #require(manifest.members.first { $0.path == "Ovation.store-wal" })
        #expect(log.status == .copied)
        #expect(FileManager.default.fileExists(
            atPath: archive.appendingPathComponent("Ovation.store-wal").path))
        #expect(try world.service.verify(archive: archive).failures.isEmpty)
    }

    @Test("the files land on disk, not only in the manifest")
    func theArchiveHoldsRealBytes() throws {
        let world = try World()
        let archive = try world.service.takeBackup(now: world.instant).archive

        #expect(FileManager.default.fileExists(
            atPath: archive.appendingPathComponent("problems.jsonl").path))
        #expect(FileManager.default.fileExists(
            atPath: archive.appendingPathComponent("documents/\(world.receiptPath)").path))
        #expect(FileManager.default.fileExists(
            atPath: archive.appendingPathComponent("custody/note.txt").path))
    }

    @Test("a member that should be there and is not REFUSES the backup")
    func aMissingRequiredMemberRefuses() throws {
        // The whole reason the members are enumerated. Silently skipping one
        // gives an archive that reads as complete and fails in an audit.
        let world = try World()
        // THE SUBJECT CHANGED IN ovation#222, AND THE CLAIM DID NOT. This removed
        // `problems.jsonl`, which stopped being required: it is written when the
        // first problem is raised, so an installation where nothing has gone
        // wrong legitimately has none. The rule being asserted is unchanged, so
        // the case is retargeted rather than deleted (L430).
        //
        // `documents` IS THE RIGHT SUBJECT NOW, and it is the one that makes the
        // decision behind ovation#222 testable: the directory is CREATED at
        // launch rather than having its expectation softened, precisely so that
        // its absence once receipts exist still refuses instead of reading as
        // legitimate for ever (L63).
        try FileManager.default.removeItem(at: world.dataDirectory
            .appendingPathComponent("documents"))

        // ASSERTED BY NAME, not merely that something threw. Planting "skip the
        // missing member" left this green when it only checked for any error:
        // the archive was then refused a step later by the verification, for a
        // different reason, and the test could not tell the two apart (L140).
        #expect(throws: BackupError.requiredMemberMissing("documents")) {
            try world.service.takeBackup(now: world.instant)
        }
    }

    // MARK: verification enumerates, it does not merely open

    @Test("a backup verifies when every file it recorded is there and unchanged")
    func agoodArchiveVerifies() throws {
        let world = try World()
        let archive = try world.service.takeBackup(now: world.instant).archive

        let report = try world.service.verify(archive: archive)
        #expect(report.isVerified)
        #expect(report.failures.isEmpty)
        #expect(report.filesChecked > 0)
    }

    @Test("a backup missing one receipt FAILS, even though everything opens")
    func aMissingDocumentFailsVerification() throws {
        // The failure this issue exists to prevent: a store that opens fine and
        // receipt files that are not there. Asking whether the database opens
        // cannot see it.
        let world = try World()
        let archive = try world.service.takeBackup(now: world.instant).archive
        try FileManager.default.removeItem(
            at: archive.appendingPathComponent("documents/\(world.receiptPath)"))

        let report = try world.service.verify(archive: archive)
        #expect(!report.isVerified)
        #expect(report.failures.contains { $0.verdict == .absent })
    }

    @Test("a receipt whose bytes changed FAILS, at the same length")
    func aTamperedDocumentFailsVerification() throws {
        let world = try World()
        let archive = try world.service.takeBackup(now: world.instant).archive
        let receipt = archive.appendingPathComponent("documents/\(world.receiptPath)")
        let original = try Data(contentsOf: receipt)
        let tampered = Data(String(repeating: "x", count: original.count).utf8)
        #expect(original.count == tampered.count)
        // Atomic, because kept documents are read only and an archive copies them so.
        try tampered.write(to: receipt, options: .atomic)

        let report = try world.service.verify(archive: archive)
        #expect(!report.isVerified)
        #expect(report.failures.contains { $0.verdict == .mismatch })
    }

    @Test("an archive with no manifest is refused, never treated as empty")
    func aManifestlessArchiveIsRefused() throws {
        let world = try World()
        let archive = try world.service.takeBackup(now: world.instant).archive
        try FileManager.default.removeItem(
            at: archive.appendingPathComponent(BackupManifest.filename))

        #expect(throws: BackupError.self) { try world.service.verify(archive: archive) }
    }

    // MARK: the credential store must never be in there

    @Test("the token file is refused BY NAME before an archive is finished")
    func theTokenFileIsRefusedByName() throws {
        // Seen to fail by planting it in the staging set, which is the only way
        // to know the guard fires (L1, L19).
        let world = try World()
        try Data("{\"refresh_token\":\"fabricated\"}".utf8).write(
            to: world.dataDirectory.appendingPathComponent("gmail-tokens.json"))
        let archive = try world.service.takeBackup(now: world.instant).archive

        // It is not a member, so it is not copied. The verification says so
        // rather than trusting that.
        #expect(!FileManager.default.fileExists(
            atPath: archive.appendingPathComponent("gmail-tokens.json").path))
        #expect(try world.service.verify(archive: archive).isVerified)
    }

    @Test("a token copied under ANOTHER name is caught by its content")
    func theTokenFileIsRefusedByHash() throws {
        // A name check alone is satisfied by renaming the file, and the secret is
        // the bytes rather than the filename.
        let world = try World()
        let token = Data("{\"refresh_token\":\"fabricated\"}".utf8)
        let tokenURL = world.dataDirectory.appendingPathComponent("gmail-tokens.json")
        try token.write(to: tokenURL)

        let archive = try world.service.takeBackup(now: world.instant).archive
        // Somebody puts it in the archive wearing an innocent name.
        try token.write(to: archive.appendingPathComponent("custody/notes-backup.json"))

        let report = try world.service.verify(archive: archive,
                                              secrets: [DocumentStore.hash(of: token)])
        #expect(!report.isVerified)
        #expect(report.failures.contains { $0.verdict == .secretPresent })
    }

    @Test("with no secret to compare against, the check says it could not look")
    func aSecretCheckWithNoSecretsSaysSo() throws {
        // A guard handed nothing to look for examines nothing, and reporting
        // "clean" would be indistinguishable from having checked (L98).
        let world = try World()
        let archive = try world.service.takeBackup(now: world.instant).archive

        let report = try world.service.verify(archive: archive, secrets: [])
        #expect(report.secretsChecked == 0)
        #expect(!report.secretCheckWasPossible)
    }

    // MARK: rotation

    /// RETARGETED IN ovation#227, NOT DELETED. This asserted "keep the newest N
    /// and evict the rest", which Dan reversed on 2026-09-11 in favour of
    /// fourteen by count plus the last archive of every calendar month. The claim
    /// that rotation evicts something is unchanged, so the case is aimed at the
    /// rule that now decides (L430).
    @Test("rotation keeps the newest and evicts the oldest")
    func rotationKeepsTheNewest() throws {
        let world = try World(dailyKeep: 2)
        let first = try world.service.takeBackup(now: world.instant).archive
        let second = try world.service.takeBackup(now: world.instant.addingTimeInterval(60)).archive
        let third = try world.service.takeBackup(now: world.instant.addingTimeInterval(120)).archive

        let remaining = try world.service.archives()
        // All three are in one calendar month, so the last of that month is the
        // third, which is also the newest: the monthly keeper protects nothing
        // extra here and the daily count decides.
        #expect(remaining.count == 2)
        #expect(remaining.contains(second))
        #expect(remaining.contains(third))
        #expect(!remaining.contains(first))
    }

    // MARK: fourteen by count, plus the last of each month (ovation#227)

    /// THE MONTHLY KEEPER IS THE LAST OF THE MONTH, and this is the case the
    /// original plan got backwards. The first archive of a month is taken before
    /// anything in that month has happened, so it holds the previous month's
    /// state: keeping it would delete every snapshot containing a month's own
    /// invoices and keep the one containing none of them (L334, L648).
    @Test("the archive kept from an older month is its last, not its first")
    func theMonthlyKeeperIsTheLastOfTheMonth() throws {
        let world = try World(dailyKeep: 1)
        world.plantArchive(named: "Ovation-backup-2026-03-02-090000")
        world.plantArchive(named: "Ovation-backup-2026-03-17-090000")
        world.plantArchive(named: "Ovation-backup-2026-03-28-090000")
        world.plantArchive(named: "Ovation-backup-2026-04-04-090000")

        let outcome = try world.service.rotate(now: world.april(10))

        #expect(outcome.deleted.sorted() == ["Ovation-backup-2026-03-02-090000",
                                             "Ovation-backup-2026-03-17-090000"])
        #expect(outcome.kept.contains("Ovation-backup-2026-03-28-090000"))
        #expect(outcome.kept.contains("Ovation-backup-2026-04-04-090000"))
    }

    /// FOURTEEN BY COUNT, NOT A WINDOW OF DAYS. Used three days a week, a
    /// fourteen day window keeps six archives while reporting that it satisfies
    /// fourteen (L63). Fifteen archives an hour apart are all within one day, and
    /// exactly one of them may go.
    @Test("fourteen archives survive by count however close together they are")
    func fourteenSurviveByCount() throws {
        let world = try World(dailyKeep: 14)
        for hour in 0..<15 {
            world.plantArchive(named: String(format: "Ovation-backup-2026-04-04-%02d0000", hour))
        }

        let outcome = try world.service.rotate(now: world.april(10))

        // The oldest goes; it is not the last of its month, because fourteen
        // later archives share that month.
        #expect(outcome.deleted == ["Ovation-backup-2026-04-04-000000"])
        #expect(outcome.kept.count == 14)
    }

    /// THE NEWEST IS NEVER DELETED, whatever the arithmetic says (L5). Driven
    /// with a keep of zero, which is the only way to ask the question.
    @Test("the newest archive survives even when nothing else would keep it")
    func theNewestAlwaysSurvives() throws {
        let world = try World(dailyKeep: 0)
        world.plantArchive(named: "Ovation-backup-2026-04-04-090000")

        let outcome = try world.service.rotate(now: world.april(10))

        #expect(outcome.deleted.isEmpty)
        #expect(outcome.kept == ["Ovation-backup-2026-04-04-090000"])
    }

    /// A NAME THAT IS NOT A DATE IS KEPT AND REPORTED, never deleted. A failed
    /// parse otherwise lands on the permissive side, and here that side is
    /// deletion (L50). A Synology conflict copy is exactly this shape.
    @Test("an archive whose name is not a date is kept and named")
    func anUnreadableNameIsKept() throws {
        let world = try World(dailyKeep: 0)
        world.plantArchive(named: "Ovation-backup-2026-04-04-090000")
        world.plantArchive(named: "Ovation-backup-2026-03-01-090000 (conflicted copy)")

        let outcome = try world.service.rotate(now: world.april(10))

        #expect(outcome.keptUnreadable == ["Ovation-backup-2026-03-01-090000 (conflicted copy)"])
        #expect(outcome.deleted.isEmpty)
    }

    /// A DATE THAT CANNOT BE TRUE is treated the same way. A future dated archive
    /// sorts newest for ever: staleness never fires again, the daily trigger
    /// thinks it has backed up, and every genuine archive becomes old enough to
    /// evict in one pass while "never delete the newest" protects the impostor.
    @Test("an archive dated in the future is kept, named, and is not the newest")
    func aFutureDatedArchiveIsNotTheNewest() throws {
        let world = try World(dailyKeep: 1)
        world.plantArchive(named: "Ovation-backup-2099-01-01-090000")
        world.plantArchive(named: "Ovation-backup-2026-03-02-090000")
        world.plantArchive(named: "Ovation-backup-2026-03-17-090000")

        let outcome = try world.service.rotate(now: world.april(10))

        #expect(outcome.keptUnreadable == ["Ovation-backup-2099-01-01-090000"])
        // The real newest is still protected, and the real older one still goes.
        #expect(outcome.kept.contains("Ovation-backup-2026-03-17-090000"))
        #expect(outcome.deleted == ["Ovation-backup-2026-03-02-090000"])
    }

    /// AN INCOMPLETE ENUMERATION DELETES NOTHING (L211). `contentsOfDirectory`
    /// succeeds and returns fewer entries while a folder is mid sync, and a
    /// cleanup acting on a short read turns incompleteness into permanent
    /// deletion. The check is independent of the read it is judging (L70): the
    /// archive just created is known to exist, so a listing without it is short.
    @Test("a listing that cannot see the archive just written deletes nothing")
    func aShortReadRefusesToDelete() throws {
        let world = try World(dailyKeep: 0)
        world.plantArchive(named: "Ovation-backup-2026-03-02-090000")
        world.plantArchive(named: "Ovation-backup-2026-04-04-090000")

        let outcome = try world.service.rotate(
            now: world.april(10),
            mustSurvive: world.backupsDirectory
                .appendingPathComponent("Ovation-backup-2026-04-09-090000", isDirectory: true))

        #expect(outcome.refusedOnAShortRead)
        #expect(outcome.deleted.isEmpty)
        #expect(try world.service.archives().count == 2)
    }

    /// WHAT RETENTION DID TRAVELS WITH THE BACKUP (ovation#583). `takeBackup`
    /// rotated with `_ =`, so a deletion that failed was silence.
    @Test("a backup reports an archive retention decided to remove and could not")
    func aBackupReportsAFailedRetentionDeletion() throws {
        let world = try World(dailyKeep: 1)
        // March's first archive is neither among the newest nor the last of its
        // month, so retention decides to remove it, and the file manager refuses.
        world.plantArchive(named: "Ovation-backup-2026-03-02-090000")
        world.plantArchive(named: "Ovation-backup-2026-03-17-090000")
        let reference = world.receiptReference
        let service = BackupService(
            dataDirectory: world.dataDirectory, backupsDirectory: world.backupsDirectory,
            dailyKeep: 1, referencedDocuments: { _ in [reference] },
            fileManager: UndeletableFileManager(refusing: "Ovation-backup-2026-03-02-090000"))

        let taken = try service.takeBackup(now: world.instant)

        guard case .ran(let outcome) = taken.retention else {
            Issue.record("retention did not run: \(taken.retention)")
            return
        }
        #expect(outcome.couldNotDelete == ["Ovation-backup-2026-03-02-090000"])
        #expect(FileManager.default.fileExists(atPath: taken.archive.path))
    }

    /// A ROTATION THAT THROWS IS RETENTION FAILING, NEVER THE BACKUP FAILING. The
    /// archive has been written and verified before rotation starts, and it used to
    /// leave by the same throw as a backup that failed.
    @Test("a folder that cannot be listed after the archive is written is retention that could not run")
    func anUnlistableFolderAfterTheBackupIsRetentionFailing() throws {
        let world = try World()
        let reference = world.receiptReference
        let service = BackupService(
            dataDirectory: world.dataDirectory, backupsDirectory: world.backupsDirectory,
            dailyKeep: 3, referencedDocuments: { _ in [reference] },
            fileManager: UnlistableFileManager(refusing: world.backupsDirectory))

        let taken = try service.takeBackup(now: world.instant)

        guard case .couldNotRun(let detail) = taken.retention else {
            Issue.record("retention reported running: \(taken.retention)")
            return
        }
        #expect(detail.contains(world.backupsDirectory.lastPathComponent))
        #expect(FileManager.default.fileExists(atPath: taken.archive.path))
    }

    @Test("a backup that does not verify evicts NOTHING")
    func rotationWaitsForVerification() throws {
        // L5: never destroy good state before its replacement is verified to
        // exist. A run that produced an unverifiable archive must not also have
        // deleted the last good one.
        let world = try World(dailyKeep: 1)
        let good = try world.service.takeBackup(now: world.instant).archive
        // The seam is named for what it is: a hook that runs after staging and
        // before verification. The test uses it to damage the archive, which is
        // the only way to reach the failure path without corrupting a disk.
        world.service.willVerify = { archive in
            try FileManager.default.removeItem(
                at: archive.appendingPathComponent("problems.jsonl"))
        }

        #expect(throws: BackupError.self) {
            try world.service.takeBackup(now: world.instant.addingTimeInterval(60))
        }
        #expect(try world.service.archives().contains(good))
    }

    // MARK: at most once a day, keyed on an archive that verified (ovation#228)

    /// Dan's answer, 2026-09-11: a backup runs at launch, at most once a day. At
    /// launch because the backup goes BEFORE the store is opened, which is the
    /// whole reason it is worth having; once a day because five launches in one
    /// day would otherwise make the rolling set five copies of today and evict
    /// yesterday.
    @Test("the first backup of the day is taken")
    func theFirstBackupOfTheDayIsTaken() throws {
        let world = try World()

        let outcome = try world.service.attemptBackup(.onceToday, now: world.instant)

        guard case .taken(let archive, _) = outcome else {
            Issue.record("expected a backup to be taken, got \(outcome)")
            return
        }
        #expect(try world.service.archives() == [archive])
    }

    @Test("a second launch the same day takes nothing")
    func aSecondLaunchTheSameDayTakesNothing() throws {
        let world = try World()
        let first = try world.service.takeBackup(now: world.instant).archive

        let outcome = try world.service.attemptBackup(.onceToday,
            now: world.instant.addingTimeInterval(3600))

        #expect(outcome == .alreadyTakenToday(first))
        #expect(try world.service.archives() == [first])
    }

    /// A SKIP IS A THIRD OUTCOME, not a silent success and not a failure. The
    /// seam it reaches was `(Date) throws -> URL`, which has exactly two states
    /// and an exception, so a launch that skipped was indistinguishable from one
    /// that backed up (L98).
    @Test("the day after, a backup is taken again")
    func theDayAfterTakesAnother() throws {
        let world = try World()
        _ = try world.service.takeBackup(now: world.instant)

        let outcome = try world.service.attemptBackup(.onceToday,
            now: world.instant.addingTimeInterval(24 * 3600))

        guard case .taken = outcome else {
            Issue.record("expected a new backup the next day, got \(outcome)")
            return
        }
        #expect(try world.service.archives().count == 2)
    }

    /// THE CASE THE WHOLE RULE TURNS ON. A backup that FAILED this morning left
    /// a directory carrying today's stamp until ovation#226, and a gate asking
    /// "is there something dated today" would see the wreckage and skip. The one
    /// day the backup broke is the one day nothing tries again (L121, L421).
    @Test("this morning's FAILED backup does not count as today's")
    func wreckageDoesNotSatisfyTheDay() throws {
        let world = try World()
        world.service.willVerify = { archive in
            try FileManager.default.removeItem(
                at: archive.appendingPathComponent("Ovation.store"))
        }
        #expect(throws: BackupError.self) {
            try world.service.takeBackup(now: world.instant)
        }
        world.service.willVerify = nil

        let outcome = try world.service.attemptBackup(.onceToday,
            now: world.instant.addingTimeInterval(3600))

        guard case .taken = outcome else {
            Issue.record("a failed backup satisfied the day, got \(outcome)")
            return
        }
    }

    /// A FOLDER IT CANNOT READ CANNOT ANSWER THE QUESTION, and that is a fourth
    /// outcome with its own sentence rather than a silent skip. "There is no
    /// archive for today" and "I could not look" are the same silence otherwise
    /// (L98, L11).
    @Test("a folder that cannot be read is its own outcome, not a skip")
    func anUnreachableFolderIsItsOwnOutcome() throws {
        let world = try World()
        try FileManager.default.removeItem(at: world.backupsDirectory)
        try Data("a file where the folder was".utf8).write(to: world.backupsDirectory)

        let outcome = try world.service.attemptBackup(.onceToday, now: world.instant)

        guard case .folderUnreachable(let detail) = outcome else {
            Issue.record("expected a named refusal, got \(outcome)")
            return
        }
        #expect(!detail.isEmpty)
    }

    // MARK: before a rewrite, a backup taken now (ovation#592)

    /// On 2026-09-27 an upgrade at 16:45 went ahead on the 10:59 backup, so the
    /// work written between them was in no copy from before the rewrite. Before a
    /// rewrite the question is not whether today has a backup but whether the
    /// store AS IT IS NOW has one, and only a backup taken now answers that.
    @Test("before a rewrite a backup is taken even though one was taken earlier today, and it holds what was written since")
    func beforeARewriteTakesOneNow() throws {
        let world = try World()
        let morning = try world.service.takeBackup(now: world.instant).archive
        let since = Data("the store after the afternoon's work".utf8)
        try since.write(to: world.dataDirectory.appendingPathComponent("Ovation.store"))

        let outcome = try world.service.attemptBackup(
            .beforeARewrite, now: world.instant.addingTimeInterval(6 * 3600))

        guard case .taken(let fresh, _) = outcome else {
            Issue.record("this morning's backup answered for the rewrite, got \(outcome)")
            return
        }
        #expect(fresh != morning)
        #expect(try world.service.archives() == [morning, fresh])
        #expect(try Data(contentsOf: fresh.appendingPathComponent("Ovation.store")) == since)
    }

    /// AND A FOLDER IT CANNOT READ IS STILL ITS OWN OUTCOME, never a backup, so
    /// the launch refuses the upgrade by name rather than rewriting uncopied.
    @Test("before a rewrite a folder that cannot be read is its own outcome, not a backup")
    func beforeARewriteAnUnreachableFolderIsNotABackup() throws {
        let world = try World()
        try FileManager.default.removeItem(at: world.backupsDirectory)
        try Data("a file where the folder was".utf8).write(to: world.backupsDirectory)

        let outcome = try world.service.attemptBackup(.beforeARewrite, now: world.instant)

        guard case .folderUnreachable = outcome else {
            Issue.record("expected a named refusal, got \(outcome)")
            return
        }
    }

    // MARK: are the backups behind the data (ovation#230)

    /// Dan's answer, 2026-09-11: stale means the newest archive is older than the
    /// DATA, never older than N days. Quiet fortnights are normal here, and a
    /// notice that fires on the ordinary case is one he learns to dismiss, after
    /// which the ones that matter go past with it (L36).
    ///
    /// THE RULE IS IN DAY KEYS, which IS the once a day cadence rather than a
    /// literal beside it (L401, L614). A backup runs BEFORE the store opens, so
    /// an archive taken on day D holds the work up to the start of D: day D's own
    /// work is carried by the archive of D+1 or later. So the data is protected
    /// when some archive is NEWER, by day, than the last change, and it is worth
    /// saying so only once a day has passed since that change.
    ///
    /// The first draft of this rule compared instants and was true on every
    /// healthy launch, because the sequence writes the store four times AFTER
    /// backing up.
    @Test("a launch that backed up and then wrote is not stale")
    func aHealthyLaunchIsNotStale() {
        let day = BackupTests.noon(2026, 4, 4)
        // The backup, then the store writes the sequence makes right after it.
        let currency = BackupService.currency(newestArchive: day,
                                              dataChanged: day.addingTimeInterval(30),
                                              now: day.addingTimeInterval(60))
        #expect(currency == .current)
    }

    @Test("a second launch the same day, after a day's work, is not stale")
    func aSecondLaunchTheSameDayIsNotStale() {
        let morning = BackupTests.noon(2026, 4, 4).addingTimeInterval(-3 * 3600)
        let evening = BackupTests.noon(2026, 4, 4).addingTimeInterval(6 * 3600)
        #expect(BackupService.currency(newestArchive: morning,
                                       dataChanged: evening,
                                       now: evening) == .current)
    }

    /// YESTERDAY'S WORK IS CARRIED BY TODAY'S BACKUP, so a launch today after
    /// working yesterday is current the moment the backup lands.
    @Test("today's backup carries yesterday's work")
    func todaysBackupCarriesYesterdaysWork() {
        let yesterday = BackupTests.noon(2026, 4, 4)
        let today = BackupTests.noon(2026, 4, 5)
        #expect(BackupService.currency(newestArchive: today,
                                       dataChanged: yesterday,
                                       now: today) == .current)
    }

    /// THE CASE IT EXISTS FOR: work happened, and no backup has followed it. That
    /// is what "the backups have stopped" looks like from the outside.
    @Test("work with no backup after it, a day later, is stale")
    func workWithNoBackupAfterItIsStale() {
        let worked = BackupTests.noon(2026, 4, 4)
        let archive = BackupTests.noon(2026, 4, 2)
        let now = BackupTests.noon(2026, 4, 6)

        guard case .stale = BackupService.currency(newestArchive: archive,
                                                   dataChanged: worked,
                                                   now: now) else {
            Issue.record("work that no backup followed was not reported as stale")
            return
        }
    }

    /// A CHOSEN FOLDER HOLDING NOTHING CANNOT BE EXPRESSED AS STALENESS: there is
    /// no newest archive to compare against, so the two would be one silence
    /// (L98). `StoreLaunchSequence` already promises in writing that this is
    /// raised from the FOLDER, where it stays true on every later launch.
    @Test("a folder with no archives at all is its own answer")
    func anEmptyFolderIsItsOwnAnswer() {
        #expect(BackupService.currency(newestArchive: nil,
                                       dataChanged: BackupTests.noon(2026, 4, 4),
                                       now: BackupTests.noon(2026, 4, 6))
                == .noArchivesAtAll)
    }

    /// AND A STORE WHOSE DATES COULD NOT BE READ IS A THIRD ANSWER, never
    /// "current". A check that cannot measure must not report a pass (L98).
    @Test("a store whose dates could not be read is not reported as current")
    func unreadableDatesAreNotCurrent() {
        guard case .cannotTell = BackupService.currency(
            newestArchive: BackupTests.noon(2026, 4, 4),
            dataChanged: nil,
            now: BackupTests.noon(2026, 4, 6)) else {
            Issue.record("a store with no readable dates was judged")
            return
        }
    }

    /// THE ARCHIVE'S OWN RECORDED INSTANT, not its file date. A sync client
    /// rewrites mtimes, so a three month old archive can read as minutes old
    /// (L414). The manifest carries `createdAt`, written when the archive was.
    @Test("the newest archive's date comes from its manifest")
    func theArchiveDateComesFromItsManifest() throws {
        let world = try World()
        let archive = try world.service.takeBackup(now: world.instant).archive
        // Push the file dates far into the future, the way a sync client would.
        try FileManager.default.setAttributes(
            [.modificationDate: world.instant.addingTimeInterval(500_000)],
            ofItemAtPath: archive.path)

        let newest = try #require(try world.service.newestArchiveCreatedAt())

        #expect(abs(newest.timeIntervalSince(world.instant)) < 1)
    }

    /// THE STORE'S CHANGE READS THE LOG TOO. SQLite writes land in
    /// `Ovation.store-wal` first, so the store file's own date under-reports what
    /// has changed (L63).
    @Test("the store's last change counts its write ahead log")
    func theStoreChangeCountsTheLog() throws {
        let world = try World()
        let log = world.dataDirectory.appendingPathComponent("Ovation.store-wal")
        try Data("pages".utf8).write(to: log)
        let later = Date(timeIntervalSinceReferenceDate: 900_000_000)
        try FileManager.default.setAttributes([.modificationDate: later],
                                              ofItemAtPath: log.path)

        let changed = try #require(BackupService.dataChangedAt(
            storeURL: world.dataDirectory.appendingPathComponent("Ovation.store")))

        #expect(abs(changed.timeIntervalSince(later)) < 1)
    }

    /// Noon on a given day in Ovation's own timezone, so a case reads as the day
    /// it is about and a trip cannot move it into a neighbouring one.
    static func noon(_ year: Int, _ month: Int, _ day: Int) -> Date {
        var components = DateComponents()
        components.year = year
        components.month = month
        components.day = day
        components.hour = 12
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = BusinessCalendar.timeZone
        return calendar.date(from: components) ?? Date(timeIntervalSinceReferenceDate: 0)
    }

    // MARK: an archive is checked again, long after it was written (ovation#233)

    /// NOTHING LOOKED AT AN ARCHIVE AGAIN after the day it was written, while
    /// monthly keepers are kept indefinitely on a folder that may sync to a NAS.
    /// A check satisfied by proof it already passed never runs again, so it
    /// catches a change in its inputs and never drift in what it depends on
    /// (L336, L557). `BackupService`'s own header states the stake: a backup whose
    /// store opens fine and whose receipts are missing fails in an audit, quietly,
    /// months later.
    @Test("an archive that still verifies is reported as checked")
    func anArchiveThatStillVerifiesIsChecked() throws {
        let world = try World()
        let archive = try world.service.takeBackup(now: world.instant).archive

        let outcome = try world.service.reverifyOneArchive(now: world.instant)

        #expect(outcome == .verified(archive.lastPathComponent))
    }

    /// THE CASE IT EXISTS FOR. Bit rot, a sync that dropped a file, a folder
    /// somebody tidied: the archive was fine when it was written and is not now.
    @Test("an archive that has been damaged since is reported, by name")
    func aDamagedArchiveIsReported() throws {
        let world = try World()
        let archive = try world.service.takeBackup(now: world.instant).archive
        try FileManager.default.removeItem(
            at: archive.appendingPathComponent("Ovation.store"))

        let outcome = try world.service.reverifyOneArchive(now: world.instant)

        guard case .failed(let name, let failures, _) = outcome else {
            Issue.record("a damaged archive verified, got \(outcome)")
            return
        }
        #expect(name == archive.lastPathComponent)
        #expect(!failures.isEmpty)
    }

    /// ovation#610. The day a failed archive was taken is read from its OWN
    /// manifest, never from the folder name, which a sync or a rename can change.
    /// The manifest is dated differently from the name here, so the two cannot be
    /// confused.
    @Test("a failed re-check carries the day its manifest says the archive was taken")
    func aFailedRecheckCarriesTheManifestDate() throws {
        let world = try World()
        let archive = try world.service.takeBackup(now: world.instant).archive
        try Self.writtenByAnOlderBuild(archive, lacking: [], createdAt: Self.noon(2026, 9, 17),
                                       planVersion: BackupPlan.version)
        try FileManager.default.removeItem(at: archive.appendingPathComponent("Ovation.store"))

        let outcome = try world.service.reverifyOneArchive(now: world.instant)

        guard case .failed(_, _, let writtenAt) = outcome else {
            Issue.record("a damaged archive verified, got \(outcome)")
            return
        }
        #expect(writtenAt == Self.noon(2026, 9, 17))
    }

    // MARK: one archive, checked again by name (ovation#613)

    @Test("an archive checked by name that still verifies says so")
    func anArchiveCheckedByNameVerifies() throws {
        let world = try World()
        let archive = try world.service.takeBackup(now: world.instant).archive

        #expect(world.service.reverify(archiveNamed: archive.lastPathComponent)
                == .verified(archive.lastPathComponent))
    }

    @Test("an archive checked by name that has been damaged says so")
    func anArchiveCheckedByNameFails() throws {
        let world = try World()
        let archive = try world.service.takeBackup(now: world.instant).archive
        try FileManager.default.removeItem(at: archive.appendingPathComponent("Ovation.store"))

        guard case .failed(let name, _, _) = world.service.reverify(
            archiveNamed: archive.lastPathComponent) else {
            Issue.record("a damaged archive checked by name did not fail")
            return
        }
        #expect(name == archive.lastPathComponent)
    }

    /// GONE, only when the folder was read and the name is not in it.
    @Test("an archive no longer in a folder that could be read is gone")
    func anArchiveNoLongerThereIsGone() throws {
        let world = try World()
        _ = try world.service.takeBackup(now: world.instant)

        #expect(world.service.reverify(archiveNamed: "Ovation-backup-2026-03-02-090000")
                == .gone("Ovation-backup-2026-03-02-090000"))
    }

    /// A LISTING THAT LEAVES IT OUT IS NOT PROOF IT WAS DELETED. A share or a
    /// sync folder can list short, and a problem resolved as gone is not raised
    /// again, so the archive is looked for directly before anything is resolved
    /// (L211, L119). Here it is there, so it is checked like any other.
    @Test("an archive a short listing leaves out, and that is there, is checked rather than gone")
    func aShortListingIsNotGone() throws {
        let world = try World()
        let archive = try world.service.takeBackup(now: world.instant).archive
        _ = try world.service.takeBackup(now: world.instant.addingTimeInterval(86_400))
        let service = BackupService(
            dataDirectory: world.dataDirectory, backupsDirectory: world.backupsDirectory,
            dailyKeep: 3, referencedDocuments: { [reference = world.receiptReference] _ in [reference] },
            fileManager: MisreportingFileManager(hiding: archive.lastPathComponent))

        #expect(service.reverify(archiveNamed: archive.lastPathComponent)
                == .verified(archive.lastPathComponent))
    }

    /// And when the direct look cannot answer either, nothing is concluded.
    @Test("an archive left out of the listing that cannot be looked up directly is not gone")
    func anUnstattableArchiveIsNotGone() throws {
        let world = try World()
        let archive = try world.service.takeBackup(now: world.instant).archive
        _ = try world.service.takeBackup(now: world.instant.addingTimeInterval(86_400))
        let service = BackupService(
            dataDirectory: world.dataDirectory, backupsDirectory: world.backupsDirectory,
            dailyKeep: 3, referencedDocuments: { _ in [] },
            fileManager: MisreportingFileManager(hiding: archive.lastPathComponent,
                                                 refusingToStat: true))

        guard case .couldNotRead = service.reverify(archiveNamed: archive.lastPathComponent) else {
            Issue.record("an archive nobody could look up was reported gone")
            return
        }
    }

    /// A FOLDER LISTING NO ARCHIVE AT ALL is not evidence about one of them: a sync
    /// folder that has not filled yet looks exactly like this, and retention never
    /// deletes the newest, so a folder Ovation has backed up into is never empty.
    @Test("a folder that lists no archive at all proves nothing gone")
    func anEmptyListingIsNotGone() throws {
        let world = try World()

        guard case .couldNotRead = world.service.reverify(
            archiveNamed: "Ovation-backup-2026-03-02-090000") else {
            Issue.record("a folder holding no archive reported one gone")
            return
        }
    }

    /// A FOLDER THAT CANNOT BE LISTED IS NOT AN EMPTY ONE. A share that is not
    /// mounted must never resolve a problem as though its archive were deleted
    /// (L119, L211).
    @Test("a folder that cannot be listed is not an archive gone")
    func anUnlistableFolderIsNotGone() throws {
        let world = try World()
        let service = BackupService(
            dataDirectory: world.dataDirectory,
            backupsDirectory: world.root.appendingPathComponent("not mounted", isDirectory: true),
            dailyKeep: 3, referencedDocuments: { _ in [] })

        guard case .couldNotRead = service.reverify(archiveNamed: "Ovation-backup-2026-03-02-090000")
        else {
            Issue.record("an unlistable folder answered as though it had been read")
            return
        }
    }

    /// A directory by that name with no manifest cannot be judged, which is not
    /// the same as not being there.
    @Test("an archive whose manifest has gone is not gone")
    func aManifestlessArchiveIsNotGone() throws {
        let world = try World()
        let archive = try world.service.takeBackup(now: world.instant).archive
        try FileManager.default.removeItem(
            at: archive.appendingPathComponent(BackupManifest.filename))

        guard case .couldNotRead = world.service.reverify(archiveNamed: archive.lastPathComponent)
        else {
            Issue.record("an archive with no manifest was reported gone or judged")
            return
        }
    }

    /// AN EMPTY FOLDER IS ITS OWN ANSWER, never a pass. A re-check that examined
    /// nothing must not read like one that found nothing wrong (L98).
    @Test("a folder with no archives says it checked nothing")
    func nothingToCheckIsItsOwnAnswer() throws {
        let world = try World()

        #expect(try world.service.reverifyOneArchive(now: world.instant) == .nothingToCheck)
    }

    /// EVERY ARCHIVE COMES ROUND WITHIN A BOUNDED TIME, and the rotation is
    /// derived from the day rather than from a stored cursor: a cursor is a second
    /// source of truth that can disagree with the folder, and one that is lost
    /// restarts the rotation for ever (L58, L70).
    @Test("the archive checked moves with the day, so every one comes round")
    func theRotationCoversEveryArchive() throws {
        let world = try World()
        for day in 0..<3 {
            _ = try world.service.takeBackup(
                now: world.instant.addingTimeInterval(Double(day) * 86_400))
        }

        var checked: Set<String> = []
        for day in 0..<3 {
            let outcome = try world.service.reverifyOneArchive(
                now: world.instant.addingTimeInterval(Double(day) * 86_400))
            if case .verified(let name) = outcome { checked.insert(name) }
        }

        #expect(checked.count == 3, "the rotation checked \(checked.count) of 3 archives")
    }

    // MARK: the folder holds three growing things, not one (ovation#233)

    /// PRE RESTORE SNAPSHOTS AND FAILED BACKUP EVIDENCE ARE OUTSIDE RETENTION.
    /// Both are full copies of everything Ovation holds, both accumulate one per
    /// event, and neither is an archive, so the rule that governs archives never
    /// looked at them. A bad week of failing backups is a full copy per launch,
    /// on a volume that may be a NAS, at the moment something is already wrong.
    @Test("old failed backup evidence is rotated too, and the newest is kept")
    func evidenceIsRotated() throws {
        let world = try World(dailyKeep: 1)
        for index in 0..<5 {
            world.plantArchive(named: String(format: "%@2026-04-%02d-090000",
                                             BackupService.unverifiedPrefix, index + 1))
        }

        let outcome = try world.service.rotate(now: world.april(10))

        #expect(outcome.deleted.count == 2,
                "expected the oldest evidence to go, got \(outcome.deleted)")
        #expect(outcome.kept.contains("\(BackupService.unverifiedPrefix)2026-04-05-090000"))
    }

    /// AND THE SAME FOR THE SNAPSHOT TAKEN BEFORE A RESTORE, which nothing has
    /// ever removed.
    @Test("pre restore snapshots are rotated too")
    func snapshotsAreRotated() throws {
        let world = try World(dailyKeep: 1)
        for index in 0..<5 {
            world.plantArchive(named: String(format: "%@2026-04-%02d-090000",
                                             BackupService.snapshotPrefix, index + 1))
        }

        let outcome = try world.service.rotate(now: world.april(10))

        #expect(outcome.deleted.count == 2)
    }

    /// WHAT THE FOLDER COSTS, measured rather than assumed. Every archive is a
    /// full uncompressed copy, so the number grows with the receipts, and the
    /// only honest way to set a ceiling is to know the figure first.
    @Test("the folder can say how much disk it is using")
    func theFolderSaysWhatItCosts() throws {
        let world = try World()
        _ = try world.service.takeBackup(now: world.instant)

        let bytes = try world.service.folderBytes()

        #expect(bytes > 0)
    }

    // MARK: a refusal carries its cause (ovation#229)

    /// `BackupService` caught the underlying file system error and threw the PATH
    /// alone, so a volume that is gone, a disk that is full and a permission macOS
    /// withdrew all rendered one sentence through
    /// `StoreLaunchSequence.backupCondition(for:)`. Those are the three likeliest
    /// causes on this configuration and they need three different actions from
    /// Dan, so a refusal that names none of them is a refusal he cannot act on
    /// (L11, L148).
    ///
    /// DRIVEN AGAINST A REAL FAILURE, not an injected error. A case that threw
    /// `couldNotWrite` at a seam would assert the sentence and say nothing about
    /// whether anything ever puts a cause in it (L52).
    @Test("a backup that cannot create its staging directory says WHY")
    func aWriteRefusalCarriesTheUnderlyingCause() throws {
        let world = try World()
        // A FILE standing where the backups directory belongs, so the real
        // `createDirectory` fails for a real reason the system describes.
        let blocked = world.root.appendingPathComponent("Blocked", isDirectory: false)
        try Data("not a directory".utf8).write(to: blocked)
        let service = BackupService(dataDirectory: world.dataDirectory,
                                    backupsDirectory: blocked,
                                    dailyKeep: 3,
                                    referencedDocuments: { _ in [] })

        var thrown: BackupError?
        do {
            _ = try service.takeBackup(now: world.instant)
        } catch let error as BackupError {
            thrown = error
        }

        guard case .couldNotWrite(let detail) = try #require(thrown) else {
            Issue.record("expected couldNotWrite, got \(String(describing: thrown))")
            return
        }
        // THE EXACT BARE PATH, computed rather than guessed, so the assertion can
        // only pass when something was appended to it. A first version asserted
        // that the detail was merely LONGER than the folder name, which a full
        // temp path satisfies on its own: it passed with the cause stripped out,
        // which is the shape of an assertion that measures nothing (L140).
        let bare = blocked.appendingPathComponent(
            BackupService.stagingPrefix + BackupService.stamp(for: world.instant),
            isDirectory: true).standardizedFileURL.path
        #expect(detail.hasPrefix(bare), "the refusal no longer names the path: \(detail)")
        #expect(detail != bare, "the refusal names the path and nothing about why")
    }

    // MARK: an archive is tellable from the wreckage of one (ovation#226)

    /// THE LIST OF ARCHIVES IS WHAT THREE LATER RULES READ: the once a day
    /// trigger, the staleness notice and retention. Until now `takeBackup` built
    /// straight into the final name and every throw after the first line left a
    /// directory carrying today's stamp behind, with the verification failure
    /// path leaving one DELIBERATELY, as evidence. So one failed backup
    /// suppressed its own retry for the rest of the day, silenced staleness, and
    /// could become the permanent monthly keeper (L121, L421, L334).
    @Test("an archive that did not verify is not one of the archives")
    func wreckageIsNotAnArchive() throws {
        let world = try World()
        world.service.willVerify = { archive in
            try FileManager.default.removeItem(
                at: archive.appendingPathComponent("Ovation.store"))
        }

        #expect(throws: BackupError.self) {
            try world.service.takeBackup(now: world.instant)
        }

        #expect(try world.service.archives().isEmpty)
    }

    /// AND THE EVIDENCE SURVIVES, under its own name. The archive that failed is
    /// the only record of what went wrong, so it is kept and merely stops
    /// counting as a backup. Deleting it would answer the first case by
    /// destroying the diagnosis (L277).
    @Test("the archive that did not verify is kept, under a name of its own")
    func wreckageIsKeptSeparately() throws {
        let world = try World()
        world.service.willVerify = { archive in
            try FileManager.default.removeItem(
                at: archive.appendingPathComponent("Ovation.store"))
        }

        #expect(throws: BackupError.self) {
            try world.service.takeBackup(now: world.instant)
        }

        let left = try FileManager.default.contentsOfDirectory(
            atPath: world.backupsDirectory.path)
        #expect(left.contains { $0.hasPrefix(BackupService.unverifiedPrefix) })
    }

    /// A FAILURE BEFORE THE MANIFEST LEAVES NOTHING TO ACCUMULATE. There is no
    /// diagnosis inside a half copied directory that the thrown error does not
    /// already carry, and a leftover per failed launch is an unbounded leak into
    /// the folder Dan chose.
    @Test("a backup that failed before it could verify leaves nothing behind")
    func aFailureBeforeVerifyingLeavesNothing() throws {
        let world = try World()
        try FileManager.default.removeItem(at: world.dataDirectory
            .appendingPathComponent("documents"))

        #expect(throws: BackupError.requiredMemberMissing("documents")) {
            try world.service.takeBackup(now: world.instant)
        }

        let left = try FileManager.default.contentsOfDirectory(
            atPath: world.backupsDirectory.path)
        #expect(left.isEmpty)
    }

    /// A DIRECTORY WEARING THE NAME IS NOT AN ARCHIVE. A Synology conflict copy,
    /// a half finished sync, or anything else that lands in the folder with the
    /// right prefix must not be able to answer for a backup that was never taken
    /// (L100, L412).
    @Test("a directory carrying the prefix and no manifest is not an archive")
    func aDirectoryWithNoManifestIsNotAnArchive() throws {
        let world = try World()
        let impostor = world.backupsDirectory
            .appendingPathComponent("Ovation-backup-2099-01-01-000000 (conflicted copy)",
                                    isDirectory: true)
        try FileManager.default.createDirectory(at: impostor,
                                                withIntermediateDirectories: true)

        #expect(try world.service.archives().isEmpty)
    }

    /// THE CONTROL. Without it every assertion above is satisfied by a service
    /// that never produces an archive at all (L159).
    @Test("a backup that verified IS one of the archives, and leaves no staging behind")
    func aGoodBackupIsAnArchive() throws {
        let world = try World()

        let archive = try world.service.takeBackup(now: world.instant).archive

        #expect(try world.service.archives() == [archive])
        let left = try FileManager.default.contentsOfDirectory(
            atPath: world.backupsDirectory.path)
        #expect(!left.contains { $0.hasPrefix(BackupService.stagingPrefix) })
    }

    // MARK: an archive is judged by the plan it was written under (ovation#610)
    //
    // PR #573 added launch-backups.jsonl to the plan, and every archive written
    // before it stopped verifying, although every file in it was exactly as
    // written: the verifier held each archive to TODAY's plan. The restore runs the
    // same verifier, so it refused all four of Dan's older archives.

    /// Dan's case. An archive from before the launch backup record was declared
    /// does not mention it at all, and that is correct for the plan it was
    /// written under.
    @Test("an archive written before an optional member was declared still verifies")
    func anArchiveFromBeforeAnOptionalMemberVerifies() throws {
        let world = try World()
        let archive = try world.service.takeBackup(now: world.instant).archive
        try Self.writtenByAnOlderBuild(archive, lacking: [LaunchBackupLog.filename],
                                       createdAt: Self.noon(2026, 9, 17))

        let report = try world.service.verify(archive: archive)

        #expect(report.failures == [])
    }

    /// AN INSTALLED BUILD LAGS MAIN. The 2026-09-27 archive was written a day
    /// after #573 merged, by a build installed before it, so a rule that compared
    /// only the day a member was declared with the archive's own date would still
    /// call that archive short. A build recorded every member it knew, so a member
    /// the manifest does not mention at all is one its build did not know.
    @Test("an archive written after a member was declared, by a build older than it, still verifies")
    func anArchiveFromALaggingBuildVerifies() throws {
        let world = try World()
        let archive = try world.service.takeBackup(now: world.instant).archive
        try Self.writtenByAnOlderBuild(archive, lacking: [LaunchBackupLog.filename],
                                       createdAt: Self.noon(2026, 9, 27))

        let report = try world.service.verify(archive: archive)

        #expect(report.failures == [])
    }

    /// THE REFUSAL STAYS WHERE IT BELONGS. A manifest that names the plan it was
    /// written under, and leaves out one of that plan's members, is short, and
    /// says so with the verdict it always had. This is also what `takeBackup`'s
    /// own check sees, because every backup it takes now names its plan.
    @Test("a manifest that names its plan and omits one of its members is refused")
    func aManifestNamingItsPlanIsHeldToIt() throws {
        let world = try World()
        let archive = try world.service.takeBackup(now: world.instant).archive
        let named = try Self.manifestJSON(of: archive)["planVersion"] as? Int
        let version = try #require(named, "a backup does not record the plan it was written under")
        try Self.writtenByAnOlderBuild(archive, lacking: [LaunchBackupLog.filename],
                                       createdAt: Self.noon(2026, 9, 27),
                                       planVersion: version)

        let report = try world.service.verify(archive: archive)

        #expect(report.failures.map(\.path) == [LaunchBackupLog.filename])
        #expect(report.failures.map(\.verdict.rawValue) == ["memberMissing"])
    }

    /// Part (4) of the issue. The archive holds no launch backup record, so the
    /// restore has nothing to put back, and the live one is the only record of the
    /// launches since: replacing it with nothing would lose them.
    @Test("restoring an archive with no launch backup record leaves the live record alone")
    func restoringAnOlderArchiveLeavesTheLaunchRecordAlone() throws {
        let world = try World()
        let archive = try world.service.takeBackup(now: world.instant).archive
        try Self.writtenByAnOlderBuild(archive, lacking: [LaunchBackupLog.filename],
                                       createdAt: Self.noon(2026, 9, 17))
        let live = world.dataDirectory.appendingPathComponent(LaunchBackupLog.filename)
        let timings = Data("{\"outcome\":\"taken\"}\n".utf8)
        try timings.write(to: live)

        try world.service.restore(from: archive, now: world.instant.addingTimeInterval(60))

        #expect(try Data(contentsOf: live) == timings)
    }

    /// Rewrites an archive this suite took into what an older build would have
    /// written: without the named members, without a plan version unless one is
    /// given, and dated as given. Done on the JSON rather than the type, because
    /// the point is the bytes an older build put on disk.
    static func writtenByAnOlderBuild(_ archive: URL, lacking paths: Set<String>,
                                      createdAt: Date, planVersion: Int? = nil) throws {
        var json = try manifestJSON(of: archive)
        let members = try #require(json["members"] as? [[String: Any]])
        json["members"] = members.filter { !paths.contains($0["path"] as? String ?? "") }
        let files = try #require(json["files"] as? [[String: Any]])
        json["files"] = files.filter { record in
            let path = record["path"] as? String ?? ""
            return !paths.contains { path == $0 || path.hasPrefix($0 + "/") }
        }
        for path in paths {
            try? FileManager.default.removeItem(at: archive.appendingPathComponent(path))
        }
        json["createdAt"] = createdAt.timeIntervalSinceReferenceDate
        json["dayKey"] = BusinessCalendar.dayKey(for: createdAt)
        json["planVersion"] = planVersion
        try JSONSerialization.data(withJSONObject: json, options: [.prettyPrinted, .sortedKeys])
            .write(to: archive.appendingPathComponent(BackupManifest.filename))
    }

    static func manifestJSON(of archive: URL) throws -> [String: Any] {
        let data = try Data(contentsOf: archive.appendingPathComponent(BackupManifest.filename))
        return try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    // MARK: restoring

    @Test("restoring puts the archived bytes back")
    func restoringReplacesTheData() throws {
        let world = try World()
        let archive = try world.service.takeBackup(now: world.instant).archive

        try Data("{\"action\":\"something else\"}\n".utf8).write(
            to: world.dataDirectory.appendingPathComponent("problems.jsonl"))

        try world.service.restore(from: archive, now: world.instant.addingTimeInterval(60))

        let restored = try Data(contentsOf: world.dataDirectory
            .appendingPathComponent("problems.jsonl"))
        #expect(String(data: restored, encoding: .utf8) == "{\"action\":\"raised\"}\n")
    }

    @Test("restoring takes a snapshot of what is there FIRST")
    func restoringSnapshotsTheCurrentState() throws {
        // L5. The state being overwritten may be the only copy of something, and
        // it is certainly the only evidence of what went wrong.
        let world = try World()
        let archive = try world.service.takeBackup(now: world.instant).archive
        try Data("the state at the moment of the restore".utf8).write(
            to: world.dataDirectory.appendingPathComponent("problems.jsonl"))

        try world.service.restore(from: archive, now: world.instant.addingTimeInterval(60))

        let snapshots = try world.service.preRestoreSnapshots()
        #expect(snapshots.count == 1)
        let kept = try Data(contentsOf: try #require(snapshots.first)
            .appendingPathComponent("problems.jsonl"))
        #expect(String(data: kept, encoding: .utf8) == "the state at the moment of the restore")
    }

    @Test("a snapshot is taken even when the current state is too broken to back up")
    func theSnapshotDoesNotRequireAHealthyState() throws {
        // A restore is what somebody does when things are broken, so requiring a
        // full backup first would refuse the remedy precisely when it is needed
        // (L362). The snapshot copies whatever is there, in whatever state.
        let world = try World()
        let archive = try world.service.takeBackup(now: world.instant).archive
        try FileManager.default.removeItem(
            at: world.dataDirectory.appendingPathComponent("problems.jsonl"))

        try world.service.restore(from: archive, now: world.instant.addingTimeInterval(60))

        #expect(try world.service.preRestoreSnapshots().count == 1)
    }

    @Test("an archive that does not verify restores NOTHING")
    func aBadArchiveIsNotRestored() throws {
        // Never destroy good state before its replacement is verified to exist.
        let world = try World()
        let archive = try world.service.takeBackup(now: world.instant).archive
        try FileManager.default.removeItem(
            at: archive.appendingPathComponent("documents/\(world.receiptPath)"))
        try Data("the live state".utf8).write(
            to: world.dataDirectory.appendingPathComponent("problems.jsonl"))

        #expect(throws: BackupError.self) {
            try world.service.restore(from: archive, now: world.instant.addingTimeInterval(60))
        }

        let live = try Data(contentsOf: world.dataDirectory
            .appendingPathComponent("problems.jsonl"))
        #expect(String(data: live, encoding: .utf8) == "the live state")
        #expect(try world.service.preRestoreSnapshots().isEmpty)
    }

    @Test("restoring leaves the Gmail credential store exactly where it was")
    func restoringDoesNotTouchTheCredentialStore() throws {
        // The credential store is never IN a backup, so a restore cannot bring
        // one back. What it must also not do is delete the live one as a side
        // effect of being thorough: that would log Dan out of his mailbox for a
        // reason nothing told him about.
        let world = try World()
        let token = Data("{\"refresh_token\":\"fabricated\"}".utf8)
        let tokenURL = world.dataDirectory.appendingPathComponent("gmail-tokens.json")
        try token.write(to: tokenURL)
        let archive = try world.service.takeBackup(now: world.instant).archive

        try world.service.restore(from: archive, now: world.instant.addingTimeInterval(60))

        #expect(try Data(contentsOf: tokenURL) == token)
    }

    @Test("and no snapshot carries the credential store out of the machine either")
    func theSnapshotExcludesTheCredentialStore() throws {
        let world = try World()
        let tokenURL = world.dataDirectory.appendingPathComponent("gmail-tokens.json")
        try Data("{\"refresh_token\":\"fabricated\"}".utf8).write(to: tokenURL)
        let archive = try world.service.takeBackup(now: world.instant).archive

        try world.service.restore(from: archive, now: world.instant.addingTimeInterval(60))

        let snapshot = try #require(try world.service.preRestoreSnapshots().first)
        #expect(!FileManager.default.fileExists(
            atPath: snapshot.appendingPathComponent("gmail-tokens.json").path))
    }

    // MARK: the booking queue (ovation#253)
    //
    // From a week after a shoot until the drain runs, the queue file is the only
    // record anywhere that the shoot happened and was meant to be billed: Downbeat
    // deletes the booking after seven days and nothing but the drain deletes the
    // file. It was in no archive, and the archive did not even say so.

    @Test("an archive carries the booking queue and Downbeat's record of it")
    func theQueueIsCarried() throws {
        let world = try World()
        let queued = try queue("0D5E7C21-5A3B-4C8E-9F10-000000000001", "a queued booking", in: world)
        try Data("{\"queued\":[]}".utf8).write(to: downbeatLedger(in: world))

        let archive = try world.service.takeBackup(now: world.instant).archive

        #expect(FileManager.default.fileExists(atPath: archive
            .appendingPathComponent("booking-queue/\(queued.lastPathComponent)").path))
        #expect(FileManager.default.fileExists(atPath: archive
            .appendingPathComponent("downbeat-queued-bookings.json").path))
        let members = try world.manifest(of: archive).members
        #expect(members.first { $0.path == "booking-queue" }?.status == .copied)
        #expect(members.first { $0.path == "downbeat-queued-bookings.json" }?.status == .copied)
    }

    @Test("a data folder Downbeat has never queued into still backs up, and says so")
    func noQueueIsLegitimatelyAbsent() throws {
        // Neither exists until Downbeat commits its first booking, so requiring
        // them would refuse every backup on a fresh installation (L98).
        let world = try World()

        let archive = try world.service.takeBackup(now: world.instant).archive

        let members = try world.manifest(of: archive).members
        #expect(members.first { $0.path == "booking-queue" }?.status == .legitimatelyAbsent)
        #expect(members.first { $0.path == "downbeat-queued-bookings.json" }?.status
                == .legitimatelyAbsent)
        #expect(try world.service.verify(archive: archive).isVerified)
    }

    @Test("restoring puts a lost booking back WITHOUT deleting or overwriting one that is there")
    func restoringAddsQueuedBookingsAndDeletesNone() throws {
        // Restore replaces a member by deleting what is there and copying the
        // archive's copy in. For the queue that would delete every booking
        // committed after the backup, each the only record of its shoot (L5). So
        // the queue is ADDED TO, and a file already there is Downbeat's current
        // record, never an older one to overwrite.
        let world = try World()
        let lost = try queue("0D5E7C21-5A3B-4C8E-9F10-000000000002", "lost since the backup", in: world)
        let rewritten = try queue("0D5E7C21-5A3B-4C8E-9F10-000000000003", "as it was at the backup", in: world)
        let archive = try world.service.takeBackup(now: world.instant).archive

        try FileManager.default.removeItem(at: lost)
        try Data("rewritten by Downbeat since".utf8).write(to: rewritten)
        let since = try queue("0D5E7C21-5A3B-4C8E-9F10-000000000004", "committed after the backup", in: world)

        let result = try world.service.restore(from: archive,
                                               now: world.instant.addingTimeInterval(60))

        #expect(try String(contentsOf: lost, encoding: .utf8) == "lost since the backup")
        #expect(try String(contentsOf: rewritten, encoding: .utf8) == "rewritten by Downbeat since")
        #expect(try String(contentsOf: since, encoding: .utf8) == "committed after the backup")
        #expect(result.bookingsAddedBack == [lost.lastPathComponent])
        #expect(result.bookingsHeldBack.isEmpty)
    }

    @Test("Downbeat's record of what it queued is kept in the backup and never put back")
    func downbeatsLedgerIsNeverRestored() throws {
        // It is Downbeat's file, rewritten at every commit, so an older copy put
        // back would erase every booking Downbeat recorded since, and the
        // reconciliation reads it as its independent record of what was handed
        // over (Dan, 2026-09-12).
        let world = try World()
        try Data("as Downbeat had it at the backup".utf8).write(to: downbeatLedger(in: world))
        let archive = try world.service.takeBackup(now: world.instant).archive
        // The positive half in the same fixture, so a ledger that never reached
        // the archive cannot pass the half below (L159).
        #expect(FileManager.default.fileExists(atPath: archive
            .appendingPathComponent("downbeat-queued-bookings.json").path))
        try Data("as Downbeat has it now".utf8).write(to: downbeatLedger(in: world))

        try world.service.restore(from: archive, now: world.instant.addingTimeInterval(60))

        #expect(try String(contentsOf: downbeatLedger(in: world), encoding: .utf8)
                == "as Downbeat has it now")
    }

    @Test("a consumed booking ledger restore cannot read holds every booking back, wherever it is",
          arguments: [true, false])
    func aConsumedLedgerHoldsTheQueueBack(ledgerIsLive: Bool) throws {
        // A booking the drain already invoiced, handed back to the drain, is a
        // second invoice to a client. Only the consumed booking ledger can say
        // which were invoiced, and its shape is ovation#31's to define, so a
        // restore that finds one, in the data folder OR in the archive, holds the
        // queue back rather than guessing (L42). None at all means the drain has
        // never run, because it writes the ledger in the same save as the invoice
        // (ovation#32).
        let world = try World()
        let ledger = world.dataDirectory.appendingPathComponent("consumed-bookings.jsonl")
        let lost = try queue("0D5E7C21-5A3B-4C8E-9F10-000000000005", "possibly already invoiced", in: world)
        if !ledgerIsLive { try Data("{}\n".utf8).write(to: ledger) }
        let archive = try world.service.takeBackup(now: world.instant).archive
        try FileManager.default.removeItem(at: lost)
        if ledgerIsLive {
            try Data("{}\n".utf8).write(to: ledger)
        } else {
            try FileManager.default.removeItem(at: ledger)
        }

        let result = try world.service.restore(from: archive,
                                               now: world.instant.addingTimeInterval(60))

        #expect(!FileManager.default.fileExists(atPath: lost.path))
        #expect(result.bookingsHeldBack == [lost.lastPathComponent])
        #expect(result.bookingsAddedBack.isEmpty)
    }

    /// Writes one queue file the way Downbeat names it, into the fixture's own
    /// data folder, never the real queue (PRD 29a).
    private func queue(_ bookingId: String, _ contents: String, in world: World) throws -> URL {
        let queue = world.dataDirectory.appendingPathComponent("booking-queue", isDirectory: true)
        try FileManager.default.createDirectory(at: queue, withIntermediateDirectories: true)
        let file = queue.appendingPathComponent("\(bookingId).json")
        try Data(contents.utf8).write(to: file)
        return file
    }

    private func downbeatLedger(in world: World) -> URL {
        world.dataDirectory.appendingPathComponent("downbeat-queued-bookings.json")
    }

    // MARK: a restore that stops partway (ovation#258)
    //
    // Restore takes a snapshot of the data folder, then replaces members one at a
    // time. A write failing after the first member has been replaced leaves the
    // folder part restored, and it was reported exactly like a failure before
    // anything was touched: "Nothing in Ovation has been changed".

    @Test("a restore that stops partway names what it put back, where it stopped, and the snapshot")
    func aRestoreThatStopsPartwaySaysHowFarItGot() throws {
        let world = try World()
        let archive = try world.service.takeBackup(now: world.instant).archive
        let reference = world.receiptReference
        // `problems.jsonl` is the first member put back and `documents` the second.
        let service = BackupService(
            dataDirectory: world.dataDirectory,
            backupsDirectory: world.backupsDirectory,
            dailyKeep: world.dailyKeep,
            referencedDocuments: { _ in [reference] },
            fileManager: RefusingFileManager(refusing: "documents", in: world.dataDirectory))

        var thrown: Error?
        do {
            try service.restore(from: archive, now: world.instant.addingTimeInterval(60))
        } catch {
            thrown = error
        }

        let snapshot = try #require(try world.service.preRestoreSnapshots().first)
        // THE CAUSE TRAVELS TOO (ovation#269). A full disk, a permission macOS
        // withdrew and a drive that went away need three different actions, so
        // the refused write's own description is carried rather than discarded at
        // the boundary (L11). The fixture refuses with a known error, so the
        // expected text is that error's, not a string typed here.
        #expect(thrown as? BackupError == .restoredPartway(
            replaced: ["problems.jsonl"],
            failedAt: "documents",
            snapshot: snapshot.lastPathComponent,
            cause: CocoaError(.fileWriteNoPermission).localizedDescription))
    }

    /// A CAUSE OVATION RAISED ITSELF IS SAID IN WORDS (ovation#269). The queue is
    /// read through `bookingsMissing`, which turns a refused listing into
    /// `BackupError.couldNotRead`, and that error's `localizedDescription` is
    /// Foundation's "The operation couldn't be completed" with a type name and a
    /// number: a sentence that claims a cause without stating one (L11).
    @Test("a restore stopped by Ovation's own refusal names what could not be read")
    func aPartwayCauseFromOvationItselfNamesThePath() throws {
        let world = try World()
        _ = try queue("0D5E7C21-5A3B-4C8E-9F10-000000000021", "a queued booking", in: world)
        let archive = try world.service.takeBackup(now: world.instant).archive
        let archivedQueue = archive.appendingPathComponent("booking-queue", isDirectory: true)
        let reference = world.receiptReference
        let service = BackupService(
            dataDirectory: world.dataDirectory,
            backupsDirectory: world.backupsDirectory,
            dailyKeep: world.dailyKeep,
            referencedDocuments: { _ in [reference] },
            fileManager: UnlistableFileManager(refusing: archivedQueue))

        var thrown: Error?
        do {
            try service.restore(from: archive, now: world.instant.addingTimeInterval(60))
        } catch {
            thrown = error
        }

        guard case .restoredPartway(_, let failedAt, _, let cause) = thrown as? BackupError else {
            Issue.record("a restore refused while reading the queue was reported as \(String(describing: thrown))")
            return
        }
        #expect(failedAt == "booking-queue")
        #expect(cause.contains(archivedQueue.standardizedFileURL.path),
                "the cause did not name what could not be read: \(cause)")
        #expect(!cause.contains("BackupError"))
    }

    @Test("a restore whose snapshot cannot be taken changes nothing, and does not say otherwise")
    func aRestoreWhoseSnapshotFailsChangesNothing() throws {
        // The other half of the distinction (L151): "nothing has been changed" is
        // TRUE when the snapshot itself fails, because nothing is replaced until
        // it exists, and that must stay a different outcome from a partway stop.
        let world = try World()
        let archive = try world.service.takeBackup(now: world.instant).archive
        let live = world.dataDirectory.appendingPathComponent("problems.jsonl")
        try Data("the live state".utf8).write(to: live)
        let when = world.instant.addingTimeInterval(60)
        let snapshotFolder = world.backupsDirectory
            .appendingPathComponent(BackupService.snapshotPrefix + BackupService.stamp(for: when),
                                    isDirectory: true)
        let reference = world.receiptReference
        let service = BackupService(
            dataDirectory: world.dataDirectory,
            backupsDirectory: world.backupsDirectory,
            dailyKeep: world.dailyKeep,
            referencedDocuments: { _ in [reference] },
            fileManager: RefusingFileManager(refusing: "problems.jsonl", in: snapshotFolder))

        var thrown: Error?
        do {
            try service.restore(from: archive, now: when)
        } catch {
            thrown = error
        }

        #expect(thrown is BackupError)
        if case .restoredPartway = thrown as? BackupError {
            Issue.record("a restore that never replaced anything was reported as partway")
        }
        #expect(try String(contentsOf: live, encoding: .utf8) == "the live state")
    }

    // MARK: what the STORE references, not what the backup copied (ovation#104)

    @Test("a receipt the store REFERENCES and the archive lacks REFUSES the backup")
    func aReferencedDocumentMissingFromTheArchiveRefuses() throws {
        // The gap PRD 5.29 and plan 1.8 both describe and nothing implemented.
        // The old verification walked what it had STAGED and hashed those files,
        // so every file it recorded was present and matched, which says nothing
        // about whether a document the store points at is in there at all. It
        // was vacuously complete only while nothing referenced a document, and
        // Expense.receipt now does (L98, L63).
        //
        // It REFUSES rather than reports, because takeBackup verifies before it
        // rotates: an archive missing a receipt must never evict the one that
        // still has it (L5).
        let world = try World()
        let ghost = ReferencedDocument(relativePath: "de/adbeef.pdf",
                                       sha256: String(repeating: "d", count: 64))
        let service = world.service(referencing: [world.receiptReference, ghost])

        #expect(throws: BackupError.verificationFailed(
            [.init(path: ghost.relativePath, verdict: .referencedDocumentAbsent)])) {
            try service.takeBackup(now: world.instant)
        }
    }

    @Test("a referenced receipt whose bytes changed is its OWN verdict, not merely absent")
    func aReferencedDocumentWithWrongBytesFails() throws {
        // Distinct causes, distinct verdicts, because the remedies differ: one
        // is a receipt that never reached the archive, the other is one that
        // reached it damaged (L11).
        let world = try World()
        let service = world.service(referencing: [world.receiptReference])
        let archive = try service.takeBackup(now: world.instant).archive
        let copied = archive.appendingPathComponent("documents/\(world.receiptPath)")
        try Data(String(repeating: "x", count: 9).utf8).write(to: copied, options: .atomic)

        let report = try service.verify(archive: archive)

        #expect(report.failures.contains {
            $0.path == world.receiptPath && $0.verdict == .referencedDocumentMismatch
        })
    }

    @Test("a document NOTHING references is reported without refusing the backup")
    func anOrphanIsANoticeNotAFailure() throws {
        // The archive holds everything the store points at, so the backup did
        // its job. Refusing over a spare file would leave Dan with yesterday's
        // backup because of something harmless, and an orphan and a lost receipt
        // need opposite remedies (L11, L5).
        //
        // Putting orphans in `failures` was tried and did exactly that: the
        // backup threw and no archive was written at all.
        let world = try World()
        let service = world.service(referencing: [])

        let archive = try service.takeBackup(now: world.instant).archive
        let report = try service.verify(archive: archive)

        #expect(report.isVerified)
        #expect(report.failures.isEmpty)
        #expect(report.orphans.contains(world.receiptPath))
    }

    @Test("with every referenced receipt present and intact, it verifies")
    func theHappyPathStillVerifies() throws {
        // The positive control. Without it the three above could all pass while
        // the check refused every archive ever taken (L159).
        let world = try World()
        let service = world.service(referencing: [world.receiptReference])
        let archive = try service.takeBackup(now: world.instant).archive

        let report = try service.verify(archive: archive)

        #expect(report.isVerified)
        #expect(report.failures.isEmpty)
    }

    // MARK: an archive is judged by what ITS OWN store referenced (ovation#612)

    /// THE RECEIPT ATTACHED SINCE IS NOT THE ARCHIVE'S BUSINESS. The re-check
    /// compared each old archive with what the LIVE store points at today, so the
    /// first receipt attached after an archive was written made that archive fail
    /// with `referencedDocumentAbsent` and raise "Old backup broken", though nothing
    /// in it had changed (L1013). The stores here are real SQLite files read by the
    /// production reader, because a closure that ignores which store it is handed
    /// cannot tell the two stores apart (L52).
    @Test("a receipt attached after an archive was written does not break that archive")
    func aReceiptAttachedLaterLeavesAnOlderArchiveVerifying() throws {
        let world = try World()
        let service = try world.readingRealStores(referencing: [world.receiptReference])
        let archive = try service.takeBackup(now: world.instant).archive

        let later = try world.attachReceipt("a receipt attached later")

        #expect(try world.referencesOfTheLiveStore().contains(later))
        #expect(try service.reverifyOneArchive(now: world.instant)
                == .verified(archive.lastPathComponent))
    }

    /// The restore runs the same check, so it refused the same archive for the
    /// same receipt, although what it puts back is that archive's own store,
    /// which never pointed at it.
    @Test("a receipt attached after an archive was written does not refuse its restore")
    func aReceiptAttachedLaterDoesNotRefuseTheRestore() throws {
        let world = try World()
        let service = try world.readingRealStores(referencing: [world.receiptReference])
        let archive = try service.takeBackup(now: world.instant).archive
        _ = try world.attachReceipt("a receipt attached later")

        try service.restore(from: archive, now: world.instant.addingTimeInterval(60))
    }

    /// THE POSITIVE CONTROL (L159): what the archive's OWN store points at is
    /// still required, so a receipt it referenced and no longer holds fails.
    @Test("a receipt the archive's own store references and the archive lacks still fails")
    func aReceiptTheArchivedStoreReferencesIsStillRequired() throws {
        let world = try World()
        let service = try world.readingRealStores(referencing: [world.receiptReference])
        let archive = try service.takeBackup(now: world.instant).archive
        try FileManager.default.removeItem(
            at: archive.appendingPathComponent("documents/\(world.receiptPath)"))

        let report = try service.verify(archive: archive)

        #expect(report.failures.contains {
            $0.path == world.receiptPath && $0.verdict == .referencedDocumentAbsent
        })
    }

    /// A STORE COPY THAT HAS CHANGED IS REPORTED AS CHANGED. Its references are
    /// not read, because what a damaged store says it pointed at is the damage,
    /// and reading one that no longer parses would throw the whole check into
    /// "could not read", which raises nothing, so bit rot in the one file that
    /// holds every invoice would go unsaid (L11).
    @Test("an archive whose store has changed says so rather than failing to be read")
    func aChangedArchivedStoreIsReportedNotThrown() throws {
        let world = try World()
        let service = try world.readingRealStores(referencing: [world.receiptReference])
        let archive = try service.takeBackup(now: world.instant).archive
        try Data("no longer a database".utf8)
            .write(to: archive.appendingPathComponent("Ovation.store"))

        let report = try service.verify(archive: archive)

        #expect(report.failures.contains { $0.path == "Ovation.store" && $0.verdict == .mismatch })
    }

    // MARK: fixtures

    /// Replaces the fixture's fabricated store with a real SQLite one carrying
    /// one expense table, so `StoreDocumentReferences` reads it as it reads
    /// Ovation's.
    static func writeReferencingStore(at url: URL, references: [ReferencedDocument]) throws {
        try? FileManager.default.removeItem(at: url)
        var handle: OpaquePointer?
        guard sqlite3_open_v2(url.path, &handle,
                              SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE, nil) == SQLITE_OK,
              let handle else {
            sqlite3_close(handle)
            throw BackupError.couldNotWrite(url.path)
        }
        defer { sqlite3_close(handle) }
        var sql = "CREATE TABLE ZEXPENSE (Z_PK INTEGER PRIMARY KEY, ZRELATIVEPATH TEXT, ZSHA256 TEXT);"
        for reference in references {
            sql += "INSERT INTO ZEXPENSE (ZRELATIVEPATH, ZSHA256) VALUES "
                + "('\(reference.relativePath)', '\(reference.sha256)');"
        }
        guard sqlite3_exec(handle, sql, nil, nil, nil) == SQLITE_OK else {
            throw BackupError.couldNotWrite(String(cString: sqlite3_errmsg(handle)))
        }
    }

    /// A data directory with one of everything, and a backup folder beside it.
    private struct World {
        let root: URL
        let dataDirectory: URL
        let backupsDirectory: URL
        let service: BackupService
        let receiptPath: String
        let receiptReference: ReferencedDocument
        let dailyKeep: Int
        let instant = Date(timeIntervalSinceReferenceDate: 800_000_000)

        init(dailyKeep: Int = 3) throws {
            root = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
                .appendingPathComponent("ovation-backup-\(UUID().uuidString)", isDirectory: true)
            dataDirectory = root.appendingPathComponent("Ovation", isDirectory: true)
            backupsDirectory = root.appendingPathComponent("Backups", isDirectory: true)

            let manager = FileManager.default
            try manager.createDirectory(at: dataDirectory, withIntermediateDirectories: true)
            try manager.createDirectory(at: backupsDirectory, withIntermediateDirectories: true)
            try manager.createDirectory(at: dataDirectory
                .appendingPathComponent("custody", isDirectory: true),
                                        withIntermediateDirectories: true)
            try Data("a custody note".utf8).write(
                to: dataDirectory.appendingPathComponent("custody/note.txt"))
            try Data("{\"action\":\"raised\"}\n".utf8).write(
                to: dataDirectory.appendingPathComponent("problems.jsonl"))
            // The database. ovation#60 shipped it, so a data directory without
            // one is not a real one. No write ahead log beside it, which is the
            // ordinary state of a checkpointed store and is why the log cannot
            // be required (ovation#88).
            try Data("a fabricated store".utf8).write(
                to: dataDirectory.appendingPathComponent("Ovation.store"))
            // The version marker beside it (ovation#116). Required for the same
            // reason the store is: an archive carrying the database without it
            // restores a store nobody can date, and the guard that refuses a
            // downgrade then has nothing to read. A real data folder always has
            // one, because the launch sequence writes it straight after opening.
            try Data("1.0.0\n".utf8).write(
                to: dataDirectory.appendingPathComponent("Ovation.store.version"))

            let documents = DocumentStore(
                root: dataDirectory.appendingPathComponent("documents", isDirectory: true))
            receiptPath = try documents.store(Data("a receipt".utf8), extension: "pdf")
                .relativePath

            let receiptBytes = Data("a receipt".utf8)
            // ovation#224. What the STORE records about a document is its path
            // and its hash; the byte count is DocumentStore's, from the moment it
            // wrote the file, and no reader before the open can know it.
            receiptReference = ReferencedDocument(relativePath: receiptPath,
                                                  sha256: DocumentStore.hash(of: receiptBytes))
            self.dailyKeep = dailyKeep
            // The default service references exactly what the fixture filed, so
            // the existing tests stay about what they were about.
            // Bound to a local rather than to self: the closure is @Sendable and
            // World is still being initialised, so capturing self here is both
            // rejected and wrong.
            let reference = receiptReference
            service = BackupService(dataDirectory: dataDirectory,
                                    backupsDirectory: backupsDirectory,
                                    dailyKeep: dailyKeep,
                                    referencedDocuments: { _ in [reference] })
        }

        /// A service whose STORE points at the given documents. The closure is
        /// how the store reaches the backup: walking the documents directory
        /// instead would answer a different question, namely whether the files
        /// that are there are intact, and say nothing about the ones that are
        /// not (ovation#104).
        func service(referencing documents: [ReferencedDocument]) -> BackupService {
            BackupService(dataDirectory: dataDirectory,
                          backupsDirectory: backupsDirectory,
                          dailyKeep: dailyKeep,
                          referencedDocuments: { _ in documents })
        }

        /// A service over a REAL store, read the way the app reads it.
        func readingRealStores(referencing documents: [ReferencedDocument]) throws
            -> BackupService {
            try BackupTests.writeReferencingStore(at: liveStore, references: documents)
            return BackupService(dataDirectory: dataDirectory,
                                 backupsDirectory: backupsDirectory,
                                 dailyKeep: dailyKeep,
                                 referencedDocuments: {
                                     try StoreDocumentReferences.readCopy(ofStoreAt: $0)
                                 })
        }

        var liveStore: URL { dataDirectory.appendingPathComponent("Ovation.store") }

        func referencesOfTheLiveStore() throws -> [ReferencedDocument] {
            try StoreDocumentReferences.read(storeURL: liveStore)
        }

        /// Files a new receipt and points the live store at it, beside every
        /// reference it already held.
        func attachReceipt(_ contents: String) throws -> ReferencedDocument {
            let bytes = Data(contents.utf8)
            let documents = DocumentStore(
                root: dataDirectory.appendingPathComponent("documents", isDirectory: true))
            let reference = ReferencedDocument(
                relativePath: try documents.store(bytes, extension: "pdf").relativePath,
                sha256: DocumentStore.hash(of: bytes))
            try BackupTests.writeReferencingStore(
                at: liveStore, references: try referencesOfTheLiveStore() + [reference])
            return reference
        }

        /// Plants an archive directory carrying a manifest, so a retention case
        /// can put twenty archives across several months on disk without paying
        /// for twenty real backups. It is what `archives()` recognises: a
        /// directory with the prefix AND a manifest.
        func plantArchive(named name: String) {
            let archive = backupsDirectory.appendingPathComponent(name, isDirectory: true)
            try? FileManager.default.createDirectory(at: archive,
                                                     withIntermediateDirectories: true)
            try? Data("{}".utf8).write(
                to: archive.appendingPathComponent(BackupManifest.filename))
        }

        /// A day in April 2026, in Ovation's own timezone, so a case reads as the
        /// date it is about rather than as an interval from a reference instant.
        func april(_ day: Int) -> Date {
            var components = DateComponents()
            components.year = 2026
            components.month = 4
            components.day = day
            components.hour = 12
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = BusinessCalendar.timeZone
            return calendar.date(from: components) ?? Date(timeIntervalSinceReferenceDate: 0)
        }

        func manifest(of archive: URL) throws -> BackupManifest {
            let data = try Data(contentsOf: archive
                .appendingPathComponent(BackupManifest.filename))
            return try JSONDecoder().decode(BackupManifest.self, from: data)
        }
    }
}
