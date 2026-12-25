// What a correction comes to against the money already on its invoice, as one
// value, and the writing of it onto the invoice (ovation#952).
//
// ONE VALUE DRIVES EVERYTHING A CORRECTION SAYS AND DOES. The corrected page, the
// email's figures, the figures kept with the message and the apply all read a
// `CorrectionSettlement`, so the client's copy and Ovation's record cannot come to
// two answers: the page is drawn from the value the apply writes.
//
// THE PAGE SHOWS THE INVOICE AS IT STANDS ONCE APPLIED. Where the corrected total
// is below what was paid, the money over it goes back to the client as held money
// in the apply, so the page counts only the money that stays and the email says
// the rest is held (Dan, 2026-12-15).
import Foundation
import SwiftData

/// Which of an invoice's standing money comes off it, and how much, when its total
/// no longer covers what is on it.
///
/// A PLAN, SEPARATE FROM ITS WRITING, so the settlement of a correction can say
/// what will stay before anything is written, and the write that follows moves
/// exactly that. Held money goes back first and then money recorded with a payment,
/// newest first within each.
struct MoneyGivenBack: Equatable, Sendable {

    /// One standing allocation, as the plan needs it.
    struct Share: Equatable, Sendable {
        let allocation: UUID
        let amount: Money
        let isHeldMoney: Bool
        let allocatedOn: BusinessDate
        /// The day its payment arrived, which dates a receipt.
        let receivedOn: BusinessDate?
    }

    /// One share cut: all of it released, and `stays` written back in its place.
    struct Cut: Equatable, Sendable {
        let allocation: UUID
        let back: Money
        let stays: Money
    }

    let cuts: [Cut]

    /// Everything the plan takes off the invoice.
    var back: Money { Money.sum(of: cuts.map(\.back)) }

    static let nothing = MoneyGivenBack(cuts: [])

    /// The plan that takes `over` off `standing`.
    ///
    /// - Parameter movingRecorded: whether money recorded with a payment may move.
    ///   Held money always may. Recorded money moves on a draft, whose total
    ///   changes as it is edited, and when a correction is applied; a sent
    ///   invoice holding more than its total for any other reason keeps it.
    static func plan(taking over: Money, from standing: [Share], movingRecorded: Bool) -> MoneyGivenBack {
        guard over > .zero else { return .nothing }
        let newestFirst: (Share, Share) -> Bool = {
            ($0.allocatedOn, $0.allocation.uuidString) > ($1.allocatedOn, $1.allocation.uuidString)
        }
        let held = standing.filter(\.isHeldMoney).sorted(by: newestFirst)
        let recorded = movingRecorded ? standing.filter { !$0.isHeldMoney }.sorted(by: newestFirst) : []
        var left = over
        var cuts: [Cut] = []
        for share in held + recorded where left > .zero {
            let back = min(share.amount, left)
            cuts.append(Cut(allocation: share.allocation, back: back, stays: share.amount - back))
            left = left - back
        }
        return MoneyGivenBack(cuts: cuts)
    }
}

extension Invoice {

    /// The money standing on this invoice that a plan may move: every allocation
    /// not released that still names its payment.
    var sharesThatCanGoBack: [MoneyGivenBack.Share] {
        allocations.filter { $0.releasedOn == nil && $0.payment != nil }.map {
            MoneyGivenBack.Share(allocation: $0.id, amount: $0.amount, isHeldMoney: $0.isHeldMoney,
                                 allocatedOn: $0.allocatedOn, receivedOn: $0.payment?.receivedOn)
        }
    }

