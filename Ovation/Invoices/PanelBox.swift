import SwiftUI

struct PanelBox: View {
    @Binding var text: String
    let spoken: String
    var submit: () -> Void = {}

    @FocusState private var isTypedIn: Bool

    private static let corner: CGFloat = 5
    private static let ringStandsOff: CGFloat = 2

    var body: some View {
        TextField("", text: $text)
            .textFieldStyle(.plain)
            .typeFace(.row)
            .foregroundStyle(OvationPalette.ink)
            .focused($isTypedIn)
            .frame(height: OvationType.row.pitch)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(OvationPalette.sunk, in: RoundedRectangle(cornerRadius: Self.corner))
            .overlay {
                RoundedRectangle(cornerRadius: Self.corner).strokeBorder(OvationPalette.rule, lineWidth: 1)
            }
            .overlay {
                if isTypedIn {
                    RoundedRectangle(cornerRadius: Self.corner + Self.ringStandsOff)
                        .stroke(OvationPalette.accent, lineWidth: 2)
                        .padding(-Self.ringStandsOff)
                }
            }
            .contentShape(Rectangle())
            .onTapGesture { isTypedIn = true }
            .accessibilityLabel(spoken)
            .onSubmit(submit)
    }
}
