// ovation#1016. The built side of the client history design score, against
// docs/design/settled/client-history.html:
//
//     bash scripts/design-score.sh client-history
//
// THE DESIGN'S CHROME IS A CAPTURED PAGE, the Clients screen with a client open,
// and a SwiftUI snapshot can only draw a picture's chrome. So
// ClientHistory/chrome-picture.mjs draws the settled file's own frame with the
// round's invoice rows hidden, and writes that picture and the slot it measured
// into ClientHistory/built.json, which is the spec this reads.
// ClientHistory/settled.json is the round's own spec, kept beside it unchanged; the
// first test below holds the two to the same fixture and width.
//
// WHAT IS DRAWN IN THE SLOT IS THE SCREEN'S OWN ROWS, `ClientInvoiceRows`, over
// invoices stored from the round's fixture and read back through
// `ClientsPresenter`, so the words in the picture are the ones the app derives and
// not the fixture's copied across.
//
// THE ROWS FILL THE SLOT: five of them, each 36 points with its rule and 16 points
// apart, are the 244 points the settled frame gives them. `ClientHistoryTests`
// holds those figures.
//
// TEXT DOES NOT MATCH ACROSS ENGINES (ovation#760 measured one line at 96.9%), so
// the picture half of rows made of words cannot reach 100% however they are built.
import SwiftData
import SwiftUI
import Testing
import ViewInspector
@testable import Ovation

/// The round's committed data, the same file the settled design's builder draws.
struct ClientHistoryFixture: Decodable {
    struct Row: Decodable, Equatable {
        /// The invoice's number.
        let n: String
        /// Its shoot.
        let s: String
        /// Its date, as the row draws it.
        let d: String
        /// Its amount, as the row draws it.
        let amt: String
        /// Where it stands, in the row's words.
        let w: String
    }
    let invoices: [Row]
}

/// One client whose stored invoices are the fixture's rows, and the lines the
/// Clients screen derives from them.
@MainActor
struct ClientHistoryWorld {
    static let clientName = "Drayton Wind Ensemble"
    private static let noon = Date(timeIntervalSince1970: 1_794_531_600)
    private static let months = ["Jan", "Feb", "Mar", "Apr", "May", "Jun",
                                 "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"]

    let container: ModelContainer
    let context: ModelContext
    let client: Client
    let presenter: ClientsPresenter
    let lines: [ClientsPresenter.InvoiceLine]

    /// The world stored from the round's committed fixture. Asked for here, in
    /// this folder, because the spec finds the repository from the file that
    /// names it.
    static func settled() throws -> ClientHistoryWorld {
        try ClientHistoryWorld(DesignScoreSpec(ClientHistoryDesignScoreTests.specPath)
            .fixture(ClientHistoryFixture.self))
    }

    init(_ fixture: ClientHistoryFixture) throws {
        container = try OvationSchema.container(inMemory: true)
        context = ModelContext(container)
        // EXEMPT, so each invoice's total is the amount the fixture draws and no
        // rate has to be worked backwards out of it.
        client = Client(name: Self.clientName, taxStatus: .exempt)
        client.setEmail("office@draytonarts.example")
        context.insert(client)
        for row in fixture.invoices {
            let day = try Self.day(row.d)
            let amount = try Self.money(row.amt)
            let invoice = Invoice(client: client, kind: .photography, invoiceDate: day,
                                  hourlyRate: Money(dollars: 250), taxRate: .newYorkCity, createdOn: nil)
            context.insert(invoice)
            invoice.number = try #require(Int64(row.n), "the fixture's number \(row.n) is not a number")
            // TIMED, so the invoice has a price (ovation#924).
            let shoot = Shoot(name: row.s, when: nil, venue: nil)
            shoot.shotFrom = ClockTime("19:00")
            shoot.shotUntil = ClockTime("20:00")
            invoice.add(shoot)
            invoice.add(LineItem.flat(amount, describedAs: row.s))
            invoice.recordSendState(.sent(route: .ovationSentIt, at: Self.noon))
            switch row.w {
            case "Sent, unpaid":
                break
            case "Cancelled":
                // CANCELED TWO DAYS AFTER IT IS DATED, so a reader of this world
                // can tell the day an invoice was canceled from the day on it.
                let canceledOn = try #require(BusinessCalendar.day(2, after: day),
                                              "there is no day two days after \(row.d)")
                invoice.closure = .cancelled(on: canceledOn, reason: "the shoot was called off")
            case "Paid":
                let payment = Payment(client: client, amount: amount, method: .zelle, receivedOn: day)
                context.insert(payment)
                let allocation = PaymentAllocation(payment: payment, invoice: invoice, amount: amount,
                                                   allocatedOn: day, source: .recordedWithThePayment)
                context.insert(allocation)
                payment.allocations.append(allocation)
                invoice.allocations.append(allocation)
            default:
                // REFUSED, never stored as something near it: the picture would
                // then draw a standing the fixture does not name.
                throw DesignScoreCaptureError.unreadable(
                    "the fixture's standing \"\(row.w)\" is not one this world knows how to store")
            }
        }
        try context.save()
        presenter = ClientsPresenter(clients: try context.fetch(FetchDescriptor<Client>()))
        lines = try #require(presenter.pages[client.id], "the client has no page").invoices
    }

    /// "14 Nov 2026" as the day it names.
    private static func day(_ drawn: String) throws -> BusinessDate {
        let parts = drawn.split(separator: " ")
        guard parts.count == 3, let dayOfMonth = Int(parts[0]), let year = Int(parts[2]),
              let month = months.firstIndex(of: String(parts[1])) else {
            throw DesignScoreCaptureError.unreadable("the fixture's date \"\(drawn)\" is not a day")
        }
        let key = String(format: "%04d-%02d-%02d", year, month + 1, dayOfMonth)
        return try #require(BusinessCalendar.day(forKey: key), "the fixture's date \(drawn) is no day")
    }

    /// "1,088.75" as the money it names.
    private static func money(_ drawn: String) throws -> Money {
        let digits = drawn.filter(\.isNumber)
        guard drawn.contains("."), drawn.split(separator: ".").last?.count == 2,
              let cents = Int64(digits) else {
            throw DesignScoreCaptureError.unreadable("the fixture's amount \"\(drawn)\" is not money")
        }
        return Money(cents: cents)
    }
}

