import SwiftUI

struct ActionWord: View {

    let word: String
    let style: OvationType
    var press: (() -> Void)?
    var notYet: String?
    var ground: Ground = .page
    var spoken: String?
    var treatment: Treatment = .action

    enum Treatment {
        case action
        case heldBack
        case remedy
        case main
        case second
    }

    var drawn: OvationType {
        switch treatment {
        case .action, .remedy: return style.strong
        case .heldBack, .main, .second: return style
        }
    }

    var ink: Color {
        switch (treatment, ground) {
        case (.heldBack, .page), (.remedy, .page), (.main, _): return OvationPalette.accent
        case (.second, .page): return OvationPalette.quiet
        case (.action, _), (.heldBack, .rail), (.remedy, .rail), (.second, .rail): return ground.ink
        }
    }

    enum Ground {
        case page
        case rail

        var ink: Color {
            switch self {
            case .page: return OvationPalette.ink
            case .rail: return OvationPalette.railRead
            }
        }
    }

    private struct LineBelowTheWord: TextRenderer {
        static let belowTheBaseline: CGFloat = 3
        static let thickness: CGFloat = 1

        var displayPadding: EdgeInsets {
            EdgeInsets(top: 0, leading: 0, bottom: Self.belowTheBaseline + Self.thickness, trailing: 0)
        }

        func draw(layout: Text.Layout, in context: inout GraphicsContext) {
            let pixels = context.environment.displayScale
            for line in layout {
                context.draw(line)
                let word = line.typographicBounds
                let onAPixel = ((word.origin.y + Self.belowTheBaseline) * pixels).rounded() / pixels
                context.fill(
                    Path(CGRect(x: word.origin.x, y: onAPixel,
                                width: word.width, height: Self.thickness)),
                    with: .foreground)
            }
        }
    }

    @ViewBuilder private var label: some View {
        switch treatment {
        case .action, .remedy, .second: Text(word).underline()
        case .heldBack: Text(word).textRenderer(LineBelowTheWord())
        case .main: Text(word)
        }
    }

    var body: some View {
        if let press {
            Button(action: press) { label.typeFace(drawn) }
                .buttonStyle(WholeTarget())
                .foregroundStyle(ink)
                .accessibilityLabel(spoken ?? word)
        } else {
            Text(word)
                .typeFace(style)
                .foregroundStyle(OvationPalette.faint)
                .accessibilityLabel(notYet.map { "\(word), not yet: \($0)" } ?? word)
        }
    }
}

extension ActionWord {
    static func heldBack(_ word: String, press: (() -> Void)?, notYet: String? = nil, spoken: String? = nil) -> ActionWord {
        ActionWord(word: word, style: .note, press: press, notYet: notYet, spoken: spoken, treatment: .heldBack)
    }
}
