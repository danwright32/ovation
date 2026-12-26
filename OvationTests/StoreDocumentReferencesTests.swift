import Foundation
import SQLite3
import SwiftData
import Testing

/// ovation#224. WHAT THE STORE POINTS AT, READ WITHOUT OPENING THE STORE.
///
/// `BackupService.verify` enumerates the documents the store references
/// (ovation#104), and the backup runs BEFORE the store is opened, because
/// opening can migrate and a migration is the moment the only copy of Dan's
/// invoices is at risk. So the reader cannot have a `ModelContainer`. It reads
/// the file the way `StoreSchemaGuard` and `StoreCheckpoint` already do.
///
/// ovation#223 measured what that reader is up against: SwiftData flattens a
/// Codable enum into one column per associated value, so `.file(sha256:
/// relativePath:)` lands in `ZSHA256` and `ZRELATIVEPATH` as plain text. There is
/// nothing to decode, which is why Route A is possible at all.
///
/// THE TABLES ARE FOUND BY THE COLUMN, NOT BY A LIST. Plan 5.11 keeps the PDF of
/// every invoice version sent on `SentMessage`, a second model referencing
/// documents. A reader naming `ZEXPENSE` would silently omit every one of them,
/// verification would report clean, and every invoice PDF in the folder would
/// read as an orphan: ovation#104's own defect, one model later (L96).
@MainActor
struct StoreDocumentReferencesTests {

