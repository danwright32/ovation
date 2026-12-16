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
/// the row is a control, pressing it reaches the invoice screen, and the list it
/// comes back to does not hold the canceled one.
@MainActor
@Suite(.timeLimit(.minutes(1)))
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
            "1 Nov 2026, 544.38, Cancelled",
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
        let canceled = try #require(world.lines.first { $0.status == "Cancelled" })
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

    // MARK: the route (13b, 13c)

    /// The window the app builds, on the Clients screen, reading each invoice from
    /// the store afresh as the app's own source does.
    private static func window(_ world: ClientHistoryWorld, shell: ShellPresenter) -> RootView {
        let store = ProblemsStore(journal: InMemoryProblemsJournal())
        let blocking = Client(name: "Client 0", taxStatus: .neverRecorded)
        blocking.email = "c0@example.example"
        let roster = RosterPresenter(clients: [blocking], write: { _, _ in })
        let container = world.container
        return RootView(
            presenter: LaunchPresenter(store: store), store: store,
            roster: roster,
            shell: shell,
            invoices: InvoiceListPresenter(invoices: world.client.invoices, heldMoney: [:], today: today),
            openInvoice: { id in
                let reader = ModelContext(container)
                guard let invoice = try? reader.fetch(FetchDescriptor<Invoice>())
                    .first(where: { $0.persistentModelID == id }) else { return nil }
                return InvoiceScreenPresenter(invoice: invoice, footer: .fixed, launch: .beforeAnyFixture,
                                              today: today, documentsRoot: nil)
            },
            clients: world.presenter)
    }

    /// The hosted shell on the Clients screen, with the row for `line` pressed.
    private static func pressed(_ line: ClientsPresenter.InvoiceLine, in world: ClientHistoryWorld,
                                shell presenter: ShellPresenter) async throws -> ShellView {
        let shell = try window(world, shell: presenter).inspect().find(ShellView.self).actualView()
        ViewHosting.host(view: shell)
        try await shell.inspection.inspect { view in
            let clients = try view.find(ClientsView.self).actualView()
            let open = try #require(clients.open, "the Clients screen was given no way to open an invoice")
            open(line.invoiceID)
        }
        return shell
    }

    @Test("pressed on a client's page, a canceled invoice opens on the invoice screen showing its Cancelled band")
    func aCanceledInvoiceOpensFromItsClientsPage() async throws {
        let world = try Self.world()
        let canceled = try #require(world.lines.first { $0.status == "Cancelled" })
        let presenter = ShellPresenter(selected: .clients, rosterHasWork: { true })
        let shell = try await Self.pressed(canceled, in: world, shell: presenter)
        defer { ViewHosting.expel() }

        #expect(presenter.selected == .invoices, "the window is not on the screen the invoice opens on")
        try await shell.inspection.inspect { view in
            let screen = try view.find(InvoiceScreenView.self)
            let open = try screen.actualView().presenter
            #expect(open.state == "Invoice 1128")
            #expect(open.cancelledBand == "Cancelled 1 Nov 2026")
            #expect(try screen.find(viewWithAccessibilityIdentifier: InvoiceScreenView.cancelledBandID)
                .text().string() == "Cancelled 1 Nov 2026")
        }
    }

    @Test("back from a canceled invoice, the list holds no row for it and says the invoice is not on the list")
    func backFromACanceledInvoiceTheListSaysItIsNotThere() async throws {
        let world = try Self.world()
        let canceled = try #require(world.lines.first { $0.status == "Cancelled" })
        let shell = try await Self.pressed(canceled, in: world,
                                           shell: ShellPresenter(selected: .clients, rosterHasWork: { true }))
        defer { ViewHosting.expel() }

        try await shell.inspection.inspect { view in
            try view.find(InvoiceScreenView.self).actualView().close()
        }
        try await shell.inspection.inspect { view in
            let list = try view.find(InvoiceListView.self)
            let rows = try list.actualView().presenter.bands.flatMap(\.rows).map(\.invoiceID)
            #expect(rows.count == world.lines.count - 1, "the list holds \(rows.count) of the client's invoices")
            #expect(!rows.contains(canceled.invoiceID), "the canceled invoice is on the list")
            let drawn = list.findAll(ViewType.Text.self).compactMap { try? $0.string() }
            #expect(drawn.contains("The invoice you had open is not on this list any more."))
        }
    }

    @Test("back from an invoice that still bills, opened from its client's page, the list has its row selected")
    func backFromALiveInvoiceTheListSelectsItsRow() async throws {
        let world = try Self.world()
        let unpaid = try #require(world.lines.first { $0.status == "Sent, unpaid" })
        let shell = try await Self.pressed(unpaid, in: world,
                                           shell: ShellPresenter(selected: .clients, rosterHasWork: { true }))
        defer { ViewHosting.expel() }

        try await shell.inspection.inspect { view in
            #expect(try view.find(InvoiceScreenView.self).actualView().presenter.state == "Invoice 1131")
            try view.find(InvoiceScreenView.self).actualView().close()
        }
        try await shell.inspection.inspect { view in
            let list = try view.find(InvoiceListView.self)
            #expect(try list.actualView().selected == unpaid.invoiceID)
            let drawn = list.findAll(ViewType.Text.self).compactMap { try? $0.string() }
            #expect(!drawn.contains("The invoice you had open is not on this list any more."))
        }
    }
}
