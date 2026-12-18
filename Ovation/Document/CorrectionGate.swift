import Foundation

/// Whether the correction waiting on an invoice can be sent, and the one sentence
/// said when it cannot (ovation#952, PRD 11f and 11g).
///
/// EVERYTHING THE APPLY NEEDS IS ASKED HERE, BEFORE THE SEND. Once Gmail accepts a
/// correction the client holds it, so a rule that refused its apply afterwards
/// would leave the client with figures Ovation does not have. Review asks this
/// before the sheet opens and the send asks it again at the press.
///
/// WHAT IT CHARGES IS HELD TO A DRAFT'S RULES, in `ReviewGate`'s order and words:
/// the shoot's times, an empty invoice, the discount, a total below zero and the
/// footer's two settings.
enum CorrectionGate {

    /// Said when the correction's own send was begun and has not settled.
    static let sendHasBegun = "This correction may already have gone out, so it is not sent again "
        + "until that is settled. Nothing was sent."

    /// Said when Gmail accepted the correction and its charges are not on the
    /// invoice yet, which the next launch finishes.
    static let alreadyAccepted = "Gmail has already accepted this correction, so it is not sent again. "
        + "Ovation finishes recording it the next time it opens."

    /// Said when the invoice's referral credit is more than the correction charges.
    static let creditLargerThanCharges = "This correction charges less than the referral credit on "
        + "the invoice, so it cannot be sent. Change it to charge at least the credit, or discard it."

    /// Why the correction waiting on `invoice` cannot be sent, or nil when it can.
    ///
    /// - Parameters:
    ///   - now: the moment of asking, which decides the tax year and dates the
    ///     corrected page.
    ///   - serviceTypes: every service type in the store by its id, which the write
    ///     onto the invoice resolves a changed or added line's type through.
    nonisolated static func refusal(for invoice: Invoice, footer: InvoiceFooter, launch: LaunchCutoff,
                                    now: Date, serviceTypes: [UUID: ServiceType]) -> String? {
        if let notCorrected = CorrectionRefusal.refusingToOpen(invoice) { return notCorrected.sentence }
        guard let correction = invoice.correction else {
            return CorrectionRefusal.noCorrectionWaiting.sentence
        }
        switch correction.sentStatus {
        case .notSent: break
        case .attempting, .couldNotDetermine: return sendHasBegun
        case .sent: return alreadyAccepted
        }

        let charges = correction.charges
        let refusals = charges.refusals.union(footer.refusals).union(launch.refusals(for: invoice))
        let creditIsLarger = (charges.referralCredit?.amount ?? .zero) > charges.pricing.charged
        for refusal in ReviewGate.order {
            // A CREDIT LARGER THAN THE CHARGES IS SAID BY NAME, ahead of the two
            // sentences about the figures it produces, which would send Dan to a
            // discount or a negative line that is not the cause.
            if refusal == .discountExceedsSubtotal, creditIsLarger { return creditLargerThanCharges }
            if refusals.contains(refusal) { return ReviewGate.sentence(for: refusal) }
        }
        if let earlierYear = CorrectionRefusal.refusingToSend(invoice, charging: charges, now: now) {
            return earlierYear.sentence
        }
        if let unwritable = invoice.refusalToWriteCorrected(charges, serviceTypes: serviceTypes) {
            return unwritable.sentence
        }
        guard let settlement = CorrectionSettlement(of: invoice) else {
            return CorrectedWriteRefusal.notPricedYet.sentence
        }
        do {
            _ = try InvoiceDocument(correcting: invoice, settlement: settlement,
                                    correctedOn: .stamping(now), footer: footer)
        } catch let refusal as InvoiceDocument.Refusal {
            return ReviewGate.sentence(forCannotBeDrawn: refusal)
        } catch {
            // The initializer throws `Refusal` and nothing else; an unknown error is
            // refused rather than read as nothing wrong.
            return ReviewGate.sentence(forCannotBeDrawn: .unreadableDate)
        }
        return nil
    }
}
