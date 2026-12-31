// Plan 1.10, ovation#37 and ovation#71. The one place an invoice number is
// written, by either writer.
//
// ONE CONTINUOUS SEQUENCE STARTING AT 1123. A cancelled invoice KEEPS its
// number, so the sequence stays continuous and no two invoices ever share one:
// reissuing a cancelled number would put two different invoices under one number
// in a client's records and in the accountant's.
//
// THE FLOOR IS DERIVED FROM THE STORE, NEVER A CONSTANT, and the collision that
// makes it so arrives two milestones early. The QuickBooks import is a SECOND
// WRITER of this field, and it writes numbers QuickBooks issued before the
// allocator has issued anything. A read modify write over Ovation allocated
// numbers only cannot see them, so an allocated number lands on an imported one,
// and the allocator's own tests pass throughout because no fixture contains an
// imported row (L101). So it allocates above the maximum number present in the
// store, imported rows included, and never below where the sequence starts: an
// import can legitimately carry an older, smaller number, and that must not pull
// the sequence back into numbers a client has already seen.
//
// BOTH WRITERS ARE IN HERE, and that is the point rather than a convenience. A
// rule enforced at one site is not enforced by the system, because every other
// writer can produce the same state (L280). `allocate` issues the next number
// and `importInvoices` writes the ones QuickBooks issued, and neither can reach
// the field without the other's ceiling having been consulted, in whichever order
// the two happen to run.
//
// THE IMPORT WRITES HERE, WHOLE, RATHER THAN CLAIMING A NUMBER FOR AN INVOICE
// WRITTEN ELSEWHERE (ovation#68). There used to be a `claim` taking a number for
// an unnumbered imported invoice somebody else had saved. Called by nothing but
// its tests, it needed an imported invoice to exist without its number between
// two saves, which is a state no import should ever leave behind, and a check on
// the number made in one save while the invoice was written in another is the
// race L157 describes. So the number, the key, the client and the rows are
// decided and written in one save on this actor, and `claim` is gone.
//
// AN IMPORTED INVOICE KEEPS ITS ORIGINAL NUMBER (ovation#71). That number is
// what the client has, what the accountant has, and what a bank reference points
// at, so a collision is a REFUSAL naming both rather than a renumber.
//
// THE MECHANISM IS A SERIALIZED WRITER, AND THERE IS DELIBERATELY NO UNIQUE
// ATTRIBUTE. The issue asked for a database constraint rather than careful
// ordering, and PRD 42a forbids one with a measurement: on this Mac, Swift 6.3.3
// on macOS 26.5.1, a model with a unique attribute given a second record
// carrying the same value did NOT throw, and the fetch returned ONE row holding
// the second value. The first was gone with no error anywhere. A constraint that
// destroys the original rather than refusing the duplicate is worse than none.
//
// So `@ModelActor` gives this its own context on its own executor, read, decide
// and write happen with nothing in between, and the guarantee is proved by
// holding two callers at the decision point at once rather than by hoping an
// interleaving reproduces (L157), and by asserting over the STORE rather than
// over what the allocator returned (L225).
//
// EVERY WRITE IS READ BACK (L127). An identifier you supply to a store is a
// request until something confirms it, and here the confirmation is cheap.
//
// A NUMBER CAN GO BACK, ONCE, AND ONLY FROM THE TOP (ovation#327). PRD 10c numbers
// an invoice when Review is pressed, because the number is printed on the page
// Dan reviews, and closing the sheet without sending returns it so PRD 6's
// sequence has no hole. Clearing the field is only safe while nothing was numbered
// after it: two reviews closed in the opposite order would return a number from
// the middle. So `release` lives in this same serialized writer, gives a number
// back only when it is still the highest in the store, and refuses every other
// case by name with nothing written. A number anybody outside Ovation may hold is
// never returned: sent, of unknown send, imported, or closed.
//
// AND ONLY A NUMBER A REVIEW STILL HOLDS (ovation#362). A quit mid review leaves
// nothing to close the sheet, and at launch a numbered unsent invoice looks the same
// whether the app quit mid review or a moment after Gmail accepted the message. So
// `allocate` records the hold in the save that takes the number, the send's attempt
// lets go of it in the save written before Gmail is called, and `release` refuses a
// number no review holds. That makes Dan's rule of 2026-09-21 the allocator's rather
// than the screens': a number a send was ever attempted with is never given back,
// even once he says it did not go. `releaseNumbersAbandonedReviewsHeld` is the launch
// sweep, and it gives back only held numbers, through `release` and its refusals.
import Foundation
import SwiftData

