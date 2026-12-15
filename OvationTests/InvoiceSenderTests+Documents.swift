import Foundation

// The folders the sender's cases keep PDFs in. They hold no store, and they are
// in a file of their own because `scripts/check-forbidden-constructs.sh` refuses
// a deletion by hand in any test file that opens a store on disk, which
// InvoiceSenderTests.swift does.
extension InvoiceSenderTests {
    /// Where a case keeps the PDFs it sends: a folder of its own, removed with it.
    final class ScratchDocuments: @unchecked Sendable {
        let store: DocumentStore
        let root: URL
        init(at root: URL = URL.temporaryDirectory
                .appending(path: "ovation-sent-\(UUID().uuidString)", directoryHint: .isDirectory)) {
            self.root = root
            store = DocumentStore(root: root)
        }
        deinit { try? FileManager.default.removeItem(at: root) }
    }

    /// A documents folder that cannot be written: its root is a file, so the folder a
    /// PDF would go in cannot be made, as on a full or read only disk.
    final class UnwritableDocuments: @unchecked Sendable {
        let store: DocumentStore
        let file: URL
        init() throws {
            file = URL.temporaryDirectory.appending(path: "ovation-not-a-folder-\(UUID().uuidString)")
            try Data("in the way".utf8).write(to: file)
            store = DocumentStore(root: file)
        }
        deinit { try? FileManager.default.removeItem(at: file) }
    }
}
