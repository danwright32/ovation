import SwiftUI

struct NewServiceTypePanel: View {

    @Binding var name: String
    @Binding var usual: String
    let refused: String?
    let create: () -> Void
    let cancel: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("A new service type")
                .typeStyle(.panelTitle)
                .foregroundStyle(OvationPalette.ink)
            Text("Name")
                .typeFace(.small)
                .foregroundStyle(OvationPalette.quiet)
            TextField("", text: $name)
                .textFieldStyle(.roundedBorder)
                .typeFace(.row)
                .frame(width: 280)
                .accessibilityLabel("Name")
            Text("What it usually charges, if it has a usual amount")
                .typeFace(.small)
                .foregroundStyle(OvationPalette.quiet)
            TextField("", text: $usual)
                .textFieldStyle(.roundedBorder)
                .typeFace(.figureRow)
                .frame(width: 280)
                .accessibilityLabel("What it usually charges")
                .onSubmit(create)
            if let refused {
                Text(refused)
                    .typeFace(.small)
                    .foregroundStyle(OvationPalette.quiet)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(width: 280, alignment: .leading)
            }
            HStack(spacing: 14) {
                Spacer(minLength: 0)
                Button("Cancel", action: cancel)
                    .buttonStyle(WholeTarget())
                    .foregroundStyle(OvationPalette.quiet)
                Button("Create", action: create)
                    .buttonStyle(WholeTarget())
                    .font(OvationType.row.strong(if: InvoiceScreenView.canCreate(name)).font)
                    .foregroundStyle(InvoiceScreenView.canCreate(name)
                                     ? OvationPalette.accent : OvationPalette.faint)
                    .disabled(!InvoiceScreenView.canCreate(name))
            }
            .typeFace(.row)
        }
        .padding(20)
        .frame(minWidth: 344, alignment: .leading)
    }
}
