import Foundation
import SwiftData
import Testing

/// ovation#47, PRD 13 and 13a. Cancelling the sent invoice on screen, below the
/// view: what the asking panel says at each step, what its two answers write, what
/// the screen knows before it asks, and how a cancelled invoice reads afterwards.
///
/// The settled design is `docs/design/settled/cancel-invoice.html`, D1 to D5. What the panel
/// looks like on screen and that the shell carries it are
/// `OvationHostedTests/CancelInvoicePanelTests.swift`.
@MainActor
struct CancelInvoiceTests {

    // MARK: the panel, D1 to D5

    @Test("the asking panel is titled Cancel invoice 1042? and says nothing else")
    func thePanelIsTitledWithTheNumber() throws {
        let world = try World()
        let asking = world.asking(number: 1_042)
        #expect(asking.panel.title == "Cancel invoice 1042?")
        #expect(asking.panel.says == nil)
    }

    @Test("the buttons read Keep it, Cancel it, Cancel and redraft, in that order")
    func theButtonsReadInOrder() throws {
        let world = try World()
        let panel = world.asking(number: 1_042).panel
        #expect(panel.actions.map(\.word) == ["Keep it", "Cancel it", "Cancel and redraft"])
    }

    @Test("Cancel it is drawn destructive, Cancel and redraft in the accent, and Keep it quietly")
    func theDestructiveWordLooksDifferent() throws {
        let world = try World()
        let panel = world.asking(number: 1_042).panel
        #expect(panel.actions.map(\.look) == [.quiet, .destructive, .accent])
    }

    @Test("Keep it closes the panel and asks the writer for nothing")
    func keepItCloses() throws {
        let world = try World()
        var asking = world.asking(number: 1_042)
        #expect(asking.press(.keep) == .close)
    }

    @Test("Cancel it asks the writer for a cancellation, once: a second press while it works asks for nothing")
    func cancelItWritesOnce() throws {
        let world = try World()
        var asking = world.asking(number: 1_042)
        #expect(asking.press(.cancel) == .write(.cancel))
        #expect(asking.press(.cancel) == .nothing)
        #expect(asking.press(.redraft) == .nothing)
        #expect(asking.press(.keep) == .nothing)
    }

    @Test("nothing is drawn while the writer works: the panel still shows the question, and Escape is held")
    func nothingLoads() throws {
        let world = try World()
        var asking = world.asking(number: 1_042)
        let question = asking.panel
        #expect(asking.escapes)
        _ = asking.press(.cancel)
        #expect(asking.panel == question)
        #expect(!asking.escapes)
    }

    @Test("a cancellation that worked says Invoice 1042 cancelled. with only Close")
    func theOutcomeIsSaid() throws {
        let world = try World()
        var asking = world.asking(number: 1_042)
        _ = asking.press(.cancel)
        #expect(asking.finished(.cancelled) == .stay)
        #expect(asking.panel.title == nil)
        #expect(asking.panel.says == "Invoice 1042 cancelled.")
        #expect(asking.panel.actions.map(\.word) == ["Close"])
        #expect(asking.escapes)
        #expect(asking.press(asking.wayOut) == .close)
    }

    @Test("a refusal from the writer is said in the panel in its own sentence with only Close")
    func aRefusalFromTheWriterIsSaid() throws {
        let world = try World()
        var asking = world.asking(number: 1_042)
        _ = asking.press(.redraft)
        let sentence = CancellationRefusal.paidAgainst(amount: Money(dollars: 450)).sentence
        #expect(asking.finished(.refused(sentence)) == .stay)
        #expect(asking.panel.title == nil)
        #expect(asking.panel.says == sentence)
        #expect(asking.panel.actions.map(\.word) == ["Close"])
        #expect(asking.press(.cancel) == .nothing, "a refused panel still took an answer")
        #expect(asking.press(.close) == .close)
    }

    @Test("an invoice the screen already knows is refused opens on the refusal with only Close, never on the question")
    func aKnownRefusalIsNeverAsked() throws {
        let world = try World()
        let sentence = CancellationRefusal.fromAPriorTaxYear(year: 2025).sentence
        var asking = CancelInvoiceAsking(invoice: world.sentInvoice(number: 12).persistentModelID,
                                         number: 12, refusal: sentence)
        #expect(asking.panel.title == nil)
        #expect(asking.panel.says == sentence)
        #expect(asking.panel.actions.map(\.word) == ["Close"])
        #expect(asking.press(.cancel) == .nothing)
        #expect(asking.press(.redraft) == .nothing)
        #expect(asking.press(.close) == .close)
    }

