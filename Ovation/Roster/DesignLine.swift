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
        designLine(style.pitch, of: style.faceLine)
    }

    func designLine(_ pitch: CGFloat, of face: FaceLine) -> some View {
        modifier(DesignLine(pitch: pitch, face: face))
    }

    func systemLine(_ style: OvationType, apart: CGFloat) -> some View {
        let extra = style.systemLine - style.ownLine
        return lineHeight(nil).lineSpacing(max(0, extra + apart)).padding(.vertical, extra / 2)
    }
}

private struct DesignLine: ViewModifier {
    let pitch: CGFloat
    let face: FaceLine

    private var stands: CGFloat { pitch.rounded() }
    private var isTight: Bool { pitch < face.tall }

    private var above: CGFloat {
        let half = (stands - face.tall) / 2
        return isTight ? half + face.ascent - face.size.rounded() : half
    }

    private var below: CGFloat {
        stands - (isTight ? pitch.rounded(.up) : face.tall) - above
    }

    func body(content: Content) -> some View {
        if isTight {
            content
                .lineHeight(.exact(points: pitch))
                .lineSpacing(0)
                .textRenderer(DrawsPastItsLine(reach: face.tall))
                .padding(.top, above)
                .padding(.bottom, below)
        } else {
            content
                .lineHeight(nil)
                .lineSpacing(pitch - face.tall)
                .padding(.top, above)
                .padding(.bottom, below)
        }
    }
}

private struct DrawsPastItsLine: TextRenderer {
    let reach: CGFloat

    var displayPadding: EdgeInsets { EdgeInsets(top: reach, leading: reach, bottom: reach, trailing: reach) }

    func draw(layout: Text.Layout, in context: inout GraphicsContext) {
        for line in layout { context.draw(line) }
    }
}
