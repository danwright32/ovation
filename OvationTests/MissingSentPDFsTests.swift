import Foundation
import SwiftData
import Testing

/// ovation#1119. At launch, every sent message whose kept PDF is gone from the
/// documents folder is named in one problem, which clears itself once none is; and a
/// folder that could not be looked in is a problem of its own, never taken for every
/// PDF missing or for none.
@MainActor
struct MissingSentPDFsTests {

    private typealias ScratchDocuments = InvoiceSenderTests.ScratchDocuments

    private static let now = Date(timeIntervalSince1970: 1_796_000_000)
    private static let firstSent = BusinessCalendar.day(forKey: "2026-12-01")!.instant
    private static let reminded = BusinessCalendar.day(forKey: "2026-12-03")!.instant

    /// One sent invoice, numbered 1123, with its first send and a reminder, each
    /// naming a PDF kept in `documents`; the reminder's is removed where asked.
    @MainActor
    private struct World {
        let records: ModelContainer
        let documents: ScratchDocuments
        let first: DocumentReference
        let reminder: DocumentReference

        init(removingTheReminders removed: Bool) throws {
            records = try OvationSchema.container(inMemory: true)
            documents = ScratchDocuments()
            first = try documents.store.store(Data("%PDF-1.7 as first sent".utf8), extension: "pdf")
            reminder = try documents.store.store(Data("%PDF-1.7 as reminded".utf8), extension: "pdf")
            let context = ModelContext(records)
            let invoice = try InvoiceFixtures.invoice("Ordinary", in: context)
            invoice.number = 1_123
            for (kind, at, document) in [(SentMessageKind.invoice, firstSent, first),
                                         (.reminder, reminded, reminder)] {
                let message = SentMessage(kind: kind, recipients: ["booker@client.example"], copied: [], sentAt: at,
                                          subject: "Invoice 1123", gmailThreadID: nil, messageID: nil, gmailMessageID: nil,
                                          document: document, figures: nil)
                context.insert(message)
                message.invoice = invoice
            }
            try context.save()
            if removed { try remove(reminder) }
        }

        func remove(_ reference: DocumentReference) throws {
            let url = try #require(documents.store.url(for: reference))
            try FileManager.default.removeItem(at: url)
        }

        func check(_ problems: ProblemsStore) async {
            await MissingSentPDFs.check(over: records, documentsRoot: documents.root, problems: problems,
                                        now: MissingSentPDFsTests.now)
        }
    }

    private static func problems() -> ProblemsStore { ProblemsStore(journal: InMemoryProblemsJournal()) }

    private static func open(_ kind: ProblemKind, in problems: ProblemsStore) -> [Problem] {
        problems.open.filter { $0.kind == kind }
    }

