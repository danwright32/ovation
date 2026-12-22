// ovation#1172. The built side of the sent invoice actions design score, against
// docs/design/settled/sent-invoice-actions.html:
//
//     bash scripts/design-score.sh sent-invoice-actions
//
// THE DESIGN'S CHROME IS A CAPTURED PAGE, the settled invoice window, and a SwiftUI
// snapshot can only draw a picture's chrome. So SentInvoiceActions/chrome-picture.mjs
// draws the settled file's own frame with the window's main area emptied, and writes
// that picture, the slot and the window it measured into SentInvoiceActions/built.json,
// which is the spec this reads.
//
// THE FRAMES AND DECISIONS ARE READ FROM THE SETTLED FILE ITSELF, its design-frames and
// decision-map blocks, because the round's own spec was never committed with it.
//
// WHAT IS DRAWN IN THE SLOT IS THE INVOICE SCREEN ITSELF, built from a store holding the
// fixture's invoice, sent on 12 Sep for 691.36 with 555.26 paid by check, and given
// every control the shell gives a sent invoice, so its foot draws what Dan sees.
//
// TEXT DOES NOT MATCH ACROSS ENGINES (ovation#760 measured one line at 96.9%), so the
// picture half of a screen made of words cannot reach 100% however it is built.
import Foundation
import SwiftData
import SwiftUI
import Testing
import ViewInspector
@testable import Ovation

/// The round's committed data, the same file the settled design's builder draws.
struct SentInvoiceActionsFixture: Decodable {
    struct Corrected: Decodable { let total: String }
    struct Paid: Decodable {
        let on: String
        let method: String
        let amount: String
    }
    let number: String
    let client: String
    let corrected: Corrected
    let paid: Paid
    let owedOnceSent: String
}

@MainActor
@Suite(.timeLimit(.minutes(1)), .leavesNoWindow)
struct SentInvoiceActionsDesignScoreTests {

    static let specPath = "OvationHostedTests/DesignScore/SentInvoiceActions/built.json"
    static let designPath = "docs/design/settled/sent-invoice-actions.html"

    /// The decisions checked here. D3 and D4 are proved by
    /// `InvoiceFootAndHistoryViewTests`, and D5 rests on the picture.
    static let builtHere = ["D1", "D2"]

    /// The foot's words, in the order D1 names them.
    static let footWords = ["Edit and resend", "Cancel this invoice", "Remind", "Record a payment"]

    private static let noon = Date(timeIntervalSince1970: 1_791_302_400)  // 6 Oct 2026
    private static let today = BusinessDate.stamping(noon)

    /// What the settled design itself says of its frames and decisions.
    @MainActor
    private struct Settled {
        let frames: [(id: String, width: Int)]
        /// The decisions checked on each frame, by the frame's id.
        let decisions: [String: [String]]

