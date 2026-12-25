import AppKit
import SwiftData
import SwiftUI
import Testing
import ViewInspector
@testable import Ovation

@MainActor
@Suite(.timeLimit(.minutes(1)), .leavesNoWindow)
struct ClientPageMoneyTests {

    static let noon = Date(timeIntervalSince1970: 1_794_531_600)
    static let today = BusinessDate.stamping(noon)

    struct World {
        let container: ModelContainer
        let deleted: PersistentIdentifier
        let names: [String: UUID]

        func presenter() throws -> ClientsPresenter {
            ClientsPresenter(clients: try ModelContext(container).fetch(FetchDescriptor<Client>()))
        }

        func page(_ name: String = "Gallowmere Brass Band") throws -> ClientsPresenter.Page {
            let id = try #require(names[name])
            return try #require(try presenter().pages[id])
        }

        func payments() throws -> [Payment] {
            try ModelContext(container).fetch(FetchDescriptor<Payment>())
        }
    }

    static func world() throws -> World {
        let container = try OvationSchema.container(inMemory: true)
        let context = ModelContext(container)
        let gallowmere = Client(name: "Gallowmere Brass Band", taxStatus: .exempt)
        gallowmere.setEmail("band@gallowmere.example")
        let kestrel = Client(name: "Kestrel Lane Quartet", taxStatus: .exempt)
        kestrel.setEmail("quartet@kestrel.example")
        context.insert(gallowmere)
        context.insert(kestrel)
        context.insert(Payment(client: kestrel, amount: Money(dollars: 300), method: .zelle, receivedOn: today))
        func day(_ key: String) throws -> BusinessDate { try #require(BusinessCalendar.day(forKey: key)) }
        for (number, name, key, dollars) in [(1_129, "Harvest festival", "2026-10-24", 750),
                                             (1_118, "Summer proms", "2026-07-11", 1_250)] {
            let invoice = Invoice(client: gallowmere, kind: .photography, invoiceDate: try day(key),
                                  hourlyRate: Money(dollars: 250), taxRate: .newYorkCity, createdOn: nil)
            context.insert(invoice)
            invoice.number = Int64(number)
            let shoot = Shoot(name: name, when: .dayOnly(try day(key)), venue: nil)
            shoot.shotFrom = ClockTime("19:00")
            shoot.shotUntil = ClockTime("20:00")
            invoice.add(shoot)
            invoice.add(LineItem.flat(Money(dollars: Int64(dollars)), describedAs: name))
            invoice.recordSendState(.sent(route: .ovationSentIt, at: noon))
        }
        let shootDay = try day("2026-10-03")
        let deleted = Invoice.draft(for: gallowmere, kind: .fromABooking, workDay: shootDay,
                                    at: Money(dollars: 250), createdOn: shootDay)
        context.insert(deleted)
        let shoot = Shoot(name: "Autumn brass weekend", when: .dayOnly(shootDay), venue: "Mill Hall")
        shoot.bookingKey = UUID().uuidString
        deleted.add(shoot)
        deleted.closure = .deleted(on: today, reason: "")
        try context.save()
        return World(container: container, deleted: deleted.persistentModelID,
                     names: [gallowmere.name: gallowmere.id, kestrel.name: kestrel.id])
    }

    private static func text(in view: some View) throws -> [String] {
        try view.inspect().findAll(ViewType.Text.self).compactMap { try? $0.string() }
    }

    private static func eventually(_ holds: () async throws -> Bool) async throws -> Bool {
        for _ in 0..<500 {
            if try await holds() { return true }
            try await Task.sleep(nanoseconds: 5_000_000)
        }
        return try await holds()
    }

    @MainActor
    final class Held {
        private(set) var entries: [PaymentEntry] = []
        private(set) var clients: [PersistentIdentifier] = []
        private(set) var drafted: [PersistentIdentifier] = []
        private var answer: CheckedContinuation<String?, Never>?

        func deposit(_ client: PersistentIdentifier, _ entry: PaymentEntry) async -> String? {
            clients.append(client)
            entries.append(entry)
            return await withCheckedContinuation { answer = $0 }
        }

        func draft(_ invoice: PersistentIdentifier) async -> String? {
            drafted.append(invoice)
            return await withCheckedContinuation { answer = $0 }
        }

        var isOut: Bool { answer != nil }

        func answers(_ refusal: String?) {
            answer?.resume(returning: refusal)
            answer = nil
        }
    }

    @Test("Record a payment stands beside every client's name, holding money or not, and is handed that client",
          arguments: ["Gallowmere Brass Band", "Kestrel Lane Quartet"])
    func recordStandsBesideTheName(name: String) throws {
        let world = try Self.world()
        var pressed: [String] = []
        let view = ClientsView(presenter: try world.presenter(), selected: .constant(world.names[name]),
                               recordPayment: { pressed.append($0.name) })

        let words = try view.inspect().findAll(ViewType.Button.self).filter {
            (try? $0.labelView().text().string()) == "Record a payment"
        }
        #expect(words.count == 1)
        try words.first?.tap()
        #expect(pressed == [name])
    }

    @Test("with nothing that can record one, no Record a payment is drawn on a client's page")
    func withNoWriterThereIsNoWord() throws {
        let world = try Self.world()
        let view = ClientsView(presenter: try world.presenter(), selected: .constant(nil))
        let drawn = try Self.text(in: view)
        #expect(drawn.contains("Gallowmere Brass Band") && !drawn.contains("Record a payment"))
    }

    private static func shell(_ world: World, held: Held, newInvoice: NewInvoiceCommand? = nil) throws -> ShellView {
        let store = ProblemsStore(journal: InMemoryProblemsJournal())
        let blocking = Client(name: "Client 0", taxStatus: .neverRecorded)
        blocking.setEmail("c0@example.example")
        let root = RootView(
            presenter: LaunchPresenter(store: store), store: store, now: { noon },
            roster: RosterPresenter(clients: [blocking], write: { _, _ in }),
            shell: ShellPresenter(selected: .clients, rosterHasWork: { true }),
            invoices: InvoiceListPresenter(invoices: [], heldMoney: [:], today: today,
                                           sendsUnderWay: [], foundNotRecorded: []),
            clients: try world.presenter(),
            writeDeposit: { await held.deposit($0, $1) },
            writeDraftAgain: { await held.draft($0) },
            newInvoice: newInvoice)
        return try root.inspect().find(ShellView.self).actualView()
    }

    private static func clients(in shell: ShellView) async throws -> ClientsView {
        var found: ClientsView?
        try await shell.inspection.inspect { found = try $0.find(ClientsView.self).actualView() }
        return try #require(found)
    }

    private static func sheet(in shell: ShellView) async throws -> PaymentSheet? {
        var found: PaymentSheet?
        try await shell.inspection.inspect { found = try? $0.find(PaymentSheet.self).actualView() }
        return found
    }

    private static func foot(in shell: ShellView) async throws -> String? {
        var said: String?
        try await shell.inspection.inspect {
            said = try? $0.find(viewWithAccessibilityIdentifier: ShellView.clientsPageFootID).text().string()
        }
        return said
    }

    private static let entry = PaymentEntry(amount: Money(dollars: 300), method: .zelle, received: today,
                                            press: UUID())

    @Test("a payment recorded on a client's page is written once however often Record arrives, then said on that page")
    func aPaymentFromAClientsPage() async throws {
        let world = try Self.world()
        let held = Held()
        let newInvoice = NewInvoiceCommand()
        let shell = try Self.shell(world, held: held, newInvoice: newInvoice)
        ViewHosting.host(view: shell)
        defer { ViewHosting.expel() }
        let page = try world.page()

        #expect(try await Self.sheet(in: shell) == nil)
        let record = try #require(try await Self.clients(in: shell).recordPayment)
        record(page)
        let sheet = try #require(try await Self.sheet(in: shell), "the sheet did not open")
        #expect(sheet.starts.heading == "Record a payment from Gallowmere Brass Band")
        #expect(sheet.starts.amount.isEmpty && sheet.starts.method == .zelle)
        #expect(sheet.starts.received.dayKey == Self.today.dayKey)
        #expect(newInvoice.whyTheScreenIsBusy
                == "A payment is being recorded. Close it before starting a new invoice.")

        sheet.record(Self.entry)
        sheet.record(Self.entry)
        #expect(try await Self.eventually { held.isOut })
        #expect(try #require(try await Self.sheet(in: shell)).isRecording)
        sheet.close()
        #expect(try await Self.sheet(in: shell) != nil, "a sheet still recording was closed")
        held.answers(nil)

        #expect(try await Self.eventually { try await Self.sheet(in: shell) == nil })
        #expect(held.entries == [Self.entry] && held.clients == [page.storeID])
        #expect(try await Self.foot(in: shell)
                == "Recorded $300.00 from Gallowmere Brass Band, received 12 Nov 2026 by Zelle.")
        #expect(newInvoice.whyTheScreenIsBusy == nil)
    }

    @Test("a payment that could not be saved keeps the sheet open, says why there and records nothing")
    func aRefusedPaymentStaysInTheSheet() async throws {
        let world = try Self.world()
        let held = Held()
        let shell = try Self.shell(world, held: held)
        ViewHosting.host(view: shell)
        defer { ViewHosting.expel() }
        let page = try world.page()
        let record = try #require(try await Self.clients(in: shell).recordPayment)
        record(page)
        try #require(try await Self.sheet(in: shell)).record(Self.entry)
        #expect(try await Self.eventually { held.isOut })

        struct DiskFull: Error {}
        SaveStandIns.set({ _ in throw DiskFull() }, for: world.container)
        let refusal = await RecordDeposit.run(Self.entry, for: page.storeID, container: world.container)
        SaveStandIns.set(nil, for: world.container)
        held.answers(refusal)

        #expect(try await Self.eventually { try await Self.sheet(in: shell)?.refused != nil })
        let sheet = try #require(try await Self.sheet(in: shell))
        #expect(sheet.refused?.hasPrefix("That payment could not be recorded: ") == true)
        #expect(!sheet.isRecording)
        #expect(try await Self.foot(in: shell) == nil)
        #expect(try world.payments().count == 1, "a payment that failed to save was kept")

        sheet.edited()
        #expect(try await Self.eventually { try await Self.sheet(in: shell)?.refused == nil })
        sheet.close()
        #expect(try await Self.eventually { try await Self.sheet(in: shell) == nil })
    }

    private static func view(_ world: World, draftAgain: ((PersistentIdentifier) async -> String?)?) throws
        -> ClientsView {
        ClientsView(presenter: try world.presenter(), selected: .constant(world.names["Gallowmere Brass Band"]),
                    open: { _ in }, draftAgain: draftAgain)
    }

    private static func again(in view: some View) throws -> InspectableView<ViewType.Button> {
        try view.inspect().find(ViewType.Button.self, where: {
            (try? $0.labelView().text().string()) == "Draft again"
        })
    }

    @Test("a deleted booking's row says what it is, offers Draft again, and does not open")
    func theDeletedRow() throws {
        let world = try Self.world()
        let view = try Self.view(world, draftAgain: { _ in nil })

        let drawn = try Self.text(in: view)
        let at = try #require(drawn.firstIndex(of: "Autumn brass weekend"))
        #expect(Array(drawn[(at - 1)...].prefix(5))
                == ["draft", "Autumn brass weekend", "3 Oct 2026", "deleted", "Draft again"])
        let opens = try view.inspect().findAll(ViewType.Button.self)
            .compactMap { try? $0.accessibilityLabel().string() }.filter { $0.hasPrefix("Open invoice") }
        #expect(opens == ["Open invoice 1129, Harvest festival", "Open invoice 1118, Summer proms"])
        #expect(try Self.again(in: view).accessibilityLabel().string()
                == "Draft again, Autumn brass weekend, 3 Oct 2026")
    }

    @Test("pressing Draft again says Drafting until it lands, and a refusal is said under its row")
    func pressingDraftAgain() async throws {
        let world = try Self.world()
        let held = Held()
        let view = try Self.view(world, draftAgain: { await held.draft($0) })
        ViewHosting.host(view: view)
        defer { ViewHosting.expel() }
        func drawn() async throws -> [String] {
            var found: [String] = []
            try await view.inspection.inspect {
                found = $0.findAll(ViewType.Text.self).compactMap { try? $0.string() }
            }
            return found
        }

        try await view.inspection.inspect { shown in
            try shown.find(button: "Draft again").tap()
        }
        #expect(try await Self.eventually { held.isOut })
        let during = try await drawn()
        #expect(during.contains("Drafting") && !during.contains("Draft again"))

        held.answers("That booking could not be drafted again: the disk is full")
        #expect(try await Self.eventually { try await drawn().contains("Draft again") })
        let after = try await drawn()
        let row = try #require(after.firstIndex(of: "Draft again"))
        #expect(after[row...].dropFirst().first == "That booking could not be drafted again: the disk is full")
        #expect(held.drafted == [world.deleted])
    }

    @Test("a booking already drafted again says so with nothing to press")
    func alreadyDraftedAgain() async throws {
        let world = try Self.world()
        let launch = try #require(LaunchDay(dayKey: "2026-09-01"))
        #expect(await DraftAgain.run(on: world.deleted, container: world.container,
                                     launch: .confirmed(launch), now: Self.noon) == nil)
        let drawn = try Self.text(in: try Self.view(world, draftAgain: { _ in nil }))
        #expect(drawn.contains("Drafted again") && !drawn.contains("Draft again"))
    }

    @Test("a deleted booking's date, amount and Draft again stand in the columns of the rows that open")
    func theColumnsLineUp() async throws {
        let world = try Self.world()
        let launch = try #require(LaunchDay(dayKey: "2026-09-01"))
        #expect(await DraftAgain.run(on: world.deleted, container: world.container,
                                     launch: .confirmed(launch), now: Self.noon) == nil)
        let twins = try world.page().invoices.filter { $0.shoot == "Autumn brass weekend" }
        #expect(twins.map(\.deletedBooking) == [nil, .draftedAgain])
        let widths = twins.map {
            NSHostingView(rootView: ClientInvoiceRows(lines: [$0], shootUnderneath: false, open: { _ in })
                .fixedSize()).fittingSize.width
        }
        #expect(widths.first == widths.last, "every other column is a fixed width, so a gap is a missing column")
    }

    @Test("a deleted booking's row stands as tall as the rows around it, beside its figures and under its shoot",
          arguments: [false, true])
    func theRowsStandAlike(shootUnderneath: Bool) throws {
        let world = try Self.world()
        let lines = try world.page().invoices
        func height(_ line: ClientsPresenter.InvoiceLine) -> CGFloat {
            NSHostingView(rootView: ClientInvoiceRows(lines: [line], shootUnderneath: shootUnderneath,
                                                      open: { _ in }, draftAgain: { _ in })
                .frame(width: shootUnderneath ? 363 : 568)).fittingSize.height
        }
        let deleted = try #require(lines.first { $0.deletedBooking != nil })
        let kept = try #require(lines.first { $0.deletedBooking == nil })
        #expect(height(kept) > 30)
        #expect(height(deleted) == height(kept))
    }
}

