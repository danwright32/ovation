import Foundation
import SwiftData
import Testing

/// ovation#96 and ovation#692, PRD 1b and 14o. What the Delete this draft panel
/// says, asks and hands the delete, as values, with no view drawn, and what the
/// same panel says when it cancels a numbered draft never sent (ovation#946).
///
/// THE SENTENCES ARE THE SETTLED DESIGN'S, `docs/design/settled/delete-with-deposit.html`
/// decisions D1 to D6, and its fixture is the one drawn here: Cedar Hill, a $500.00
/// deposit by Zelle on 20 Aug 2026, read on 2 Oct 2026.
///
/// THE FIGURES ARE PROVED AGAINST THE WRITER, not only against the sentence: the
/// last cases read a real draft's deposit out of a store and then run the delete
/// the panel hands over, and what the line promised is what the client then holds.
@MainActor
struct DraftDeletionTests {

    private static func day(_ written: String) throws -> BusinessDate {
        try #require(PaymentTerms.read(written), "\(written) is not a date the app reads")
    }

    private static func facts(deposit: Money? = Money(dollars: 500), arrivals: Int = 1,
                              heldBefore: Money = .zero) throws -> DraftDeletion {
        DraftDeletion(
            client: "Cedar Hill Youth Orchestra", clientShort: "Cedar Hill",
            shoot: "Side by Side concert, 29 Aug 2026",
            deposit: try deposit.map {
                DraftDeletion.Deposit(amount: $0, arrivals: arrivals, method: .zelle,
                                      on: try day("20 Aug 2026"))
            },
            heldBefore: heldBefore, today: try day("2 Oct 2026"))
    }

    private static func refunding(_ amount: String? = nil, heldBefore: Money = .zero)
        throws -> DraftDeletionForm {
        var form = DraftDeletionForm(try facts(heldBefore: heldBefore))
        form.answer = .refunded
        if let amount { form.refund.amount = amount }
        return form
    }

    // MARK: cancelling a numbered draft never sent (ovation#946)

    @Test("the panel cancelling a numbered draft says Cancel where delete says Delete, and keeps the deposit sentences")
    func cancellingSaysCancel() throws {
        let deleting = try Self.facts()
        let facts = DraftDeletion(client: deleting.client, clientShort: deleting.clientShort,
                                  shoot: deleting.shoot, deposit: deleting.deposit,
                                  heldBefore: deleting.heldBefore, today: deleting.today,
                                  closing: .cancel(number: 1_042))
        var form = DraftDeletionForm(facts)
        #expect(form.title == "Cancel invoice 1042?")
        #expect(form.says.whole == "Cedar Hill Youth Orchestra will not be billed for "
            + "Side by Side concert, 29 Aug 2026. This invoice is canceled and keeps its number.")
        #expect(form.asks == DraftDeletionForm(deleting).asks)
        #expect(form.working == "Canceling")
        #expect(form.deleteWord == "Cancel it")
        form.answer = .kept
        #expect(form.deleteWord == "Cancel and keep it on Cedar Hill")
        form.answer = .refunded
        #expect(form.deleteWord == "Cancel and record the refund")

