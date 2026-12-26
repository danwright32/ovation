// Plan 1.8, ovation#57. Dated backups, and the verification that makes them
// worth having.
//
// VERIFICATION MEANS ENUMERATING, NOT OPENING. A backup whose store opens fine
// and whose receipt files are missing is a backup that fails in an audit,
// quietly, months later. So every file the archive recorded is checked for
// presence AND for its hash, using the same distinctions the custody verifier
// already uses rather than a second vocabulary for the same question (L11).
//
// ROTATION EVICTS ONLY AFTER THE NEW ONE VERIFIES. Never destroy good state
// before its replacement is verified to exist (L5). A run that produced an
// unverifiable archive deletes nothing at all.
//
// WHAT IS IN AN ARCHIVE IS DECLARED IN BackupPlan, not decided here.
//
// AND WHAT THE STORE REFERENCES COMES FROM THE STORE (ovation#104). Verification
// used to walk what it had STAGED and hash those files, so every file it
// recorded was present and matched, which says nothing about whether a document
// the store points at is in the archive at all. That was vacuously complete only
// while nothing referenced a document, and `Expense.receipt` now does. Walking
// the documents directory instead would answer a different question: whether the
// files that ARE there are intact, and nothing about the ones that are not.
import Foundation

struct BackupManifest: Codable, Equatable, Sendable {
    static let filename = "manifest.json"

    enum MemberStatus: String, Codable, Sendable {
        case copied
        case notYetBuilt
        /// It is absent, and absent is one of its correct states. A checkpointed
        /// store has no write ahead log beside it. Distinct from `notYetBuilt`
        /// because the two need opposite responses: this one is normal, and that
        /// one is a standing reminder that the archive is short (L11).
        case legitimatelyAbsent
    }

    struct MemberRecord: Codable, Equatable, Sendable {
        let path: String
        let status: MemberStatus
        /// The issue that will build it, when it does not exist yet.
        let issue: String?
    }

    struct FileRecord: Codable, Equatable, Sendable {
        let path: String
        let sha256: String
        let byteCount: Int
    }

    let createdAt: Date
    let dayKey: String
    let members: [MemberRecord]
    let files: [FileRecord]
    /// The version of `BackupPlan` this archive was written under (ovation#610),
    /// so it is judged by that plan and not by whatever the plan has become.
    /// Absent from every manifest written before it: those are judged by the
    /// plan `BackupPlan.revision(thatWrote:)` finds for them.
    var planVersion: Int?
}

/// Why one file in an archive is not what it should be. Distinct causes, distinct
/// verdicts, because they need different actions.
enum BackupFileVerdict: String, Equatable, Sendable {
    case absent
    case unreadable
    case mismatch
    /// A file in the archive has the same contents as a secret that must never
    /// leave the machine.
    case secretPresent
    /// A member the plan this archive was written under declares is not
    /// recorded in its manifest, or is recorded in a word that plan does not
    /// allow.
    case memberMissing
    /// A member TODAY's plan requires, which the plan this archive was written
    /// under did not, and which the archive does not hold (ovation#610).
    ///
    /// ITS OWN VERDICT, NEVER A PASS AND NEVER `memberMissing`. Nothing in the
    /// archive has changed, so calling it missing sends Dan to the folder for
    /// damage that is not there (L11). But restoring it would put back data
    /// without something a backup must now hold, a database or the marker that
    /// dates one, so it cannot verify either.
    case requiredAfterItWasWritten
    /// The STORE points at a document and the archive has not got it. This is
    /// the one the whole enumeration exists for: every file the archive recorded
    /// can be present and correct while a receipt the store references was never
    /// in there at all (ovation#104).
    case referencedDocumentAbsent
    /// The store points at it, the archive has it, and the bytes are not the
    /// ones recorded.
    case referencedDocumentMismatch
    /// The archive holds a document NOTHING references. Not a lost receipt and
    /// must not be reported as one: the remedies are opposite, since this is
    /// something spare and that is something gone (L11).
    case orphanedDocument
}

extension BackupFileVerdict {
    /// What is wrong with one file, as a clause that names it (ovation#610): the
    /// list after "has changed since it was made:" for the three verdicts that
    /// mean a recorded file changed, and after "failed its check because" for
    /// the rest. An exhaustive switch, so a verdict added later
    /// cannot fall back on a sentence written for another (L113).
    func reason(for path: String) -> String {
        switch self {
        case .absent: return "\(path) is missing"
        case .unreadable: return "\(path) cannot be read"
        case .mismatch: return "\(path) is different"
        case .secretPresent:
            return "\(path) is a copy of a secret that must never leave this Mac"
        case .memberMissing:
            return "Ovation expected a file (\(path)) that it never had"
        case .requiredAfterItWasWritten:
            return "it does not hold \(path), which backups have had to hold only since it was made"
        case .referencedDocumentAbsent:
            return "it does not hold \(path), a document Ovation refers to"
        case .referencedDocumentMismatch:
            return "its copy of \(path), a document Ovation refers to, is different"
        case .orphanedDocument:
            return "it holds \(path), a document nothing in Ovation refers to"
        }
    }

    /// Whether this says a file the archive recorded is no longer as it was
    /// written. Exactly the verdicts of the check that compares each recorded
    /// file with its hash, so a sentence built on it claims only what that
    /// check measured (L11).
    var meansARecordedFileChanged: Bool {
        switch self {
        case .absent, .unreadable, .mismatch:
            return true
        case .secretPresent, .memberMissing, .requiredAfterItWasWritten,
             .referencedDocumentAbsent, .referencedDocumentMismatch, .orphanedDocument:
            return false
        }
    }
}

struct BackupReport: Equatable, Sendable {
    struct Failure: Equatable, Sendable {
        let path: String
        let verdict: BackupFileVerdict
    }

    let filesChecked: Int
    let failures: [Failure]
    /// Documents in the archive that the store points at NOTHING for.
    ///
    /// DELIBERATELY NOT A FAILURE. The archive holds everything the store
    /// references, so the backup did its job; a spare file is something to tidy,
    /// not a reason to refuse a backup and leave Dan with yesterday's. Putting
    /// these in `failures` was tried and it did exactly that (L11, L5).
    let orphans: [String]
    /// How many secrets the archive was compared against.
    let secretsChecked: Int
    /// Whether the secret comparison could happen at all. Zero secrets is NOT a
    /// clean bill of health: a guard handed nothing to look for examines nothing,
    /// and reporting clean would be indistinguishable from having checked (L98).
    let secretCheckWasPossible: Bool

    var isVerified: Bool { failures.isEmpty }
}

enum BackupError: Error, Equatable, Sendable {
    /// No backup folder has been chosen yet (ovation#262).
    case noFolderChosen
    /// This build never backs up: the Debug build, by decision (2026-09-11), and
    /// every disposable launch (ovation#505). Not "nothing chosen", because
    /// nothing can be chosen for it.
    case thisBuildDoesNotBackUp
    case requiredMemberMissing(String)
    case excludedFilePresent(String)
    case noManifest(String)
    case couldNotRead(String)
    case couldNotWrite(String)
    /// The launch stopped WAITING for the backup, which was still running
    /// (ovation#507). Not a write that failed: nothing refused, and a blocking copy
    /// reads no cancellation flag, so it may well finish after the launch has
    /// moved on, and the next launch then finds it as today's.
    case stillRunning(after: Duration)
    case verificationFailed([BackupReport.Failure])
    /// A restore that had begun changing the data folder and could not finish
    /// (ovation#258): what it had put back, what it was putting back when it
    /// stopped, and the pre restore snapshot that holds everything as it was.
    case restoredPartway(replaced: [String], failedAt: String, snapshot: String, cause: String)
}

