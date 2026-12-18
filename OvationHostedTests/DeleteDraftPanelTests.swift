import Foundation
import SwiftData
import SwiftUI
import Testing
import ViewInspector
@testable import Ovation

/// ovation#96 and ovation#692, PRD 1b and 14o. The Delete this draft panel, pressed
/// the way Dan presses it, and asserted by what its Delete hands back rather than
/// by what it draws alone (L442).
///
/// THE SENTENCES THEMSELVES ARE `DraftDeletionTests`'. What is proved here is that
/// the panel draws them, that its controls move the form they were drawn from, and
/// that the invoice screen opens it over a real draft.
@MainActor
@Suite(.timeLimit(.minutes(1)))
struct DeleteDraftPanelTests {

    private static func day(_ written: String) throws -> BusinessDate {
        try #require(PaymentTerms.read(written), "\(written) is not a date the app reads")
    }

    private static func facts(deposit: Money? = Money(dollars: 500)) throws -> DraftDeletion {
        DraftDeletion(
            client: "Cedar Hill Youth Orchestra", clientShort: "Cedar Hill",
            shoot: "Side by Side concert, 29 Aug 2026",
            deposit: try deposit.map {
                DraftDeletion.Deposit(amount: $0, arrivals: 1, method: .zelle,
                                      on: try day("20 Aug 2026"))
            },
            heldBefore: .zero, today: try day("2 Oct 2026"))
    }

    /// What the panel was asked to do.
    private final class Asked {
        var deleted: [CancelledInvoiceMoney?] = []
        var closed = 0
        var edits = 0
    }

    private static func panel(_ facts: DraftDeletion, asked: Asked, refused: String? = nil,
                              isDeleting: Bool = false) -> DeleteDraftPanel {
        DeleteDraftPanel(facts: facts, refused: refused, isDeleting: isDeleting,
                         delete: { asked.deleted.append($0) },
                         close: { asked.closed += 1 },
                         edited: { asked.edits += 1 })
    }

    private static func text(in view: some View) throws -> [String] {
        try view.inspect().findAll(ViewType.Text.self).compactMap { try? $0.string() }
    }

    private static func button(_ words: String, in view: some View) throws -> InspectableView<ViewType.Button> {
        try view.inspect().find(ViewType.Button.self, where: { button in
            (try? button.labelView().text().string()) == words
        })
    }

    // MARK: a draft with no money

