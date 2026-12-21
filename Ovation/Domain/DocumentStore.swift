// Plan 1.7, ovation#56. Receipts and invoice PDFs are FILES, addressed by their
// content hash, never blobs inside the database.
//
// WHY NOT `@Attribute(.externalStorage)`, and the reason is not performance.
// PRD 42b measured it: the convenient option writes the bytes into a HIDDEN
// folder beside the database rather than inside it, and a backup that copies
// only the database then verifies success by checking it opens and holds the
// right tables. Cloning that gives seven years of backups containing zero
// receipts and zero PDFs, with every verification passing, which is a check
// reporting success having found nothing to check (L98).
//
// THE PATH IS THE HASH. Identical bytes cannot land anywhere else, so a
// re-import, a resend or the same receipt arriving twice is one file rather than
// two copies for the backup to carry and the audit to disagree about. An edited
// invoice is different bytes and therefore a different document, which is what
// plan 5.11 needs when it keeps the PDF of every version sent.
//
// THE COST, STATED. A person browsing the folder in Finder sees hashes rather
// than "invoice-1123.pdf". Documents are reached through the record that names
// them, not by reading the directory, and the alternative (a readable name plus
// a hash) reintroduces two copies of the same bytes under two names and a
// collision rule for the second receipt called "receipt.pdf".
//
// EVERY OUTCOME IS ITS OWN VERDICT, following the precedent already working in
// this repository: `scripts/check-custody-files.sh` verifies the custody files
// exactly this way, and building it surfaced the fourth one, a record naming a
// file but storing no hash for it (L11).
import CryptoKit
import Foundation
import SwiftData

/// Where a document is and what it must contain. One value, because a path and
/// the hash that proves it are one fact and a call site holding them separately
/// can pair them wrongly (L544).
struct DocumentReference: Equatable, Hashable, Codable, Sendable {
    /// Relative to the documents root, so moving the folder does not invalidate
    /// every record (L8).
    let relativePath: String
    let sha256: String
    let byteCount: Int
}

/// What verifying a document found. Five outcomes, kept apart because they need
/// different actions and none may be reported as another.
enum DocumentVerdict: Equatable, Sendable {
    /// It is there and its bytes are what was recorded.
    case verified
    /// The file the record names is not on disk: moved, or never written.
    case absent
    /// It is there and cannot be read: permissions, or a bad disk.
    case unreadable
    /// It reads, and its contents are NOT what was recorded.
    case mismatch
    /// The record names a file and stores no hash for it. It cannot be absent,
    /// unreadable or mismatched, and treating it as verified means the file it
    /// names is the one nobody is checking.
    case noHashRecorded
    /// The stored path does not name a place inside the documents folder. The
    /// RECORD is wrong, which is a different fact from the file being missing.
    case pathRefused
}

struct DocumentStore {
    let root: URL
    private let fileManager: FileManager

    init(root: URL, fileManager: FileManager = .default) {
        self.root = root
        self.fileManager = fileManager
    }

    /// Where a real launch keeps them, or nil when this launch may not touch
    /// anything real. Same refusal, in the same place, as every other path
    /// (ovation#51, plan 1.9).
    static func liveRoot(
        appSupport: URL = StoreLocation.appSupport,
        isDebugBuild: Bool = StoreLocation.isDebugBuild,
        isDisposableLaunch: Bool = AppEnvironment.isDisposableLaunch()
    ) -> URL? {
        guard !isDisposableLaunch else { return nil }
        return StoreLocation.dataDirectory(appSupport: appSupport, isDebugBuild: isDebugBuild)
            .appendingPathComponent("documents", isDirectory: true)
    }

    // MARK: writing