enum InvoiceNumberRefusal: Error, Equatable {
    case noSuchInvoice
    /// Renumbering an invoice that already has one would break the link to every
    /// record outside Ovation, so it is refused and the existing number is named.
    case alreadyNumbered(existing: Int64)
    /// The write went in and came back as something else. It has never been seen
    /// and it is not ignorable: it means the store did not hold what this actor
    /// believes, which is the one assumption everything above rests on.
    case readBackDisagreed(wrote: Int64, found: Int64?)

    // Giving a number back (ovation#327). Each names the number, so the review
    // sheet can say which number the invoice kept and why.

    /// The number asked about is not what the invoice holds, or it holds none,
    /// so a stale or repeated close cannot return somebody else's number.
    case notTheNumberHeld(asked: Int64, holds: Int64?)
    /// A higher number was issued after it, so returning it would leave a hole.
    /// The invoice keeps it.
    case notTheHighest(number: Int64, highest: Int64)
    case invoiceWasSent(number: Int64)
    /// Not knowing whether it was sent is not knowing it was not.
    case sendCouldNotBeDetermined(number: Int64)
    /// ovation#460. A send is part way through, so the message may already be with
    /// the client. Giving the number back here is what put one number on two
    /// invoices.
    case sendIsInFlight(number: Int64)
    /// QuickBooks issued it, and a client and the accountant have it (ovation#71).
    case importedNumber(number: Int64)
    /// PRD 6: a cancelled invoice keeps its number, and so does a deleted one.
    case invoiceIsClosed(number: Int64)
    /// ovation#362. No review holds it: a send was attempted with it, so a client
    /// may have it whatever the invoice says now (Dan, 2026-09-21), or it was taken
    /// before Ovation recorded holds, when nothing said whether one had been.
    case notHeldByAReview(number: Int64)
}

/// What the launch sweep did (ovation#362): the numbers it gave back, highest first,
/// and each held number it kept with the refusal that kept it.
struct AbandonedReviewSweep: Equatable, Sendable {
    let released: [Int64]
    let kept: [Int64: InvoiceNumberRefusal]
}

extension InvoiceNumberRefusal {
    /// Whether a number kept for this reason was kept ON PURPOSE (ovation#362).
    ///
    /// A number below the highest, a closed invoice's, an imported one, or one a send
    /// may have gone with is the allocator doing its job, and the launch sweep that
    /// kept it worked. A write the store did not hold is not: the header calls it
    /// not ignorable, so the sweep reports it as a failure rather than a result.
    ///
    /// NO DEFAULT ARM, so a refusal added later has to be decided here rather than
    /// falling on whichever side a default chose (L113).
    var keptByRule: Bool {
        switch self {
        case .readBackDisagreed: return false
        case .noSuchInvoice, .alreadyNumbered,
             .notTheNumberHeld, .notTheHighest, .invoiceWasSent, .sendCouldNotBeDetermined,
             .sendIsInFlight, .importedNumber, .invoiceIsClosed, .notHeldByAReview:
            return true
        }
    }
}

