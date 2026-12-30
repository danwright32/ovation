import Combine
import Foundation
import SwiftData
import SwiftUI
import Testing
import ViewInspector
@testable import Ovation

struct EditAndResendFixture: Decodable {
    struct Corrected: Decodable { let total: String }
    struct Entry: Decodable {
        let when: String
        let what: String
        let more: String?
        let pdf: String
    }
    struct Trouble: Decodable {
        let notKept: String
        let absent: String
    }
    struct Named: Decodable { let name: String }
    struct Paid: Decodable {
        let on: String
        let method: String
        let amount: String
    }
    let number: String
    let client: String
    let correctedOn: String
    let history: [Entry]
    let pdfTrouble: Trouble
    let shootName: String
    let shootDate: String
    let venue: String
    let sentOn: String
    let sentTotal: String
    let attemptOn: String
    let corrected: Corrected
    let extra: Named
    let second: Named
    let paid: Paid
    let owedOnceSent: String
    struct Many: Decodable { let afterRemoval: String }
    let many: Many
}

@MainActor
@Suite(.timeLimit(.minutes(1)), .leavesNoWindow)
struct EditAndResendDesignScoreTests {

    static let specPath = "OvationHostedTests/DesignScore/EditAndResend/built.json"
    static let settledPath = "OvationHostedTests/DesignScore/EditAndResend/settled.json"

    static let builtHere = ["D1", "D3", "D4", "D5", "D6", "D7", "D8", "D9", "D10",
                            "D11", "D12", "D13", "D14", "D15", "D16", "D17", "D18", "D19", "D21", "D22", "D23",
                            "D24", "D25", "D26", "D27", "D28", "D29", "D30", "D34", "D35", "D36"]

    private static func repository(beside spec: DesignScoreSpec) -> URL {
        spec.fixtureURL.deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    }

    @MainActor
    private struct Settled {
        let frames: [(id: String, draws: String)]
        let decisions: [String: [String]]
        let fixture: String
        let widths: [Int]

        init(beside spec: DesignScoreSpec) throws {
            let read = try #require(try JSONSerialization.jsonObject(
                with: Data(contentsOf: EditAndResendDesignScoreTests.repository(beside: spec).appending(path: EditAndResendDesignScoreTests.settledPath)))
                as? [String: Any])
            let listed = try #require(read["frames"] as? [[String: Any]])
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

    private struct Waiting {
        let id: PersistentIdentifier
        let screen: InvoiceScreenPresenter
        let facts: InvoiceScreenPresenter.Correcting
        let maybe: InvoiceScreenPresenter
        let earlierYear: String
        let hourly: InvoiceScreenPresenter
        let many: InvoiceScreenPresenter
        let draft: InvoiceScreenPresenter
        let draftHourly: InvoiceScreenPresenter
        let sent: EditAndResendSent
        let neitherOpens: EditAndResendSent
    }

