// Text drawn at a design record's line height.
//
// A design record gives text a line height as a multiple of its size, and the
// browser shares the room that adds half above and half below every line. SwiftUI
// spaces only between lines, so text matched to a record takes the difference as
// spacing between lines and pads the first and the last line by half of it.
import AppKit
import SwiftUI

extension View {
    /// Draws this text with lines `multiple` times `size` apart, and as tall as the
    /// browser draws them, for text set in the system font of that size and design.
    func designLine(size: CGFloat, multiple: CGFloat, weight: NSFont.Weight = .regular,
                    design: Font.Design = .default) -> some View {
        let extra = max(0, size * multiple - Self.naturalLine(size: size, weight: weight, design: design))
        return lineSpacing(extra).padding(.vertical, extra / 2)
    }

    /// Draws text in a style at its design's line height. A line height shorter
    /// than the face's own trims the room above the first line and below the last,
    /// as the browser does, while lines stay at least the face's height apart.
    func designLine(_ style: OvationType) -> some View {
        let font = style.resolved() ?? NSFont.systemFont(ofSize: style.size)
        let natural = font.ascender.rounded() + (-font.descender).rounded() + font.leading.rounded()
        let extra = style.size * style.lineHeight - natural
        return lineSpacing(max(0, extra)).padding(.vertical, extra / 2)
    }

    /// The height SwiftUI gives one line of the system font: the font's ascent,
    /// descent and leading, rounded up to a whole point. The text system's own
    /// default line height rounds the serif a point short of it.
    private static func naturalLine(size: CGFloat, weight: NSFont.Weight, design: Font.Design) -> CGFloat {
        var font = NSFont.systemFont(ofSize: size, weight: weight)
        if design == .serif, let serif = font.fontDescriptor.withDesign(.serif) {
            font = NSFont(descriptor: serif, size: size) ?? font
        }
        return (font.ascender - font.descender + font.leading).rounded(.up)
    }
}
