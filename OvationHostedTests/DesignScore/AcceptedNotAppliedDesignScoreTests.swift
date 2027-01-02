// ovation#1018. The built side of the accepted but not applied design score,
// against docs/design/settled/accepted-not-applied.html:
//
//     bash scripts/design-score.sh accepted-not-applied
//
// THE CHROME IS EDIT AND RESEND'S PICTURE. The round drew on that design's own
// capture of the invoice window, so AcceptedNotApplied/built.json names the same
// picture, slot and window, copied beside this round's own settled.json.
//
// WHAT IS DRAWN IN THE SLOT IS THE INVOICE SCREEN ITSELF, built from a store holding
// the fixture's invoice with a correction Gmail accepted and never applied: after a
// try that failed on a full disk (f1), while a try runs (f2), once the charges
// are on it (f3), and once a second correction, Gallery prints at 120.00, is on it
// too (f4, ovation#1090).
//
// D3, that opening the invoice tries by itself, is proved by
// `CorrectionScreenTests.openingAppliesTheAcceptedCorrection`, and D7 by the
// picture, so neither is read here.
import Foundation
import SwiftData
import SwiftUI
import Testing
import ViewInspector
@testable import Ovation

/// The round's committed data, the same file the settled design's builder draws.
struct AcceptedNotAppliedFixture: Decodable {
    let number: String
    let venue: String
    let attemptOn: String
    let due: String
    let owedOnceSent: String
    let history: [HistoryEntry]
    let again: Again

    struct HistoryEntry: Decodable {
        let when: String
        let what: String
        let more: String?
        let was: String?
        let pdf: String
    }

    /// The invoice once a second correction is on it.
    struct Again: Decodable {
        let history: [HistoryEntry]
    }
}

@MainActor
@Suite(.timeLimit(.minutes(1)), .leavesNoWindow)
struct AcceptedNotAppliedDesignScoreTests {

    static let specPath = "OvationHostedTests/DesignScore/AcceptedNotApplied/built.json"
    static let settledPath = "OvationHostedTests/DesignScore/AcceptedNotApplied/settled.json"

    static let builtHere = ["D1", "D2", "D4", "D5", "D6", "D8"]

    /// What the settled design's own spec says of its frames and decisions.
    @MainActor
    private struct Settled {
        /// Each frame's id and the state its builder draws it in.
        let frames: [(id: String, draws: String)]
        /// The decisions checked on each frame, by the frame's id.
        let decisions: [String: [String]]
        let fixture: String

