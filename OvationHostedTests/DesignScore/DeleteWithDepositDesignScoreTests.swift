import Foundation
import SwiftData
import SwiftUI
import Testing
import ViewInspector
@testable import Ovation

/// The round's committed data, the same file the settled design's builder draws.
struct DeleteWithDepositFixture: Decodable {
    struct Deposit: Decodable {
        let amount: Double
        let method: String
        let on: String
    }
    struct Figures: Decodable { let hours: String? }
    let client: String
    let clientShort: String
    let shoot: String
    let venue: String
    let shootDate: String
    let figures: Figures
    let deposit: Deposit
    let heldBefore: Double
    let today: String
}

@MainActor
@Suite(.timeLimit(.minutes(1)), .leavesNoWindow)
struct DeleteWithDepositDesignScoreTests {

    static let builtPath = "OvationHostedTests/DesignScore/DeleteWithDeposit/built.json"
    static let settledPath = "OvationHostedTests/DesignScore/DeleteWithDeposit/settled.json"

    /// What a frame of the settled design starts the panel at.
    private struct Variant {
        let answer: String?
        let amount: String?
    }

    private struct Unseedable: Error, CustomStringConvertible {
        let description: String
    }

    private static func settled() throws -> [String: Any] {
        let built = try DesignScoreSpec(builtPath)
        let url = built.chromeURL.deletingLastPathComponent().appending(path: "settled.json")
        let read = try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any]
        return try #require(read, "\(settledPath) is not a settled design spec")
    }

    private static func variants() throws -> [String: Variant] {
        let frames = try #require(try settled()["frames"] as? [[String: Any]])
        var variants: [String: Variant] = [:]
        for frame in frames {
            let id = try #require(frame["id"] as? String)
            let variant = frame["variant"] as? [String: Any]
            variants[id] = Variant(answer: variant?["answer"] as? String,
                                   amount: variant?["amount"] as? String)
        }
        return variants
    }

    /// The fixture as records, and what the invoice screen reads back about
    /// deleting the draft.
    private static func facts(_ fixture: DeleteWithDepositFixture,
                              in context: ModelContext) throws -> DraftDeletion {
        guard let comma = fixture.shoot.range(of: ", ", options: .backwards),
              let shot = PaymentTerms.read(String(fixture.shoot[comma.upperBound...])),
              let paid = PaymentTerms.read(fixture.deposit.on),
              let today = PaymentTerms.read(fixture.today),
              let amount = Money.read(String(format: "%.2f", fixture.deposit.amount)),
              let method = PaymentMethod.recordable.first(where: { $0.exportLabel == fixture.deposit.method })
        else {
            throw Unseedable(description: "the fixture's shoot, dates, amount or method is not one the app reads")
        }
        guard fixture.heldBefore == 0 else {
            throw Unseedable(description: "the fixture holds money before the deposit, which this seeds none of")
        }
        let client = Client(name: fixture.client, taxStatus: .exempt)
        context.insert(client)
        let invoice = Invoice(client: client, kind: .photography, invoiceDate: shot,
                              hourlyRate: Money(dollars: 250), taxRate: .newYorkCity, createdOn: shot)
        context.insert(invoice)
        let shoot = Shoot(name: String(fixture.shoot[..<comma.lowerBound]), when: .dayOnly(shot),
                          venue: fixture.venue)
        invoice.add(shoot)
        // Priced, because a draft with no price takes no payment against it and
        // the whole deposit would be held for the client instead.
        invoice.add(LineItem.hourly(hours: Hours(whole: 2), at: Money(dollars: 250),
                                    describedAs: "Concert photography", for: shoot))
        let payment = Payment(client: client, amount: amount, method: method, receivedOn: paid)
        context.insert(payment)
        context.insert(PaymentAllocation(payment: payment, invoice: invoice, amount: amount,
                                         allocatedOn: paid, source: .recordedWithThePayment))
        let presenter = InvoiceScreenPresenter(invoice: invoice, footer: .fixed, launch: .beforeAnyFixture, today: today, documentsRoot: nil)
        guard let deletion = presenter.deletion else {
            throw Unseedable(description: "the invoice screen offers no delete for the seeded draft")
        }
        return deletion
    }

    enum BehindThePanel {
        case waitingOnTheTimes, timed
    }

    static let behindThePanel = BehindThePanel.waitingOnTheTimes

    static func screenBehindThePanel(_ fixture: DeleteWithDepositFixture,
                                     _ state: BehindThePanel = behindThePanel) throws -> InvoiceScreenView {
        guard let comma = fixture.shoot.range(of: ", ", options: .backwards),
              let shot = PaymentTerms.read(String(fixture.shoot[comma.upperBound...])),
              let today = PaymentTerms.read(fixture.today),
              let due = BusinessCalendar.day(forKey: "2026-09-12") else {
            throw Unseedable(description: "the fixture's shoot or dates are not ones the app reads")
        }
        let context = ModelContext(try OvationSchema.container(inMemory: true))
        let client = Client(name: fixture.client, taxStatus: .exempt)
        context.insert(client)
        let invoice = Invoice(client: client, kind: .photography, invoiceDate: shot,
                              hourlyRate: Money(dollars: 250), taxRate: .newYorkCity, createdOn: shot)
        invoice.dueDate = due
        context.insert(invoice)
        let shoot = Shoot(name: String(fixture.shoot[..<comma.lowerBound]), when: .dayOnly(shot),
                          venue: fixture.venue)
        if state == .timed {
            shoot.shotFrom = ClockTime("19:00")
            shoot.shotUntil = ClockTime("20:30")
        }
        invoice.add(shoot)
        let line = LineItem.hourly(hours: Hours(whole: 1), at: Money(dollars: 250),
                                   describedAs: "Concert photography", for: shoot)
        line.hours = nil
        invoice.add(line)
        try context.save()
        let presenter = InvoiceScreenPresenter(invoice: invoice, footer: .fixed, launch: .beforeAnyFixture,
                                               today: today, documentsRoot: nil)
        return InvoiceScreenView(
            presenter: presenter, close: {},
            setTime: { _, _, _ in },
            setDueDate: { _ in },
            deletion: .init(delete: { _ in }, close: {}),
            review: {},
            history: .init(isOpen: false, marked: [], toggle: {}, openPDF: { _ in }))
    }

    static func built(_ panel: DeleteDraftPanel, over screen: InvoiceScreenView,
                      in spec: DesignScoreSpec) -> AnyView {
        spec.framed(
            ZStack {
                screen
                panel
            }
        )
    }

    private static func panel(_ facts: DraftDeletion, _ variant: Variant?) -> DeleteDraftPanel {
        var form = DraftDeletionForm(facts)
        switch variant?.answer {
        case "kept": form.answer = .kept
        case "refunded": form.answer = .refunded
        default: break
        }
        if let amount = variant?.amount { form.refund.amount = amount }
        return DeleteDraftPanel(facts: facts, starting: form, refused: nil, isDeleting: false,
                                delete: { _ in }, close: {})
    }

    /// What the design's checks read off a drawn panel.
    private struct Drawn {
        let text: [String]
        let answers: [String]
        let fields: [String]
        let pressed: [String]
        let delete: String
        let deleteIsOff: Bool

        init(_ panel: DeleteDraftPanel, facts: DraftDeletion) throws {
            let view = try panel.inspect()
            text = view.findAll(ViewType.Text.self).compactMap { try? $0.string() }
            let offered = DraftDeletionForm.Answer.allCases.map { DraftDeletionForm(facts).word(for: $0) }
            answers = text.filter { offered.contains($0) }
            fields = view.findAll(ViewType.TextField.self).compactMap { try? $0.input() }
            pressed = view.findAll(ViewType.Button.self).compactMap { button in
                guard (try? button.accessibilityValue().string()) == "chosen" else { return nil }
                return try? button.labelView().text().string()
            }
            let buttons = view.findAll(ViewType.Button.self)
            let last = try #require(buttons.last, "the panel drew no button")
            delete = try last.labelView().text().string()
            deleteIsOff = last.isDisabled()
        }
    }

    /// The design's decisions, each as its check words it, read off the panel a
    /// frame draws. The sentences are the design's own, in the fixture's names.
    private static func checks(_ frame: String, _ drawn: Drawn,
                               _ fixture: DeleteWithDepositFixture) -> [DesignScoreCheck] {
        let short = fixture.clientShort
        let asks = "\(short) paid a $500.00 deposit by Zelle on 20 Aug 2026. What happened to it?"
        var checks = [
            DesignScoreCheck("D1", ok: drawn.text.contains(asks),
                             detail: drawn.text.first { $0.contains("What happened to it?") } ?? "no question drawn"),
            DesignScoreCheck("D2", ok: drawn.answers == ["\(short) keeps it", "It was refunded"],
                             detail: drawn.answers.joined(separator: ", ")),
        ]
        if frame == "f1" {
            let why = "Say what happened to the deposit."
            checks.append(DesignScoreCheck("D3", ok: drawn.deleteIsOff && drawn.text.contains(why),
                                           detail: "delete is \(drawn.deleteIsOff ? "off" : "on"), "
                                               + (drawn.text.contains(why) ? "and the panel says why" : "and no reason is said")))
        }
        if frame == "f3" {
            checks.append(DesignScoreCheck("D4", ok: drawn.fields == ["500.00", "2 Oct 2026"] && drawn.pressed.contains("Zelle"),
                                           detail: "fields \(drawn.fields.joined(separator: ", ")), pressed \(drawn.pressed.joined(separator: ", "))"))
        }
        let line: [String: String] = [
            "f2": "The $500.00 stays on \(short), who will be holding $500.00 for their next invoice.",
            "f3": "$500.00 goes back by Zelle on 2 Oct 2026. Nothing stays on \(short).",
            "f4": "$200.00 goes back by Zelle on 2 Oct 2026. The other $300.00 stays on \(short), "
                + "who will be holding $300.00 for their next invoice.",
        ]
        if let wanted = line[frame] {
            checks.append(DesignScoreCheck("D5", ok: drawn.text.contains(wanted),
                                           detail: drawn.text.first { $0.contains("stays on") } ?? "no outcome line drawn"))
        }
        let word: [String: String] = [
            "f1": "Delete it", "f2": "Delete and keep it on \(short)",
            "f3": "Delete and record the refund", "f4": "Delete and record the refund",
        ]
        checks.append(DesignScoreCheck("D6", ok: drawn.delete == word[frame], detail: drawn.delete))
        return checks
    }

    @Test("the built side's spec names the fixture the settled design was drawn from, and a slot inside its chrome")
    func readsTheSpec() throws {
        let built = try DesignScoreSpec(Self.builtPath)
        #expect(built.chromeSize == CGSize(width: 1112, height: 900))
        #expect(built.slot == CGRect(x: 232, y: 62, width: 856, height: 522))
        #expect(built.window == CGRect(x: 24, y: 24, width: 1064, height: 560))
        #expect(try Self.settled()["fixture"] as? String == built.fixtureURL.lastPathComponent)
        let fixture = try built.fixture(DeleteWithDepositFixture.self)
        #expect(fixture.deposit.amount == 500)
        #expect(Set(try Self.variants().keys) == ["f1", "f2", "f3", "f4"])
    }

    @Test("every frame's panel is drawn from the seeded store, and reads the deposit the fixture describes")
    func seedsThePanelFromTheStore() throws {
        let built = try DesignScoreSpec(Self.builtPath)
        let fixture = try built.fixture(DeleteWithDepositFixture.self)
        let context = ModelContext(try OvationSchema.container(inMemory: true))
        let facts = try Self.facts(fixture, in: context)
        #expect(facts.client == fixture.client)
        #expect(facts.shoot == fixture.shoot)
        #expect(facts.deposit?.amount == Money(dollars: 500))
        #expect(facts.deposit?.method == .zelle)
        let variants = try Self.variants()
        let part = try Drawn(Self.panel(facts, variants["f4"]), facts: facts)
        #expect(part.fields.first == "200.00", "f4 starts at the part refund its frame names")
        #expect(part.delete == "Delete and record the refund")
    }

    @Test("the score draws the live draft under the panel, its line waiting on the times as the design draws it, and priced once timed")
    func drawsTheLiveScreenUnderThePanel() throws {
        let built = try DesignScoreSpec(Self.builtPath)
        let fixture = try built.fixture(DeleteWithDepositFixture.self)
        let context = ModelContext(try OvationSchema.container(inMemory: true))
        let panel = Self.panel(try Self.facts(fixture, in: context), try Self.variants()["f1"])
        let drawn: BehindThePanel = fixture.figures.hours == nil ? .waitingOnTheTimes : .timed
        #expect(Self.behindThePanel == drawn, "the score is drawn over a \(Self.behindThePanel) draft and the settled design draws a \(drawn) one")
        let waiting = try CancelInvoiceDesignScoreTests.footWords(under: Self.built(
            panel, over: Self.screenBehindThePanel(fixture, .waitingOnTheTimes), in: built))
        #expect(waiting.contains(fixture.client) && waiting.contains("Side by Side concert, 29 Aug 2026"),
                "the screen under the panel reads \(waiting)")
        #expect(waiting.contains("Needs the times") && !waiting.contains("375.00"),
                "the screen under the panel reads \(waiting)")
        #expect(waiting.contains("\(fixture.venue), \(fixture.shootDate)"),
                "the screen under the panel does not write the fixture's venue under its shoot: \(waiting)")
        let timed = try CancelInvoiceDesignScoreTests.footWords(under: Self.built(
            panel, over: Self.screenBehindThePanel(fixture, .timed), in: built))
        #expect(timed.contains("375.00") && !timed.contains("Needs the times"),
                "the timed screen under the panel reads \(timed)")
    }

    @Test("the Delete this draft panel as built, drawn for the design score")
    func matchesTheSettledDesign() throws {
        guard let folder = DesignScoreSpec.captureFolder else {
            print("DESIGN SCORE: no TEST_RUNNER_DESIGN_SCORE_CAPTURE, so the Delete this draft panel was not drawn. scripts/design-score.sh draws it.")
            return
        }
        let built = try DesignScoreSpec(Self.builtPath)
        let fixture = try built.fixture(DeleteWithDepositFixture.self)
        let context = ModelContext(try OvationSchema.container(inMemory: true))
        let facts = try Self.facts(fixture, in: context)
        let variants = try Self.variants()
        let screen = try Self.screenBehindThePanel(fixture)
        var unread: [String] = []
        try DesignScoreCapture.capture(
            folder: folder,
            build: "InvoiceScreenView of a draft waiting on its times, under DeleteDraftPanel",
            view: { frame in Self.built(Self.panel(facts, variants[frame]), over: screen, in: built) },
            checks: { frame in
                do {
                    let drawn = try Drawn(Self.panel(facts, variants[frame]), facts: facts)
                    return Self.checks(frame, drawn, fixture)
                } catch {
                    unread.append("\(frame): \(error)")
                    return []
                }
            })
        #expect(unread.isEmpty, "a frame's panel could not be read for its checks")
    }
}
