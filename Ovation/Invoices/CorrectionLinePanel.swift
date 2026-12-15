// ovation#951, PRD 11d. The panel that changes one written line of a correction:
// what it is charged as, its amount, or that it is charged at all.
//
// THE SETTLED DESIGN'S `.corrlinepanel` (`docs/design/settled/edit-and-resend.html`,
// D7): the asking panel's card, a heading naming the line, its type in the
// chooser a new line is given one with, its amount, and Remove the line on the
// left in the color of a word that takes something away.
//
// IT WRITES NOTHING ITSELF. Each word hands the screen what was asked for, and the
// screen closes it, because the correction is the corrector's to change.
import SwiftData
import SwiftUI

struct CorrectionLinePanel: View {

    /// The line as the panel opened on it.
    let line: InvoiceScreenPresenter.LineChange
    /// The types the line may be charged as.
    let types: [InvoiceScreenPresenter.ServiceChoice]
    /// Save: the type chosen, or nil to leave what it is charged as alone, and the
    /// amount typed.
    let save: (PersistentIdentifier?, Money) -> Void
    let remove: () -> Void
    let close: () -> Void

    /// The type chosen in this panel, or nil while the line keeps its own.
    @State private var chosen: InvoiceScreenPresenter.ServiceChoice?
    @State private var typedAmount: String
    @State private var listIsOpen = false
    /// ViewInspector's way into the hosted panel, so a test can type into it (L442).
    let inspection = Inspection<Self>()

    init(line: InvoiceScreenPresenter.LineChange, types: [InvoiceScreenPresenter.ServiceChoice],
         save: @escaping (PersistentIdentifier?, Money) -> Void,
         remove: @escaping () -> Void, close: @escaping () -> Void) {
        self.line = line
        self.types = types
        self.save = save
        self.remove = remove
        self.close = close
        _typedAmount = State(initialValue: line.amount)
    }

    /// The amount as typed, or nil where it cannot be read. AN AMOUNT IT CANNOT
    /// READ SAVES NOTHING, never a line worth nothing, which would be
    /// indistinguishable from a comped one (PRD 5.1b).
    private var amount: Money? { Money.read(typedAmount) }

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
            label("Amount")
            TextField("", text: $typedAmount)
                .textFieldStyle(.roundedBorder)
                .font(.system(size: 13.5, design: .monospaced))
                .frame(width: 140)
                .accessibilityLabel("Amount")
                .onSubmit(commit)
                .padding(.bottom, 16)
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
                    .fontWeight(amount == nil ? .regular : .semibold)
                    .foregroundStyle(amount == nil ? OvationPalette.faint
                                                   : AskingPanel.color(of: .accent))
                    .disabled(amount == nil)
            }
            .font(.system(size: 13.5))
        }
        .padding(.top, 16)
        .padding(.horizontal, 18)
        .padding(.bottom, 14)
        .frame(width: AskingPanel.width, alignment: .leading)
        .onReceive(inspection.notice) { inspection.visit(self, $0) }
    }

    private func label(_ words: String) -> some View {
        Text(words)
            .font(.system(size: 12))
            .foregroundStyle(OvationPalette.quiet)
            .padding(.bottom, 5)
    }

    private func commit() {
        guard let amount else { return }
        save(chosen?.id, amount)
    }
}