    /// Writes a plan, for the caller to save, and answers whether it changed
    /// anything.
    ///
    /// A SHARE IS CUT BY RELEASING IT AND WRITING WHAT STILL FITS IN ITS PLACE, from
    /// the same payment, with the same source, in the same write and stamped with the
    /// same day. An allocation is released and never edited (PRD 5.14d), so the record
    /// keeps both decisions, and the shared moment is what lets the invoice history
    /// say the move once, as the amount that left, rather than recording one payment
    /// twice. The cut amount is no longer allocated, which is what makes it the
    /// client's held money (PRD 14a).
    @discardableResult
    func giveBack(_ plan: MoneyGivenBack, on day: BusinessDate, in context: ModelContext) -> Bool {
        let standing = Dictionary(allocations.filter { $0.releasedOn == nil }.map { ($0.id, $0) },
                                  uniquingKeysWith: { first, _ in first })
        var changed = false
        for cut in plan.cuts {
            guard let allocation = standing[cut.allocation] else { continue }
            allocation.releasedOn = day
            if cut.stays > .zero {
                // NIL WAS ONLY EVER WRITTEN BEFORE VERSION 5, and there it means the
                // money was recorded with its payment (`PaymentAllocation.source`).
                context.insert(PaymentAllocation(
                    payment: allocation.payment, invoice: self, amount: cut.stays, allocatedOn: day,
                    source: allocation.source ?? .recordedWithThePayment))
            }
            changed = true
        }
        return changed
    }
}

extension InvoiceCorrection {

    /// What `invoice` charges once this correction is applied to it.
    ///
    /// THE ONE RULE FOR A WAITING CORRECTION AGAINST A REFERRAL CREDIT
    /// (ovation#1019). The credit is the invoice's, since the client's ledger
    /// holds its hours spent against this invoice, so a correction never sets it
    /// and the copy a correction carries is not read here. What the correction
    /// charges is read under the credit standing on the invoice, kept within those
    /// charges by the draft's `InvoiceCharges.referralCreditThatFits`, which cuts a
    /// credit and never raises one.
    ///
    /// The screen, the send gate and the settlement, and so the page and the
    /// message, all price a waiting correction as this, and `writeCorrected`
    /// leaves the invoice charging it.
    func charges(onceAppliedTo invoice: Invoice) -> InvoiceCharges {
        invoice.charges(onceCorrectedTo: charges)
    }

    /// What the client would owe once this is sent: what it comes to less the
    /// money already on `invoice`, never below nothing. Nothing is owed on it
    /// until then. A correction waiting on a shoot's times has no price, so
    /// neither is this.
    func owed(onceAppliedTo invoice: Invoice) -> InvoiceAmount {
        charges(onceAppliedTo: invoice).pricing.total.less(invoice.amountPaid).neverBelowZero
    }
}

extension Invoice {

    /// What this invoice charges once its waiting correction is applied, or nil
    /// where none waits.
    var chargesOnceCorrected: InvoiceCharges? { correction?.charges(onceAppliedTo: self) }

    func charges(onceCorrectedTo corrected: InvoiceCharges) -> InvoiceCharges {
        var applied = corrected
        applied.referralCredit = referralCredit
        return applied.withReferralCreditThatFits
    }
}

/// What a correction comes to, against the money standing on its invoice.
struct CorrectionSettlement: Equatable, Sendable {
    /// What the invoice charges once the correction is applied:
    /// `Invoice.chargesOnceCorrected`. The approval compares the correction's own
    /// charges, which is what Dan changed.
    let charges: InvoiceCharges
    let prices: InvoicePrices
    /// The money that comes off the invoice once the correction is applied, where
    /// more is on it than the corrected total.
    let moneyBack: MoneyGivenBack
    /// The money that stays on the invoice once the correction is applied.
    let paid: Money
    /// The day the latest money that stays arrived, or nil where none stays.
    let settledOn: BusinessDate?