        let delete = DraftDeletionForm(deleting)
        #expect(delete.title == "Delete this draft")
        #expect(delete.working == "Deleting")
    }

    // MARK: the outcome line (D5)

    @Test("a kept deposit's line says all of it stays on the client and what they will then hold")
    func akeptDepositsLine() throws {
        var form = DraftDeletionForm(try Self.facts())
        form.answer = .kept
        #expect(form.outcome == "The $500.00 stays on Cedar Hill, who will be holding $500.00 "
            + "for their next invoice.")
    }

    @Test("a deposit kept by a client already holding money adds to what they hold")
    func akeptDepositAddsToWhatIsHeld() throws {
        var form = DraftDeletionForm(try Self.facts(heldBefore: Money(dollars: 100)))
        form.answer = .kept
        #expect(form.outcome == "The $500.00 stays on Cedar Hill, who will be holding $600.00 "
            + "for their next invoice.")
    }

    @Test("a full refund's line says all of it goes back, how and when, and nothing stays")
    func afullRefundsLine() throws {
        let form = try Self.refunding()
        #expect(form.outcome == "$500.00 goes back by Zelle on 2 Oct 2026. Nothing stays on Cedar Hill.")
    }

    @Test("a part refund's line says what goes back and that exactly the rest stays held")
    func apartRefundsLine() throws {
        let form = try Self.refunding("200.00")
        #expect(form.outcome == "$200.00 goes back by Zelle on 2 Oct 2026. The other $300.00 "
            + "stays on Cedar Hill, who will be holding $300.00 for their next invoice.")
    }

    @Test("a refund names the method and date chosen, a check in the words a sentence uses")
    func arefundNamesItsMethodAndDate() throws {
        var form = try Self.refunding("500")
        form.refund.method = .check
        form.refund.received = "28 Sep 2026"
        #expect(form.outcome == "$500.00 goes back by check on 28 Sep 2026. Nothing stays on Cedar Hill.")
    }

    @Test("a full refund to a client already holding money says none of it stays and what they still hold")
    func afullRefundBesideHeldMoney() throws {
        let form = try Self.refunding(heldBefore: Money(dollars: 100))
        #expect(form.outcome == "$500.00 goes back by Zelle on 2 Oct 2026. None of it stays on "
            + "Cedar Hill, who will still be holding $100.00 for their next invoice.")
    }

    @Test("a refund over the deposit leaves Delete inert, says why and states no outcome")
    func anOverRefundIsInert() throws {
        let form = try Self.refunding("500.01")
        #expect(form.whyNot == "More than the $500.00 that arrived.")
        #expect(form.outcome == nil)
        #expect(form.handsOver == nil)
        #expect(form.deleteWord == "Delete and record the refund")
    }

    @Test("a refund with no amount, or a date the app cannot read, leaves Delete inert in the payment sheet's words")
    func anUnreadableRefundIsInert() throws {
        let empty = try Self.refunding("")
        #expect(empty.whyNot == "Needs an amount.")
        #expect(empty.outcome == nil)
        #expect(empty.handsOver == nil)

        var undated = try Self.refunding()
        undated.refund.received = "next week"
        #expect(undated.whyNot == "Needs a date like 26 Sep 2026.")
        #expect(undated.outcome == nil)
        #expect(undated.handsOver == nil)
    }

    // MARK: the button (D3, D6)

    @Test("the delete button names the outcome: Delete it, Delete and keep it on the client, Delete and record the refund")
    func theButtonNamesTheOutcome() throws {
        var form = DraftDeletionForm(try Self.facts())
        #expect(form.deleteWord == "Delete it")
        form.answer = .kept
        #expect(form.deleteWord == "Delete and keep it on Cedar Hill")
        form.answer = .refunded
        #expect(form.deleteWord == "Delete and record the refund")
    }

    @Test("Delete is inert until the money question is answered, and says why")
    func deleteIsInertUntilAnswered() throws {
        let form = DraftDeletionForm(try Self.facts())
        #expect(form.answer == nil, "there is no default answer about money")
        #expect(form.whyNot == "Say what happened to the deposit.")
        #expect(form.handsOver == nil)
        #expect(form.outcome == nil)
    }

    @Test("the delete is handed the answer chosen: held for the client, or the refund's amount, date and method")
    func theDeleteIsHandedTheAnswer() throws {
        var form = DraftDeletionForm(try Self.facts())
        form.answer = .kept
        #expect(form.handsOver == .init(money: .heldForTheClient))

        form.answer = .refunded
        form.refund.amount = "200.00"
        form.refund.method = .venmo
        form.refund.received = "30 Sep 2026"
        #expect(form.handsOver == .init(money: .refunded(
            amount: Money(dollars: 200), on: try Self.day("30 Sep 2026"), method: .venmo)))
    }

    // MARK: what it asks (D1, D2, D4)

    @Test("the panel names the deposit by its amount, method and date, and offers keeping it first")
    func thePanelNamesTheDeposit() throws {
        let form = DraftDeletionForm(try Self.facts())
        #expect(form.says.whole == "Cedar Hill Youth Orchestra will not be billed for Side by Side "
            + "concert, 29 Aug 2026. This draft is deleted and does not come back.")
        #expect(form.says.strong == "Side by Side concert, 29 Aug 2026")
        #expect(form.asks?.whole == "Cedar Hill paid a $500.00 deposit by Zelle on 20 Aug 2026. "
            + "What happened to it?")
        #expect(form.asks?.strong == "$500.00 deposit")
        #expect(DraftDeletionForm.Answer.allCases.map(form.word(for:))
            == ["Cedar Hill keeps it", "It was refunded"])
    }

    @Test("money that arrived in more than one payment is named as a sum, with the latest arrival")
    func severalArrivalsAreNamedAsASum() throws {
        let form = DraftDeletionForm(try Self.facts(deposit: Money(dollars: 700), arrivals: 2))
        #expect(form.asks?.whole == "Cedar Hill paid $700.00 in 2 deposits, the latest by Zelle "
            + "on 20 Aug 2026. What happened to it?")
        #expect(form.asks?.strong == "$700.00 in 2 deposits")
    }

    @Test("the refund starts at the deposit, today and the deposit's method")
    func theRefundStartsAtTheDeposit() throws {
        let form = DraftDeletionForm(try Self.facts())
        #expect(form.refund.amount == "500.00")
        #expect(form.refund.received == "2 Oct 2026")
        #expect(form.refund.method == .zelle)
    }

    // MARK: a draft with no money

    @Test("a draft with no money asks nothing: the settled sentence, Delete it, and a delete with nothing to answer")
    func adraftWithNoMoneyAsksNothing() throws {
        let form = DraftDeletionForm(try Self.facts(deposit: nil))
        #expect(form.says.whole == "Cedar Hill Youth Orchestra will not be billed for Side by Side "
            + "concert, 29 Aug 2026. This draft is deleted and does not come back. Nothing else "
            + "about the shoot changes.")
        #expect(form.asks == nil)
        #expect(form.whyNot == nil)
        #expect(form.outcome == nil)
        #expect(form.deleteWord == "Delete it")
        #expect(form.handsOver == .init(money: nil))
    }

    // MARK: read from the store, and proved against the writer

    private struct World {
        let container: ModelContainer
        let invoice: PersistentIdentifier
        let client: UUID

        @MainActor func presenter(today: BusinessDate) throws -> InvoiceScreenPresenter {
            let context = ModelContext(container)
            let read = try #require(try context.fetch(FetchDescriptor<Invoice>())
                .first { $0.persistentModelID == invoice })
            return InvoiceScreenPresenter(invoice: read, footer: .fixed, launch: .beforeAnyFixture, today: today, documentsRoot: nil)
        }

        func held() throws -> Money {
            try #require(try ModelContext(container).fetch(FetchDescriptor<Client>())
                .first { $0.id == client }).moneyHeld
        }
    }

    /// A draft priced at $500.00 for Cedar Hill, shot on 29 Aug 2026.
    private static func world() throws -> World {
        let container = try OvationSchema.container(inMemory: true)
        let context = ModelContext(container)
        let client = Client(name: "Cedar Hill Youth Orchestra", taxStatus: .exempt)
        client.setEmail("booker@example.com")
        context.insert(client)
        let shot = try day("29 Aug 2026")
        let invoice = Invoice(client: client, kind: .photography, invoiceDate: shot,
                              hourlyRate: Money(dollars: 250), taxRate: .newYorkCity,
                              createdOn: shot)
        context.insert(invoice)
        let shoot = Shoot(name: "Side by Side concert", when: .dayOnly(shot), venue: "The Armory")
        invoice.add(shoot)
        invoice.add(LineItem.hourly(hours: Hours(whole: 2), at: Money(dollars: 250),
                                    describedAs: "Concert photography", for: shoot))
        try context.save()
        return World(container: container, invoice: invoice.persistentModelID, client: client.id)
    }

    @Test("the deposit the panel names is the payment standing against the draft, read from the store")
    func theDepositIsReadFromTheStore() async throws {
        let world = try Self.world()
        try await PaymentAllocator(modelContainer: world.container)
            .record(Money(dollars: 500), method: .zelle, receivedOn: try Self.day("20 Aug 2026"),
                    onto: world.invoice, press: UUID())

        let facts = try #require(try world.presenter(today: try Self.day("2 Oct 2026")).deletion)
        #expect(facts.client == "Cedar Hill Youth Orchestra")
        #expect(facts.shoot == "Side by Side concert, 29 Aug 2026")
        #expect(facts.heldBefore == .zero)
        let deposit = try #require(facts.deposit)
        #expect(deposit.amount == Money(dollars: 500))
        #expect(deposit.arrivals == 1)
        #expect(deposit.method == .zelle)
        #expect(deposit.on.dayKey == "2026-08-20")
    }

    @Test("a draft with nothing paid against it has no deposit to ask about")
    func adraftWithNothingPaidHasNoDeposit() throws {
        let world = try Self.world()
        let facts = try #require(try world.presenter(today: try Self.day("2 Oct 2026")).deletion)
        #expect(facts.deposit == nil)
    }

    @Test("a payment larger than the draft names what stands against the draft, and counts the rest as already held")
    func anOverpaidDraftNamesWhatStandsAgainstIt() async throws {
        let world = try Self.world()
        try await PaymentAllocator(modelContainer: world.container)
            .record(Money(dollars: 600), method: .check, receivedOn: try Self.day("20 Aug 2026"),
                    onto: world.invoice, press: UUID())

        let facts = try #require(try world.presenter(today: try Self.day("2 Oct 2026")).deletion)
        #expect(facts.deposit?.amount == Money(dollars: 500))
        #expect(facts.deposit?.method == .check)
        #expect(facts.heldBefore == Money(dollars: 100))
    }

    @Test("what the part refund's line says the client will hold is what they hold once the delete it hands over has run")
    func theLineIsWhatTheDeleteWrites() async throws {
        let world = try Self.world()
        try await PaymentAllocator(modelContainer: world.container)
            .record(Money(dollars: 500), method: .zelle, receivedOn: try Self.day("20 Aug 2026"),
                    onto: world.invoice, press: UUID())
        let today = try Self.day("2 Oct 2026")
        var form = DraftDeletionForm(try #require(try world.presenter(today: today).deletion))
        form.answer = .refunded
        form.refund.amount = "200.00"
        #expect(form.outcome?.contains("who will be holding $300.00 for their next invoice.") == true)

        let handed = try #require(form.handsOver)
        try await InvoiceCloser(modelContainer: world.container)
            .delete(world.invoice, reason: "", money: handed.money, on: today)

        #expect(try world.held() == Money(dollars: 300))
        #expect(try world.presenter(today: today).deletion == nil, "a deleted draft is not asked about again")
    }

    @Test("a delete that lands tells the screen nothing")
    func aLandedDeleteSaysNothing() async {
        #expect(await DraftDeletion.sentence(after: {}) == nil)
    }

    @Test("a delete the writer refuses tells the screen the refusal's own sentence")
    func aRefusedDeleteSaysTheRefusal() async {
        let said = await DraftDeletion.sentence(after: { throw DraftDeletionRefusal.sent })
        #expect(said == DraftDeletionRefusal.sent.sentence)
    }

    @Test("a delete that fails for any other reason says the draft was not deleted, and why")
    func aFailedDeleteSaysItWasNotDeleted() async {
        struct StoreFault: Error, CustomStringConvertible { var description: String { "the disk is full" } }
        let said = await DraftDeletion.sentence(after: { throw StoreFault() })
        #expect(said == "That draft could not be deleted: the disk is full")
    }

    @Test("what the kept line says the client will hold is what they hold once the delete has run")
    func theKeptLineIsWhatTheDeleteWrites() async throws {
        let world = try Self.world()
        try await PaymentAllocator(modelContainer: world.container)
            .record(Money(dollars: 600), method: .zelle, receivedOn: try Self.day("20 Aug 2026"),
                    onto: world.invoice, press: UUID())
        let today = try Self.day("2 Oct 2026")
        var form = DraftDeletionForm(try #require(try world.presenter(today: today).deletion))
        form.answer = .kept
        #expect(form.outcome?.contains("who will be holding $600.00 for their next invoice.") == true)

        let handed = try #require(form.handsOver)
        try await InvoiceCloser(modelContainer: world.container)
            .delete(world.invoice, reason: "", money: handed.money, on: today)

        #expect(try world.held() == Money(dollars: 600))
    }

    // MARK: the Edit menu's entry

    private static func open(_ change: (Invoice) -> Void = { _ in }) throws -> InvoiceEditCommand.Open {
        let context = ModelContext(try OvationSchema.container(inMemory: true))
        let shot = try day("29 Aug 2026")
        let invoice = Invoice(client: nil, kind: .photography, invoiceDate: shot,
                              hourlyRate: Money(dollars: 250), taxRate: .newYorkCity, createdOn: shot)
        context.insert(invoice)
        change(invoice)
        return InvoiceEditCommand.Open(invoice)
    }

    @Test("Delete this draft is drawn for a draft and not for a sent invoice")
    func theEntryIsDrawnForADraftOnly() throws {
        #expect(InvoiceEditCommand.deleteDraftTitle == "Delete this draft")
        #expect(InvoiceEditCommand.offersToDeleteTheDraft(try Self.open()))
        #expect(InvoiceEditCommand.whyTheDraftCannotBeDeleted(try Self.open()) == nil)
        let sent = try Self.open {
            $0.number = 1_042
            $0.recordSendState(.sent(route: .ovationSentIt, at: Date(timeIntervalSince1970: 1_790_438_400)))
        }
        #expect(!InvoiceEditCommand.offersToDeleteTheDraft(sent))
    }

    @Test("with no invoice open the entry is drawn, disabled, and says no invoice is open")
    func theEntryWithNothingOpen() {
        #expect(InvoiceEditCommand.offersToDeleteTheDraft(nil))
        #expect(InvoiceEditCommand.whyTheDraftCannotBeDeleted(nil) == "No invoice is open.")
    }

    @Test("a draft holding a number is not deleted from the menu, in the writer's own sentence")
    func anumberedDraftSaysWhy() throws {
        let numbered = try Self.open { $0.number = 1_042 }
        #expect(InvoiceEditCommand.offersToDeleteTheDraft(numbered))
        #expect(InvoiceEditCommand.whyTheDraftCannotBeDeleted(numbered)
            == DraftDeletionRefusal.numbered(1_042).sentence)
    }

    @Test("with a store open and nothing given to run, the entry says pressing it would do nothing")
    func theEntryWithNothingToRun() throws {
        let command = InvoiceEditCommand()
        command.open = try Self.open()
        let container = try OvationSchema.container(inMemory: true)
        #expect(command.whyTheDeleteEntryIsDisabled(container: container)
            == InvoiceEditCommand.nothingRegistered)
        command.askToDeleteTheDraft = { _ in }
        #expect(command.whyTheDeleteEntryIsDisabled(container: container) == nil)
    }
}
