// ovation#457, PRD 5.4. Adding a line to an invoice, and changing or removing one.
//
// A SCREEN NEVER WRITES, AN ACTOR DOES (PRD 51l, ovation#440), the shape the
// other three writers on this screen use and for the same reason: a screen
// holding a model object from before an actor wrote to it puts its whole stale
// snapshot back on its next save.
//
// IT TAKES THE STORE'S MONEY GATE, and that is the part worth reading twice.
// `PaymentAllocator` refuses an allocation larger than `invoice.amountOutstanding`,
// which is derived from the invoice's TOTAL, and a line changes that total. A
// line written while an allocation is deciding leaves the allocation's ceiling
// describing an invoice that no longer exists, so the invoice can end up holding
// more money than it asks for with every individual step correct (ovation#175,
// L157). The gate's own header says it serializes "every writer of money against
// an invoice", and this is one.
//
// THE LINE HAS NO SHOOT. PRD 4 puts rush turnaround and preview images
// on the invoice rather than on a shoot, and `LineItem.flat` takes no shoot so
// that none can be assigned afterwards: a flat charge that reached a shoot was
// priced as hours times its amount, and $150 of rush turnaround on a three hour
// shoot came to $450 on an invoice that totalled correctly against its own parts
// (ovation#431).
//
// IT REFUSES NO AMOUNT IT IS GIVEN, including zero, which is a comped line and a
// legitimate one (PRD 5.1b), and including a negative, which `LineItem.flat`
// records as allowed. What refuses an amount is the control, and only for one
// it cannot READ.
import Foundation
import SwiftData

@ModelActor
actor InvoiceLineWriter {

    func addLine(ofType typeID: PersistentIdentifier,
                 price: LinePrice,
                 to invoiceID: PersistentIdentifier,
                 on day: BusinessDate,
                 foundNotRecorded: @escaping SendFound) async throws {
        let gate = MoneyWriteGates.gate(for: modelContainer)
        await gate.lock()
        defer { gate.unlock() }

        try await modelContainer.saveUndoingOnFailureAcrossAwaits { context in
            // FETCHED AND MATCHED, NEVER SUBSCRIPTED. `ModelContext`'s subscript traps
            // on a row deleted since the caller read it, and the screen is a
            // photograph taken at the last write.
            guard let invoice = try context.fetch(FetchDescriptor<Invoice>())
                .first(where: { $0.persistentModelID == invoiceID })
            else { throw InvoiceLineRefusal.noSuchInvoice }

            try await invoice.refuseUnlessUnsent(sent: InvoiceLineRefusal.invoiceWasSent,
                                                 unsettled: InvoiceLineRefusal.sendIsUnsettled,
                                                 readOn: day, foundNotRecorded: foundNotRecorded)

            guard let type = try context.fetch(FetchDescriptor<ServiceType>())
                .first(where: { $0.persistentModelID == typeID })
            else { throw InvoiceLineRefusal.noSuchServiceType }

            // RETIRED RATHER THAN DELETED (PRD 5.30), so a retired type is still
            // there to be asked for and is refused BY NAME rather than reported
            // missing: the two are different facts and a person reading "no such
            // type" about one they can see in their own history is being told
            // something untrue (L11).
            guard type.retiredOn == nil else { throw InvoiceLineRefusal.serviceTypeIsRetired }

            try price.refuseUnlessItFits(type.role)
            let line = switch price {
            case .amount(let amount): LineItem.flat(amount, describedAs: type.name)
            case .hours(let hours, let rate): LineItem.hourly(hours: hours, at: rate, describedAs: type.name)
            }
            line.serviceType = type
            invoice.add(line)
            context.insert(line)
            // A NEW LINE IS NOT ONE `Invoice.write` PUTS BACK, since a line keeps the
            // identity it was made with, so the rule it would ask is asked here.
            try invoice.keepReferralCreditWithinCharges(in: context, on: day)
            return {}
        }
    }

    /// One line's words, hours and amount, as a person saving it gives them
    /// (ovation#950). The rule is `InvoiceCharges.editingLine`'s, and its refusals
    /// reach the caller as `InvoiceChargesRefusal`.
    func editLine(_ lineID: PersistentIdentifier, summary: String, hours: Hours?,
                  unitAmount: Money, on day: BusinessDate,
                  foundNotRecorded: @escaping SendFound) async throws {
        try await change(lineID, on: day, foundNotRecorded: foundNotRecorded) { charges, id in
            try charges.editingLine(id, summary: summary, hours: hours, unitAmount: unitAmount)
        }
    }

    /// Takes one line off its invoice and out of the store (ovation#950), by
    /// `InvoiceCharges.removingLine`'s rule.
    func removeLine(_ lineID: PersistentIdentifier, on day: BusinessDate,
                    foundNotRecorded: @escaping SendFound) async throws {
        try await change(lineID, on: day, foundNotRecorded: foundNotRecorded) { charges, id in try charges.removingLine(id) }
    }

    /// Under the gate: finds the line and its invoice, refuses what may not change,
    /// asks the value for the change and writes it back in one save.
    private func change(_ lineID: PersistentIdentifier, on day: BusinessDate, foundNotRecorded: @escaping SendFound,
                        _ edit: (InvoiceCharges, UUID) throws -> InvoiceCharges) async throws {
        let gate = MoneyWriteGates.gate(for: modelContainer)
        await gate.lock()
        defer { gate.unlock() }

        try await modelContainer.saveUndoingOnFailureAcrossAwaits { context in
            guard let line = try context.fetch(FetchDescriptor<LineItem>())
                .first(where: { $0.persistentModelID == lineID }),
                let invoice = line.invoice
            else { throw InvoiceLineRefusal.noSuchLine }

            try await invoice.refuseUnlessUnsent(sent: InvoiceLineRefusal.invoiceWasSent,
                                                 unsettled: InvoiceLineRefusal.sendIsUnsettled,
                                                 readOn: day, foundNotRecorded: foundNotRecorded)

            try invoice.write(edit(invoice.charges, line.id), in: context, on: day)
            return {}
        }
    }
}

/// Why a line was not added, changed or removed.
enum InvoiceLineRefusal: Error, Equatable, CaseIterable {
    /// The invoice is gone, removed since the screen read it.
    case noSuchInvoice
    /// The line is gone, removed since the screen read it.
    case noSuchLine
    /// It has been sent, so its charges are what the client was told.
    case invoiceWasSent
    /// A send is in flight or could not be settled, so the render this would
    /// change may already be in a client's inbox.
    case sendIsUnsettled
    /// The service type is gone.
    case noSuchServiceType
    /// The service type is retired, so it names work no longer offered.
    case serviceTypeIsRetired

    /// What the screen says. Each names what happened rather than only refusing,
    /// because a control that does nothing and gives no reason leaves pressing it
    /// again as the only diagnosis (L109).
    var sentence: String {
        switch self {
        case .noSuchInvoice:
            return "That invoice is no longer there, so the line was not added."
        case .noSuchLine:
            return "That line is no longer there, so it was not changed."
        case .invoiceWasSent:
            return "This invoice has been sent, so its charges are what the client was told."
        case .sendIsUnsettled:
            return "A send for this invoice has not settled, so its charges cannot change yet."
        case .noSuchServiceType:
            return "That service type is no longer there, so the line was not added."
        case .serviceTypeIsRetired:
            return "That service type has been retired, so it cannot be charged for."
        }
    }
}
