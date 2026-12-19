import SwiftData
import SwiftUI
import Testing
import ViewInspector
@testable import Ovation

/// ovation#1053, PRD 11r and 11s. A draft's shoots and written lines changed the way
/// Dan changes them: the draft opened from its row, Remove and Change pressed on its
/// own screen, and each answer written by the real writer to a real store.
///
/// IT STARTS AT `RootView`, for the reason `CorrectionScreenTests` gives: the writer
/// travels from the app through `RootView` and `ShellView` as a closure, and a layer
/// that forgets it draws a draft with nothing to press.
@MainActor
@Suite(.timeLimit(.minutes(1)), .leavesNoWindow)
struct DraftShootScreenTests {

    private static let noon = Date(timeIntervalSince1970: 1_791_302_400)  // 6 Oct 2026
    private static let today = BusinessDate.stamping(noon)

    /// An unsent draft for the concert and the next day's matinee, which came from a
    /// booking, with Gallery prints and Album design.
    struct World {
        let container: ModelContainer
        let invoice: Invoice
        var id: PersistentIdentifier { invoice.persistentModelID }

        init() throws {
            container = try OvationSchema.container(inMemory: true)
            let context = ModelContext(container)
            let client = Client(name: "Cedar Hill Youth Orchestra", taxStatus: .notExempt)
            context.insert(client)
            invoice = Invoice(client: client, kind: .photography,
                              invoiceDate: try #require(BusinessCalendar.day(forKey: "2026-08-29")),
                              hourlyRate: Money(dollars: 250), taxRate: .newYorkCity, createdOn: nil)
            invoice.dueDate = try #require(BusinessCalendar.day(forKey: "2026-09-12"))
            context.insert(invoice)
            for (name, day, from, until) in [("Side by Side concert", "2026-08-29", "19:00", "21:00"),
                                             ("Side by Side matinee", "2026-08-30", "14:00", "16:00")] {
                let shoot = Shoot(name: name, when: .dayOnly(try #require(BusinessCalendar.day(forKey: day))),
                                  venue: "Cedar Hill Arts Center")
                shoot.shotFrom = ClockTime(from)
                shoot.shotUntil = ClockTime(until)
                invoice.add(shoot)
                invoice.add(LineItem.hourly(hours: Hours(whole: 2), at: Money(dollars: 250),
                                            describedAs: "Photography", for: shoot))
            }
            invoice.orderedShoots.last?.bookingKey = UUID().uuidString
            invoice.add(LineItem.flat(Money(dollars: 60), describedAs: "Gallery prints"))
            invoice.add(LineItem.flat(Money(dollars: 75), describedAs: "Album design"))
            try context.save()
        }

        func invoices() throws -> [Invoice] {
            try ModelContext(container).fetch(FetchDescriptor<Invoice>())
        }
    }

    private static func window(_ world: World) -> RootView {
        let store = ProblemsStore(journal: InMemoryProblemsJournal())
        let blocking = Client(name: "Client 0", taxStatus: .neverRecorded)
        blocking.setEmail("c0@example.example")
        let container = world.container
        return RootView(
            presenter: LaunchPresenter(store: store), store: store,
            roster: RosterPresenter(clients: [blocking], write: { _, _ in }),
            shell: ShellPresenter(selected: .invoices, rosterHasWork: { true }),
            invoices: InvoiceListPresenter(invoices: [world.invoice], heldMoney: [:], today: today),
            openInvoice: { id in
                let reader = ModelContext(container)
                guard let invoice = try? reader.fetch(FetchDescriptor<Invoice>())
                    .first(where: { $0.persistentModelID == id }) else { return nil }
                return InvoiceScreenPresenter(invoice: invoice, footer: .fixed, launch: .beforeAnyFixture,
                                              today: today, serviceTypes: [], documentsRoot: nil)
            },
            writeDraft: { invoice, change in
                await DraftChargesWriter.run(change, on: invoice, container: container, now: noon)
            },
            edits: InvoiceEditCommand())
    }

    /// What the hosted screen shows now, read again each time because the shell
    /// rebuilds the screen after every write.
    @MainActor
    final class Seen {
        var presenter: InvoiceScreenPresenter?
        var asking: AskingPanelContent?
        var linePanel: CorrectionLinePanel?
    }

    private static func look(at shell: ShellView) async throws -> Seen {
        let seen = Seen()
        var isOpen = false
        try await shell.inspection.inspect { view in
            isOpen = (try? view.find(InvoiceScreenView.self)) != nil
        }
        guard isOpen else { return seen }
        try await shell.screenInspection.inspect { screen in
            seen.presenter = try screen.actualView().presenter
            seen.asking = try? screen.find(AskingPanel.self).actualView().content
            seen.linePanel = try? screen.find(CorrectionLinePanel.self).actualView()
        }
        return seen
    }

