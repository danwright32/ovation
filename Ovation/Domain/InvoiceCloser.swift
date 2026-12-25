// ovation#47, PRD 5.13 and 5.14d. Cancelling an invoice, which is more than a
// status change.
//
// THE PRIOR YEAR REFUSAL. Under accrual an invoice issued in a prior tax year is
// income already reported (PRD 24), so cancelling it removes income from a return
// that has been filed. Ovation refuses, NAMES the year, and leaves the invoice
// standing until Dan has raised it with his accountant. The sentence says what to
// do instead, because a control that is dead with no reason is one somebody
// presses repeatedly and then works around (L109, L148).
//
// A SENT INVOICE WITH MONEY ON IT IS NOT CANCELLED AT ALL. The only money ever
// refunded is a deposit on a shoot called off before it happened, which is a
// draft's, so a sent invoice carrying money (a payment or held money applied) is
// refused by name, carrying the amount, and corrected by editing and resending.
// Nothing is written.
//
// A NUMBERED DRAFT NEVER SENT THAT HOLDS A DEPOSIT IS CANCELLED THE WAY A DRAFT
// IS DELETED (Dan, ovation#946): the caller says whether the deposit was kept or
// refunded, through the same answer and the same write delete takes. Edit and
// resend is offered only on a sent invoice, and delete refuses a number, so
// refusing it here too would leave it in the list with no way out.
//
// IT IS A VERSION, NOT AN ERASURE. The number is never reused, because a gap in a
// sequence is explainable and a number that means two different things is not.
//
// AN UNNUMBERED DRAFT IS NOT CANCELLED, IT IS DELETED. It was never issued, so there
// is no income to remove and nothing a client has seen. Two words for two states, and
// folding them would make a cancelled invoice and an abandoned draft the same row
// (L11). PRD 1b records why the word changed from dismissing on 2026-09-20. A
// NUMBERED draft never sent is cancelled (Dan, ovation#45): its number may be on a
// copy somebody saw, so the gap is explained, and it counts as income nowhere
// because it was never sent.
// `delete` is that writer (ovation#692): only an unsent, unnumbered draft. A
// draft holding a deposit REFUSES until the caller says what happened to the
// money (ovation#96): kept releases the allocations to the client's held money,
// and refunded records how much went back, when and how. The allocations are
// RELEASED rather than deleted (PRD 5.14d): an allocation is a statement about
// money that actually arrived, so it outlives the invoice it was pointed at.
//
// CANCEL AND REDRAFT IS A CANCELLATION AND A DRAFT IN ONE SAVE. It runs every
// check and write `cancel` runs, through the same step, then makes a fresh draft
// for the same client and shoots with the same lines, linked to the cancelled
// invoice by `Invoice.replacedBy`. The link is what each history names the other
// by, and what a second press finds instead of making a second draft. The
// referral credit goes across too, spent again on the draft in the same save
// (ovation#923); a plain cancel or a deletion gives the hours back by itself,
// because the balance stops counting a closed invoice's spend.
//
// IT IS A SERIALIZED WRITER for the same reason `PaymentAllocator` is: the checks
// above are read, decide, write, and a screen's own context would make them
// advice rather than enforcement: a payment landing between the money check and
// the save is exactly the case. Everything one call does happens in ONE context
// and ONE save, so a crash leaves all of it or none.
import Foundation
import SwiftData

/// What happened to a deposit on a draft being deleted (ovation#96), or on a
/// numbered draft never sent being cancelled (ovation#946). There is no default:
/// the caller says which, or the write refuses. A sent invoice is never asked,
/// because one carrying money is not cancelled.
enum CancelledInvoiceMoney: Equatable, Sendable {
    /// It went back, on its own date, which is not the day the draft is deleted.
    case refunded(amount: Money, on: BusinessDate, method: PaymentMethod?)
    /// Nothing went back. The allocations are released and the money stays on the
    /// client for the next invoice, where PRD 5.14a already gives it a home.
    case heldForTheClient
}