    @Test("Cancel and redraft that worked closes the panel and hands back the draft to open")
    func redraftOpensTheDraft() throws {
        let world = try World()
        var asking = world.asking(number: 1_042)
        let draft = world.sentInvoice(number: nil, sent: false).persistentModelID
        #expect(asking.press(.redraft) == .write(.cancelAndRedraft))
        #expect(asking.finished(.redrafted(draft)) == .open(draft))
    }

    // MARK: what the two answers write

    @Test("Cancel it stores the fixed reason Cancelled from the invoice screen, on the day, and keeps the number")
    func cancelItPassesTheFixedReason() async throws {
        let world = try World()
        let invoice = world.sentInvoice(number: 1_042)
        try world.save()

        let outcome = await CancelInvoice.run(.cancel, on: invoice.persistentModelID,
                                              container: world.container, now: World.now)

        #expect(outcome == .cancelled)
        let read = try world.reread(invoice)
        #expect(World.cancellation(of: read)
                == ["day": World.today.dayKey, "reason": "Cancelled from the invoice screen"])
        #expect(read.number == 1_042)
        #expect(read.replacedBy == nil)
        #expect(try world.invoices().count == 1, "a plain cancel made a draft")
        #expect(read.sentMessages.isEmpty, "cancelling sent the client something")
        #expect(CancelInvoice.saidWhenCancelled(number: 1_042) == "Invoice 1042 cancelled.")
    }

    @Test("Cancel and redraft cancels with the same fixed reason and answers with the draft that replaces it")
    func redraftAnswersWithTheDraft() async throws {
        let world = try World()
        let invoice = world.sentInvoice(number: 1_042)
        try world.save()

        let outcome = await CancelInvoice.run(.cancelAndRedraft, on: invoice.persistentModelID,
                                              container: world.container, now: World.now)

        let read = try world.reread(invoice)
        #expect(World.cancellation(of: read)
                == ["day": World.today.dayKey, "reason": "Cancelled from the invoice screen"])
        let draft = try #require(read.replacedBy, "no draft was linked to the cancelled invoice")
        #expect(outcome == .redrafted(draft.persistentModelID))
        #expect(draft.closure == nil && draft.number == nil && draft.sentStatus == .notSent)
    }

    @Test("a paid invoice is refused in the writer's own sentence, by either answer, and nothing is written")
    func aPaidInvoiceIsRefused() async throws {
        let world = try World()
        let invoice = world.sentInvoice(number: 1_042)
        world.pay(invoice, Money(dollars: 450))
        try world.save()
        let sentence = "450.00 has been paid against this invoice, so it can't be cancelled. "
            + "To correct it, use Edit and resend. Nothing has been changed."

        for choice in [CancelInvoice.Choice.cancel, .cancelAndRedraft] {
            let outcome = await CancelInvoice.run(choice, on: invoice.persistentModelID,
                                                  container: world.container, now: World.now)
            #expect(outcome == .refused(sentence))
        }
        #expect(try world.reread(invoice).closure == nil)
        #expect(try world.invoices().count == 1)
    }

    // MARK: the one rule, read by the screen and thrown by the writer

    @Test("what the screen reads before asking is what the writer throws: a filed year, money, a draft, an invoice already closed, and nothing for one that may be cancelled")
    func theScreenAndTheWriterRefuseAlike() async throws {
        let world = try World()
        let fine = world.sentInvoice(number: 1_040)
        let filed = world.sentInvoice(number: 12, dayKey: "2025-12-12")
        let paid = world.sentInvoice(number: 1_041)
        world.pay(paid, Money(dollars: 450))
        let draft = world.sentInvoice(number: nil, sent: false)
        let closed = world.sentInvoice(number: 1_039)
        closed.closure = .cancelled(on: World.today, reason: "earlier")
        try world.save()

        #expect(CancellationRefusal.refusing(fine, now: World.now) == nil)
        let expected: [(Invoice, CancellationRefusal)] = [
            (filed, .fromAPriorTaxYear(year: 2025)),
            (paid, .paidAgainst(amount: Money(dollars: 450))),
            (draft, .neverIssued),
            (closed, .alreadyClosed(on: World.today.dayKey)),
        ]
        for (invoice, refusal) in expected {
            #expect(CancellationRefusal.refusing(invoice, now: World.now) == refusal)
            await #expect(throws: refusal) {
                try await InvoiceCloser(modelContainer: world.container)
                    .cancel(invoice.persistentModelID, reason: CancelInvoice.reason,
                            on: World.today, now: World.now)
            }
        }
    }

    // MARK: what the screen holds

    @Test("a sent invoice with nothing against it is asked about by its number, with no refusal")
    func aSentInvoiceIsAskedAbout() throws {
        let world = try World()
        let screen = world.screen(world.sentInvoice(number: 1_042))
        #expect(screen.cancelling == .init(number: 1_042, refusal: nil))
    }

    @Test("a sent invoice with a payment on it, or from a filed year, carries the writer's own sentence for the panel to open on")
    func aRefusalIsKnownBeforeAsking() throws {
        let world = try World()
        let paid = world.sentInvoice(number: 1_042)
        world.pay(paid, Money(dollars: 450))
        #expect(world.screen(paid).cancelling?.refusal
                == CancellationRefusal.paidAgainst(amount: Money(dollars: 450)).sentence)
        let filed = world.sentInvoice(number: 12, dayKey: "2025-12-12")
        #expect(world.screen(filed).cancelling?.refusal
                == CancellationRefusal.fromAPriorTaxYear(year: 2025).sentence)
    }

    @Test("a draft and an invoice already cancelled have nothing to cancel")
    func nothingToCancel() throws {
        let world = try World()
        #expect(world.screen(world.sentInvoice(number: nil, sent: false)).cancelling == nil)
        let cancelled = world.sentInvoice(number: 1_042)
        cancelled.closure = .cancelled(on: World.today, reason: CancelInvoice.reason)
        #expect(world.screen(cancelled).cancelling == nil)
    }

    @Test("a cancelled invoice's band reads Cancelled and the day it was cancelled, nothing else, and its foot goes")
    func theBandReadsCancelledAndTheDate() throws {
        let world = try World()
        let invoice = world.sentInvoice(number: 1_042)
        let day = try #require(BusinessCalendar.day(forKey: "2026-10-03"))
        invoice.closure = .cancelled(on: day, reason: CancelInvoice.reason)
        let screen = world.screen(invoice)
        #expect(screen.cancelledBand == "Cancelled 3 Oct 2026")
        #expect(!screen.drawsTheFoot)
        #expect(!screen.lines.isEmpty, "the lines of the invoice as sent are gone")
    }

    @Test("an invoice that is not cancelled has no band and keeps its foot")
    func noBandOnALiveInvoice() throws {
        let world = try World()
        let sent = world.screen(world.sentInvoice(number: 1_042))
        #expect(sent.cancelledBand == nil && sent.drawsTheFoot)
        let draft = world.screen(world.sentInvoice(number: nil, sent: false))
        #expect(draft.cancelledBand == nil && draft.drawsTheFoot)
    }

    // MARK: the Edit menu

    @Test("the Edit menu offers Cancel this invoice on an open invoice that was sent or carries a number, and nowhere else")
    func theMenuOffersItOnASentOrNumberedOpenInvoice() throws {
        let world = try World()
        #expect(InvoiceEditCommand.cancelInvoiceTitle == "Cancel this invoice")
        // Each answer is bound before it is expected. Handed straight to the
        // expectation with an inferred `.init`, the call is not judged as a Bool.
        let cancelled = world.sentInvoice(number: 1_043)
        cancelled.closure = .cancelled(on: World.today, reason: CancelInvoice.reason)
        let unsettled = world.sentInvoice(number: 1_044, sent: false)
        unsettled.recordSendState(.couldNotDetermine(checkedAt: World.now))
        let onSent = Self.offers(world.sentInvoice(number: 1_042))
        let onDraft = Self.offers(world.sentInvoice(number: nil, sent: false))
        let onCancelled = Self.offers(cancelled)
        let onUnsettled = Self.offers(unsettled)
        let onNothing = InvoiceEditCommand.offersToCancel(nil)
        // Dan, ovation#45: a numbered draft that was never sent is cancelled, so the
        // entry is drawn where the rule permits it.
        let onNumberedDraft = Self.offers(world.sentInvoice(number: 1_045, sent: false))
        #expect(onNumberedDraft == true)
        #expect(onSent == true)
        #expect(onDraft == false)
        #expect(onCancelled == false)
        #expect(onUnsettled == false)
        #expect(onNothing == false)
    }

    private static func offers(_ invoice: Invoice) -> Bool {
        InvoiceEditCommand.offersToCancel(InvoiceEditCommand.Open(invoice))
    }

    @Test("an invoice that will be refused still draws the entry, looking like any other")
    func aRefusedInvoiceStillDrawsTheEntry() throws {
        let world = try World()
        let paid = world.sentInvoice(number: 1_042)
        world.pay(paid, Money(dollars: 450))
        let command = InvoiceEditCommand()
        command.open = InvoiceEditCommand.Open(paid)
        command.cancelInvoice = { _ in }
        let offered = InvoiceEditCommand.offersToCancel(command.open)
        #expect(offered == true)
        #expect(command.whyTheCancelEntryIsDisabled(container: world.container) == nil)
    }

    @Test("the cancel entry is greyed with its reason only where pressing it would do nothing")
    func theEntrySaysWhyNothingWouldRun() throws {
        let world = try World()
        let command = InvoiceEditCommand()
        command.open = .init(world.sentInvoice(number: 1_042))
        #expect(command.whyTheCancelEntryIsDisabled(container: nil) == NoStoreOpen.sentence)
        #expect(command.whyTheCancelEntryIsDisabled(container: world.container)
                == InvoiceEditCommand.nothingRegistered)
    }

    // MARK: Edit and resend (ovation#951, ovation#929)

    @Test("the Edit menu offers Edit and resend on an open invoice the client holds, and nowhere else")
    func theMenuOffersEditAndResendOnASentOpenInvoice() throws {
        let world = try World()
        #expect(InvoiceEditCommand.editAndResendTitle == "Edit and resend")
        let cancelled = world.sentInvoice(number: 1_043)
        cancelled.closure = .cancelled(on: World.today, reason: CancelInvoice.reason)
        let unsettled = world.sentInvoice(number: 1_044, sent: false)
        unsettled.recordSendState(.couldNotDetermine(checkedAt: World.now))
        let beingCorrected = world.sentInvoice(number: 1_046)
        beingCorrected.correction = InvoiceCorrection(openedOn: World.today,
                                                      chargedUnder: beingCorrected.charges.taxStatus)
        let onSent = Self.offersEditAndResend(world.sentInvoice(number: 1_042))
        let onBeingCorrected = Self.offersEditAndResend(beingCorrected)
        let onDraft = Self.offersEditAndResend(world.sentInvoice(number: nil, sent: false))
        let onNumberedDraft = Self.offersEditAndResend(world.sentInvoice(number: 1_045, sent: false))
        let onCancelled = Self.offersEditAndResend(cancelled)
        let onUnsettled = Self.offersEditAndResend(unsettled)
        let onNothing = InvoiceEditCommand.offersToEditAndResend(nil)
        #expect(onSent == true)
        #expect(onBeingCorrected == true)
        #expect(onDraft == false)
        #expect(onNumberedDraft == false)
        #expect(onCancelled == false)
        #expect(onUnsettled == false)
        #expect(onNothing == false)
    }

    @Test("the entry is drawn exactly where a correction opens, so a press it offers is never refused for the invoice's state")
    func theEntryAndTheWriterAgree() throws {
        let world = try World()
        let cancelled = world.sentInvoice(number: 1_043)
        cancelled.closure = .cancelled(on: World.today, reason: CancelInvoice.reason)
        let attempting = world.sentInvoice(number: 1_044, sent: false)
        attempting.recordSendState(.couldNotDetermine(checkedAt: World.now))
        for invoice in [world.sentInvoice(number: 1_042), cancelled, attempting,
                        world.sentInvoice(number: nil, sent: false),
                        world.sentInvoice(number: 1_045, sent: false)] {
            let offered = Self.offersEditAndResend(invoice)
            let opens = CorrectionRefusal.refusingToOpen(invoice) == nil
            #expect(offered == opens)
        }
    }

    @Test("the refusal a paid invoice gets names Edit and resend, and the menu offers that entry on the same invoice")
    func thePaidRefusalNamesAnEntryTheMenuOffers() throws {
        let world = try World()
        let paid = world.sentInvoice(number: 1_042)
        world.pay(paid, Money(dollars: 450))
        let refusal = try #require(CancellationRefusal.refusing(paid, now: World.now))
        #expect(refusal == .paidAgainst(amount: Money(dollars: 450)))
        #expect(refusal.sentence.contains("use \(InvoiceEditCommand.editAndResendTitle)."))

        let command = InvoiceEditCommand()
        command.open = InvoiceEditCommand.Open(paid)
        command.editAndResend = { _ in }
        let offered = InvoiceEditCommand.offersToEditAndResend(command.open)
        #expect(offered == true)
        #expect(command.whyTheEditAndResendEntryIsDisabled(container: world.container) == nil)
        #expect(CorrectionRefusal.refusingToOpen(paid) == nil)
    }

    @Test("the Edit and resend entry is greyed with its reason only where pressing it would do nothing")
    func theEditAndResendEntrySaysWhyNothingWouldRun() throws {
        let world = try World()
        let command = InvoiceEditCommand()
        command.open = .init(world.sentInvoice(number: 1_042))
        #expect(command.whyTheEditAndResendEntryIsDisabled(container: nil) == NoStoreOpen.sentence)
        #expect(command.whyTheEditAndResendEntryIsDisabled(container: world.container)
                == InvoiceEditCommand.nothingRegistered)
    }

    private static func offersEditAndResend(_ invoice: Invoice) -> Bool {
        InvoiceEditCommand.offersToEditAndResend(InvoiceEditCommand.Open(invoice))
    }

    // MARK: the sent invoice's foot (ovation#1015, PRD 13d and 13e)

    @Test("the Edit menu's entries are, in its order, Add a discount, the referral credit, Delete this draft, Edit and resend and Cancel this invoice, each drawn by its own rule")
    func theMenuEntriesInOrder() throws {
        let world = try World()
        let titles = InvoiceEditCommand.Entry.allCases.map { InvoiceEditCommand.title($0, nil) }
        #expect(titles == ["Add a discount", "Apply a referral credit", "Delete this draft",
                           "Edit and resend", "Cancel this invoice"])
        let cancelled = world.sentInvoice(number: 1_043)
        cancelled.closure = .cancelled(on: World.today, reason: CancelInvoice.reason)
        for invoice in [world.sentInvoice(number: 1_042), cancelled,
                        world.sentInvoice(number: nil, sent: false),
                        world.sentInvoice(number: 1_045, sent: false)] {
            let open = InvoiceEditCommand.Open(invoice)
            let drawn = InvoiceEditCommand.Entry.allCases.map { InvoiceEditCommand.draws($0, open) }
            let ownRules = [InvoiceEditCommand.offersToAddADiscount(open), true,
                            InvoiceEditCommand.offersToDeleteTheDraft(open),
                            InvoiceEditCommand.offersToEditAndResend(open),
                            InvoiceEditCommand.offersToCancel(open)]
            #expect(drawn == ownRules)
        }
    }

    @Test("a sent invoice's foot offers Edit and resend then Cancel this invoice exactly where the Edit menu offers each, on owed and paid invoices, and none on a cancelled invoice or a draft")
    func theFootOffersWhatTheMenuOffers() throws {
        let world = try World()
        let owed = world.sentInvoice(number: 1_042)
        let paid = world.sentInvoice(number: 1_043)
        world.pay(paid, try #require(paid.total.price))
        let cancelled = world.sentInvoice(number: 1_046)
        cancelled.closure = .cancelled(on: World.today, reason: CancelInvoice.reason)
        let draft = world.sentInvoice(number: nil, sent: false)

        for invoice in [owed, paid] {
            let screen = world.screen(invoice)
            #expect(screen.footMenuEntries == [.editAndResend, .cancel],
                    "invoice \(invoice.number ?? 0)'s foot offers \(screen.footMenuEntries)")
        }
        #expect(world.screen(paid).footAction == .paidInFull, "the paid fixture is not paid, so it tests nothing")
        for invoice in [owed, paid, cancelled] {
            let screen = world.screen(invoice)
            let open = screen.editMenuFacts
            #expect(screen.footMenuEntries.contains(.cancel) == InvoiceEditCommand.offersToCancel(open))
            #expect(screen.footMenuEntries.contains(.editAndResend)
                        == InvoiceEditCommand.offersToEditAndResend(open))
        }
        #expect(world.screen(cancelled).footMenuEntries.isEmpty)
        #expect(world.screen(draft).footMenuEntries.isEmpty)
    }

    @Test("no Edit and resend or Cancel this invoice in the foot while a correction waits, and the Edit menu still offers both")
    func noMenuWordsInTheFootWhileACorrectionWaits() throws {
        let world = try World()
        let beingCorrected = world.sentInvoice(number: 1_044)
        beingCorrected.correction = InvoiceCorrection(openedOn: World.today,
                                                      chargedUnder: beingCorrected.charges.taxStatus)
        let screen = world.screen(beingCorrected)
        #expect(screen.footAction == .correction,
                "the correction fixture has no correction waiting, so it tests nothing")

        #expect(screen.footMenuEntries.isEmpty, "the foot offers \(screen.footMenuEntries)")
        let menuOffersCancel = InvoiceEditCommand.offersToCancel(screen.editMenuFacts)
        let menuOffersEditAndResend = InvoiceEditCommand.offersToEditAndResend(screen.editMenuFacts)
        #expect(menuOffersCancel == true)
        #expect(menuOffersEditAndResend == true)
    }

    // MARK: the world

    @MainActor
    private final class World {
        static let now = Date(timeIntervalSince1970: 1_790_352_000)  // 2026-09-25
        static let today = BusinessDate.stamping(now)
        let container: ModelContainer
        let context: ModelContext

        init() throws {
            container = try OvationSchema.container(inMemory: true)
            context = ModelContext(container)
        }

        func save() throws { try context.save() }

        /// The day and the reason a cancellation was stored with, or nothing where
        /// the invoice is not cancelled. By its day key, because the stored instant
        /// has been through the store and back.
        static func cancellation(of invoice: Invoice) -> [String: String] {
            guard case .cancelled(let on, let reason) = invoice.closure else { return [:] }
            return ["day": on.dayKey, "reason": reason]
        }

        func asking(number: Int64) -> CancelInvoiceAsking {
            CancelInvoiceAsking(invoice: sentInvoice(number: number).persistentModelID,
                                number: number, refusal: nil)
        }

        func screen(_ invoice: Invoice) -> InvoiceScreenPresenter {
            InvoiceScreenPresenter(invoice: invoice, footer: .fixed, launch: .beforeAnyFixture, today: Self.today, documentsRoot: nil)
        }

        /// Read back through a FRESH context, because the writer has its own.
        func reread(_ model: Invoice) throws -> Invoice {
            let id = model.persistentModelID
            return try #require(try ModelContext(container).fetch(FetchDescriptor<Invoice>())
                .first(where: { $0.persistentModelID == id }))
        }

        func invoices() throws -> [Invoice] {
            try ModelContext(container).fetch(FetchDescriptor<Invoice>())
        }

        @discardableResult
        func sentInvoice(number: Int64?, dayKey: String = "2026-09-12", sent: Bool = true) -> Invoice {
            let day = BusinessCalendar.day(forKey: dayKey)
            let client = Client(name: "A fictional ensemble", taxStatus: .notExempt)
            context.insert(client)
            let invoice = Invoice(client: client, kind: .photography, invoiceDate: day,
                                  hourlyRate: Money(dollars: 175), taxRate: .newYorkCity, createdOn: nil)
            context.insert(invoice)
            invoice.number = number
            invoice.dueDate = day.flatMap { BusinessCalendar.day(14, after: $0) }
            let shoot = Shoot(name: "An imaginary gala", when: day.map { ShootWhen.dayOnly($0) },
                              venue: "A made up hall")
            invoice.add(shoot)
            invoice.add(LineItem.hourly(hours: Hours(whole: 3), at: Money(dollars: 175),
                                        describedAs: "Photography", for: shoot))
            if sent {
                invoice.recordSendState(.sent(route: .ovationSentIt, at: Self.now))
            }
            return invoice
        }

        func pay(_ invoice: Invoice, _ amount: Money) {
            let payment = Payment(client: invoice.client, amount: amount,
                                  method: .zelle, receivedOn: .stamping(Self.now))
            context.insert(payment)
            let allocation = PaymentAllocation(payment: payment, invoice: invoice,
                                               amount: amount, allocatedOn: .stamping(Self.now),
                                               source: .recordedWithThePayment)
            context.insert(allocation)
            payment.allocations.append(allocation)
            invoice.allocations.append(allocation)
        }
    }
}
