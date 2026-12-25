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
                .font(OvationType.row.font)
                .accessibilityLabel("Name")
            Text("What it usually charges, if it has a usual amount")
                .typeFace(.small)
                .foregroundStyle(OvationPalette.quiet)
            TextField("", text: $usual)
                .textFieldStyle(.roundedBorder)
                .font(OvationType.figureRow.font)
                .accessibilityLabel("What it usually charges")
                .onSubmit(create)
            if let refused {
                Text(refused)
                    .typeFace(.small)
                    .foregroundStyle(OvationPalette.quiet)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: 14) {
                Spacer(minLength: 0)
                PanelButton("Cancel", .quiet, press: cancel)
                PanelButton("Create", .accent, isOff: !InvoiceScreenView.canCreate(name), press: create)
            }
        }
    }
}
