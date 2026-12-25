// Changing what a draft charges from its own screen (ovation#1053, PRD 11r, 11s):
// the changes a correction takes, made to the draft by the same rule, and a shoot
// that came from a booking taken off with its booking decided.
//
// A BOOKED SHOOT IS NEVER BILLED NOWHERE. The booking queue is never consumed, and
// `BookingDrafter` decides a booking is drafted by finding a shoot carrying its key,
// so a booked shoot that simply went would be drafted again or lost. Each answer
// therefore keeps the shoot's row, with its key, on an invoice the drafter asks: a
// new draft of its own, or one closed as deleted, which is how PRD 1b records a
// booking never billed. `Invoice.write` refuses to drop a booked shoot, so this is
// the only way one comes off a draft.
//
// ONE CONTEXT AND ONE SAVE, under the gate every writer of money takes, so a crash
// leaves the shoot where it was or where it went, and a second press finds it gone
// and moves nothing.
import Foundation
import SwiftData

/// What happens to the booking of a shoot taken off a draft (PRD 11s).
enum BookedShootAnswer: Equatable, Sendable {
    /// The shoot goes to a new draft of its own, for the same client.
    case billOnItsOwn
    /// The booking is recorded as never billed.
    case neverBill
}

/// One thing the invoice screen asks of a draft.
enum DraftChange: Equatable, Sendable {
    /// A change a correction takes too, made to the draft by the same rule.
    case charges(CorrectionChange)
    /// A shoot that came from a booking, taken off with its booking decided.
    case bookedShoot(UUID, BookedShootAnswer)
}

@ModelActor
actor DraftChargesWriter {

    /// Makes one change to the draft `invoice` and answers with nil, or with why
    /// nothing was changed in the refusing rule's own sentence.
    ///
    /// THE DAY COMES FROM `now`, which the app reads at its own edge.
    static func run(_ change: DraftChange, on invoice: PersistentIdentifier,
                    container: ModelContainer, now: Date,
                    foundNotRecorded: @escaping SendFound) async -> String? {
        do {
            try await DraftChargesWriter(modelContainer: container)
                .make(change, on: invoice, day: .stamping(now), foundNotRecorded: foundNotRecorded)
            return nil
        } catch let refusal as InvoiceChargesRefusal {
            return refusal.draftSentence
        } catch let went as GmailShowsItWent {
            return went.sentence
        } catch {
            return CorrectInvoice.sentence(for: error, changed: "the draft")
        }
    }

    /// Makes one change to an unsent draft. A change that is refused writes nothing.
    ///
    /// - Parameter day: the day the change is made, which dates a draft of its own,
    ///   a booking recorded as never billed and any referral hours given back.
    func make(_ change: DraftChange, on invoiceID: PersistentIdentifier, day: BusinessDate,
              foundNotRecorded: @escaping SendFound) async throws {
        let gate = MoneyWriteGates.gate(for: modelContainer)
        await gate.lock()
        defer { gate.unlock() }

        try await modelContainer.saveUndoingOnFailureAcrossAwaits { context in
            // FETCHED AND MATCHED, NEVER SUBSCRIPTED: the invoice may have gone since
            // the screen read it, and a subscript on a missing row traps.
            guard let invoice = try context.fetch(FetchDescriptor<Invoice>())
                .first(where: { $0.persistentModelID == invoiceID })
            else { throw InvoiceLineRefusal.noSuchInvoice }
            try invoice.refuseUnlessUnsent(sent: InvoiceLineRefusal.invoiceWasSent,
                                           unsettled: InvoiceLineRefusal.sendIsUnsettled)
            if let went = invoice.whyItIsHeldAsSent(foundAt: await foundNotRecorded(.invoice, invoice.id)) {
                throw GmailShowsItWent(sentence: went)
            }
            switch change {
            case .charges(let change):
                let type = try change.chargedAs.map { try ServiceType.chargeable($0, in: context) }
                try invoice.write(try invoice.charges.applying(change, chargedAs: type), in: context, on: day,
                                  serviceTypes: type.map { [$0.id: $0] } ?? [:])
            case .bookedShoot(let shootID, let answer):
                try Self.takeOff(shootID, from: invoice, answer, in: context, on: day)
            }
            return {}
        }
    }

    /// Moves the booked shoot and the lines it prices, rows and all, to a new draft
    /// for the same client, closed as deleted where the booking is never billed.
    private static func takeOff(_ shootID: UUID, from invoice: Invoice, _ answer: BookedShootAnswer,
                                in context: ModelContext, on day: BusinessDate) throws {
        guard let shoot = invoice.shoots.first(where: { $0.id == shootID }) else {
            throw InvoiceChargesRefusal.noSuchShootToRemove
        }
        // The only shoot stays, by the rule a plain Remove keeps.
        _ = try invoice.charges.removingShoot(shootID)
        guard shoot.bookingKey != nil else { throw InvoiceChargesRefusal.notWrittenHere }

        let own = Invoice.draft(for: invoice.client, kind: invoice.kind, workDay: shoot.day,
                                at: invoice.hourlyRate, createdOn: day)
        context.insert(own)
        let lines = invoice.lineItems.filter { $0.shoot?.id == shootID }
        invoice.shoots.removeAll { $0.id == shootID }
        invoice.lineItems.removeAll { line in lines.contains { $0.id == line.id } }
        own.add(shoot)
        for line in lines { own.add(line) }
        try invoice.keepReferralCreditWithinCharges(in: context, on: day)

        if answer == .neverBill {
            own.closure = .deleted(on: day, reason: "Never billed, taken off another draft")
        }
    }
}
