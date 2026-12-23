import SwiftData
import SwiftUI
import Testing
import ViewInspector
@testable import Ovation

struct CancelInvoiceFixture: Decodable {
    let number: String
    let venue: String
    let shootDate: String
}

@MainActor
@Suite(.timeLimit(.minutes(1)), .leavesNoWindow)
struct CancelInvoiceDesignScoreTests {

    static let specPath = "OvationHostedTests/DesignScore/CancelInvoice/built.json"
    static let settledPath = "OvationHostedTests/DesignScore/CancelInvoice/settled.json"

    enum BehindThePanel {
        case owed, paid
    }

    static let behindThePanel = BehindThePanel.owed

    private static func panel(for fixture: CancelInvoiceFixture) throws -> AskingPanelContent {
        let context = ModelContext(try OvationSchema.container(inMemory: true))
        let invoice = Invoice(client: nil, kind: .photography, invoiceDate: nil,
                              hourlyRate: Money(dollars: 250), taxRate: .newYorkCity, createdOn: nil)
        context.insert(invoice)
        let number = try #require(Int64(fixture.number), "the fixture's number is not a number")
        return CancelInvoiceAsking(invoice: invoice.persistentModelID, number: number,
                                   refusal: nil).panel
    }

    private static func day(_ key: String) throws -> BusinessDate {
        try #require(BusinessCalendar.day(forKey: key))
    }

    static func screenBehindThePanel(number: String, venue: String,
                                     _ state: BehindThePanel = behindThePanel) throws -> InvoiceScreenView {
        let context = ModelContext(try OvationSchema.container(inMemory: true))
        let client = Client(name: "Cedar Hill Youth Orchestra", taxStatus: .notExempt)
        client.setEmail("office@cedarhillyo.example")
        context.insert(client)
        let shot = try day("2026-08-29")
        let invoice = Invoice(client: client, kind: .photography, invoiceDate: shot,
                              hourlyRate: Money(dollars: 250), taxRate: .newYorkCity, createdOn: nil)
        invoice.dueDate = try day("2026-09-12")
        invoice.number = try #require(Int64(number), "the fixture's number is not a number")
        context.insert(invoice)
        let shoot = Shoot(name: "Side by Side concert", when: .dayOnly(shot), venue: venue)
        shoot.shotFrom = ClockTime("19:00")
        shoot.shotUntil = ClockTime("20:30")
        invoice.add(shoot)
        invoice.add(LineItem.hourly(hours: Hours(quarters: 6), at: Money(dollars: 250),
                                    describedAs: "Concert photography", for: shoot))
        let sent = try day("2026-09-12")
        invoice.recordSendState(.sent(route: .ovationSentIt, at: sent.instant))
        if state == .paid {
            let paid = Money(cents: 40_828)
            let payment = Payment(client: client, amount: paid, method: .check, receivedOn: sent)
            context.insert(payment)
            let allocation = PaymentAllocation(payment: payment, invoice: invoice, amount: paid,
                                               allocatedOn: sent, source: .recordedWithThePayment)
            context.insert(allocation)
            payment.allocations.append(allocation)
            invoice.allocations.append(allocation)
        }
        try context.save()
        try #require(invoice.total == .priced(Money(cents: 40_828)), "the invoice no longer comes to 408.28")
        let presenter = InvoiceScreenPresenter(invoice: invoice, footer: .fixed, launch: .beforeAnyFixture,
                                               today: sent, serviceTypes: [], documentsRoot: nil)
        return InvoiceScreenView(
            presenter: presenter, close: {},
            setDueDate: { _ in },
            payment: .init(open: {}, record: { _ in }, close: {}, markCleared: { _ in }),
            review: {},
            resend: { _ in },
            menuActions: [.editAndResend: {}, .cancel: {}],
            history: .init(isOpen: false, marked: [], toggle: {}, openPDF: { _ in }))
    }

    static func built(_ panel: AskingPanelContent, over screen: InvoiceScreenView,
                      in spec: DesignScoreSpec) -> AnyView {
        spec.framed(
            ZStack {
                screen
                InvoiceScreenView.askingSheet(.init(panel: panel, press: { _ in }, escape: nil))
            }
        )
    }

    static func footWords(under built: AnyView) throws -> [String] {
        try built.inspect().find(InvoiceScreenView.self).findAll(ViewType.Text.self)
            .compactMap { try? $0.string() }
    }

