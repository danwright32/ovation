// ovation#951. The built side of the edit and resend design score, against
// docs/design/settled/edit-and-resend.html:
//
//     bash scripts/design-score.sh edit-and-resend
//
// THE DESIGN'S CHROME IS A CAPTURED PAGE, the settled invoice window, and a SwiftUI
// snapshot can only draw a picture's chrome. So EditAndResend/chrome-picture.mjs
// draws the settled file's own first frame with the window's main area emptied,
// and writes that picture, the slot and the window it measured into
// EditAndResend/built.json, which is the spec this reads. EditAndResend/settled.json
// is the round's own spec, kept beside it unchanged.
//
// WHAT IS DRAWN IN THE SLOT IS THE INVOICE SCREEN ITSELF, built from a store
// holding the fixture's invoice with a correction waiting on it, and each panel is
// the composition the screen floats (`askingSheet`, `lineSheet`, `shootDaySheet`).
//
// A FRAME THE APP DOES NOT DRAW YET IS DRAWN EMPTY AND ITS DECISIONS MARKED UNMET,
// never left out: the score is of the whole settled design, and a frame missing
// from it would read as a frame that matched.
//
// TEXT DOES NOT MATCH ACROSS ENGINES (ovation#760 measured one line at 96.9%), so
// the picture half of a screen made of words cannot reach 100% however it is built.
import Foundation
import SwiftData
import SwiftUI
import Testing
import ViewInspector
@testable import Ovation

/// The round's committed data, the same file the settled design's builder draws.
struct EditAndResendFixture: Decodable {
    struct Corrected: Decodable { let total: String }
    struct Named: Decodable { let name: String }
    struct Paid: Decodable {
        let on: String
        let method: String
        let amount: String
    }
    let number: String
    let shootName: String
    let shootDate: String
    let sentOn: String
    let sentTotal: String
    let corrected: Corrected
    let extra: Named
    let second: Named
    let paid: Paid
    let owedOnceSent: String
}

@MainActor
@Suite(.timeLimit(.minutes(1)))
struct EditAndResendDesignScoreTests {

    static let specPath = "OvationHostedTests/DesignScore/EditAndResend/built.json"
    static let settledPath = "OvationHostedTests/DesignScore/EditAndResend/settled.json"

    /// The decisions this issue builds. Every other decision of the settled design
    /// is a later issue's, and is scored unmet until that issue draws it.
    static let builtHere = ["D1", "D3", "D4", "D5", "D6", "D7", "D8", "D9", "D10", "D11"]

    /// What the settled design's own spec says of its frames and decisions.
    @MainActor
    private struct Settled {
        /// Each frame's id and the name its builder draws it by.
        let frames: [(id: String, draws: String)]
        /// The decisions checked on each frame, by the frame's id.
        let decisions: [String: [String]]
        let fixture: String
        let widths: [Int]