/// What a backup will copy, counted before it starts (ovation#507).
///
/// TWO NUMBERS, because each is a cost of its own. Measured on this Mac, a backup
/// of 40KB documents costs about 0.75ms per document whatever their total, and one
/// of 300KB files is paid mostly per byte, so a deadline scaled by either alone is
/// short for a folder shaped like the other (L391).
struct BackupSize: Equatable, Sendable {
    let files: Int
    let bytes: Int
}

final class BackupService {
    let dataDirectory: URL
    let backupsDirectory: URL
    /// HOW MANY OF THE MOST RECENT ARCHIVES ARE KEPT WHATEVER THEIR DATE, on top
    /// of the monthly keepers below (ovation#227). Dan's answer, 2026-09-11:
    /// fourteen daily, plus one per month for good.
    ///
    /// BY COUNT, NOT BY A WINDOW OF DAYS. "Everything from the last fourteen
    /// days" is the same thing only if Ovation is launched every day; used three
    /// days a week it keeps six archives while reporting that it satisfies
    /// fourteen (L63).
    ///
    /// It replaces `keep`, which asked a question the date rule now decides, and
    /// it is renamed rather than reused so no reader is left answering the
    /// superseded one (L428).
    let dailyKeep: Int

    /// Runs after an archive is staged and BEFORE it is verified. The seam exists
    /// so the failure path can be reached without corrupting a disk.
    var willVerify: ((URL) throws -> Void)?

    /// What the STORE points at, read from the store rather than by walking the
    /// documents folder (ovation#104).
    ///
    /// `ReferencedDocument` rather than `DocumentReference` (ovation#224): the
    /// store records a path and a hash and no byte count, so the wider type could
    /// only be filled by inventing one, and an invented number presented as a
    /// recorded fact is worse than a missing field (L192). Nothing in `verify`
    /// reads a byte count.
    ///
    /// REQUIRED, with no default. A default of "no documents" would be
    /// indistinguishable from a store that references none, so a caller who
    /// forgot it would get a verification that silently checks nothing and
    /// reports clean, which is this check's own failure mode (L168, L98).
    ///
    /// HANDED THE STORE INSIDE THE ARCHIVE, never the live one (ovation#612). An
    /// archive is judged by what ITS store pointed at: judged against the live
    /// store, the first receipt attached after an archive was written made that
    /// archive fail, and refuse to restore, though nothing in it had changed
    /// (L1013). The app passes `StoreDocumentReferences.readCopy(ofStoreAt:)`.
    private let referencedDocuments: @Sendable (URL) throws -> [ReferencedDocument]

    private let fileManager: FileManager

    private let contents: @Sendable (URL) throws -> Data

    init(dataDirectory: URL, backupsDirectory: URL, dailyKeep: Int,
         referencedDocuments: @escaping @Sendable (URL) throws -> [ReferencedDocument],
         fileManager: FileManager = .default,
         contents: @escaping @Sendable (URL) throws -> Data = { try Data(contentsOf: $0) }) {
        self.dataDirectory = dataDirectory
        self.backupsDirectory = backupsDirectory
        self.dailyKeep = dailyKeep
        self.referencedDocuments = referencedDocuments
        self.fileManager = fileManager
        self.contents = contents
    }

    // MARK: an archive is checked again, long after it was written (ovation#233)

    /// What one re-check found.
    enum Reverification: Equatable {
        /// There was nothing to check. NOT a pass: a re-check that examined
        /// nothing must not read like one that found nothing wrong (L98).
        case nothingToCheck
        case verified(String)
        /// The archive's name, what is wrong with it, and when it was taken as
        /// its own manifest records it (ovation#610), so a sentence can say which
        /// day's backup this is. Nil when the manifest's date could not be read,
        /// and then the name is all a sentence has.
        case failed(String, [BackupReport.Failure], writtenAt: Date? = nil)
        case couldNotRead(String)
        /// The archive by that name is no longer in the backups folder, and the
        /// folder itself could be listed (ovation#613). Retention deleted it, or
        /// Dan did. NOT `couldNotRead`: a folder that could not be listed says
        /// nothing about whether the archive is there (L119, L211).
        case gone(String)

        /// The archive this answer is about, when it is about one.
        var archiveName: String? {
            switch self {
            case .verified(let name), .failed(let name, _, _), .gone(let name):
                return name
            case .nothingToCheck, .couldNotRead:
                return nil
            }
        }
    }

    /// Check ONE older archive, chosen by the day so every one comes round.
    ///
    /// NOTHING LOOKED AT AN ARCHIVE AGAIN after the day it was written, while the
    /// monthly keepers are kept indefinitely on a folder that may sync to a NAS.
    /// A check satisfied by proof it already passed never runs again, so it
    /// catches a change in its inputs and never drift in what it depends on
    /// (L336, L557). The stake is in this file's own header: a backup whose store
    /// opens fine and whose receipts are missing fails in an audit, quietly,
    /// months later.
    ///
    /// THE ROTATION IS DERIVED FROM THE DAY, not from a stored cursor. A cursor is
    /// a second source of truth that can disagree with the folder, and one that is
    /// lost restarts the rotation for ever (L58, L70). One a launch means every
    /// archive is re-checked within as many days as there are archives, which for
    /// fourteen dailies plus a monthly each is a bounded and knowable period.
    func reverifyOneArchive(now: Date) throws -> Reverification {
        let existing: [URL]
        do {
            existing = try archives()
        } catch {
            return .couldNotRead("\(backupsDirectory.path): \(error)")
        }
        guard !existing.isEmpty else { return .nothingToCheck }

        // THE DAY THE REST OF THE PRODUCT MEANS (ovation#248). This divided
        // seconds by 86,400 in UTC, which is deterministic and correct in
        // isolation and was a SECOND notion of "day" beside the one the trigger,
        // the staleness rule and the archive names all use (L39).
        let day = BusinessCalendar.dayNumber(for: now)
        let index = ((day % existing.count) + existing.count) % existing.count
        let archive = existing[index]

        return reverification(of: archive)
    }

    /// Check ONE archive again BY NAME, the one an open problem is about
    /// (ovation#613).
    ///
    /// The rotation reaches a given archive once in as many launches as there
    /// are archives, so a problem a later rule change had disproved stood that
    /// long, and one about an archive retention has since deleted was never
    /// reached at all and stood for ever (L200, L38). This is how the launch asks
    /// directly.
    ///
    /// GONE ONLY ON EVIDENCE, because a problem resolved as gone is never raised
    /// again. Three things must all hold (L119, L211):
    ///
    /// - the folder could be listed, since a share that is not mounted cannot be;
    /// - the listing holds at least one OTHER archive, since a sync folder that has
    ///   not filled yet lists nothing, and retention never deletes the newest, so a
    ///   folder Ovation has backed up into is never empty of them;
    /// - the archive, looked up DIRECTLY, is reported as no such file. A share or a
    ///   sync folder can list short, and one listing that leaves a name out is not
    ///   a deletion. A lookup that fails any other way answers nothing.
    ///
    /// A directory that is there without a manifest is not gone either: it cannot
    /// be judged, and the problem about it stands.
    func reverify(archiveNamed name: String) -> Reverification {
        let names: [String]
        do {
            names = try fileManager.contentsOfDirectory(atPath: backupsDirectory.path)
        } catch {
            return .couldNotRead("\(backupsDirectory.path): \(error)")
        }
        let archive = url(ofArchiveNamed: name)
        guard !names.contains(name) else { return reverification(of: archive) }

        do {
            _ = try fileManager.attributesOfItem(atPath: archive.path)
            // The listing left it out and it is there: the listing was short.
            return reverification(of: archive)
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            // Absent, measured directly. Gone, if the folder is evidently the one
            // the archives are in.
        } catch let error as NSError
            where error.domain == NSPOSIXErrorDomain && error.code == Int(ENOENT) {
            // The same answer, from a file manager that reports it this way.
        } catch {
            return .couldNotRead("\(name): \(error)")
        }
        guard names.contains(where: { $0.hasPrefix(Self.archivePrefix) }) else {
            return .couldNotRead(
                "\(backupsDirectory.path) lists no backups at all, which says nothing "
                    + "about whether \(name) was deleted")
        }
        return .gone(name)
    }