    /// Nil where the correction has no price yet, which no page states.
    init?(charging asked: InvoiceCharges, against standing: [MoneyGivenBack.Share]) {
        let charges = asked.withReferralCreditThatFits
        guard let prices = charges.pricing.prices else { return nil }
        self.charges = charges
        self.prices = prices
        let on = Money.sum(of: standing.map(\.amount))
        // A total below zero is refused before any send, so nothing is planned
        // against one beyond taking everything off.
        let ceiling = max(prices.total, .zero)
        moneyBack = MoneyGivenBack.plan(taking: on - ceiling, from: standing, movingRecorded: true)
        paid = on - moneyBack.back
        let cut = Dictionary(moneyBack.cuts.map { ($0.allocation, $0.stays) }, uniquingKeysWith: { first, _ in first })
        settledOn = standing
            .filter { (cut[$0.allocation] ?? $0.amount) > .zero }
            .compactMap(\.receivedOn)
            .max { $0.dayKey < $1.dayKey }
    }

    /// What `invoice`'s waiting correction comes to, or nil where it has none or
    /// the correction has no price yet.
    init?(of invoice: Invoice) {
        guard let charges = invoice.chargesOnceCorrected else { return nil }
        self.init(charging: charges, against: invoice.sharesThatCanGoBack)
    }

    /// The payments that become the client's held money once applied.
    var held: Money { moneyBack.back }

    /// What the client still owes once applied, never below nothing.
    var owed: Money { max(prices.total - paid, .zero) }

    /// `Invoice.isPaidInFull`, asked of the invoice as it stands once applied.
    var isPaidInFull: Bool {
        InvoicePaymentState.standing(paid: paid, total: .priced(prices.total)) == .paid
            && paid > .zero && prices.total >= .zero
    }

    /// The figures the corrected page says, which are the invoice's own once the
    /// correction is applied.
    var figures: SentFigures {
        SentFigures(total: prices.total, tax: prices.tax, discount: prices.discount, paid: paid, owed: owed,
                    chargedUnder: charges.taxStatus, taxRate: charges.taxRate)
    }
}

/// Why a correction's charges cannot be written onto its invoice.
enum CorrectedWriteRefusal: Error, Equatable {
    /// The value names one line or one shoot twice.
    case namesARowTwice
    /// A line is charged as a service type Ovation no longer holds.
    case serviceTypeIsGone(line: String)
    /// A line already on the invoice would be priced by another shoot, or a new
    /// line by a shoot the correction does not carry.
    case lineNamesAnotherShoot(line: String)
    /// A shoot the correction charges by its times has none yet, so it has no
    /// total to write.
    case notPricedYet

    var sentence: String {
        switch self {
        case .namesARowTwice:
            return "This correction lists the same line or shoot twice, so it cannot be sent."
        case .serviceTypeIsGone(let line):
            return "The line \(line) is charged as a type Ovation no longer has, so this correction "
                + "cannot be sent. Change the line's type first."
        case .lineNamesAnotherShoot(let line):
            return "The line \(line) is priced by a shoot this correction does not hold, so it "
                + "cannot be sent. Remove the line and add it again."
        case .notPricedYet:
            return "This correction waits on a shoot's times, so it has no price yet and cannot be sent."
        }
    }
}

extension Invoice {

