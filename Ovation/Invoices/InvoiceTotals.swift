import SwiftUI

struct InvoiceTotals<UnderTheDiscount: View>: View {
    typealias Column = InvoiceScreenView.Column
    typealias Row = InvoiceScreenPresenter.MoneyRow

    let rows: [Row]
    let payment: InvoiceScreenView.PaymentControls?
    let heldMoney: InvoiceScreenView.HeldMoneyControls?
    @ViewBuilder let underTheDiscount: () -> UnderTheDiscount

    private static var betweenTheTwoFaces: CGFloat { 1 }

    var body: some View {
        VStack(alignment: .trailing, spacing: 6) {
            ForEach(rows, id: \.id) { row in
                if row.isSentence {
                    sentence(row.label)
                } else if let offer = row.offersHeld {
                    heldOffer(row, offer)
                } else {
                    figures(row)
                    if row.isDiscount { underTheDiscount() }
                }
            }
            if let refused = heldMoney?.refused { sentence(refused) }
        }
        .frame(maxWidth: .infinity, alignment: .trailing)
        .padding(.horizontal, Column.sideMargin)
        .padding(.top, 14)
        .padding(.bottom, 6)
    }

    private func figures(_ row: Row) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: Column.gap) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(row.label)
                    .typeFace(row.isTotal ? .rowStrong : row.isQuiet ? .detail : .row)
                    .foregroundStyle(row.isTotal ? OvationPalette.ink : row.isQuiet ? OvationPalette.quiet : OvationPalette.soft)
                if let check = row.clears, let payment {
                    ActionWord(word: "Mark cleared", style: .detail,
                               press: { payment.markCleared(check) }, notYet: nil)
                }
                if let invoice = row.takesOffHeld, let heldMoney {
                    ActionWord(word: "Remove", style: .detail,
                               press: { heldMoney.remove(invoice) }, notYet: nil)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Text(row.value)
                .typeFace(row.isTotal ? .figureTotal : .figureRow)
                .monospacedDigit()
                .foregroundStyle(row.takesOffHeld == nil ? OvationPalette.ink : OvationPalette.soft)
                .frame(width: Column.amount, alignment: .trailing)
        }
        .frame(minHeight: (row.isTotal ? OvationType.figureTotal : .figureRow).pitch + Self.betweenTheTwoFaces, alignment: .top)
        .padding(.top, row.standsUnderARule ? 8 + Column.rule : 0)
        .overlay(alignment: .top) {
            if row.standsUnderARule { Divider().overlay(OvationPalette.rule) }
        }
        .frame(width: Column.totals)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(row.label), \(row.value)")
    }

    private func sentence(_ words: String) -> some View {
        Text(words)
            .typeFace(.small)
            .foregroundStyle(OvationPalette.quiet)
            .frame(width: Column.totals, alignment: .leading)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.top, 2)
    }

    private func heldOffer(_ row: Row, _ offer: InvoiceScreenPresenter.HeldOffer) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(row.label)
                    .typeFace(.body)
                    .foregroundStyle(OvationPalette.soft)
                Text(row.value)
                    .typeFace(.figure)
                    .monospacedDigit()
                    .foregroundStyle(OvationPalette.ink)
            }
            Spacer(minLength: 0)
            if let heldMoney {
                Button { heldMoney.apply(offer.invoice) } label: {
                    Text(offer.word)
                        .typeFace(.action)
                        .foregroundStyle(OvationPalette.accent)
                        .padding(.horizontal, 11)
                        .padding(.vertical, 3)
                        .background(
                            RoundedRectangle(cornerRadius: 4)
                                .fill(OvationPalette.background)
                                .overlay(RoundedRectangle(cornerRadius: 4)
                                    .stroke(OvationPalette.accent, lineWidth: 1))
                        )
                }
                .buttonStyle(WholeTarget(RoundedRectangle(cornerRadius: 4)))
            }
        }
        .frame(width: Column.totals)
        .padding(.top, 9)
        .padding(.bottom, 2)
        .accessibilityElement(children: .contain)
    }
}