    @Test("a draft with no money shows the settled panel: its sentence, Keep it and Delete it, and no question about money")
    func adraftWithNoMoneyShowsTheSettledPanel() throws {
        let asked = Asked()
        let panel = Self.panel(try Self.facts(deposit: nil), asked: asked)
        let drawn = try Self.text(in: panel)
        #expect(drawn.contains("Delete this draft"))
        #expect(drawn.contains("Cedar Hill Youth Orchestra will not be billed for Side by Side "
            + "concert, 29 Aug 2026. This draft is deleted and does not come back. Nothing else "
            + "about the shoot changes."))
        #expect(drawn.contains("Keep it"))
        #expect(drawn.contains("Delete it"))
        #expect(!drawn.contains("It was refunded"), "a draft with no money is asked nothing about money")
        #expect(!drawn.contains { $0.contains("What happened to it?") })
        #expect(!drawn.contains("Say what happened to the deposit."))

        try Self.button("Delete it", in: panel).tap()
        #expect(asked.deleted.count == 1)
        #expect(asked.deleted.first == .some(nil), "there was no money to answer for")
    }

    @Test("Keep it closes the panel and deletes nothing")
    func keepItCloses() throws {
        let asked = Asked()
        let panel = Self.panel(try Self.facts(deposit: nil), asked: asked)
        try Self.button("Keep it", in: panel).tap()
        #expect(asked.closed == 1)
        #expect(asked.deleted.isEmpty)
    }

    /// A real Escape in a real window is Keep it, and while the delete is being
    /// written it is nothing, as Keep it is then (ovation#1011).
    @Test("a real Escape closes the panel as Keep it does, and does nothing while the delete is written")
    func aRealEscapeKeepsIt() throws {
        let size = CGSize(width: 1064, height: 760)
        let asked = Asked()
        let window = RealClick.host(Self.panel(try Self.facts(), asked: asked), size: size)
        defer { window.close() }

        #expect(RealKey.escape(in: window) != .notSent)

        #expect(asked.closed == 1, "a real Escape did not close the panel")
        #expect(asked.deleted.isEmpty)

        let busy = Asked()
        let deleting = RealClick.host(Self.panel(try Self.facts(), asked: busy, isDeleting: true), size: size)
        defer { deleting.close() }

        #expect(RealKey.escape(in: deleting) != .notSent)

        #expect(busy.closed == 0, "a real Escape closed the panel while its delete was being written")
        #expect(busy.deleted.isEmpty)
    }

    // MARK: a draft holding a deposit

    @Test("a draft holding a deposit names it, offers keeping it first, and Delete does nothing until the question is answered")
    func deleteIsInertUntilAnswered() throws {
        let asked = Asked()
        let panel = Self.panel(try Self.facts(), asked: asked)
        let drawn = try Self.text(in: panel)
        #expect(drawn.contains("Cedar Hill paid a $500.00 deposit by Zelle on 20 Aug 2026. "
            + "What happened to it?"))
        #expect(drawn.contains("Say what happened to the deposit."))
        let answers = drawn.filter { $0 == "Cedar Hill keeps it" || $0 == "It was refunded" }
        #expect(answers == ["Cedar Hill keeps it", "It was refunded"])

        let delete = try Self.button("Delete it", in: panel)
        #expect(delete.isDisabled())
        #expect(throws: (any Error).self) { try delete.tap() }
        #expect(asked.deleted.isEmpty)
    }

    @Test("answering that the client keeps it states where the money goes, names the button for it, and hands the delete held for the client")
    func keepingItHandsOverHeldForTheClient() async throws {
        let asked = Asked()
        let panel = Self.panel(try Self.facts(), asked: asked)
        ViewHosting.host(view: panel)
        defer { ViewHosting.expel() }

        try await panel.inspection.inspect { view in
            try view.find(button: "Cedar Hill keeps it").tap()
        }
        try await panel.inspection.inspect { view in
            let drawn = view.findAll(ViewType.Text.self).compactMap { try? $0.string() }
            #expect(drawn.contains("The $500.00 stays on Cedar Hill, who will be holding $500.00 "
                + "for their next invoice."))
            #expect(!drawn.contains("Say what happened to the deposit."))
            try view.find(button: "Delete and keep it on Cedar Hill").tap()
        }
        #expect(asked.deleted == [.heldForTheClient])
    }

    @Test("answering that it was refunded opens the amount, date and method at the deposit, today and the deposit's method")
    func refundedOpensThePaymentFields() async throws {
        let asked = Asked()
        let panel = Self.panel(try Self.facts(), asked: asked)
        ViewHosting.host(view: panel)
        defer { ViewHosting.expel() }

        try await panel.inspection.inspect { view in
            #expect(view.findAll(ViewType.TextField.self).isEmpty,
                    "the refund's fields are drawn only once it is the answer")
            try view.find(button: "It was refunded").tap()
        }
        try await panel.inspection.inspect { view in
            let fields = view.findAll(ViewType.TextField.self)
            #expect(try fields.map { try $0.input() } == ["500.00", "2 Oct 2026"])
            let zelle = try view.find(button: "Zelle")
            #expect(try zelle.accessibilityValue().string() == "chosen")
            #expect(try view.find(button: "Check").accessibilityValue().string() == "not chosen")
            let drawn = view.findAll(ViewType.Text.self).compactMap { try? $0.string() }
            #expect(drawn.contains("$500.00 goes back by Zelle on 2 Oct 2026. Nothing stays on Cedar Hill."))
            try view.find(button: "Delete and record the refund").tap()
        }
        #expect(asked.deleted == [.refunded(amount: Money(dollars: 500),
                                            on: try Self.day("2 Oct 2026"), method: .zelle)])
    }

    @Test("a refund typed in part, by another method, hands the delete that amount and method, and says the rest stays held")
    func apartRefundHandsOverWhatWasTyped() async throws {
        let asked = Asked()
        let panel = Self.panel(try Self.facts(), asked: asked)
        ViewHosting.host(view: panel)
        defer { ViewHosting.expel() }

        try await panel.inspection.inspect { view in
            try view.find(button: "It was refunded").tap()
        }
        try await panel.inspection.inspect { view in
            try view.findAll(ViewType.TextField.self)[0].setInput("200.00")
            try view.find(button: "Venmo").tap()
        }
        try await panel.inspection.inspect { view in
            let drawn = view.findAll(ViewType.Text.self).compactMap { try? $0.string() }
            #expect(drawn.contains("$200.00 goes back by Venmo on 2 Oct 2026. The other $300.00 "
                + "stays on Cedar Hill, who will be holding $300.00 for their next invoice."))
            try view.find(button: "Delete and record the refund").tap()
        }
        #expect(asked.deleted == [.refunded(amount: Money(dollars: 200),
                                            on: try Self.day("2 Oct 2026"), method: .venmo)])
        #expect(asked.edits >= 1, "an edit tells the host, so a stale refusal can be cleared")
    }

    @Test("a refund typed over the deposit leaves Delete inert with its reason and no line about where the money goes")
    func anOverRefundIsInert() async throws {
        let asked = Asked()
        let panel = Self.panel(try Self.facts(), asked: asked)
        ViewHosting.host(view: panel)
        defer { ViewHosting.expel() }

        try await panel.inspection.inspect { view in
            try view.find(button: "It was refunded").tap()
        }
        try await panel.inspection.inspect { view in
            try view.findAll(ViewType.TextField.self)[0].setInput("750")
        }
        try await panel.inspection.inspect { view in
            let drawn = view.findAll(ViewType.Text.self).compactMap { try? $0.string() }
            #expect(drawn.contains("More than the $500.00 that arrived."))
            #expect(!drawn.contains { $0.contains("goes back") })
            let delete = try view.find(button: "Delete and record the refund")
            #expect(delete.isDisabled())
        }
        #expect(asked.deleted.isEmpty)
    }

    // MARK: what the delete answered

    @Test("every sentence the delete can refuse with is said on the panel, beside the buttons")
    func arefusalIsSaidOnThePanel() throws {
        let refusals: [DraftDeletionRefusal] = [
            .numbered(1_042), .sent, .sendIsUnsettled, .alreadyClosed(on: "2026-10-02"),
            .moneyIsNotAccountedFor(paid: Money(dollars: 500)),
            .refundExceedsWhatWasPaid(paid: Money(dollars: 500), asked: Money(dollars: 750)),
            .noSuchInvoice,
        ]
        for refusal in refusals {
            let panel = Self.panel(try Self.facts(), asked: Asked(), refused: refusal.sentence)
            #expect(try Self.text(in: panel).contains(refusal.sentence), "\(refusal) was not said")
        }
    }

    @Test("while the delete is being written the panel says Deleting and cannot be pressed again")
    func whileDeletingItSaysSo() throws {
        let asked = Asked()
        let panel = Self.panel(try Self.facts(deposit: nil), asked: asked, isDeleting: true)
        #expect(try Self.text(in: panel).contains("Deleting"))
        #expect(try Self.button("Delete it", in: panel).isDisabled())
    }

    // MARK: as drawn

    /// Both spellings, as ReviewSheetShotTests reads them: xcodebuild strips the
    /// TEST_RUNNER_ prefix on the way in, and a run from a shell does not.
    private static var shotDirectory: URL? {
        let environment = ProcessInfo.processInfo.environment
        let named = environment["OVATION_SHOT_DIR"]
            ?? environment["TEST_RUNNER_OVATION_SHOT_DIR"] ?? ""
        return named.isEmpty ? nil : URL(fileURLWithPath: named)
    }

    @Test("the panel is captured in each state a person meets, or it says it captured nothing")
    func captureThePanel() throws {
        guard let directory = Self.shotDirectory else {
            print("DELETE PANEL SHOTS: no TEST_RUNNER_OVATION_SHOT_DIR, so nothing was captured.")
            return
        }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let money = try Self.facts()
        var kept = DraftDeletionForm(money)
        kept.answer = .kept
        var part = DraftDeletionForm(money)
        part.answer = .refunded
        part.refund.amount = "200.00"
        var over = part
        over.refund.amount = "750"
        // The longest a name gets in real use, said in full everywhere the panel
        // names the client, which is what a client with no shorter name is.
        let longName = "The Example Harborview Youth Symphony Orchestra and Chorus"
        let long = DraftDeletion(client: longName, clientShort: longName, shoot: money.shoot,
                                 deposit: money.deposit, heldBefore: Money(dollars: 1_250),
                                 today: money.today)
        var longKept = DraftDeletionForm(long)
        longKept.answer = .kept
        let states: [(String, DraftDeletion, DraftDeletionForm?, String?)] = [
            ("long-name-asked", long, nil, nil),
            ("long-name-kept", long, longKept, nil),
            ("no-money", try Self.facts(deposit: nil), nil, nil),
            ("asked", money, nil, nil),
            ("kept", money, kept, nil),
            ("part-refund", money, part, nil),
            ("over-refund", money, over, nil),
            ("refused", money, kept, DraftDeletionRefusal.moneyIsNotAccountedFor(paid: Money(dollars: 500)).sentence),
        ]
        for (name, facts, form, refused) in states {
            let panel = DeleteDraftPanel(facts: facts, starting: form, refused: refused,
                                         isDeleting: false, delete: { _ in }, close: {})
            let url = directory.appending(path: "delete-draft-\(name).png")
            try OffscreenShot.capture(panel, size: CGSize(width: 856, height: 522), scheme: .light, to: url)
            #expect(FileManager.default.fileExists(atPath: url.path), "\(name) was not written")
        }
    }

    // MARK: on the invoice screen

    /// A draft priced at $500.00, with a $500.00 Zelle deposit standing against it.
    private static func draftHoldingADeposit(_ context: ModelContext) throws -> Invoice {
        let client = Client(name: "Cedar Hill Youth Orchestra", taxStatus: .exempt)
        client.setEmail("booker@example.com")
        context.insert(client)
        let shot = try day("29 Aug 2026")
        let invoice = Invoice(client: client, kind: .photography, invoiceDate: shot,
                              hourlyRate: Money(dollars: 250), taxRate: .newYorkCity, createdOn: shot)
        context.insert(invoice)
        let shoot = Shoot(name: "Side by Side concert", when: .dayOnly(shot), venue: "The Armory")
        invoice.add(shoot)
        invoice.add(LineItem.hourly(hours: Hours(whole: 2), at: Money(dollars: 250),
                                    describedAs: "Concert photography", for: shoot))
        let paid = try day("20 Aug 2026")
        let payment = Payment(client: client, amount: Money(dollars: 500), method: .zelle,
                              receivedOn: paid)
        context.insert(payment)
        context.insert(PaymentAllocation(payment: payment, invoice: invoice,
                                         amount: Money(dollars: 500), allocatedOn: paid,
                                         source: .recordedWithThePayment))
        return invoice
    }

    private static func controls(_ asked: Asked, isOpen: Bool) -> InvoiceScreenView.DeletionControls {
        InvoiceScreenView.DeletionControls(isOpen: isOpen,
                                           delete: { asked.deleted.append($0) },
                                           close: { asked.closed += 1 })
    }

    @Test("the invoice screen draws the panel over a draft holding a deposit only while it is open, naming the deposit from the store")
    func theScreenDrawsThePanel() throws {
        let context = ModelContext(try OvationSchema.container(inMemory: true))
        let invoice = try Self.draftHoldingADeposit(context)
        let presenter = InvoiceScreenPresenter(invoice: invoice, footer: .fixed, launch: .beforeAnyFixture,
                                               today: try Self.day("2 Oct 2026"), documentsRoot: nil)
        let asked = Asked()

        let shut = InvoiceScreenView(presenter: presenter, close: {},
                                     deletion: Self.controls(asked, isOpen: false))
        #expect(!(try Self.text(in: shut).contains("Delete this draft")))

        let open = InvoiceScreenView(presenter: presenter, close: {},
                                     deletion: Self.controls(asked, isOpen: true))
        let drawn = try Self.text(in: open)
        #expect(drawn.contains("Delete this draft"))
        #expect(drawn.contains("Cedar Hill Youth Orchestra paid a $500.00 deposit by Zelle on "
            + "20 Aug 2026. What happened to it?"))
        #expect(drawn.contains("Say what happened to the deposit."))
    }

    @Test("a sent invoice is never asked about deleting, even where a host says the panel is open")
    func asentInvoiceDrawsNoPanel() throws {
        let context = ModelContext(try OvationSchema.container(inMemory: true))
        let invoice = try Self.draftHoldingADeposit(context)
        invoice.number = 1_123
        invoice.recordSendState(.sent(route: .ovationSentIt, at: Date(timeIntervalSince1970: 1_794_531_600)))
        let presenter = InvoiceScreenPresenter(invoice: invoice, footer: .fixed, launch: .beforeAnyFixture,
                                               today: try Self.day("2 Oct 2026"), documentsRoot: nil)
        let view = InvoiceScreenView(presenter: presenter, close: {},
                                     deletion: Self.controls(Asked(), isOpen: true))
        #expect(!(try Self.text(in: view).contains("Delete this draft")))
    }
}
