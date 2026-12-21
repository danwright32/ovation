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
    let attemptOn: String
    let corrected: Corrected
    let extra: Named
    let second: Named
    let paid: Paid
    let owedOnceSent: String
    /// The invoice with a second shoot, which f14 and f15 draw.
    struct Many: Decodable { let afterRemoval: String }
    let many: Many
}

@MainActor
@Suite(.timeLimit(.minutes(1)), .leavesNoWindow)
struct EditAndResendDesignScoreTests {

    static let specPath = "OvationHostedTests/DesignScore/EditAndResend/built.json"
    static let settledPath = "OvationHostedTests/DesignScore/EditAndResend/settled.json"

    /// The decisions built and checked here. Every other decision of the settled
    /// design is scored unmet until a check is written for it. D31 to D33 are
    /// verified elsewhere, by `DraftChargesWriterTests` and `DraftScreenPresenterTests`.
    static let builtHere = ["D1", "D3", "D4", "D5", "D6", "D7", "D8", "D9", "D10",
                            "D11", "D12", "D13", "D14", "D15", "D21", "D22", "D23", "D24",
                            "D25", "D26", "D27", "D28", "D29", "D30", "D34", "D35", "D36"]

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
            // A draft's frame is named by its builder's `draft` variant (ovation#1053).
            frames = listed.compactMap { frame in
                guard let id = frame["id"] as? String, let variant = frame["variant"] as? [String: Any]
                else { return nil }
                if let draws = variant["frame"] as? String { return (id, draws) }
                return (variant["draft"] as? String).map { (id, "draft-\($0)") }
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
        /// The same correction once its send was begun and Gmail never answered.
        let maybe: InvoiceScreenPresenter
        /// Why the same correction to the same invoice a year earlier is not sent.
        let earlierYear: String
        /// The same correction with Album design sent as one hour of Editing at
        /// 75.00 and corrected to two, as f13 draws (ovation#995).
        let hourly: InvoiceScreenPresenter
        /// The same correction on an invoice that also covers the next day's
        /// matinee, as f14 and f15 draw (ovation#992).
        let many: InvoiceScreenPresenter
        /// A draft for the concert and the matinee, which came from a booking, as
        /// f16 and f17 draw, and the same with two hours of Editing at 75.00 in place
        /// of Album design, as f18 draws (ovation#1053).
        let draft: InvoiceScreenPresenter
        let draftHourly: InvoiceScreenPresenter
    }

