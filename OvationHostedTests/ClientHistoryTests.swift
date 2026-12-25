import AppKit
import SwiftData
import SwiftUI
import Testing
import ViewInspector
@testable import Ovation

/// ovation#1016, PRD 13b and 13c. A client's history is the way back to any of
/// that client's invoices, a canceled one included, which is on no other screen.
///
/// THE CLIENT IS THE SETTLED DESIGN'S (docs/design/settled/client-history.html):
/// five invoices, one of them canceled, stored from the round's own fixture and
/// read back through `ClientsPresenter`, the world the design score draws.
///
/// What a row is called is `ClientsPresenterTests`, and that a canceled invoice is
/// in no band of the list is `InvoiceBandTests`. This holds what a person meets:
/// the row is a control, the rows stand as the design spaces them, pressing one
/// reaches the invoice screen, every way off that invoice returns to the client's
/// page scrolled as it was left (ovation#1022), and the list does not hold the
/// canceled one and still has selected whatever Dan last selected on it.
///
/// NOT HELD HERE: that Tab reaches a row and that it then wears one ring. A
/// button takes the keyboard only with the Mac's Keyboard navigation setting on
/// and in a key window, and a hosted window is not key on a Mac somebody is
/// working on. Measured with the setting forced on inside the test process: the
/// first responder never left the window, and Space opened nothing.
@MainActor
@Suite(.timeLimit(.minutes(1)), .leavesNoWindow)
struct ClientHistoryTests {

    private static let noon = Date(timeIntervalSince1970: 1_794_531_600)  // 12 Nov 2026
    private static let today = BusinessDate.stamping(noon)

    private static func world() throws -> ClientHistoryWorld { try .settled() }

    /// The rows that open an invoice, found by what they are called, so the page's
    /// other buttons (the names, the tax status, the terms) are not among them.
    private static func rows(in view: some View) throws -> [InspectableView<ViewType.Button>] {
        try view.inspect().findAll(ViewType.Button.self).filter {
            (try? $0.accessibilityLabel().string())?.hasPrefix("Open invoice") == true
        }
    }

    private static func texts(of row: InspectableView<ViewType.Button>) -> [String] {
        row.findAll(ViewType.Text.self).compactMap { try? $0.string() }
    }

    /// How tall the rows stand at the width the page gives them.
    private static func height(of rows: ClientInvoiceRows, width: CGFloat) -> CGFloat {
        let host = NSHostingView(rootView: rows.frame(width: width))
        return host.fittingSize.height
    }

    // MARK: the row is a control (13c)

