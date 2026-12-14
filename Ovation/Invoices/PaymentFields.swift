// ovation#510 and ovation#96, PRD 48b and 14o. The controls money is entered with:
// an amount, a date and a method, and the pill a choice between words is drawn as.
//
// ONE DRAWING FOR A PAYMENT AND FOR A REFUND. Recording a payment and recording
// the refund of a deposit ask for the same three things, so the payment sheet and
// the Delete this draft panel both draw these, over the same `PaymentForm`, and
// neither can come to accept or draw a figure the other does not.
//
// THE AMOUNT AND THE DATE ARE ONE WIDTH, ONE HEIGHT AND RIGHT ALIGNED (48b).
import SwiftUI

/// One of a few words to choose between, drawn as a control at rest and marked
/// when it is the one chosen.
///
/// THE MARK IS SAID AS WELL AS DRAWN. A state carried only by a colour is a state
/// some readers never get (PRD 47), so the trait is what VoiceOver reads as a
/// selection and the value is what it announces, both from the one `chosen`.
struct ChoicePill: View {

    let word: String
    let chosen: Bool
    /// What a screen reader announces for the chosen and the unchosen state.
    var spoken: (chosen: String, unchosen: String) = ("chosen", "not chosen")
    let press: () -> Void

    var body: some View {
        Button(action: press) {
            // The design record's `.dpick`: 12 point words on a 1.55 line, 1 by 7
            // points of padding inside a 1 point border, in `--soft`, and in
            // `--on-ink` on the accent once chosen.
            Text(word)
                .font(.system(size: 12))
                .designLine(size: 12, multiple: 1.55)
                .foregroundStyle(chosen ? OvationPalette.onInk : OvationPalette.soft)
                .padding(.horizontal, 7 + 1)
                .padding(.vertical, 1 + 1)
                .background(
                    RoundedRectangle(cornerRadius: 5)
                        .fill(chosen ? OvationPalette.accent : OvationPalette.chrome)
                        .overlay(RoundedRectangle(cornerRadius: 5)
                            .strokeBorder(chosen ? OvationPalette.accent : OvationPalette.rule,
                                          lineWidth: 1))
                )
        }
        .buttonStyle(WholeTarget(RoundedRectangle(cornerRadius: 5)))
        .accessibilityAddTraits(chosen ? [.isButton, .isSelected] : [.isButton])
        .accessibilityValue(chosen ? spoken.chosen : spoken.unchosen)
    }
}

/// The amount, the date and the method, as a grid of three labelled rows.
struct PaymentFields: View {

    @Binding var form: PaymentForm
    /// What the date is called: a payment is Received, a refund is Refunded.
    let dateLabel: String
    /// What a screen reader calls the amount, the date and the group of methods.
    let spoken: Spoken
    /// How wide the labels' column is drawn, or nil for as wide as its longest
    /// label. A panel wider than the fields sets it, so the boxes sit where its
    /// design draws them rather than hard against the labels.
    var labelColumn: CGFloat?
    /// Return in either box.
    let submit: () -> Void

    struct Spoken {
        let amount: String
        let date: String
        let methods: String
    }

    /// One width for both boxes, the design's 108px (48b).
    private static let boxWidth: CGFloat = 108

    var body: some View {
        Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 8) {
            GridRow {
                label("Amount")
                box($form.amount, named: spoken.amount)
            }
            GridRow {
                label(dateLabel)
                box($form.received, named: spoken.date)
            }
            GridRow {
                label("By")
                HStack(spacing: 4) {
                    ForEach(PaymentMethod.recordable, id: \.self) { method in
                        ChoicePill(word: method.exportLabel, chosen: form.method == method) {
                            form.method = method
                        }
                    }
                }
                .accessibilityElement(children: .contain)
                .accessibilityLabel(spoken.methods)
            }
        }
    }

    private func label(_ words: String) -> some View {
        Text(words)
            .font(.system(size: 12))
            .foregroundStyle(OvationPalette.quiet)
            .frame(width: labelColumn, alignment: .leading)
    }

    private func box(_ text: Binding<String>, named name: String) -> some View {
        TextField("", text: text)
            .textFieldStyle(.plain)
            .font(.system(size: 13, design: .monospaced))
            .monospacedDigit()
            .multilineTextAlignment(.trailing)
            .padding(.horizontal, 6)
            .frame(width: Self.boxWidth, height: 26)
            .background(RoundedRectangle(cornerRadius: 4).fill(OvationPalette.sunk))
            .overlay(RoundedRectangle(cornerRadius: 4).stroke(OvationPalette.rule, lineWidth: 1))
            .accessibilityLabel(name)
            .onSubmit(submit)
    }
}