    private static func venue() throws -> String {
        try DesignScoreSpec(specPath).fixture(EditAndResendFixture.self).venue
    }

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
                              venue: try venue())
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

    private static func endingAtNine(editing: Bool = false,
                                     matinee: Bool = false) async throws -> InvoiceScreenPresenter {
        let world = try CorrectionScreenTests.world(editing: editing, matinee: matinee, venue: try venue())
        try await world.make(.open)
        let charges = try #require(try world.corrections().first?.charges)
        let shoot = try #require(charges.shoots.first)
        try await world.make(.endTime(shoot: shoot.id, try #require(ClockTime("21:00"))))
        if editing {
            let line = try #require(charges.lines.first { $0.summary == hourlyLine })
            try await world.make(.hourlyLine(line.id, type: nil, hours: Hours(whole: 2), rate: Money(dollars: 75)))
        }
        let reader = ModelContext(world.container)
        return InvoiceScreenPresenter(
            invoice: try #require(try reader.fetch(FetchDescriptor<Invoice>()).first), footer: .fixed,
            launch: .beforeAnyFixture, today: CorrectionScreenTests.today,
            serviceTypes: try reader.fetch(FetchDescriptor<ServiceType>()), documentsRoot: nil)
    }

    private static func waiting() async throws -> Waiting {
        let fixture = try DesignScoreSpec(specPath).fixture(EditAndResendFixture.self)
        let world = try CorrectionScreenTests.world(year: 2026, venue: try venue())
        try await world.make(.open)
        let shoot = try #require(try world.corrections().first?.charges.shoots.first)
        try await world.make(.endTime(shoot: shoot.id, try #require(ClockTime("21:00"))))
        let reader = ModelContext(world.container)
        let invoice = try #require(try reader.fetch(FetchDescriptor<Invoice>()).first)
        let screen = InvoiceScreenPresenter(
            invoice: invoice, footer: .fixed, launch: .beforeAnyFixture, today: CorrectionScreenTests.today,
            serviceTypes: try reader.fetch(FetchDescriptor<ServiceType>()), documentsRoot: nil)
        let unsettled = ModelContext(world.container)
        unsettled.autosaveEnabled = false
        let begun = try #require(try unsettled.fetch(FetchDescriptor<Invoice>()).first)
        try #require(begun.correction).recordSendBegan(
            SendAttempt(destination: [], copied: [], wasRedirected: false, renderSHA256: "",
                        startedAt: CorrectionScreenTests.today.instant, document: nil),
            carrying: try #require(CorrectionSettlement(of: begun)).figures)
        let maybe = InvoiceScreenPresenter(
            invoice: begun, footer: .fixed, launch: .beforeAnyFixture, today: CorrectionScreenTests.today,
            serviceTypes: try unsettled.fetch(FetchDescriptor<ServiceType>()), documentsRoot: nil)

        let earlier = try CorrectionScreenTests.world(year: 2025, venue: try venue())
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
                       draftHourly: try draftOfTwoShoots(editing: true),
                       sent: try await EditAndResendSent(fixture, keeping: .bothOpen),
                       neitherOpens: try await EditAndResendSent(fixture, keeping: .neitherOpens))
    }

    private static func screen(_ waiting: Waiting, unsettled: Bool = false,
                               asking: AskingPanelContent? = nil) -> InvoiceScreenView {
        screen(unsettled ? waiting.maybe : waiting.screen, asking: asking)
    }

    private static func screen(_ presenter: InvoiceScreenPresenter, historyIsOpen: Bool = false,
                               asking: AskingPanelContent? = nil) -> InvoiceScreenView {
        InvoiceScreenView(
            presenter: presenter, close: {},
            setTime: { _, _, _ in },
            setDueDate: { _ in },
            forgetRefusal: { _ in },
            changeFromScratch: { _ in },
            openClients: {},
            answerTax: { _, _ in },
            addLine: { _, _ in },
            createType: { _, _ in },
            setDiscount: { _ in },
            payment: .init(open: {}, record: { _ in }, close: {}, markCleared: { _ in }),
            heldMoney: .init(apply: { _ in }, remove: { _ in }),
            deletion: .init(delete: { _ in }, close: {}),
            review: {},
            reviewOnceSaved: {},
            resend: { _ in },
            menuActions: [.editAndResend: {}, .cancel: {}],
            history: .init(isOpen: historyIsOpen, marked: [], toggle: {}, openPDF: { _ in }),
            asking: asking.map { .init(panel: $0, press: { _ in }, escape: nil) },
            correcting: presenter.correction == nil ? nil : .init(
                change: { _ in }, askToDiscard: {}, review: {},
                askWentOut: {}, askDidNotGoOut: {}, askToRemoveShoot: { _ in }),
            editingDraft: presenter.correction != nil || !presenter.mayEdit ? nil : .init(
                change: { _ in }, askToRemoveShoot: { _, _ in }),
            markUnsent: {},
            whichSend: .init(ask: {}, asking: nil, press: { _ in }, now: { .distantPast }),
            now: { .distantPast },
            leaving: PassthroughSubject<Void, Never>())
    }

    private static let leftOut: Set<String> = ["refused", "refusedTax", "refusedLine", "refusedReview", "refusedResend", "asking"]

    private static func notHanded(to view: InvoiceScreenView) -> Set<String> {
        Set(Mirror(reflecting: view).children.compactMap { handed in
            let value = Mirror(reflecting: handed.value)
            let canBeLeftOut = value.displayStyle == .optional || value.displayStyle == .dictionary
            return canBeLeftOut && value.children.isEmpty ? handed.label : nil
        })
    }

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

    static let hourlyLine = "Editing"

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

    private static func built(_ draws: String, now: Waiting,
                              fixture: EditAndResendFixture) throws -> AnyView {
        switch draws {
        case "waiting":
            return AnyView(screen(now))
        case "linepanel":
            let sheet = try lineSheet(now, fixture)
            return AnyView(ZStack { screen(now); sheet })
        case "datepanel":
            let sheet = try shootDaySheet(now)
            return AnyView(ZStack { screen(now); sheet })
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
        case "sent":
            return AnyView(screen(now.sent.screen, historyIsOpen: true))
        case "pdftrouble":
            return AnyView(screen(now.neitherOpens.screen, historyIsOpen: true))
        case "draft-shoots":
            return AnyView(screen(now.draft))
        case "draft-ask":
            return AnyView(screen(now.draft, asking: try removeBookedShoot(now)))
        case "draft-hourpanel":
            let sheet = try lineSheet(on: now.draftHourly, named: hourlyLine)
            return AnyView(ZStack { screen(now.draftHourly); sheet })
        default:
            throw DesignScoreCaptureError.unreadable("this suite draws nothing for the design's \(draws)")
        }
    }

    private struct Words {
        let texts: [String]
        let buttons: [String]
        let spoken: [String]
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

        func follows(_ label: String, _ value: String) -> Bool {
            texts.indices.contains { texts[$0] == label && $0 + 1 < texts.count && texts[$0 + 1] == value }
        }

        var besides: [String] { texts.filter { !buttons.contains($0) } }
    }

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

    private static func framed(_ draws: String, in spec: DesignScoreSpec, now: Waiting,
                               fixture: EditAndResendFixture) throws -> AnyView {
        draws == "pdf" ? try now.sent.pageFrame : spec.framed(try built(draws, now: now, fixture: fixture))
    }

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
                        && lines == [fixture.shootName, fixture.extra.name, fixture.second.name]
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
                    && words.besides.contains("August 2026") && words.buttons.suffix(2) == ["Cancel", "Save"],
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
        case "sent":
            let view = screen(now.sent.screen, historyIsOpen: true)
            return [try EditAndResendSent.readsAsAnySentInvoice(view, fixture, width: slotWidth),
                    try EditAndResendSent.eachSendCarriesOpenPDF(view, fixture)]
        case "pdftrouble":
            return [try EditAndResendSent.eachSendSaysWhyItCannotOpen(
                screen(now.neitherOpens.screen, historyIsOpen: true), fixture)]
        case "pdf":
            return [try EditAndResendSent.saysItIsCorrected(now.sent.correctedPage, fixture)]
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
            let words = try Words(screen(now.draft))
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
                    changeOnEachShootDate(try Words(screen(now.draftHourly)), fixture),
                    eachShootRowIsTwoLines(try Words(screen(now.draftHourly)), fixture)]
        default:
            throw DesignScoreCaptureError.unreadable("this suite checks nothing on the design's \(draws)")
        }
    }

    private static let slotWidth: CGFloat = 856

    @Test("the built spec names the picture of the design's own window, its main area, and the round's fixture, width and frames")
    func readsTheSpec() throws {
        let spec = try DesignScoreSpec(Self.specPath)
        #expect(spec.chromeSize.width == 1112)
        #expect(spec.slot == CGRect(x: 232, y: 62, width: Self.slotWidth, height: 522))
        #expect(spec.window == CGRect(x: 24, y: 24, width: 1064, height: 560))
        #expect(try spec.fixture(EditAndResendFixture.self).number == "1042")

        let settled = try Settled(beside: spec)
        #expect(settled.fixture == spec.fixtureURL.lastPathComponent)
        #expect(settled.frames.map(\.id) == (1...18).map { "f\($0)" })
        let pageWidth = Int(EditAndResendSent.pageSize.width + 2 * EditAndResendSent.pageAt.x)
        try #require(settled.widths.count == settled.frames.count, "a settled frame names no width")
        #expect(zip(settled.frames, settled.widths).allSatisfy { frame, width in
            width == (frame.draws == "pdf" ? pageWidth : Int(spec.chromeSize.width))
        })
        let page = try String(contentsOf: Self.repository(beside: spec).appending(path: EditAndResendSent.chromePath),
                              encoding: .utf8)
        for rule in EditAndResendSent.chromeRules {
            #expect(page.contains(rule), "the design's page is no longer drawn on \(rule)")
        }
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
        for id in Self.builtHere {
            #expect(met[id] == true, "\(id): \(said[id] ?? "no frame checked it")")
        }
    }

    enum Broken: CaseIterable {
        case aCorrectionStillWaiting, theHistoryClosed, noPDFToOpen, nothingToOpenItWith, bothPDFsOpen,
             aPageThatCorrectsNothing

        var breaks: String {
            switch self {
            case .aCorrectionStillWaiting, .theHistoryClosed: "D16"
            case .noPDFToOpen, .nothingToOpenItWith: "D17"
            case .bothPDFsOpen: "D18"
            case .aPageThatCorrectsNothing: "D19"
            }
        }
    }

    @Test("the check of D16, D17, D18 and D19 each refuses what breaks the decision it names", arguments: Broken.allCases)
    func theSentFramesChecksCanFail(_ broken: Broken) async throws {
        let fixture = try DesignScoreSpec(Self.specPath).fixture(EditAndResendFixture.self)
        let now = try await Self.waiting()
        let check: DesignScoreCheck
        switch broken {
        case .aCorrectionStillWaiting:
            check = try EditAndResendSent.readsAsAnySentInvoice(
                Self.screen(now.screen, historyIsOpen: true), fixture, width: Self.slotWidth)
        case .theHistoryClosed:
            check = try EditAndResendSent.readsAsAnySentInvoice(
                Self.screen(now.sent.screen), fixture, width: Self.slotWidth)
        case .noPDFToOpen:
            check = try EditAndResendSent.eachSendCarriesOpenPDF(
                Self.screen(now.neitherOpens.screen, historyIsOpen: true), fixture)
        case .nothingToOpenItWith:
            var view = Self.screen(now.sent.screen, historyIsOpen: true)
            view.history?.openPDF = nil
            check = try EditAndResendSent.eachSendCarriesOpenPDF(view, fixture)
        case .bothPDFsOpen:
            check = try EditAndResendSent.eachSendSaysWhyItCannotOpen(
                Self.screen(now.sent.screen, historyIsOpen: true), fixture)
        case .aPageThatCorrectsNothing:
            check = try EditAndResendSent.saysItIsCorrected(now.sent.firstPage, fixture)
        }
        #expect(check.id == broken.breaks)
        #expect(!check.ok, "\(broken) left \(check.id) met: \(check.detail)")
    }

    @Test("every invoice screen the score draws is handed each control the app hands it, so none is scored as a poorer copy")
    func everyScreenIsHandedWhatTheAppHandsIt() async throws {
        let now = try await Self.waiting()
        for draft in [now.draft, now.draftHourly] {
            #expect(Self.notHanded(to: Self.screen(draft)) == Self.leftOut.union(["correcting"]))
        }
        for corrected in [now.screen, now.maybe, now.hourly, now.many] {
            #expect(Self.notHanded(to: Self.screen(corrected)) == Self.leftOut.union(["editingDraft"]))
        }
        for sent in [now.sent.screen, now.neitherOpens.screen] {
            #expect(Self.notHanded(to: Self.screen(sent)) == Self.leftOut.union(["correcting", "editingDraft"]))
        }
        let times = try Self.screen(now.draft).inspect().findAll(TimeDigitsField.self).count
        #expect(times == 4, "the draft's two shoots are drawn with \(times) time fields, not a start and an end each")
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

        var undrawn: [String] = []
        var unread: [String] = []
        try DesignScoreCapture.capture(
            folder: folder,
            build: "InvoiceScreenView and InvoicePDF for a corrected invoice, and a draft of two shoots",
            view: { frame in
                do {
                    return try Self.framed(draws[frame] ?? "", in: spec, now: now, fixture: fixture)
                } catch {
                    undrawn.append("\(frame): \(error)")
                    return AnyView(Color.clear)
                }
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
        #expect(undrawn.isEmpty, "a frame could not be drawn, so the score has a blank in its place: \(undrawn)")
        #expect(unread.isEmpty, "a frame could not be read: \(unread)")
    }
}
