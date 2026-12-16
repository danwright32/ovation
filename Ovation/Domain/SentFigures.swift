// ovation#949. The figures a sent page said, kept on its `SentMessage` beside the
// PDF, so a later correction cannot change what the client was told.
//
// READ FROM THE DOCUMENT THE PAGE WAS DRAWN FROM, at the moment it was drawn, never
// recomputed from the invoice afterwards: by the time Gmail answers, a payment may
// have been recorded that the page does not show.
import Foundation

struct SentFigures: Equatable, Hashable, Codable, Sendable {
    let total: Money
    let tax: Money
    let discount: Money
    /// Money applied to the invoice when the page was drawn: payments and held money.
    let paid: Money
    /// What the page said was still owed, which it never prints below nothing.
    let owed: Money
    /// The tax status the page was charged under, nil where it had no client.
    ///
    /// KEPT BESIDE THE TAX because an exempt client and a zero taxable amount both
    /// charge none, and the page tells them apart only by the word beside it.
    let chargedUnder: TaxStatus?
    /// The rate the page printed, so a later rate change cannot rewrite what was
    /// sent.
    let taxRate: TaxRate
}

extension SentFigures {
    /// What this invoice's page says, through the invoice's own computed figures and
    /// the same status reading the page labels its tax with, so the two cannot
    /// disagree about a total or a status. Nil where the invoice has no price, which
    /// no page states (ovation#924).
    init?(of invoice: Invoice) {
        guard case .priced(let total) = invoice.total,
              case .priced(let owed) = invoice.amountDue else { return nil }
        self.init(total: total, tax: invoice.tax, discount: invoice.discountAmount,
                  paid: invoice.amountPaid, owed: owed,
                  chargedUnder: invoice.taxStatusCharged, taxRate: invoice.taxRate)
    }
}
