import SwiftUI

struct InvoiceLinesHead: View {
    typealias Column = InvoiceScreenView.Column

    var body: some View {
        HStack(spacing: Column.gap) {
            Text(InvoiceScreenPresenter.columns[0]).frame(maxWidth: .infinity, alignment: .leading)
            Text(InvoiceScreenPresenter.columns[1]).frame(width: Column.hours, alignment: .trailing)
            Text(InvoiceScreenPresenter.columns[2]).frame(width: Column.rate, alignment: .trailing)
            Text(InvoiceScreenPresenter.columns[3]).frame(width: Column.amount, alignment: .trailing)
        }
        .typeFace(.label)
        .tracking(1.26)
        .textCase(.uppercase)
        .foregroundStyle(OvationPalette.faint)
        .frame(minHeight: OvationType.label.pitch, alignment: .top)
        .padding(.top, 14)
        .padding(.bottom, 8)
        .standsOnARule()
        .padding(.horizontal, Column.sideMargin)
        .accessibilityHidden(true)
    }
}

struct InvoiceLineRow: View {
    typealias Column = InvoiceScreenView.Column

    let row: InvoiceScreenPresenter.Line
    let change: ((InvoiceScreenPresenter.LineChange) -> Void)?

    private static let aboveTheLineBeneath: CGFloat = 1

    private var tall: CGFloat {
        OvationType.line.pitch
            + (row.beneath.isEmpty ? 0 : Self.aboveTheLineBeneath + OvationType.lineBeneath.pitch)
    }

    private var changes: InvoiceScreenPresenter.LineChange? { change == nil ? nil : row.changes }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: Column.gap) {
            VStack(alignment: .leading, spacing: Self.aboveTheLineBeneath) {
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Text(row.describes)
                        .typeFace(.line)
                        .foregroundStyle(OvationPalette.ink)
                        .fixedSize(horizontal: false, vertical: true)
                        .reportsNamePlace(.line)
                    if let changes, let change {
                        ActionWord(word: "Change", style: .small, press: { change(changes) },
                                   spoken: "Change \(changes.name)", treatment: .heldBack)
                            .fixedSize()
                    }
                }
                .frame(minHeight: OvationType.line.pitch, alignment: .top)
                if !row.beneath.isEmpty {
                    Text(row.beneath)
                        .typeFace(.lineBeneath)
                        .foregroundStyle(OvationPalette.quiet)
                        .lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            figure(row.hours, width: Column.hours)
            figure(row.rate, width: Column.rate)
            if row.amountIsAWord {
                Text(row.amount)
                    .typeFace(.detail)
                    .foregroundStyle(OvationPalette.quiet)
                    .fixedSize(horizontal: true, vertical: false)
                    .frame(minWidth: Column.amount, alignment: .trailing)
            } else {
                figure(row.amount, width: Column.amount)
            }
        }
        .frame(minHeight: tall, alignment: .top)
        .padding(.vertical, 8)
        .standsOnARule()
        .padding(.horizontal, Column.sideMargin)
        .accessibilityElement(children: changes == nil ? .combine : .contain)
        .accessibilityLabel(Self.spoken(row))
    }

    private func figure(_ text: String, width: CGFloat) -> some View {
        Text(text)
            .typeFace(.figureRow)
            .monospacedDigit()
            .foregroundStyle(OvationPalette.ink)
            .frame(width: width, alignment: .trailing)
    }

    static func spoken(_ row: InvoiceScreenPresenter.Line) -> String {
        var parts = [row.describes]
        if !row.beneath.isEmpty { parts.append(row.beneath) }
        if !row.hours.isEmpty { parts.append("\(row.hours) hours at \(row.rate)") }
        parts.append(row.amount)
        return parts.joined(separator: ", ")
    }
}

extension View {
    func standsOnARule(_ ink: Color = OvationPalette.ruleSoft, unless isLast: Bool = false) -> some View {
        padding(.bottom, isLast ? 0 : InvoiceScreenView.Column.rule)
            .overlay(alignment: .bottom) { if !isLast { Divider().overlay(ink) } }
    }
}
