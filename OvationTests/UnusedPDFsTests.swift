import Foundation
import SwiftData
import Testing

/// ovation#1124. At launch, every PDF Ovation kept that nothing in its records uses
/// goes to the Trash, never deleted outright, and the problems list says how many.
/// A PDF a record names, one written in the last few minutes, and any file that is not
/// a PDF the way Ovation keeps one, all stay where they are.
///
/// THE TRASH IS A STAND IN in every case, a folder of the case's own, so nothing here
/// reaches the Trash of whoever runs the suite.
@MainActor
struct UnusedPDFsTests {

    private typealias ScratchDocuments = InvoiceSenderTests.ScratchDocuments

    private static let now = Date(timeIntervalSince1970: 1_796_000_000)
    /// Written long enough ago that no send can still be between keeping it and
    /// saving the record naming it.
    private static let anHourAgo = now.addingTimeInterval(-3_600)

    /// A stand in for the Trash: what was moved there, and whether it refuses.
    final class FakeTrash: @unchecked Sendable {
        struct Refused: Error {}
        let folder = URL.temporaryDirectory.appending(path: "ovation-fake-trash-\(UUID().uuidString)",
                                                      directoryHint: .isDirectory)
        var refuses = false
        private(set) var moved: [String] = []
        func move(_ url: URL) throws {
            guard !refuses else { throw Refused() }
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try FileManager.default.moveItem(at: url, to: folder.appending(path: url.lastPathComponent))
            moved.append(url.lastPathComponent)
        }
        deinit { try? FileManager.default.removeItem(at: folder) }
    }

    /// A store, a documents folder and a Trash for one case.
    @MainActor
    private struct World {
        let records: ModelContainer
        let documents = ScratchDocuments()
        let trash = FakeTrash()

        init() throws {
            records = try OvationSchema.container(inMemory: true)
        }

        /// A PDF kept as a send keeps one, last written at `written`.
        func keep(_ text: String, written: Date = UnusedPDFsTests.anHourAgo) throws -> DocumentReference {
            let reference = try documents.store.store(Data("%PDF-1.7 \(text)".utf8), extension: "pdf")
            try Self.date(try #require(documents.store.url(for: reference)), written)
            return reference
        }

        /// A file at `relativePath` in the documents folder that Ovation did not keep as a PDF.
        func place(_ relativePath: String) throws -> URL {
            let url = documents.root.appending(path: relativePath)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(),
                                                    withIntermediateDirectories: true)
            try Data("something else".utf8).write(to: url)
            try Self.date(url, UnusedPDFsTests.anHourAgo)
            return url
        }

        func name(_ reference: DocumentReference) throws {
            try TakeBackNamedPDFTests.save(.sentMessage, naming: reference, in: records)
        }

        func sweep(at now: Date = UnusedPDFsTests.now) async throws -> DocumentStore.Sweep {
            let gate = MoneyWriteGates.gate(for: records)
            let held = await gate.lock()
            defer { gate.unlock() }
            return try documents.store.trashUnnamedPDFs(
                namedIn: records, holding: held, writtenBefore: now.addingTimeInterval(-UnusedPDFs.recentWindow),
                trash: trash.move)
        }

        func isThere(_ reference: DocumentReference) -> Bool {
            documents.store.verify(reference) == .verified
        }

        private static func date(_ url: URL, _ written: Date) throws {
            try FileManager.default.setAttributes([.modificationDate: written], ofItemAtPath: url.path)
        }
    }

    // MARK: what goes and what stays

    @Test("a kept PDF no record names goes to the Trash, and one a record names stays")
    func anUnnamedPDFGoesToTheTrash() async throws {
        let world = try World()
        let named = try world.keep("named")
        let unnamed = try world.keep("unnamed")
        try world.name(named)

        let swept = try await world.sweep()

        #expect(swept == DocumentStore.Sweep(moved: 1, notMoved: 0))
        #expect(world.isThere(named), "the PDF a record names was moved")
        #expect(!world.isThere(unnamed), "the PDF no record names is still there")
        #expect(world.trash.moved == [(unnamed.relativePath as NSString).lastPathComponent])
    }

