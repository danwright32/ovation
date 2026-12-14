// ovation#510, PRD 51m, 48a and 48b. Recording a payment on a sent invoice.
//
// IT FLOATS, CENTRED, OVER A DIMMED WINDOW, every corner rounded, and is drawn
// here rather than presented as a system sheet, because a macOS sheet hangs from
// the title bar with its top corners flat, which is the one thing Dan's rule for
// every sheet refuses (48a, rounds 1 and 1b).
//
// THE AMOUNT, THE DATE AND THE METHOD ARE `PaymentFields`, the one drawing a
// refund's are too.
//
// A CLICK OUTSIDE OR ESCAPE CLOSES IT ONLY WHEN NOTHING WAS CHANGED, and
// otherwise asks (Dan, 2026-09-25). Cancel is a decision and closes at once.
//
// ITS RULES ARE `PaymentForm`'s. This draws the form and hands edits to it,
// because a view tree test cannot type into a field and read back what a view's
// own state made of it (L442).
import SwiftUI

struct PaymentSheet: View {

    let number: String
    let starts: InvoiceScreenPresenter.PaymentStart
    /// Why the last press was not recorded, in the recorder's own words (L109).
    let refused: String?
    /// Whether a press is being recorded now, so the sheet says it started and
    /// cannot be pressed twice while it is (L608).
    let isRecording: Bool
    let record: (PaymentEntry) -> Void
    let close: () -> Void
    /// Told whenever the form changes. A refusal answers the press it came from,
    /// so once the form is edited the host clears it and the sheet says what is
    /// true of the form now instead (L680).
    let edited: () -> Void

    @State private var form: PaymentForm
    @State private var asking = false
    /// ONE PRESS FOR THE LIFE OF THE SHEET, so a retry after a refusal or a
    /// press that arrives twice is the same payment rather than a second one.
    @State private var press = UUID()
    /// ViewInspector's way into the hosted sheet, the same hook ShellView carries,
    /// so a test can type into a field and see what the sheet did with it (L442).
    let inspection = Inspection<Self>()

    init(number: String, starts: InvoiceScreenPresenter.PaymentStart, refused: String?,
         isRecording: Bool, record: @escaping (PaymentEntry) -> Void,
         close: @escaping () -> Void, edited: @escaping () -> Void = {}) {
        self.number = number
        self.starts = starts
        self.refused = refused
        self.isRecording = isRecording
        self.record = record
        self.close = close
        self.edited = edited
        _form = State(initialValue: PaymentForm(starting: starts))
    }

    var body: some View {
        // THE SHAPE IS `FloatingSheet`'s, the one every sheet shares (ovation#547).
        FloatingSheet(below: 0, outside: closeIncidentally, escape: closeIncidentally) {
            card
        }
        .onChange(of: form) { edited() }
        .onReceive(inspection.notice) { inspection.visit(self, $0) }
    }

    private var card: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Record a payment on invoice \(number)")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(OvationPalette.ink)
            PaymentFields(form: $form, dateLabel: "Received",
                          spoken: .init(amount: "Amount", date: "Received",
                                        methods: "Paid by"),
                          submit: pressRecord)
            if asking { askBeforeClosing } else { foot }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 16)
        .frame(width: 360, alignment: .leading)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Record a payment on invoice \(number)")
    }

    private var foot: some View {
        HStack(spacing: 16) {
            if isRecording {
                Text("Recording")
                    .font(.system(size: 12))
                    .foregroundStyle(OvationPalette.quiet)
            } else if let why = refused ?? form.whyNot {
                Text(why)
                    .font(.system(size: 12))
                    .foregroundStyle(OvationPalette.quiet)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
            Button("Cancel", action: close)
                .buttonStyle(WholeTarget())
                .font(.system(size: 13))
                .foregroundStyle(OvationPalette.quiet)
            Button("Record", action: pressRecord)
                .buttonStyle(WholeTarget())
                .font(.system(size: 14.5, weight: .semibold))
                .foregroundStyle(mayRecord ? OvationPalette.accent : OvationPalette.faint)
                .disabled(!mayRecord)
        }
        .padding(.top, 4)
    }

    private var askBeforeClosing: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Close without recording this payment?")
                .font(.system(size: 13))
                .foregroundStyle(OvationPalette.ink)
            HStack(spacing: 16) {
                Spacer(minLength: 0)
                Button("Keep editing") { asking = false }
                    .buttonStyle(WholeTarget())
                    .font(.system(size: 13))
                    .foregroundStyle(OvationPalette.quiet)
                Button("Close", action: close)
                    .buttonStyle(WholeTarget())
                    .font(.system(size: 14.5, weight: .semibold))
                    .foregroundStyle(OvationPalette.accent)
            }
        }
        .padding(.top, 4)
    }

    private var mayRecord: Bool { !isRecording && form.whyNot == nil }

    /// Not while asking whether to close: an Enter then is not a decision to record.
    private func pressRecord() {
        guard !asking, mayRecord, let entry = form.entry(press: press) else { return }
        record(entry)
    }

    private func closeIncidentally() {
        guard !isRecording else { return }
        if form.changed { asking = true } else { close() }
    }
}
