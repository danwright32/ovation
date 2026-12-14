// Moving a booked draft's shoot to another day (ovation#950).
//
// A SCREEN NEVER WRITES, AN ACTOR DOES (PRD 51l), the shape `ShootTimesWriter` and
// `InvoiceDueDateWriter` use and for the same reason: a screen holding a model
// object from before an actor wrote to it puts its whole stale snapshot back on its
// next save, so the screen holds an identifier and nothing else.
//
// THE RULE IS THE CHARGES VALUE'S, not this actor's. `InvoiceCharges.movingShoot`
// moves the shoot, dates the invoice from its shoots and moves a due date left
// behind by the client's terms; this actor refuses what may not change, asks it,
// and writes the answer back in one save.
//
// NO MONEY GATE. A day changes no figure an allocation is measured against, which
// is why the due date and times writers take none either.
import Foundation
import SwiftData

@ModelActor
actor ShootDateWriter {

    /// Moves the shoot to `day`, and the invoice's dates with it.
    func moveShoot(_ shootID: PersistentIdentifier, to day: BusinessDate) throws {
        // FETCHED AND MATCHED, NEVER SUBSCRIPTED: the subscript traps on a row
        // deleted since the screen read it.
        guard let shoot = try modelContext.fetch(FetchDescriptor<Shoot>())
            .first(where: { $0.persistentModelID == shootID }),
            let invoice = shoot.invoice
        else { throw ShootDateRefusal.noSuchShoot }

        switch invoice.sentStatus {
        case .notSent: break
        case .sent: throw ShootDateRefusal.invoiceWasSent
        case .attempting, .couldNotDetermine: throw ShootDateRefusal.sendIsUnsettled
        }

        let client = invoice.client
        let terms = PaymentTerms.standing(days: client?.paymentTermDays)
        try invoice.write(invoice.charges.movingShoot(shoot.id, to: day, terms: terms), in: modelContext)
        try modelContext.save()
    }
}

/// Why a shoot was not moved.
enum ShootDateRefusal: Error, Equatable, CaseIterable {
    /// The shoot is gone, removed since the screen read it.
    case noSuchShoot
    /// It has been sent, so its dates are what the client was told.
    case invoiceWasSent
    /// A send is in flight or could not be settled, so the render this would change
    /// may already be in a client's inbox.
    case sendIsUnsettled

    /// What the screen says. Each names what happened, because a control that does
    /// nothing and gives no reason leaves pressing it again as the only diagnosis.
    var sentence: String {
        switch self {
        case .noSuchShoot:
            return "That shoot is no longer there, so its date was not changed."
        case .invoiceWasSent:
            return "This invoice has been sent, so its shoot dates are what the client was told."
        case .sendIsUnsettled:
            return "A send for this invoice has not settled, so its dates cannot change yet."
        }
    }
}
