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
// A BLANK DRAFT LEFT WITHOUT A CLIENT IS DISCARDED (Dan, 2026-12-12, R5). A draft
// with a client is ordinary and stays until it is sent or deleted.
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
    /// It had no client, so it was removed with everything on it.
    case discarded
    /// It has a client, so it is an ordinary draft and stays.
    case keptWithItsClient
    /// It has no client and is not a blank draft any more: it has a number, a send,
    /// money against it or a closure. Kept, because removing any of those removes a
    /// fact about money or about the number sequence (L5).
    case keptBecauseItIsNoLongerBlank
    /// There was nothing there to leave.
    case alreadyGone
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
        var client: Client?
        if let clientID {
            // FETCHED AND MATCHED, NEVER SUBSCRIPTED: a subscript traps on a row
            // deleted since the caller read it.
            guard let held = try modelContext.fetch(FetchDescriptor<Client>())
                .first(where: { $0.persistentModelID == clientID })
            else { throw FromScratchDraftRefusal.clientNotHeld }
            client = held
        }
        let invoice = Invoice.draft(for: client,
                                    kind: kind ?? .fromScratchBeforeItIsChosen,
                                    workDay: workDay, at: rate, createdOn: day)
        modelContext.insert(invoice)
        try modelContext.save()
        return invoice.persistentModelID
    }

    /// Called when Dan leaves a draft made from scratch. Removes it when it has no
    /// client, and keeps it otherwise.
    ///
    /// UNDER THE MONEY GATE, because removing an invoice removes its lines, and the
    /// line writer and the payment allocator write under it too.
    func leave(_ invoiceID: PersistentIdentifier) async throws -> FromScratchLeaving {
        let gate = MoneyWriteGates.gate(for: modelContainer)
        await gate.lock()
        defer { gate.unlock() }

        guard let invoice = try modelContext.fetch(FetchDescriptor<Invoice>())
            .first(where: { $0.persistentModelID == invoiceID })
        else { return .alreadyGone }
        // Bound first rather than read as `invoice.client?.member`: that form trips a
        // compiler fault that depends on how files are batched (ovation#497).
        let client = invoice.client
        guard client == nil else { return .keptWithItsClient }
        guard case .notSent = invoice.sentStatus, invoice.number == nil,
              invoice.allocations.isEmpty, invoice.refunds.isEmpty, invoice.closure == nil
        else { return .keptBecauseItIsNoLongerBlank }
        modelContext.delete(invoice)
        try modelContext.save()
        return .discarded
    }
}