    /// Write these bytes and hand back what identifies them.
    ///
    /// Idempotent by construction: the path is derived from the content, so
    /// storing the same bytes again finds them already there.
    ///
    /// A FILE ALREADY AT THE PATH IS VERIFIED, NOT ASSUMED (ovation#90). It was
    /// written by an earlier store and may have been damaged or replaced since,
    /// and `fileExists` cannot tell those apart from a sound one. Adopting a
    /// damaged file writes a record carrying a hash the file does not match, and
    /// the only thing that would ever notice is a later verification or a backup,
    /// by which time the original bytes are gone. Storing is the ONE moment when
    /// the correct bytes are in hand, so it is the moment to spend a read.
    ///
    /// A `.verified` file is reused untouched, because the bytes are by
    /// definition identical and rewriting a file somebody may be reading buys
    /// nothing (L5). Anything else is rewritten from the bytes being stored,
    /// which are known good. What this does NOT do is delete whatever is in the
    /// way first: a directory standing there holds something unknown, and nothing
    /// good is destroyed before its replacement exists (L5). The write fails and
    /// is reported by name instead.
    func store(_ data: Data, extension fileExtension: String) throws -> DocumentReference {
        try storeNoting(data, extension: fileExtension).reference
    }

    /// A document as `storeNoting` left it.
    struct Kept: Equatable {
        let reference: DocumentReference
        /// Whether a file stood at its path before this store, sound or not. One
        /// that did may be named by a record written earlier.
        let wasAlreadyThere: Bool
    }

    /// `store`, also saying whether a file already stood at the path, for a caller
    /// that takes the file back when its own record of it cannot be saved.
    func storeNoting(_ data: Data, extension fileExtension: String) throws -> Kept {
        let digest = Self.hash(of: data)
        let reference = DocumentReference(relativePath: Self.path(for: digest,
                                                                 extension: fileExtension),
                                          sha256: digest,
                                          byteCount: data.count)

        guard let url = url(for: reference) else {
            throw DocumentStoreError.pathRefused(reference.relativePath)
        }

        let wasAlreadyThere = fileManager.fileExists(atPath: url.path)
        if wasAlreadyThere {
            // Every verdict listed, with no default branch, so a sixth outcome
            // added to `DocumentVerdict` fails the build here rather than landing
            // on whichever branch happens to be the default (L113).
            switch verify(reference) {
            case .verified:
                return Kept(reference: reference, wasAlreadyThere: true)
            case .absent, .unreadable, .mismatch, .noHashRecorded, .pathRefused:
                break
            }
        }

        let directory = url.deletingLastPathComponent()
        do {
            try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
            // Atomic: a half written document must never be readable as a whole
            // one, because its hash would simply not match and the record would
            // read as corrupt rather than as interrupted (L5).
            try data.write(to: url, options: .atomic)
            // READ ONLY, because a kept document is what was sent or received: an
            // app that opened it and saved would leave a file its record no longer
            // matches. A repair above still works, since an atomic write replaces
            // the file rather than writing into it.
            try fileManager.setAttributes([.posixPermissions: 0o444], ofItemAtPath: url.path)
        } catch {
            throw DocumentStoreError.couldNotWrite(reference.relativePath,
                                                   error.localizedDescription)
        }
        return Kept(reference: reference, wasAlreadyThere: wasAlreadyThere)
    }

    /// Removes a file that `storeNoting` has just written, where the record that
    /// was to name it could not be saved.
    ///
    /// ONLY EVER A FILE THAT WAS NOT ALREADY THERE. The path is derived from the
    /// content, so a file that stood there before may be the document of a record
    /// written earlier, and removing it would take that record's document. Such a
    /// file is left, and so is anything else: the harmless mistake is a file
    /// nothing names.
    ///
    /// AND ONLY A FILE NO RECORD IN `records` NAMES, asked under that store's write
    /// gate, which `held` must be the taking of. Another send of the same page can
    /// have found this file and saved a record naming it, and every record naming a
    /// kept PDF is saved under that gate, so none can land between the question and
    /// the removal. A file named is left, and a gate not held or records that could
    /// not be read throw with the file left.
    func takeBack(_ kept: Kept, unlessNamedIn records: ModelContainer,
                  holding held: MoneyWriteGate.Held) throws {
        guard !kept.wasAlreadyThere else { return }
        guard try !isNamed(kept.reference, in: records, holding: held) else { return }
        guard let url = url(for: kept.reference) else {
            throw DocumentStoreError.pathRefused(kept.reference.relativePath)
        }
        // A file already gone is taken back, as a write kept again that failed
        // leaves it, so it is never said to be left behind.
        guard fileManager.fileExists(atPath: url.path) else { return }
        do {
            try fileManager.removeItem(at: url)
        } catch {
            throw DocumentStoreError.couldNotRemove(kept.reference.relativePath, error.localizedDescription)
        }
    }