@ModelActor
actor InvoiceNumberAllocator {

    /// Where the sequence starts. It is a FLOOR, not a counter: the number
    /// actually issued is derived from the store every time.
    static let sequenceStartsAt: Int64 = 1_123

    /// Run by an import revert after its last check and before its delete, and
    /// used by nothing but the suite (ovation#70), the way `PaymentAllocator`'s
    /// `beforeWriting` is: a window of a few instructions cannot be raced by
    /// starting two things and looking, so this is the seam that opens it on
    /// purpose (L157, L524). Nil in the app, where nothing suspends between the
    /// check and the delete.
    var beforeDeletingImport: (@Sendable () async -> Void)?

    func setBeforeDeletingImport(_ hook: (@Sendable () async -> Void)?) {
        beforeDeletingImport = hook
    }

    /// Run by an import after its save and before its read back, by nothing but
    /// the suite, so a read back that disagrees can be produced on purpose rather
    /// than waited for (L1). Nil in the app.
    var afterImportSave: (@Sendable () async -> Void)?

    func setAfterImportSave(_ hook: (@Sendable () async -> Void)?) {
        afterImportSave = hook
    }

    /// Issues the next number in the sequence to a draft, recording in the same
    /// save that a review holds it (ovation#362). Review is the only caller.
    @discardableResult
    func allocate(to invoiceID: PersistentIdentifier) throws -> Int64 {
        // THE NUMBER AND ITS HOLD ARE ONE SAVE (ovation#362): a number that landed
        // without its hold would be one no launch could give back, and a hold that
        // landed without its number would mean nothing.
        let (number, id) = try modelContainer.saveUndoingOnFailure { context -> () -> (Int64, UUID) in
            let all = try Self.allInvoices(in: context)
            guard let invoice = all.first(where: { $0.persistentModelID == invoiceID }) else {
                throw InvoiceNumberRefusal.noSuchInvoice
            }
            if let existing = invoice.number {
                throw InvoiceNumberRefusal.alreadyNumbered(existing: existing)
            }

            let taken = Set(all.compactMap(\.number))
            var next = max(Self.sequenceStartsAt, (taken.max() ?? 0) + 1)
            // A store whose highest number is not its only one can still have a gap
            // at `next` filled by something this loop has not considered, so the
            // membership test is asked rather than assumed. It cannot spin: the set
            // is finite and `next` only rises.
            while taken.contains(next) { next += 1 }

            invoice.holdNumberForAReview(next)
            let chosen = next
            let id = invoice.id
            return { (chosen, id) }
        }

        // READ BACK. The write is a request until the store says otherwise, and a
        // number that did not land is one the next allocation will hand out
        // again (L127).
        let stored = try storedNumber(of: id)
        guard stored == number else {
            throw InvoiceNumberRefusal.readBackDisagreed(wrote: number, found: stored)
        }
        return number
    }

    /// Writes every invoice the QuickBooks exports agree about, with its lines and
    /// its payments, under the number QuickBooks issued (ovation#68, ovation#69,
    /// ovation#71).
    ///
    /// READ, DECIDE AND WRITE ON THIS ACTOR, IN ONE SAVE, under the gate every
    /// writer of money takes (ovation#175), because it writes payments. So an
    /// allocation cannot land on a number this is about to write, a re-run cannot
    /// find a key half written, and a crash leaves either the whole batch or none
    /// of it (L33).
    ///
    /// EACH INVOICE IS DECIDED IN THIS ORDER, and each refusal names its reason
    /// (L11): a key the store already holds is ALREADY IMPORTED, which is not a
    /// refusal; then the number (ovation#71), which is never renumbered, because
    /// the client, the accountant and the bank all have it; then a payment row an
    /// earlier batch wrote; then the client, which must be exactly one Ovation
    /// client of that name (L521); then whether Ovation's own arithmetic arrives at
    /// QuickBooks' total.
    ///
    /// EVERY ROW IT WRITES CARRIES `batch` FROM CONSTRUCTION (ovation#69), and the
    /// state a revert compares against is recorded in the same save (ovation#70).
    func importInvoices(_ candidates: [QuickBooksImportCandidate], batch: UUID) async throws
        -> QuickBooksImportWrite {
        let gate = MoneyWriteGates.gate(for: modelContainer)
        await gate.lock()
        defer { gate.unlock() }

        let (written, paymentsWritten, already, refused, unlike) = try modelContainer.saveUndoingOnFailure {
            context -> () -> ([Int], Int, [Int], [QuickBooksImportWrite.Refusal],
                              [QuickBooksImportWrite.TaxUnlikeTheClient]) in
            let invoices = try Self.allInvoices(in: context)
            var taken = Set(invoices.compactMap(\.number))
            var keys = Set(invoices.compactMap(\.importKey))
            let paymentKeys = Set(try context.fetch(FetchDescriptor<Payment>()).compactMap(\.importKey))
            let clients = Dictionary(grouping: try context.fetch(FetchDescriptor<Client>()), by: \.name)

            var written: [Int] = []
            var writtenModels: [Invoice] = []
            var payments: [Payment] = []
            var already: [Int] = []
            var refused: [QuickBooksImportWrite.Refusal] = []
            var unlike: [QuickBooksImportWrite.TaxUnlikeTheClient] = []
            func refuse(_ candidate: QuickBooksImportCandidate, _ reason: QuickBooksImportWrite.Reason) {
                refused.append(.init(invoiceRow: candidate.invoice.row, reason: reason))
            }

            for candidate in candidates.sorted(by: { $0.invoice.row < $1.invoice.row }) {
                let number = candidate.invoice.number
                if keys.contains(candidate.key.value) { already.append(candidate.invoice.row); continue }
                guard number > 0 else { refuse(candidate, .numberIsNotPositive); continue }
                guard !taken.contains(number) else { refuse(candidate, .numberAlreadyHeld(number: number)); continue }
                if let repeated = candidate.payments.filter({ paymentKeys.contains($0.key.value) })
                    .min(by: { $0.row.row < $1.row.row }) {
                    refuse(candidate, .paymentAlreadyImported(ledgerRow: repeated.row.row))
                    continue
                }
                let named = clients[candidate.invoice.name] ?? []
                guard let client = named.first else { refuse(candidate, .clientNotInOvation); continue }
                guard named.count == 1 else { refuse(candidate, .clientNameHeldBySeveral(count: named.count)); continue }

                let invoice = QuickBooksImportBuilder.invoice(candidate, client: client, batch: batch, in: context)
                guard invoice.total == .priced(candidate.invoice.amount) else {
                    refuse(candidate, .totalDiffers(ovation: invoice.total, quickBooks: candidate.invoice.amount))
                    // Deleted before any save, so nothing of it reaches the store.
                    context.delete(invoice)
                    continue
                }
                payments += QuickBooksImportBuilder.payments(candidate, onto: invoice, client: client,
                                                             batch: batch, in: context)
                taken.insert(number)
                keys.insert(candidate.key.value)
                written.append(candidate.invoice.row)
                if let billed = candidate.taxStatusBilled, billed != client.taxStatus {
                    unlike.append(.init(invoiceRow: candidate.invoice.row, billedUnder: billed,
                                        clientNow: client.taxStatus))
                }
                writtenModels.append(invoice)
            }

            for invoice in writtenModels { invoice.recordImportedState() }
            for payment in payments { payment.recordImportedState() }
            return { [written, already, refused, unlike] in (written, payments.count, already, refused, unlike) }
        }

        if let afterImportSave { await afterImportSave() }

        // READ BACK (L127). A batch the store does not hold in full is one the
        // report would describe as written while it is not.
        let stored = try modelContainer.reading { try Self.allInvoices(in: $0) }
            .filter { $0.importBatchID == batch }.count
        guard stored == written.count else {
            throw QuickBooksImportWriteFailure.readBackDisagreed(batch: batch, wrote: written.count, found: stored)
        }
        return QuickBooksImportWrite(batch: batch, written: written, paymentsWritten: paymentsWritten,
                                     alreadyImported: already, refused: refused, taxedUnlikeTheClient: unlike)
    }

    /// Gives back the number a review took, when the sheet closes without sending.
    ///
    /// `number` is what the caller believes the invoice holds, so a close that
    /// runs twice, or a sheet holding an old value, refuses rather than clearing
    /// whatever the invoice holds by then. See the header for the rule.
    func release(_ number: Int64, from invoiceID: PersistentIdentifier) throws {
        let id = try modelContainer.saveUndoingOnFailure { context in
            let all = try Self.allInvoices(in: context)
            guard let invoice = all.first(where: { $0.persistentModelID == invoiceID }) else {
                throw InvoiceNumberRefusal.noSuchInvoice
            }
            guard invoice.number == number else {
                throw InvoiceNumberRefusal.notTheNumberHeld(asked: number, holds: invoice.number)
            }
            if invoice.importKey != nil {
                throw InvoiceNumberRefusal.importedNumber(number: number)
            }
            if invoice.closure != nil {
                throw InvoiceNumberRefusal.invoiceIsClosed(number: number)
            }
            switch invoice.sentStatus {
            case .notSent: break
            case .sent: throw InvoiceNumberRefusal.invoiceWasSent(number: number)
            case .couldNotDetermine: throw InvoiceNumberRefusal.sendCouldNotBeDetermined(number: number)
            // ovation#460. THE REFUSAL THIS CASE WAS ADDED FOR. An invoice left
            // `notSent` across the Gmail call reached this switch through the one arm
            // that permits a release, so a timeout handed back a number Gmail may
            // already have delivered and the next review issued it again.
            case .attempting: throw InvoiceNumberRefusal.sendIsInFlight(number: number)
            }
            // ovation#362. ASKED AFTER THE SEND STATE, so an invoice that is sent or in
            // flight still refuses by the reason that names it, and this catches the
            // one those cannot: a draft again after an attempt, which is `notSent`.
            guard invoice.numberHeldByAReview else {
                throw InvoiceNumberRefusal.notHeldByAReview(number: number)
            }
            // Cancelled, deleted and imported rows count toward the highest, for the
            // reason `allInvoices` gives: their numbers are spent.
            //
            // A DELETED DRAFT STILL COUNTS, and that survived the 2026-09-20 rename
            // deliberately rather than by not being looked at. A draft can hold a
            // number it was never sent with (PRD 46g), and deleting it is the moment
            // the number could be handed back. It is NOT handed back here: the row
            // still exists, nothing outside Ovation has ever seen the number, and a
            // gap in the sequence is explainable while a number meaning two different
            // invoices is not (PRD 6, L186). ovation#362 left that as it is: its launch
            // sweep gives back only through this method, so a deleted draft still
            // holding a review's number is refused above as closed and keeps it.
            if let highest = all.compactMap(\.number).max(), highest > number {
                throw InvoiceNumberRefusal.notTheHighest(number: number, highest: highest)
            }

            invoice.giveBackReviewedNumber()
            let id = invoice.id
            return { id }
        }

        // READ BACK, for the same reason as `allocate`: a number that did not really
        // come off this invoice is one the next allocation would hand out twice.
        let stored = try storedNumber(of: id)
        guard stored == nil else {
            throw InvoiceNumberRefusal.readBackDisagreed(wrote: number, found: stored)
        }
    }

    /// Gives back every number a review still held when the app last stopped
    /// (ovation#362). Run once at launch, BEFORE any review can open, because a
    /// review opened first would hold a number this could not tell from an
    /// abandoned one.
    ///
    /// EVERY GIVE BACK GOES THROUGH `release`, so the sweep has no rules of its own
    /// to drift from the sheet's (L370): a number that is not the highest, or whose
    /// invoice is closed, is kept and reported.
    ///
    /// FROM THE TOP DOWN, because `release` gives back only the highest number, so
    /// two reviews open at the quit would otherwise keep the lower for no reason.
    func releaseNumbersAbandonedReviewsHeld() throws -> AbandonedReviewSweep {
        let held = try modelContainer.reading { try Self.allInvoices(in: $0) }
            .filter(\.numberHeldByAReview)
            .compactMap { invoice in invoice.number.map { ($0, invoice.persistentModelID) } }
            .sorted { $0.0 > $1.0 }
        var released: [Int64] = []
        var kept: [Int64: InvoiceNumberRefusal] = [:]
        for (number, id) in held {
            do {
                try release(number, from: id)
                released.append(number)
            } catch let refusal as InvoiceNumberRefusal {
                kept[number] = refusal
            }
        }
        return AbandonedReviewSweep(released: released, kept: kept)
    }

    /// Every invoice in the store, and the target is found IN it rather than
    /// through the identifier subscript.
    ///
    /// THE SUBSCRIPT IS NOT SAFE FOR A ROW THAT HAS BEEN DELETED. Handed the
    /// identifier of an invoice deleted since the caller read it, it returns a
    /// non-nil object that traps the moment any property is read: "this model
    /// instance was invalidated because its backing data could no longer be found
    /// in the store". That is not a refusal, it is the process dying, and a row
    /// deleted between a screen reading it and this running is an ordinary race
    /// rather than an exotic one. A fetch simply does not return it, so the
    /// guard above can refuse by name.
    ///
    /// ONE FETCH SERVES BOTH QUESTIONS, the target and the numbers already taken,
    /// so this is cheaper than the subscript version was rather than dearer.
    ///
    /// THE SCALE, STATED (L24): the FreshBooks history holds 171 issued invoices
    /// across nine years, so this is a few hundred rows and grows by tens a year.
    /// Reading all of them to find one maximum is the right shape at that size
    /// and would not be at a hundred thousand.
    ///
    /// CANCELLED AND DISMISSED ROWS COUNT. Their numbers are spent: a cancelled
    /// invoice keeps its number and a client may be holding a copy of it.
    private static func allInvoices(in context: ModelContext) throws -> [Invoice] {
        try context.fetch(FetchDescriptor<Invoice>())
    }

    /// The number the store holds for this invoice, read through a context of its
    /// own so it is what was saved rather than what any context still has.
    private func storedNumber(of id: UUID) throws -> Int64? {
        try modelContainer.reading { try $0.fetch(FetchDescriptor<Invoice>()).first { $0.id == id }?.number }
    }
}