enum CancellationRefusal: Error, Equatable {
    /// The income was reported on a return that has been filed.
    case fromAPriorTaxYear(year: Int)
    /// Money stands against a sent invoice, a payment or held money applied.
    /// Refunds happen only with deposits, so it is corrected by editing and
    /// resending instead. A numbered draft never sent is asked about its deposit
    /// in the deposit panel and never refused this way (ovation#946).
    case paidAgainst(amount: Money)
    /// An unnumbered draft never sent. Deleting is the word for that (ovation#150,
    /// PRD 1b).
    case neverIssued
    /// Ovation has not settled whether it went out (ovation#45), as delete refuses it.
    case sendIsUnsettled
    case gmailShowsItWent(String)
    /// It has been cancelled or dismissed already, carrying the day it happened.
    case alreadyClosed(on: String)
    /// A correction to it is waiting to be sent (ovation#46).
    case correctionIsWaiting
    /// A correction to it may have gone out, so it cannot be discarded either
    /// until Dan says whether it did (ovation#1018).
    case correctionMayHaveGone
    /// A correction to it went out and its charges are not on it yet.
    case correctionWentOut
    /// A numbered draft never sent holds a deposit and the caller did not say what
    /// happened to it.
    case depositIsNotAccountedFor(paid: Money)
    /// Money that never arrived cannot go back.
    case refundExceedsWhatWasPaid(paid: Money, asked: Money)
    case noSuchInvoice

    /// Why this invoice may not be cancelled, or nil when it may: every refusal a
    /// cancellation makes about the invoice itself, in the order it makes them,
    /// read without writing. Money on a draft never sent is not a reason here: the
    /// panel asks about it, as delete's does.
    ///
    /// ONE RULE FOR THE WRITER AND THE SCREEN. `InvoiceCloser` throws what this
    /// answers, and the invoice screen asks it before it asks Dan, so the panel
    /// cannot refuse an invoice the writer would cancel, nor ask about one it
    /// would refuse. The writer's two other refusals, `depositIsNotAccountedFor`
    /// and `refundExceedsWhatWasPaid`, judge the answer about the money, which the
    /// deposit panel holds back until it is complete.
    static func refusing(_ invoice: Invoice, now: Date, gmailShowsItWentAt found: Date?) -> CancellationRefusal? {
        if let closure = invoice.closure {
            return .alreadyClosed(on: closure.closedOn.dayKey)
        }
        if let went = invoice.whyItIsHeldAsSent(foundAt: found, readOn: .stamping(now)) { return .gmailShowsItWent(went) }

        // ASKED BEFORE EVERY OTHER RULE, because a correction that is not settled
        // makes the invoice's charges provisional: an answer about money or the tax
        // year would be about charges that may still change. What clears it differs
        // with the state: Dan discards a waiting one, says on the invoice whether a
        // possible send went out, and a send that went out waits for its charges to
        // be put on.
        if let correction = invoice.correction {
            switch correction.sentStatus {
            case .notSent: return .correctionIsWaiting
            case .attempting, .couldNotDetermine: return .correctionMayHaveGone
            case .sent: return .correctionWentOut
            }
        }

        // A SENT INVOICE OR A NUMBERED ONE NEVER SENT (Dan, ovation#45). The number
        // may be on a copy somebody saw, so a gap in the sequence is explained by a
        // cancellation; an unnumbered draft is deleted instead. A send Ovation has not
        // settled is refused, as delete refuses it, until Dan says it did not go.
        let wasSent = invoice.sentStatus.wasSent
        switch invoice.sentStatus {
        case .sent: break
        case .attempting, .couldNotDetermine: return .sendIsUnsettled
        case .notSent: if invoice.number == nil { return .neverIssued }
        }

        // THE STAMPED DAY DECIDES THE YEAR, never the instant. An invoice dated 31
        // December in Dan's shooting zone is already the next year in UTC, and a
        // rule reading the instant would refuse a December invoice cancelled in
        // the same week (ovation#55). Only a sent invoice was ever reported as
        // income, so only a sent one is refused for it (PRD 24b).
        if wasSent, let dayKey = invoice.invoiceDate?.dayKey,
           let invoiceYear = BusinessCalendar.year(forDayKey: dayKey),
           invoiceYear < BusinessCalendar.year(for: now) {
            return .fromAPriorTaxYear(year: invoiceYear)
        }

        // EVERY STANDING ALLOCATION COUNTS, a payment and held money applied alike,
        // because either is money the client has put against this invoice.
        let paid = invoice.amountPaid
        if wasSent, paid > .zero {
            return .paidAgainst(amount: paid)
        }
        return nil
    }

