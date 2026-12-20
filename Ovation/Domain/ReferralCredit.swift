// ovation#126, PRD 5.8 as CORRECTED by round 6 of ovation#111. Referral credit
// spent on one invoice.
//
// IT IS NOT A LINE ITEM, and that is Dan's decision of 2026-09-07, taken having
// been shown that it contradicts the requirement and the shipped model. The
// credit sits in its own block between the lines and the subtotal.
//
// THE ARITHMETIC DID NOT CHANGE, and that is the half worth stating. The credit
// is still INSIDE the subtotal and the discount still applies to what is left,
// which is the distinction PRD 5.4b exists to protect: the two net to the same
// tax, which is exactly why they are easy to merge and must not be. What changed
// is only where the credit lives, so 5.4b's conclusion survives and its reason
// ("a referral credit is a negative LINE") does not.
//
// ONE VALUE, NOT AN AMOUNT BESIDE ITS PROVENANCE, for the reason `Discount`
// records: a call site holding the parts separately can pair them wrongly
// (L544). The initialiser is failable and is the only way in, so a credit worth
// nothing cannot be constructed at all rather than being discouraged by a
// comment (L27).
//
// EARNED IN HOURS, SPENT AS MONEY. `ReferralLedgerEntry` is denominated in hours
// because that is what is earned, one hour per hour of the referred client's
// first booking, and turning it into money there would freeze it at whatever the
// rate was on the day. Here it IS that day: the invoice has frozen its rate, so
// the credit freezes with it.
import Foundation

struct ReferralCredit: Equatable, Hashable, Codable, Sendable {

    /// What is being spent, in the unit the ledger is kept in.
    let hours: Hours

    /// What that came to at the invoice's own frozen rate. Stored rather than
    /// recomputed so a rate change can never rewrite an invoice already sent,
    /// which is the same reason the rate itself travels with the invoice.
    let amount: Money

    /// Who the credit was earned on. The id keeps the link the ledger and the
    /// export need; the NAME is frozen because it is printed on the invoice and a
    /// client renamed in 2029 must not rewrite one sent in 2026. Both are absent
    /// where the credit was recorded without one, which an import can produce.
    let earnedFromClientID: UUID?
    let earnedFromClientName: String?

    /// The largest credit that fits inside `charges` at this invoice's rate.
    ///
    /// ovation#457. The design record's own rule says a credit "may never take an
    /// invoice below nothing" (`docs/design/rules/money.js`), and Dan settled it
    /// again on 2026-09-23. This is the half of that cap the arithmetic decides;
    /// the other half, the client's balance, is a fact about the ledger and is
    /// applied by `InvoiceReferralCreditWriter`.
    ///
    /// A rate is `hourlyRate` cents per 100 hundredths, so this is
    /// `mostHundredths` at that ratio.
    static func mostThatFits(in charges: Money, at hourlyRate: Money) -> Hours {
        Hours(hundredths: mostHundredths(costing: hourlyRate.cents, per: 100, within: charges))
    }

    /// The most whole hundredths whose price, `cents` for every `per`
    /// hundredths rounded half away from zero as `Money.charge` rounds, is no
    /// more than `charges`.
    ///
    /// IT IS SOLVED RATHER THAN DIVIDED AND CORRECTED. The hours a plain division
    /// gives can round to a penny MORE than the charges, which is the one outcome
    /// this exists to prevent. The condition is `round(cents * h / per) <= charges`,
    /// and half away from zero makes that exactly
    /// `cents * h * 2 < (charges * 2 + 1) * per`, so the largest whole hundredth is
    /// the floor of `((charges * 2 + 1) * per - 1) / (cents * 2)`.
    ///
    /// NOTHING FITS IN NOTHING, and a price of nothing takes no hours to reach any
    /// amount, so both are answered with zero rather than an unbounded one.
    private static func mostHundredths(costing cents: Int64, per hundredths: Int64,
                                       within charges: Money) -> Int64 {
        guard charges > .zero, cents > 0, hundredths > 0 else { return 0 }
        return ((charges.cents * 2 + 1) * hundredths - 1) / (cents * 2)
    }

    /// Refuses a credit worth nothing or less. Zero records no decision, and a
    /// negative one is a CHARGE written the wrong way round: it would read on the
    /// invoice as a credit while increasing what is owed.
    init?(hours: Hours, at rate: Money, earnedFrom client: Client?) {
        guard hours > .zero else { return nil }
        self.hours = hours
        self.amount = Money.charge(for: hours, at: rate)
        self.earnedFromClientID = client?.id
        self.earnedFromClientName = client?.name
    }

    /// This credit where its amount fits within `charges`, otherwise cut to the
    /// most hundredths that fit at its OWN amount per hour, still naming who it
    /// was earned on, or nil where none fit. Never raises a credit.
    ///
    /// THE RATE IT WAS APPLIED AT, NOT THE INVOICE'S RATE NOW (ovation#1042). The
    /// hours were spent at the applied rate, so the hours given back must buy back
    /// exactly the dollars taken off; the draft's rate can have moved since. The
    /// cut amount is the stored amount scaled to the hours kept and rounded half
    /// away from zero. That rounds a second time, so where the stored amount was
    /// itself rounded (a rate that does not divide evenly into hundredths of an
    /// hour), it can differ by a cent from pricing the kept hours at the rate.
    func cutToFit(within charges: Money) -> ReferralCredit? {
        if amount <= charges { return self }
        let fits = Self.mostHundredths(costing: amount.cents, per: hours.hundredths, within: charges)
        guard fits > 0 else { return nil }
        return ReferralCredit(
            hours: Hours(hundredths: fits),
            amount: Money(cents: Rounding.halfAwayFromZero(amount.cents * fits, over: hours.hundredths)),
            earnedFromClientID: earnedFromClientID, earnedFromClientName: earnedFromClientName)
    }

    private init(hours: Hours, amount: Money, earnedFromClientID: UUID?, earnedFromClientName: String?) {
        self.hours = hours
        self.amount = amount
        self.earnedFromClientID = earnedFromClientID
        self.earnedFromClientName = earnedFromClientName
    }
}
