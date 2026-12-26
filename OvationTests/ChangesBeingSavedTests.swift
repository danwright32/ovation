import SwiftData
import Testing

@MainActor
@Suite(.timeLimit(.minutes(1)))
struct ChangesBeingSavedTests {

    private final class Log { var said: [String] = [] }

    private let container: ModelContainer
    private let first: PersistentIdentifier
    private let second: PersistentIdentifier

    init() throws {
        container = try OvationSchema.container(inMemory: true)
        let context = ModelContext(container)
        let clients = [Client(name: "Cedar Hill", taxStatus: .notExempt), Client(name: "Rowan Hall", taxStatus: .notExempt)]
        clients.forEach(context.insert)
        try context.save()
        first = clients[0].persistentModelID
        second = clients[1].persistentModelID
    }

    @Test("two changes to one invoice are saved in the order they were made, the second only once the first is done")
    func inOrder() async {
        let changes = ChangesBeingSaved()
        let log = Log()
        let (gate, open) = AsyncStream.makeStream(of: Void.self)
        changes.save(on: first) {
            log.said.append("first starts")
            for await _ in gate { break }
            log.said.append("first ends")
            return nil
        }
        changes.save(on: first) {
            log.said.append("second")
            return nil
        }
        #expect(changes.made(on: first) == 2)
        while log.said.isEmpty { await Task.yield() }
        for _ in 0..<50 { await Task.yield() }
        #expect(log.said == ["first starts"])

        open.yield()
        #expect(await changes.refusal(on: first, after: 0) == nil)

        #expect(log.said == ["first starts", "first ends", "second"])
        #expect(changes.saved(on: first) == 2)
    }

    @Test("a change still being saved on one invoice holds nothing on another")
    func eachInvoiceOnItsOwn() async {
        let changes = ChangesBeingSaved()
        let (gate, open) = AsyncStream.makeStream(of: Void.self)
        changes.save(on: first) {
            for await _ in gate { break }
            return "refused on the first"
        }
        changes.save(on: second) { nil }

        #expect(await changes.refusal(on: second, after: 0) == nil)
        #expect(changes.saved(on: second) == 1)
        #expect(changes.saved(on: first) == 0)

        open.yield()
        #expect(await changes.refusal(on: first, after: 0) == "refused on the first")
    }

    @Test("a refusal is told to whoever counted before it, whatever saves after it, and to nobody who counted after")
    func aRefusal() async {
        let changes = ChangesBeingSaved()
        changes.save(on: first) { "the first was refused" }
        changes.save(on: first) { nil }
        #expect(await changes.refusal(on: first, after: 0) == "the first was refused")

        let counted = changes.made(on: first)
        #expect(await changes.refusal(on: first, after: counted) == nil)
        changes.save(on: first) { "the third was refused" }
        #expect(await changes.refusal(on: first, after: counted) == "the third was refused")
    }

    @Test("a refusal that lands while a press is down is told to that press, once, and one told before it began is not")
    func aPressReadsWhatWasRefusedSinceItBegan() async {
        let changes = ChangesBeingSaved()
        changes.save(on: first) { "refused before" }
        await changes.allSaved()
        changes.aPressBegins()
        #expect(await changes.refusal(on: first, after: changes.savedAsThePressBegan(on: first)) == nil)

        changes.save(on: first) { "refused while it was down" }
        changes.save(on: second) { "refused on another invoice" }
        await changes.allSaved()

        #expect(await changes.refusal(on: first, after: changes.savedAsThePressBegan(on: first)) == "refused while it was down")
        #expect(await changes.refusal(on: first, after: changes.savedAsThePressBegan(on: first)) == nil)
        #expect(await changes.refusal(on: second, after: changes.savedAsThePressBegan(on: second)) == "refused on another invoice")
    }

    @Test("nothing is saved onto an invoice once it is deleted, and another invoice is still saved")
    func nothingIsSavedOntoADeletedInvoice() async {
        let changes = ChangesBeingSaved()
        var saved: [String] = []
        changes.wasDeleted(first)
        changes.save(on: first) { saved.append("first"); return "there is no such invoice" }
        changes.save(on: second) { saved.append("second"); return nil }
        await changes.allSaved()

        #expect(saved == ["second"])
        #expect(changes.made(on: first) == 0)
        #expect(!changes.wereRefused(after: [:]))
    }

    @Test("a change made while another is waited for is waited for too, and the count of changes made is never set back")
    func aChangeDuringTheWait() async {
        let changes = ChangesBeingSaved()
        let log = Log()
        let invoice = first
        changes.save(on: invoice) {
            changes.save(on: invoice) {
                log.said.append("made during the wait")
                return nil
            }
            return nil
        }

        #expect(await changes.refusal(on: invoice, after: 0) == nil)

        #expect(log.said == ["made during the wait"])
        #expect(changes.made(on: invoice) == 2)
        #expect(changes.made(on: second) == 0)
    }
}
