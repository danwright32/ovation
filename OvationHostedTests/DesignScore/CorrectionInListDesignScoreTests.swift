// ovation#1003. The built side of the correction in the list design score, against
// docs/design/settled/correction-in-list.html:
//
//     bash scripts/design-score.sh correction-in-list
//
// THE CHROMES ARE PICTURES OF THE DESIGN'S OWN FRAMES. The round drew on two captured
// pages of the invoice list, and a SwiftUI snapshot can only draw a picture's chrome,
// so CorrectionInList/chrome-picture.mjs draws f1 and f3 with what the round put in
// each slot hidden, and writes built-row.json and built-foot.json beside them. The
// frames on the row chrome are framed by the first, the foot's by the second.
//
// WHAT IS DRAWN IN THE SLOT IS THE APP'S OWN: the list's row for the fixture's
// invoice, read by `InvoiceListPresenter` from a store holding it with a correction
// not sent (f1) or one whose send is unconfirmed (f2), and the foot's line for the
// problem `UnconfirmedSends` raises over that store an hour on (f3).
//
// D4 and D5 are proved by `WaitingCorrectionTests`, the sentence and the three
// surfaces clearing, so neither is read here.
import Foundation
import SwiftData
import SwiftUI
import Testing
import ViewInspector
@testable import Ovation

/// The round's committed data, the same file the settled design's builder draws.
struct CorrectionInListFixture: Decodable {
    struct Row: Decodable {
        let c: String
        let s: String
        let d: String
        let n: String
        let a: String
    }
    let row: Row
}

@MainActor
@Suite(.timeLimit(.minutes(1)), .leavesNoWindow)
struct CorrectionInListDesignScoreTests {

    static let rowSpecPath = "OvationHostedTests/DesignScore/CorrectionInList/built-row.json"
    static let footSpecPath = "OvationHostedTests/DesignScore/CorrectionInList/built-foot.json"
    static let settledPath = "OvationHostedTests/DesignScore/CorrectionInList/settled.json"

    static let builtHere = ["D1", "D2", "D3"]

    /// What the settled design's own spec says of its frames and decisions.
    @MainActor
    private struct Settled {
        /// Each frame's id, the chrome it is drawn on and what its builder draws there.
        let frames: [(id: String, chrome: String, draws: String)]
        /// The decisions checked on each frame, by the frame's id.
        let decisions: [String: [String]]
        let fixture: String