    @Test("the built spec names the picture of the design's window with its main area emptied, that area and the window, and the round's fixture and width")
    func readsTheSpec() throws {
        let spec = try DesignScoreSpec(Self.specPath)
        #expect(spec.chromeSize.width == 1112)
        #expect(spec.slot == CGRect(x: 232, y: 62, width: 856, height: 522))
        #expect(spec.window == CGRect(x: 24, y: 24, width: 1064, height: 560))
        #expect(try spec.fixture(CancelInvoiceFixture.self).number == "1042")

        let repository = spec.fixtureURL.deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let settled = try #require(try JSONSerialization.jsonObject(
            with: Data(contentsOf: repository.appending(path: Self.settledPath))) as? [String: Any])
        #expect(settled["fixture"] as? String == spec.fixtureURL.lastPathComponent)
        let frames = try #require(settled["frames"] as? [[String: Any]])
        #expect(frames.map { $0["id"] as? String } == ["f1"])
        #expect(frames.first?["width"] as? Int == Int(spec.chromeSize.width))
    }

    @Test("the panel drawn for the score is titled Cancel invoice 1042? with Keep it, Cancel it, Cancel and redraft in that order, and no other text")
    func drawsTheSettledPanel() throws {
        let spec = try DesignScoreSpec(Self.specPath)
        let panel = try Self.panel(for: spec.fixture(CancelInvoiceFixture.self))
        let texts = try AskingPanel(content: panel, press: { _ in }).inspect()
            .findAll(ViewType.Text.self).map { try $0.string() }
        #expect(texts == ["Cancel invoice 1042?", "Keep it", "Cancel it", "Cancel and redraft"])
    }

    @Test("the score draws the live invoice screen under the panel, its foot offering Remind and Record a payment while owed and Paid in full once paid")
    func drawsTheLiveScreenUnderThePanel() throws {
        let spec = try DesignScoreSpec(Self.specPath)
        let fixture = try spec.fixture(CancelInvoiceFixture.self)
        let panel = try Self.panel(for: fixture)
        #expect(Self.behindThePanel == .owed, "the score is drawn over an invoice the settled design does not draw")
        let owed = try Self.footWords(under: Self.built(
            panel, over: Self.screenBehindThePanel(number: fixture.number, venue: fixture.venue, .owed), in: spec))
        #expect(owed.contains("Record a payment") && owed.contains("Remind"), "the screen under the panel reads \(owed)")
        #expect(owed.contains("Invoice 1042"), "the screen under the panel reads \(owed)")
        #expect(owed.contains("\(fixture.venue), \(fixture.shootDate)"),
                "the screen under the panel does not write the fixture's venue under its shoot: \(owed)")
        let paid = try Self.footWords(under: Self.built(
            panel, over: Self.screenBehindThePanel(number: fixture.number, venue: fixture.venue, .paid), in: spec))
        #expect(paid.contains("Paid in full") && !paid.contains("Record a payment"),
                "the paid screen under the panel reads \(paid)")
    }

    @Test("the cancel panel as built, drawn for the design score")
    func matchesTheSettledDesign() throws {
        guard let folder = DesignScoreSpec.captureFolder else {
            print("DESIGN SCORE: no TEST_RUNNER_DESIGN_SCORE_CAPTURE, so the cancel panel was not drawn. scripts/design-score.sh draws it.")
            return
        }
        let spec = try DesignScoreSpec(Self.specPath)
        let fixture = try spec.fixture(CancelInvoiceFixture.self)
        let panel = try Self.panel(for: fixture)
        let screen = try Self.screenBehindThePanel(number: fixture.number, venue: fixture.venue)
        let drawn = try AskingPanel(content: panel, press: { _ in }).inspect()
        let texts = drawn.findAll(ViewType.Text.self).compactMap { try? $0.string() }
        let buttons = drawn.findAll(ViewType.Button.self)
            .compactMap { try? $0.labelView().text().string() }
        let besides = texts.filter { !buttons.contains($0) }
        try DesignScoreCapture.capture(
            folder: folder,
            build: "InvoiceScreenView of a sent invoice still owed, under InvoiceScreenView.askingSheet",
            view: { _ in Self.built(panel, over: screen, in: spec) },
            checks: { _ in
                [
                    DesignScoreCheck("D1", ok: besides == ["Cancel invoice 1042?"],
                                     detail: "besides its buttons the panel reads \(besides)"),
                    DesignScoreCheck("D2", ok: buttons == ["Keep it", "Cancel it", "Cancel and redraft"],
                                     detail: "the panel's buttons read, in order, \(buttons)"),
                ]
            })
    }
}
