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
    let owed: Money
}

extension SentFigures {
    /// What this invoice's page says, through the invoice's own computed figures, so
    /// the two cannot disagree about a total.
    init(of invoice: Invoice) {
        self.init(total: invoice.total, tax: invoice.tax, discount: invoice.discountAmount,
                  paid: invoice.amountPaid, owed: invoice.amountOutstanding)
    }
}
