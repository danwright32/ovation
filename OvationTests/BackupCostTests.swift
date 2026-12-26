import Foundation
import Testing

struct BackupCostTests {

    private static var documentCount: Int {
        ProcessInfo.processInfo.environment["OVATION_BACKUP_COST_DOCUMENTS"]
            .flatMap(Int.init) ?? 60
    }

    private static let documentBytes = 40_000

    @Test("a backup reads each document three times and a later check reads each twice, however many there are")
    func theReadsPerDocumentDoNotGrowWithTheirNumber() throws {
        let half = max(10, Self.documentCount / 2)
        for count in [half, half * 2] {
            let world = try World(documents: count)
            defer { world.cleanUp() }

            let started = ContinuousClock.now
            let archive = try world.service.takeBackup(now: world.instant).archive
            let backup = world.reads.taken()
            _ = try world.service.verify(archive: archive)
            let check = world.reads.taken()
            let elapsed = ContinuousClock.now - started

            #expect(backup.timesEachWasRead == Array(repeating: 3, count: count))
            #expect(check.timesEachWasRead == Array(repeating: 2, count: count))
            #expect(backup.bytes == count * Self.documentBytes * 3)
            #expect(check.bytes == count * Self.documentBytes * 2)
            print("""
                BACKUP COST: \(count) documents of \(Self.documentBytes) bytes backed up and checked in \(elapsed), \
                reading \(backup.bytes + check.bytes) bytes of them. To time it at a real size: \
                TEST_RUNNER_OVATION_BACKUP_COST_DOCUMENTS=4000 bash scripts/run-tests.sh --only OvationTests/BackupCostTests
                """)
        }
    }

    @Test("every document is in the manifest with its hash, and a later check reads the last of them")
    func everyDocumentIsInTheManifestAndTheLastIsChecked() throws {
        let count = 12
        let world = try World(documents: count)
        defer { world.cleanUp() }

        let archive = try world.service.takeBackup(now: world.instant).archive
        let manifest = try world.manifest(of: archive)
        let documents = manifest.files.filter { $0.path.hasPrefix("documents/") }
        #expect(documents.count == count,
                "a document is missing from the manifest")
        #expect(documents.allSatisfy { !$0.sha256.isEmpty })

        #expect(try world.service.verify(archive: archive).failures.isEmpty,
                "and an untouched archive verifies")

        // Damage the LAST one, at the same byte length, so only a full read finds
        // it. If verification stopped early this would pass while proving nothing,
        // and a length change would be caught without reading the bytes.
        let last = try #require(documents.last)
        let target = archive.appendingPathComponent(last.path)
        var damaged = try Data(contentsOf: target)
        #expect(damaged.count == BackupCostTests.documentBytes)
        damaged[damaged.count - 1] = damaged[damaged.count - 1] &+ 1
        // Atomic, because kept documents are read only and an archive copies them so.
        try damaged.write(to: target, options: .atomic)
        #expect(try Data(contentsOf: target).count == damaged.count, "the same length")

        let report = try world.service.verify(archive: archive)
        #expect(!report.failures.isEmpty,
                "the check did not find the damage in the last document")
        #expect(report.failures.contains { $0.path.hasSuffix(last.path.split(separator: "/").last!) })
    }

    // MARK: the world

    private struct World {
        let root: URL
        let dataDirectory: URL
        let service: BackupService
        let reads = DocumentReads()
        let instant = Date(timeIntervalSinceReferenceDate: 800_000_000)
        private let references: [ReferencedDocument]

        init(documents count: Int) throws {
            root = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
                .appendingPathComponent("ovation-cost-\(UUID().uuidString)", isDirectory: true)
            dataDirectory = root.appendingPathComponent("Ovation", isDirectory: true)
            let backups = root.appendingPathComponent("Backups", isDirectory: true)

            let manager = FileManager.default
            try manager.createDirectory(at: dataDirectory, withIntermediateDirectories: true)
            try manager.createDirectory(at: backups, withIntermediateDirectories: true)
            try manager.createDirectory(
                at: dataDirectory.appendingPathComponent("custody", isDirectory: true),
                withIntermediateDirectories: true)
            try Data("a custody note".utf8).write(
                to: dataDirectory.appendingPathComponent("custody/note.txt"))
            try Data("{\"action\":\"raised\"}\n".utf8).write(
                to: dataDirectory.appendingPathComponent("problems.jsonl"))
            try Data("a fabricated store".utf8).write(
                to: dataDirectory.appendingPathComponent("Ovation.store"))
            try Data("1.0.0\n".utf8).write(
                to: dataDirectory.appendingPathComponent("Ovation.store.version"))

            let store = DocumentStore(
                root: dataDirectory.appendingPathComponent("documents", isDirectory: true))
            var built: [ReferencedDocument] = []
            built.reserveCapacity(count)
            for index in 0..<count {
                // DISTINCT BYTES PER DOCUMENT, because the path is the content
                // hash: identical bytes would be ONE file and the fixture would
                // measure deduplication rather than scale (L48).
                var bytes = Data(repeating: UInt8(index % 251), count: BackupCostTests.documentBytes)
                bytes.replaceSubrange(0..<8, with: withUnsafeBytes(of: index) { Data($0) })
                // ovation#224. DocumentStore knows the byte count because it
                // just wrote the file; the STORE records only the path and the
                // hash, and the seam now carries what the store can answer.
                let written = try store.store(bytes, extension: "pdf")
                built.append(ReferencedDocument(relativePath: written.relativePath,
                                                sha256: written.sha256))
            }
            references = built
            let fixed = built

            let reads = reads
            service = BackupService(
                dataDirectory: dataDirectory, backupsDirectory: backups, dailyKeep: 3,
                referencedDocuments: { _ in fixed }, contents: { try reads.read($0) })
        }

        func manifest(of archive: URL) throws -> BackupManifest {
            try JSONDecoder().decode(
                BackupManifest.self,
                from: try Data(contentsOf: archive.appendingPathComponent(BackupManifest.filename)))
        }

        func cleanUp() { try? FileManager.default.removeItem(at: root) }
    }
    private final class DocumentReads: @unchecked Sendable {
        struct Taken {
            let timesEachWasRead: [Int]
            let bytes: Int
        }

        private let lock = NSLock()
        private var times: [String: Int] = [:]
        private var bytes = 0

        func read(_ url: URL) throws -> Data {
            let data = try Data(contentsOf: url)
            if url.path.contains("/documents/") {
                lock.withLock {
                    times[url.lastPathComponent, default: 0] += 1
                    bytes += data.count
                }
            }
            return data
        }

        func taken() -> Taken {
            lock.withLock {
                defer { (times, bytes) = ([:], 0) }
                return Taken(timesEachWasRead: Array(times.values), bytes: bytes)
            }
        }
    }
}
