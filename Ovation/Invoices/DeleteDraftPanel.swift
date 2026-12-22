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
//
// A NUMBERED DRAFT NEVER SENT THAT HOLDS A DEPOSIT IS CANCELLED THROUGH THIS PANEL
// (Dan, ovation#946), asked about its money the same way, with the cancel
// question as its title and Cancel as its verb.
import SwiftUI

struct DeleteDraftPanel: View {

    let facts: DraftDeletion
    /// Why the last press deleted or canceled nothing, in the writer's own words.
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
        // OVER THE WHOLE WINDOW, as the design record draws the invoice's small
        // panels: the veil covers the rail and the title bar too, and the panel is
        // centered on the window, 64 points below its top.
        FloatingSheet(below: 0, dim: .faint, reach: .window, place: .top(64), lift: .panel,
                      outside: keepIt, escape: keepIt) {
            card
        }
        .onChange(of: form) { edited() }
        .onReceive(inspection.notice) { inspection.visit(self, $0) }
    }

    private var card: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(form.title)
                .font(.system(size: 21, design: .serif))
                .designLine(size: 21, multiple: 1.55, design: .serif)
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
                // A name too long for the row breaks onto a second line inside its
                // pill, rather than being cut short.
                .fixedSize(horizontal: false, vertical: true)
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
                    .designLine(size: 13, multiple: 1.45)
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
        // The design's 16, 18 and 14 points of padding, inside its 1 point border.
        .padding(.top, 16 + 1)
        .padding(.horizontal, 18 + 1)
        .padding(.bottom, 14 + 1)
        .frame(width: width, alignment: .leading)
        .overlay(RoundedRectangle(cornerRadius: FloatingSheet<EmptyView>.cornerRadius)
            .strokeBorder(OvationPalette.rule, lineWidth: 1))
        .accessibilityElement(children: .contain)
        .accessibilityLabel(form.title)
    }

    /// A sentence with the one thing it is about set in the ink's weight.
    private func paragraph(_ phrase: DraftDeletionForm.Phrase) -> some View {
        var strong = AttributedString(phrase.strong)
        strong.font = .system(size: 13, weight: .semibold)
        strong.foregroundColor = OvationPalette.ink
        return Text(AttributedString(phrase.before) + strong + AttributedString(phrase.after))
            .font(.system(size: 13))
            .designLine(size: 13, multiple: 1.45)
            .foregroundStyle(OvationPalette.soft)
            .fixedSize(horizontal: false, vertical: true)
    }

    /// ONE ROW WHERE IT FITS, as the design draws it: why Delete or Cancel is inert at the
    /// left, the two buttons at the right. The button names the outcome and the
    /// client, so with a long name or a long reason the row is wider than the
    /// panel, and the reason then takes a line of its own above the buttons
    /// rather than every word in the row being broken to share it.
    private var actions: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 14) {
                whyNot
                Spacer(minLength: 0)
                buttons
            }
            VStack(alignment: .leading, spacing: 8) {
                whyNot
                HStack(spacing: 14) {
                    Spacer(minLength: 0)
                    buttons
                }
            }
        }
    }

    @ViewBuilder private var whyNot: some View {
        if let why = isDeleting ? form.working : form.whyNot {
            Text(why)
                .font(.system(size: 12))
                .designLine(size: 12, multiple: 1.55)
                .foregroundStyle(OvationPalette.quiet)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    @ViewBuilder private var buttons: some View {
        Button(action: keepIt) {
            Text("Keep it")
                .designLine(size: 13.5, multiple: 1.55)
        }
        .buttonStyle(WholeTarget())
        .font(.system(size: 13.5))
        .foregroundStyle(OvationPalette.quiet)
        .fixedSize()
        Button(action: pressDelete) {
            Text(form.deleteWord)
                .designLine(size: 13.5, multiple: 1.55, weight: mayDelete ? .semibold : .regular)
                .multilineTextAlignment(.trailing)
                .fixedSize(horizontal: false, vertical: true)
        }
        // Inert, it is drawn in `faint` alone, the design's grayed word.
        .buttonStyle(WholeTarget(fadesWhenDisabled: false))
        .font(.system(size: 13.5, weight: mayDelete ? .semibold : .regular))
        .foregroundStyle(mayDelete ? OvationPalette.harm : OvationPalette.faint)
        .disabled(!mayDelete)
    }

    private var mayDelete: Bool { !isDeleting && form.handsOver != nil }

    private func pressDelete() {
        guard !isDeleting, let handover = form.handsOver else { return }
        delete(handover.money)
    }

    /// Not while a delete or cancel is being written: the draft may already be closed, and the
    /// answer to the press is what closes the panel then.
    private func keepIt() {
        guard !isDeleting else { return }
        close()
    }
}