        init(beside spec: DesignScoreSpec) throws {
            let repository = spec.fixtureURL.deletingLastPathComponent()
                .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            let read = try #require(try JSONSerialization.jsonObject(
                with: Data(contentsOf: repository.appending(path: CorrectionInListDesignScoreTests.settledPath)))
                as? [String: Any])
            let listed = try #require(read["frames"] as? [[String: Any]])
            frames = listed.compactMap { frame in
                guard let id = frame["id"] as? String, let chrome = frame["chrome"] as? String,
                      let variant = frame["variant"] as? [String: Any],
                      let draws = (variant["act"] ?? variant["short"]) as? String else { return nil }
                return (id, chrome, draws)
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

    // MARK: the fixture's store

    /// 2 Aug 2026, the shoot's day, and the day the invoice is read on, 12 days after
    /// it went out.
    private static let shot = BusinessDate.stamping(Date(timeIntervalSince1970: 1_785_672_000))
    private static let sentAt = shot.instant.addingTimeInterval(86_400)
    private static let today = BusinessDate.stamping(sentAt.addingTimeInterval(12 * 86_400))

    /// The fixture's invoice in a store, sent, unpaid and overdue on `today`, with a
    /// correction opened on it unless `correcting` is false. Overdue, so that with no
    /// correction its row draws an age and Remind for the correction's word to replace.
    private static func store(_ fixture: CorrectionInListFixture,
                              correcting: Bool = true) async throws -> (ModelContainer, PersistentIdentifier) {
        let container = try OvationSchema.container(inMemory: true)
        let context = ModelContext(container)
        let client = Client(name: fixture.row.c, taxStatus: .exempt)
        client.setEmail("office@ninthstreet.example")
        context.insert(client)
        let invoice = Invoice(client: client, kind: .photography, invoiceDate: shot,
                              hourlyRate: Money(dollars: 250), taxRate: .newYorkCity, createdOn: nil)
        invoice.number = try #require(Int64(fixture.row.n))
        invoice.dueDate = BusinessDate.stamping(sentAt)
        context.insert(invoice)
        let shoot = Shoot(name: fixture.row.s, when: .dayOnly(shot), venue: nil)
        shoot.shotFrom = ClockTime("19:00")
        shoot.shotUntil = ClockTime("22:00")
        invoice.add(shoot)
        invoice.add(LineItem.flat(Money(dollars: 960), describedAs: "Production photography"))
        invoice.recordSendState(.sent(route: .ovationSentIt, at: sentAt))
        try context.save()
        let id = invoice.persistentModelID
        if correcting { _ = try await InvoiceCorrector(modelContainer: container).open(id, on: today) }
        return (container, id)
    }

    /// Hands the correction to Gmail on `today`, and leaves Gmail's answer unknown.
    private static func handToGmail(_ container: ModelContainer) throws -> Date {
        let context = ModelContext(container)
        let correction = try #require(try context.fetch(FetchDescriptor<InvoiceCorrection>()).first)
        let invoice = try #require(correction.invoice)
        let figures = try #require(CorrectionSettlement(of: invoice)?.figures)
        let handed = today.instant
        correction.recordSendBegan(
            SendAttempt(destination: ["office@ninthstreet.example"], copied: [], wasRedirected: false,
                        renderSHA256: "abc123", startedAt: handed, document: nil),
            carrying: figures)
        correction.recordSendState(.couldNotDetermine(checkedAt: handed.addingTimeInterval(60)))
        try context.save()
        return handed
    }

    private static func row(over container: ModelContainer) throws -> InvoiceListPresenter.Row {
        let invoices = try ModelContext(container).fetch(FetchDescriptor<Invoice>())
        let list = InvoiceListPresenter(invoices: invoices, heldMoney: [:], today: today,
                                        sendsUnderWay: [], foundNotRecorded: [])
        return try #require(list.bands.flatMap(\.rows).first)
    }

    /// What each frame is drawn from.
    private struct Screens {
        /// The same invoice with no correction, which the row checks hold against.
        let uncorrected: InvoiceListPresenter.Row
        let notSent: InvoiceListPresenter.Row
        let unconfirmed: InvoiceListPresenter.Row
        /// The open problems an hour after the send, oldest notice first.
        let problems: [Problem]
    }

    private static func screens(_ fixture: CorrectionInListFixture) async throws -> Screens {
        let uncorrected = try row(over: try await store(fixture, correcting: false).0)
        let (container, _) = try await store(fixture)
        let notSent = try row(over: container)
        let handed = try handToGmail(container)
        let unconfirmed = try row(over: container)
        let problems = ProblemsStore(journal: InMemoryProblemsJournal())
        _ = problems.raise(kind: .exportWritten, subject: "year-end-export-2026", sentence: "The 2026 export was written.",
                           now: handed.addingTimeInterval(-86_400), ifOpenAndRead: .showAgain)
        await UnconfirmedSends(read: UnconfirmedSends.reading(container, sentMatch: .allPassed), problems: problems,
                                     now: { handed.addingTimeInterval(3_601) }).pass()
        return Screens(uncorrected: uncorrected, notSent: notSent, unconfirmed: unconfirmed,
                       problems: problems.open)
    }

    // MARK: what each frame draws

    private static func line(_ row: InvoiceListPresenter.Row, in spec: DesignScoreSpec) -> some View {
        InvoiceListLine(row: row, idle: false,
                        shootUnderneath: OvationWindow.putsShootUnderneath(listWidth: spec.slot.width),
                        selected: .constant(nil), open: { _ in }, review: { _ in },
                        remind: { _ in })
            .ovationAppearance()
    }

    private static func footLine(_ problems: [Problem]) throws -> some View {
        let grouping = RailFoot.Grouping(problems)
        let newest = try #require(grouping.lines.first)
        return RailFootLine(name: grouping.name(of: newest), read: {}, isReading: .constant(false),
                            reading: FootReading(sentence: newest.sentence, done: {}))
            .ovationAppearance()
    }

    /// One frame as built, or nothing where the round names a state this does not draw.
    private static func built(_ draws: String, now: Screens, row rowSpec: DesignScoreSpec) throws -> AnyView? {
        switch draws {
        case InvoiceListPresenter.Action.review: return AnyView(line(now.notSent, in: rowSpec))
        case InvoiceListPresenter.Action.didItGo: return AnyView(line(now.unconfirmed, in: rowSpec))
        case "Send unconfirmed": return AnyView(try footLine(now.problems))
        default: return nil
        }
    }

    /// What a drawn view says, read off the view and never off the value it was given.
    private struct Words {
        let texts: [String]
        let buttons: [String]

        init(_ view: AnyView) throws {
            let drawn = try view.inspect()
            texts = drawn.findAll(ViewType.Text.self).compactMap { try? $0.string() }
            buttons = drawn.findAll(ViewType.Button.self).compactMap { try? $0.labelView().text().string() }
        }

        /// An age, as the row draws one: a count of days.
        var age: String? { texts.first { $0.count > 1 && $0.hasSuffix("d") && Int($0.dropLast()) != nil } }
    }

    private static func checks(_ draws: String, now: Screens, fixture: CorrectionInListFixture,
                               row rowSpec: DesignScoreSpec) throws -> [DesignScoreCheck] {
        // Without a correction the same row offers Remind under an age, so a row
        // without them shows the correction took their place.
        let control = try Words(AnyView(line(now.uncorrected, in: rowSpec)))
        let controlHolds = control.buttons == [InvoiceListPresenter.Action.remind] && control.age != nil
        func rowCheck(_ id: String, _ row: InvoiceListPresenter.Row, endsWith word: String) throws -> DesignScoreCheck {
            let words = try Words(AnyView(line(row, in: rowSpec)))
            let named = words.texts.contains(fixture.row.c) && words.texts.contains(fixture.row.s)
            return DesignScoreCheck(
                id, ok: controlHolds && named && words.buttons == [word] && words.age == nil,
                detail: "\(fixture.row.c)'s row offers \(words.buttons) and draws the age \(words.age ?? "none"); "
                    + "with no correction it offers \(control.buttons) under the age \(control.age ?? "none"). ")
        }
        switch draws {
        case InvoiceListPresenter.Action.review:
            return [try rowCheck("D1", now.notSent, endsWith: "Review")]
        case InvoiceListPresenter.Action.didItGo:
            return [try rowCheck("D2", now.unconfirmed, endsWith: "Did it go?")]
        case "Send unconfirmed":
            let words = try Words(AnyView(try footLine(now.problems)))
            let grouping = RailFoot.Grouping(now.problems)
            let following = grouping.lines.dropFirst().map { grouping.name(of: $0) }
            return [
                try rowCheck("D2", now.unconfirmed, endsWith: "Did it go?"),
                DesignScoreCheck(
                    "D3", ok: words.texts.first == "Send unconfirmed" && words.buttons == [RailFoot.readWord]
                        && following == ["2026 export written"],
                    detail: "the foot's first line reads \(words.texts.first ?? "nothing") with \(words.buttons), "
                        + "followed by \(following). "),
            ]
        default:
            return []
        }
    }

    @Test("the built specs name pictures of the design's own frames, the row's and the foot line's slots, and the round's fixture")
    func readsTheSpecs() throws {
        let row = try DesignScoreSpec(Self.rowSpecPath)
        let foot = try DesignScoreSpec(Self.footSpecPath)
        #expect(row.chromeSize.width == 1120)
        #expect(foot.chromeSize.width == 1120)
        #expect(row.slot == CGRect(x: 236, y: 476, width: 856, height: 40))
        #expect(foot.slot == CGRect(x: 49, y: 918, width: 165, height: 19))
        #expect(try row.fixture(CorrectionInListFixture.self).row.n == "1029")

        let settled = try Settled(beside: row)
        #expect(settled.fixture == row.fixtureURL.lastPathComponent)
        #expect(settled.frames.map(\.chrome) == ["row", "row", "foot"])
        #expect(settled.frames.map(\.draws) == ["Review", "Did it go?", "Send unconfirmed"])
        #expect(Self.builtHere.allSatisfy { id in settled.decisions.values.contains { $0.contains(id) } },
                "a decision this suite checks is on no frame of the settled design")
    }

