// ovation#914, PRD 2 and 2a. An invoice made from scratch, for work no booking
// stands behind: a print sale, a licensing fee, a job never entered in Downbeat.
//
// IT IS AN ORDINARY DRAFT FROM THE MOMENT IT EXISTS. It is built by
// `Invoice.draft`, the constructor `BookingDrafter` uses, so its rate, tax rate and
// due date come from one place; it is numbered by the review, sent through
// `ReviewGate` and `InvoiceSender`, and paid through `PaymentAllocator`, the paths a
// booked invoice takes (R1). Nothing downstream asks where an invoice came from.
//
// AN EXISTING CLIENT OR NONE, NEVER A NEW ONE (Dan, 2026-12-12). A client not in
// Ovation is added in Downbeat first, so a client this store does not hold is
// refused rather than created.
//
// WHAT IT LACKS IS REFUSED AT THE SEND, BY NAME. A blank draft has no kind, no date
// of the work and no lines, and `Invoice.refusals` names each one, so the draft can
// exist half filled while Dan fills it and can never go out that way (R2, R3).
//
// THE DATE OF THE WORK IS THE INVOICE DATE, the field a booked invoice's shoot day
// fills, so it decides the tax year and the list group exactly as a shoot date does.
// There is no second date field (R3).
//
// A DRAFT LEFT WITH NO CLIENT AND NOTHING TYPED ON IT IS DISCARDED (ovation#914,
// R5). Typed on it means a line, a discount or a referral credit: a draft with no
// client and any of those is kept, in the invoice list, until Dan chooses its
// client or deletes it, because throwing it away would throw away what he typed.
// A draft with a client is ordinary and stays until it is sent or deleted.
// Leaving is Back to the list or a second New invoice. A quit is heard by no
// writer, so the next launch removes what it left, by the same rule.
//
// ITS CLIENT, KIND AND DATE OF THE WORK ARE SET ON THE INVOICE SCREEN, one at a
// time, by `apply`, and only while the draft is unsent and nothing stands behind
// it. A booked draft takes all three from its booking and is refused here.
import Foundation
import SwiftData

/// Why no draft was made from scratch.
enum FromScratchDraftRefusal: Error, Equatable, Sendable {
    /// The client asked for is not in this store. Ovation does not create one here.
    case clientNotHeld

    var sentence: String {
        switch self {
        case .clientNotHeld:
            return "That client is not in Ovation, so no invoice was made. Add the client "
                + "in Downbeat first."
        }
    }
}

/// What leaving a draft made from scratch came to.
enum FromScratchLeaving: Equatable, Sendable {
    /// It had no client and nothing typed on it, so it was removed.
    case discarded
    /// It has a client, so it is an ordinary draft and stays.
    case keptWithItsClient
    /// It has no client and is not a blank draft any more: it has a line, a
    /// discount or a referral credit typed on it, or a number, a send, an
    /// allocation, a refund or a closure, or a booking, an import or a shoot stands
    /// behind it. Kept, because removing any of those removes what Dan typed or a
    /// fact about money, about the number sequence or about work that was booked.
    case keptBecauseItIsNoLongerBlank
    /// There was nothing there to leave.
    case alreadyGone
}

/// One thing Dan does to a draft made from scratch from its own header.
enum FromScratchChange: Equatable, Sendable {
    /// The client it is for, one this store already holds.
    case client(PersistentIdentifier)
    /// What it is for, one of the kinds `InvoiceKind.offered` lists.
    case kind(InvoiceKind)
    /// The date of the work, which is the invoice date.
    case workDay(BusinessDate)
    /// He went back to the list or started another, so a draft with no client and
    /// nothing typed on it goes.
    case left
}

/// Why a change to a draft made from scratch was not written.
enum FromScratchChangeRefusal: Error, Equatable, Sendable {
    case invoiceNotHeld
    case clientNotHeld
    case notMadeFromScratch
    case alreadySent
    case kindNotOffered
    case carriesTheClientsMoney
    case mayHaveGoneToTheClient

    var sentence: String {
        switch self {
        case .invoiceNotHeld:
            return "That invoice is no longer in Ovation, so nothing was changed."
        case .clientNotHeld:
            return "That client is no longer in Ovation, so the invoice was not changed."
        case .notMadeFromScratch:
            return "This invoice came from a booking or an import, which decides its "
                + "client, its kind and its date."
        case .alreadySent:
            return "This invoice has been sent, so its client, its kind and its date stay "
                + "as the client was told."
        case .kindNotOffered:
            return "That is not a kind an invoice can be given."
        case .carriesTheClientsMoney:
            return "This invoice has the current client's money or credit on it. Take "
                + "that off before choosing another client."
        case .mayHaveGoneToTheClient:
            return "This invoice may already have gone out to its client, so it cannot be put under "
                + "another one."
        }
    }
}

