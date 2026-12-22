// ovation#1172. The built side of the sent invoice actions design score, against
// docs/design/settled/sent-invoice-actions.html:
//
//     bash scripts/design-score.sh sent-invoice-actions
//
// THE DESIGN'S CHROME IS A CAPTURED PAGE, the settled invoice window, and a SwiftUI
// snapshot can only draw a picture's chrome. So SentInvoiceActions/chrome-picture.mjs
// draws the settled file's own frame with the window's main area emptied, and writes
// that picture, the slot and the window it measured into SentInvoiceActions/built.json,
// which is the spec this reads. SentInvoiceActions/settled.json is the round's own spec.
//
// EVERY FRAME, DECISION AND VARIANT IS READ FROM THE DESIGN BEING SCORED, the file the
// capture names, because the design is settled again in later rounds (ovation#1080), and
// a frame this suite did not know of would otherwise be drawn as another frame.
//
// WHAT IS DRAWN IN THE SLOT IS THE INVOICE SCREEN ITSELF, built from a store holding the
// fixture's invoice, sent on 12 Sep for 691.36 with 555.26 paid by check, and given
// every control the shell gives a sent invoice, so its foot draws what Dan sees. A
// variant's `narrow` opens the history pane, which leaves the invoice its narrowest
// width, and `warning` draws the same invoice as an unsent draft whose launch day is not
// confirmed, so its foot says the longest warning there is (ovation#1080).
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
    static let roundPath = "OvationHostedTests/DesignScore/SentInvoiceActions/settled.json"

    /// The decisions checked here. D3 and D4 are proved by
    /// `InvoiceFootAndHistoryViewTests`, and D5 rests on the picture.
    static let builtHere = ["D1", "D2", "D6", "D8", "D9"]

    /// The foot's words, in the order D1 names them.
    static let footWords = ["Edit and resend", "Cancel this invoice", "Remind", "Record a payment"]

    private static let noon = Date(timeIntervalSince1970: 1_791_302_400)  // 6 Oct 2026
    private static let today = BusinessDate.stamping(noon)

    /// What a settled design says of its frames, their variants and its decisions.
    @MainActor
    private struct Settled {
        struct Frame {
            let id: String
            let width: Int
            let narrow: Bool
            let warning: Bool
        }
        let frames: [Frame]
        /// The decisions checked on each frame, by the frame's id.
        let decisions: [String: [String]]

        /// The committed design.
        init(beside spec: DesignScoreSpec) throws {
            try self.init(SentInvoiceActionsDesignScoreTests.repository(beside: spec)
                .appending(path: SentInvoiceActionsDesignScoreTests.designPath))
        }

        init(_ url: URL) throws {
            let page = try String(contentsOf: url, encoding: .utf8)
            func between(_ opening: String, _ closing: String) throws -> Substring {
                let start = try #require(page.range(of: opening), "\(url.lastPathComponent) holds no \(opening)")
                let end = try #require(page.range(of: closing, range: start.upperBound..<page.endIndex))
                return page[start.upperBound..<end.lowerBound]
            }
            func json(_ text: Substring) throws -> [String: Any] {
                try #require(try JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any])
            }
            func block(_ id: String) throws -> [String: Any] {
                try json(between("<script type=\"application/json\" id=\"\(id)\">", "</script>"))
            }
            // Each frame's variant, as make-settled.py writes it for the builder: a JSON
            // string per frame id.
            var variants: [String: [String: Any]] = [:]
            for (id, value) in try json(between("var DR_VARIANTS = ", ";\n")) {
                guard let text = value as? String else { continue }
                variants[id] = try json(Substring(text))
            }
            frames = try #require(try block("design-frames")["frames"] as? [[String: Any]]).compactMap { frame in
                guard let id = frame["id"] as? String, let width = frame["width"] as? Int else { return nil }
                let variant = variants[id] ?? [:]
                return Frame(id: id, width: width, narrow: variant["narrow"] as? Bool ?? false,
                             warning: variant["warning"] as? Bool ?? false)
            }
            var checked: [String: [String]] = [:]
            for decision in try #require(try block("decision-map")["decisions"] as? [[String: Any]]) {
                guard let id = decision["id"] as? String else { continue }
                for frame in decision["frames"] as? [String] ?? [] { checked[frame, default: []].append(id) }
            }
            decisions = checked
        }
    }

    /// The repository this file is in.
    private static func repository(beside spec: DesignScoreSpec) -> URL {
        spec.fixtureURL.deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    }

    /// The design the capture was drawn from, which `--design` may name in place of the
    /// committed one.
    private static func scored(_ folder: URL) throws -> URL {
        let capture = try #require(try JSONSerialization.jsonObject(
            with: Data(contentsOf: folder.appending(path: "capture.json"))) as? [String: Any])
        return URL(fileURLWithPath: try #require(capture["designFile"] as? String,
                                                 "the capture names no design file"))
    }

    private static func day(_ key: String) throws -> BusinessDate {
        try #require(BusinessCalendar.day(forKey: key))
    }

    /// Invoice 1042 as the fixture has it: the concert, 7:00 to 9:00 PM, two hours at
    /// 250.00, Gallery prints and Album design, sent on 12 Sep, and a check for 555.26
    /// received on 26 Sep and cleared on 2 Oct.
    private static func sentWithMoneyOwed(_ fixture: SentInvoiceActionsFixture,
                                          asDraft: Bool = false) throws -> InvoiceScreenPresenter {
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
        if asDraft {
            try context.save()
            return InvoiceScreenPresenter(invoice: invoice, footer: .fixed, launch: .notConfirmed, today: today,
                                          serviceTypes: [], documentsRoot: nil)
        }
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
    /// word in its foot is drawn as Dan sees it, in the state the frame's variant names.
    /// The warning is the review's own sentence for no contact details, the one the
    /// design draws.
    private static func screen(_ presenter: InvoiceScreenPresenter, narrow: Bool = false) -> InvoiceScreenView {
        InvoiceScreenView(
            presenter: presenter, close: {},
            setDueDate: { _ in },
            payment: .init(open: {}, record: { _ in }, close: {}, markCleared: { _ in }),
            review: {},
            resend: { _ in },
            menuActions: [.editAndResend: {}, .cancel: {}],
            history: .init(isOpen: narrow, marked: [], toggle: {}, openPDF: { _ in }))
    }

    /// The sent invoice, or for a warning frame the same invoice as a draft.
    @MainActor
    private struct Shown {
        let sent: InvoiceScreenPresenter
        let draft: InvoiceScreenPresenter

        init(_ fixture: SentInvoiceActionsFixture) throws {
            sent = try SentInvoiceActionsDesignScoreTests.sentWithMoneyOwed(fixture)
            draft = try SentInvoiceActionsDesignScoreTests.sentWithMoneyOwed(fixture, asDraft: true)
        }

        func screen(_ frame: Settled.Frame) -> InvoiceScreenView {
            SentInvoiceActionsDesignScoreTests.screen(frame.warning ? draft : sent, narrow: frame.narrow)
        }
    }

    /// D6, D8 and D9, read off the screen laid out in the design's main area, since
    /// whether a row fits, and where a sentence ends, exist only once it is laid out.
    private static func laidChecks(_ view: InvoiceScreenView, width: CGFloat) -> [DesignScoreCheck] {
        laidChecks(InvoiceFootAndHistoryViewTests.footLaid(of: view, at: width))
    }

    /// The judgment alone, so each part of it can be shown refusing a laid foot that
    /// is off by the smallest amount the design would notice.
    private static func laidChecks(_ laid: InvoiceScreenView.FootLaid) -> [DesignScoreCheck] {
        let oneRow = InvoiceScreenView.FootBand.height
        let band = laid.band
        let bandIsOneRow = band.map { $0.height <= oneRow + 0.5 } ?? false
        let gap = laid.more.flatMap { more in laid.second.map { $0.minX - more.maxX } }
        let sentence = laid.sentences.first
        let rightMargin = band.map { $0.maxX - 24 }
        let dateLine = InvoiceFootAndHistoryViewTests.dateLine
        return [
            DesignScoreCheck("D6", ok: laid.more != nil && laid.menuWords.isEmpty && bandIsOneRow
                                 && gap.map { abs($0 - InvoiceScreenView.FootBand.narrowGap) <= 0.5 } == true,
                             detail: "More drawn: \(laid.more != nil), menu words beside it: \(laid.menuWords.count), "
                                 + "the foot \(band?.height ?? 0) points tall "
                                 + "where one row is \(oneRow), More to Remind \(gap.map { "\($0)" } ?? "unmeasured")"),
            DesignScoreCheck("D8", ok: bandIsOneRow && sentence.map { said in
                                 band.map { said.maxY <= $0.minY + 0.5 } == true
                                     && rightMargin.map { abs(said.maxX - $0) <= 1 } == true } == true,
                             detail: "the warning at \(sentence.map { "\($0)" } ?? "nowhere"), the foot at "
                                 + "\(band.map { "\($0)" } ?? "nowhere"), its right margin at \(rightMargin ?? 0)"),
            DesignScoreCheck("D9", ok: laid.date.map { $0.height <= dateLine + 0.5 } == true,
                             detail: "the date is \(laid.date?.height ?? 0) points tall where one line of its type is \(dateLine)"),
        ]
    }

    /// The design's checks for D1 and D2, read off the drawn screen.
    private static func checks(_ view: InvoiceScreenView) throws -> [DesignScoreCheck] {
        let drawn = try view.inspect()
        let texts = drawn.findAll(ViewType.Text.self).compactMap { try? $0.string() }
        // The foot holds its row of every word first, then the row with More that it
        // lays out where that one does not fit (ovation#1080); D1 reads the first.
        let order = Array(texts.filter(Self.footWords.contains).prefix(Self.footWords.count))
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

    @Test("the built spec names the picture of the design's own window, its main area, and the round's fixture, width and frames")
    func readsTheSpec() throws {
        let spec = try DesignScoreSpec(Self.specPath)
        #expect(spec.chromeSize.width == 1112)
        #expect(spec.slot == CGRect(x: 232, y: 62, width: 856, height: 522))
        #expect(spec.window == CGRect(x: 24, y: 24, width: 1064, height: 560))
        #expect(try spec.fixture(SentInvoiceActionsFixture.self).number == "1042")

        let round = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf:
            Self.repository(beside: spec).appending(path: Self.roundPath))) as? [String: Any])
        #expect(round["fixture"] as? String == spec.fixtureURL.lastPathComponent)

        let settled = try Settled(beside: spec)
        let first = try #require(settled.frames.first)
        #expect(first.id == "f1" && !first.narrow && !first.warning)
        #expect(settled.frames.allSatisfy { $0.width == Int(spec.chromeSize.width) })
        #expect(Self.builtHere.allSatisfy { id in settled.decisions.values.contains { $0.contains(id) } },
                "a decision this suite checks is on no frame of the settled design")
    }

    @Test("laid out in the design's main area, each frame at the narrowest width meets D6, D8 and D9 where the design checks them")
    func drawsTheNarrowFrames() throws {
        let spec = try DesignScoreSpec(Self.specPath)
        let shown = try Shown(try spec.fixture(SentInvoiceActionsFixture.self))
        let settled = try Settled(beside: spec)
        let narrow = settled.frames.filter(\.narrow)
        #expect(!narrow.isEmpty, "the settled design has no frame at the narrowest width, so nothing was read")
        for frame in narrow {
            let owed = settled.decisions[frame.id] ?? []
            let checks = Self.laidChecks(shown.screen(frame), width: spec.slot.width).filter { owed.contains($0.id) }
            #expect(!checks.isEmpty, "\(frame.id) owes none of D6, D8 and D9")
            for check in checks {
                #expect(check.ok, "\(frame.id) \(check.id): \(check.detail)")
            }
        }
    }

    @Test("the laid out checks refuse a screen that breaks them: D6 at full width, where no More is drawn, and D8 on a sent invoice, which says no warning")
    func laidChecksCanFail() throws {
        let spec = try DesignScoreSpec(Self.specPath)
        let shown = try Shown(try spec.fixture(SentInvoiceActionsFixture.self))
        let full = Self.laidChecks(Self.screen(shown.sent), width: spec.slot.width)
        let quiet = Self.laidChecks(Self.screen(shown.sent, narrow: true), width: spec.slot.width)
        #expect(full.first { $0.id == "D6" }?.ok == false)
        #expect(quiet.first { $0.id == "D8" }?.ok == false)
    }

    /// Each moved by the least the design would see: a point past the tolerance, and
    /// the warning a point past the rule wherever it sits above it.
    enum OffByOne: CaseIterable {
        case gapAsWide, twoRows, menuWordBeside, warningOverTheRule, warningShortOfTheMargin, dateOnTwoLines

        var breaks: String {
            switch self {
            case .gapAsWide, .twoRows, .menuWordBeside: "D6"
            case .warningOverTheRule, .warningShortOfTheMargin: "D8"
            case .dateOnTwoLines: "D9"
            }
        }

        func moved(_ laid: InvoiceScreenView.FootLaid) -> InvoiceScreenView.FootLaid {
            var laid = laid
            switch self {
            case .gapAsWide: laid.second = laid.second?.offsetBy(dx: 1.5, dy: 0)
            case .twoRows: laid.band = laid.band.map { CGRect(x: $0.minX, y: $0.minY, width: $0.width,
                                                              height: $0.height + 1.5) }
            case .menuWordBeside: laid.menuWords = [laid.more ?? .zero]
            case .warningOverTheRule:
                let rule = laid.band?.minY ?? 0
                laid.sentences = laid.sentences.map { $0.offsetBy(dx: 0, dy: rule - $0.maxY + 1.5) }
            case .warningShortOfTheMargin: laid.sentences = laid.sentences.map { $0.offsetBy(dx: -2, dy: 0) }
            case .dateOnTwoLines: laid.date = laid.date.map { CGRect(x: $0.minX, y: $0.minY, width: $0.width,
                                                                     height: $0.height * 2) }
            }
            return laid
        }
    }

    @Test("each laid out check passes its narrow frame as laid, and refuses it moved off the design in the one part it judges",
          arguments: OffByOne.allCases)
    func laidChecksRefuseEachPart(_ moved: OffByOne) throws {
        let spec = try DesignScoreSpec(Self.specPath)
        let shown = try Shown(try spec.fixture(SentInvoiceActionsFixture.self))
        let warning = try #require(try Settled(beside: spec).frames.first { $0.narrow && $0.warning },
                                   "the settled design has no narrow frame with a warning")
        let sentNarrow = try #require(try Settled(beside: spec).frames.first { $0.narrow && !$0.warning },
                                      "the settled design has no narrow frame of the sent invoice")
        let frame = moved.breaks == "D6" ? sentNarrow : warning
        let laid = InvoiceFootAndHistoryViewTests.footLaid(of: shown.screen(frame), at: spec.slot.width)

        let asLaid = try #require(Self.laidChecks(laid).first { $0.id == moved.breaks })
        let offTheDesign = try #require(Self.laidChecks(moved.moved(laid)).first { $0.id == moved.breaks })

        #expect(asLaid.ok, "as laid out, \(moved.breaks) fails: \(asLaid.detail)")
        #expect(!offTheDesign.ok, "\(moved) left \(moved.breaks) passing: \(offTheDesign.detail)")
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
        let settled = try Settled(try Self.scored(folder))
        let frames = Dictionary(uniqueKeysWithValues: settled.frames.map { ($0.id, $0) })
        let shown = try Shown(fixture)

        var unread: [String] = []
        try DesignScoreCapture.capture(
            folder: folder,
            build: "InvoiceScreenView for a sent invoice with money owed",
            view: { id in
                guard let frame = frames[id] else {
                    unread.append("\(id): not a frame of \(Self.designPath)")
                    return spec.framed(Color.clear)
                }
                return spec.framed(shown.screen(frame))
            },
            checks: { id in
                let owed = settled.decisions[id] ?? []
                var checks: [DesignScoreCheck] = []
                if let frame = frames[id] {
                    do {
                        let view = shown.screen(frame)
                        checks = try (Self.checks(view)
                            + Self.laidChecks(view, width: spec.slot.width))
                            .filter { owed.contains($0.id) }
                    } catch {
                        unread.append("\(id): \(error)")
                    }
                }
                let unbuilt = owed.filter { decision in !checks.contains { $0.id == decision } }
                return checks + unbuilt.map {
                    DesignScoreCheck($0, ok: false, detail: "not read by this suite, which checks \(Self.builtHere)")
                }
            })
        #expect(unread.isEmpty, "a frame could not be drawn or read: \(unread)")
    }
}