    @Test("a kept PDF any kind of record names stays", arguments: TakeBackNamedPDFTests.Namer.allCases)
    func aPDFAnyRecordNamesStays(_ namer: TakeBackNamedPDFTests.Namer) async throws {
        let world = try World()
        let named = try world.keep("named")
        try TakeBackNamedPDFTests.save(namer, naming: named, in: world.records)

        let swept = try await world.sweep()

        #expect(swept.moved == 0)
        #expect(world.isThere(named), "\(namer.rawValue) lost its PDF")
    }

    @Test("a PDF named only by a reminder or copy Gmail has not confirmed stays, since the client may hold it",
          arguments: [SentMessageKind.reminder, .copy])
    func aPDFAnUnconfirmedResendNamesStays(_ kind: SentMessageKind) async throws {
        let world = try World()
        try world.name(try world.keep("confirmed"))
        let awaiting = try world.keep("awaiting Gmail")
        let context = ModelContext(world.records)
        let invoice = try InvoiceFixtures.invoice("Ordinary", in: context)
        let row = SentMessage.awaitingGmail(kind, to: ["booker@client.example"], copied: [], since: Self.anHourAgo,
                                            subject: "Invoice 1123", threadAskedFor: nil, document: awaiting,
                                            figures: InvoiceSenderTests.pageFigures)
        context.insert(row)
        row.invoice = invoice
        try context.save()

        let swept = try await world.sweep()

        #expect(swept.moved == 0)
        #expect(world.isThere(awaiting), "the PDF an unconfirmed \(kind) names was moved")
    }

    @Test("a PDF written in the last few minutes stays, since a send may not have saved its record yet")
    func aRecentPDFStays() async throws {
        let world = try World()
        try world.name(try world.keep("named"))
        let recent = try world.keep("recent", written: Self.now.addingTimeInterval(-UnusedPDFs.recentWindow + 60))
        let older = try world.keep("older", written: Self.now.addingTimeInterval(-UnusedPDFs.recentWindow - 60))

        let swept = try await world.sweep()

        #expect(swept.moved == 1)
        #expect(world.isThere(recent), "a PDF written within the window was moved")
        #expect(!world.isThere(older))
    }

    /// A hash as a kept PDF's name carries one, in its own shard: "ab" then 62 more.
    nonisolated private static let digest: String = "ab" + String(repeating: "c", count: 62)

    /// Files in the documents folder that are not PDFs as Ovation keeps them.
    nonisolated static let notKeptPDFs: [String] = [
        "notes.txt",
        "ab/not-a-hash.pdf",
        "zz/" + String(repeating: "a", count: 64) + ".pdf",
        "ab/" + digest.uppercased() + ".pdf",
        "ab/" + digest + ".jpg",
        "ab/" + digest + ".pdf.download",
        "ab/cd/" + digest + ".pdf",
    ]

    @Test("a file that is not a PDF the way Ovation keeps one stays, though no record names it", arguments: notKeptPDFs)
    func anythingElseStays(_ relativePath: String) async throws {
        let world = try World()
        try world.name(try world.keep("named"))
        let other = try world.place(relativePath)

        let swept = try await world.sweep()

        #expect(swept.moved == 0)
        #expect(FileManager.default.fileExists(atPath: other.path), "\(relativePath) was moved")
    }

    @Test("a PDF the Trash refuses stays, and is counted as not moved")
    func aRefusedMoveIsCounted() async throws {
        let world = try World()
        try world.name(try world.keep("named"))
        let unnamed = try world.keep("unnamed")
        world.trash.refuses = true

        let swept = try await world.sweep()

        #expect(swept == DocumentStore.Sweep(moved: 0, notMoved: 1))
        #expect(world.isThere(unnamed))
    }

    // MARK: when nothing is moved at all