    /// The fixture's client's unsent draft for the concert, 7:00 to 9:00 PM, and the
    /// next day's matinee, 2:00 to 4:00 PM, which came from a booking.
    private static func draftOfTwoShoots(editing: Bool) throws -> InvoiceScreenPresenter {
        let container = try OvationSchema.container(inMemory: true)
        let context = ModelContext(container)
        let client = Client(name: "Cedar Hill Youth Orchestra", taxStatus: .notExempt)
        context.insert(client)
        let invoice = Invoice(client: client, kind: .photography,
                              invoiceDate: BusinessCalendar.day(forKey: "2026-08-29"),
                              hourlyRate: Money(dollars: 250), taxRate: .newYorkCity, createdOn: nil)
        invoice.dueDate = BusinessCalendar.day(forKey: "2026-09-12")
        context.insert(invoice)
        let shoots = [("Side by Side concert", "2026-08-29", "19:00", "21:00", "Concert photography"),
                      ("Side by Side matinee", "2026-08-30", "14:00", "16:00", "Matinee photography")]
        for (name, day, from, until, line) in shoots {
            let shoot = Shoot(name: name, when: .dayOnly(try #require(BusinessCalendar.day(forKey: day))),
                              venue: "Cedar Hill Arts Center")
            shoot.shotFrom = ClockTime(from)
            shoot.shotUntil = ClockTime(until)
            invoice.add(shoot)
            invoice.add(LineItem.hourly(hours: Hours(whole: 2), at: Money(dollars: 250), describedAs: line, for: shoot))
        }
        invoice.orderedShoots.last?.bookingKey = UUID().uuidString
        invoice.add(LineItem.flat(Money(dollars: 60), describedAs: "Gallery prints"))
        invoice.add(editing
            ? LineItem.hourly(hours: Hours(whole: 2), at: Money(dollars: 75), describedAs: hourlyLine)
            : LineItem.flat(Money(dollars: 75), describedAs: "Album design"))
        try context.save()
        return InvoiceScreenPresenter(invoice: invoice, footer: .fixed, launch: .beforeAnyFixture,
                                      today: CorrectionScreenTests.today,
                                      serviceTypes: try context.fetch(FetchDescriptor<ServiceType>()),
                                      documentsRoot: nil)
    }

    /// The fixture's invoice, built by `CorrectionScreenTests.world` with what is
    /// given, with its correction opened and its shoot ending at nine.
    private static func endingAtNine(editing: Bool = false,
                                     matinee: Bool = false) async throws -> InvoiceScreenPresenter {
        let world = try CorrectionScreenTests.world(editing: editing, matinee: matinee)
        try await world.make(.open)
        let charges = try #require(try world.corrections().first?.charges)
        let shoot = try #require(charges.shoots.first)
        try await world.make(.endTime(shoot: shoot.id, try #require(ClockTime("21:00"))))
        if editing {
            // SENT AS ONE HOUR, so the client has the version for 555.26 the band
            // names, and corrected to the two hours f13 draws.
            let line = try #require(charges.lines.first { $0.summary == hourlyLine })
            try await world.make(.hourlyLine(line.id, type: nil, hours: Hours(whole: 2), rate: Money(dollars: 75)))
        }
        let reader = ModelContext(world.container)
        return InvoiceScreenPresenter(
            invoice: try #require(try reader.fetch(FetchDescriptor<Invoice>()).first), footer: .fixed,
            launch: .beforeAnyFixture, today: CorrectionScreenTests.today,
            serviceTypes: try reader.fetch(FetchDescriptor<ServiceType>()), documentsRoot: nil)
    }

    /// The correction lengthens its shoot to end at nine, as the design draws.
    private static func waiting() async throws -> Waiting {
        let world = try CorrectionScreenTests.world(year: 2026)
        try await world.make(.open)
        let shoot = try #require(try world.corrections().first?.charges.shoots.first)
        try await world.make(.endTime(shoot: shoot.id, try #require(ClockTime("21:00"))))
        let reader = ModelContext(world.container)
        let invoice = try #require(try reader.fetch(FetchDescriptor<Invoice>()).first)
        let screen = InvoiceScreenPresenter(
            invoice: invoice, footer: .fixed, launch: .beforeAnyFixture, today: CorrectionScreenTests.today,
            serviceTypes: try reader.fetch(FetchDescriptor<ServiceType>()), documentsRoot: nil)
        // ITS SEND BEGUN, in a context of its own that is never saved, so the waiting
        // correction above stays as it is.
        let unsettled = ModelContext(world.container)
        unsettled.autosaveEnabled = false
        let begun = try #require(try unsettled.fetch(FetchDescriptor<Invoice>()).first)
        try #require(begun.correction).recordSendBegan(
            SendAttempt(destination: [], wasRedirected: false, renderSHA256: "",
                        startedAt: CorrectionScreenTests.today.instant, document: nil),
            carrying: try #require(CorrectionSettlement(of: begun)).figures)
        let maybe = InvoiceScreenPresenter(
            invoice: begun, footer: .fixed, launch: .beforeAnyFixture, today: CorrectionScreenTests.today,
            serviceTypes: try unsettled.fetch(FetchDescriptor<ServiceType>()), documentsRoot: nil)

        // THE SAME INVOICE A YEAR EARLIER, corrected on the same day, as f6 draws.
        let earlier = try CorrectionScreenTests.world(year: 2025)
        try await earlier.make(.open)
        let earlierShoot = try #require(try earlier.corrections().first?.charges.shoots.first)
        try await earlier.make(.endTime(shoot: earlierShoot.id, try #require(ClockTime("21:00"))))
        let read = ModelContext(earlier.container)
        let refused = CorrectionGate.refusal(
            for: try #require(try read.fetch(FetchDescriptor<Invoice>()).first), footer: .fixed,
            launch: .beforeAnyFixture, now: CorrectionScreenTests.today.instant,
            serviceTypes: Dictionary(try read.fetch(FetchDescriptor<ServiceType>()).map { ($0.id, $0) },
                                     uniquingKeysWith: { first, _ in first }))
        return Waiting(id: world.id, screen: screen,
                       facts: try #require(screen.correction, "the invoice was read with no correction waiting"),
                       maybe: maybe,
                       earlierYear: try #require(refused, "the correction to the earlier year was not refused"),
                       hourly: try await endingAtNine(editing: true),
                       many: try await endingAtNine(matinee: true),
                       draft: try draftOfTwoShoots(editing: false),
                       draftHourly: try draftOfTwoShoots(editing: true))
    }

    /// The invoice screen as the shell gives it a correction to work on: the one
    /// waiting, or the same one once its send was begun.
    private static func screen(_ waiting: Waiting, unsettled: Bool = false,
                               asking: AskingPanelContent? = nil) -> InvoiceScreenView {
        screen(unsettled ? waiting.maybe : waiting.screen, asking: asking)
    }

    private static func screen(_ presenter: InvoiceScreenPresenter,
                               asking: AskingPanelContent? = nil) -> InvoiceScreenView {
        InvoiceScreenView(
            presenter: presenter, close: {}, resend: { _ in },
            asking: asking.map { .init(panel: $0, press: { _ in }, escape: nil) },
            correcting: .init(change: { _ in }, askToDiscard: {}, review: {},
                              askWentOut: {}, askDidNotGoOut: {}, askToRemoveShoot: { _ in }))
    }

    /// A draft's screen as the shell gives it the draft's controls.
    private static func draftScreen(_ presenter: InvoiceScreenPresenter,
                                    asking: AskingPanelContent? = nil) -> InvoiceScreenView {
        InvoiceScreenView(
            presenter: presenter, close: {}, resend: { _ in },
            asking: asking.map { .init(panel: $0, press: { _ in }, escape: nil) },
            editingDraft: .init(change: { _ in }, askToRemoveShoot: { _, _ in }))
    }

    /// The question Remove asks of the draft's matinee, as `ShellView` builds it.
    private static func removeBookedShoot(_ now: Waiting) throws -> AskingPanelContent {
        let matinee = try #require(now.draft.shoots.last, "the draft has no second shoot")
        let removal = try #require(now.draft.draftRemovals[matinee.charged], "the matinee offers no Remove")
        return CorrectionAsking.removeDraftShoot(now.id, shoot: matinee.charged, question: removal.question,
                                                 consequence: removal.consequence,
                                                 booked: removal.asksAboutItsBooking).panel
    }

    private static func lineSheet(_ waiting: Waiting, _ fixture: EditAndResendFixture) throws -> some View {
        try lineSheet(on: waiting.screen, named: fixture.extra.name)
    }

    private static func lineSheet(on presenter: InvoiceScreenPresenter, named name: String) throws -> some View {
        let line = try #require(presenter.lines.compactMap(\.changes).first { $0.name == name },
                                "the correction has no \(name) line to change")
        return InvoiceScreenView.lineSheet(line, types: presenter.serviceTypes, change: { _ in }, close: {})
    }

    /// The line f13 changes, charged by its own hours.
    static let hourlyLine = "Editing"

    /// The question Remove asks of the second shoot, as `ShellView` builds it.
    private static func removeShoot(_ now: Waiting) throws -> AskingPanelContent {
        let day = try #require(now.many.correction?.shootDays.last, "the correction has no second shoot")
        let removal = try #require(day.removal, "the second shoot offers no Remove")
        return CorrectionAsking.removeShoot(now.id, shoot: day.shoot, question: removal.question,
                                            consequence: removal.consequence).panel
    }

    private static func shootDaySheet(_ waiting: Waiting) throws -> some View {
        InvoiceScreenView.shootDaySheet(try #require(waiting.facts.shootDays.first), booked: waiting.screen.bookings,
                                        change: { _ in }, close: {})
    }

    /// The panel each asking frame opens on, as `ShellView` builds it.
    private static func asking(_ draws: String, now: Waiting) throws -> AskingPanelContent? {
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
            return CorrectionAsking.cannotBeSent(now.id, question: now.facts.sendQuestion,
                                                 refusal: now.earlierYear).panel
        case "wentout":
            guard case .unsettled(let consequence)? = now.maybe.correction?.foot else { return nil }
            return CorrectionAsking.wentOut(now.id, question: now.facts.wentOutQuestion,
                                            consequence: consequence).panel
        case "didnot":
            return CorrectionAsking.didNotGoOut(now.id).panel
        default:
            return nil
        }
    }

    /// One frame as built, or nothing where this issue does not build it.
    private static func built(_ draws: String, now: Waiting,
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
        // f6's panel is drawn over the invoice as it is here; the design draws the
        // year earlier beneath it, which only its dates show.
        case "discard", "cancelrefused", "taxyear":
            return AnyView(screen(now, asking: try asking(draws, now: now)))
        case "maybe":
            return AnyView(screen(now, unsettled: true))
        case "wentout", "didnot":
            return AnyView(screen(now, unsettled: true, asking: try asking(draws, now: now)))
        case "hourpanel":
            let sheet = try lineSheet(on: now.hourly, named: hourlyLine)
            return AnyView(ZStack { screen(now.hourly); sheet })
        case "removeshoot":
            return AnyView(screen(now.many))
        case "removeconfirm":
            return AnyView(screen(now.many, asking: try removeShoot(now)))
        case "draft-shoots":
            return AnyView(draftScreen(now.draft))
        case "draft-ask":
            return AnyView(draftScreen(now.draft, asking: try removeBookedShoot(now)))
        case "draft-hourpanel":
            let sheet = try lineSheet(on: now.draftHourly, named: hourlyLine)
            return AnyView(ZStack { draftScreen(now.draftHourly); sheet })
        default:
            return nil
        }
    }

    /// What a drawn view says, read off the view and never off the value it was given.
    private struct Words {
        let texts: [String]
        let buttons: [String]
        let spoken: [String]
        /// The words of each run of views laid side by side, in the order drawn.
        let lines: [[String]]

        init(_ view: some View) throws {
            let drawn = try view.inspect()
            texts = drawn.findAll(ViewType.Text.self).compactMap { try? $0.string() }
            lines = drawn.findAll(ViewType.HStack.self).map { line in
                line.findAll(ViewType.Text.self).compactMap { try? $0.string() }
            }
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

    /// D35 on one draft frame: each of the two shoot rows reads the shoot's name, then
    /// its date, then Change.
    private static func changeOnEachShootDate(_ words: Words, _ fixture: EditAndResendFixture) -> DesignScoreCheck {
        let rows = [[fixture.shootName, fixture.shootDate, "Change"],
                    ["Side by Side matinee", "30 Aug 2026", "Change"]]
        let read = rows.map { row in
            words.texts.firstIndex(of: row[0]).map { Array(words.texts[$0...].prefix(3)) } ?? []
        }
        let spoken = words.spoken.filter { $0.hasPrefix("Change the date of ") }
        return DesignScoreCheck(
            "D35",
            ok: read == rows && spoken == rows.map { "Change the date of \($0[0])" },
            detail: "the shoot rows start \(read) and their Change buttons are spoken as \(spoken)")
    }

    /// D36 on one frame that draws shoot rows: each of the two is a line reading the
    /// shoot's name, its date, Change and Remove, over a line reading Ran, the two
    /// times and what is billed.
    private static func eachShootRowIsTwoLines(_ words: Words, _ fixture: EditAndResendFixture) -> DesignScoreCheck {
        let names = [[fixture.shootName, fixture.shootDate, "Change", "Remove"],
                     ["Side by Side matinee", "30 Aug 2026", "Change", "Remove"]]
        let under = names.map { name in
            words.lines.firstIndex(of: name).flatMap { words.lines.indices.contains($0 + 1) ? words.lines[$0 + 1] : nil } ?? []
        }
        let timed = under.allSatisfy { $0.first == "Ran" && $0.contains("to") && $0.last?.contains("billed as") == true }
        return DesignScoreCheck(
            "D36",
            ok: timed,
            detail: "under a line reading each of \(names) the next line reads \(under)")
    }

    /// The design's check for each decision this issue builds, on one frame.
    private static func checks(_ draws: String, now: Waiting,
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
                    && words.buttons.suffix(2) == ["Cancel", "Save"],
                detail: "besides its buttons the panel reads \(words.besides); its buttons read \(words.buttons)")]
        case "discard":
            let panel = try #require(try asking(draws, now: now))
            let words = try Words(AskingPanel(content: panel, press: { _ in }))
            return [DesignScoreCheck(
                "D9",
                ok: words.besides == ["Discard the correction to invoice \(number)?",
                                      "Invoice \(number) stays as the client has it, for \(fixture.sentTotal)."]
                    && words.buttons == ["Keep editing", "Discard it"],
                detail: "besides its buttons the panel reads \(words.besides); its buttons read \(words.buttons)")]
        case "cancelrefused":
            let panel = try #require(try asking(draws, now: now))
            let words = try Words(AskingPanel(content: panel, press: { _ in }))
            return [DesignScoreCheck(
                "D10",
                ok: words.besides == ["Cancel invoice \(number)?",
                                      "A correction to this invoice is waiting, so it is not canceled. Discard the "
                                        + "correction first, then cancel it. Nothing has been changed."]
                    && words.buttons == ["Close"],
                detail: "besides its buttons the panel reads \(words.besides); its buttons read \(words.buttons)")]
        case "taxyear":
            let panel = try #require(try asking(draws, now: now))
            let words = try Words(AskingPanel(content: panel, press: { _ in }))
            let says = words.besides.last ?? ""
            return [DesignScoreCheck(
                "D11",
                ok: words.besides.first == "Send the correction to invoice \(number)?"
                    && says.contains("2025 tax year") && says.contains("cannot be sent")
                    && words.buttons == ["Close"],
                detail: "besides its buttons the panel reads \(words.besides); its buttons read \(words.buttons)")]
        case "maybe":
            let words = try Words(screen(now, unsettled: true))
            let band = "Correction to invoice \(number) may have gone out on \(fixture.attemptOn); Ovation could "
                + "not reach Gmail to see. Until it can, the client has either the version sent "
                + "\(fixture.sentOn), for \(fixture.sentTotal), or this one."
            return [
                DesignScoreCheck(
                    "D12", ok: words.texts.contains(band) && !words.buttons.contains("Change"),
                    detail: "the band is drawn: \(words.texts.contains(band)); the buttons read \(words.buttons)"),
                DesignScoreCheck(
                    "D13", ok: Array(words.buttons.suffix(2)) == ["It did not go out", "It went out"],
                    detail: "the last two buttons read \(Array(words.buttons.suffix(2)))"),
            ]
        case "wentout":
            let panel = try #require(try asking(draws, now: now))
            let words = try Words(AskingPanel(content: panel, press: { _ in }))
            return [DesignScoreCheck(
                "D14",
                ok: words.besides == ["Count the correction to invoice \(number)?",
                                      "Its total becomes \(fixture.corrected.total), with "
                                        + "\(fixture.owedOnceSent) outstanding."]
                    && words.buttons == ["Cancel", "It went out"],
                detail: "besides its buttons the panel reads \(words.besides); its buttons read \(words.buttons)")]
        case "didnot":
            let panel = try #require(try asking(draws, now: now))
            let words = try Words(AskingPanel(content: panel, press: { _ in }))
            return [DesignScoreCheck(
                "D15",
                ok: words.besides == ["Put the correction back to unsent?",
                                      "If it did reach the client, sending it again sends them a second copy."]
                    && words.buttons == ["Cancel", "It did not go out"],
                detail: "besides its buttons the panel reads \(words.besides); its buttons read \(words.buttons)")]
        case "hourpanel":
            let sheet = try lineSheet(on: now.hourly, named: hourlyLine)
            let words = try Words(sheet)
            let fields = try sheet.inspect().findAll(ViewType.TextField.self)
            let labels = fields.compactMap { try? $0.accessibilityLabel().string() }
            let typed = fields.compactMap { try? $0.input() }
            let amount = "Amount 150.00"
            let order = ["Change \(hourlyLine)", "Type", "Hours", "Rate", amount]
                .map { words.besides.firstIndex(of: $0) ?? -1 }
            return [
                DesignScoreCheck(
                    "D21",
                    ok: labels == ["Hours", "Rate"] && typed == ["2", "75.00"]
                        && !order.contains(-1) && order == order.sorted() && !labels.contains("Amount"),
                    detail: "the fields are \(labels) holding \(typed); besides its buttons the panel reads "
                        + "\(words.besides)"),
                DesignScoreCheck(
                    "D22", ok: Array(words.buttons.suffix(3)) == ["Remove the line", "Cancel", "Save"],
                    detail: "the panel's buttons read \(words.buttons)"),
            ]
        case "removeshoot", "removeconfirm":
            let words = try Words(screen(now.many))
            let header = "\(fixture.shootName), \(fixture.shootDate) and 1 more"
            let removes = words.spoken.filter { $0.hasPrefix("Remove ") }
            var checks = [
                DesignScoreCheck(
                    "D23",
                    ok: removes == ["Remove \(fixture.shootName)", "Remove Side by Side matinee"]
                        && words.buttons.filter { $0 == "Remove" }.count == 2,
                    detail: "the Remove buttons are spoken as \(removes)"),
                DesignScoreCheck(
                    "D26", ok: words.texts.contains(header),
                    detail: "the header is drawn as \(header): \(words.texts.contains(header))"),
                eachShootRowIsTwoLines(words, fixture),
            ]
            guard draws == "removeconfirm" else { return checks }
            let panel = try removeShoot(now)
            let asked = try Words(AskingPanel(content: panel, press: { _ in }))
            checks.append(DesignScoreCheck(
                "D24",
                ok: asked.besides == ["Remove Side by Side matinee, 30 Aug 2026?",
                                      "Its line, 2 hours for 500.00, comes off the correction, and the total "
                                        + "becomes \(fixture.many.afterRemoval)."],
                detail: "besides its buttons the question reads \(asked.besides)"))
            checks.append(DesignScoreCheck(
                "D25",
                ok: asked.buttons == ["Keep it", "Remove the shoot"]
                    && panel.actions.last?.look == .destructive,
                detail: "its buttons read \(asked.buttons), the last drawn \(String(describing: panel.actions.last?.look))"))
            return checks
        case "draft-shoots", "draft-ask":
            let words = try Words(draftScreen(now.draft))
            let removes = words.spoken.filter { $0.hasPrefix("Remove ") }
            let changes = words.spoken.filter { $0.hasPrefix("Change ") && !$0.hasPrefix("Change the date of ") }
            var checks = [DesignScoreCheck(
                "D27",
                ok: removes == ["Remove \(fixture.shootName)", "Remove Side by Side matinee"]
                    && words.buttons.filter { $0 == "Remove" }.count == 2
                    && changes == ["Change \(fixture.extra.name)", "Change \(fixture.second.name)"],
                detail: "the Remove buttons are spoken as \(removes) and the Change buttons as \(changes)"),
                          changeOnEachShootDate(words, fixture), eachShootRowIsTwoLines(words, fixture)]
            if draws == "draft-shoots" {
                let labels = now.draft.money.map(\.label)
                let banded = words.texts.contains { $0.hasPrefix("Correction to") }
                checks.append(DesignScoreCheck(
                    "D28",
                    ok: labels == ["Subtotal", "Sales tax, 8.875%", "Total"]
                        && words.follows("Subtotal", "1,135.00") && words.follows("Sales tax, 8.875%", "100.73")
                        && words.follows("Total", "1,235.73") && now.draft.correction == nil && !banded,
                    detail: "the money rows are \(labels) reading \(now.draft.money.map(\.value)); a band is drawn: \(banded)"))
                return checks
            }
            let panel = try removeBookedShoot(now)
            let asked = try Words(AskingPanel(content: panel, press: { _ in }))
            checks.append(DesignScoreCheck(
                "D29",
                ok: asked.besides == ["Remove Side by Side matinee, 30 Aug 2026?",
                                      "It came from a booking. Its line, 2 hours for 500.00, comes off this draft, "
                                        + "and the total becomes \(fixture.many.afterRemoval). Its booking is then "
                                        + "billed nowhere unless you say so."],
                detail: "besides its buttons the question reads \(asked.besides)"))
            checks.append(DesignScoreCheck(
                "D30",
                ok: asked.buttons == ["Keep it", "Bill it on its own invoice", "Never bill it"]
                    && panel.actions.last?.look == .destructive,
                detail: "its buttons read \(asked.buttons), the last drawn \(String(describing: panel.actions.last?.look))"))
            return checks
        case "draft-hourpanel":
            let sheet = try lineSheet(on: now.draftHourly, named: hourlyLine)
            let words = try Words(sheet)
            let fields = try sheet.inspect().findAll(ViewType.TextField.self)
            let labels = fields.compactMap { try? $0.accessibilityLabel().string() }
            let typed = fields.compactMap { try? $0.input() }
            let order = ["Change \(hourlyLine)", "Hours", "Rate", "Amount 150.00"]
                .map { words.besides.firstIndex(of: $0) ?? -1 }
            return [DesignScoreCheck(
                "D34",
                ok: labels == ["Hours", "Rate"] && typed == ["2", "75.00"] && !order.contains(-1)
                    && order == order.sorted(),
                detail: "the fields are \(labels) holding \(typed); besides its buttons the panel reads \(words.besides)"),
                    changeOnEachShootDate(try Words(draftScreen(now.draftHourly)), fixture),
                    eachShootRowIsTwoLines(try Words(draftScreen(now.draftHourly)), fixture)]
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
        #expect(settled.frames.map(\.id) == (1...18).map { "f\($0)" })
        // f12 is the corrected PDF page, drawn at the page's own width.
        #expect(settled.widths.enumerated().allSatisfy { $0.offset == 11 || $0.element == Int(spec.chromeSize.width) })
        #expect(Self.builtHere.allSatisfy { id in settled.decisions.values.contains { $0.contains(id) } },
                "a decision this suite checks is on no frame of the settled design")
    }

    @Test("the screen drawn for the score meets the design's check for the band, the money rows, each Change and every panel this issue builds")
    func drawsTheSettledScreen() async throws {
        let spec = try DesignScoreSpec(Self.specPath)
        let fixture = try spec.fixture(EditAndResendFixture.self)
        let settled = try Settled(beside: spec)
        let now = try await Self.waiting()

        var met: [String: Bool] = [:]
        var said: [String: String] = [:]
        for frame in settled.frames {
            for check in try Self.checks(frame.draws, now: now, fixture: fixture) {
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
        let now = try await Self.waiting()

        var unread: [String] = []
        try DesignScoreCapture.capture(
            folder: folder,
            build: "InvoiceScreenView with a correction waiting",
            view: { frame in
                let view = try? Self.built(draws[frame] ?? "", now: now, fixture: fixture)
                return spec.framed(view ?? AnyView(Color.clear))
            },
            checks: { frame in
                var checks: [DesignScoreCheck] = []
                do {
                    checks = try Self.checks(draws[frame] ?? "", now: now, fixture: fixture)
                } catch {
                    unread.append("\(frame): \(error)")
                }
                // Every decision the design checks on this frame is scored, and one
                // nothing above read is unmet, said as such.
                let unbuilt = (settled.decisions[frame] ?? []).filter { id in !checks.contains { $0.id == id } }
                return checks + unbuilt.map {
                    DesignScoreCheck($0, ok: false, detail: "not read by this suite, which checks \(Self.builtHere)")
                }
            })
        #expect(unread.isEmpty, "a frame this issue builds could not be read: \(unread)")
    }
}