    // MARK: reading

    /// The absolute location of a reference, or nil when the stored path does not
    /// name a place inside the documents folder.
    ///
    /// A path read back from the store is INPUT (L50). An absolute path, an empty
    /// one, or one climbing out with `..` is refused rather than resolved, so a
    /// wrong or hostile record cannot reach a file elsewhere on the disk.
    func url(for reference: DocumentReference) -> URL? {
        let path = reference.relativePath
        guard !path.isEmpty, !path.hasPrefix("/") else { return nil }

        let resolved = root.appendingPathComponent(path).standardizedFileURL
        let base = root.standardizedFileURL
        guard resolved.path.hasPrefix(base.path + "/") else { return nil }
        return resolved
    }

    /// Check a document against what was recorded, at READ time rather than only
    /// when it was written.
    func verify(_ reference: DocumentReference) -> DocumentVerdict {
        verifiedBytes(reference).verdict
    }

    /// The verdict, and the bytes it was reached from where they verified; nil bytes
    /// for every other outcome.
    ///
    /// ONE READ SERVES BOTH, so a caller handing the document on hands on exactly
    /// the bytes that were hashed, never a second read the file may have changed
    /// under.
    func verifiedBytes(_ reference: DocumentReference) -> (verdict: DocumentVerdict, bytes: Data?) {
        guard let url = url(for: reference) else { return (.pathRefused, nil) }
        guard !reference.sha256.isEmpty else { return (.noHashRecorded, nil) }
        guard fileManager.fileExists(atPath: url.path) else { return (.absent, nil) }

        guard let data = try? Data(contentsOf: url) else { return (.unreadable, nil) }
        return Self.hash(of: data) == reference.sha256 ? (.verified, data) : (.mismatch, nil)
    }

    /// Whether the file a reference names is in the documents folder, without
    /// reading it (ovation#1119).
    ///
    /// A FOLDER THAT CANNOT BE LOOKED IN THROWS, rather than answering that the
    /// file is not there: a missing documents folder, or one whose permissions stop
    /// a look, would otherwise read as every document gone. A path outside the
    /// folder answers false, since nothing in the folder is what it names.
    func isThere(_ reference: DocumentReference) throws -> Bool {
        var isDirectory: ObjCBool = false
        guard fileManager.fileExists(atPath: root.path, isDirectory: &isDirectory),
              isDirectory.boolValue else {
            throw DocumentStoreError.rootUnavailable(root.path)
        }
        guard let url = url(for: reference) else { return false }
        do {
            return try url.checkResourceIsReachable()
        } catch CocoaError.fileReadNoSuchFile {
            return false
        } catch {
            throw DocumentStoreError.couldNotLook(reference.relativePath, error.localizedDescription)
        }
    }

    // MARK: removing

    /// Removes the file a reference names (ovation#1017), unless a record in
    /// `records` names it, and answers whether it is gone.
    ///
    /// ASKED UNDER THE STORE'S WRITE GATE, as `takeBack` asks (ovation#1119). A path
    /// is its content's hash, so two records can name one file, and a record naming
    /// it can be saved after any reading taken before the gate. A file named is left
    /// and answers false; a gate not held or records that could not be read throw
    /// with the file left.
    ///
    /// A FILE ALREADY GONE IS NOT A FAILURE, because what was asked for is true. A
    /// path that does not name a place inside the documents folder is refused, as
    /// every read refuses it, so a wrong record cannot remove a file elsewhere.
    @discardableResult
    func remove(_ reference: DocumentReference, unlessNamedIn records: ModelContainer,
                holding held: MoneyWriteGate.Held) throws -> Bool {
        guard try !isNamed(reference, in: records, holding: held) else { return false }
        guard let url = url(for: reference) else {
            throw DocumentStoreError.pathRefused(reference.relativePath)
        }
        guard fileManager.fileExists(atPath: url.path) else { return true }
        do {
            try fileManager.removeItem(at: url)
        } catch {
            throw DocumentStoreError.couldNotRemove(reference.relativePath,
                                                    error.localizedDescription)
        }
        return true
    }