    @Test("the row and the foot line drawn for the score meet the design's checks for Review, Did it go? and Send unconfirmed")
    func drawsTheSettledScreen() async throws {
        let rowSpec = try DesignScoreSpec(Self.rowSpecPath)
        let fixture = try rowSpec.fixture(CorrectionInListFixture.self)
        let settled = try Settled(beside: rowSpec)
        let now = try await Self.screens(fixture)

        var met: [String: Bool] = [:]
        var said: [String: String] = [:]
        for frame in settled.frames {
            for check in try Self.checks(frame.draws, now: now, fixture: fixture, row: rowSpec) {
                met[check.id] = (met[check.id] ?? true) && check.ok
                said[check.id, default: ""] += check.detail
            }
        }
        for id in Self.builtHere {
            #expect(met[id] == true, "\(id): \(said[id] ?? "no frame checked it")")
        }
    }

    @Test("a correction in the list as built, drawn for the design score")
    func matchesTheSettledDesign() async throws {
        guard let folder = DesignScoreSpec.captureFolder else {
            print("DESIGN SCORE: no TEST_RUNNER_DESIGN_SCORE_CAPTURE, so a correction in the list was not drawn. scripts/design-score.sh draws it.")
            return
        }
        let rowSpec = try DesignScoreSpec(Self.rowSpecPath)
        let footSpec = try DesignScoreSpec(Self.footSpecPath)
        let fixture = try rowSpec.fixture(CorrectionInListFixture.self)
        let settled = try Settled(beside: rowSpec)
        let frames = Dictionary(uniqueKeysWithValues: settled.frames.map { ($0.id, $0) })
        let now = try await Self.screens(fixture)

        var unread: [String] = []
        try DesignScoreCapture.capture(
            folder: folder,
            build: "InvoiceListLine and RailFootLine with a correction waiting",
            view: { id in
                guard let frame = frames[id] else { return rowSpec.framed(Color.clear) }
                let spec = frame.chrome == "foot" ? footSpec : rowSpec
                let view = (try? Self.built(frame.draws, now: now, row: rowSpec)).flatMap { $0 }
                return spec.framed(view ?? AnyView(Color.clear))
            },
            checks: { id in
                var checks: [DesignScoreCheck] = []
                do {
                    checks = try Self.checks(frames[id]?.draws ?? "", now: now, fixture: fixture, row: rowSpec)
                } catch {
                    unread.append("\(id): \(error)")
                }
                let unbuilt = (settled.decisions[id] ?? []).filter { decision in !checks.contains { $0.id == decision } }
                return checks + unbuilt.map {
                    DesignScoreCheck($0, ok: false, detail: "not read by this suite, which checks \(Self.builtHere)")
                }
            })
        #expect(unread.isEmpty, "a frame could not be read: \(unread)")
    }
}