    @Test("a sweep whose gate taking was let go moves nothing and says so")
    func aSweepWithoutTheGateMovesNothing() async throws {
        let world = try World()
        let unnamed = try world.keep("unnamed")
        try world.name(try world.keep("named"))
        let gate = MoneyWriteGates.gate(for: world.records)
        let stale = await gate.lock()
        gate.unlock()
        // Taken again by another writer, so the gate is held, but not by `stale`.
        await gate.lock()
        defer { gate.unlock() }

        #expect(throws: DocumentStoreError.gateNotHeld(world.documents.root.path)) {
            try world.documents.store.trashUnnamedPDFs(namedIn: world.records, holding: stale,
                                                       writtenBefore: Self.now, trash: world.trash.move)
        }
        #expect(world.isThere(unnamed))
    }

    @Test("records that name no PDF at all, beside a folder holding some, move nothing and say so")
    func recordsNamingNothingMoveNothing() async throws {
        let world = try World()
        let first = try world.keep("first")
        let second = try world.keep("second")

        await #expect(throws: DocumentStoreError.recordsNameNoDocument(found: 2)) {
            try await world.sweep()
        }
        #expect(world.isThere(first) && world.isThere(second))
    }

    @Test("a shard that cannot be read is a folder that could not be looked in, never fewer PDFs")
    func anUnreadableShardIsNotFewerPDFs() async throws {
        let world = try World()
        try world.name(try world.keep("named"))
        let unnamed = try world.keep("unnamed")
        let shard = try #require(world.documents.store.url(for: unnamed)).deletingLastPathComponent()
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: shard.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: shard.path) }

        await #expect {
            try await world.sweep()
        } throws: { error in
            if case DocumentStoreError.couldNotLook = error { return true }
            return false
        }
        #expect(world.trash.moved.isEmpty)
    }

    @Test("a part of the folder that could not be read is said as its own reason")
    func anUnreadablePartIsSaid() async throws {
        let problems = Self.problems()

        await UnusedPDFs.sweep(run: { throw DocumentStoreError.couldNotLook("ab", "permission denied") },
                               problems: problems, now: Self.now)

        #expect(Self.open(.unusedPDFsLeft, in: problems).map(\.sentence) == [
            "Ovation could not look for PDFs that nothing in Ovation uses (part of its documents folder could "
                + "not be read), so it moved none to the Trash. It looks again at the next launch.",
        ])
    }

    @Test("no documents folder, with nothing named, is nothing to sweep")
    func noFolderAndNothingNamedIsNothing() async throws {
        let world = try World()

        #expect(try await world.sweep() == DocumentStore.Sweep(moved: 0, notMoved: 0))
    }

    @Test("no documents folder, while records name PDFs, is a folder that could not be looked in")
    func noFolderWithPDFsNamedThrows() async throws {
        let world = try World()
        try world.name(DocumentReference(relativePath: "ab/" + String(repeating: "a", count: 64) + ".pdf",
                                         sha256: "ab" + String(repeating: "a", count: 62), byteCount: 1))

        await #expect(throws: DocumentStoreError.rootUnavailable(world.documents.root.path)) {
            try await world.sweep()
        }
    }

    // MARK: what the problems list says

    private static func problems() -> ProblemsStore { ProblemsStore(journal: InMemoryProblemsJournal()) }

    private static func open(_ kind: ProblemKind, in problems: ProblemsStore) -> [Problem] {
        problems.open.filter { $0.kind == kind }
    }

    @Test("a launch that moved PDFs says how many went to the Trash, and names no file")
    func movedPDFsAreCounted() async throws {
        let world = try World()
        try world.name(try world.keep("named"))
        let unnamed = [try world.keep("one"), try world.keep("two")]
        let problems = Self.problems()

        await UnusedPDFs.sweep(over: world.records, documentsRoot: world.documents.root, problems: problems,
                               now: Self.now, trash: world.trash.move)

        let raised = Self.open(.unusedPDFsTrashed, in: problems)
        #expect(raised.map(\.sentence) == [
            "Ovation moved 2 PDFs that nothing in Ovation uses from its documents folder to the Trash. "
                + "They stay there until the Trash is emptied.",
        ])
        for reference in unnamed {
            #expect(!(raised.first?.sentence.contains(reference.sha256) ?? true), "the problem names a file")
        }
        #expect(Self.open(.unusedPDFsLeft, in: problems).isEmpty)
    }

    @Test("one PDF moved is said in the singular")
    func oneMovedPDFIsSingular() {
        #expect(UnusedPDFs.trashedSentence(1)
                == "Ovation moved 1 PDF that nothing in Ovation uses from its documents folder to the Trash. "
                + "It stays there until the Trash is emptied.")
    }

    @Test("a launch that moved nothing raises nothing")
    func nothingMovedRaisesNothing() async throws {
        let world = try World()
        try world.name(try world.keep("named"))
        let problems = Self.problems()

        await UnusedPDFs.sweep(over: world.records, documentsRoot: world.documents.root, problems: problems,
                               now: Self.now, trash: world.trash.move)

        #expect(problems.open.isEmpty)
    }

    @Test("a look that could not be made is its own problem, and a later clean launch clears it")
    func aFailedLookIsRaisedThenCleared() async throws {
        let problems = Self.problems()

        await UnusedPDFs.sweep(run: { throw DocumentStoreError.rootUnavailable("/somewhere") },
                               problems: problems, now: Self.now)

        #expect(Self.open(.unusedPDFsLeft, in: problems).map(\.sentence) == [
            "Ovation could not look for PDFs that nothing in Ovation uses (its documents folder is not there), "
                + "so it moved none to the Trash. It looks again at the next launch.",
        ])
        #expect(Self.open(.unusedPDFsTrashed, in: problems).isEmpty)

        await UnusedPDFs.sweep(run: { DocumentStore.Sweep(moved: 0, notMoved: 0) }, problems: problems,
                               now: Self.now.addingTimeInterval(60))

        #expect(Self.open(.unusedPDFsLeft, in: problems).isEmpty)
    }

    @Test("records that name no PDF are said as their own reason")
    func recordsNamingNothingAreSaid() async throws {
        let problems = Self.problems()

        await UnusedPDFs.sweep(run: { throw DocumentStoreError.recordsNameNoDocument(found: 4) },
                               problems: problems, now: Self.now)

        #expect(Self.open(.unusedPDFsLeft, in: problems).map(\.sentence) == [
            "Nothing in Ovation uses any PDF, yet its documents folder holds 4 PDFs, so Ovation moved none to the "
                + "Trash in case its records are not the ones those PDFs belong to. It looks again at the next launch.",
        ])
    }

    @Test("records that name no PDF, beside one kept PDF, say it in the singular")
    func recordsNamingNothingBesideOnePDFAreSaid() async throws {
        let problems = Self.problems()

        await UnusedPDFs.sweep(run: { throw DocumentStoreError.recordsNameNoDocument(found: 1) },
                               problems: problems, now: Self.now)

        #expect(Self.open(.unusedPDFsLeft, in: problems).map(\.sentence) == [
            "Nothing in Ovation uses any PDF, yet its documents folder holds 1 PDF, so Ovation moved none to the "
                + "Trash in case its records are not the one that PDF belongs to. It looks again at the next launch.",
        ])
    }

    @Test("PDFs the Trash refused are said apart from those it took")
    func refusedMovesAreSaidApart() async throws {
        let problems = Self.problems()

        await UnusedPDFs.sweep(run: { DocumentStore.Sweep(moved: 3, notMoved: 2) }, problems: problems,
                               now: Self.now)

        #expect(Self.open(.unusedPDFsTrashed, in: problems).count == 1)
        #expect(Self.open(.unusedPDFsLeft, in: problems).map(\.sentence) == [
            "Ovation could not move 2 PDFs that nothing in Ovation uses to the Trash, so they are still in its "
                + "documents folder. It tries again at the next launch.",
        ])
    }

    @Test("a report of PDFs moved closes once read, and each kind has a name in the foot")
    func theReportClosesOnceRead() {
        #expect(ProblemKind.unusedPDFsTrashed.closesOnceRead)
        #expect(!ProblemKind.unusedPDFsLeft.closesOnceRead)
        #expect(ProblemKind.shortNames[.unusedPDFsTrashed] != nil)
        #expect(ProblemKind.shortNames[.unusedPDFsLeft] != nil)
    }
}
