// What an invoice charges, as one value, and the arithmetic that prices it.
//
// ONE VALUE, SO ONE FIELD LIST. The lines and the shoots they price, the dates, the
// frozen rates, the discount, the referral credit and the tax status it is charged
// under. `Invoice` prices itself by reading this value, and a correction holding one
// prices the same way, so the figures Ovation records for an invoice and the figures
// on a corrected copy come from one path (ovation#46). `InvoiceChargesSchemaTests`
// reads the schema and fails while a stored attribute of an invoice, a line or a
// shoot is neither carried here nor named as money or identity, so a new field
// cannot be left out of this list silently.
//
// THE REFERRAL CREDIT IS CARRIED AS IT WAS APPLIED, its hours and the amount they
// came to. Spending or returning it moves the client's ledger, which only
// `InvoiceReferralCreditWriter` does, so nothing here changes it.
import Foundation

struct InvoiceCharges: Equatable, Hashable, Sendable {

    /// One shoot as it is charged: what it was, where, which day, and the times that
    /// price its line.
    struct Shoot: Equatable, Hashable, Sendable {
        /// The stored shoot's identity, so a writer can address it and a write back
        /// lands on the row it came from.
        let id: UUID
        var name: String
        var when: ShootWhen?
        var venue: String?
        /// The booking the shoot came from, carried with it so a copy of the shoot
        /// still answers the booking queue and the booking is not drafted twice.
        var bookingKey: String?
        var shotFrom: ClockTime?
        var shotUntil: ClockTime?

        var billedHours: Hours? { ShootDuration.billedHours(from: shotFrom, until: shotUntil) }
    }

    /// One line as it is charged.
    struct Line: Equatable, Hashable, Sendable {
        /// The stored line's identity, for the same reason as a shoot's.
        let id: UUID
        var summary: String
        /// The line's own hours, read only where no shoot's times price it.
        var hours: Hours?
        /// The rate on an hourly line and the whole charge on a flat one.
        var unitAmount: Money
        var serviceTypeID: UUID?
        /// The shoot in `shoots` whose times price this line, where there is one.
        var shootID: UUID?

        /// THE ONE RULE FOR WHAT A LINE COMES TO, which `LineItem.amount` reads too:
        /// hours times the unit amount where there are hours, the unit amount alone
        /// where there are none.
        static func amount(billedHours: Hours?, unitAmount: Money) -> Money {
            guard let billedHours else { return unitAmount }
            return Money.charge(for: billedHours, at: unitAmount)
        }
    }

    var kind: InvoiceKind
    var invoiceDate: BusinessDate?
    var dueDate: BusinessDate?
    var hourlyRate: Money
    var taxRate: TaxRate
    /// The status the tax is charged under: the one an invoice went out under once it
    /// has, its client's until then, and nil only where there is no client.
    var taxStatus: TaxStatus?
    var discount: Discount?
    var referralCredit: ReferralCredit?
    /// In the order they print.
    var shoots: [Shoot]
    /// In the order they print.
    var lines: [Line]

    func shoot(of line: Line) -> Shoot? {
        guard let shootID = line.shootID else { return nil }
        return shoots.first { $0.id == shootID }
    }

    /// The hours a line charges: its shoot's times where they price it, its own
    /// hours otherwise.
    func billedHours(of line: Line) -> Hours? { shoot(of: line)?.billedHours ?? line.hours }

    func amount(of line: Line) -> Money {
        Line.amount(billedHours: billedHours(of: line), unitAmount: line.unitAmount)
    }

    var pricing: InvoicePricing {
        let charged = Money.sum(of: lines.map(amount(of:)))
        let credit = referralCredit?.amount ?? .zero
        // THE CREDIT SITS INSIDE THE SUBTOTAL and the discount applies to what is
        // left (PRD 5.4b). The tax is charged on the subtotal after the discount
        // (PRD 5.4a), and not at all for an exempt client; no client is taxed,
        // because nothing says that client is exempt.
        let subtotal = charged - credit
        let discountAmount = discount?.amount(on: subtotal) ?? .zero
        let taxable = subtotal - discountAmount
        let tax = (taxStatus?.isTaxed ?? true) ? taxRate.tax(on: taxable) : .zero
        return InvoicePricing(charged: charged, referralCredit: credit, subtotal: subtotal,
                              discount: discountAmount, taxable: taxable, tax: tax,
                              total: taxable + tax)
    }
}

/// What an invoice comes to, every figure from one `InvoiceCharges`.
struct InvoicePricing: Equatable, Hashable, Sendable {
    /// The lines added up, before the referral credit.
    let charged: Money
    let referralCredit: Money
    /// The lines less the referral credit.
    let subtotal: Money
    let discount: Money
    /// The subtotal after the discount, which the tax is charged on.
    let taxable: Money
    let tax: Money
    let total: Money
}

extension InvoiceCharges {
    /// What `invoice` charges now, read from its stored fields and children.
    init(_ invoice: Invoice) {
        kind = invoice.kind
        invoiceDate = invoice.invoiceDate
        dueDate = invoice.dueDate
        hourlyRate = invoice.hourlyRate
        taxRate = invoice.taxRate
        taxStatus = invoice.taxStatusCharged
        discount = invoice.discount
        referralCredit = invoice.referralCredit
        shoots = invoice.orderedShoots.map {
            Shoot(id: $0.id, name: $0.name, when: $0.when, venue: $0.venue,
                  bookingKey: $0.bookingKey, shotFrom: $0.shotFrom, shotUntil: $0.shotUntil)
        }
        lines = invoice.orderedLineItems.map {
            Line(id: $0.id, summary: $0.summary, hours: $0.hours, unitAmount: $0.unitAmount,
                 serviceTypeID: $0.serviceType?.id, shootID: $0.shoot?.id)
        }
    }
}

extension Invoice {
    /// What this invoice charges, as one value.
    var charges: InvoiceCharges { InvoiceCharges(self) }
}
