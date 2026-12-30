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
// came to, and no change below touches it. Applying or removing one is
// `InvoiceReferralCreditWriter`'s. The one cut made here is
// `Invoice.keepReferralCreditWithinCharges`, which every save of a draft's charges
// and the apply of a correction ask, so a credit never holds more than the charges
// it sits inside.
//
// THE CHANGES ARE PURE FUNCTIONS OF THE VALUE. Each returns a changed value or
// refuses by name, and the actor that owns the save reads the invoice's value, asks
// the function and puts the answer back with `Invoice.write(_:in:on:)`, so a draft and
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

        /// What this shoot still needs before it can be priced, or nil when both
        /// times are in. The stored shoot answers through this, so a draft and a
        /// correction name a missing time by one rule.
        var timesMissing: ShootTimesMissing? {
            switch (shotFrom, shotUntil) {
            case (nil, nil): return .both
            case (.some, nil): return .end
            case (nil, .some): return .start
            case (.some, .some): return nil
            }
        }

        /// Whether the two times given span longer than a shoot can be (PRD 3b).
        var isLongerThanAShoot: Bool {
            guard let shotFrom, let shotUntil else { return false }
            if case .longerThanAShoot = ShootDuration.between(shotFrom, and: shotUntil) { return true }
            return false
        }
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

        /// A flat charge: no shoot and no hours, one amount that hours must never
        /// multiply (ovation#431). A line charged by time has hours, or a shoot
        /// whose times give them.
        var isFlat: Bool { shootID == nil && hours == nil }

        /// What one stored line charges, before its invoice's shoots price it.
        static func reading(_ row: LineItem) -> Line {
            Line(id: row.id, summary: row.summary, hours: row.hours, unitAmount: row.unitAmount,
                 serviceTypeID: row.serviceType?.id, shootID: row.shoot?.id)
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

    /// The shoots charged by their times that have no hours yet: one of a shoot's
    /// two times is missing and no line of its own gives hours.
    ///
    /// THE ONE RULE FOR WHICH SHOOTS ARE WAITING ON A TIME. `isUnpriced` and the
    /// invoice's send refusals both read it, so a surface drawing `no price` and a
    /// control saying which time is missing cannot disagree about one invoice.
    ///
    /// IT ASKS WHAT IS CHARGED, NOT WHAT THE SHOOT RECORDS. A shoot with no typed
    /// times whose line already carries hours has a price, and asking the shoot
    /// alone would refuse every imported row, since those carry hours and were
    /// never timed.
    var shootsWithNoHours: [Shoot] {
        shoots.filter { shoot in
            (shoot.shotFrom == nil || shoot.shotUntil == nil)
                && !lines.contains { $0.shootID == shoot.id && billedHours(of: $0) != nil }
        }
    }

    /// Whether a shoot here is charged by its times and has no hours yet. Its
    /// total is then not a price, so nothing paid against it settles it.
    var isUnpriced: Bool { !shootsWithNoHours.isEmpty }

    /// THE ONE RULE FOR A REFERRAL CREDIT AGAINST THE CHARGES IT SITS INSIDE
    /// (ovation#1006): the credit as it is where its amount fits within what is
    /// charged, otherwise cut to the most hours that fit at the rate the credit
    /// was applied at (`ReferralCredit.cutToFit`, ovation#1042), and nil where
    /// none do. Applying a credit caps it at the invoice's rate by the same
    /// arithmetic (`ReferralCredit.mostThatFits`); this asks again after the
    /// charges change.
    ///
    /// AN UNPRICED INVOICE KEEPS ITS CREDIT. A shoot waiting on a time charges its
    /// line's rate alone, a figure nobody priced, and cutting to it would hand
    /// back hours whenever a time is cleared to be typed again. The next write
    /// that prices the invoice asks this again.
    var referralCreditThatFits: ReferralCredit? {
        guard let credit = referralCredit, !isUnpriced else { return referralCredit }
        return credit.cutToFit(within: pricing.charged)
    }

    /// These charges with the credit `referralCreditThatFits` leaves: what an
    /// invoice holds once they are written and its credit kept within them. A
    /// correction is priced, drawn and refused as this (ovation#1019).
    var withReferralCreditThatFits: InvoiceCharges {
        var fitted = self
        fitted.referralCredit = referralCreditThatFits
        return fitted
    }

    /// Every reason WHAT IS CHARGED must not go out as it stands. An invoice's own
    /// refusals start from these, and a correction is asked the same ones of what
    /// it would charge, so a draft and a correction are held to one rule.
    var refusals: Set<InvoiceRefusal> {
        var found: Set<InvoiceRefusal> = []
        let pricing = self.pricing
        // THE DISCOUNT IS ONLY BLAMED WHERE IT IS THE CAUSE (ovation#136). Every
        // positive dollar discount is larger than a NEGATIVE subtotal, so without
        // this condition the discount refusal fires on every credit driven
        // invoice that happens to carry one, and it sends Dan to reduce a number
        // whose reduction changes nothing (L111). Where the subtotal has not gone
        // below zero on its own, an oversized discount genuinely is what takes
        // the invoice under, and it keeps its own name.
        // With no price there is no subtotal to exceed, and the refusals for
        // the missing times say what the invoice waits on.
        if case .priced(let subtotal) = pricing.subtotal, subtotal >= .zero,
           discount?.exceeds(subtotal) == true {
            found.insert(.discountExceedsSubtotal)
        }
        // ovation#458. ASKED OF THE LINES AND NEVER OF THE TOTAL, because PRD
        // 5.1b protects a zero total and a comped invoice is exactly that: a
        // line priced at zero. What cannot be sent is a document with nothing
        // on it, which came to zero, rendered cleanly and passed every other
        // refusal.
        if lines.isEmpty { found.insert(.nothingIsBeingCharged) }
        // PRD 5.4c. Below zero, never at it: a zero total is the comped invoice
        // PRD 5.1b says no guard may refuse.
        // An invoice with no price is not known to be below zero; the refusals
        // for its missing times below say what it waits on.
        if case .priced(let total) = pricing.total, total < .zero { found.insert(.totalBelowZero) }
        // PRD 3b. ASKED OF EVERY SHOOT, because PRD 5.1a puts more than one on
        // an invoice and a rule reading only the first would pass an invoice
        // whose second shoot is the mistyped one.
        if shoots.contains(where: \.isLongerThanAShoot) {
            found.insert(.durationLongerThanAShoot)
        }
        // PRD 3c. EVERY SHOOT WITH NO HOURS IS ASKED, and each names what IT is
        // waiting on, so an invoice covering two shoots can be waiting on two
        // different things at once. ReviewGate's order decides which one a
        // control says.
        for shoot in shootsWithNoHours {
            switch shoot.timesMissing {
            case .both: found.insert(.shootTimesNotGiven)
            case .end: found.insert(.shootEndTimeNotGiven)
            case .start: found.insert(.shootStartTimeNotGiven)
            case nil: break
            }
        }
        return found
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
        return InvoicePricing(charged: charged, referralCredit: credit,
                              prices: isUnpriced ? nil : InvoicePrices(
                                subtotal: subtotal, discount: discountAmount,
                                taxable: taxable, tax: tax, total: taxable + tax))
    }
}

