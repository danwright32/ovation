// Plan 1.12, ovation#38. The one writer of the referral ledger, from both the
// earning and the spending side.
//
// THE BALANCE IS A SUM OVER AN APPEND ONLY LOG, never a stored field, and
// `Client.referralBalance` is the one predicate that reads it. A stored balance
// is one number every writer races for, and when it drifts there is no way to
// find out what it should have been.
//
// AN APPEND ONLY LEDGER PROTECTS THE SUM, NEVER THE WRITER, which is the whole
// reason this actor exists. Re-summing always gives the right answer for the
// entries that are there, and says nothing about whether an entry should have
// been there twice.
//
// SO EVERY ENTRY CARRIES AN IDEMPOTENCY KEY, and there are two of them because
// there are two ways the same work gets re-run.
//
//   EARNING is keyed on the BOOKING. Credit fires when the first invoice is
//   marked paid; paid is itself derived from summed payments (PRD 5.14); and
//   both edit-and-resend (ovation#46) and cancel-with-refund (ovation#47) can
//   re-cross that transition. Without the key, an invoice paid, edited, resent
//   and paid again grants the credit twice, and nothing about the ledger's shape
//   prevents it.
//
//   SPENDING is keyed on the INVOICE, for the same reason one stage later:
//   editing and resending re-runs whatever applied the credit, and the client is
//   charged their own credit twice.
//
// THE EARNING KEY IS GLOBAL, NOT PER CLIENT. A booking has one referrer, so the
// same booking granting a credit to two clients is wrong about the booking while
// being right about each client, which is the shape that survives review.
//
// SPENDING MORE THAN THE BALANCE IS ALLOWED. PRD 5.8 says Ovation "warns when a
// booking is flagged as spending credit the client does not have", and a warning
// is not a refusal. Refusing here would make the requirement unimplementable and
// would push the correction into the database by hand.
//
// A CREDIT CAN BE WITHDRAWN, and that is settled here rather than left open,
// which the issue asked for. It is another entry and never a deletion, so the
// history stays readable, and it needs a REASON: a withdrawal without one cannot
// be told from a mistake. The earning entry stays, so its key stays taken, and
// re-earning that booking has to be a deliberate act rather than something a
// retry can do.
//
// THE MECHANISM IS A SERIALIZED WRITER, for the reason `InvoiceNumberAllocator`
// records: PRD 42a measured that a unique attribute on this Mac destroys the
// original rather than refusing the duplicate. So `@ModelActor`, and the
// guarantee is proved by holding two callers at the decision point at once.
// `recordSpend` is the same spend for a writer that must store it in its own
// save, and `recordReturn` gives spent hours back the same way. A caller of any
// of them must hold the money write gate, which none takes.
//
// NOTHING IS GIVEN BACK WHEN AN INVOICE CLOSES (ovation#923). Entries keyed to a
// cancelled or deleted invoice stop counting where the balance is read, in
// `Client.referralBalance`, so the log keeps saying the credit was spent there.
// Cancel and redraft does write one entry: the spend keyed on its new draft.
import Foundation
import SwiftData

enum ReferralRefusal: Error, Equatable {
    case noSuchClient
    /// Carries the key so a caller can say which booking, and so the refusal can
    /// be told from a client that simply is not there.
    case alreadyEarnedForBooking(key: String)
    case alreadySpentOnInvoice(id: UUID)
    /// Nothing stands spent on that invoice, so there is nothing to give back:
    /// either it never had a credit or one has already been returned.
    case noSpendOnInvoice(id: UUID)
    case noEarningForBooking(key: String)
    case hoursAreNotPositive(asked: Hours)
    /// A key that may be empty is not a key: the credit would be granted again on
    /// every retry and the ledger's shape would hide it.
    case bookingKeyIsEmpty
    case reasonIsEmpty
}