    private static func wait(in shell: ShellView, until done: (Seen) -> Bool) async throws -> Seen {
        let clock = ContinuousClock()
        let deadline = clock.now.advanced(by: .seconds(5))
        var seen = try await look(at: shell)
        while !done(seen), clock.now < deadline {
            try await Task.sleep(nanoseconds: 10_000_000)
            seen = try await look(at: shell)
        }
        return seen
    }

    /// The window hosted with the draft opened from its row, as Dan opens it.
    private static func opened(_ world: World) async throws -> ShellView {
        let shell = try window(world).inspect().find(ShellView.self).actualView()
        ViewHosting.host(view: shell)
        let id = world.id
        try await shell.inspection.inspect { view in
            let list = try view.find(InvoiceListView.self).actualView()
            let open = try #require(list.open, "the list was given no way to open a row")
            open(id)
        }
        _ = try await wait(in: shell) { $0.presenter != nil }
        return shell
    }

    private static func press(spoken: String, in shell: ShellView) async throws {
        try await shell.screenInspection.inspect { view in
            try view.find(viewWithAccessibilityLabel: spoken).button().tap()
        }
    }

    private static func answer(_ word: String, in shell: ShellView) async throws {
        try await shell.inspection.inspect { view in
            try view.find(AskingPanel.self).find(button: word).tap()
        }
    }

    @Test("Remove on a draft's booked shoot asks about its booking, and Never bill it takes it off with its booking recorded as never billed")
    func neverBillIt() async throws {
        let world = try World()
        let shell = try await Self.opened(world)
        defer { ViewHosting.expel() }

        try await Self.press(spoken: "Remove Side by Side matinee", in: shell)
        let asked = try await Self.wait(in: shell) { $0.asking != nil }
        #expect(asked.asking?.title == "Remove Side by Side matinee, 30 Aug 2026?")
        #expect(asked.asking?.actions.map(\.word) == ["Keep it", "Bill it on its own invoice", "Never bill it"])
        #expect(try world.invoices().count == 1, "asking changed something")

        try await Self.answer("Never bill it", in: shell)
        let gone = try await Self.wait(in: shell) { $0.presenter?.shoots.count == 1 }

        #expect(gone.asking == nil)
        #expect(gone.presenter?.shoots.map(\.name) == ["Side by Side concert"])
        #expect(gone.presenter?.money.first { $0.label == "Total" }?.value == "691.36")
        let record = try #require(try world.invoices().first { $0.persistentModelID != world.id })
        guard case .deleted? = record.closure else {
            Issue.record("the booking is held on \(String(describing: record.closure)), not recorded as never billed")
            return
        }
        #expect(record.shoots.map(\.name) == ["Side by Side matinee"])
    }

    @Test("Bill it on its own invoice leaves a new unsent draft holding the booked shoot alone")
    func billItOnItsOwn() async throws {
        let world = try World()
        let shell = try await Self.opened(world)
        defer { ViewHosting.expel() }

        try await Self.press(spoken: "Remove Side by Side matinee", in: shell)
        _ = try await Self.wait(in: shell) { $0.asking != nil }
        try await Self.answer("Bill it on its own invoice", in: shell)
        _ = try await Self.wait(in: shell) { $0.presenter?.shoots.count == 1 }

        let own = try #require(try world.invoices().first { $0.persistentModelID != world.id })
        #expect(own.closure == nil)
        #expect(own.sentStatus == .notSent)
        #expect(own.shoots.map(\.name) == ["Side by Side matinee"])
        #expect(own.client?.name == "Cedar Hill Youth Orchestra")
    }

    @Test("Keep it keeps the booked shoot and writes nothing")
    func keepIt() async throws {
        let world = try World()
        let shell = try await Self.opened(world)
        defer { ViewHosting.expel() }

        try await Self.press(spoken: "Remove Side by Side matinee", in: shell)
        _ = try await Self.wait(in: shell) { $0.asking != nil }
        try await Self.answer("Keep it", in: shell)
        let kept = try await Self.wait(in: shell) { $0.asking == nil }

        #expect(kept.presenter?.shoots.count == 2)
        #expect(try world.invoices().count == 1)
    }

    @Test("Change on a draft's written line opens the line panel, and Remove the line takes it off the draft")
    func changeAWrittenLine() async throws {
        let world = try World()
        let shell = try await Self.opened(world)
        defer { ViewHosting.expel() }

        try await Self.press(spoken: "Change Gallery prints", in: shell)
        _ = try await Self.wait(in: shell) { $0.linePanel != nil }
        try await shell.screenInspection.inspect { view in
            try view.find(CorrectionLinePanel.self).find(button: "Remove the line").tap()
        }
        let gone = try await Self.wait(in: shell) { !($0.presenter?.lines.contains { $0.describes == "Gallery prints" } ?? true) }

        #expect(gone.linePanel == nil)
        let stored = try #require(try world.invoices().first)
        #expect(!stored.lineItems.contains { $0.summary == "Gallery prints" })
    }
}
