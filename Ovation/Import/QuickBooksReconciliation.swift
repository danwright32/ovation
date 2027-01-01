// ovation#67. The invoice list and the sales lines, reconciled by invoice number.
//
// TWO REPORTS OF ONE SET OF INVOICES, and neither is believed alone. The list
// carries each invoice's total and no lines; the lines report carries lines and
// no totals. MEASURED on the custody files (ovation#66): the lines cover 33
// invoice numbers and the list 31, so a number in one and not the other is a
// refusal naming it, never an invoice made up from whichever half exists.
import Foundation

struct QuickBooksReconciliation: Equatable, Sendable {

    struct Agreed: Equatable, Sendable {
        let invoice: QuickBooksInvoiceRow
        let lines: [QuickBooksLineRow]
        let taxStatusBilled: TaxStatus?
    }

    struct Refusal: Equatable, Sendable {
        let number: Int64
        /// The invoice list row, where the number has one.
        let invoiceRow: Int?
        /// The sales lines rows carrying the number, in file order.
        let lineRows: [Int]
        let reason: Reason
    }

    enum Reason: Equatable, Sendable {
        /// Accepted lines carry the number and no accepted invoice does.
        case onlyInSalesLines
        /// An accepted invoice carries the number and no accepted line does.
        case onlyInInvoiceList
        case linesDoNotSumToTotal(difference: Money)
    }

    let agreed: [Agreed]
    let refusals: [Refusal]

    /// Over ACCEPTED rows only, and the reasons say so: a number whose lines were
    /// all refused reads as having no accepted line, which is what was measured,
    /// rather than as having none in the file (L11).
    static func reconcile(invoices: [QuickBooksInvoiceRow], lines: [QuickBooksLineRow]) -> QuickBooksReconciliation {
        let linesByNumber = Dictionary(grouping: lines, by: \.number)
        let invoiceByNumber = Dictionary(invoices.map { ($0.number, $0) }, uniquingKeysWith: { first, _ in first })

        var agreed: [Agreed] = []
        var refusals: [Refusal] = []
        for number in Set(linesByNumber.keys).union(invoiceByNumber.keys).sorted() {
            let itsLines = (linesByNumber[number] ?? []).sorted { $0.row < $1.row }
            let lineRows = itsLines.map(\.row)
            guard let invoice = invoiceByNumber[number] else {
                refusals.append(Refusal(number: number, invoiceRow: nil, lineRows: lineRows, reason: .onlyInSalesLines))
                continue
            }
            guard !itsLines.isEmpty else {
                refusals.append(Refusal(number: number, invoiceRow: invoice.row, lineRows: [],
                                        reason: .onlyInInvoiceList))
                continue
            }
            let charged = Money.sum(of: itsLines.map(\.amount))
            let difference = invoice.amount - charged
            let tax = TaxRate.newYorkCity.tax(on: charged)
            if difference == .zero {
                agreed.append(Agreed(invoice: invoice, lines: itsLines, taxStatusBilled: tax == .zero ? nil : .exempt))
            } else if difference > .zero, difference == tax {
                agreed.append(Agreed(invoice: invoice, lines: itsLines, taxStatusBilled: .notExempt))
            } else {
                refusals.append(Refusal(number: number, invoiceRow: invoice.row, lineRows: lineRows,
                                        reason: .linesDoNotSumToTotal(difference: difference)))
            }
        }
        return QuickBooksReconciliation(agreed: agreed, refusals: refusals)
    }
}
