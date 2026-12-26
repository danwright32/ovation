import SwiftUI

struct NewServiceTypePanel: View {

    @Binding var name: String
    @Binding var usual: String
    let refused: String?
    let create: () -> Void
    let cancel: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("A new service type")
                .typeStacked(.panelTitle)
                .foregroundStyle(OvationPalette.ink)
                .padding(.bottom, 12)
            label("Name")
            PanelBox(text: $name, spoken: "Name")
                .padding(.bottom, 12)
            label("What it usually charges, if it has a usual amount")
            PanelBox(text: $usual, spoken: "What it usually charges", submit: create)
                .padding(.bottom, 12)
            if let refused {
                Text(refused)
                    .typeFace(.small)
                    .foregroundStyle(OvationPalette.quiet)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.bottom, 12)
            }
            HStack(spacing: 14) {
                Spacer(minLength: 0)
                PanelButton("Cancel", .quiet, press: cancel)
                PanelButton("Create", .accent, isOff: !InvoiceScreenView.canCreate(name), press: create)
            }
        }
    }

    private func label(_ words: String) -> some View {
        Text(words)
            .typeStacked(.small)
            .foregroundStyle(OvationPalette.quiet)
            .padding(.bottom, 3)
    }
}