/// What an invoice comes to, or that it has no price yet (ovation#924).
///
/// NOT A NUMBER WHILE A SHOOT WAITS ON ITS TIMES. Such a draft's photography line
/// carries the hourly rate and no hours, and arithmetic over it comes to the rate
/// plus tax, a figure nobody priced. Zero is no answer either, because a comped
/// invoice really does come to zero. So a reader gets no `Money` until it has said
/// what it does with an invoice that has no price, and that is the compiler's to
/// enforce: there is no property here handing back a number by default.
enum InvoiceAmount: Equatable, Hashable, Sendable {
    case priced(Money)
    /// `InvoiceCharges.isUnpriced`: a shoot charged by its times has none yet.
    case notPricedYet

    /// This amount less `paid`, and still no price where there is none.
    func less(_ paid: Money) -> InvoiceAmount {
        switch self {
        case .priced(let amount): return .priced(amount - paid)
        case .notPricedYet: return .notPricedYet
        }
    }

    /// This amount, never below $0.00, and still no price where there is none.
    var neverBelowZero: InvoiceAmount {
        switch self {
        case .priced(let amount): return .priced(max(amount, .zero))
        case .notPricedYet: return .notPricedYet
        }
    }
}

/// What an invoice comes to, every figure from one `InvoiceCharges`.
///
/// The figures built on the lines' sum are no price while the total is none, for
/// the same reason: each carries the rate of a line with no hours.
struct InvoicePricing: Equatable, Hashable, Sendable {
    /// The lines added up, before the referral credit.
    let charged: Money
    let referralCredit: Money
    /// Every figure of the price, or nil when the invoice has none yet.
    let prices: InvoicePrices?

