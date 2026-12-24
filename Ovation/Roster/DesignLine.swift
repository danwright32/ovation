import SwiftUI

struct FaceLine: Equatable {
    let size: CGFloat
    let ascent: CGFloat
    let descent: CGFloat
    let leading: CGFloat

    var tall: CGFloat { ascent + descent + leading }
}

extension View {
    func designLine(_ style: OvationType) -> some View {
        designLine(style.line, of: style.faceLine)
    }

    func designLine(_ tall: CGFloat, of face: FaceLine) -> some View {
        modifier(DesignLine(tall: tall, face: face))
    }

    func systemLine(_ style: OvationType, apart: CGFloat) -> some View {
        let extra = style.systemLine - style.ownLine
        return lineHeight(nil).lineSpacing(max(0, extra + apart)).padding(.vertical, extra / 2)
    }
}

private struct DesignLine: ViewModifier {
    let tall: CGFloat
    let face: FaceLine

    private var extra: CGFloat { tall - face.tall }
    private var isTight: Bool { extra < 0 }

    private var above: CGFloat {
        isTight ? extra / 2 + face.ascent - face.size.rounded() : extra / 2
    }

    private var below: CGFloat {
        isTight ? tall - tall.rounded(.up) - above : extra / 2
    }

    func body(content: Content) -> some View {
        content
            .lineHeight(isTight ? .exact(points: tall) : nil)
            .lineSpacing(max(0, extra))
            .padding(.top, above)
            .padding(.bottom, below)
    }
}
