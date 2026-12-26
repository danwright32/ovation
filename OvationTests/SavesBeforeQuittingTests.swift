import SwiftData
import Testing

@MainActor
@Suite(.timeLimit(.minutes(1)))
struct SavesBeforeQuittingTests {

    private let container: ModelContainer
    private let first: PersistentIdentifier
    private let second: PersistentIdentifier
    private let changes = ChangesBeingSaved()

    init() throws {
        container = try OvationSchema.container(inMemory: true)
        let context = ModelContext(container)
        let clients = [Client(name: "Cedar Hill", taxStatus: .notExempt), Client(name: "Rowan Hall", taxStatus: .notExempt)]
        clients.forEach(context.insert)
        try context.save()
        first = clients[0].persistentModelID
        second = clients[1].persistentModelID
    }

    private func quitting(longest: Double = 30) -> SavesBeforeQuitting {
        let quitting = SavesBeforeQuitting(longest: longest)
        quitting.changes = changes
        return quitting
    }

    private static func answer(_ quitting: SavesBeforeQuitting) async -> Bool {
        await withCheckedContinuation { answered in
            let reply = quitting.asked { answered.resume(returning: $0) }
            switch reply {
            case .terminateLater: break
            default: answered.resume(returning: reply == .terminateNow)
            }
        }
    }

    @Test("with nothing being saved Ovation quits at once, whether or not an invoice was ever open")
    func nothingToSave() async {
        #expect(SavesBeforeQuitting().asked { _ in } == .terminateNow)
        changes.save(on: first) { "refused long ago" }
        _ = await changes.refusal(on: first, after: 0)
        #expect(quitting().asked { _ in } == .terminateNow)
    }

    @Test("what is typed is saved as Ovation is asked to quit, and it quits once every invoice's changes are saved")
    func everyInvoiceIsWaitedFor() async {
        let quitting = quitting()
        var saved: [String] = []
        let typed = quitting.leaving.sink { [changes, first, second] in
            changes.save(on: first) { saved.append("first"); return nil }
            changes.save(on: second) { await Task.yield(); saved.append("second"); return nil }
        }
        defer { typed.cancel() }

        #expect(await Self.answer(quitting))

        #expect(saved.sorted() == ["first", "second"])
    }

    @Test("a change refused on any invoice keeps Ovation open, once")
    func aRefusalKeepsItOpen() async {
        let quitting = quitting()
        changes.save(on: first) { nil }
        changes.save(on: second) { "refused" }

        #expect(await !Self.answer(quitting))
        #expect(await Self.answer(quitting))
    }

    @Test("a change that never answers holds Ovation open no longer than the limit, and one already refused still keeps it open",
          arguments: [false, true])
    func aSaveThatNeverAnswers(_ anotherIsRefused: Bool) async {
        let quitting = quitting(longest: 0.05)
        let (never, end) = AsyncStream.makeStream(of: Void.self)
        defer { end.finish() }
        changes.save(on: first) {
            for await _ in never {}
            return nil
        }
        if anotherIsRefused { changes.save(on: second) { "refused" } }

        #expect(await Self.answer(quitting) == !anotherIsRefused)
    }

    @Test("a change refused between the window closing and Ovation being asked to quit keeps it open")
    func aRefusalAsTheWindowCloses() async {
        let quitting = quitting()
        quitting.theWindowIsClosing()
        changes.save(on: first) { "refused" }
        _ = await changes.refusal(on: first, after: 0)

        #expect(await !Self.answer(quitting))
        #expect(await Self.answer(quitting))
    }
}