    @Test("every invoice row on a client's page is a control named for the invoice it opens, reading its figures as its value")
    func everyRowIsAControl() throws {
        let world = try Self.world()
        let view = ClientsView(presenter: world.presenter, selected: .constant(world.client.id),
                               open: { _ in })

        let rows = try Self.rows(in: view)
        #expect(try rows.map { try $0.accessibilityLabel().string() } == [
            "Open invoice 1131, Autumn gala",
            "Open invoice 1128, Holiday matinee",
            "Open invoice 1126, Studio portraits",
            "Open invoice 1119, Spring showcase",
            "Open invoice 1112, Winter matinee",
        ])
        #expect(try rows.map { try $0.accessibilityValue().string() } == [
            "14 Nov 2026, 1,088.75, Sent, unpaid",
            "1 Nov 2026, 544.38, Canceled",
            "2 Oct 2026, 816.56, Paid",
            "18 May 2026, 1,360.94, Paid",
            "9 Feb 2026, 680.47, Paid",
        ])
    }

    @Test("pressing a row opens that row's invoice and no other, the canceled one like the rest")
    func pressingARowOpensItsInvoice() throws {
        let world = try Self.world()
        var opened: [PersistentIdentifier] = []
        let view = ClientsView(presenter: world.presenter, selected: .constant(world.client.id),
                               open: { opened.append($0) })

        let rows = try Self.rows(in: view)
        #expect(rows.count == world.lines.count)
        for row in rows { try row.tap() }

        #expect(opened == world.lines.map(\.invoiceID))
        let canceled = try #require(world.lines.first { $0.status == "Canceled" })
        #expect(opened.contains(canceled.invoiceID), "the canceled invoice was not opened")
    }

    // MARK: the chevron shows at rest that a row opens (13c)

    @Test("beside its figures, each row that opens ends with the chevron after its status")
    func theChevronEndsTheWideRow() throws {
        let world = try Self.world()
        let rows = try Self.rows(in: ClientInvoiceRows(lines: world.lines, shootUnderneath: false,
                                                       open: { _ in }))
        #expect(rows.map(Self.texts) == world.lines.map {
            [$0.number, $0.shoot, $0.date, $0.amount, $0.status, ClientInvoiceRows.chevron]
        })
    }

    @Test("with the shoot on a line of its own, each row that opens carries the chevron once, ending the shoot's line")
    func theChevronEndsTheShootsLineAtTheHalfScreen() throws {
        let world = try Self.world()
        let rows = try Self.rows(in: ClientInvoiceRows(lines: world.lines, shootUnderneath: true,
                                                       open: { _ in }))
        #expect(rows.map(Self.texts) == world.lines.map {
            [$0.shoot, ClientInvoiceRows.chevron, $0.number, $0.date, $0.amount, $0.status]
        })
    }

    @Test("with nothing that can open an invoice, a row is its facts alone, with no chevron and nothing to press")
    func withNothingToOpenThereIsNoChevron() throws {
        let world = try Self.world()
        let view = ClientsView(presenter: world.presenter, selected: .constant(world.client.id))

        #expect(try Self.rows(in: view).isEmpty)
        let drawn = try view.inspect().findAll(ViewType.Text.self).compactMap { try? $0.string() }
        #expect(drawn.contains("Holiday matinee"), "the rows were not drawn at all, so the absence below proves nothing")
        #expect(!drawn.contains(ClientInvoiceRows.chevron), "a row that opens nothing still promises a way in")
    }

    @Test("the chevron adds no height to a row, beside the shoot or under it", arguments: [false, true])
    func theChevronAddsNoHeight(shootUnderneath: Bool) throws {
        let world = try Self.world()
        // The page's own width inside its padding, at the 1064 point and the 860
        // point window.
        let width: CGFloat = shootUnderneath ? 363 : 568
        let plain = Self.height(of: ClientInvoiceRows(lines: world.lines, shootUnderneath: shootUnderneath,
                                                      open: nil), width: width)
        let opening = Self.height(of: ClientInvoiceRows(lines: world.lines, shootUnderneath: shootUnderneath,
                                                        open: { _ in }), width: width)
        #expect(plain > 0, "the rows measured as nothing, so the comparison below proves nothing")
        #expect(opening == plain, "rows that open stand \(opening) tall against \(plain) for the same rows without")
    }

    // MARK: the rows stand as the settled design spaces them (D5)

    @Test("beside its figures a row stands 36 points with its rule, and the rows fill the 244 points the settled design gives five of them")
    func theWideRowsAreSpacedAsDrawn() throws {
        let world = try Self.world()
        try #require(world.lines.count == 5, "the settled design draws five invoices")
        let one = Self.height(of: ClientInvoiceRows(lines: Array(world.lines.prefix(1)), shootUnderneath: false,
                                                    open: { _ in }), width: 568)
        let all = Self.height(of: ClientInvoiceRows(lines: world.lines, shootUnderneath: false,
                                                    open: { _ in }), width: 568)
        let row: CGFloat = 36
        let slot: CGFloat = 5 * 36 + 4 * 16
        #expect(one == row, "one row stands \(one) points tall")
        #expect(all == slot, "five rows stand \(all) points tall, \(all - slot) from \(slot)")
    }

    @Test("with the shoot on a line of its own, the rows still stand 16 points apart")
    func theHalfScreenRowsAreSpacedAsDrawn() throws {
        let world = try Self.world()
        try #require(world.lines.count == 5, "the settled design draws five invoices")
        let one = Self.height(of: ClientInvoiceRows(lines: Array(world.lines.prefix(1)), shootUnderneath: true,
                                                    open: { _ in }), width: 363)
        let all = Self.height(of: ClientInvoiceRows(lines: world.lines, shootUnderneath: true,
                                                    open: { _ in }), width: 363)
        #expect(one > 36, "a row with the shoot on its own line measured \(one), no taller than a row without")
        #expect(all == 5 * one + 4 * 16, "five rows of \(one) points stand \(all) points tall")
    }

    @Test("the first row stands 16 points under the Invoices heading, the gap between rows")
    func theFirstRowStandsAGapUnderTheHeading() throws {
        let world = try Self.world()
        let view = ClientsView(presenter: world.presenter, selected: .constant(world.client.id),
                               open: { _ in })
        let heading = try view.inspect().find(text: "Invoices")
        #expect(try heading.parent().vStack().spacing() == 16)
    }

    // MARK: the route (13b, 13c)

    /// The window the app builds, on the Clients screen, reading each invoice from
    /// the store afresh as the app's own source does.
    private static func window(
        _ world: ClientHistoryWorld, shell: ShellPresenter, clients: ClientsPresenter? = nil,
        edits: InvoiceEditCommand? = nil,
        writeDeletion: ((PersistentIdentifier, CancelledInvoiceMoney?) async -> String?)? = nil,
        writeCancellation: ((PersistentIdentifier, CancelInvoice.Choice) async -> CancelInvoice.Outcome)? = nil
    ) -> RootView {
        let store = ProblemsStore(journal: InMemoryProblemsJournal())
        let blocking = Client(name: "Client 0", taxStatus: .neverRecorded)
        blocking.setEmail("c0@example.example")
        let roster = RosterPresenter(clients: [blocking], write: { _, _ in })
        let container = world.container
        return RootView(
            presenter: LaunchPresenter(store: store), store: store, now: { Date(timeIntervalSince1970: 1_790_000_000) },
            roster: roster,
            shell: shell,
            invoices: InvoiceListPresenter(invoices: world.client.invoices, heldMoney: [:], today: today,
                                           sendsUnderWay: [], foundNotRecorded: []),
            openInvoice: { id in
                let reader = ModelContext(container)
                guard let invoice = try? reader.fetch(FetchDescriptor<Invoice>())
                    .first(where: { $0.persistentModelID == id }) else { return nil }
                return InvoiceScreenPresenter(invoice: invoice, footer: .fixed, launch: .beforeAnyFixture,
                                              today: today, documentsRoot: nil)
            },
            writeDeletion: writeDeletion,
            writeCancellation: writeCancellation,
            clients: clients ?? world.presenter,
            edits: edits)
    }

    private static let notOnTheList = "The invoice you had open is not on this list any more."

    /// The hosted shell on the Clients screen, on the world's client, with the row
    /// for `line` pressed. Where `earlier` is given, that row was selected on the
    /// invoice list first, as it is once Dan has opened it there. Where `offset` is
    /// given, the client's page had been scrolled that far down when it was pressed.
    private static func pressed(_ line: ClientsPresenter.InvoiceLine, in world: ClientHistoryWorld,
                                shell presenter: ShellPresenter,
                                afterSelecting earlier: PersistentIdentifier? = nil,
                                scrolledTo offset: CGFloat? = nil,
                                root: RootView? = nil) async throws -> ShellView {
        let shell = try (root ?? window(world, shell: presenter)).inspect().find(ShellView.self).actualView()
        ViewHosting.host(view: shell)
        if let earlier {
            presenter.go(to: .invoices)
            try await shell.inspection.inspect { view in
                try view.find(InvoiceListView.self).actualView().selected = earlier
            }
            presenter.go(to: .clients)
        }
        try await shell.inspection.inspect { view in
            try view.find(ClientsView.self).actualView().selected = world.client.id
        }
        try await shell.inspection.inspect { view in
            let clients = try view.find(ClientsView.self).actualView()
            if let offset {
                let scroll = try #require(clients.scroll, "the shell gave the client's page nowhere to keep its scroll")
                scroll.offset = offset
            }
            let open = try #require(clients.open, "the Clients screen was given no way to open an invoice")
            open(line.invoiceID)
        }
        return shell
    }

    @Test("pressed on a client's page, a canceled invoice opens on the invoice screen showing its Canceled band")
    func aCanceledInvoiceOpensFromItsClientsPage() async throws {
        let world = try Self.world()
        let canceled = try #require(world.lines.first { $0.status == "Canceled" })
        let presenter = ShellPresenter(selected: .clients, rosterHasWork: { true })
        let shell = try await Self.pressed(canceled, in: world, shell: presenter)
        defer { ViewHosting.expel() }

        #expect(presenter.selected == .invoices, "the window is not on the screen the invoice opens on")
        try await shell.inspection.inspect { view in
            let screen = try view.find(InvoiceScreenView.self)
            let open = try screen.actualView().presenter
            #expect(open.state == "Invoice 1128")
            // The day it was canceled, two days after the 1 Nov it is dated.
            #expect(open.cancelledBand == "Canceled 3 Nov 2026")
            #expect(try screen.find(viewWithAccessibilityIdentifier: InvoiceScreenView.cancelledBandID)
                .text().string() == "Canceled 3 Nov 2026")
        }
    }

    /// What the Clients screen shows: whose page, and how far down its page is
    /// scrolled, with what is still waiting to be put back.
    @MainActor
    final class Page {
        var client: UUID?
        var offset: CGFloat?
        var pending: CGFloat?
    }

    private static func page(in shell: ShellView) async throws -> Page? {
        let page = Page()
        var found = false
        try await shell.inspection.inspect { view in
            guard let clients = try? view.find(ClientsView.self).actualView() else { return }
            found = true
            page.client = clients.selected
            page.offset = clients.scroll?.offset
            page.pending = clients.scroll?.pending
        }
        return found ? page : nil
    }

    /// The settled world with eight drafts added to its client, so the client's
    /// page is tall enough to scroll in the hosted window, and the Clients screen
    /// read from it. Hands back the drafts too.
    private static func taller(_ world: ClientHistoryWorld) throws -> (clients: ClientsPresenter, drafts: [Invoice]) {
        let drafts = (0..<8).map { _ in
            Invoice(client: world.client, kind: .photography, invoiceDate: Self.today,
                    hourlyRate: Money(dollars: 250), taxRate: .newYorkCity, createdOn: nil)
        }
        drafts.forEach { world.context.insert($0) }
        try world.context.save()
        return (ClientsPresenter(clients: try world.context.fetch(FetchDescriptor<Client>())), drafts)
    }

    /// Whether the client's page is drawn scrolled `down`, as its scroll view
    /// reports it, waited for at a bound because the scroll lands after layout.
    private static func scrolled(to down: CGFloat, in shell: ShellView) async throws -> Bool {
        try await eventually(in: shell) { try await page(in: shell)?.offset == down }
    }

    /// The invoice the shell has open, or nil where none is drawn.
    private static func screen(in shell: ShellView) async throws -> InvoiceScreenView? {
        var screen: InvoiceScreenView?
        try await shell.inspection.inspect { view in
            screen = try? view.find(InvoiceScreenView.self).actualView()
        }
        return screen
    }

    /// Waits for what a press starts in a task of its own, by asking again after
    /// each time the window is drawn, never after a fixed time, and gives up after
    /// a bounded number of draws.
    private static func eventually(in shell: ShellView,
                                   _ holds: () async throws -> Bool) async throws -> Bool {
        for _ in 0..<500 {
            if try await holds() { return true }
            try await shell.inspection.inspect { _ in }
        }
        return try await holds()
    }

    /// Presses Back on the invoice the shell has open, which must be the one named.
    private static func back(from state: String, in shell: ShellView) async throws {
        let screen = try #require(try await Self.screen(in: shell), "no invoice is open to go back from")
        #expect(screen.presenter.state == state)
        screen.close()
    }

    /// Moves to the invoice list by the rail, and hands back what it then holds,
    /// has selected and draws.
    private static func theList(in shell: ShellView, presenter: ShellPresenter) async throws
        -> (rows: [PersistentIdentifier], selected: PersistentIdentifier?, drawn: [String]) {
        presenter.go(to: .invoices)
        var found: (rows: [PersistentIdentifier], selected: PersistentIdentifier?, drawn: [String]) = ([], nil, [])
        try await shell.inspection.inspect { view in
            let list = try view.find(InvoiceListView.self)
            found = (try list.actualView().presenter.bands.flatMap(\.rows).map(\.invoiceID),
                     try list.actualView().selected,
                     list.findAll(ViewType.Text.self).compactMap { try? $0.string() })
        }
        return found
    }

    @Test("back from an invoice opened on a client's page returns to that client's page, scrolled as it was left")
    func backReturnsToTheClientsPageScrolledAsLeft() async throws {
        let world = try Self.world()
        let unpaid = try #require(world.lines.first { $0.status == "Sent, unpaid" })
        let presenter = ShellPresenter(selected: .clients, rosterHasWork: { true })
        let root = Self.window(world, shell: presenter, clients: try Self.taller(world).clients)
        let shell = try await Self.pressed(unpaid, in: world, shell: presenter, scrolledTo: 60, root: root)
        defer { ViewHosting.expel() }
        #expect(presenter.selected == .invoices)

        try await Self.back(from: "Invoice 1131", in: shell)

        #expect(presenter.selected == .clients, "Back left the window on \(presenter.selected)")
        let page = try #require(try await Self.page(in: shell), "the Clients screen is not drawn")
        #expect(page.client == world.client.id, "Back came to another client's page")
        #expect(page.pending == nil, "the scroll to put back was never taken by the page")
        #expect(try await Self.scrolled(to: 60, in: shell), "the page was not put back where it was scrolled")
    }

    @Test("back from an invoice opened on the list returns to the list, its row still selected")
    func backFromTheListReturnsToTheList() async throws {
        let world = try Self.world()
        let unpaid = try #require(world.lines.first { $0.status == "Sent, unpaid" })
        let presenter = ShellPresenter(selected: .invoices, rosterHasWork: { true })
        let shell = try Self.window(world, shell: presenter).inspect().find(ShellView.self).actualView()
        ViewHosting.host(view: shell)
        defer { ViewHosting.expel() }
        try await shell.inspection.inspect { view in
            let list = try view.find(InvoiceListView.self).actualView()
            list.selected = unpaid.invoiceID
            let open = try #require(list.open, "the list was given no way to open a row")
            open(unpaid.invoiceID)
        }

        try await Self.back(from: "Invoice 1131", in: shell)

        #expect(presenter.selected == .invoices, "Back left the window on \(presenter.selected)")
        var selected: PersistentIdentifier?
        try await shell.inspection.inspect { view in
            selected = try view.find(InvoiceListView.self).actualView().selected
        }
        #expect(selected == unpaid.invoiceID, "the list no longer has the row the invoice was opened from")
    }

    @Test("back from a canceled invoice opened from its client's page, the list keeps the row it had selected and says nothing of a missing one")
    func backFromACanceledInvoiceTheListKeepsItsSelection() async throws {
        let world = try Self.world()
        let canceled = try #require(world.lines.first { $0.status == "Canceled" })
        let earlier = try #require(world.lines.first { $0.status == "Sent, unpaid" })
        let presenter = ShellPresenter(selected: .clients, rosterHasWork: { true })
        let shell = try await Self.pressed(canceled, in: world, shell: presenter,
                                           afterSelecting: earlier.invoiceID)
        defer { ViewHosting.expel() }

        try await Self.back(from: "Invoice 1128", in: shell)
        #expect(presenter.selected == .clients)
        let list = try await Self.theList(in: shell, presenter: presenter)
        #expect(list.rows.count == world.lines.count - 1, "the list holds \(list.rows.count) of the client's invoices")
        #expect(!list.rows.contains(canceled.invoiceID), "the canceled invoice is on the list")
        #expect(list.selected == earlier.invoiceID, "the list no longer has the row Dan selected on it")
        #expect(!list.drawn.contains(Self.notOnTheList), "the list says an invoice it never held has left it")
    }

    @Test("back from a canceled invoice with no row selected before, the list selects nothing and says nothing of a missing one")
    func backFromACanceledInvoiceWithNothingSelectedTheListSaysNothing() async throws {
        let world = try Self.world()
        let canceled = try #require(world.lines.first { $0.status == "Canceled" })
        let presenter = ShellPresenter(selected: .clients, rosterHasWork: { true })
        let shell = try await Self.pressed(canceled, in: world, shell: presenter)
        defer { ViewHosting.expel() }

        try await Self.back(from: "Invoice 1128", in: shell)
        #expect(presenter.selected == .clients)
        let list = try await Self.theList(in: shell, presenter: presenter)
        #expect(list.rows.count == world.lines.count - 1, "the list holds \(list.rows.count) of the client's invoices")
        #expect(list.selected == nil, "the list has a row selected that Dan never selected on it")
        #expect(!list.drawn.contains(Self.notOnTheList), "the list says an invoice it never held has left it")
    }

    @Test("back from an invoice that still bills, opened from its client's page, the list keeps the row it had selected")
    func backFromALiveInvoiceTheListKeepsItsSelection() async throws {
        let world = try Self.world()
        let unpaid = try #require(world.lines.first { $0.status == "Sent, unpaid" })
        let earlier = try #require(world.lines.first { $0.status == "Paid" })
        let presenter = ShellPresenter(selected: .clients, rosterHasWork: { true })
        let shell = try await Self.pressed(unpaid, in: world, shell: presenter,
                                           afterSelecting: earlier.invoiceID)
        defer { ViewHosting.expel() }

        try await Self.back(from: "Invoice 1131", in: shell)
        #expect(presenter.selected == .clients)
        let list = try await Self.theList(in: shell, presenter: presenter)
        #expect(list.rows.contains(unpaid.invoiceID), "the invoice that was open is not on the list")
        #expect(list.selected == earlier.invoiceID, "the list no longer has the row Dan selected on it")
        #expect(!list.drawn.contains(Self.notOnTheList))
    }

    @Test("a draft opened on a client's page and deleted returns to that client's page, scrolled as it was left")
    func aDeletedDraftReturnsToTheClientsPage() async throws {
        let world = try Self.world()
        let (clients, drafts) = try Self.taller(world)
        let draft = try #require(drafts.first)
        let line = try #require(clients.pages[world.client.id]?.invoices
            .first { $0.invoiceID == draft.persistentModelID }, "the draft is not in the client's history")
        let edits = InvoiceEditCommand()
        let presenter = ShellPresenter(selected: .clients, rosterHasWork: { true })
        let root = Self.window(world, shell: presenter, clients: clients, edits: edits,
                               writeDeletion: { _, _ in nil })
        let shell = try await Self.pressed(line, in: world, shell: presenter, scrolledTo: 60, root: root)
        defer { ViewHosting.expel() }

        let ask = try #require(edits.askToDeleteTheDraft, "the shell gave the menu nothing to open")
        ask(draft.persistentModelID)
        #expect(try await Self.eventually(in: shell) { try await Self.screen(in: shell)?.deletion?.isOpen == true })
        try #require(try await Self.screen(in: shell)?.deletion).delete(nil)

        #expect(try await Self.eventually(in: shell) { presenter.selected == .clients },
                "the delete left the window on \(presenter.selected)")
        let page = try #require(try await Self.page(in: shell), "the Clients screen is not drawn")
        #expect(page.client == world.client.id, "the delete came to another client's page")
        #expect(try await Self.scrolled(to: 60, in: shell), "the page was not put back where it was scrolled")
    }

    @Test("a redraft of an invoice opened on a client's page opens in its place, and Back from it returns to that page")
    func aRedraftReturnsToTheClientsPage() async throws {
        let world = try Self.world()
        let unpaid = try #require(world.lines.first { $0.status == "Sent, unpaid" })
        let edits = InvoiceEditCommand()
        let presenter = ShellPresenter(selected: .clients, rosterHasWork: { true })
        let container = world.container
        let tall = try Self.taller(world).clients
        let root = Self.window(world, shell: presenter, clients: tall, edits: edits,
                               writeCancellation: { invoice, choice in
            await CancelInvoice.run(choice, on: invoice, container: container, now: Self.noon)
        })
        let shell = try await Self.pressed(unpaid, in: world, shell: presenter, scrolledTo: 60, root: root)
        defer { ViewHosting.expel() }

        let ask = try #require(edits.cancelInvoice, "the menu was given nothing to run for Cancel this invoice")
        ask(unpaid.invoiceID)
        #expect(try await Self.eventually(in: shell) {
            var shown = false
            try await shell.inspection.inspect { view in shown = (try? view.find(AskingPanel.self)) != nil }
            return shown
        }, "the Cancel this invoice panel did not open")
        try await shell.inspection.inspect { view in
            try view.find(AskingPanel.self).find(button: "Cancel and redraft").tap()
        }
        #expect(try await Self.eventually(in: shell) {
            let state = try await Self.screen(in: shell)?.presenter.state
            return state != nil && state != "Invoice 1131"
        }, "the redraft did not take the invoice's place")
        #expect(presenter.selected == .invoices, "the redraft left the invoice screen")

        let redraft = try #require(try await Self.screen(in: shell), "no invoice is open")
        redraft.close()

        #expect(presenter.selected == .clients, "Back from the redraft left the window on \(presenter.selected)")
        let page = try #require(try await Self.page(in: shell), "the Clients screen is not drawn")
        #expect(page.client == world.client.id, "Back came to another client's page")
        #expect(try await Self.scrolled(to: 60, in: shell), "the page was not put back where it was scrolled")
    }
}