    /// The lines less the referral credit.
    var subtotal: InvoiceAmount { amount(\.subtotal) }
    var discount: InvoiceAmount { amount(\.discount) }
    /// The subtotal after the discount, which the tax is charged on.
    var taxable: InvoiceAmount { amount(\.taxable) }
    var tax: InvoiceAmount { amount(\.tax) }
    var total: InvoiceAmount { amount(\.total) }

    private func amount(_ figure: KeyPath<InvoicePrices, Money>) -> InvoiceAmount {
        prices.map { .priced($0[keyPath: figure]) } ?? .notPricedYet
    }
}

/// The figures of a priced invoice, all at once, for a reader that needs several
/// and has already said what it does when there is no price.
struct InvoicePrices: Equatable, Hashable, Sendable {
    let subtotal: Money
    let discount: Money
    let taxable: Money
    let tax: Money
    let total: Money
}

extension InvoiceCharges {
    /// What `invoice` charges now, read from its stored fields and children.
    init(_ invoice: Invoice) {
        kind = invoice.kindCharged
        invoiceDate = invoice.invoiceDate
        dueDate = invoice.dueDate
        hourlyRate = invoice.hourlyRate
        taxRate = invoice.taxRate
        taxStatus = invoice.taxStatusCharged
        discount = invoice.discount
        referralCredit = invoice.referralCredit
        shoots = invoice.orderedShoots.map(\.asCharged)
        lines = invoice.orderedLineItems.map(Line.reading)
    }
}

