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
//
// THE CHANGES ARE PURE FUNCTIONS OF THE VALUE. Each returns a changed value or
// refuses by name, and the actor that owns the save reads the invoice's value, asks
// the function and puts the answer back with `Invoice.write(_:in:)`, so a draft and
// a correction are changed by the same rules.
import Foundation
import SwiftData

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

// MARK: the changes a draft or a correction can make

extension InvoiceCharges {

    /// THE ONE RULE FOR A DUE DATE AGAINST AN INVOICE DATE: due before the invoice
    /// was written is due before it exists, so every reminder counted from it is
    /// already late. `On receipt` is the earliest real term and it is the invoice
    /// date itself, so equal is allowed and earlier is not. `InvoiceDueDateWriter`
    /// refuses by it and moving a shoot moves the due date by it.
    static func isDue(_ due: BusinessDate?, before issued: BusinessDate?) -> Bool {
        guard let due, let issued else { return false }
        return due.dayKey < issued.dayKey
    }

    /// One line's words, hours and amount, as a person saving the line gives them.
    ///
    /// HOURS ARE THE LINE'S OWN ONLY WHERE NO SHOOT PRICES IT. A shoot's line is
    /// charged by the shoot's times, and hours stored beside them would be a figure
    /// no screen shows that the invoice falls back to once a time is cleared, so new
    /// hours on such a line are refused and its times are where they change.
    ///
    /// NO AMOUNT IS REFUSED, zero and below included, for the reasons adding a line
    /// gives: a comped line is real, and a negative one is a recorded allowance.
    func editingLine(_ id: UUID, summary: String, hours: Hours?, unitAmount: Money) throws -> InvoiceCharges {
        guard let index = lines.firstIndex(where: { $0.id == id }) else { throw InvoiceChargesRefusal.noSuchLine }
        let words = summary.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !words.isEmpty else { throw InvoiceChargesRefusal.summaryIsBlank }
        if let hours, hours <= .zero { throw InvoiceChargesRefusal.hoursNotAboveZero }
        if lines[index].shootID != nil, hours != lines[index].hours {
            throw InvoiceChargesRefusal.hoursComeFromTheShoot
        }
        var changed = self
        changed.lines[index].summary = words
        changed.lines[index].hours = hours
        changed.lines[index].unitAmount = unitAmount
        return changed
    }

    /// The invoice without one line.
    ///
    /// A SHOOT'S LINE STAYS while the shoot does: without it the shoot would print
    /// on the invoice charging nothing, which reads as a comp nobody chose.
    func removingLine(_ id: UUID) throws -> InvoiceCharges {
        guard let line = lines.first(where: { $0.id == id }) else { throw InvoiceChargesRefusal.noSuchLine }
        guard line.shootID == nil else { throw InvoiceChargesRefusal.lineChargesAShoot }
        var changed = self
        changed.lines.removeAll { $0.id == id }
        return changed
    }

    /// One shoot moved to another day, the invoice date with it.
    ///
    /// THE INVOICE IS DATED FROM ITS SHOOTS, as a draft from a booking is, so the
    /// invoice date becomes the earliest shoot's day after the move. A due date the
    /// move leaves before that day is moved by the client's terms; one still on or
    /// after it is Dan's and stays.
    ///
    /// A TIMED SHOOT KEEPS ITS CLOCK TIMES AND ITS LENGTH, shifted by whole days
    /// through the one calendar, so a move across the clock change still starts at
    /// the hour it did.
    func movingShoot(_ id: UUID, to day: BusinessDate, terms: PaymentTerm) throws -> InvoiceCharges {
        guard let index = shoots.firstIndex(where: { $0.id == id }) else { throw InvoiceChargesRefusal.noSuchShoot }
        var changed = self
        changed.shoots[index].when = try Self.when(shoots[index].when, movedTo: day)
        let days = changed.shoots.compactMap { $0.when?.day }
        changed.invoiceDate = days.min { $0.dayKey < $1.dayKey } ?? day
        if Self.isDue(changed.dueDate, before: changed.invoiceDate), let issued = changed.invoiceDate {
            changed.dueDate = terms.from(issued)
        }
        return changed
    }

    private static func when(_ when: ShootWhen?, movedTo day: BusinessDate) throws -> ShootWhen {
        guard case .timed(let startsAt, let endsAt) = when else { return .dayOnly(day) }
        guard let from = BusinessCalendar.startOfDay(forDayKey: startsAt.dayKey),
              let to = BusinessCalendar.startOfDay(forDayKey: day.dayKey)
        else { throw InvoiceChargesRefusal.dateCannotBeRead }
        let shift = to.timeIntervalSince(from)
        return .timed(startsAt: .stamping(startsAt.instant.addingTimeInterval(shift)),
                      endsAt: endsAt.addingTimeInterval(shift))
    }
}