    /// Whether a record in `records` names the file, asked under that store's write
    /// gate, which `held` must be the taking of. Every removal asks this first.
    private func isNamed(_ reference: DocumentReference, in records: ModelContainer,
                         holding held: MoneyWriteGate.Held) throws -> Bool {
        try namedPaths(in: records, holding: held, asking: reference.relativePath).contains(reference.relativePath)
    }

    /// Every path a record in `records` names, read under that store's write gate,
    /// which `held` must be the taking of. `asking` is what an error names.
    private func namedPaths(in records: ModelContainer, holding held: MoneyWriteGate.Held,
                            asking: String) throws -> Set<String> {
        guard MoneyWriteGates.gate(for: records).isHeld(by: held) else {
            throw DocumentStoreError.gateNotHeld(asking)
        }
        do {
            return try records.reading { try NamedDocuments.paths(in: $0) }
        } catch {
            throw DocumentStoreError.recordsUnreadable(asking, error.localizedDescription)
        }
    }

    /// What `trashUnnamedPDFs` came to.
    struct Sweep: Equatable, Sendable {
        /// PDFs moved to the Trash.
        var moved: Int
        /// PDFs no record names that the Trash refused, or whose last write could not
        /// be read, left where they were.
        var notMoved: Int
    }

    /// Moves to the Trash every PDF in the folder, kept as `storeNoting` keeps one,
    /// that no record in `records` names and that was last written before `cutoff`
    /// (ovation#1124). `trash` does the move; the app's moves the file to the Trash.
    ///
    /// TO THE TRASH, NEVER REMOVED, so a PDF wrongly judged unused is still there to
    /// put back.
    ///
    /// THE RECORDS ARE READ AND EVERY FILE MOVED UNDER THE STORE'S WRITE GATE, which
    /// `held` must be the taking of, as a take back asks, so no record naming a file
    /// can be saved between the read and the move.
    ///
    /// A FILE WRITTEN SINCE `cutoff` STAYS. A send writes its PDF before it takes the
    /// gate to save the record naming it, and another running copy of Ovation holds a
    /// gate of its own, so a file that new may be named a moment from now.
    ///
    /// ONLY A PDF OVATION KEEPS: a `.pdf` named for its hash in its hash's shard.
    /// Anything else in the folder was put there by something else and is left.
    ///
    /// RECORDS NAMING NOTHING AT ALL, beside kept PDFs, move nothing and throw
    /// `recordsNameNoDocument`: a store that opened empty, or is not the one these
    /// files belong to, would otherwise send every PDF to the Trash. With no folder
    /// and nothing named there is nothing to sweep; a missing folder while records
    /// name files throws `rootUnavailable`.
    func trashUnnamedPDFs(namedIn records: ModelContainer, holding held: MoneyWriteGate.Held,
                          writtenBefore cutoff: Date, trash: (URL) throws -> Void) throws -> Sweep {
        let named = try namedPaths(in: records, holding: held, asking: root.path)
        let files: [String]
        do {
            files = try allFiles()
        } catch DocumentStoreError.rootUnavailable(let path) {
            guard named.isEmpty else { throw DocumentStoreError.rootUnavailable(path) }
            return Sweep(moved: 0, notMoved: 0)
        }
        let unnamed = files.filter { Self.isKeptPDF($0) && !named.contains($0) }
        if named.isEmpty, !unnamed.isEmpty {
            throw DocumentStoreError.recordsNameNoDocument(found: unnamed.count)
        }
        var sweep = Sweep(moved: 0, notMoved: 0)
        for path in unnamed {
            let url = root.appendingPathComponent(path)
            guard let written = try? url.resourceValues(forKeys: [.contentModificationDateKey])
                .contentModificationDate else {
                sweep.notMoved += 1
                continue
            }
            guard written < cutoff else { continue }
            do {
                try trash(url)
                sweep.moved += 1
            } catch {
                sweep.notMoved += 1
            }
        }
        return sweep
    }

    /// Moves a file to the Trash, as the app's sweep does.
    static func moveToTrash(_ url: URL) throws {
        try FileManager.default.trashItem(at: url, resultingItemURL: nil)
    }