    /// Why `charges` cannot be put on this sent invoice by `writeCorrected`, or nil
    /// when they can. Asked before a correction is sent, so nothing found here can
    /// first be found after the client has it.
    func refusalToWriteCorrected(_ charges: InvoiceCharges,
                                 serviceTypes: [UUID: ServiceType]) -> CorrectedWriteRefusal? {
        guard Set(charges.lines.map(\.id)).count == charges.lines.count,
              Set(charges.shoots.map(\.id)).count == charges.shoots.count
        else { return .namesARowTwice }
        let carried = Set(charges.shoots.map(\.id))
        let rows = Dictionary(lineItems.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        for line in charges.lines {
            if let row = rows[line.id] {
                // A line kept from the invoice is priced by the shoot it was sent
                // with, wherever that shoot is.
                guard row.shoot?.id == line.shootID else { return .lineNamesAnotherShoot(line: line.summary) }
                if line.serviceTypeID != row.serviceType?.id,
                   let wanted = line.serviceTypeID, serviceTypes[wanted] == nil {
                    return .serviceTypeIsGone(line: line.summary)
                }
            } else {
                if let shoot = line.shootID, !carried.contains(shoot) {
                    return .lineNamesAnotherShoot(line: line.summary)
                }
                if let wanted = line.serviceTypeID, serviceTypes[wanted] == nil {
                    return .serviceTypeIsGone(line: line.summary)
                }
            }
        }
        return nil
    }

    /// Puts a correction's charges on this sent invoice and its children, in
    /// place, for the caller to save: a row already here keeps its row, a new one
    /// is added under the id the correction gave it, and one left out is removed.
    ///
    /// THE TAX STATUS BECOMES THE CORRECTION'S, which is the one the invoice first
    /// went out under, so an invoice sent before that was recorded stops following
    /// its client from here on and its figures stay the ones on the corrected page.
    ///
    /// THE REFERRAL CREDIT IS NEVER WRITTEN FROM `charges`. The credit standing on
    /// the invoice is kept within the corrected charges by the draft's own
    /// `keepReferralCreditWithinCharges`, in the caller's one save, and `day` dates
    /// the hours that gives back (ovation#1019). That leaves the invoice charging
    /// `chargesOnceCorrected`, which the page the client was sent was drawn from.
    /// The caller must hold the money write gate.
    func writeCorrected(_ charges: InvoiceCharges, serviceTypes: [UUID: ServiceType],
                        in context: ModelContext, on day: BusinessDate) throws {
        if let refusal = refusalToWriteCorrected(charges, serviceTypes: serviceTypes) { throw refusal }

        kind = charges.kind
        invoiceDate = charges.invoiceDate
        dueDate = charges.dueDate
        hourlyRate = charges.hourlyRate
        taxRate = charges.taxRate
        discount = charges.discount
        if let status = charges.taxStatus { taxStatusWhenSent = status }

        var shootRows = Dictionary(shoots.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        for (position, shoot) in charges.shoots.enumerated() {
            let row: Shoot
            if let here = shootRows[shoot.id] {
                row = here
            } else {
                row = Shoot(name: shoot.name, when: shoot.when, venue: shoot.venue)
                row.id = shoot.id
                add(row)
                shootRows[shoot.id] = row
            }
            row.name = shoot.name
            row.when = shoot.when
            row.venue = shoot.venue
            row.bookingKey = shoot.bookingKey
            row.shotFrom = shoot.shotFrom
            row.shotUntil = shoot.shotUntil
            row.sortIndex = position
        }

        let lineRows = Dictionary(lineItems.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let kept = Set(charges.lines.map(\.id))
        for row in lineItems where !kept.contains(row.id) {
            lineItems.removeAll { $0.id == row.id }
            context.delete(row)
        }
        for (position, line) in charges.lines.enumerated() {
            if let row = lineRows[line.id] {
                row.summary = line.summary
                row.hours = line.hours
                row.unitAmount = line.unitAmount
                if row.serviceType?.id != line.serviceTypeID {
                    row.serviceType = line.serviceTypeID.flatMap { serviceTypes[$0] }
                }
                row.sortIndex = position
            } else {
                let made = LineItem.charging(line, for: line.shootID.flatMap { shootRows[$0] },
                                             serviceType: line.serviceTypeID.flatMap { serviceTypes[$0] })
                made.id = line.id
                add(made)
                made.sortIndex = position
            }
        }

        let carried = Set(charges.shoots.map(\.id))
        for row in shoots where !carried.contains(row.id) {
            shoots.removeAll { $0.id == row.id }
            context.delete(row)
        }
        try keepReferralCreditWithinCharges(in: context, on: day)
    }

    /// The day the correction this invoice now carries went out, or nil where it
    /// was never corrected. Its page says so under the title.
    var correctedOn: BusinessDate? {
        orderedSentMessages.last { $0.kind == .correction && $0.appliedAt != nil }?.sentOn
    }

    /// The message that carried the version the client holds: the latest of the
    /// send that issued the invoice and any correction applied since.
    var messageOfTheVersionHeld: SentMessage? {
        orderedSentMessages.last { $0.carriedAVersionHeld }
    }

    /// The message that carried the version `message` replaced: the latest before
    /// it of the send that issued the invoice and any correction applied. Nil where
    /// that version went out with no message Ovation recorded.
    ///
    /// BY ORDER, never by being last, so a correction read after another has
    /// replaced it finds what it replaced and not what replaced it.
    func messageHeld(before message: SentMessage) -> SentMessage? {
        let key = (message.sentAt, message.id.uuidString)
        return orderedSentMessages.last {
            $0.id != message.id && ($0.sentAt, $0.id.uuidString) < key && $0.carriedAVersionHeld
        }
    }

    /// What the client had been told before `correction` replaced it, the one
    /// reading every caller asking that goes through, or nil where `correction` is
    /// not a correction or nothing kept those figures.
    ///
    /// THREE PLACES CAN HOLD THEM, read in this order: the figures the apply kept
    /// with the correction where no earlier message held them, the page of the
    /// message that carried the version replaced, and, while the correction's
    /// charges are not on yet, the invoice itself, which is still that version and
    /// is what the apply will keep.
    func figuresHeld(before correction: SentMessage) -> SentFigures? {
        guard correction.kind == .correction else { return nil }
        if let kept = correction.replacedFigures { return kept }
        if let said = messageHeld(before: correction)?.figures { return said }
        return correction.appliedAt == nil ? SentFigures(of: self) : nil
    }

    var versionHeldSentOn: BusinessDate? {
        if let message = messageOfTheVersionHeld { return message.sentOn }
        if case .sent(_, let at) = sentStatus { return .stamping(at) }
        return nil
    }
}

/// Writing a sent correction onto its invoice.
enum CorrectionApply {

    /// Writes the correction `message` carried onto `invoice`, for the caller to
    /// save, and answers whether it wrote anything.
    ///
    /// ONCE, HOWEVER OFTEN IT IS ASKED. `message.appliedAt` is read first and set
    /// in the same save as everything else here, so the press, a launch after a
    /// crash and a second answer from Dan each find either all of it or none.
    ///
    /// THE CALLER HOLDS THE MONEY WRITE GATE; this does not take it. The money
    /// over a lower total moves here, in the save that lowers the total, and the
    /// gate is not reentrant.
    ///
    /// THE MONEY IS SETTLED AS IT STANDS NOW, not as the page said: a payment
    /// recorded since the page was drawn is counted on top of it.
    @discardableResult
    static func apply(_ message: SentMessage, to invoice: Invoice, at now: Date,
                      in context: ModelContext) throws -> Bool {
        guard message.kind == .correction, message.appliedAt == nil else { return false }
        guard let correction = invoice.correction else { throw CorrectionRefusal.noCorrectionWaiting }
        try put(correction.charges, carriedBy: message, on: invoice, at: now, in: context)
        invoice.correction = nil
        context.delete(correction)
        return true
    }

    static func put(_ charges: InvoiceCharges, carriedBy message: SentMessage, on invoice: Invoice, at now: Date,
                    in context: ModelContext) throws {
        guard let settlement = CorrectionSettlement(charging: invoice.charges(onceCorrectedTo: charges),
                                                    against: invoice.sharesThatCanGoBack) else {
            throw CorrectedWriteRefusal.notPricedYet
        }
        let types = Dictionary(try context.fetch(FetchDescriptor<ServiceType>()).map { ($0.id, $0) },
                               uniquingKeysWith: { first, _ in first })
        // WHAT THE CLIENT WAS FIRST TOLD IS KEPT where no earlier message holds it:
        // an invoice sent before figures were kept, or billed in QuickBooks. Read
        // before the charges below replace it.
        if invoice.messageHeld(before: message)?.figures == nil {
            message.replacedFigures = SentFigures(of: invoice)
        }

        try invoice.writeCorrected(charges, serviceTypes: types, in: context, on: .stamping(now))
        invoice.giveBack(settlement.moneyBack, on: .stamping(now), in: context)
        message.appliedAt = now
    }
}
