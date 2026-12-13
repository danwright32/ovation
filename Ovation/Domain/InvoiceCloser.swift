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
// THE MONEY IS A REQUIRED ANSWER RATHER THAN A QUESTION A SCREEN MAY FORGET. The
// plan says cancelling an invoice carrying payments asks what happened to the
// money and records a refund with its own date. Written as an optional argument
// that defaults to "nothing happened", the case that matters would be the quiet
// one; here an invoice with money against it REFUSES until the caller says, so
// the omission is impossible rather than discouraged (L621, L168).
//
// IT IS A VERSION, NOT AN ERASURE. The number is never reused, because a gap in a
// sequence is explainable and a number that means two different things is not.
// The allocations are RELEASED rather than deleted (PRD 5.14d): an allocation is
// a statement about money that actually arrived, so it outlives the invoice it
// was pointed at, and deleting it would destroy the record of what was decided
// and when (L529).
//
// A DRAFT IS NOT CANCELLED, IT IS DELETED. It was never issued, so there is no
// income to remove and nothing a client has seen. Two words for two states, and
// folding them would make a cancelled invoice and an abandoned draft the same row
// (L11). PRD 1b records why the word changed from dismissing on 2026-09-20.
// `delete` is that writer (ovation#692): only an unsent, unnumbered draft, and a
// draft holding a deposit asks what happened to the money exactly as a
// cancellation does (ovation#96), through the same refund writer below.
//
// CANCEL AND REDRAFT IS A CANCELLATION AND A DRAFT IN ONE SAVE. It runs every
// check and write `cancel` runs, through the same step, then makes a fresh draft
// for the same client and shoots with the same lines, linked to the cancelled
// invoice by `Invoice.replacedBy`. The link is what each history names the other
// by, and what a second press finds instead of making a second draft.
//
// IT IS A SERIALIZED WRITER for the same reason `PaymentAllocator` is: the checks
// above are read, decide, write, and a screen's own context would make them
// advice rather than enforcement. Everything one cancellation does happens in ONE
// context and ONE save, so a crash cannot leave the allocations released and the
// invoice still open (L33).
import Foundation
import SwiftData

/// What happened to money that had already arrived. There is no default: the
/// caller says which, or the cancellation refuses. Deleting a draft holding a
/// deposit asks the same question with the same answers (ovation#96).
enum CancelledInvoiceMoney: Equatable, Sendable {
    /// It went back, on its own date, which is not the cancellation's date.
    case refunded(amount: Money, on: BusinessDate, method: PaymentMethod?)
    /// Nothing went back. The allocations are released and the money stays on the
    /// client for the next invoice, where PRD 5.14a already gives it a home.
    case heldForTheClient
}

enum CancellationRefusal: Error, Equatable {
    /// The income was reported on a return that has been filed.
    case fromAPriorTaxYear(year: Int)
    /// Money has arrived against it and the caller did not say what happened.
    case moneyIsNotAccountedFor(paid: Money)
    /// Money that never arrived cannot go back. Carries both numbers so the
    /// caller can offer what is actually possible.
    case refundExceedsWhatWasPaid(paid: Money, asked: Money)
    /// It is a draft. Deleting is the word for that (ovation#150, PRD 1b).
    case neverIssued
    /// It has been cancelled or dismissed already, carrying the day it happened.
    case alreadyClosed(on: String)
    case noSuchInvoice