        init(beside spec: DesignScoreSpec) throws {
            let repository = spec.fixtureURL.deletingLastPathComponent()
                .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            let read = try #require(try JSONSerialization.jsonObject(
                with: Data(contentsOf: repository.appending(path: AcceptedNotAppliedDesignScoreTests.settledPath)))
                as? [String: Any])
            let listed = try #require(read["frames"] as? [[String: Any]])
            frames = listed.compactMap { frame in
                guard let id = frame["id"] as? String,
                      let draws = (frame["variant"] as? [String: Any])?["state"] as? String else { return nil }
                return (id, draws)
            }
            var checked: [String: [String]] = [:]
            for decision in try #require(read["decisions"] as? [[String: Any]]) {
                guard let id = decision["id"] as? String else { continue }
                for frame in decision["frames"] as? [String] ?? [] { checked[frame, default: []].append(id) }
            }
            decisions = checked
            fixture = try #require(read["fixture"] as? String)
        }
    }

    struct Screens {
        let waiting: InvoiceScreenPresenter
        let applied: InvoiceScreenPresenter
        let again: InvoiceScreenPresenter
        let documents: InvoiceFootAndHistoryViewTests.Documents
    }

    static func screens() async throws -> Screens {
        let fixture = try DesignScoreSpec(specPath).fixture(AcceptedNotAppliedFixture.self)
        let world = try CorrectionScreenTests.world(year: 2026, venue: fixture.venue)
        let documents = InvoiceFootAndHistoryViewTests.Documents()
        _ = try EditAndResendSent.sendFromABooking(world, number: fixture.number, keptIn: documents)
        _ = try await CorrectionScreenTests.acceptedNotApplied(
            world, document: try documents.keep("the first correction"))
        func read() throws -> InvoiceScreenPresenter {
            let reader = ModelContext(world.container)
            return InvoiceScreenPresenter(
                invoice: try #require(try reader.fetch(FetchDescriptor<Invoice>()).first), footer: .fixed,
                launch: .beforeAnyFixture, today: CorrectionScreenTests.today,
                serviceTypes: try reader.fetch(FetchDescriptor<ServiceType>()), documentsRoot: documents.root)
        }
        let waiting = try read()
        let outcome = await CorrectionSender(modelContainer: world.container)
            .applyAccepted(on: world.id, at: CorrectionScreenTests.today.instant)
        try #require(outcome == .applied)
        let applied = try read()

        let later = CorrectionScreenTests.today.instant.addingTimeInterval(3_600)
        try await world.make(.open)
        let prints = try #require(try world.corrections().first?.charges.lines.first { $0.summary == "Gallery prints" })
        try await world.make(.line(prints.id, type: nil, amount: Money(dollars: 120)))
        _ = try CorrectionScreenTests.accepted(
            world, at: later, document: try documents.keep("the second correction"))
        let second = await CorrectionSender(modelContainer: world.container).applyAccepted(on: world.id, at: later)
        try #require(second == .applied)
        return Screens(waiting: waiting, applied: applied, again: try read(), documents: documents)
    }

    /// 3:42 PM on the day the correction went out, which f1 says it last tried.
    private static func lastTried() throws -> Date {
        var business = Calendar(identifier: .gregorian)
        business.timeZone = BusinessCalendar.timeZone
        var parts = business.dateComponents([.year, .month, .day], from: CorrectionScreenTests.today.instant)
        parts.hour = 15
        parts.minute = 42
        return try #require(business.date(from: parts))
    }

    /// - Parameter historyIsOpen: whether the history pane is open, as the design
    ///   draws it once the charges are on (edit and resend's sent frame).
    private static func screen(_ presenter: InvoiceScreenPresenter, applying: AcceptedApplyState?,
                               historyIsOpen: Bool = false) -> InvoiceScreenView {
        InvoiceScreenView(
            presenter: presenter, close: {}, resend: { _ in },
            history: .init(isOpen: historyIsOpen, marked: [], toggle: {}, openPDF: { _ in }),
            correcting: .init(change: { _ in }, askToDiscard: {}, review: {},
                              askWentOut: {}, askDidNotGoOut: {}, askToRemoveShoot: { _ in },
                              applying: applying, tryAgain: {}))
    }

    static func built(_ draws: String, now: Screens) throws -> InvoiceScreenView? {
        switch draws {
        case "failed": return screen(now.waiting, applying: .failed(.noRoomOnDisk, at: try lastTried()))
        case "trying": return screen(now.waiting, applying: .trying)
        case "applied": return screen(now.applied, applying: nil, historyIsOpen: true)
        case "again": return screen(now.again, applying: nil, historyIsOpen: true)
        default: return nil
        }
    }

    /// What a drawn screen says, read off the view and never off the value it was given.
    private struct Words {
        let texts: [String]
        let buttons: [String]
        let band: String?
        let bandButtons: [String]

        init(_ view: InvoiceScreenView) throws {
            let drawn = try view.inspect()
            texts = drawn.findAll(ViewType.Text.self).compactMap { try? $0.string() }
            buttons = drawn.findAll(ViewType.Button.self).compactMap { try? $0.labelView().text().string() }
            let bandView = try? drawn.find(viewWithAccessibilityIdentifier: InvoiceScreenView.correctionBandID)
            band = try? bandView?.find(ViewType.Text.self).string()
            bandButtons = bandView?.findAll(ViewType.Button.self)
                .compactMap { try? $0.labelView().text().string() } ?? []
        }

        /// Whether `value` is the text drawn straight after `label`.
        func follows(_ label: String, _ value: String) -> Bool {
            texts.indices.contains { texts[$0] == label && $0 + 1 < texts.count && texts[$0 + 1] == value }
        }
    }

    /// Every word a foot offers anywhere in the app, none of which this state's may.
    private static let footWords = ["Review", "Discard correction", "It went out", "It did not go out",
                                    "Record a payment", "Remind", "Send a copy of it", "Mark unsent"]

    private static func checks(_ draws: String, now: Screens,
                               fixture: AcceptedNotAppliedFixture) throws -> [DesignScoreCheck] {
        guard let view = try built(draws, now: now) else { return [] }
        let words = try Words(view)
        let number = fixture.number
        let outstanding = DesignScoreCheck(
            "D5", ok: words.follows("Outstanding", fixture.owedOnceSent) && !words.texts.contains("Owed once sent"),
            detail: "Outstanding is followed by \(fixture.owedOnceSent): "
                + "\(words.follows("Outstanding", fixture.owedOnceSent)); the texts hold Owed once sent: "
                + "\(words.texts.contains("Owed once sent")). ")
        let offered = words.buttons.filter { footWords.contains($0) }
        let footHoldsNothing = DesignScoreCheck(
            "D6", ok: offered.isEmpty && words.texts.contains { $0.contains(fixture.due) },
            detail: "the foot offers \(offered); the due date \(fixture.due) is drawn: "
                + "\(words.texts.contains { $0.contains(fixture.due) }). ")
        switch draws {
        case "failed":
            let start = "Correction to invoice \(number) went out on \(fixture.attemptOn). Ovation could not put "
                + "its charges on the invoice"
            let time = "3:42\u{a0}PM"
            let end = ": there was no room left on the disk. Last tried \(time)."
            return [
                DesignScoreCheck("D1", ok: words.band?.hasPrefix(start) == true,
                                 detail: "the band reads \(words.band ?? "nothing")"),
                DesignScoreCheck("D2", ok: words.band == start + end && words.bandButtons == ["Try again"],
                                 detail: "the band reads \(words.band ?? "nothing") with buttons \(words.bandButtons)"),
                outstanding, footHoldsNothing,
            ]
        case "trying":
            let says = "Putting the charges of the correction to invoice \(number) on the invoice."
            return [
                DesignScoreCheck("D4", ok: words.band == says && words.bandButtons.isEmpty,
                                 detail: "the band reads \(words.band ?? "nothing") with buttons \(words.bandButtons)"),
                outstanding, footHoldsNothing,
            ]
        case "applied":
            return [outstanding, replaced(words, fixture.history)]
        case "again":
            return [replaced(words, fixture.again.history)]
        default:
            return []
        }
    }

    /// D8: each correction's entry says what it replaced, in the order the design
    /// lists them, each straight under who the correction went to.
    private static func replaced(_ words: Words,
                                 _ history: [AcceptedNotAppliedFixture.HistoryEntry]) -> DesignScoreCheck {
        let wanted = history.compactMap { entry in entry.was.map { (more: entry.more, was: $0) } }
        let drawn = words.texts.indices.filter { words.texts[$0].hasPrefix("Was $") }
        let under = drawn.map { $0 > 0 ? words.texts[$0 - 1] : "" }
        let ok = !wanted.isEmpty && drawn.map { words.texts[$0] } == wanted.map(\.was)
            && under == wanted.map { $0.more ?? "" }
        return DesignScoreCheck("D8", ok: ok,
                                detail: "the history says \(drawn.map { words.texts[$0] }) under \(under); "
                                    + "the design says \(wanted.map(\.was)) under \(wanted.map { $0.more ?? "" }). ")
    }

    @Test("the built spec names the picture of the design's own window, its main area, and the round's fixture and frames")
    func readsTheSpec() throws {
        let spec = try DesignScoreSpec(Self.specPath)
        #expect(spec.chromeSize.width == 1112)
        #expect(spec.slot == CGRect(x: 232, y: 62, width: 856, height: 522))
        #expect(try spec.fixture(AcceptedNotAppliedFixture.self).number == "1042")

        let settled = try Settled(beside: spec)
        #expect(settled.fixture == spec.fixtureURL.lastPathComponent)
        #expect(settled.frames.map(\.draws) == ["failed", "trying", "applied", "again"])
        #expect(Self.builtHere.allSatisfy { id in settled.decisions.values.contains { $0.contains(id) } },
                "a decision this suite checks is on no frame of the settled design")
    }

    @Test("the screen drawn for the score meets the design's check for the band, Try again, the money block's last line, the empty foot and what each correction replaced")
    func drawsTheSettledScreen() async throws {
        let spec = try DesignScoreSpec(Self.specPath)
        let fixture = try spec.fixture(AcceptedNotAppliedFixture.self)
        let settled = try Settled(beside: spec)
        let now = try await Self.screens()

        var met: [String: Bool] = [:]
        var said: [String: String] = [:]
        for frame in settled.frames {
            for check in try Self.checks(frame.draws, now: now, fixture: fixture) {
                met[check.id] = (met[check.id] ?? true) && check.ok
                said[check.id, default: ""] += check.detail
            }
        }
        for id in Self.builtHere {
            #expect(met[id] == true, "\(id): \(said[id] ?? "no frame checked it")")
        }
    }

    @Test("accepted but not applied as built, drawn for the design score")
    func matchesTheSettledDesign() async throws {
        guard let folder = DesignScoreSpec.captureFolder else {
            print("DESIGN SCORE: no TEST_RUNNER_DESIGN_SCORE_CAPTURE, so accepted but not applied was not drawn. scripts/design-score.sh draws it.")
            return
        }
        let spec = try DesignScoreSpec(Self.specPath)
        let fixture = try spec.fixture(AcceptedNotAppliedFixture.self)
        let settled = try Settled(beside: spec)
        let draws = Dictionary(uniqueKeysWithValues: settled.frames.map { ($0.id, $0.draws) })
        let now = try await Self.screens()

        var unread: [String] = []
        try DesignScoreCapture.capture(
            folder: folder,
            build: "InvoiceScreenView with a correction Gmail accepted and not applied",
            view: { frame in
                let view = (try? Self.built(draws[frame] ?? "", now: now)).flatMap { $0 }
                return spec.framed(view.map { AnyView($0) } ?? AnyView(Color.clear))
            },
            checks: { frame in
                var checks: [DesignScoreCheck] = []
                do {
                    checks = try Self.checks(draws[frame] ?? "", now: now, fixture: fixture)
                } catch {
                    unread.append("\(frame): \(error)")
                }
                let unbuilt = (settled.decisions[frame] ?? []).filter { id in !checks.contains { $0.id == id } }
                return checks + unbuilt.map {
                    DesignScoreCheck($0, ok: false, detail: "not read by this suite, which checks \(Self.builtHere)")
                }
            })
        #expect(unread.isEmpty, "a frame could not be read: \(unread)")
    }
}
