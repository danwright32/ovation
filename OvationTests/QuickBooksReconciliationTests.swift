import Foundation
import Testing

/// ovation#67. The invoice list and the sales lines are two reports of one set of
/// invoices, and they are reconciled by invoice number before anything is
/// believed.
///
/// MEASURED, ovation#66: the lines cover 33 invoice numbers and the list 31, and
/// no tax column exports, so tax shows only as a difference between an
/// invoice's lines and its total.
struct QuickBooksReconciliationTests {

    private typealias F = QuickBooksFixture

    private static func reconcile(invoices: [String], invoicesTotal: String,
                                  lines: [String], linesTotal: String) -> QuickBooksReconciliation {
        let list = QuickBooksExport.invoiceList(F.invoiceList(invoices, total: invoicesTotal))
        let sales = QuickBooksExport.salesLines(F.salesLines(lines, total: linesTotal))
        return QuickBooksReconciliation.reconcile(invoices: list.accepted, lines: sales.accepted)
    }

    @Test("an invoice whose lines sum to its total is agreed, carrying its lines")
    func linesThatSumAreAgreed() throws {
        let result = Self.reconcile(
            invoices: [F.invoice(number: "1001", amount: "475.00")], invoicesTotal: "$475.00",
            lines: [F.line(number: "1001", amount: "400.00"), F.line(number: "1001", amount: "75.00"),
                    F.groupTotal("--", amount: "$475.00")],
            linesTotal: "$475.00")
        #expect(result.refusals.isEmpty)
        let agreed = try #require(result.agreed.first)
        #expect(agreed.invoice.number == 1001)
        #expect(agreed.lines.map(\.row) == [6, 7])
        #expect(agreed.taxStatusBilled == .exempt)
    }

    @Test("a total above the lines by exactly the sales tax on them is agreed as taxed, the tax rounded once on the whole")
    func aGapThatIsTheTaxIsAgreed() throws {
        let lines = [F.line(number: "1001", amount: "33.33"), F.line(number: "1001", amount: "33.33"),
                     F.line(number: "1001", amount: "33.33"), F.groupTotal("--", amount: "$99.99")]
        let roundedOnce = Self.reconcile(
            invoices: [F.invoice(number: "1001", amount: "108.86")], invoicesTotal: "$108.86",
            lines: lines, linesTotal: "$99.99")
        #expect(roundedOnce.refusals.isEmpty)
        #expect(roundedOnce.agreed.map(\.taxStatusBilled) == [.notExempt])

        let roundedByLine = Self.reconcile(
            invoices: [F.invoice(number: "1001", amount: "108.87")], invoicesTotal: "$108.87",
            lines: lines, linesTotal: "$99.99")
        #expect(roundedByLine.agreed.isEmpty)
    }

    @Test("over many line totals and gaps, only no gap and exactly the sales tax are ever agreed")
    func onlyNoGapAndTheExactTaxAreAgreed() throws {
        let sample = try #require(QuickBooksExport.invoiceList(
            F.invoiceList([F.invoice(number: "1001", amount: "1.00")], total: "$1.00")).accepted.first)
        let sampleLine = try #require(QuickBooksExport.salesLines(
            F.salesLines([F.line(number: "1001", amount: "1.00"), F.groupTotal("--", amount: "$1.00")],
                         total: "$1.00")).accepted.first)
        var taxedCount = 0
        for lines in [Int64(-10_000), -57, -1, 0, 1, 5, 6, 57, 9_999, 10_000, 62_500, 1_234_567] {
            let tax = TaxRate.newYorkCity.tax(on: Money(cents: lines)).cents
            for gap in Set([-abs(tax) - 1, -abs(tax), -1, 0, 1, tax - 1, tax, tax + 1, 888]) {
                let result = QuickBooksReconciliation.reconcile(
                    invoices: [sample.with(cents: lines + gap)], lines: [sampleLine.with(cents: lines)])
                let expected: [TaxStatus?]
                if gap == 0 {
                    expected = [tax == 0 ? nil : .exempt]
                } else if gap > 0, gap == tax {
                    expected = [.notExempt]
                    taxedCount += 1
                } else {
                    expected = []
                }
                #expect(result.agreed.map(\.taxStatusBilled) == expected, "lines \(lines), gap \(gap)")
                #expect(result.refusals.map(\.reason) == (expected.isEmpty
                    ? [.linesDoNotSumToTotal(difference: Money(cents: gap))] : []), "lines \(lines), gap \(gap)")
            }
        }
        #expect(taxedCount == 6, "a sweep that never met a taxed invoice proves nothing")
    }

    @Test("lines that differ from the total by one cent either side of the tax are refused carrying the difference",
          arguments: [("108.87", "$158.87", Int64(887)), ("108.89", "$158.89", 889)])
    func aDifferenceIsNamedWithItsAmount(total: String, listTotal: String, difference: Int64) {
        let result = Self.reconcile(
            invoices: [F.invoice(number: "1001", amount: total), F.invoice(number: "1002", amount: "50.00")],
            invoicesTotal: listTotal,
            lines: [F.line(number: "1001", amount: "100.00"), F.line(number: "1002", amount: "50.00"),
                    F.groupTotal("--", amount: "$150.00")],
            linesTotal: "$150.00")
        #expect(result.agreed.map(\.invoice.number) == [1002])
        #expect(result.refusals == [
            QuickBooksReconciliation.Refusal(number: 1001, invoiceRow: 6, lineRows: [6],
                                             reason: .linesDoNotSumToTotal(difference: Money(cents: difference))),
        ])
    }

    @Test("a number in only one of the two files is refused by name, whichever file it is in")
    func aNumberInOneFileOnlyIsRefused() {
        let result = Self.reconcile(
            invoices: [F.invoice(number: "1001", amount: "100.00"), F.invoice(number: "1003", amount: "20.00")],
            invoicesTotal: "$120.00",
            lines: [F.line(number: "1001", amount: "100.00"), F.line(number: "0998", amount: "30.00"),
                    F.line(number: "0998", amount: "5.00"), F.groupTotal("--", amount: "$135.00")],
            linesTotal: "$135.00")
        #expect(result.agreed.map(\.invoice.number) == [1001])
        #expect(result.refusals == [
            QuickBooksReconciliation.Refusal(number: 998, invoiceRow: nil, lineRows: [7, 8], reason: .onlyInSalesLines),
            QuickBooksReconciliation.Refusal(number: 1003, invoiceRow: 7, lineRows: [], reason: .onlyInInvoiceList),
        ])
    }
}

private extension QuickBooksInvoiceRow {
    func with(cents: Int64) -> QuickBooksInvoiceRow {
        QuickBooksInvoiceRow(row: row, rawRowSHA256: rawRowSHA256, date: date, number: number, name: name, memo: memo,
                             dueDate: dueDate, amount: Money(cents: cents), openBalance: openBalance)
    }
}

private extension QuickBooksLineRow {
    func with(cents: Int64) -> QuickBooksLineRow {
        QuickBooksLineRow(row: row, rawRowSHA256: rawRowSHA256, date: date, number: number, clientName: clientName,
                          product: product, description: description, quantityHundredths: nil, salesPrice: nil,
                          amount: Money(cents: cents))
    }
}