    /// What Dan is told. Each names what to do rather than only refusing.
    var sentence: String {
        switch self {
        case .fromAPriorTaxYear(let year):
            return "This invoice belongs to the \(year) tax year, and that year's income has "
                + "already been reported. Canceling it here would take income off a return "
                + "that has been filed, so Ovation has left it standing. Raise it with your "
                + "accountant and record what they decide."
        case .paidAgainst(let amount):
            return "\(amount.exportAmount) has been paid against this invoice, so it can't be "
                + "canceled. To correct it, use Edit and resend. Nothing has been changed."
        case .neverIssued:
            return "This invoice has never been sent, so there is nothing to cancel: no client "
                + "has seen it and no income was reported. Delete the draft instead, which "
                + "takes it out of the list without pretending it was ever issued."
        case .sendIsUnsettled:
            return "Ovation has not settled whether this invoice went out, so it is not canceled "
                + "until that is answered. If it never went, Mark unsent first, then cancel it. "
                + "Nothing has been changed."
        case .gmailShowsItWent(let sentence):
            return sentence
        case .alreadyClosed(let day):
            return "This invoice was already closed on \(day), and closing it again would "
                + "overwrite the reason and the date recorded then. Nothing has been changed."
        case .correctionIsWaiting:
            return "A correction to this invoice is waiting, so it is not canceled. Discard the "
                + "correction first, then cancel it. Nothing has been changed."
        case .correctionMayHaveGone:
            return "A correction to this invoice may have gone out, so it is not canceled. "
                + "Say on the invoice whether it went out first. Nothing has been changed."
        case .correctionWentOut:
            return "A correction to this invoice went out and its charges are not on it yet, "
                + "so it is not canceled until they are. Nothing has been changed."
        case .depositIsNotAccountedFor(let paid):
            return "\(paid.exportAmount) has been paid against this invoice, so canceling it needs "
                + "an answer about the money: it was refunded, on its own date, or it stays on the "
                + "client for the next invoice. Nothing has been changed."
        case .refundExceedsWhatWasPaid(let paid, let asked):
            return "The refund of \(asked.exportAmount) is more than the \(paid.exportAmount) "
                + "paid against this invoice. Money that never arrived cannot go back. Nothing has "
                + "been changed."
        case .noSuchInvoice:
            return "That invoice is no longer in the store, so there was nothing to cancel. "
                + "It may have been removed by another window since this one read it."
        }
    }
}

/// Why a draft was not deleted (ovation#692). Each is its own case, so the panel can
/// say which one stopped it.
enum DraftDeletionRefusal: Error, Equatable {
    /// It carries a number, so it may have been seen; a numbered invoice is
    /// cancelled, never deleted (ovation#47).
    case numbered(Int64)
    /// It was sent. A client has it, so it is cancelled, never deleted.
    case sent
    /// Ovation could not settle whether it went out (ovation#45, ovation#460).
    case sendIsUnsettled
    case gmailShowsItWent(String)
    /// It was cancelled or deleted already, carrying the day it happened.
    case alreadyClosed(on: String)
    /// A deposit stands against it and the caller did not say what happened to it.
    case moneyIsNotAccountedFor(paid: Money)
    /// Money that never arrived cannot go back.
    case refundExceedsWhatWasPaid(paid: Money, asked: Money)
    case noSuchInvoice