    /// THE REAL MODEL, not a probe. A test against a fabricated model would
    /// prove SwiftData's behaviour and say nothing about `Expense.receipt`,
    /// which is the thing the backup actually has to read (L52).
    @Test("a receipt written through the real model is read back without opening the store")
    func readsAReceiptTheRealModelWrote() throws {
        let world = try World()
        try world.write(receipts: [
            .file(sha256: "abc123", relativePath: "ab/abc123.pdf")
        ])

        let references = try StoreDocumentReferences.read(storeURL: world.storeURL)

        #expect(references == [ReferencedDocument(relativePath: "ab/abc123.pdf",
                                                  sha256: "abc123")])
    }

    /// THE OTHER CASES OF THE SAME ENUM ARE NOT REFERENCES. An expense with no
    /// receipt points at no file, and reporting one would make the verification
    /// look for something nobody stored.
    @Test("expenses with no receipt file contribute nothing")
    func casesWithNoFileAreNotReferences() throws {
        let world = try World()
        try world.write(receipts: [.noneRecorded, .importedWithoutOne,
                                   .file(sha256: "dd", relativePath: "dd/dd.pdf")])

        let references = try StoreDocumentReferences.read(storeURL: world.storeURL)

        #expect(references == [ReferencedDocument(relativePath: "dd/dd.pdf", sha256: "dd")])
    }

    /// AN EMPTY ANSWER IS ONLY EVER A REAL ONE. A store holding no receipts
    /// references no documents, and that must be reachable, because otherwise
    /// the refusal below would fire on every ordinary installation.
    @Test("a store with no receipts answers none, which is a real answer")
    func noReceiptsIsAnAnswer() throws {
        let world = try World()
        try world.write(receipts: [])

        #expect(try StoreDocumentReferences.read(storeURL: world.storeURL).isEmpty)
    }

    /// A HALF WRITTEN REFERENCE REFUSES. A path with no hash cannot be verified:
    /// `verify` would compare the archived bytes against nothing and report the
    /// document fine, which is the vacuous verification ovation#104 exists to
    /// prevent (L215, L67). It is refused rather than skipped, because skipping
    /// it returns a shorter list that reads exactly like a store with fewer
    /// receipts (L98).
    @Test("a reference carrying a path and no hash refuses the whole read")
    func aHalfWrittenReferenceRefuses() throws {
        let world = try World()
        try world.write(receipts: [.file(sha256: "abc", relativePath: "ab/abc.pdf")])
        try world.execute("UPDATE ZEXPENSE SET ZSHA256 = NULL WHERE ZRELATIVEPATH IS NOT NULL;")

        #expect(throws: BackupError.self) {
            try StoreDocumentReferences.read(storeURL: world.storeURL)
        }
    }

    /// THE DERIVATION, which is the whole reason this is not a query against one
    /// named table. Any further model carrying the same shape is read with no change
    /// here, as `SentMessage`'s kept PDFs are, so none can be silently omitted.
    @Test("a second table carrying the same columns is read too")
    func aSecondReferencingTableIsRead() throws {
        let world = try World()
        try world.write(receipts: [.file(sha256: "aa", relativePath: "aa/aa.pdf")])
        try world.execute("""
            CREATE TABLE ZSENTINVOICE (Z_PK INTEGER PRIMARY KEY, \
            ZSHA256 TEXT, ZRELATIVEPATH TEXT);
            """)
        try world.execute("""
            INSERT INTO ZSENTINVOICE (ZSHA256, ZRELATIVEPATH) \
            VALUES ('bb', 'bb/bb.pdf');
            """)

        let references = try StoreDocumentReferences.read(storeURL: world.storeURL)

        #expect(Set(references) == Set([
            ReferencedDocument(relativePath: "aa/aa.pdf", sha256: "aa"),
            ReferencedDocument(relativePath: "bb/bb.pdf", sha256: "bb"),
        ]))
    }

    /// ovation#949. THE PDF A MESSAGE WENT OUT WITH IS FOUND BY THE SAME READER, written
    /// through the real model in the real schema, so the backup checks every kept
    /// invoice PDF and none of them reads as an orphan. The pin above covers only
    /// Expense; this is the one for SentMessage. A message from before version 11
    /// keeps no PDF and points at nothing.
    @Test("a message's kept PDF is read back from the raw store, and a message with none is not")
    func readsTheKeptPDFOfASentMessage() throws {
        let world = try World()
        try world.write(messages: [
            DocumentReference(relativePath: "cd/cd12.pdf", sha256: "cd12", byteCount: 2_048),
            nil,
        ])

        let references = try StoreDocumentReferences.read(storeURL: world.storeURL)

        #expect(references == [ReferencedDocument(relativePath: "cd/cd12.pdf", sha256: "cd12")])
    }

    /// A STORE IT CANNOT READ IS A REFUSAL, never an empty list. An empty answer
    /// from a reader that failed is indistinguishable from a correct reading of a
    /// store with no receipts, and it empties the whole verification (L215).
    @Test("a store that is not there refuses rather than answering none")
    func anAbsentStoreRefuses() throws {
        let world = try World()

        #expect(throws: BackupError.self) {
            try StoreDocumentReferences.read(
                storeURL: world.directory.appending(path: "no-such.store"))
        }
    }

    @Test("a file that is not a database refuses rather than answering none")
    func aFileThatIsNotADatabaseRefuses() throws {
        let world = try World()
        let notAStore = world.directory.appending(path: "notes.txt")
        try Data("this is not a database".utf8).write(to: notAStore)

        #expect(throws: BackupError.self) {
            try StoreDocumentReferences.read(storeURL: notAStore)
        }
    }

    /// IT OPENS READ ONLY AND CREATES NOTHING. Asking what a store references
    /// must never bring one into existence, which is the same rule
    /// `StoreSchemaGuard.inspect` already states about itself: the whole point of
    /// reading before the open is that nothing has been written yet.
    @Test("reading creates no store where there was none")
    func readingCreatesNothing() throws {
        let world = try World()
        let absent = world.directory.appending(path: "untouched.store")

        _ = try? StoreDocumentReferences.read(storeURL: absent)

        #expect(!FileManager.default.fileExists(atPath: absent.path))
    }

    /// ovation#612. AN ARCHIVE'S STORE IS READ FROM A COPY, and the copy carries
    /// its write ahead log. Opening a SQLite file even read only can create or
    /// write the shared memory file beside it (L474), which inside an archive is
    /// a file nothing recorded, on a folder that may sync to a NAS. And a
    /// reference whose page is still in the log is a receipt a store read without
    /// it does not mention. The log here holds the only copy of the row.
    @Test("an archived store is read from a copy, log included, and its folder is left as it was")
    func anArchivedStoreIsReadFromACopy() throws {
        let world = try World()
        let archive = world.directory.appending(path: "archive", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: archive, withIntermediateDirectories: true)

        var handle: OpaquePointer?
        guard sqlite3_open_v2(world.storeURL.path, &handle,
                              SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE, nil) == SQLITE_OK,
              let handle else {
            sqlite3_close(handle)
            throw FixtureFailure.couldNotOpen
        }
        let sql = "PRAGMA journal_mode=WAL; PRAGMA wal_autocheckpoint=0; "
            + "CREATE TABLE ZEXPENSE (Z_PK INTEGER PRIMARY KEY, ZRELATIVEPATH TEXT, ZSHA256 TEXT); "
            + "INSERT INTO ZEXPENSE (ZRELATIVEPATH, ZSHA256) VALUES ('ee/ee.pdf', 'ee');"
        guard sqlite3_exec(handle, sql, nil, nil, nil) == SQLITE_OK else {
            // Read BEFORE closing: a closed connection has no message to give.
            let message = String(cString: sqlite3_errmsg(handle))
            sqlite3_close(handle)
            throw FixtureFailure.statementFailed(message)
        }
        // Copied WHILE the writer holds it, which is the only moment the log is
        // guaranteed to exist: closing the last connection checkpoints it away.
        // The shared memory file is deliberately left behind, so an open in
        // place would have to create one.
        for suffix in ["", "-wal"] {
            try FileManager.default.copyItem(
                at: URL(fileURLWithPath: world.storeURL.path + suffix),
                to: archive.appending(path: "Ovation.store" + suffix))
        }
        sqlite3_close(handle)
        let before = try Self.contents(of: archive)
        try #require(before.keys.contains("Ovation.store-wal"))

        let references = try StoreDocumentReferences.readCopy(
            ofStoreAt: archive.appending(path: "Ovation.store"))

        #expect(references == [ReferencedDocument(relativePath: "ee/ee.pdf", sha256: "ee")])
        #expect(try Self.contents(of: archive) == before)
    }

    @Test("an archived store that is not there refuses rather than answering none")
    func anAbsentArchivedStoreRefuses() throws {
        let world = try World()

        #expect(throws: BackupError.self) {
            try StoreDocumentReferences.readCopy(
                ofStoreAt: world.directory.appending(path: "missing.store"))
        }
    }

    /// THE COPY IS REMOVED ON EVERY EXIT, the one that throws as well as the one
    /// that answers. The restore screen verifies every archive, so a copy left per
    /// archive would be a store's worth of the temporary folder per archive per
    /// visit. Measured 2026-09-29 so the copy itself is known to be cheap: 20
    /// archives of a 160KB store cost under 10ms each to copy, read and remove, and
    /// of a 15MB one about 26ms each against 60ms to hash that same store, which
    /// `verify` already does for every archive.
    @Test("the copy read from is removed, whether the read answers or refuses")
    func theCopyIsRemovedOnEveryExit() throws {
        let world = try World()
        try world.write(receipts: [.file(sha256: "ff", relativePath: "ff/ff.pdf")])
        let aside = world.directory.appending(path: "aside", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: aside, withIntermediateDirectories: true)
        let notADatabase = world.directory.appending(path: "garbage.store")
        try Data("not a database".utf8).write(to: notADatabase)

        let references = try StoreDocumentReferences.readCopy(ofStoreAt: world.storeURL,
                                                              copyingInto: aside)
        #expect(references == [ReferencedDocument(relativePath: "ff/ff.pdf", sha256: "ff")])
        #expect(try FileManager.default.contentsOfDirectory(atPath: aside.path).isEmpty)

        #expect(throws: BackupError.self) {
            try StoreDocumentReferences.readCopy(ofStoreAt: notADatabase, copyingInto: aside)
        }
        #expect(try FileManager.default.contentsOfDirectory(atPath: aside.path).isEmpty)
    }

    /// Every file in a folder, by name, with its hash.
    private static func contents(of folder: URL) throws -> [String: String] {
        var found: [String: String] = [:]
        for name in try FileManager.default.contentsOfDirectory(atPath: folder.path) {
            found[name] = DocumentStore.hash(
                of: try Data(contentsOf: folder.appending(path: name)))
        }
        return found
    }

    // MARK: the fixture

    private struct World {
        let directory: URL
        let storeURL: URL

        init() throws {
            directory = URL.temporaryDirectory
                .appending(path: "ovation-refs-\(UUID().uuidString)", directoryHint: .isDirectory)
            try FileManager.default.createDirectory(at: directory,
                                                    withIntermediateDirectories: true)
            storeURL = directory.appending(path: "Ovation.store")
        }

        /// Writes expenses through the REAL model and then checkpoints, because a
        /// saved row lives in the write ahead log until something does
        /// (`SwiftDataBehaviourTests`). The launch sequence checkpoints before the
        /// backup for that reason, so the reader always meets a checkpointed
        /// file, and this fixture stands where the sequence does.
        func write(receipts: [ReceiptEvidence]) throws {
            let schema = Schema([Expense.self])
            let container = try ModelContainer(
                for: schema, configurations: ModelConfiguration(schema: schema, url: storeURL))
            let context = ModelContext(container)
            for receipt in receipts {
                context.insert(Expense(amount: Money(dollars: 10),
                                       incurredOn: .stamping(Date(timeIntervalSinceReferenceDate: 0)),
                                       receipt: receipt))
            }
            try context.save()

            // WAITING ON THE CONDITION, never on a duration: a fixed sleep here
            // asserts how busy the machine is (L290). The bound exists so a
            // genuinely stuck file fails rather than hangs (L110).
            var attempts = 0
            while attempts < 200, StoreCheckpoint.run(storeURL: storeURL) != .checkpointed {
                attempts += 1
            }
        }

        /// Writes one sent message per entry through the real model in the full
        /// schema, a nil entry being a message that kept no PDF, then checkpoints for
        /// the reason `write(receipts:)` gives.
        func write(messages: [DocumentReference?]) throws {
            let container = try OvationSchema.container(at: storeURL)
            let context = ModelContext(container)
            for (index, document) in messages.enumerated() {
                context.insert(SentMessage(kind: .invoice, recipients: [], copied: [],
                                           sentAt: Date(timeIntervalSinceReferenceDate: TimeInterval(index)),
                                           subject: nil, gmailThreadID: nil, messageID: nil, gmailMessageID: nil,
                                           document: document, figures: nil))
            }
            try context.save()
            var attempts = 0
            while attempts < 200, StoreCheckpoint.run(storeURL: storeURL) != .checkpointed {
                attempts += 1
            }
        }

        /// Raw SQL against the same file, so a case can plant the states SwiftData
        /// will not produce on request: a half written row, and a table of no
        /// model at all that carries the reference columns.
        func execute(_ sql: String) throws {
            var handle: OpaquePointer?
            guard sqlite3_open_v2(storeURL.path, &handle, SQLITE_OPEN_READWRITE, nil)
                    == SQLITE_OK, let handle else {
                sqlite3_close(handle)
                throw FixtureFailure.couldNotOpen
            }
            defer { sqlite3_close(handle) }
            guard sqlite3_exec(handle, sql, nil, nil, nil) == SQLITE_OK else {
                throw FixtureFailure.statementFailed(String(cString: sqlite3_errmsg(handle)))
            }
        }
    }

    enum FixtureFailure: Error {
        case couldNotOpen
        case statementFailed(String)
    }
}