@ModelActor
actor ReferralLedger {

    /// Grants credit earned by referring a booking. Once, ever, for that booking.
    func earn(
        _ hours: Hours, for clientID: PersistentIdentifier,
        fromBooking bookingKey: String, on day: BusinessDate
    ) throws {
        let key = bookingKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else { throw ReferralRefusal.bookingKeyIsEmpty }
        guard hours > .zero else { throw ReferralRefusal.hoursAreNotPositive(asked: hours) }
        try modelContainer.saveUndoingOnFailure { context in
            guard let client = try Self.find(clientID, in: context) else { throw ReferralRefusal.noSuchClient }

            guard try Self.earning(forBooking: key, in: context) == nil else {
                throw ReferralRefusal.alreadyEarnedForBooking(key: key)
            }

            context.insert(ReferralLedgerEntry(
                client: client, hours: hours, occurredOn: day,
                earnedFromBookingKey: key, note: nil))
            return {}
        }
    }

    /// Spends credit on one invoice. Once, ever, for that invoice.
    func spend(
        _ hours: Hours, for clientID: PersistentIdentifier,
        onInvoice invoiceID: UUID, on day: BusinessDate
    ) throws {
        guard hours > .zero else { throw ReferralRefusal.hoursAreNotPositive(asked: hours) }
        try modelContainer.saveUndoingOnFailure { context in
            guard let client = try Self.find(clientID, in: context) else { throw ReferralRefusal.noSuchClient }
            try Self.recordSpend(hours, by: client, onInvoice: invoiceID, on: day, in: context)
            return {}
        }
    }

    /// Writes a spend into the caller's context and leaves the save to the caller,
    /// for a writer whose spend must land in the same save as its own changes.
    ///
    /// ovation#923. Cancel and redraft carries a credit to the draft it makes, and
    /// the cancellation, the draft and the spend keyed on that draft have to be
    /// stored together: saved apart, a crash between them leaves a draft showing a
    /// credit nothing spent, or hours spent on a draft that was never stored.
    ///
    /// THE CALLER MUST HOLD THE MONEY WRITE GATE; this does not take it.
    /// The guard below is read, decide, write, and the gate is what makes it
    /// enforcement rather than advice across two contexts.
    static func recordSpend(
        _ hours: Hours, by client: Client, onInvoice invoiceID: UUID,
        on day: BusinessDate, in context: ModelContext
    ) throws {
        guard hours > .zero else { throw ReferralRefusal.hoursAreNotPositive(asked: hours) }

        // THE KEY IS WHAT STANDS SPENT ON THAT INVOICE, NET, and not whether an
        // entry mentioning it exists (ovation#457). Both readings refuse the
        // repeat this guard was written for, because after one spend the net is
        // the spend. They differ only once a spend has been GIVEN BACK, and there
        // the existence reading strands the balance for ever: the invoice screen
        // offers Remove beside Apply, and an invoice whose credit was taken off
        // could never be given one again.
        guard try netSpent(onInvoice: invoiceID, in: context) == .zero else {
            throw ReferralRefusal.alreadySpentOnInvoice(id: invoiceID)
        }

        context.insert(ReferralLedgerEntry(
            client: client, hours: Hours(hundredths: -hours.hundredths), occurredOn: day,
            earnedFromBookingKey: nil, spentOnInvoiceID: invoiceID, note: nil))
    }

    /// Gives back what was spent on one invoice, and says how much that was.
    ///
    /// ovation#457. Taking a referral credit off an invoice has to put the hours
    /// back, and this is how: another entry, never a deletion, so the history
    /// goes on saying that the credit was spent and then returned.
    ///
    /// IT CARRIES THE INVOICE TOO. The returning entry is keyed on the same
    /// invoice as the spend it reverses, which is what lets `spend` ask what
    /// stands spent NET rather than whether an entry exists, and so lets the same
    /// invoice take a credit again afterwards. An entry with no key here would
    /// reconcile against nothing and leave the invoice permanently spent.
    ///
    /// IT REFUSES AN INVOICE WITH NOTHING STANDING ON IT, which covers both a
    /// spend that was never made and one already given back, rather than
    /// appending nothing and reporting success (L100). A second press would
    /// otherwise invent hours the client never earned.
    @discardableResult
    func returnSpend(onInvoice invoiceID: UUID, on day: BusinessDate) throws -> Hours {
        try modelContainer.saveUndoingOnFailure { context in
            let standing = try Self.netSpent(onInvoice: invoiceID, in: context)
            guard standing < .zero else { throw ReferralRefusal.noSpendOnInvoice(id: invoiceID) }

            let giving = Hours(hundredths: -standing.hundredths)
            try Self.recordReturn(giving, onInvoice: invoiceID, on: day,
                                  note: "Returned: the credit was taken off the invoice", in: context)
            return { giving }
        }
    }

    /// Writes an entry giving `hours` of what was spent on one invoice back to the
    /// client who spent them, into the caller's context, and leaves the save to
    /// the caller. Every return goes through this, whole or in part.
    ///
    /// ovation#1006. A draft whose charges shrink below its credit gives the
    /// excess back in the same save as the cut credit, so the two are never
    /// stored apart.
    ///
    /// IT REFUSES MORE THAN STANDS SPENT, so a return can never invent hours the
    /// client did not spend there. THE CALLER MUST HOLD THE MONEY WRITE GATE, as
    /// `recordSpend`'s must.
    static func recordReturn(_ hours: Hours, onInvoice invoiceID: UUID, on day: BusinessDate,
                             note: String, in context: ModelContext) throws {
        guard hours > .zero else { throw ReferralRefusal.hoursAreNotPositive(asked: hours) }
        let entries = try context.fetch(FetchDescriptor<ReferralLedgerEntry>())
            .filter { $0.spentOnInvoiceID == invoiceID }
        let standing = entries.reduce(Hours.zero) { $0 + $1.hours }
        guard hours.hundredths <= -standing.hundredths else {
            throw ReferralRefusal.noSpendOnInvoice(id: invoiceID)
        }
        guard let client = entries.first?.client else { throw ReferralRefusal.noSuchClient }

        context.insert(ReferralLedgerEntry(
            client: client, hours: hours, occurredOn: day,
            earnedFromBookingKey: nil, spentOnInvoiceID: invoiceID, note: note))
    }

    /// What stands spent on one invoice, as a NEGATIVE number of hours, read from
    /// the caller's context.
    static func spendStanding(onInvoice invoiceID: UUID, in context: ModelContext) throws -> Hours {
        try netSpent(onInvoice: invoiceID, in: context)
    }

    /// Reverses an earning by appending its opposite, with the reason.
    ///
    /// It REFUSES when there is no such earning, rather than appending nothing
    /// and reporting success: an operation that finds its target by matching and
    /// matches nothing otherwise leaves the next step acting on a state nobody
    /// created (L100).
    func withdrawEarning(
        fromBooking bookingKey: String, because reason: String, on day: BusinessDate
    ) throws {
        let key = bookingKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else { throw ReferralRefusal.bookingKeyIsEmpty }
        guard !reason.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw ReferralRefusal.reasonIsEmpty
        }
        try modelContainer.saveUndoingOnFailure { context in
            guard let earned = try Self.earning(forBooking: key, in: context) else {
                throw ReferralRefusal.noEarningForBooking(key: key)
            }

            context.insert(ReferralLedgerEntry(
                client: earned.client, hours: Hours(hundredths: -earned.hours.hundredths), occurredOn: day,
                earnedFromBookingKey: nil,
                note: "Withdrawn: \(reason.trimmingCharacters(in: .whitespacesAndNewlines))"))
            return {}
        }
    }

    /// What stands spent on one invoice, as a NEGATIVE number of hours, or zero
    /// where nothing does.
    ///
    /// ovation#457. `InvoiceReferralCreditWriter` asks this to tell a fresh
    /// invoice from one whose spend was recorded before a crash took the write to
    /// the invoice with it, which are the same thing to every other reader.
    func spendStanding(onInvoice invoiceID: UUID) throws -> Hours {
        try netSpent(onInvoice: invoiceID)
    }

    /// What stands spent on one invoice, as a NEGATIVE number of hours, or zero
    /// where nothing does. Summed rather than read off one entry, for the reason
    /// the balance itself is summed: the log is the record and a single entry is
    /// only part of it.
    private func netSpent(onInvoice invoiceID: UUID) throws -> Hours {
        try modelContainer.reading { try Self.netSpent(onInvoice: invoiceID, in: $0) }
    }

    private static func netSpent(onInvoice invoiceID: UUID, in context: ModelContext) throws -> Hours {
        try context.fetch(FetchDescriptor<ReferralLedgerEntry>())
            .filter { $0.spentOnInvoiceID == invoiceID }
            .reduce(Hours.zero) { $0 + $1.hours }
    }

    private static func allEntries(in context: ModelContext) throws -> [ReferralLedgerEntry] {
        try context.fetch(FetchDescriptor<ReferralLedgerEntry>())
    }

    private static func earning(forBooking key: String, in context: ModelContext) throws -> ReferralLedgerEntry? {
        try allEntries(in: context).first { $0.earnedFromBookingKey == key }
    }

    /// NOT `self[id, as:]`. Handed the identifier of a row deleted since the
    /// caller read it, the subscript returns a non-nil object that traps on the
    /// first property read, which is the process dying rather than a refusal.
    /// Measured on the allocators in ovation#37.
    private static func find(_ id: PersistentIdentifier, in context: ModelContext) throws -> Client? {
        try context.fetch(FetchDescriptor<Client>()).first { $0.persistentModelID == id }
    }
}