    /// What Dan is told. Each names what to do rather than only refusing.
    var sentence: String {
        switch self {
        case .numbered(let number):
            return "This invoice already has number \(number), so it is not deleted: cancel it "
                + "instead, which keeps the number explained. Nothing has been changed."
        case .sent:
            return "This invoice has been sent, so a client has it and it is not deleted. "
                + "Cancel it instead. Nothing has been changed."
        case .sendIsUnsettled:
            return "Ovation has not settled whether this invoice went out, so it is not deleted "
                + "until that is answered. Nothing has been changed."
        case .gmailShowsItWent(let sentence):
            return sentence
        case .alreadyClosed(let day):
            return "This draft was already closed on \(day), and closing it again would overwrite "
                + "the reason and the date recorded then. Nothing has been changed."
        case .moneyIsNotAccountedFor(let paid):
            return "\(paid.exportAmount) has been paid against this draft, so deleting it needs an "
                + "answer about the money: it was refunded, on its own date, or it stays on the "
                + "client for the next invoice. Nothing has been changed."
        case .refundExceedsWhatWasPaid(let paid, let asked):
            return "The refund of \(asked.exportAmount) is more than the \(paid.exportAmount) "
                + "paid against this draft. Money that never arrived cannot go back. Nothing has "
                + "been changed."
        case .noSuchInvoice:
            return "That draft is no longer in the store, so there was nothing to delete. It may "
                + "have been removed by another window since this one read it."
        }
    }
}

extension Invoice {
    /// Why this is not a draft that can be deleted, whatever money stands against
    /// it, or nil where it is one.
    ///
    /// ONE ANSWER, read by the writer and by the Edit menu's entry, so the entry is
    /// never offered on an invoice the write would refuse.
    func whyItIsNotADraftToDelete(gmailShowsItWentAt found: Date?, readOn today: BusinessDate) -> DraftDeletionRefusal? {
        if let closure { return .alreadyClosed(on: closure.closedOn.dayKey) }
        if let went = whyItIsHeldAsSent(foundAt: found, readOn: today) { return .gmailShowsItWent(went) }
        switch sentStatus {
        case .notSent: break
        case .sent: return .sent
        case .attempting, .couldNotDetermine: return .sendIsUnsettled
        }
        // A NUMBER HELD BY A REVIEW COUNTS, because the number may already be on a
        // copy somebody saw, and a gap in the sequence is cancel's to explain.
        if let number { return .numbered(number) }
        return nil
    }
}