    /// Whether a relative path is one `storeNoting` writes a PDF at: its lowercase
    /// SHA-256 hash, in the shard of its first two characters.
    static func isKeptPDF(_ relativePath: String) -> Bool {
        let name = (relativePath as NSString).lastPathComponent
        guard name.hasSuffix(".pdf") else { return false }
        let digest = String(name.dropLast(".pdf".count))
        guard digest.count == 64, digest.allSatisfy({ "0123456789abcdef".contains($0) }) else { return false }
        return path(for: digest, extension: "pdf") == relativePath
    }

    // MARK: what the backup has to be able to walk

    /// Every file under the documents root, as relative paths, sorted.
    ///
    /// IT THROWS RATHER THAN ANSWERING EMPTY when it cannot look. A missing or
    /// unwalkable documents folder and a folder holding no documents are
    /// different facts, and returning an empty list for both makes the first
    /// indistinguishable from the second (L215). It matters most at the one call
    /// site that has consequences: `unreferencedFiles` would report no orphans,
    /// and ovation#57's backup would carry that as a clean bill of health.
    func allFiles() throws -> [String] {
        var isDirectory: ObjCBool = false
        guard fileManager.fileExists(atPath: root.path, isDirectory: &isDirectory),
              isDirectory.boolValue else {
            throw DocumentStoreError.rootUnavailable(root.path)
        }
        // A FOLDER INSIDE THAT CANNOT BE READ THROWS too: the walk would otherwise
        // step past it and answer with fewer files, which reads as a look that worked.
        var unreadable: (url: URL, error: any Error)?
        guard let walker = fileManager.enumerator(at: root,
                                                  includingPropertiesForKeys: [.isRegularFileKey],
                                                  options: [.skipsHiddenFiles],
                                                  errorHandler: { url, error in
                                                      if unreadable == nil { unreadable = (url, error) }
                                                      return true
                                                  }) else {
            throw DocumentStoreError.rootUnavailable(root.path)
        }
        let base = root.standardizedFileURL.path + "/"
        var found: [String] = []
        for case let url as URL in walker {
            let values = try? url.resourceValues(forKeys: [.isRegularFileKey])
            guard values?.isRegularFile == true else { continue }
            let path = url.standardizedFileURL.path
            guard path.hasPrefix(base) else { continue }
            found.append(String(path.dropFirst(base.count)))
        }
        if let unreadable {
            let path = unreadable.url.standardizedFileURL.path
            throw DocumentStoreError.couldNotLook(path.hasPrefix(base) ? String(path.dropFirst(base.count)) : path,
                                                  unreadable.error.localizedDescription)
        }
        return found.sorted()
    }

    /// Files on disk that none of these references names.
    ///
    /// ovation#57 enumerates every REFERENCED document. This is the other
    /// direction: bytes nothing points at are either a lost reference or rubbish,
    /// and both are worth knowing rather than being carried silently in every
    /// backup forever.
    func unreferencedFiles(given references: [DocumentReference]) throws -> [String] {
        let referenced = Set(references.map(\.relativePath))
        return try allFiles().filter { !referenced.contains($0) }
    }

    // MARK: the addressing rule, in one place

    static func hash(of data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    /// Sharded by the first two characters of the hash, so a folder holding seven
    /// years of receipts is not one directory with thousands of entries in it.
    static func path(for digest: String, extension fileExtension: String) -> String {
        let shard = String(digest.prefix(2))
        let suffix = fileExtension.isEmpty ? "" : ".\(fileExtension)"
        return "\(shard)/\(digest)\(suffix)"
    }
}

enum DocumentStoreError: Error, Equatable {
    /// The documents folder is not there, or is not a folder. Never reported as
    /// "no documents".
    case rootUnavailable(String)
    case pathRefused(String)
    case couldNotWrite(String, String)
    case couldNotRemove(String, String)
    /// A take back or removal asked without holding the store's write gate, so
    /// nothing was removed.
    case gateNotHeld(String)
    /// What the store's records name could not be read, so nothing was removed.
    case recordsUnreadable(String, String)
    /// Whether a file is there could not be found out: the folder holding it could
    /// not be searched.
    case couldNotLook(String, String)
    /// The store's records name no document at all while the folder holds this many
    /// kept PDFs, so none was moved.
    case recordsNameNoDocument(found: Int)
}