    /// One archive checked, said as the launch reads it.
    private func reverification(of archive: URL) -> Reverification {
        let report: BackupReport
        do {
            report = try verify(archive: archive)
        } catch {
            return .couldNotRead("\(archive.lastPathComponent): \(error)")
        }
        guard report.isVerified else {
            // THE DAY IT WAS TAKEN, from its own manifest (ovation#610), so the
            // sentence names the day rather than a folder name a sync can change.
            return .failed(archive.lastPathComponent, report.failures,
                           writtenAt: try? readManifest(at: archive).createdAt)
        }
        return .verified(archive.lastPathComponent)
    }

    /// How much disk the whole folder is using, archives, snapshots and evidence
    /// together.
    ///
    /// MEASURED RATHER THAN ASSUMED. Every archive is a full uncompressed copy of
    /// everything Ovation holds, so the figure grows with the receipts, and the
    /// only honest way to set a ceiling is to know the number first. No threshold
    /// is invented here: one picked before the figure exists is a number nobody
    /// measured (L172, L353).
    func folderBytes() throws -> Int {
        guard let walker = fileManager.enumerator(
            at: backupsDirectory, includingPropertiesForKeys: [.fileSizeKey]) else {
            throw BackupError.couldNotRead(backupsDirectory.path)
        }
        var total = 0
        for case let url as URL in walker {
            total += (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0
        }
        return total
    }

    /// Every file a backup of the data folder would copy, and their bytes, read
    /// from the plan's members the way `takeBackup` reads them (ovation#507).
    ///
    /// THE SAME WALK THE MANIFEST IS BUILT FROM, so the number the launch sizes its
    /// deadline from and the files the backup copies cannot drift apart. A walk of
    /// the whole data folder would also count what is not a member, the credential
    /// store included, which the backup never touches.
    func sizeOfWhatIsBackedUp() throws -> BackupSize {
        var files = 0
        var bytes = 0
        for member in BackupPlan.members {
            let source = dataDirectory.appendingPathComponent(member.path)
            guard fileManager.fileExists(atPath: source.path) else { continue }
            let paths: [URL]
            switch member.kind {
            case .file:
                paths = [source]
            case .directory:
                paths = try walk(source).map { source.appendingPathComponent($0) }
            }
            for path in paths {
                guard let size = try? path.resourceValues(forKeys: [.fileSizeKey]).fileSize else {
                    throw BackupError.couldNotRead(path.path)
                }
                files += 1
                bytes += size
            }
        }
        return BackupSize(files: files, bytes: bytes)
    }

    // MARK: are the backups behind the data (ovation#230)

    /// Whether the archives have kept up with the store.
    ///
    /// FOUR ANSWERS, because "there is no archive at all", "I could not read the
    /// dates" and "the backups have stopped" need different things from Dan and
    /// none of them may be reported as current (L98, L11).
    enum Currency: Equatable {
        case current
        /// A folder is chosen and holds no archives. It cannot be expressed as
        /// staleness: there is no newest archive to compare against, so the two
        /// would be one silence.
        case noArchivesAtAll
        case stale(newestArchive: Date, dataChangedOn: Date)
        case cannotTell(String)
    }

    /// Dan's answer, 2026-09-11: stale means the newest archive is older than the
    /// DATA, never older than N days. Quiet fortnights are normal here, and a
    /// notice that fires on the ordinary case is one he learns to dismiss, after
    /// which the ones that matter go past with it (L36).
    ///
    /// THE RULE IS IN DAY KEYS, which IS the once a day cadence rather than a
    /// literal beside it (L401, L614). A backup runs BEFORE the store opens, so an
    /// archive taken on day D holds the work up to the start of D, and day D's own
    /// work is carried by the archive of D+1 or later. The data is protected when
    /// some archive is NEWER, by day, than the last change; it is worth saying so
    /// only once a day has passed since that change, because within the same day
    /// the next launch will carry it.
    ///
    /// A FIRST DRAFT COMPARED INSTANTS and was true on every healthy launch: the
    /// sequence writes the store four times AFTER backing up, so the store is
    /// always newer than the newest archive by the end of a launch that worked.
    /// A monitor whose signal the app itself moves one step earlier fires on the
    /// commonest case (L144, L36).
    static func currency(newestArchive: Date?, dataChanged: Date?, now: Date) -> Currency {
        guard let newestArchive else { return .noArchivesAtAll }
        guard let dataChanged else {
            return .cannotTell("the store's own dates could not be read")
        }
        let archiveDay = BusinessCalendar.dayKey(for: newestArchive)
        let changedDay = BusinessCalendar.dayKey(for: dataChanged)
        let today = BusinessCalendar.dayKey(for: now)
        guard archiveDay <= changedDay, today > changedDay else { return .current }
        return .stale(newestArchive: newestArchive, dataChangedOn: dataChanged)
    }

    /// When the newest archive was taken, read from its own MANIFEST rather than
    /// from its file date. A sync client rewrites mtimes, so a three month old
    /// archive can read as minutes old, and mtime records when a file was WRITTEN
    /// rather than when its contents were made (L414).
    func newestArchiveCreatedAt() throws -> Date? {
        for archive in try archives().reversed() {
            if let created = try? readManifest(at: archive).createdAt { return created }
        }
        return nil
    }

    /// When the store last changed.
    ///
    /// IT COUNTS THE WRITE AHEAD LOG. SQLite writes land in `Ovation.store-wal`
    /// first, so the store file's own date under-reports what has changed, and a
    /// comparison built on it would call a busy store untouched (L63).
    static func dataChangedAt(storeURL: URL,
                              fileManager: FileManager = .default) -> Date? {
        let candidates = [storeURL,
                          URL(fileURLWithPath: storeURL.path + "-wal"),
                          URL(fileURLWithPath: storeURL.path + "-shm")]
        let dates = candidates.compactMap { url -> Date? in
            (try? fileManager.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date
        }
        return dates.max()
    }

    // MARK: at most once a day (ovation#228)

    /// What one launch's backup attempt did.
    ///
    /// FOUR OUTCOMES, NOT TWO AND AN EXCEPTION. The seam this reaches was
    /// `(Date) throws -> URL`, so a launch that SKIPPED because one had already
    /// been taken was indistinguishable from one that backed up, and a folder
    /// that could not be read looked like either (L98, L11).
    enum Attempt: Equatable {
        /// A backup was taken just now, and what retention did after it
        /// (ovation#583). Carried with the archive rather than beside it, because
        /// the two happen in one call and a retention outcome with no backup, or
        /// a backup reported without what retention did, is half a fact (L544).
        case taken(URL, retention: Retention)
        /// One had already been taken today, and here it is.
        case alreadyTakenToday(URL)
        /// The folder could not be read, so the question could not be answered.
        /// NOT a skip: "there is no archive for today" and "I could not look" are
        /// the same silence otherwise.
        case folderUnreachable(String)
    }

    /// What retention did after a backup was taken (ovation#583).
    ///
    /// THE OUTCOME USED TO BE DISCARDED. `takeBackup` rotated with `_ =`, so an
    /// archive retention decided to remove and could not, and a rotation refused on
    /// a short listing, were silence, and the two problem kinds declared for them
    /// were raised by nothing (L90). And a rotation that THREW left `takeBackup` by
    /// the same throw as a backup that failed, although the archive was written and
    /// verified by then, so a backup that worked was reported as one that did not.
    enum Retention: Equatable, Sendable {
        /// Retention ran, and this is what it did: possibly refused on a short
        /// listing, possibly with deletions that failed.
        case ran(RotationOutcome)
        /// Retention could not run at all, because the folder could not be read
        /// to decide anything. Nothing was removed. The detail is a whole
        /// sentence, ending in a full stop.
        case couldNotRun(String)
    }

    /// A backup just taken, with what retention did after it.
    struct Taken: Equatable, Sendable {
        let archive: URL
        let retention: Retention
    }

    /// What a launch needs from the backup step (ovation#592).
    enum Demand: Equatable, Sendable {
        /// Today's backup, taken only if today has none yet (ovation#228).
        case onceToday
        /// A backup of the store AS IT IS NOW, because the open that follows
        /// rewrites it. On 2026-09-27 an upgrade at 16:45 went ahead on the 10:59
        /// backup, so everything written between them was in no copy from before
        /// the rewrite (L5). The question here is not whether today has a backup
        /// but whether this state of the store has one, and only a backup taken
        /// now answers that. It costs one extra archive on an upgrade day, which
        /// rotation counts like any other.
        case beforeARewrite
    }

    /// Take today's backup, unless today's has already been taken; or, before a
    /// rewrite, take one now whatever today already has.
    ///
    /// Dan's answer, 2026-09-11: at launch, at most once a day. At launch because
    /// the backup runs BEFORE the store is opened, which is the whole reason it is
    /// worth having. Once a day because five launches in one day would otherwise
    /// make the rolling set five copies of today and evict yesterday.
    ///
    /// IT ASKS WHETHER A VERIFIED ARCHIVE EXISTS FOR TODAY, which is only a
    /// question worth asking because ovation#226 made the archive list mean
    /// something: a directory only gets the archive prefix after it has verified,
    /// so anything answering here passed. Before that, this morning's FAILED
    /// backup left a directory carrying today's stamp, and a gate asking "is there
    /// something dated today" would see the wreckage and skip, so the one day the
    /// backup broke was the one day nothing tried again (L121, L421).
    ///
    /// IT ASKS THE FOLDER RATHER THAN A STORED FLAG, so there is no second source
    /// of truth that can disagree with the files (L58, L70).
    ///
    /// THE FOLDER IS READ FIRST WHATEVER THE DEMAND, so a folder that cannot be
    /// read is the same named outcome before a rewrite as on any other launch.
    func attemptBackup(_ demand: Demand, now: Date) throws -> Attempt {
        let existing: [URL]
        do {
            existing = try archives()
        } catch {
            return .folderUnreachable("\(backupsDirectory.path): \(error)")
        }

        if demand == .beforeARewrite { return Self.attempt(try takeBackup(now: now)) }

        let today = BusinessCalendar.dayKey(for: now)
        if let already = existing.last(where: { archive in
            guard let instant = Self.instant(fromArchiveNamed: archive.lastPathComponent)
            else { return false }
            return BusinessCalendar.dayKey(for: instant) == today
        }) {
            return .alreadyTakenToday(already)
        }

        return Self.attempt(try takeBackup(now: now))
    }

    private static func attempt(_ taken: Taken) -> Attempt {
        .taken(taken.archive, retention: taken.retention)
    }

    // MARK: taking one

    @discardableResult
    func takeBackup(now: Date) throws -> Taken {
        // STAGED UNDER A NAME THE ARCHIVE PREFIX DOES NOT MATCH, and renamed only
        // once it has verified (ovation#226).
        //
        // This used to build straight into the final name, so every throw after
        // the first line left a directory carrying today's stamp in the folder,
        // and the verification failure path left one DELIBERATELY, as evidence.
        // Three later rules read that list: the once a day trigger, the staleness
        // notice and retention. So one failed backup suppressed its own retry for
        // the rest of the day, silenced staleness, and could become the permanent
        // monthly keeper (L121, L421, L334).
        //
        // The rename is also what makes an archive appear ATOMICALLY, so a sync
        // client never starts uploading a half written one.
        let staging = url(ofArchiveNamed: Self.stagingPrefix + Self.stamp(for: now))
        let archive = url(ofArchiveNamed: Self.archiveName(for: now))
        try? fileManager.removeItem(at: staging)
        do {
            try fileManager.createDirectory(at: staging, withIntermediateDirectories: true)
        } catch {
            // THE CAUSE TRAVELS WITH IT (ovation#229). A volume that is gone, a
            // disk that is full and a permission macOS withdrew are the three
            // likeliest causes on this configuration, they need three different
            // actions, and discarding the error rendered one sentence for all
            // three (L11).
            throw BackupError.couldNotWrite("\(staging.path): \(error.localizedDescription)")
        }
        // A FAILURE BEFORE THE MANIFEST LEAVES NOTHING BEHIND. There is no
        // diagnosis inside a half copied directory that the thrown error does not
        // already carry, and one leftover per failed launch is an unbounded leak
        // into the folder Dan chose. The verification failure below is the one
        // case with evidence worth keeping, and it keeps it under its own name.
        var stagingSurvives = false
        defer {
            if !stagingSurvives { try? fileManager.removeItem(at: staging) }
        }

        var members: [BackupManifest.MemberRecord] = []
        for member in BackupPlan.members {
            let source = dataDirectory.appendingPathComponent(member.path)
            guard fileManager.fileExists(atPath: source.path) else {
                switch member.expectation {
                case .required:
                    // Silently skipping it would give an archive that reads as
                    // complete (L98).
                    throw BackupError.requiredMemberMissing(member.path)
                case .presentSometimes:
                    members.append(.init(path: member.path,
                                         status: .legitimatelyAbsent, issue: nil))
                    continue
                case .notYetBuilt(let issue):
                    members.append(.init(path: member.path, status: .notYetBuilt, issue: issue))
                    continue
                }
            }

            do {
                try fileManager.copyItem(at: source,
                                         to: staging.appendingPathComponent(member.path))
            } catch {
                throw BackupError.couldNotWrite(
                    "\(member.path): \(error.localizedDescription)")
            }
            members.append(.init(path: member.path, status: .copied, issue: nil))
        }

        let staged = try walk(staging)
        // Defence in depth: the credential store is not a member, so it should
        // never be here. Checked anyway, because "should never" is not a check.
        if let excluded = staged.first(where: {
            BackupPlan.excludedNames.contains(($0 as NSString).lastPathComponent)
        }) {
            throw BackupError.excludedFilePresent(excluded)
        }

        let files = try staged.map { path -> BackupManifest.FileRecord in
            let data = try readFile(staging.appendingPathComponent(path))
            return .init(path: path, sha256: DocumentStore.hash(of: data), byteCount: data.count)
        }

        let manifest = BackupManifest(createdAt: now,
                                      dayKey: BusinessCalendar.dayKey(for: now),
                                      members: members,
                                      files: files,
                                      planVersion: BackupPlan.version)
        try write(manifest, to: staging)

        try willVerify?(staging)

        let report = try verify(archive: staging)
        guard report.isVerified else {
            // Nothing is evicted, and the archive that failed is KEPT, because it
            // is the only record of what went wrong (L277). It is kept under its
            // own prefix, so it stops answering for a backup that was never
            // taken while staying there to be read.
            let evidence = url(ofArchiveNamed: Self.unverifiedPrefix + Self.stamp(for: now))
            try? fileManager.removeItem(at: evidence)
            if (try? fileManager.moveItem(at: staging, to: evidence)) != nil {
                stagingSurvives = true
            }
            throw BackupError.verificationFailed(report.failures)
        }

        // THE ARCHIVE EXISTS FROM HERE, and not before. A rename is atomic, so
        // nothing ever sees a partly built archive under a name the rules read.
        do {
            try? fileManager.removeItem(at: archive)
            try fileManager.moveItem(at: staging, to: archive)
            stagingSurvives = true
        } catch {
            throw BackupError.couldNotWrite(archive.path)
        }

        // The archive just created is handed to the rotation as the thing that
        // MUST be in the listing, so an incomplete enumeration refuses instead of
        // deleting on it (L211).
        //
        // A ROTATION THAT THROWS DOES NOT UNDO THE BACKUP (ovation#583). The
        // archive exists and verified by this line, so a folder that cannot be
        // listed now is retention failing, said as its own outcome, never the
        // backup failing.
        let retention: Retention
        do {
            retention = .ran(try rotate(now: now, mustSurvive: archive))
        } catch {
            retention = .couldNotRun(Self.cause(of: error))
        }
        return Taken(archive: archive, retention: retention)
    }

    // MARK: verifying

    /// Check an archive against its own manifest.
    ///
    /// `secrets` are content hashes that must not appear in the archive under ANY
    /// name. A name check alone is satisfied by renaming the file, and the secret
    /// is the bytes rather than the filename.
    func verify(archive: URL, secrets: Set<String> = []) throws -> BackupReport {
        let manifestURL = archive.appendingPathComponent(BackupManifest.filename)
        guard fileManager.fileExists(atPath: manifestURL.path) else {
            // An archive with no manifest cannot be judged. That is not the same
            // as an archive with nothing in it (L98).
            throw BackupError.noManifest(archive.path)
        }

        let manifest: BackupManifest
        do {
            manifest = try JSONDecoder().decode(BackupManifest.self,
                                                from: try contents(manifestURL))
        } catch {
            throw BackupError.couldNotRead(manifestURL.path)
        }

        var failures: [BackupReport.Failure] = []

        // Every member the plan names must be ACCOUNTED FOR, in a way its own
        // expectation allows. Checking only the required ones left every other
        // member unverified, which is how the database went unchecked for as
        // long as it was mislabelled as not yet built.
        //
        // THE PLAN THIS ARCHIVE WAS WRITTEN UNDER, not today's (ovation#610).
        // Holding every archive to today's plan meant adding one optional member
        // failed every archive written before it, and the restore refused them
        // all, although nothing in any of them had changed. A backup `takeBackup`
        // has just written names today's version, so its own check is exactly as
        // strict as it was.
        let plan = BackupPlan.revision(thatWrote: manifest)
        for member in plan.members {
            let status = manifest.members.first { $0.path == member.path }?.status
            guard let status, member.allowedStatuses.contains(status) else {
                failures.append(.init(path: member.path, verdict: .memberMissing))
                continue
            }
        }

        // AND WHAT A BACKUP MUST HOLD TODAY that its plan did not ask for. A
        // member added or promoted to required since is not excused by the
        // archive's age: an archive without the database, or without the marker
        // that dates it, would restore data missing it. It is not damage either,
        // so it has its own verdict. An OPTIONAL member added since needs
        // nothing: the archive's own plan did not have it, and a restore leaves
        // the live copy alone because the archive holds none.
        for member in BackupPlan.members
        where member.expectation == .required && !plan.requires(member.path) {
            let held = manifest.members.contains { $0.path == member.path && $0.status == .copied }
            if !held {
                failures.append(.init(path: member.path, verdict: .requiredAfterItWasWritten))
            }
        }

        // Every file it recorded, checked for presence and for content. Measured
        // BEFORE the references, because the store the references are read from
        // is one of these files, and a copy of it that is no longer as written
        // cannot be trusted to say what it pointed at (ovation#612). Reported
        // after them, in the order this check has always given.
        var recorded: [BackupReport.Failure] = []
        for record in manifest.files {
            let url = archive.appendingPathComponent(record.path)
            guard fileManager.fileExists(atPath: url.path) else {
                recorded.append(.init(path: record.path, verdict: .absent))
                continue
            }
            guard let data = try? contents(url) else {
                recorded.append(.init(path: record.path, verdict: .unreadable))
                continue
            }
            if DocumentStore.hash(of: data) != record.sha256 {
                recorded.append(.init(path: record.path, verdict: .mismatch))
            }
        }

        // WHAT THE STORE POINTS AT, read from the store (ovation#104). Every
        // check below this line asks a question the loop above cannot: that
        // loop walks what the archive RECORDED, so it is complete about the
        // files that are there and silent about the ones that are not.
        //
        // THE ARCHIVE'S OWN STORE, never today's (ovation#612, L1013). What
        // this archive must hold is what its store pointed at when it was
        // written; a receipt attached since is in today's backup, not in this
        // one, and restoring this one puts back a store that never mentions it.
        //
        // An archive whose store was never copied points at nothing, which is
        // true of one written before the store existed (plan 1). One whose store
        // was copied and has since changed or gone already fails above, and its
        // references are not read, since what they would say is the damage.
        let references: [ReferencedDocument]
        let storeCopied = manifest.members.contains {
            $0.path == Self.storePath && $0.status == .copied
        }
        let storeDamaged = recorded.contains { $0.path == Self.storePath }
            || !manifest.files.contains { $0.path == Self.storePath }
        if storeCopied && !storeDamaged {
            references = try referencedDocuments(archive.appendingPathComponent(Self.storePath))
        } else {
            if storeCopied && !recorded.contains(where: { $0.path == Self.storePath }) {
                // Recorded as copied with no hash to check it by, so nothing
                // above can have said so. Said here, never read as no receipts.
                failures.append(.init(path: Self.storePath, verdict: .absent))
            }
            references = []
        }
        var referencedPaths: Set<String> = []
        for reference in references {
            let inArchive = "documents/" + reference.relativePath
            referencedPaths.insert(reference.relativePath)
            let url = archive.appendingPathComponent(inArchive)
            guard let data = try? contents(url) else {
                failures.append(.init(path: reference.relativePath,
                                      verdict: .referencedDocumentAbsent))
                continue
            }
            if DocumentStore.hash(of: data) != reference.sha256 {
                failures.append(.init(path: reference.relativePath,
                                      verdict: .referencedDocumentMismatch))
            }
        }

        // A document in the archive that nothing points at. Reported, and
        // reported SEPARATELY: it is something spare, where the case above is
        // something gone, and one sentence for both would send Dan looking for a
        // lost receipt that is not lost (L11).
        var orphans: [String] = []
        for record in manifest.files where record.path.hasPrefix("documents/") {
            let relative = String(record.path.dropFirst("documents/".count))
            if !referencedPaths.contains(relative) {
                orphans.append(relative)
            }
        }

        failures += recorded

        // And nothing in the archive may BE a secret, whatever it is called.
        var secretsChecked = 0
        if !secrets.isEmpty {
            secretsChecked = secrets.count
            for path in try walk(archive) {
                guard let data = try? contents(archive.appendingPathComponent(path)) else {
                    continue
                }
                if secrets.contains(DocumentStore.hash(of: data)) {
                    failures.append(.init(path: path, verdict: .secretPresent))
                }
            }
        }

        return BackupReport(filesChecked: manifest.files.count,
                            failures: failures,
                            orphans: orphans,
                            secretsChecked: secretsChecked,
                            secretCheckWasPossible: !secrets.isEmpty)
    }

    /// The store's path in the data folder and in every archive, the one the
    /// references are read from.
    static let storePath = "Ovation.store"

    // MARK: restoring

    static let snapshotPrefix = "Ovation-pre-restore-"

    /// Put an archive back, after keeping what is there now.
    ///
    /// THE ARCHIVE IS VERIFIED FIRST, and a failure changes nothing at all: never
    /// destroy good state before its replacement is verified to exist (L5).
    ///
    /// THE SNAPSHOT IS NOT A BACKUP, deliberately. `takeBackup` refuses when a
    /// required member is missing, and a restore is what somebody does when
    /// things are broken, so requiring one would refuse the remedy precisely when
    /// it is needed (L362). The snapshot copies whatever is there, in whatever
    /// state, minus the credential store.
    ///
    /// THE CREDENTIAL STORE IS NOT TOUCHED, and this is a decision Dan signed off
    /// on 2026-09-06 rather than a side effect. Plan 1.8 requires it to be one:
    /// "a restore that does not require re-authorising Gmail is its own decision
    /// with its own sign off".
    ///
    /// The token file is never in an archive, so a restore cannot bring an old
    /// one back. What it also does not do is DELETE the live one, which would log
    /// Dan out of his mailbox for a reason nothing told him about, on an ordinary
    /// restore such as moving to a new Mac.
    ///
    /// WHAT THAT ACCEPTS, stated rather than discovered later: if a restore is
    /// ever a response to something having been tampered with, the credential is
    /// the one thing NOT returned to a known state. The alternatives put to Dan
    /// were forcing a re-login on every restore, and asking at the time.
    @discardableResult
    func restore(from archive: URL, now: Date, secrets: Set<String> = []) throws -> RestoreResult {
        let report = try verify(archive: archive, secrets: secrets)
        guard report.isVerified else {
            throw BackupError.verificationFailed(report.failures)
        }

        let manifest = try readManifest(at: archive)
        // DECIDED BEFORE ANYTHING IS WRITTEN. The archive's own consumed ledger,
        // when it has one, replaces the live one below, so asking afterwards would
        // get a different answer from the one this restore started with.
        let holdBookingsBack = consumedBookingLedgerExists(alongside: manifest)
        let snapshot = try snapshotCurrentState(now: now)

        // FROM HERE ON SOMETHING MAY ALREADY HAVE CHANGED (ovation#258). Every
        // failure before this line leaves the data folder untouched, and every
        // failure after it may leave it part restored, so the whole remainder is
        // ONE boundary: nothing past the snapshot can escape as an ordinary error
        // and be reported with the sentence that is only true before it (L11). What
        // was put back, what was being put back, and the snapshot that holds
        // everything as it was travel with it, because the snapshot is the way back.
        var added: [String] = []
        var heldBack: [String] = []
        var putBack: [String] = []
        var inProgress = ""
        do {
            for member in manifest.members where member.status == .copied {
                inProgress = member.path
                let source = archive.appendingPathComponent(member.path)
                let destination = dataDirectory.appendingPathComponent(member.path)
                switch BackupPlan.restorePolicy(of: member.path) {
                case .neverRestored:
                    continue
                case .addMissingBookings:
                    let missing = try bookingsMissing(from: destination, in: source)
                    if holdBookingsBack {
                        heldBack += missing
                        continue
                    }
                    try fileManager.createDirectory(at: destination,
                                                    withIntermediateDirectories: true)
                    for name in missing {
                        try fileManager.copyItem(at: source.appendingPathComponent(name),
                                                 to: destination.appendingPathComponent(name))
                        added.append(name)
                    }
                    if !missing.isEmpty { putBack.append(member.path) }
                case .replace:
                    if fileManager.fileExists(atPath: destination.path) {
                        try fileManager.removeItem(at: destination)
                    }
                    try fileManager.copyItem(at: source, to: destination)
                    putBack.append(member.path)
                }
            }
        } catch {
            // THE CAUSE IS KEPT, not discarded at this boundary (ovation#269). A full
            // disk, a permission macOS withdrew and a volume that went away need
            // three different actions, and the partway restore is the screen Dan
            // reads on a bad day, so it has to say which (L11). ovation#229 made
            // `couldNotWrite` carry its cause for the same reason.
            throw BackupError.restoredPartway(replaced: putBack,
                                              failedAt: inProgress,
                                              snapshot: snapshot.lastPathComponent,
                                              cause: Self.cause(of: error))
        }
        return RestoreResult(bookingsAddedBack: added.sorted(), bookingsHeldBack: heldBack.sorted())
    }

    /// Why a restore stopped, in words a person can act on (ovation#269).
    ///
    /// A FOUNDATION ERROR ALREADY SAYS IT: "you don't have permission", "there
    /// isn't enough space". Ovation's OWN refusal does not, because `BackupError`
    /// carries no description and its `localizedDescription` is "The operation
    /// couldn't be completed" with a type name and a number, which claims a cause
    /// without stating one (L11). The one it can raise inside a restore is named
    /// here by what could not be read.
    private static func cause(of error: Error) -> String {
        if case BackupError.couldNotRead(let path) = error {
            return "\(path) could not be read."
        }
        return error.localizedDescription
    }

    /// What a restore did with the booking queue (ovation#253), so the surface can
    /// say it: a booking held back must never read as one put back (L11).
    struct RestoreResult: Equatable, Sendable {
        let bookingsAddedBack: [String]
        let bookingsHeldBack: [String]
    }

    /// WHETHER RESTORING THIS ARCHIVE HOLDS QUEUED BOOKINGS BACK (ovation#253).
    ///
    /// A booking the drain already invoiced, handed back to the drain, is a
    /// second invoice to a client. Only the consumed booking ledger can say which
    /// were invoiced, and its shape is ovation#31's to define, so while ANY ledger
    /// exists, live or in the archive, every queued booking is held back rather
    /// than guessed about (L42). NO ledger anywhere means the drain has never run,
    /// because ovation#32 writes it in the same save as the invoice. When
    /// ovation#31 lands, its reader goes here and this stops being all or nothing.
    ///
    /// ONE PREDICATE for the restore and for the sentence describing it
    /// beforehand, so the confirmation cannot promise what the restore will not
    /// do (L16, L180).
    func holdsQueuedBookingsBack(restoring archive: URL) throws -> Bool {
        consumedBookingLedgerExists(alongside: try readManifest(at: archive))
    }

    private func consumedBookingLedgerExists(alongside manifest: BackupManifest) -> Bool {
        let path = BackupPlan.consumedBookingsPath
        return fileManager.fileExists(atPath: dataDirectory.appendingPathComponent(path).path)
            || manifest.members.contains { $0.path == path && $0.status == .copied }
    }

    /// The queued bookings an archive holds that the live queue does not.
    private func bookingsMissing(from live: URL, in archived: URL) throws -> [String] {
        let names: [String]
        do {
            names = try fileManager.contentsOfDirectory(atPath: archived.path)
        } catch {
            throw BackupError.couldNotRead(archived.path)
        }
        return names
            .filter { !$0.hasPrefix(".") }
            .filter { !fileManager.fileExists(atPath: live.appendingPathComponent($0).path) }
            .sorted()
    }

    /// Every pre restore snapshot, oldest first.
    func preRestoreSnapshots() throws -> [URL] {
        let names: [String]
        do {
            names = try fileManager.contentsOfDirectory(atPath: backupsDirectory.path)
        } catch {
            throw BackupError.couldNotRead(backupsDirectory.path)
        }
        return names.filter { $0.hasPrefix(Self.snapshotPrefix) }.sorted()
            .map { backupsDirectory.appendingPathComponent($0, isDirectory: true)
                .standardizedFileURL }
    }

    /// Copies the data folder aside before a restore changes it, and answers WHERE,
    /// so a restore that stops partway can name the way back (ovation#258).
    private func snapshotCurrentState(now: Date) throws -> URL {
        let destination = backupsDirectory
            .appendingPathComponent(Self.snapshotPrefix + Self.stamp(for: now), isDirectory: true)
            .standardizedFileURL
        do {
            try fileManager.createDirectory(at: destination, withIntermediateDirectories: true)
        } catch {
            throw BackupError.couldNotWrite(destination.path)
        }

        let names: [String]
        do {
            names = try fileManager.contentsOfDirectory(atPath: dataDirectory.path)
        } catch {
            throw BackupError.couldNotRead(dataDirectory.path)
        }

        for name in names where !BackupPlan.excludedNames.contains(name) {
            do {
                try fileManager.copyItem(at: dataDirectory.appendingPathComponent(name),
                                         to: destination.appendingPathComponent(name))
            } catch {
                throw BackupError.couldNotWrite(name)
            }
        }
        return destination
    }

    /// One archive's manifest, for a caller that has to describe it before doing
    /// anything to it (ovation#247).
    func manifest(of archive: URL) throws -> BackupManifest {
        try readManifest(at: archive)
    }

    private func readManifest(at archive: URL) throws -> BackupManifest {
        let url = archive.appendingPathComponent(BackupManifest.filename)
        guard fileManager.fileExists(atPath: url.path) else {
            throw BackupError.noManifest(archive.path)
        }
        do {
            return try JSONDecoder().decode(BackupManifest.self, from: try contents(url))
        } catch {
            throw BackupError.couldNotRead(url.path)
        }
    }

    // MARK: rotation

    /// Every archive in the backups folder, oldest first. The name carries the
    /// instant, so sorting the names sorts the archives.
    func archives() throws -> [URL] {
        let names: [String]
        do {
            names = try fileManager.contentsOfDirectory(atPath: backupsDirectory.path)
        } catch {
            throw BackupError.couldNotRead(backupsDirectory.path)
        }
        // Built by NAME through the same one function `takeBackup` uses, never
        // from whatever URL the file manager hands back. Those differ by a
        // symlinked prefix and a trailing slash while naming the same directory,
        // and two spellings of one identity is how a caller ends up unable to
        // find what it just created (L15).
        // A DIRECTORY WEARING THE NAME IS NOT AN ARCHIVE (ovation#226). A
        // Synology conflict copy, a half finished sync, or anything else that
        // lands here with the right prefix must not be able to answer for a
        // backup that was never taken (L100). An archive is a directory carrying
        // its own manifest, which is also the only thing `verify` can judge.
        return names
            .filter { $0.hasPrefix(Self.archivePrefix) }
            .sorted()
            .map { url(ofArchiveNamed: $0) }
            .filter { carriesAManifest($0) }
    }

    private func carriesAManifest(_ archive: URL) -> Bool {
        var isDirectory: ObjCBool = false
        guard fileManager.fileExists(atPath: archive.path, isDirectory: &isDirectory),
              isDirectory.boolValue else { return false }
        return fileManager.fileExists(
            atPath: archive.appendingPathComponent(BackupManifest.filename).path)
    }

    private func url(ofArchiveNamed name: String) -> URL {
        backupsDirectory.appendingPathComponent(name, isDirectory: true).standardizedFileURL
    }

    /// What one rotation did, so a caller can SAY it (ovation#227).
    ///
    /// The old rotation deleted with `try?` and reported nothing, so a delete
    /// that failed and one that succeeded were the same silence, and "which
    /// archives has Ovation removed" was unanswerable (L12, L338). This is an
    /// automatic deletion policy over the only archived copies of Dan's records,
    /// so every outcome it can have is named.
    struct RotationOutcome: Equatable, Sendable {
        /// Archives that survive, newest last.
        var kept: [String] = []
        /// Archives this run removed.
        var deleted: [String] = []
        /// Archives it decided to remove and could not. Its own list, because a
        /// folder where deletes fail grows silently otherwise.
        var couldNotDelete: [String] = []
        /// Archives kept because their name could not be read as a date, or
        /// carried one that cannot be true. Kept and REPORTED, never deleted: a
        /// failed parse otherwise lands on the permissive side, and here that
        /// side is deletion (L50).
        var keptUnreadable: [String] = []
        /// True when the folder could not be enumerated completely, in which case
        /// NOTHING was deleted.
        var refusedOnAShortRead: Bool = false
    }

    /// Fourteen by count, plus the LAST archive of every calendar month, for good.
    ///
    /// EVERY MONTH, INCLUDING THE ONE IN PROGRESS. ovation#227 says "each
    /// completed calendar month", and this keeps the current month's last archive
    /// too. Almost always the same archive, since that one is usually the newest
    /// and protected anyway; where it differs it keeps one more rather than one
    /// fewer, which is the harmless direction for a rule that deletes the only
    /// archived copies of Dan's records (L648). Said here so the code and the
    /// issue do not quietly disagree.
    ///
    /// THE LAST OF THE MONTH, NOT THE FIRST. The first archive of a month is
    /// taken before anything in that month has happened, so it holds the previous
    /// month's state: keeping it would permanently delete every snapshot
    /// containing a month's own invoices and keep the one containing none of them
    /// (L334, L648). Dan chose the last on 2026-09-11, after the first was
    /// proposed and the fault was found.
    ///
    /// THE NEWEST IS NEVER DELETED, whatever the arithmetic says (L5).
    @discardableResult
    func rotate(now: Date, mustSurvive: URL? = nil) throws -> RotationOutcome {
        var outcome = RotationOutcome()
        let existing = try archives()

        // A SHORT READ REFUSES (L211). `contentsOfDirectory` succeeds and returns
        // fewer entries while a folder is mid sync, and a cleanup that deletes
        // whatever its read did not mention turns incompleteness into permanent
        // deletion. The check is independent of the read rather than derived from
        // it (L70): the archive this run just created is known to exist, so an
        // enumeration that cannot see it is not a complete enumeration.
        if let mustSurvive, !existing.contains(where: { $0.standardizedFileURL == mustSurvive.standardizedFileURL }) {
            outcome.refusedOnAShortRead = true
            outcome.kept = existing.map { $0.lastPathComponent }
            return outcome
        }

        // THE FOLDER HOLDS THREE GROWING THINGS, not one (ovation#233). Pre
        // restore snapshots and failed backup evidence are both full copies of
        // everything Ovation holds, both accumulate one per event, and neither is
        // an archive, so the rule that governs archives never looked at them. A
        // bad week of failing backups is a full copy per launch, on a volume that
        // may be a NAS, at the moment something is already wrong.
        //
        // They keep the most recent few and nothing older. They are evidence and a
        // safety net rather than history, so the newest are the ones worth having.
        for prefix in [Self.unverifiedPrefix, Self.snapshotPrefix] {
            let kept = try rotateSidePile(prefix: prefix, keeping: Self.sideKeep,
                                          into: &outcome)
            outcome.kept += kept
        }

        var dated: [(url: URL, date: Date)] = []
        for archive in existing {
            let name = archive.lastPathComponent
            guard let date = Self.instant(fromArchiveNamed: name) else {
                outcome.keptUnreadable.append(name)
                continue
            }
            // A DATE THAT CANNOT BE TRUE is treated exactly like one that cannot
            // be parsed. A future dated archive sorts newest for ever, which
            // silences staleness, satisfies the daily trigger, and makes every
            // genuine archive old enough to evict in one pass, with "never delete
            // the newest" protecting only the impostor (ovation#227's comment).
            guard date <= now else {
                outcome.keptUnreadable.append(name)
                continue
            }
            dated.append((archive, date))
        }
        dated.sort { $0.date < $1.date }

        var survivors = Set<String>()
        for entry in dated.suffix(dailyKeep) { survivors.insert(entry.url.lastPathComponent) }
        if let newest = dated.last { survivors.insert(newest.url.lastPathComponent) }
        // The last archive of each calendar month, in Ovation's own timezone so a
        // trip cannot move an archive into a neighbouring month.
        var lastOfMonth: [String: (url: URL, date: Date)] = [:]
        for entry in dated {
            let key = Self.monthKey(for: entry.date)
            if let held = lastOfMonth[key], held.date >= entry.date { continue }
            lastOfMonth[key] = entry
        }
        for entry in lastOfMonth.values { survivors.insert(entry.url.lastPathComponent) }

        for entry in dated {
            let name = entry.url.lastPathComponent
            if survivors.contains(name) {
                outcome.kept.append(name)
                continue
            }
            do {
                try fileManager.removeItem(at: entry.url)
                outcome.deleted.append(name)
            } catch {
                outcome.couldNotDelete.append(name)
            }
        }
        outcome.kept += outcome.keptUnreadable
        return outcome
    }

    /// How many of the side piles are kept. Small on purpose: three of each is
    /// enough to see a pattern in what went wrong, and each one is a full copy.
    static let sideKeep = 3

    /// Rotate one of the side piles, the failed backup evidence or the pre restore
    /// snapshots, keeping the most recent few.
    ///
    /// SAME REPORTING AS THE ARCHIVES. A deletion that fails is named rather than
    /// swallowed, and a name that cannot be read as a date is kept rather than
    /// deleted, because a failed parse otherwise lands on the permissive side and
    /// here that side is deletion (L50, L12).
    private func rotateSidePile(prefix: String, keeping: Int,
                                into outcome: inout RotationOutcome) throws -> [String] {
        let names: [String]
        do {
            names = try fileManager.contentsOfDirectory(atPath: backupsDirectory.path)
        } catch {
            throw BackupError.couldNotRead(backupsDirectory.path)
        }
        var dated: [(name: String, date: Date)] = []
        var kept: [String] = []
        for name in names where name.hasPrefix(prefix) {
            let stamp = String(name.dropFirst(prefix.count))
            guard let date = Self.instant(fromArchiveNamed: Self.archivePrefix + stamp) else {
                outcome.keptUnreadable.append(name)
                continue
            }
            dated.append((name, date))
        }
        dated.sort { $0.date < $1.date }
        guard dated.count > keeping else { return dated.map(\.name) }
        for entry in dated.prefix(dated.count - keeping) {
            let url = backupsDirectory.appendingPathComponent(entry.name, isDirectory: true)
            do {
                try fileManager.removeItem(at: url)
                outcome.deleted.append(entry.name)
            } catch {
                outcome.couldNotDelete.append(entry.name)
            }
        }
        kept = dated.suffix(keeping).map(\.name)
        return kept
    }

    /// The instant an archive's name carries, or nil when the name is not one
    /// this wrote. Parsing is the inverse of `stamp(for:)`, through the same
    /// timezone and calendar, so the two cannot disagree.
    static func instant(fromArchiveNamed name: String) -> Date? {
        guard name.hasPrefix(archivePrefix) else { return nil }
        let stamp = String(name.dropFirst(archivePrefix.count))
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.timeZone = BusinessCalendar.timeZone
        formatter.dateFormat = "yyyy-MM-dd-HHmmss"
        return formatter.date(from: stamp)
    }

    private static func monthKey(for instant: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.timeZone = BusinessCalendar.timeZone
        formatter.dateFormat = "yyyy-MM"
        return formatter.string(from: instant)
    }

    // MARK: plumbing

    /// How many of the most recent archives are kept whatever their date.
    ///
    /// ONE PLACE, so the Settings pane's sentence about what Ovation will do is
    /// COMPOSED from the rule rather than typed beside it: a consequence sentence
    /// enumerating what an action does is a second copy of that action's list, and
    /// the day the policy changes it stays true and goes incomplete, with every
    /// word still in it correct (L679, ovation#231).
    static let defaultDailyKeep = 14

    static let archivePrefix = "Ovation-backup-"

    /// Where an archive is built, and deliberately NOT starting with
    /// `archivePrefix`, so nothing reading the archives can see one mid build
    /// (ovation#226).
    static let stagingPrefix = "Ovation-staging-"

    /// Where an archive that did not verify is kept. Its own prefix, so it
    /// survives as the evidence of what went wrong without counting as a backup.
    static let unverifiedPrefix = "Ovation-unverified-"

    /// Named in Ovation's own timezone, not the host's, so two archives taken
    /// either side of a trip are still in order.
    static func archiveName(for instant: Date) -> String { archivePrefix + stamp(for: instant) }

    static func stamp(for instant: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.timeZone = BusinessCalendar.timeZone
        formatter.dateFormat = "yyyy-MM-dd-HHmmss"
        return formatter.string(from: instant)
    }

    /// Every regular file under a directory, as relative paths, sorted.
    private func walk(_ directory: URL) throws -> [String] {
        guard let walker = fileManager.enumerator(at: directory,
                                                  includingPropertiesForKeys: [.isRegularFileKey],
                                                  options: [.skipsHiddenFiles]) else {
            throw BackupError.couldNotRead(directory.path)
        }
        let base = directory.standardizedFileURL.path + "/"
        var found: [String] = []
        for case let url as URL in walker {
            let values = try? url.resourceValues(forKeys: [.isRegularFileKey])
            guard values?.isRegularFile == true else { continue }
            let path = url.standardizedFileURL.path
            guard path.hasPrefix(base) else { continue }
            let relative = String(path.dropFirst(base.count))
            guard relative != BackupManifest.filename else { continue }
            found.append(relative)
        }
        return found.sorted()
    }

    private func readFile(_ url: URL) throws -> Data {
        do {
            return try contents(url)
        } catch {
            throw BackupError.couldNotRead(url.path)
        }
    }

    private func write(_ manifest: BackupManifest, to archive: URL) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .prettyPrinted]
        do {
            try encoder.encode(manifest)
                .write(to: archive.appendingPathComponent(BackupManifest.filename), options: .atomic)
        } catch {
            throw BackupError.couldNotWrite(BackupManifest.filename)
        }
    }
}