@ModelActor
actor FromScratchDrafter {

    /// A blank draft from scratch, dated `workDay` and of `kind` where those are
    /// known, for the held client `clientID` names, or for nobody yet.
    ///
    /// `day` is the day it is made on, which the history opens with; `workDay` is
    /// the date of the work, which is the invoice date. A `kind` of nil is the kind
    /// not chosen yet, which the send refuses by name.
    func draft(for clientID: PersistentIdentifier?, kind: InvoiceKind?,
               workDay: BusinessDate?, at rate: Money,
               on day: BusinessDate) throws -> PersistentIdentifier {
        try modelContainer.saveUndoingOnFailure { context in
            var client: Client?
            if let clientID {
                // FETCHED AND MATCHED, NEVER SUBSCRIPTED: a subscript traps on a row
                // deleted since the caller read it.
                guard let held = try context.fetch(FetchDescriptor<Client>())
                    .first(where: { $0.persistentModelID == clientID })
                else { throw FromScratchDraftRefusal.clientNotHeld }
                client = held
            }
            let invoice = Invoice.draft(for: client,
                                        kind: kind ?? .fromScratchBeforeItIsChosen,
                                        workDay: workDay, at: rate, createdOn: day)
            context.insert(invoice)
            return { invoice.persistentModelID }
        }
    }

    /// Called when Dan leaves a draft made from scratch. Removes it only when it has
    /// no client AND is still blank, and says which of these it came to:
    ///
    ///   - it has a client: kept, an ordinary draft (`keptWithItsClient`);
    ///   - it has no client and is no longer blank, because a line, a discount or a
    ///     referral credit was typed on it, or it took a number, was sent, has an
    ///     allocation or a refund against it, was closed, or has a booking, an
    ///     import or a shoot behind it: kept (`keptBecauseItIsNoLongerBlank`);
    ///   - it has no client and none of those: removed (`discarded`);
    ///   - the store no longer holds it: nothing done (`alreadyGone`).
    ///
    /// The rule itself is `leaving(_:)`, which the launch's sweep applies too.
    ///
    /// UNDER THE MONEY GATE, because removing an invoice removes its lines, and the
    /// line writer and the payment allocator write under it too.
    func leave(_ invoiceID: PersistentIdentifier) async throws -> FromScratchLeaving {
        let gate = MoneyWriteGates.gate(for: modelContainer)
        await gate.lock()
        defer { gate.unlock() }

        return try modelContainer.saveUndoingOnFailure { context in
            guard let invoice = try context.fetch(FetchDescriptor<Invoice>())
                .first(where: { $0.persistentModelID == invoiceID })
            else { return { .alreadyGone } }
            let leaving = Self.leaving(invoice)
            guard leaving == .discarded else { return { leaving } }
            context.delete(invoice)
            return { .discarded }
        }
    }

    /// What leaving this invoice comes to, decided and not yet done. The one rule
    /// `leave` and the launch's sweep both apply, so a quit cannot keep or remove a
    /// draft that Back to the list would have treated the other way.
    private static func leaving(_ invoice: Invoice) -> FromScratchLeaving {
        // Bound first rather than read as `invoice.client?.member`: that form trips a
        // compiler fault that depends on how files are batched (ovation#497).
        let client = invoice.client
        guard client == nil else { return .keptWithItsClient }
        guard invoice.wasMadeFromScratch, case .notSent = invoice.sentStatus,
              invoice.number == nil, invoice.allocations.isEmpty, invoice.refunds.isEmpty,
              invoice.closure == nil
        else { return .keptBecauseItIsNoLongerBlank }
        // WHAT DAN TYPED IS NEVER THROWN AWAY FOR HIM. A kind or a date of the work
        // alone is not counted as typed: each is one choice in the head, made again
        // in a moment, and a draft holding only those is still an empty page.
        guard invoice.lineItems.isEmpty, invoice.discount == nil,
              invoice.referralCredit == nil
        else { return .keptBecauseItIsNoLongerBlank }
        return .discarded
    }

    /// Removes every draft a quit left with no client and nothing typed on it, and
    /// answers how many went. Run at launch, before any screen has the store, so nothing it removes is open.
    func discardDraftsLeftBlank() async throws -> Int {
        let gate = MoneyWriteGates.gate(for: modelContainer)
        await gate.lock()
        defer { gate.unlock() }

        return try modelContainer.saveUndoingOnFailure { context in
            let left = try context.fetch(FetchDescriptor<Invoice>())
                .filter { Self.leaving($0) == .discarded }
            for invoice in left { context.delete(invoice) }
            return { left.count }
        }
    }

    /// Writes one change Dan made in the draft's header, or throws why it was not.
    ///
    /// THE DUE DATE FOLLOWS THE CLIENT AND THE DATE OF THE WORK ONLY WHILE IT IS THE
    /// STANDING ONE. A due date Dan set himself differs from what the standing terms
    /// give, and is then left alone, so choosing the client afterwards cannot undo it.
    func apply(_ change: FromScratchChange, to invoiceID: PersistentIdentifier, on day: BusinessDate,
               foundNotRecorded: @escaping SendFound) async throws {
        if case .left = change {
            _ = try await leave(invoiceID)
            return
        }
        let gate = MoneyWriteGates.gate(for: modelContainer)
        await gate.lock()
        defer { gate.unlock() }

        try await modelContainer.saveUndoingOnFailureAcrossAwaits { context in
            guard let invoice = try context.fetch(FetchDescriptor<Invoice>())
                .first(where: { $0.persistentModelID == invoiceID })
            else { throw FromScratchChangeRefusal.invoiceNotHeld }
            guard invoice.wasMadeFromScratch else { throw FromScratchChangeRefusal.notMadeFromScratch }
            try await invoice.refuseUnlessUnsent(sent: FromScratchChangeRefusal.alreadySent,
                                                 unsettled: FromScratchChangeRefusal.alreadySent,
                                                 readOn: day, foundNotRecorded: foundNotRecorded)

            let current = invoice.client
            let dueIsStanding = invoice.dueDate
                == Invoice.standingDueDate(for: current, workDay: invoice.invoiceDate)
            switch change {
            case .client(let clientID):
                guard let held = try context.fetch(FetchDescriptor<Client>())
                    .first(where: { $0.persistentModelID == clientID })
                else { throw FromScratchChangeRefusal.clientNotHeld }
                if let current, current.persistentModelID != clientID {
                    if invoice.firstSendMayHaveGone { throw FromScratchChangeRefusal.mayHaveGoneToTheClient }
                    if !invoice.allocations.isEmpty || invoice.referralCredit != nil {
                        throw FromScratchChangeRefusal.carriesTheClientsMoney
                    }
                }
                invoice.client = held
            case .kind(let kind):
                guard InvoiceKind.offered.contains(kind) else {
                    throw FromScratchChangeRefusal.kindNotOffered
                }
                invoice.kind = kind
            case .workDay(let day):
                invoice.invoiceDate = day
            case .left:
                return {}
            }
            if dueIsStanding {
                let chosen = invoice.client
                invoice.dueDate = Invoice.standingDueDate(for: chosen, workDay: invoice.invoiceDate)
            }
            return {}
        }
    }
}

