// ovation#951 and ovation#995, PRD 11c and 11k. The panel that changes one written
// line of a correction: what it is charged as, its amount or its hours and rate, or
// that it is charged at all.
//
// THE SETTLED DESIGN'S `.corrlinepanel` (`docs/design/settled/edit-and-resend.html`,
// D7, D21 and D22): the asking panel's card, a heading naming the line, its type in
// the chooser a new line is given one with, then its amount, or for a line charged
// by its own hours its Hours and Rate side by side with the Amount they make as
// text, and Remove the line on the left in the color of a word that takes
// something away.
//
// IT WRITES NOTHING ITSELF, AND NEVER CLOSES ITSELF. Each word hands the screen what
// was asked for, and the screen closes it once the change is saved (ovation#1014). A
// change can still be refused, and that answer arrives after the press, so the
// panel stays to say it beside what was typed.
import SwiftData
import SwiftUI

struct CorrectionLinePanel: View {

    /// What Save charges the line: one amount, or hours at a rate.
    enum Priced: Equatable {
        case amount(Money)
        case hours(Hours, rate: Money)
    }

    /// The line as the panel opened on it.
    let line: InvoiceScreenPresenter.LineChange
    /// The types the line may be charged as.
    let types: [InvoiceScreenPresenter.ServiceChoice]
    /// Why the last change asked for here was not made, said rather than swallowed.
    let refused: String?
    /// Save: the type chosen, or nil to leave what it is charged as alone, and what
    /// was typed.
    let save: (PersistentIdentifier?, Priced) -> Void
    let remove: () -> Void
    let close: () -> Void
    /// Told each time what is typed or chosen changes. `refused` answers what was
    /// there when Save was pressed, so whoever holds it drops it here.
    let edited: () -> Void

    /// The type chosen in this panel, or nil while the line keeps its own.
    @State private var chosen: InvoiceScreenPresenter.ServiceChoice?
    @State private var typedAmount: String
    @State private var typedHours: String
    @State private var typedRate: String
    @State private var listIsOpen = false
    /// ViewInspector's way into the hosted panel, so a test can type into it (L442).
    let inspection = Inspection<Self>()

    init(line: InvoiceScreenPresenter.LineChange, types: [InvoiceScreenPresenter.ServiceChoice],
         refused: String? = nil,
         save: @escaping (PersistentIdentifier?, Priced) -> Void,
         remove: @escaping () -> Void, close: @escaping () -> Void,
         edited: @escaping () -> Void = {}) {
        self.line = line
        self.types = types
        self.refused = refused
        self.save = save
        self.remove = remove
        self.close = close
        self.edited = edited
        _typedAmount = State(initialValue: line.amount)
        _typedHours = State(initialValue: line.hourly?.hours ?? "")
        _typedRate = State(initialValue: line.hourly?.rate ?? "")
    }

    /// What Save would hand the screen, or nil where what is typed cannot be read.
    /// NOTHING IT CANNOT READ IS SAVED, never a line worth nothing, which would be
    /// indistinguishable from a comped one (PRD 5.1b), and never hours of zero or
    /// less, which the corrector refuses.
    private var priced: Priced? {
        guard line.hourly != nil else { return Money.read(typedAmount).map(Priced.amount) }
        guard let hundredths = Hundredths.read(typedHours), hundredths > 0,
              let rate = Money.read(typedRate) else { return nil }
        return .hours(Hours(hundredths: hundredths), rate: rate)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Change \(line.name)")
                .font(.system(size: 21, design: .serif))
                .foregroundStyle(OvationPalette.ink)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.bottom, 16)
                .accessibilityAddTraits(.isHeader)
            label("Type")
            TypeChooser(chosen: chosen?.name ?? line.name, listIsOpen: $listIsOpen,
                        types: InvoiceScreenView.typeRows(for: types),
                        choose: { row in
                            // FOUND BACK BY THE ROW'S OWN IDENTITY, and a row naming no
                            // type on offer chooses nothing rather than the nearest.
                            if let type = types.first(where: { $0.name == row.id }) { chosen = type }
                            listIsOpen = false
                        })
                .padding(.bottom, 12)
            if line.hourly != nil {
                byTheHour
            } else {
                label("Amount")
                field($typedAmount, spoken: "Amount")
                    .frame(width: 140)
                    .padding(.bottom, 16)
            }
            // The date panel's sentence for a refusal, above the words it answers.
            if let refused {
                Text(refused)
                    .font(.system(size: 12))
                    .foregroundStyle(OvationPalette.soft)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.bottom, 12)
            }
            HStack(spacing: 14) {
                Button("Remove the line", action: remove)
                    .buttonStyle(WholeTarget())
                    .fontWeight(.semibold)
                    .foregroundStyle(AskingPanel.color(of: .destructive))
                Spacer(minLength: 0)
                Button("Cancel", action: close)
                    .buttonStyle(WholeTarget())
                    .foregroundStyle(AskingPanel.color(of: .quiet))
                // INERT RATHER THAN REFUSING AFTER THE PRESS, as the new service
                // type panel's Create is.
                Button("Save", action: commit)
                    .buttonStyle(WholeTarget())
                    .fontWeight(priced == nil ? .regular : .semibold)
                    .foregroundStyle(priced == nil ? OvationPalette.faint
                                                   : AskingPanel.color(of: .accent))
                    .disabled(priced == nil)
            }
            .font(.system(size: 13.5))
        }
        .padding(.top, 16)
        .padding(.horizontal, 18)
        .padding(.bottom, 14)
        .frame(width: AskingPanel.width, alignment: .leading)
        .onChange(of: typedAmount) { _, _ in edited() }
        .onChange(of: typedHours) { _, _ in edited() }
        .onChange(of: typedRate) { _, _ in edited() }
        .onChange(of: chosen?.name) { _, _ in edited() }
        .onReceive(inspection.notice) { inspection.visit(self, $0) }
    }

    /// Hours and Rate side by side, then the Amount they make. THE AMOUNT IS TEXT,
    /// NEVER A FIELD (D21): it is worked out by the rule the line is priced by, so a
    /// typed one could disagree with the hours beside it.
    private var byTheHour: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 0) {
                    label("Hours")
                    field($typedHours, spoken: "Hours")
                }
                VStack(alignment: .leading, spacing: 0) {
                    label("Rate")
                    field($typedRate, spoken: "Rate")
                }
            }
            .padding(.bottom, 10)
            Text(workedOut)
                .font(.system(size: 13))
                .foregroundStyle(OvationPalette.soft)
                .padding(.bottom, 16)
        }
    }

    /// What the Amount line says: the figure the hours and rate make, or, where
    /// either cannot be read, what it is waiting on rather than a figure.
    private var workedOut: String {
        InvoiceScreenPresenter.LineChange.Hourly.workedOut(hours: typedHours, rate: typedRate)
            .map { "Amount \(PDFText.amount($0))" }
            ?? "Amount, once the hours are above zero and the rate is a figure"
    }

    private func field(_ text: Binding<String>, spoken: String) -> some View {
        TextField("", text: text)
            .textFieldStyle(.roundedBorder)
            .font(.system(size: 13.5, design: .monospaced))
            .accessibilityLabel(spoken)
            .onSubmit(commit)
    }

    private func label(_ words: String) -> some View {
        Text(words)
            .font(.system(size: 12))
            .foregroundStyle(OvationPalette.quiet)
            .padding(.bottom, 5)
    }

    private func commit() {
        guard let priced else { return }
        save(chosen?.id, priced)
    }
}