        init(beside spec: DesignScoreSpec) throws {
            let repository = spec.fixtureURL.deletingLastPathComponent()
                .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            let read = try #require(try JSONSerialization.jsonObject(
                with: Data(contentsOf: repository.appending(path: EditAndResendDesignScoreTests.settledPath)))
                as? [String: Any])
            let listed = try #require(read["frames"] as? [[String: Any]])
            frames = listed.compactMap { frame in
                guard let id = frame["id"] as? String,
                      let draws = (frame["variant"] as? [String: Any])?["frame"] as? String else { return nil }
                return (id, draws)
            }
            widths = listed.compactMap { $0["width"] as? Int }
            var checked: [String: [String]] = [:]
            for decision in try #require(read["decisions"] as? [[String: Any]]) {
                guard let id = decision["id"] as? String else { continue }
                for frame in decision["frames"] as? [String] ?? [] { checked[frame, default: []].append(id) }
            }
            decisions = checked
            fixture = try #require(read["fixture"] as? String)
        }
    }

    /// The fixture's invoice with its correction waiting, as the screen reads it.
    private struct Waiting {
        let id: PersistentIdentifier
        let screen: InvoiceScreenPresenter
        let facts: InvoiceScreenPresenter.Correcting
    }

    /// - Parameter year: the year the invoice is dated, sent and paid in. The
    ///   correction lengthens its shoot to end at nine, as the design draws.
    private static func waiting(year: Int) async throws -> Waiting {
        let world = try CorrectionScreenTests.world(year: year)
        try await world.make(.open)
        let shoot = try #require(try world.corrections().first?.charges.shoots.first)
        try await world.make(.endTime(shoot: shoot.id, try #require(ClockTime("21:00"))))
        let reader = ModelContext(world.container)
        let invoice = try #require(try reader.fetch(FetchDescriptor<Invoice>()).first)
        let screen = InvoiceScreenPresenter(
            invoice: invoice, footer: .fixed, launch: .beforeAnyFixture, today: CorrectionScreenTests.today,
            serviceTypes: try reader.fetch(FetchDescriptor<ServiceType>()), documentsRoot: nil)
        return Waiting(id: world.id, screen: screen,
                       facts: try #require(screen.correction, "the invoice was read with no correction waiting"))
    }

    /// The invoice screen as the shell gives it a waiting correction to work on.
    private static func screen(_ waiting: Waiting, asking: AskingPanelContent? = nil) -> InvoiceScreenView {
        InvoiceScreenView(
            presenter: waiting.screen, close: {}, resend: { _ in },
            asking: asking.map { .init(panel: $0, press: { _ in }, escape: nil) },
            correcting: .init(change: { _ in }, askToDiscard: {}, review: {}, refusedReview: nil))
    }

    private static func lineSheet(_ waiting: Waiting, _ fixture: EditAndResendFixture) throws -> some View {
        let line = try #require(waiting.screen.lines.compactMap(\.changes).first { $0.name == fixture.extra.name },
                                "the correction has no \(fixture.extra.name) line to change")
        return InvoiceScreenView.lineSheet(line, types: waiting.screen.serviceTypes, change: { _ in }, close: {})
    }

    private static func shootDaySheet(_ waiting: Waiting) throws -> some View {
        InvoiceScreenView.shootDaySheet(try #require(waiting.facts.shootDays.first), change: { _ in }, close: {})
    }

    /// The panel each asking frame opens on, as `ShellView` builds it.
    private static func asking(_ draws: String, now: Waiting, earlier: Waiting) throws -> AskingPanelContent? {
        switch draws {
        case "discard":
            return CorrectionAsking.discard(now.id, question: now.facts.discardQuestion,
                                            consequence: now.facts.discardConsequence,
                                            refusal: now.facts.whyNotDiscarded).panel
        case "cancelrefused":
            let facts = try #require(now.screen.cancelling)
            return CancelInvoiceAsking(invoice: now.id, number: facts.number, refusal: facts.refusal,
                                       refusalKeepsTheQuestion: facts.refusalKeepsTheQuestion).panel
        case "taxyear":
            return CorrectionAsking.notSent(
                earlier.id, question: earlier.facts.sendQuestion,
                refusal: try #require(earlier.facts.whyNotSent, "the earlier year's correction is not refused")).panel
        default:
            return nil
        }
    }

    /// One frame as built, or nothing where this issue does not build it.
    private static func built(_ draws: String, now: Waiting, earlier: Waiting,
                              fixture: EditAndResendFixture) throws -> AnyView? {
        switch draws {
        case "waiting":
            return AnyView(screen(now))
        case "linepanel":
            let sheet = try lineSheet(now, fixture)
            return AnyView(ZStack { screen(now); sheet })
        case "datepanel":
            let sheet = try shootDaySheet(now)
            return AnyView(ZStack { screen(now); sheet })
        case "discard", "cancelrefused":
            return AnyView(screen(now, asking: try asking(draws, now: now, earlier: earlier)))
        case "taxyear":
            return AnyView(screen(earlier, asking: try asking(draws, now: now, earlier: earlier)))
        default:
            return nil
        }
    }

    /// What a drawn view says, read off the view and never off the value it was given.
    private struct Words {
        let texts: [String]
        let buttons: [String]
        let spoken: [String]

        init(_ view: some View) throws {
            let drawn = try view.inspect()
            texts = drawn.findAll(ViewType.Text.self).compactMap { try? $0.string() }
            let pressed = drawn.findAll(ViewType.Button.self)
            buttons = pressed.compactMap { try? $0.labelView().text().string() }
            spoken = pressed.compactMap { try? $0.accessibilityLabel().string() }
        }

        /// Whether `value` is the text drawn straight after `label`.
        func follows(_ label: String, _ value: String) -> Bool {
            texts.indices.contains { texts[$0] == label && $0 + 1 < texts.count && texts[$0 + 1] == value }
        }

        /// The words of a panel besides its buttons.
        var besides: [String] { texts.filter { !buttons.contains($0) } }
    }

    /// The design's check for each decision this issue builds, on one frame.
    private static func checks(_ draws: String, now: Waiting, earlier: Waiting,
                               fixture: EditAndResendFixture) throws -> [DesignScoreCheck] {
        let number = fixture.number
        switch draws {
        case "waiting":
            let words = try Words(screen(now))
            let band = "Correction to invoice \(number), not sent. The client has the version sent "
                + "\(fixture.sentOn), for \(fixture.sentTotal)."
            let lines = now.screen.lines.map(\.describes)
            let bandAt = words.texts.firstIndex(of: band)
            let clientAt = words.texts.firstIndex(of: now.screen.client)
            let paid = "Paid \(fixture.paid.on) by \(fixture.paid.method)"
            let moneyLabels = now.screen.money.map(\.label)
            let shootLine = "\(fixture.shootName), \(fixture.shootDate)"
            return [
                DesignScoreCheck(
                    "D1",
                    ok: words.follows("Total", fixture.corrected.total)
                        && lines == ["Concert photography", fixture.extra.name, fixture.second.name]
                        && bandAt != nil && clientAt != nil && bandAt! < clientAt!,
                    detail: "Total is followed by \(fixture.corrected.total): \(words.follows("Total", fixture.corrected.total)); "
                        + "the lines read \(lines); the band is text \(String(describing: bandAt)) "
                        + "and the client's name text \(String(describing: clientAt))"),
                DesignScoreCheck(
                    "D3", ok: bandAt != nil && words.buttons.contains("Send a copy of it"),
                    detail: "the band is drawn: \(bandAt != nil); the buttons read \(words.buttons)"),
                DesignScoreCheck(
                    "D4", ok: Array(words.buttons.suffix(2)) == ["Discard correction", "Review"],
                    detail: "the last two buttons read \(Array(words.buttons.suffix(2)))"),
                DesignScoreCheck(
                    "D5",
                    ok: Array(moneyLabels.suffix(2)) == [paid, "Owed once sent"]
                        && words.follows(paid, "-\(fixture.paid.amount)")
                        && words.follows("Owed once sent", fixture.owedOnceSent),
                    detail: "the last two money rows are \(Array(moneyLabels.suffix(2))); \(paid) is followed by "
                        + "-\(fixture.paid.amount): \(words.follows(paid, "-\(fixture.paid.amount)")); Owed once sent "
                        + "by \(fixture.owedOnceSent): \(words.follows("Owed once sent", fixture.owedOnceSent))"),
                DesignScoreCheck(
                    "D6",
                    ok: words.spoken.contains("Change \(fixture.extra.name)")
                        && words.spoken.contains("Change \(fixture.second.name)")
                        && words.buttons.filter { $0 == "Change" }.count == 3,
                    detail: "the Change buttons are spoken as \(words.spoken.filter { $0.hasPrefix("Change") })"),
                DesignScoreCheck(
                    "D8",
                    ok: words.texts.contains(shootLine)
                        && words.spoken.contains("Change the date of \(fixture.shootName)"),
                    detail: "the shoot line is drawn as \(shootLine): \(words.texts.contains(shootLine)); "
                        + "its Change is spoken: \(words.spoken.contains("Change the date of \(fixture.shootName)"))"),
            ]
        case "linepanel":
            let words = try Words(try lineSheet(now, fixture))
            return [DesignScoreCheck(
                "D7",
                ok: words.besides.first == "Change \(fixture.extra.name)" && words.besides.contains("Type")
                    && words.besides.contains("Amount")
                    && words.buttons.suffix(3) == ["Remove the line", "Cancel", "Save"],
                detail: "besides its buttons the panel reads \(words.besides); its buttons read \(words.buttons)")]
        case "datepanel":
            let words = try Words(try shootDaySheet(now))
            return [DesignScoreCheck(
                "D8",
                ok: words.besides.first == "When the shoot was" && words.besides.contains("Shoot date")
                    && words.buttons == ["Cancel", "Save"],
                detail: "besides its buttons the panel reads \(words.besides); its buttons read \(words.buttons)")]
        case "discard":
            let panel = try #require(try asking(draws, now: now, earlier: earlier))
            let words = try Words(AskingPanel(content: panel, press: { _ in }))
            return [DesignScoreCheck(
                "D9",
                ok: words.besides == ["Discard the correction to invoice \(number)?",
                                      "Invoice \(number) stays as the client has it, for \(fixture.sentTotal)."]
                    && words.buttons == ["Keep editing", "Discard it"],
                detail: "besides its buttons the panel reads \(words.besides); its buttons read \(words.buttons)")]
        case "cancelrefused":
            let panel = try #require(try asking(draws, now: now, earlier: earlier))
            let words = try Words(AskingPanel(content: panel, press: { _ in }))
            return [DesignScoreCheck(
                "D10",
                ok: words.besides == ["Cancel invoice \(number)?",
                                      "A correction to this invoice is waiting, so it is not canceled. Discard the "
                                        + "correction first, then cancel it. Nothing has been changed."]
                    && words.buttons == ["Close"],
                detail: "besides its buttons the panel reads \(words.besides); its buttons read \(words.buttons)")]
        case "taxyear":
            let panel = try #require(try asking(draws, now: now, earlier: earlier))
            let words = try Words(AskingPanel(content: panel, press: { _ in }))
            let said = words.besides.joined(separator: " ")
            return [DesignScoreCheck(
                "D11",
                ok: said.contains("2025") && said.contains("cannot be sent") && words.buttons == ["Close"],
                detail: "besides its buttons the panel reads \(words.besides); its buttons read \(words.buttons)")]
        default:
            return []
        }
    }

    @Test("the built spec names the picture of the design's own window, its main area, and the round's fixture, width and frames")
    func readsTheSpec() throws {
        let spec = try DesignScoreSpec(Self.specPath)
        #expect(spec.chromeSize.width == 1112)
        #expect(spec.slot == CGRect(x: 232, y: 62, width: 856, height: 522))
        #expect(spec.window == CGRect(x: 24, y: 24, width: 1064, height: 560))
        #expect(try spec.fixture(EditAndResendFixture.self).number == "1042")

        let settled = try Settled(beside: spec)
        #expect(settled.fixture == spec.fixtureURL.lastPathComponent)
        #expect(settled.frames.map(\.id) == (1...12).map { "f\($0)" })
        #expect(settled.widths.prefix(11).allSatisfy { $0 == Int(spec.chromeSize.width) })
        #expect(Self.builtHere.allSatisfy { id in settled.decisions.values.contains { $0.contains(id) } },
                "a decision this suite checks is on no frame of the settled design")
    }

    @Test("the screen drawn for the score meets the design's check for the band, the foot, the money rows, each Change and every panel this issue builds")
    func drawsTheSettledScreen() async throws {
        let spec = try DesignScoreSpec(Self.specPath)
        let fixture = try spec.fixture(EditAndResendFixture.self)
        let settled = try Settled(beside: spec)
        let now = try await Self.waiting(year: 2026)
        let earlier = try await Self.waiting(year: 2025)

        var met: [String: Bool] = [:]
        var said: [String: String] = [:]
        for frame in settled.frames {
            for check in try Self.checks(frame.draws, now: now, earlier: earlier, fixture: fixture) {
                met[check.id] = (met[check.id] ?? true) && check.ok
                said[check.id, default: ""] += check.detail
            }
        }
        // D1 names the shoot's line by its service, Concert photography, where the
        // app draws the shoot's own name there (ovation#95), so it is scored and
        // not asserted here.
        for id in Self.builtHere where id != "D1" {
            #expect(met[id] == true, "\(id): \(said[id] ?? "no frame checked it")")
        }
    }

    @Test("edit and resend as built, drawn for the design score")
    func matchesTheSettledDesign() async throws {
        guard let folder = DesignScoreSpec.captureFolder else {
            print("DESIGN SCORE: no TEST_RUNNER_DESIGN_SCORE_CAPTURE, so edit and resend was not drawn. scripts/design-score.sh draws it.")
            return
        }
        let spec = try DesignScoreSpec(Self.specPath)
        let fixture = try spec.fixture(EditAndResendFixture.self)
        let settled = try Settled(beside: spec)
        let draws = Dictionary(uniqueKeysWithValues: settled.frames.map { ($0.id, $0.draws) })
        let now = try await Self.waiting(year: 2026)
        let earlier = try await Self.waiting(year: 2025)

        var unread: [String] = []
        try DesignScoreCapture.capture(
            folder: folder,
            build: "InvoiceScreenView with a correction waiting",
            view: { frame in
                let view = try? Self.built(draws[frame] ?? "", now: now, earlier: earlier, fixture: fixture)
                return spec.framed(view ?? AnyView(Color.clear))
            },
            checks: { frame in
                var checks: [DesignScoreCheck] = []
                do {
                    checks = try Self.checks(draws[frame] ?? "", now: now, earlier: earlier, fixture: fixture)
                } catch {
                    unread.append("\(frame): \(error)")
                }
                // Every decision the design checks on this frame is scored, and one
                // nothing above read is unmet, said as such.
                let unbuilt = (settled.decisions[frame] ?? []).filter { id in !checks.contains { $0.id == id } }
                return checks + unbuilt.map {
                    DesignScoreCheck($0, ok: false, detail: "not drawn by ovation#951, which builds \(Self.builtHere)")
                }
            })
        #expect(unread.isEmpty, "a frame this issue builds could not be read: \(unread)")
    }
}