extension ProblemKind {
    /// The launch could not remove the drafts a quit left with no client and nothing
    /// typed on them.
    static let blankDraftsNotDiscarded = ProblemKind("invoices.blank-drafts-not-discarded")
}

/// The launch's one call into the sweep that removes the drafts a quit left with no
/// client and nothing typed on them. Awaited before any screen has the store, so
/// no draft it removes is open.
///
/// A SWEEP THAT FAILS IS SAID IN THE PROBLEMS LIST, and a later launch whose sweep
/// worked resolves it. Failing leaves every draft where it was, in the invoice
/// list, where it can still be given a client.
@MainActor
enum BlankDraftsLeftAtQuit {

    static let couldNotDiscard = "A new invoice left with no client and nothing on it could "
        + "not be removed. It is in the invoice list as a draft, and Ovation will try "
        + "again next launch."

    /// One sweep with its work supplied, which is how the suite makes one fail.
    static func discard(sweep: () async throws -> Int, problems: ProblemsStore,
                        now: Date) async {
        let id = Problem.identity(kind: .blankDraftsNotDiscarded, subject: nil)
        do {
            _ = try await sweep()
            if problems.open.contains(where: { $0.id == id }) {
                _ = problems.resolve(
                    id, because: "a later launch removed the drafts left with no client and "
                        + "nothing on them",
                    now: now)
            }
        } catch {
            _ = problems.raise(kind: .blankDraftsNotDiscarded, subject: nil,
                               sentence: couldNotDiscard, now: now, ifOpenAndRead: .showAgain)
        }
    }

    /// Over the store that has just opened.
    static func discard(over container: ModelContainer, problems: ProblemsStore,
                        now: Date) async {
        await discard(sweep: {
            try await FromScratchDrafter(modelContainer: container).discardDraftsLeftBlank()
        }, problems: problems, now: now)
    }
}