@MainActor
@Suite(.timeLimit(.minutes(1)), .leavesNoWindow)
struct ClientHistoryDesignScoreTests {

    static let specPath = "OvationHostedTests/DesignScore/ClientHistory/built.json"
    static let settledPath = "OvationHostedTests/DesignScore/ClientHistory/settled.json"

    /// What a row draws, in order, read off the view.
    private static func texts(of row: InspectableView<ViewType.Button>) -> [String] {
        row.findAll(ViewType.Text.self).compactMap { try? $0.string() }
    }

    /// The rows as the Clients screen draws them at the frame's width, each one
    /// opening its invoice.
    private static func rows(_ world: ClientHistoryWorld) -> ClientInvoiceRows {
        ClientInvoiceRows(lines: world.lines, shootUnderneath: false, open: { _ in })
    }

    @Test("the built spec names the picture of the design's own frame, the slot its rows are drawn in, and the round's fixture and width")
    func readsTheSpec() throws {
        let spec = try DesignScoreSpec(Self.specPath)
        #expect(spec.chromeSize.width == 1168)
        #expect(spec.slot == CGRect(x: 524, y: 425, width: 568, height: 244))
        #expect(try spec.fixture(ClientHistoryFixture.self).invoices.count == 5)

        // The round's own spec, which made the settled file, agrees on what both
        // sides draw: the same fixture file, at the same width.
        let repository = spec.fixtureURL.deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let settled = try #require(try JSONSerialization.jsonObject(
            with: Data(contentsOf: repository.appending(path: Self.settledPath))) as? [String: Any])
        #expect(settled["fixture"] as? String == spec.fixtureURL.lastPathComponent)
        let frames = try #require(settled["frames"] as? [[String: Any]])
        #expect(frames.map { $0["id"] as? String } == ["f1"])
        #expect(frames.first?["width"] as? Int == Int(spec.chromeSize.width))
    }

    @Test("the rows drawn for the score are the fixture's five invoices, each in the words the Clients screen derives from the store")
    func drawsTheFixturesInvoices() throws {
        let fixture = try DesignScoreSpec(Self.specPath).fixture(ClientHistoryFixture.self)
        let world = try ClientHistoryWorld(fixture)
        let derived = world.lines.map {
            ClientHistoryFixture.Row(n: $0.number, s: $0.shoot, d: $0.date, amt: $0.amount, w: $0.status)
        }
        #expect(derived == fixture.invoices)

        // And they reach the view, a row each, in the fixture's order.
        let drawn = try Self.rows(world).inspect().findAll(ViewType.Button.self).map(Self.texts)
        #expect(drawn == fixture.invoices.map {
            [$0.n, $0.s, $0.d, $0.amt, $0.w, ClientInvoiceRows.chevron]
        })
    }

    @Test("the frame's window is wide enough that the app draws each shoot beside its figures, as the frame does")
    func theFrameIsTheWideRow() throws {
        let spec = try DesignScoreSpec(Self.specPath)
        // The page is the slot and the 24 points of padding either side of it.
        #expect(!OvationWindow.putsClientShootUnderneath(pageWidth: spec.slot.width + 48))
    }

    @Test("the client history rows as built, drawn for the design score")
    func matchesTheSettledDesign() throws {
        guard let folder = DesignScoreSpec.captureFolder else {
            print("DESIGN SCORE: no TEST_RUNNER_DESIGN_SCORE_CAPTURE, so the client history rows were not drawn. scripts/design-score.sh draws them.")
            return
        }
        let spec = try DesignScoreSpec(Self.specPath)
        let world = try ClientHistoryWorld(spec.fixture(ClientHistoryFixture.self))
        let rows = Self.rows(world)
        // What the rows draw and say, read off the view rather than the lines it
        // was given, so a check passes only on what reached the picture.
        let found = try rows.inspect().findAll(ViewType.Button.self)
        let controls = found.count
        let texts = found.map(Self.texts)
        let named = found.map { (try? $0.accessibilityLabel().string()) ?? "" }
        let canceled = texts.filter { $0.first == "1128" }
        let expectedNames = world.lines.map { "Open invoice \($0.number), \($0.shoot)" }
        let endings = texts.map { Array($0.suffix(2)) }
        let expectedEndings = world.lines.map { [$0.status, ClientInvoiceRows.chevron] }
        try DesignScoreCapture.capture(
            folder: folder,
            build: "ClientInvoiceRows",
            view: { _ in spec.framed(rows) },
            checks: { _ in
                [
                    DesignScoreCheck("D2", ok: canceled.count == 1 && canceled.first?.contains("Cancelled") == true,
                                     detail: "the row for invoice 1128 reads \(canceled)"),
                    DesignScoreCheck("D3", ok: controls == expectedNames.count && named == expectedNames,
                                     detail: "the \(controls) rows are controls named \(named)"),
                    DesignScoreCheck("D4", ok: !endings.isEmpty && endings == expectedEndings,
                                     detail: "each row ends, after its status, \(endings)"),
                ]
            })
    }
}