        init(beside spec: DesignScoreSpec) throws {
            let repository = spec.fixtureURL.deletingLastPathComponent()
                .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            let page = try String(contentsOf: repository.appending(path: SentInvoiceActionsDesignScoreTests.designPath),
                                  encoding: .utf8)
            func block(_ id: String) throws -> [String: Any] {
                let opening = "<script type=\"application/json\" id=\"\(id)\">"
                let start = try #require(page.range(of: opening), "the settled design holds no \(id) block")
                let end = try #require(page.range(of: "</script>", range: start.upperBound..<page.endIndex))
                return try #require(try JSONSerialization.jsonObject(
                    with: Data(page[start.upperBound..<end.lowerBound].utf8)) as? [String: Any])
            }
            frames = try #require(try block("design-frames")["frames"] as? [[String: Any]]).compactMap { frame in
                guard let id = frame["id"] as? String, let width = frame["width"] as? Int else { return nil }
                return (id, width)
            }
            var checked: [String: [String]] = [:]
            for decision in try #require(try block("decision-map")["decisions"] as? [[String: Any]]) {
                guard let id = decision["id"] as? String else { continue }
                for frame in decision["frames"] as? [String] ?? [] { checked[frame, default: []].append(id) }
            }
            decisions = checked
        }
    }

    private static func day(_ key: String) throws -> BusinessDate {
        try #require(BusinessCalendar.day(forKey: key))
    }

    /// Invoice 1042 as the fixture has it: the concert, 7:00 to 9:00 PM, two hours at
    /// 250.00, Gallery prints and Album design, sent on 12 Sep, and a check for 555.26
    /// received on 26 Sep and cleared on 2 Oct.
    private static func sentWithMoneyOwed(_ fixture: SentInvoiceActionsFixture) throws -> InvoiceScreenPresenter {
        let container = try OvationSchema.container(inMemory: true)
        let context = ModelContext(container)
        let client = Client(name: fixture.client, taxStatus: .notExempt)
        client.setEmail("office@cedarhillyo.example")
        context.insert(client)
        let shot = try day("2026-08-29")
        let invoice = Invoice(client: client, kind: .photography, invoiceDate: shot,
                              hourlyRate: Money(dollars: 250), taxRate: .newYorkCity, createdOn: nil)
        invoice.dueDate = try day("2026-09-12")
        invoice.number = try #require(Int64(fixture.number), "the fixture's number is not a number")
        context.insert(invoice)
        let shoot = Shoot(name: "Side by Side concert", when: .dayOnly(shot), venue: "Cedar Hill Arts Center")
        shoot.shotFrom = ClockTime("19:00")
        shoot.shotUntil = ClockTime("21:00")
        invoice.add(shoot)
        invoice.add(LineItem.hourly(hours: Hours(whole: 2), at: Money(dollars: 250),
                                    describedAs: "Concert photography", for: shoot))
        invoice.add(LineItem.flat(Money(dollars: 60), describedAs: "Gallery prints"))
        invoice.add(LineItem.flat(Money(dollars: 75), describedAs: "Album design"))
        invoice.recordSendState(.sent(route: .ovationSentIt, at: try day("2026-09-12").instant))
        let paid = Money(cents: 55_526)
        let received = try day("2026-09-26")
        let payment = Payment(client: client, amount: paid, method: .check, receivedOn: received)
        _ = payment.markCleared(on: try day("2026-10-02"))
        context.insert(payment)
        let allocation = PaymentAllocation(payment: payment, invoice: invoice, amount: paid,
                                           allocatedOn: received, source: .recordedWithThePayment)
        context.insert(allocation)
        payment.allocations.append(allocation)
        invoice.allocations.append(allocation)
        try context.save()
        try #require(invoice.total == .priced(Money(cents: 69_136)), "the fixture's invoice no longer comes to 691.36")
        return InvoiceScreenPresenter(invoice: invoice, footer: .fixed, launch: .beforeAnyFixture, today: today,
                                      serviceTypes: [], documentsRoot: nil)
    }

    /// The invoice screen with every control the shell gives a sent invoice, so each
    /// word in its foot is drawn as Dan sees it.
    private static func screen(_ presenter: InvoiceScreenPresenter) -> InvoiceScreenView {
        InvoiceScreenView(
            presenter: presenter, close: {},
            setDueDate: { _ in },
            payment: .init(open: {}, record: { _ in }, close: {}, markCleared: { _ in }),
            resend: { _ in },
            menuActions: [.editAndResend: {}, .cancel: {}],
            history: .init(isOpen: false, marked: [], toggle: {}, openPDF: { _ in }))
    }

    /// The design's checks for D1 and D2, read off the drawn screen.
    private static func checks(_ view: InvoiceScreenView) throws -> [DesignScoreCheck] {
        let drawn = try view.inspect()
        let texts = drawn.findAll(ViewType.Text.self).compactMap { try? $0.string() }
        let order = texts.filter(Self.footWords.contains)
        let quiet = drawn.findAll(QuietFootWord.self).compactMap { try? $0.actualView() }
        func quietAndPressable(_ word: String) -> Bool {
            quiet.contains { $0.word == word && $0.press != nil }
        }
        return [
            DesignScoreCheck("D1", ok: order == Self.footWords,
                             detail: "the foot's actions read, in order, \(order)"),
            DesignScoreCheck("D2", ok: quietAndPressable("Edit and resend") && quietAndPressable("Remind"),
                             detail: "the quiet foot words drawn are \(quiet.map(\.word)), pressable: "
                                 + "\(quiet.filter { $0.press != nil }.map(\.word))"),
        ]
    }

    @Test("the built spec names the picture of the design's own window, its main area, and the round's fixture, width and frame")
    func readsTheSpec() throws {
        let spec = try DesignScoreSpec(Self.specPath)
        #expect(spec.chromeSize.width == 1112)
        #expect(spec.slot == CGRect(x: 232, y: 62, width: 856, height: 522))
        #expect(spec.window == CGRect(x: 24, y: 24, width: 1064, height: 560))
        #expect(try spec.fixture(SentInvoiceActionsFixture.self).number == "1042")

        let settled = try Settled(beside: spec)
        #expect(settled.frames.map(\.id) == ["f1"])
        #expect(settled.frames.first?.width == Int(spec.chromeSize.width))
        #expect(Self.builtHere.allSatisfy { id in settled.decisions["f1"]?.contains(id) == true },
                "a decision this suite checks is on no frame of the settled design")
    }

    @Test("the screen drawn for the score reads Edit and resend, Cancel this invoice, Remind, Record a payment, the first quiet like Remind")
    func drawsTheSettledFoot() throws {
        let spec = try DesignScoreSpec(Self.specPath)
        let fixture = try spec.fixture(SentInvoiceActionsFixture.self)
        let presenter = try Self.sentWithMoneyOwed(fixture)
        #expect(presenter.correction == nil, "a correction waits, so the foot holds two words back")
        for check in try Self.checks(Self.screen(presenter)) {
            #expect(check.ok, "\(check.id): \(check.detail)")
        }
    }

    @Test("the sent invoice's foot as built, drawn for the design score")
    func matchesTheSettledDesign() throws {
        guard let folder = DesignScoreSpec.captureFolder else {
            print("DESIGN SCORE: no TEST_RUNNER_DESIGN_SCORE_CAPTURE, so the sent invoice's foot was not drawn. scripts/design-score.sh draws it.")
            return
        }
        let spec = try DesignScoreSpec(Self.specPath)
        let fixture = try spec.fixture(SentInvoiceActionsFixture.self)
        let settled = try Settled(beside: spec)
        let presenter = try Self.sentWithMoneyOwed(fixture)

        var unread: [String] = []
        try DesignScoreCapture.capture(
            folder: folder,
            build: "InvoiceScreenView for a sent invoice with money owed",
            view: { _ in spec.framed(Self.screen(presenter)) },
            checks: { frame in
                var checks: [DesignScoreCheck] = []
                do {
                    checks = try Self.checks(Self.screen(presenter))
                } catch {
                    unread.append("\(frame): \(error)")
                }
                let unbuilt = (settled.decisions[frame] ?? []).filter { id in !checks.contains { $0.id == id } }
                return checks + unbuilt.map {
                    DesignScoreCheck($0, ok: false, detail: "not read by this suite, which checks \(Self.builtHere)")
                }
            })
        #expect(unread.isEmpty, "the frame could not be read: \(unread)")
    }
}