extension Shoot {
    /// This stored shoot as it is charged.
    var asCharged: InvoiceCharges.Shoot {
        InvoiceCharges.Shoot(id: id, name: name, when: when, venue: venue,
                             bookingKey: bookingKey, shotFrom: shotFrom, shotUntil: shotUntil)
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
    /// date itself, so equal is allowed and earlier is not.
    static func isDue(_ due: BusinessDate?, before issued: BusinessDate?) -> Bool {
        guard let due, let issued else { return false }
        return due.dayKey < issued.dayKey
    }

    /// One line's words, hours and amount, as a person saving the line gives them.
    ///
    /// HOURS ARE THE LINE'S OWN ONLY WHERE NO SHOOT PRICES IT. A shoot's line is
    /// charged by the shoot's times, and hours stored beside them would be a figure
    /// no screen shows that the invoice falls back to once a time is cleared, so new
    /// hours on such a line are refused and its times are where they change. The
    /// hours a form shows for it are the times', so handing those back, or none,
    /// leaves the stored hours as they were.
    ///
    /// A FLAT CHARGE TAKES NO HOURS, and a line charged by its own hours keeps
    /// some: either change would turn one kind of line into the other, and a flat
    /// amount given hours is multiplied by them (ovation#431).
    ///
    /// NO AMOUNT IS REFUSED, zero and below included, for the reasons adding a line
    /// gives: a comped line is real, and a negative one is a recorded allowance.
    func editingLine(_ id: UUID, summary: String, hours: Hours?, unitAmount: Money) throws -> InvoiceCharges {
        guard let index = lines.firstIndex(where: { $0.id == id }) else { throw InvoiceChargesRefusal.noSuchLine }
        let line = lines[index]
        let words = summary.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !words.isEmpty else { throw InvoiceChargesRefusal.summaryIsBlank }
        if let hours, hours <= .zero { throw InvoiceChargesRefusal.hoursNotAboveZero }
        var kept = hours
        if line.shootID != nil {
            guard hours == nil || hours == line.hours || hours == billedHours(of: line)
            else { throw InvoiceChargesRefusal.hoursComeFromTheShoot }
            kept = line.hours
        } else if line.isFlat {
            guard hours == nil else { throw InvoiceChargesRefusal.flatChargeTakesNoHours }
        } else {
            guard hours != nil else { throw InvoiceChargesRefusal.hoursCannotBeCleared }
        }
        var changed = self
        changed.lines[index].summary = words
        changed.lines[index].hours = kept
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

    /// The invoice without one shoot, and without the lines that charge for it, so
    /// the price follows the shoots left.
    ///
    /// THE LAST SHOOT STAYS. An invoice whose only shoot did not happen is
    /// canceled, or deleted while it is a draft, and taking the shoot off would
    /// leave an invoice for nothing.
    ///
    /// THE DATES STAY AS THEY ARE, the invoice date and the due date both: a shoot
    /// that did not happen does not change when the invoice was issued.
    ///
    /// A correction's Remove offers it (ovation#992), and a draft's (ovation#1053),
    /// where `Invoice.write` refuses it for a shoot that came from a booking.
    func removingShoot(_ id: UUID) throws -> InvoiceCharges {
        guard shoots.contains(where: { $0.id == id }) else { throw InvoiceChargesRefusal.noSuchShootToRemove }
        guard shoots.count > 1 else { throw InvoiceChargesRefusal.onlyShoot }
        var changed = self
        changed.shoots.removeAll { $0.id == id }
        changed.lines.removeAll { $0.shootID == id }
        return changed
    }

    /// One shoot moved to another day, the invoice date with it.
    ///
    /// THE INVOICE IS DATED FROM ITS SHOOTS, as a draft from a booking is, so the
    /// invoice date becomes the earliest shoot's day after the move. A redraft,
    /// dated the day it was made, is dated by its shoot once the shoot moves too.
    ///
    /// THE PRINTED TERMS ARE THE DAYS BETWEEN THE TWO DATES, so the due date moves
    /// by the days the invoice date moves and "within N days" reads the same after.
    /// Where those days cannot be counted, or the due date is already before the
    /// invoice date so there are no terms to keep, the move is refused rather than
    /// leaving the due date behind or clearing it, either of which changes the
    /// terms printed. No due date stays no due date.
    ///
    /// A TIMED SHOOT KEEPS ITS CLOCK TIMES AND ITS LENGTH, shifted by whole days
    /// through the one calendar, so a move across the clock change still starts at
    /// the hour it did.
    func movingShoot(_ id: UUID, to day: BusinessDate) throws -> InvoiceCharges {
        guard let index = shoots.firstIndex(where: { $0.id == id }) else { throw InvoiceChargesRefusal.noSuchShoot }
        var changed = self
        changed.shoots[index].when = try Self.when(shoots[index].when, movedTo: day)
        let days = changed.shoots.compactMap { $0.when?.day }
        let issued = days.min { $0.dayKey < $1.dayKey } ?? day
        changed.invoiceDate = issued
        if let due = dueDate {
            guard let wasIssued = invoiceDate,
                  let terms = Self.termDays(from: wasIssued, to: due), terms >= 0,
                  let moved = BusinessCalendar.day(terms, after: issued)
            else { throw InvoiceChargesRefusal.dueDateCannotBeWorkedOut }
            changed.dueDate = moved
        }
        return changed
    }

    func addingLine(_ id: UUID, summary: String, hours: Hours? = nil, unitAmount: Money,
                    serviceTypeID: UUID?) throws -> InvoiceCharges {
        let words = summary.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !words.isEmpty else { throw InvoiceChargesRefusal.summaryIsBlank }
        guard !lines.contains(where: { $0.id == id }) else { throw InvoiceChargesRefusal.namesARowTwice }
        var changed = self
        changed.lines.append(Line(id: id, summary: words, hours: hours, unitAmount: unitAmount,
                                  serviceTypeID: serviceTypeID, shootID: nil))
        return changed
    }

    func withTheKindWorkedOut(since before: InvoiceCharges, roles: [UUID: ServiceRole]) -> InvoiceCharges {
        guard kind.wasRecorded else { return self }
        let now = workedOutKind(roles: roles)
        guard now.wasRecorded, now != before.workedOutKind(roles: roles) else { return self }
        var changed = self
        changed.kind = now
        return changed
    }

    private func workedOutKind(roles: [UUID: ServiceRole]) -> InvoiceKind {
        InvoiceKind.workedOut(
            from: lines.map {
                InvoiceKind.ChargedAs(role: $0.serviceTypeID.flatMap { roles[$0] },
                                      isByTheHour: billedHours(of: $0) != nil)
            },
            forAShoot: !shoots.isEmpty)
    }

    /// One line charged as another service type, at another amount, in the place
    /// and under the id it had. Its hours are left as they are, so the rules for
    /// what a line's hours may become are `editingLine`'s and are not met here.
    func chargingLine(_ id: UUID, as summary: String, serviceTypeID: UUID?,
                      unitAmount: Money) throws -> InvoiceCharges {
        guard let index = lines.firstIndex(where: { $0.id == id }) else { throw InvoiceChargesRefusal.noSuchLine }
        var changed = try editingLine(id, summary: summary, hours: lines[index].hours, unitAmount: unitAmount)
        changed.lines[index].serviceTypeID = serviceTypeID
        return changed
    }

    /// When one shoot started, or no start at all. The line it prices follows,
    /// since a shoot's line is charged by the shoot's times.
    func settingStart(_ time: ClockTime?, ofShoot id: UUID) throws -> InvoiceCharges {
        guard let index = shoots.firstIndex(where: { $0.id == id }) else { throw ShootTimesRefusal.noSuchShoot }
        var changed = self
        changed.shoots[index].shotFrom = time
        return changed
    }

    /// When one shoot ended, or no end at all.
    func settingEnd(_ time: ClockTime?, ofShoot id: UUID) throws -> InvoiceCharges {
        guard let index = shoots.firstIndex(where: { $0.id == id }) else { throw ShootTimesRefusal.noSuchShoot }
        var changed = self
        changed.shoots[index].shotUntil = time
        return changed
    }

    /// The invoice falling due on another day, by the one rule for a due date
    /// against an invoice date.
    func dueOn(_ day: BusinessDate) throws -> InvoiceCharges {
        if Self.isDue(day, before: invoiceDate) { throw InvoiceDueDateRefusal.beforeTheInvoiceDate }
        var changed = self
        changed.dueDate = day
        return changed
    }

    /// THE PAYMENT TERMS AS PRINTED: calendar days from the invoice date to the due
    /// date, counted through the one calendar so a clock change cannot shorten
    /// them, or nil where either stored key is not a calendar day. Signed, because a
    /// due date before the invoice date is a fault to refuse, and a count clamped
    /// at zero would read it as on receipt.
    static func termDays(from issued: BusinessDate, to due: BusinessDate) -> Int? {
        guard let start = BusinessCalendar.startOfDay(forDayKey: issued.dayKey),
              let end = BusinessCalendar.startOfDay(forDayKey: due.dayKey)
        else { return nil }
        return BusinessCalendar.dayNumber(for: end) - BusinessCalendar.dayNumber(for: start)
    }

    private static func when(_ when: ShootWhen?, movedTo day: BusinessDate) throws -> ShootWhen {
        guard case .timed(let startsAt, let endsAt) = when else { return .dayOnly(day) }
        guard let from = BusinessCalendar.startOfDay(forDayKey: startsAt.dayKey),
              let to = BusinessCalendar.startOfDay(forDayKey: day.dayKey)
        else { throw InvoiceChargesRefusal.dateCannotBeRead }
        let days = BusinessCalendar.dayNumber(for: to) - BusinessCalendar.dayNumber(for: from)
        guard let newStart = BusinessCalendar.instant(startsAt.instant, movedBy: days)
        else { throw InvoiceChargesRefusal.dateCannotBeRead }
        return .timed(startsAt: .stamping(newStart),
                      endsAt: newStart.addingTimeInterval(endsAt.timeIntervalSince(startsAt.instant)))
    }
}

/// Why a change to what an invoice charges was not made.
enum InvoiceChargesRefusal: Error, Equatable, CaseIterable {
    /// The line is not on this invoice.
    case noSuchLine
    /// The shoot is not on this invoice.
    case noSuchShoot
    /// The shoot to take off is not on this invoice.
    case noSuchShootToRemove
    /// The invoice's only shoot would be taken off.
    case onlyShoot
    /// A shoot that came from a booking would come off a draft with its booking
    /// undecided.
    case shootCameFromABooking
    /// The line would print with no words.
    case summaryIsBlank
    /// Hours of zero or less charge for no time.
    case hoursNotAboveZero
    case hoursLongerThanAShoot
    case photographyTakesHours
    case rateBelowZero
    /// A shoot's times decide its line's hours.
    case hoursComeFromTheShoot
    /// A flat charge given hours would be multiplied by them.
    case flatChargeTakesNoHours
    /// A line charged by its own hours would become a flat charge at its rate.
    case hoursCannotBeCleared
    /// The shoot would stay on the invoice charging nothing.
    case lineChargesAShoot
    /// A stored day did not resolve to a calendar day, so nothing was moved.
    case dateCannotBeRead
    /// The days between the invoice date and the due date could not be counted, or
    /// the due date is before the invoice date, so there are no printed terms for
    /// a moved shoot to keep.
    case dueDateCannotBeWorkedOut
    /// The value names one line or one shoot twice.
    case namesARowTwice
    /// The change adds a shoot or a line, relinks a line, gives a line a service
    /// type the caller did not supply, or moves the referral credit or the tax
    /// status, none of which is written by putting charges back on an invoice.
    case notWrittenHere

    /// What the screen says. Each names what happened, because a control that does
    /// nothing and gives no reason leaves pressing it again as the only diagnosis.
    var sentence: String {
        switch self {
        case .noSuchLine:
            return "That line is no longer on this invoice, so nothing was changed."
        case .noSuchShoot:
            return "That shoot is no longer on this invoice, so its date was not changed."
        case .noSuchShootToRemove:
            return "That shoot is no longer on this invoice, so nothing was removed."
        case .onlyShoot:
            return "This is the invoice's only shoot, so it stays. If the shoot did not happen, discard the correction and cancel the invoice."
        case .shootCameFromABooking:
            return "That shoot came from a booking, so it comes off only once you say what happens to its booking. Nothing was removed."
        case .summaryIsBlank:
            return "A line needs words, or it prints with nothing to say what it charges for."
        case .hoursNotAboveZero:
            return "Hours have to be more than zero. Clear them for a flat charge."
        case .hoursLongerThanAShoot:
            return "A shoot runs no longer than \(PDFText.hoursSaid(ShootDuration.cap)) hours, so nothing was added."
        case .photographyTakesHours:
            return "Photography is charged by the hour, so it needs hours and a rate."
        case .rateBelowZero:
            return "A rate cannot be below zero, so nothing was added."
        case .hoursComeFromTheShoot:
            return "This line's hours are worked out from the shoot's start and end times, so they change when those times do."
        case .flatChargeTakesNoHours:
            return "This is a flat charge, so it takes no hours. Hours would multiply the amount."
        case .hoursCannotBeCleared:
            return "This line is charged by its hours, so it needs some. Clearing them would charge the hourly rate once."
        case .lineChargesAShoot:
            return "This line charges for a shoot, so it stays while the shoot is on the invoice."
        case .dateCannotBeRead:
            return "Ovation could not read the shoot's date, so it was not moved."
        case .dueDateCannotBeWorkedOut:
            return "Ovation could not work out the payment terms from this invoice's dates, so the shoot was not moved. Check the due date first."
        case .namesARowTwice:
            return "That change lists the same line or shoot twice, so nothing was saved."
        case .notWrittenHere:
            return "That change is not one Ovation makes this way, so nothing was saved."
        }
    }

    /// What a draft's screen says. A draft has no correction to discard and is
    /// deleted rather than canceled, so its only shoot names that step instead.
    var draftSentence: String {
        guard self == .onlyShoot else { return sentence }
        return "This is the draft's only shoot, so it stays. If the shoot did not happen, delete the draft."
    }
}

extension Invoice {

    func refuseUnlessUnsent(sent: any Error, unsettled: any Error, readOn today: BusinessDate,
                            foundNotRecorded: SendFound,
                            isolation: isolated (any Actor)? = #isolation) async throws {
        try refuseOnceASendBegan(sent: sent, unsettled: unsettled)
        try await refuseWhileGmailShowsItWent(foundNotRecorded, readOn: today)
    }

    private func refuseOnceASendBegan(sent: any Error, unsettled: any Error) throws {
        switch sentStatus {
        case .notSent: return
        case .sent: throw sent
        case .attempting, .couldNotDetermine: throw unsettled
        }
    }

    /// Puts `charges` back on this invoice and its children, in place, for the
    /// caller to save.
    ///
    /// IN PLACE, NEVER DELETE AND RECREATE: each line and shoot keeps its row and
    /// its identity, and a line missing from `charges` is removed. A change this
    /// cannot carry is refused before anything is written, so a refusal leaves the
    /// invoice as it was.
    ///
    /// IT REFUSES ON ITS OWN, WHOEVER CALLS IT: a sent or unsettled invoice, a due
    /// date before the invoice date, a value leaving none of the invoice's shoots
    /// and a value naming a row twice are refused here
    /// as well as by any writer that checks first, so a new caller cannot skip them.
    ///
    /// IT KEEPS THE REFERRAL CREDIT WITHIN THE NEW CHARGES, whoever calls it, by
    /// `keepReferralCreditWithinCharges`, and `day` dates any hours that gives back.
    ///
    /// A SHOOT LEFT OUT IS DELETED with its lines, unless it came from a booking:
    /// that one comes off only by `DraftChargesWriter`'s answer about its booking,
    /// so a booked shoot is never billed nowhere by a plain write. A line charged as
    /// another service type takes it from `serviceTypes`, by its id.
    func write(_ charges: InvoiceCharges, in context: ModelContext, on day: BusinessDate,
               serviceTypes: [UUID: ServiceType] = [:]) throws {
        try refuseOnceASendBegan(sent: InvoiceLineRefusal.invoiceWasSent,
                                 unsettled: InvoiceLineRefusal.sendIsUnsettled)
        if InvoiceCharges.isDue(charges.dueDate, before: charges.invoiceDate) {
            throw InvoiceDueDateRefusal.beforeTheInvoiceDate
        }
        guard Set(charges.lines.map(\.id)).count == charges.lines.count,
              Set(charges.shoots.map(\.id)).count == charges.shoots.count
        else { throw InvoiceChargesRefusal.namesARowTwice }
        let current = self.charges
        let shootRows = Dictionary(shoots.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let lineRows = Dictionary(lineItems.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let currentLines = Dictionary(current.lines.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let carried = Set(charges.shoots.map(\.id))
        guard charges.referralCredit == current.referralCredit,
              charges.taxStatus == current.taxStatus,
              carried.isSubset(of: shootRows.keys),
              charges.lines.allSatisfy({ line in
                  guard let was = currentLines[line.id] else { return false }
                  return was.shootID == line.shootID
                      && line.shootID.map(carried.contains) != false
                      && (was.serviceTypeID == line.serviceTypeID
                          || line.serviceTypeID.flatMap { serviceTypes[$0] } != nil)
              })
        else { throw InvoiceChargesRefusal.notWrittenHere }
        guard shoots.isEmpty || !carried.isEmpty else { throw InvoiceChargesRefusal.onlyShoot }
        let leaving = shoots.filter { !carried.contains($0.id) }
        guard leaving.allSatisfy({ $0.bookingKey == nil }) else { throw InvoiceChargesRefusal.shootCameFromABooking }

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
            if row.serviceType?.id != line.serviceTypeID {
                row.serviceType = line.serviceTypeID.flatMap { serviceTypes[$0] }
            }
            row.sortIndex = position
        }
        for row in lineItems where !kept.contains(row.id) {
            lineItems.removeAll { $0.id == row.id }
            context.delete(row)
        }
        for row in leaving {
            shoots.removeAll { $0.id == row.id }
            context.delete(row)
        }
        try keepReferralCreditWithinCharges(in: context, on: day)
    }

    /// Cuts this invoice's referral credit to what its charges hold now, by
    /// `InvoiceCharges.referralCreditThatFits`, and gives the hours cut back to
    /// the client's bank in `context`, so both land in the caller's one save.
    ///
    /// ovation#1006, Dan's decision of 2026-12-16: the change to the charges is
    /// kept and the excess goes back, as a canceled invoice's hours do.
    ///
    /// It gives back `referralHoursGivenBack(cuttingTo:in:)`. Asked again, it
    /// finds the credit already fits and writes nothing.
    ///
    /// The caller must hold the money write gate, as `ReferralLedger.recordReturn`
    /// says.
    func keepReferralCreditWithinCharges(in context: ModelContext, on day: BusinessDate) throws {
        guard let credit = referralCredit else { return }
        let fitting = charges.referralCreditThatFits
        guard fitting != credit else { return }

        let returning = try referralHoursGivenBack(cuttingTo: fitting, in: context)
        referralCredit = fitting
        if returning > .zero {
            try ReferralLedger.recordReturn(
                returning, onInvoice: id, on: day,
                note: "Returned: the invoice's charges no longer hold the whole credit", in: context)
        }
    }

    /// The hours cutting this invoice's referral credit to `fitting` gives back to
    /// the client's bank, read from `context` without writing.
    ///
    /// NO MORE THAN STANDS SPENT on this invoice. A credit recorded with no spend
    /// behind it, which an import can produce, is cut with nothing returned, since
    /// returning hours nobody spent would invent them.
    func referralHoursGivenBack(cuttingTo fitting: ReferralCredit?, in context: ModelContext) throws -> Hours {
        guard let credit = referralCredit else { return .zero }
        let cut = credit.hours.hundredths - (fitting?.hours.hundredths ?? 0)
        guard cut > 0 else { return .zero }
        let spent = -(try ReferralLedger.spendStanding(onInvoice: id, in: context)).hundredths
        return Hours(hundredths: max(min(cut, spent), 0))
    }

    /// New rows on this invoice for every shoot and line in `charges`, each line
    /// linked to the new copy of its shoot, never to the shoot it was read from:
    /// a line still pointing at another invoice's shoot would be priced by times
    /// edited there. `serviceTypes` resolves each line's service type by its id.
    /// Returns each copy by the id of the shoot it was read from.
    @discardableResult
    func addCopies(of charges: InvoiceCharges, serviceTypes: [UUID: ServiceType]) -> [UUID: Shoot] {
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
        return copies
    }
}
