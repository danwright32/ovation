import SwiftUI

extension View {
    func designLine(_ style: OvationType) -> some View {
        line(style.size * style.lineHeight, for: style, apart: 0)
    }

    func systemLine(_ style: OvationType, apart: CGFloat = 0) -> some View {
        line(style.systemLine, for: style, apart: apart)
    }

    private func line(_ tall: CGFloat, for style: OvationType, apart: CGFloat) -> some View {
        let extra = tall - style.ownLine
        return lineSpacing(max(0, extra + apart)).padding(.vertical, extra / 2)
    }
}