    /// What Dan is told. Each names what to do rather than only refusing.
    var sentence: String {
        switch self {
        case .fromAPriorTaxYear(let year):
            return "This invoice belongs to the \(year) tax year, and that year's income has "
                + "already been reported. Cancelling it here would take income off a return "
                + "that has been filed, so Ovation has left it standing. Raise it with your "
                + "accountant and record what they decide."
        case .moneyIsNotAccountedFor(let paid):
            return "\(paid.exportAmount) has been paid against this invoice, so cancelling it "
                + "needs an answer about the money: it was refunded, on its own date, or it "
                + "stays on the client for the next invoice. Nothing has been changed."
        case .refundExceedsWhatWasPaid(let paid, let asked):
            return "The refund of \(asked.exportAmount) is more than the \(paid.exportAmount) "
                + "that arrived against this invoice. Money that never arrived cannot go back. "
                + "Nothing has been changed."
        case .neverIssued:
            return "This invoice has never been sent, so there is nothing to cancel: no client "
                + "has seen it and no income was reported. Delete the draft instead, which "
                + "takes it out of the list without pretending it was ever issued."
        case .alreadyClosed(let day):
            return "This invoice was already closed on \(day), and closing it again would "
                + "overwrite the reason and the date recorded then. Nothing has been changed."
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

@ModelActor
actor InvoiceCloser {

    /// Cancels one issued invoice.
    ///
    /// - Parameters:
    ///   - money: what happened to anything already paid. Required whenever
    ///     something has been; refused when it is missing and needed, and
    ///     ignored when nothing has arrived.
    ///   - on: the day the cancellation is recorded against.
    ///   - now: what decides which tax year is the current one. Injected rather
    ///     than read from the clock, so the prior year rule can be tested at a
    ///     chosen moment instead of only in whatever year the suite runs (L130).
    func cancel(_ invoiceID: PersistentIdentifier, reason: String,
                money: CancelledInvoiceMoney?, on day: BusinessDate, now: Date) async throws {
        // THE SAME GATE `PaymentAllocator` TAKES (ovation#175). Being a
        // serialized writer excludes a second cancellation and nothing else:
        // this releases the very rows the allocator writes, from a different
        // actor with its own context, so an allocation written while a
        // cancellation was in flight survived it and the cancelled invoice kept
        // a live allocation with the money neither released nor refunded.
        //
        // TAKEN BEFORE THE FETCH, not just around the writes, because the
        // refusals below are read, decide, write like every other rule here: an
        // allocation landing between the fetch and the save is exactly the case.
        let gate = MoneyWriteGates.gate(for: modelContainer)
        await gate.lock()
        defer { gate.unlock() }

        let invoice = try fetchInvoice(invoiceID)
        try closeAsCancelled(invoice, reason: reason, money: money, on: day, now: now)
        try modelContext.save()
    }

    /// Cancels one issued invoice and makes the draft that replaces it, for the
    /// same client and shoots with the same kind, lines, rates and booking key,
    /// unnumbered until it is sent (ovation#47). Answers with the draft.
    ///
    /// EVERY RULE `cancel` APPLIES, APPLIED HERE THROUGH THE SAME STEP: the filed
    /// year refusal, the required money answer and what each answer writes, the
    /// number kept on the cancelled invoice, the allocations released.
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
    /// THE REFERRAL CREDIT IS NOT CARRIED. Its hours are a ledger spend recorded
    /// against the cancelled invoice's id, so a copy on the draft would show a
    /// credit nothing paid for.
    func cancelAndRedraft(_ invoiceID: PersistentIdentifier, reason: String,
                          money: CancelledInvoiceMoney?, on day: BusinessDate,
                          now: Date) async throws -> PersistentIdentifier {
        let gate = MoneyWriteGates.gate(for: modelContainer)
        await gate.lock()
        defer { gate.unlock() }

        let invoice = try fetchInvoice(invoiceID)
        if case .cancelled = invoice.closure, let draft = invoice.replacedBy, draft.closure == nil {
            return draft.persistentModelID
        }
        try closeAsCancelled(invoice, reason: reason, money: money, on: day, now: now)
        let draft = redraft(of: invoice, on: day)
        // A SAVE THAT FAILED IS UNDONE IN MEMORY TOO. Left in this actor's context,
        // the unsaved cancellation and link would answer the next press with a draft
        // that was never stored.
        do {
            try modelContext.save()
        } catch {
            modelContext.rollback()
            throw error
        }
        return draft.persistentModelID
    }

    /// FETCHED RATHER THAN SUBSCRIPTED, and this is measured rather than
    /// stylistic: `self[id, as:]` on a model deleted since the caller read it
    /// TRAPS with "this model instance was invalidated", which takes the whole
    /// process down instead of refusing. `PaymentAllocator` already learned it
    /// (ovation#108), and the test that catches it here crashed the test runner,
    /// which then reported the remaining test as a passing run.
    private func fetchInvoice(_ invoiceID: PersistentIdentifier) throws -> Invoice {
        guard let invoice = try modelContext.fetch(FetchDescriptor<Invoice>())
            .first(where: { $0.persistentModelID == invoiceID }) else {
            throw CancellationRefusal.noSuchInvoice
        }
        return invoice
    }

    /// Every refusal and every write one cancellation makes, short of the save,
    /// which the caller makes once for all of its work.
    private func closeAsCancelled(_ invoice: Invoice, reason: String,
                                  money: CancelledInvoiceMoney?, on day: BusinessDate,
                                  now: Date) throws {
        if let closure = invoice.closure {
            throw CancellationRefusal.alreadyClosed(on: closure.closedOn.dayKey)
        }

        // SENT IS THE TEST, not the presence of a number, because Sent is what
        // makes it income at all (PRD 24b, ovation#45). An invoice with a number
        // that was never sent is still a draft.
        guard invoice.sentStatus.wasSent else {
            throw CancellationRefusal.neverIssued
        }

        // THE STAMPED DAY DECIDES THE YEAR, never the instant. An invoice dated 31
        // December in Dan's shooting zone is already the next year in UTC, and a
        // rule reading the instant would refuse a December invoice cancelled in
        // the same week (ovation#55).
        if let dayKey = invoice.invoiceDate?.dayKey,
           let invoiceYear = BusinessCalendar.year(forDayKey: dayKey),
           invoiceYear < BusinessCalendar.year(for: now) {
            throw CancellationRefusal.fromAPriorTaxYear(year: invoiceYear)
        }

        let paid = invoice.amountPaid
        if paid > .zero {
            guard let money else {
                throw CancellationRefusal.moneyIsNotAccountedFor(paid: paid)
            }
            if case .refunded(let amount, _, _) = money, amount > paid {
                throw CancellationRefusal.refundExceedsWhatWasPaid(paid: paid, asked: amount)
            }
        }

        // From here everything is in the caller's one context and one save.
        recordRefund(of: money, paid: paid, against: invoice)
        invoice.releaseActiveAllocations(on: day)
        invoice.closure = .cancelled(on: day, reason: reason)
    }

    /// The draft that replaces a cancelled invoice, inserted and linked to it, not
    /// yet saved. No number, no send, no money: those belong to the cancelled one
    /// or arrive later, and a number comes only from review.
    ///
    /// THE SHOOTS ARE COPIED, not moved, because a shoot belongs to one invoice and
    /// the cancelled invoice keeps everything it went out with. Each copy carries
    /// its booking key, which is what keeps the booking queue from drafting the
    /// booking again.
    private func redraft(of invoice: Invoice, on day: BusinessDate) -> Invoice {
        let draft = Invoice(client: invoice.client, kind: invoice.kind,
                            invoiceDate: invoice.invoiceDate, hourlyRate: invoice.hourlyRate,
                            taxRate: invoice.taxRate, createdOn: day)
        draft.dueDate = invoice.dueDate
        draft.discount = invoice.discount
        draft.bookingKey = invoice.bookingKey
        modelContext.insert(draft)

        var copies: [UUID: Shoot] = [:]
        for shoot in invoice.orderedShoots {
            let copy = Shoot(name: shoot.name, when: shoot.when, venue: shoot.venue)
            copy.bookingKey = shoot.bookingKey
            copy.shotFrom = shoot.shotFrom
            copy.shotUntil = shoot.shotUntil
            draft.add(copy)
            copies[shoot.id] = copy
        }
        for line in invoice.orderedLineItems {
            draft.add(line.copy(for: line.shoot.flatMap { copies[$0.id] }))
        }

        invoice.replacedBy = draft
        return draft
    }

    /// Deletes one unsent, unnumbered draft (ovation#692, PRD 1b).
    ///
    /// THE ROW SURVIVES AS `.deleted`, with its shoots and their booking keys, for
    /// the reason `InvoiceClosure.deleted` gives, and because the booking key is what
    /// stops the booking queue drafting that booking again by itself:
    /// `BookingDrafter` asks every shoot, deleted or not.
    ///
    /// A DRAFT HOLDING MONEY REFUSES UNTIL THE CALLER SAYS WHAT HAPPENED TO IT, as
    /// `cancel` does and for its reason: kept releases the allocations to the client's
    /// held money, refunded records how much went back, when and how.
    ///
    /// ONE CONTEXT AND ONE SAVE, under the gate every writer of money takes.
    func delete(_ invoiceID: PersistentIdentifier, reason: String,
                money: CancelledInvoiceMoney?, on day: BusinessDate) async throws {
        let gate = MoneyWriteGates.gate(for: modelContainer)
        await gate.lock()
        defer { gate.unlock() }

        guard let invoice = try modelContext.fetch(FetchDescriptor<Invoice>())
            .first(where: { $0.persistentModelID == invoiceID }) else {
            throw DraftDeletionRefusal.noSuchInvoice
        }
        if let closure = invoice.closure {
            throw DraftDeletionRefusal.alreadyClosed(on: closure.closedOn.dayKey)
        }
        switch invoice.sentStatus {
        case .notSent: break
        case .sent: throw DraftDeletionRefusal.sent
        case .attempting, .couldNotDetermine: throw DraftDeletionRefusal.sendIsUnsettled
        }
        // A NUMBER HELD BY A REVIEW COUNTS, because the number may already be on a
        // copy somebody saw, and a gap in the sequence is cancel's to explain.
        if let number = invoice.number { throw DraftDeletionRefusal.numbered(number) }

        let paid = invoice.amountPaid
        if paid > .zero {
            guard let money else { throw DraftDeletionRefusal.moneyIsNotAccountedFor(paid: paid) }
            if case .refunded(let amount, _, _) = money, amount > paid {
                throw DraftDeletionRefusal.refundExceedsWhatWasPaid(paid: paid, asked: amount)
            }
        }

        recordRefund(of: money, paid: paid, against: invoice)
        invoice.releaseActiveAllocations(on: day)
        invoice.closure = .deleted(on: day, reason: reason)
        try modelContext.save()
    }

    /// Writes the refund rows for money that went back, where it did. Nothing where
    /// nothing was paid or the money was kept. The caller has already refused a
    /// refund larger than what was paid, and saves.
    private func recordRefund(of money: CancelledInvoiceMoney?, paid: Money,
                              against invoice: Invoice) {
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
                modelContext.insert(refund)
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
                modelContext.insert(refund)
                invoice.refunds.append(refund)
            }
        }
    }
}