@MainActor
@Suite(.timeLimit(.minutes(1)), .leavesNoWindow)
struct DraftDepositFootTests {

    private static let said = "$300.00 is held for Gallowmere Brass Band. Nothing is owed on this draft yet."

    private static func drawn(in shell: ShellView) async throws -> (screen: InvoiceScreenView, words: [String]) {
        var found: (InvoiceScreenView, [String])?
        try await shell.inspection.inspect {
            let screen = try $0.find(InvoiceScreenView.self)
            found = (try screen.actualView(), screen.findAll(ViewType.Text.self).compactMap { try? $0.string() })
        }
        return try #require(found)
    }

    private static func eventually(_ holds: () async throws -> Bool) async throws -> Bool {
        for _ in 0..<500 {
            if try await holds() { return true }
            try await Task.sleep(nanoseconds: 5_000_000)
        }
        return try await holds()
    }

    private static func open(_ draft: PersistentIdentifier, in shell: ShellView) async throws {
        try await shell.inspection.inspect { view in
            let open = try #require(try view.find(InvoiceListView.self).actualView().open)
            open(draft)
        }
    }

    @Test("a deposit held off a draft with no price is said at its foot after canceling and after reopening, until it owes something")
    func aHeldDepositIsSaid() async throws {
        let world = try ClientPageMoneyTests.world()
        let launch = try #require(LaunchDay(dayKey: "2026-09-01"))
        let draft = try await BookingDrafter(modelContainer: world.container)
            .draftAgain(world.deleted, at: Money(dollars: 250), on: ClientPageMoneyTests.today,
                        launch: .confirmed(launch))
        let container = world.container
        func held(_ id: PersistentIdentifier) throws -> Invoice {
            try #require(try ModelContext(container).fetch(FetchDescriptor<Invoice>())
                .first { $0.persistentModelID == id })
        }
        let store = ProblemsStore(journal: InMemoryProblemsJournal())
        let blocking = Client(name: "Client 0", taxStatus: .neverRecorded)
        blocking.setEmail("c0@example.example")
        let list = InvoiceListPresenter(invoices: [try held(draft)], heldMoney: [:], today: ClientPageMoneyTests.today,
                                        sendsUnderWay: [], foundNotRecorded: [])
        let root = RootView(
            presenter: LaunchPresenter(store: store), store: store, now: { ClientPageMoneyTests.noon },
            roster: RosterPresenter(clients: [blocking], write: { _, _ in }),
            shell: ShellPresenter(selected: .invoices, rosterHasWork: { true }),
            invoices: list,
            openInvoice: { id in
                (try? held(id)).map {
                    InvoiceScreenPresenter(invoice: $0, footer: .fixed, launch: .beforeAnyFixture,
                                           today: ClientPageMoneyTests.today, documentsRoot: nil)
                }
            },
            writeTime: { shoot, edge, time in
                let context = ModelContext(container)
                let found = try? context.fetch(FetchDescriptor<Shoot>()).first { $0.persistentModelID == shoot }
                if edge == .start { found?.shotFrom = time } else { found?.shotUntil = time }
                try? context.save()
                return nil
            },
            writePayment: { invoice, entry in
                do {
                    try await PaymentAllocator(modelContainer: container)
                        .record(entry.amount, method: entry.method, receivedOn: entry.received,
                                onto: invoice, press: entry.press)
                    return nil
                } catch { return "\(error)" }
            },
            writeCleared: { _ in nil })
        let shell = try root.inspect().find(ShellView.self).actualView()
        ViewHosting.host(view: shell)
        defer { ViewHosting.expel() }
        try await Self.open(draft, in: shell)