/// Why a change to what an invoice charges was not made.
enum InvoiceChargesRefusal: Error, Equatable, CaseIterable {
    /// The line is not on this invoice.
    case noSuchLine
    /// The shoot is not on this invoice.
    case noSuchShoot
    /// The line would print with no words.
    case summaryIsBlank
    /// Hours of zero or less charge for no time.
    case hoursNotAboveZero
    /// A shoot's times decide its line's hours.
    case hoursComeFromTheShoot
    /// The shoot would stay on the invoice charging nothing.
    case lineChargesAShoot
    /// A stored day did not resolve to a calendar day, so nothing was moved.
    case dateCannotBeRead
    /// The change adds or takes away a shoot, relinks a line, changes a line's
    /// service type, or moves the referral credit or the tax status, none of which
    /// is written by putting charges back on an invoice.
    case notWrittenHere

    /// What the screen says. Each names what happened, because a control that does
    /// nothing and gives no reason leaves pressing it again as the only diagnosis.
    var sentence: String {
        switch self {
        case .noSuchLine:
            return "That line is no longer on this invoice, so nothing was changed."
        case .noSuchShoot:
            return "That shoot is no longer on this invoice, so its date was not changed."
        case .summaryIsBlank:
            return "A line needs words, or it prints with nothing to say what it charges for."
        case .hoursNotAboveZero:
            return "Hours have to be more than zero. Clear them for a flat charge."
        case .hoursComeFromTheShoot:
            return "This line's hours come from the shoot's times, so change the times instead."
        case .lineChargesAShoot:
            return "This line charges for a shoot, so it stays while the shoot is on the invoice."
        case .dateCannotBeRead:
            return "Ovation could not read the shoot's date, so it was not moved."
        case .notWrittenHere:
            return "That change is not one Ovation makes this way, so nothing was saved."
        }
    }
}

extension Invoice {

    /// Puts `charges` back on this invoice and its children, in place, for the
    /// caller to save.
    ///
    /// IN PLACE, NEVER DELETE AND RECREATE: each line and shoot keeps its row and
    /// its identity, and a line missing from `charges` is removed. A change this
    /// cannot carry is refused before anything is written, so a refusal leaves the
    /// invoice as it was.
    func write(_ charges: InvoiceCharges, in context: ModelContext) throws {
        let current = self.charges
        let shootRows = Dictionary(shoots.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let lineRows = Dictionary(lineItems.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let currentLines = Dictionary(current.lines.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        guard charges.referralCredit == current.referralCredit,
              charges.taxStatus == current.taxStatus,
              Set(charges.shoots.map(\.id)) == Set(shootRows.keys),
              charges.lines.allSatisfy({ line in
                  guard let was = currentLines[line.id] else { return false }
                  return was.shootID == line.shootID && was.serviceTypeID == line.serviceTypeID
              })
        else { throw InvoiceChargesRefusal.notWrittenHere }

        kind = charges.kind
        invoiceDate = charges.invoiceDate
        dueDate = charges.dueDate
        hourlyRate = charges.hourlyRate
        taxRate = charges.taxRate
        discount = charges.discount
        for (position, shoot) in charges.shoots.enumerated() {
            guard let row = shootRows[shoot.id] else { continue }
            row.name = shoot.name
            row.when = shoot.when
            row.venue = shoot.venue
            row.bookingKey = shoot.bookingKey
            row.shotFrom = shoot.shotFrom
            row.shotUntil = shoot.shotUntil
            row.sortIndex = position
        }
        let kept = Set(charges.lines.map(\.id))
        for (position, line) in charges.lines.enumerated() {
            guard let row = lineRows[line.id] else { continue }
            row.summary = line.summary
            row.hours = line.hours
            row.unitAmount = line.unitAmount
            row.sortIndex = position
        }
        for row in lineItems where !kept.contains(row.id) {
            lineItems.removeAll { $0.id == row.id }
            context.delete(row)
        }
    }

    /// New rows on this invoice for every shoot and line in `charges`, each line
    /// linked to the new copy of its shoot, never to the shoot it was read from:
    /// a line still pointing at another invoice's shoot would be priced by times
    /// edited there. `serviceTypes` resolves each line's service type by its id.
    func addCopies(of charges: InvoiceCharges, serviceTypes: [UUID: ServiceType]) {
        var copies: [UUID: Shoot] = [:]
        for shoot in charges.shoots {
            let copy = Shoot(name: shoot.name, when: shoot.when, venue: shoot.venue)
            copy.bookingKey = shoot.bookingKey
            copy.shotFrom = shoot.shotFrom
            copy.shotUntil = shoot.shotUntil
            add(copy)
            copies[shoot.id] = copy
        }
        for line in charges.lines {
            add(LineItem.charging(line, for: line.shootID.flatMap { copies[$0] },
                                  serviceType: line.serviceTypeID.flatMap { serviceTypes[$0] }))
        }
    }
}
