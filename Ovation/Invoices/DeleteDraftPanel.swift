// ovation#96, ovation#692, PRD 1b and 14o. The panel that asks before a draft is
// deleted.
//
// A DRAFT NOBODY PAID TOWARD IS ASKED ONE THING, whether to delete it. A draft
// with money standing against it is asked what happened to that money first, and
// its Delete does nothing until that is answered, because deleting the draft
// releases the money and only Dan knows whether the client still has it coming.
//
// WHERE EVERY DOLLAR GOES IS SAID BEFORE THE PRESS, and the button names what the
// press does, so nothing about the money is learned after it is written.
//
// ITS RULES ARE `DraftDeletionForm`'s. This draws the form and hands presses to
// it, so every sentence here is one a test can read without a view.
//
// A CLICK AWAY OR ESCAPE IS Keep it, which changes nothing, so neither asks.
import SwiftUI

struct DeleteDraftPanel: View {

    let facts: DraftDeletion
    /// Why the last press deleted nothing, in the writer's own words.
    let refused: String?
    /// Whether a press is being written now, so the panel says it started and
    /// cannot be pressed twice while it is.
    let isDeleting: Bool
    let delete: (CancelledInvoiceMoney?) -> Void
    let close: () -> Void
    /// Told whenever the form changes. A refusal answers the press it came from,
    /// so once the form is edited the host clears it.
    let edited: () -> Void

    @State private var form: DraftDeletionForm
    let inspection = Inspection<Self>()

    /// The design's widths: the settled panel's, and the wider one the refund's
    /// four methods need on one row.
    private var width: CGFloat { facts.deposit == nil ? 380 : 420 }

    init(facts: DraftDeletion, starting form: DraftDeletionForm? = nil, refused: String?,
         isDeleting: Bool, delete: @escaping (CancelledInvoiceMoney?) -> Void,
         close: @escaping () -> Void, edited: @escaping () -> Void = {}) {
        self.facts = facts
        self.refused = refused
        self.isDeleting = isDeleting
        self.delete = delete
        self.close = close
        self.edited = edited
        _form = State(initialValue: form ?? DraftDeletionForm(facts))
    }

    var body: some View {
        FloatingSheet(below: 0, outside: keepIt, escape: keepIt) {
            card
        }
        .onChange(of: form) { edited() }
        .onReceive(inspection.notice) { inspection.visit(self, $0) }
    }

    private var card: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Delete this draft")
                .font(.system(size: 21, design: .serif))
                .foregroundStyle(OvationPalette.ink)
                .padding(.bottom, -2)
            paragraph(form.says)
            if let asks = form.asks {
                paragraph(asks)
                HStack(spacing: 6) {
                    ForEach(DraftDeletionForm.Answer.allCases, id: \.self) { answer in
                        ChoicePill(word: form.word(for: answer), chosen: form.answer == answer) {
                            form.answer = answer
                        }
                    }
                }
                .accessibilityElement(children: .contain)
                .accessibilityLabel("The deposit")
            }
            if form.answer == .refunded {
                PaymentFields(form: $form.refund, dateLabel: "Refunded",
                              spoken: .init(amount: "Amount refunded", date: "Refunded on",
                                            methods: "Refunded by"),
                              labelColumn: 105, submit: pressDelete)
            }
            if let outcome = form.outcome {
                Text(outcome)
                    .font(.system(size: 13))
                    .lineSpacing(3)
                    .foregroundStyle(OvationPalette.ink)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let refused {
                Text(refused)
                    .font(.system(size: 12))
                    .foregroundStyle(OvationPalette.quiet)
                    .fixedSize(horizontal: false, vertical: true)
            }
            actions
        }
        .padding(.top, 16)
        .padding(.horizontal, 18)
        .padding(.bottom, 14)
        .frame(width: width, alignment: .leading)
        .overlay(RoundedRectangle(cornerRadius: FloatingSheet<EmptyView>.cornerRadius)
            .stroke(OvationPalette.rule, lineWidth: 1))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Delete this draft")
    }

    /// A sentence with the one thing it is about set in the ink's weight.
    private func paragraph(_ phrase: DraftDeletionForm.Phrase) -> some View {
        var strong = AttributedString(phrase.strong)
        strong.font = .system(size: 13, weight: .semibold)
        strong.foregroundColor = OvationPalette.ink
        return Text(AttributedString(phrase.before) + strong + AttributedString(phrase.after))
            .font(.system(size: 13))
            .lineSpacing(3)
            .foregroundStyle(OvationPalette.soft)
            .fixedSize(horizontal: false, vertical: true)
    }

    private var actions: some View {
        HStack(spacing: 14) {
            if let why = isDeleting ? "Deleting" : form.whyNot {
                Text(why)
                    .font(.system(size: 12))
                    .foregroundStyle(OvationPalette.quiet)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
            Button("Keep it", action: keepIt)
                .buttonStyle(WholeTarget())
                .foregroundStyle(OvationPalette.quiet)
            Button(form.deleteWord, action: pressDelete)
                .buttonStyle(WholeTarget())
                .fontWeight(mayDelete ? .semibold : .regular)
                .foregroundStyle(mayDelete ? OvationPalette.harm : OvationPalette.faint)
                .disabled(!mayDelete)
        }
        .font(.system(size: 13.5))
    }

    private var mayDelete: Bool { !isDeleting && form.handsOver != nil }

    private func pressDelete() {
        guard !isDeleting, let handover = form.handsOver else { return }
        delete(handover.money)
    }

    /// Not while a delete is being written: the draft may already be gone, and the
    /// answer to the press is what closes the panel then.
    private func keepIt() {
        guard !isDeleting else { return }
        close()
    }
}