@ModelActor
actor InvoiceCloser {

    /// Cancels one issued invoice that carries no money, or one numbered draft
    /// never sent, whose deposit the caller has said what happened to.
    ///
    /// - Parameters:
    ///   - money: what happened to a deposit on a draft never sent, or nil where
    ///     none stands against it. A sent invoice carrying money is refused whatever
    ///     this says.
    ///   - on: the day the cancellation is recorded against.
    ///   - now: what decides which tax year is the current one. Injected rather
    ///     than read from the clock, so the prior year rule can be tested at a
    ///     chosen moment instead of only in whatever year the suite runs (L130).
    func cancel(_ invoiceID: PersistentIdentifier, reason: String,
                money: CancelledInvoiceMoney? = nil,
                on day: BusinessDate, now: Date, foundNotRecorded: @escaping SendFound) async throws {
        // THE SAME GATE `PaymentAllocator` TAKES (ovation#175). Being a
        // serialized writer excludes a second cancellation and nothing else: the
        // money refusal reads the very rows the allocator writes, from a
        // different actor with its own context, so a payment recorded while a
        // cancellation was in flight would land on an invoice cancelled as unpaid.
        //
        // TAKEN BEFORE THE FETCH, not just around the writes, because the
        // refusals below are read, decide, write like every other rule here: an
        // allocation landing between the fetch and the save is exactly the case.
        let gate = MoneyWriteGates.gate(for: modelContainer)
        await gate.lock()
        defer { gate.unlock() }

        try await modelContainer.saveUndoingOnFailureAcrossAwaits { context in
            let invoice = try fetchInvoice(invoiceID, in: context)
            try closeAsCancelled(invoice, reason: reason, money: money, on: day, now: now,
                                 gmailShowsItWentAt: await foundNotRecorded(.invoice, invoice.id), in: context)
            return {}
        }
    }

    /// Cancels one issued invoice and makes the draft that replaces it, for the
    /// same client and shoots with the same kind, lines, rates and booking key,
    /// unnumbered until it is sent (ovation#47). Answers with the draft.
    ///
    /// EVERY RULE `cancel` APPLIES, APPLIED HERE THROUGH THE SAME STEP: the filed
    /// year refusal, the refusal of an invoice carrying money, the number kept on
    /// the cancelled invoice.
    ///
    /// THE DRAFT IS DATED THE DAY IT IS MADE, and falls due the cancelled invoice's
    /// terms after that day; the shoots keep their own days (see `redraft`).
    ///
    /// ONE CONTEXT AND ONE SAVE for the cancellation and the draft together, so a
    /// crash leaves either both or neither, and a booking is never left with two
    /// live invoices or with none.
    ///
    /// A SECOND PRESS ANSWERS WITH THE FIRST DRAFT. An invoice already cancelled
    /// this way carries the draft it was replaced by, so a retry, or a second press
    /// waiting behind the first at the gate, finds that draft rather than making
    /// another. Once that draft has itself been deleted there is nothing to find,
    /// and the press is refused as already closed.
    ///
    /// THE REFERRAL CREDIT IS CARRIED to the draft (Dan, 2026-12-13, ovation#923),
    /// because the draft is the same job corrected. See `carryReferralCredit`.
    func cancelAndRedraft(_ invoiceID: PersistentIdentifier, reason: String,
                          on day: BusinessDate, now: Date,
                          foundNotRecorded: @escaping SendFound) async throws -> PersistentIdentifier {
        let gate = MoneyWriteGates.gate(for: modelContainer)
        await gate.lock()
        defer { gate.unlock() }

        return try await modelContainer.saveUndoingOnFailureAcrossAwaits { context in
            let invoice = try fetchInvoice(invoiceID, in: context)
            if case .cancelled = invoice.closure, let draft = invoice.replacedBy, draft.closure == nil {
                let found = draft.persistentModelID
                return { found }
            }
            // No answer about money, so a draft holding a deposit is refused here:
            // the panel that asks about a deposit offers no redraft.
            try closeAsCancelled(invoice, reason: reason, money: nil, on: day, now: now,
                                 gmailShowsItWentAt: await foundNotRecorded(.invoice, invoice.id), in: context)
            let draft = redraft(of: invoice, on: day, in: context)
            // The carry can refuse after the closure and the draft are written, and
            // the throw drops both with the context they were written in.
            try carryReferralCredit(from: invoice, to: draft, on: day, in: context)
            return { draft.persistentModelID }
        }
    }

    /// Puts the cancelled invoice's referral credit on its draft and spends the
    /// same hours on the draft, unsaved, so the caller's one save stores it with the
    /// cancellation and the draft.
    ///
    /// THE BALANCE DOES NOT MOVE. Once the invoice is cancelled its own spend stops
    /// counting (`Client.referralBalance`), and the spend keyed on the draft takes
    /// its place, so the hours are neither counted twice nor lost. A crash before
    /// the save stores none of the three; after it, all of them, and a retry finds
    /// the draft above without reaching here.
    ///
    /// THE HOURS ARE THE CREDIT'S OWN, so the draft's credit and the ledger agree
    /// about what was spent on it. The cancelled invoice keeps its credit, because
    /// it records what the client was sent.
    private func carryReferralCredit(from invoice: Invoice, to draft: Invoice,
                                     on day: BusinessDate, in context: ModelContext) throws {
        guard let credit = invoice.referralCredit, let client = invoice.client else { return }
        draft.referralCredit = credit
        try ReferralLedger.recordSpend(credit.hours, by: client, onInvoice: draft.id,
                                       on: day, in: context)
    }

    /// FETCHED RATHER THAN SUBSCRIPTED, and this is measured rather than
    /// stylistic: `self[id, as:]` on a model deleted since the caller read it
    /// TRAPS with "this model instance was invalidated", which takes the whole
    /// process down instead of refusing. `PaymentAllocator` already learned it
    /// (ovation#108), and the test that catches it here crashed the test runner,
    /// which then reported the remaining test as a passing run.
    private func fetchInvoice(_ invoiceID: PersistentIdentifier, in context: ModelContext) throws -> Invoice {
        guard let invoice = try context.fetch(FetchDescriptor<Invoice>())
            .first(where: { $0.persistentModelID == invoiceID }) else {
            throw CancellationRefusal.noSuchInvoice
        }
        return invoice
    }

    /// Every refusal and every write one cancellation makes, short of the save,
    /// which the caller makes once for all of its work.
    private func closeAsCancelled(_ invoice: Invoice, reason: String, money: CancelledInvoiceMoney?,
                                  on day: BusinessDate, now: Date, gmailShowsItWentAt found: Date?,
                                  in context: ModelContext) throws {
        if let refusal = CancellationRefusal.refusing(invoice, now: now, gmailShowsItWentAt: found) {
            throw refusal
        }
        // Only a draft never sent reaches here with money on it: the rule above
        // refuses a sent one.
        switch Self.fault(in: money, paid: invoice.amountPaid) {
        case .unanswered(let paid): throw CancellationRefusal.depositIsNotAccountedFor(paid: paid)
        case .refundExceedsWhatWasPaid(let paid, let asked):
            throw CancellationRefusal.refundExceedsWhatWasPaid(paid: paid, asked: asked)
        case nil: break
        }
        if invoice.amountPaid > .zero {
            settleTheDeposit(on: invoice, as: money, on: day, in: context)
        }
        invoice.closure = .cancelled(on: day, reason: reason)
    }

    /// What is wrong with an answer about the money standing against a draft being
    /// closed, or nil where it can be written. Delete and cancel each say it in
    /// their own refusal.
    private enum DepositAnswerFault {
        case unanswered(paid: Money)
        case refundExceedsWhatWasPaid(paid: Money, asked: Money)
    }

    private static func fault(in money: CancelledInvoiceMoney?, paid: Money) -> DepositAnswerFault? {
        guard paid > .zero else { return nil }
        guard let money else { return .unanswered(paid: paid) }
        if case .refunded(let amount, _, _) = money, amount > paid {
            return .refundExceedsWhatWasPaid(paid: paid, asked: amount)
        }
        return nil
    }

    /// Records the refund where the money went back and releases every standing
    /// allocation, so what was kept is the client's held money. Unsaved, so the
    /// caller's one save stores it with the closure.
    private func settleTheDeposit(on invoice: Invoice, as money: CancelledInvoiceMoney?,
                                  on day: BusinessDate, in context: ModelContext) {
        recordRefund(of: money, paid: invoice.amountPaid, against: invoice, in: context)
        invoice.releaseActiveAllocations(on: day)
    }

    /// The draft that replaces a cancelled invoice, inserted and linked to it, not
    /// yet saved. No number, no send, no money: those belong to the cancelled one
    /// or arrive later, and a number comes only from review.
    ///
    /// THE SHOOTS ARE COPIED, not moved, because a shoot belongs to one invoice and
    /// the cancelled invoice keeps everything it went out with. Each copy carries
    /// its booking key, which is what keeps the booking queue from drafting the
    /// booking again.
    ///
    /// THE DRAFT IS DATED THE DAY IT IS MADE, not the day the cancelled invoice
    /// was, and falls due the same terms after it. The document words its terms as
    /// the days from the invoice date to the due date, so a draft that kept the old
    /// invoice date would print terms nobody agreed. The shoots keep their own days.
    ///
    /// COPIED THROUGH THE INVOICE'S CHARGES, so every shoot and line field the value
    /// carries reaches the draft without a second list of them here. A shoot's
    /// booked start and end are the one exception: they are kept out of the charges
    /// so nothing prices from them, and are carried below by hand. The referral
    /// credit is left off: putting it on the draft also spends it in the ledger, and
    /// that is `carryReferralCredit`'s, in the same save.
    private func redraft(of invoice: Invoice, on day: BusinessDate, in context: ModelContext) -> Invoice {
        let charges = invoice.charges
        let draft = Invoice(client: invoice.client, kind: charges.kind,
                            invoiceDate: day, hourlyRate: charges.hourlyRate,
                            taxRate: charges.taxRate, createdOn: day)
        draft.dueDate = Self.dueDate(redrafting: invoice, on: day)
        draft.discount = charges.discount
        draft.bookingKey = invoice.bookingKey
        context.insert(draft)

        let types = Dictionary(invoice.lineItems.compactMap(\.serviceType).map { ($0.id, $0) },
                               uniquingKeysWith: { first, _ in first })
        let copies = draft.addCopies(of: charges, serviceTypes: types)
        // The booked times are no charge, so the charges do not carry them; each
        // copy takes them from the shoot it was read from.
        for shoot in invoice.shoots {
            copies[shoot.id]?.bookedStartsAt = shoot.bookedStartsAt
            copies[shoot.id]?.bookedEndsAt = shoot.bookedEndsAt
        }

        invoice.replacedBy = draft
        return draft
    }

    /// When a redraft falls due: the original's own terms, counted again from the
    /// day the draft is made, so a draft made weeks after the original is not past
    /// due before it is sent.
    ///
    /// THE TERMS ARE READ FROM THE TWO DATES, the days the original ran from its
    /// invoice date to its due date, because an invoice stores the dates and not
    /// the term. Where they cannot be read (no due date, no invoice date, or a due
    /// date before the invoice date), the client's standing terms count, which is
    /// what a new draft for that client is dated by.
    ///
    /// COUNTED FROM THE DAY THE DRAFT IS MADE WHATEVER DAY THE ORIGINAL WAS DATED,
    /// one dated ahead included, because that day is the draft's own invoice date
    /// and the two dates have to stay the terms apart.
    static func dueDate(redrafting invoice: Invoice, on day: BusinessDate) -> BusinessDate? {
        BusinessCalendar.day(termDays(of: invoice), after: day)
    }

    private static func termDays(of invoice: Invoice) -> Int {
        let client = invoice.client
        let standing = PaymentTerms.standing(days: client?.paymentTermDays).days
        // A due date before the invoice date has no terms to keep, so the client's
        // standing terms apply.
        guard let issued = invoice.invoiceDate, let due = invoice.dueDate,
              let days = InvoiceCharges.termDays(from: issued, to: due)
        else { return standing }
        return days >= 0 ? days : standing
    }

    /// Deletes one unsent, unnumbered draft (ovation#692, PRD 1b).
    ///
    /// THE ROW SURVIVES AS `.deleted`, with its shoots and their booking keys, for
    /// the reason `InvoiceClosure.deleted` gives, and because the booking key is what
    /// stops the booking queue drafting that booking again by itself:
    /// `BookingDrafter` asks every shoot, deleted or not.
    ///
    /// A DRAFT HOLDING MONEY REFUSES UNTIL THE CALLER SAYS WHAT HAPPENED TO IT, so a
    /// screen cannot forget to ask: kept releases the allocations to the client's
    /// held money, refunded records how much went back, when and how.
    ///
    /// ONE CONTEXT AND ONE SAVE, under the gate every writer of money takes.
    func delete(_ invoiceID: PersistentIdentifier, reason: String,
                money: CancelledInvoiceMoney?, on day: BusinessDate,
                foundNotRecorded: @escaping SendFound) async throws {
        let gate = MoneyWriteGates.gate(for: modelContainer)
        await gate.lock()
        defer { gate.unlock() }

        try await modelContainer.saveUndoingOnFailureAcrossAwaits { context in
            guard let invoice = try context.fetch(FetchDescriptor<Invoice>())
                .first(where: { $0.persistentModelID == invoiceID }) else {
                throw DraftDeletionRefusal.noSuchInvoice
            }
            let found = await foundNotRecorded(.invoice, invoice.id)
            if let refusal = invoice.whyItIsNotADraftToDelete(gmailShowsItWentAt: found, readOn: day) { throw refusal }

            switch Self.fault(in: money, paid: invoice.amountPaid) {
            case .unanswered(let paid): throw DraftDeletionRefusal.moneyIsNotAccountedFor(paid: paid)
            case .refundExceedsWhatWasPaid(let paid, let asked):
                throw DraftDeletionRefusal.refundExceedsWhatWasPaid(paid: paid, asked: asked)
            case nil: break
            }

            settleTheDeposit(on: invoice, as: money, on: day, in: context)
            invoice.closure = .deleted(on: day, reason: reason)
            return {}
        }
    }

    /// Writes the refund rows for money that went back, where it did. Nothing where
    /// nothing was paid or the money was kept. The caller has already refused a
    /// refund larger than what was paid, and saves.
    private func recordRefund(of money: CancelledInvoiceMoney?, paid: Money,
                              against invoice: Invoice, in context: ModelContext) {
        // ONE REFUND ROW PER PAYMENT IT ACTUALLY LEFT (ovation#174). It used to be
        // one row carrying `payment: nil`, and the consequence was not the missing
        // link, it was the money: nothing reduced what the payment still held, so
        // `Payment.unallocated` and `Client.moneyHeld` both rose by the full
        // refunded amount and stayed there. PRD section 6 makes a refund the
        // ORDINARY ending for a deposit, so that was every refund, permanently,
        // and it could not be netted afterwards because the row named no payment
        // to net against (L66).
        //
        // TAKEN IN ALLOCATION ORDER, oldest first, until the refund is used up. An
        // invoice settled by two payments is ordinary, and a single row for the
        // total would name a payment the money did not all come out of. A partial
        // refund is the case that decides whether the figures are genuinely netted
        // rather than both driven to zero together, and it leaves exactly the rest
        // held.
        if paid > .zero, case .refunded(let amount, let refundedOn, let method) = money {
            // ORDERED EXPLICITLY, because a collection read from a store carries
            // no order at all unless the read declares one (L343), and which
            // payment a refund came out of would otherwise be whatever order the
            // store happened to return. Oldest allocation first, and the id
            // breaks a tie so two allocations made on one day still produce the
            // same answer on every run.
            let standing: [PaymentAllocation] = invoice.allocations
                .filter { $0.releasedOn == nil }
            let inOrder = standing.sorted { (left: PaymentAllocation,
                                             right: PaymentAllocation) -> Bool in
                if left.allocatedOn != right.allocatedOn {
                    return left.allocatedOn < right.allocatedOn
                }
                return left.id.uuidString < right.id.uuidString
            }
            var left = amount
            for allocation in inOrder where left > .zero {
                guard let payment = allocation.payment else { continue }
                let fromThisOne = min(left, allocation.amount)
                let refund = Refund(invoice: invoice, payment: payment, amount: fromThisOne,
                                    refundedOn: refundedOn, method: method)
                context.insert(refund)
                invoice.refunds.append(refund)
                payment.refunds.append(refund)
                left = left - fromThisOne
            }
            // A REFUND THAT COULD NOT BE PLACED IS NEVER SILENTLY DROPPED. The
            // caller's guard proves `amount <= paid` and `paid` is the sum of exactly
            // these allocations, so this cannot happen unless an allocation lost
            // its payment underneath us (ovation#176). Recording it against the
            // invoice alone keeps the money on the return; leaving it out would
            // make the refund smaller than the one Dan actually made.
            if left > .zero {
                let refund = Refund(invoice: invoice, payment: nil, amount: left,
                                    refundedOn: refundedOn, method: method)
                context.insert(refund)
                invoice.refunds.append(refund)
            }
        }
    }
}