    @Test("a sent message whose PDF is gone is named in one problem, by its invoice and which send")
    func aMissingPDFIsRaised() async throws {
        let world = try World(removingTheReminders: true)
        let problems = Self.problems()

        await world.check(problems)

        let raised = Self.open(.sentPDFsMissing, in: problems)
        #expect(raised.count == 1)
        #expect(raised.first?.sentence
                == "The PDF kept of the reminder for invoice 1123, sent 3 Dec 2026, is missing from Ovation's documents folder.")
        #expect(Self.open(.sentPDFsUnchecked, in: problems).isEmpty)
    }

    @Test("every sent message whose PDF is gone is named in the one problem, oldest first")
    func everyMissingPDFIsNamed() async throws {
        let world = try World(removingTheReminders: true)
        try world.remove(world.first)
        let problems = Self.problems()

        await world.check(problems)

        let raised = Self.open(.sentPDFsMissing, in: problems)
        #expect(raised.count == 1)
        #expect(raised.first?.sentence
                == "The PDFs kept of 2 sends are missing from Ovation's documents folder: invoice 1123, sent 1 Dec 2026; "
                    + "the reminder for invoice 1123, sent 3 Dec 2026.")
    }

    @Test("sends missing their PDF on the same day are named in one order whatever order the store gives them")
    func sameDaySendsReadInOneOrder() {
        let day = BusinessCalendar.day(forKey: "2026-12-03")!
        let sends = [MissingSentPDFs.Missing(number: 1_124, kind: .invoice, sentOn: day),
                     MissingSentPDFs.Missing(number: 1_123, kind: .reminder, sentOn: day),
                     MissingSentPDFs.Missing(number: 1_123, kind: .invoice, sentOn: day)]

        #expect(MissingSentPDFs.oldestFirst(sends) == MissingSentPDFs.oldestFirst(sends.reversed()))
    }

    @Test("nothing is raised while every sent message's PDF is there")
    func nothingMissingRaisesNothing() async throws {
        let world = try World(removingTheReminders: false)
        let problems = Self.problems()

        await world.check(problems)

        #expect(problems.open.isEmpty)
    }

    @Test("the problem clears itself at the launch that finds every PDF back")
    func theProblemClearsItself() async throws {
        let world = try World(removingTheReminders: true)
        let problems = Self.problems()
        await world.check(problems)
        #expect(Self.open(.sentPDFsMissing, in: problems).count == 1)

        _ = try world.documents.store.store(Data("%PDF-1.7 as reminded".utf8), extension: "pdf")
        await world.check(problems)

        #expect(Self.open(.sentPDFsMissing, in: problems).isEmpty)
        #expect(problems.all.contains { $0.kind == .sentPDFsMissing && $0.resolvedAt != nil })
    }

    @Test("a problem already read about the same sends is counted again and stays read")
    func theSameMissingPDFsStayRead() async throws {
        let world = try World(removingTheReminders: true)
        let problems = Self.problems()
        await world.check(problems)
        let raised = try #require(Self.open(.sentPDFsMissing, in: problems).first)
        problems.acknowledge(raised.id, now: Self.now)

        await world.check(problems)

        let again = try #require(Self.open(.sentPDFsMissing, in: problems).first)
        #expect(again.occurrences == 2)
        #expect(again.acknowledgedAt != nil)
    }

    @Test("a problem already read is shown again once it names different sends")
    func differentMissingPDFsAreShownAgain() async throws {
        let world = try World(removingTheReminders: true)
        let problems = Self.problems()
        await world.check(problems)
        let raised = try #require(Self.open(.sentPDFsMissing, in: problems).first)
        problems.acknowledge(raised.id, now: Self.now)

        // The first send's PDF goes missing too, so the sentence names two sends.
        try world.remove(world.first)
        await world.check(problems)

        let again = try #require(Self.open(.sentPDFsMissing, in: problems).first)
        #expect(again.sentence != raised.sentence)
        #expect(again.acknowledgedAt == nil)
    }

    @Test("a folder that cannot be looked in is its own problem, and the missing one stays as it was")
    func anUnreadableFolderIsItsOwnProblem() async throws {
        let world = try World(removingTheReminders: true)
        let problems = Self.problems()
        await world.check(problems)
        #expect(Self.open(.sentPDFsMissing, in: problems).count == 1)

        // Every PDF is put back, and then its folder can no longer be searched.
        _ = try world.documents.store.store(Data("%PDF-1.7 as reminded".utf8), extension: "pdf")
        let folder = try #require(world.documents.store.url(for: world.reminder)).deletingLastPathComponent()
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: folder.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: folder.path) }
        await world.check(problems)

        let unchecked = Self.open(.sentPDFsUnchecked, in: problems)
        #expect(unchecked.count == 1)
        #expect(unchecked.first?.sentence.hasPrefix(
            "Ovation could not check the PDFs kept of sent invoices (") == true)
        #expect(unchecked.first?.sentence.hasSuffix(
            "), so it cannot say whether any is missing. It looks again at the next launch.") == true)
        #expect(Self.open(.sentPDFsMissing, in: problems).count == 1, "an unread folder cleared the missing PDF")
    }

    @Test("a documents folder that is not there is said, not taken for every PDF missing")
    func anAbsentFolderIsNotEveryPDFMissing() async throws {
        let world = try World(removingTheReminders: false)
        try FileManager.default.removeItem(at: world.documents.root)
        let problems = Self.problems()

        await world.check(problems)

        #expect(Self.open(.sentPDFsUnchecked, in: problems).count == 1)
        #expect(Self.open(.sentPDFsMissing, in: problems).isEmpty)
    }

    /// READ FROM THE SOURCE, because the launch runs inside the app's own scene, which
    /// this target does not build. It says the call is there, before any screen has
    /// the store and under the live documents folder; the tests above say what it does.
    @Test("the launch looks for missing sent PDFs once the store has opened, in the live documents folder")
    func theLaunchLooks() throws {
        let app = URL(fileURLWithPath: "\(#filePath)")
            .deletingLastPathComponent().deletingLastPathComponent()
            .appending(path: "Ovation/App/OvationApp.swift")
        let source = try String(contentsOf: app, encoding: .utf8)
        let opened = try #require(source.range(of: "if let container = openedStore.container {"),
                                  "the launch's opened store branch was not found")
        let firstScreen = try #require(source.range(of: "rosterPair = RosterLaunch.presenters(",
                                                    range: opened.upperBound..<source.endIndex))
        let launch = source[opened.upperBound..<firstScreen.lowerBound]
        #expect(launch.contains("if let documentsRoot = DocumentStore.liveRoot() {"))
        #expect(launch.contains("await MissingSentPDFs.check(over: container, documentsRoot: documentsRoot, problems: store,"),
                "the launch does not look for missing sent PDFs before the first screen has the store")
    }

    @Test("a later look that can read the folder clears the problem saying it could not")
    func aLaterLookClearsTheUncheckedProblem() async throws {
        let world = try World(removingTheReminders: false)
        let moved = world.documents.root.deletingLastPathComponent()
            .appending(path: "moved-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.moveItem(at: world.documents.root, to: moved)
        let problems = Self.problems()
        await world.check(problems)
        #expect(Self.open(.sentPDFsUnchecked, in: problems).count == 1)

        try FileManager.default.moveItem(at: moved, to: world.documents.root)
        await world.check(problems)

        #expect(problems.open.isEmpty)
    }
}