        let entry = PaymentEntry(amount: Money(dollars: 300), method: .zelle,
                                 received: ClientPageMoneyTests.today, press: UUID())
        let payment = try #require(try await Self.drawn(in: shell).screen.payment)
        payment.open()
        #expect(try await Self.drawn(in: shell).words.contains("Record a payment on this draft"))
        payment.record(entry)
        #expect(try await Self.eventually { try await Self.drawn(in: shell).words.contains(Self.said) })
        #expect(try world.page().held == "$300.00")

        let second = try #require(try await Self.drawn(in: shell).screen.payment)
        second.open()
        #expect(try await Self.drawn(in: shell).words.contains("Record a payment on this draft"))
        second.close()
        #expect(try await Self.drawn(in: shell).words.contains(Self.said), "the sheet was canceled")

        try await Self.drawn(in: shell).screen.close()
        try await Self.open(draft, in: shell)
        #expect(try await Self.drawn(in: shell).words.contains(Self.said), "the draft was reopened")

        let shoot = try #require(try held(draft).shoots.first).persistentModelID
        let setTime = try #require(try await Self.drawn(in: shell).screen.setTime)
        setTime(shoot, .start, ClockTime("19:00"))
        #expect(try await Self.eventually { try held(draft).shoots.first?.shotFrom != nil })
        setTime(shoot, .end, ClockTime("21:00"))
        #expect(try await Self.eventually { try await !Self.drawn(in: shell).words.contains(Self.said) })
    }
}
