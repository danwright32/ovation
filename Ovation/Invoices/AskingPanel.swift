// PRD 51i. The panel the invoice screen asks with before a rare, consequential
// action, and says a refusal or an outcome in afterwards.
//
// ONE TREATMENT FOR EVERY QUESTION THE SCREEN PUTS, which is what
// `docs/design/invoice.html` settles under "ASKING BEFORE A RARE, CONSEQUENTIAL
// ACTION": a heading, at most one sentence, and a row of words at the right. What
// a panel says is a value (`AskingPanelContent`), so each action builds its own
// content and none draws its own panel.
//
// A DESTRUCTIVE WORD DOES NOT LOOK LIKE THE ORDINARY ONE BESIDE IT. The design
// record measured that rule rather than assuming it, and `Look` is where it is
// kept: the word that destroys is drawn in its own color, the word a panel is for
// in the accent, and the way out quietly.
import SwiftUI

/// What an asking panel says: a value a test can read without drawing it.
struct AskingPanelContent: Equatable {

    /// How a word in the panel's foot is drawn.
    enum Look: Equatable {
        /// The way out, or the only word there is.
        case quiet
        /// The word that destroys something.
        case destructive
        /// The word the panel is for.
        case accent
    }

    struct Action: Equatable, Identifiable {
        /// What the press means to whoever built the panel. Never the word itself,
        /// so rewording a button cannot change what pressing it does.
        let id: String
        let word: String
        let look: Look
    }

    /// The heading, or nil where the panel only says something.
    var title: String?
    /// The sentence under the heading, or nil where the heading is all of it.
    var says: String?
    /// The words in the foot, left to right.
    var actions: [Action]
    var underTitle: CGFloat = 12
}

struct AskingPanel: View {

    let content: AskingPanelContent
    let press: (AskingPanelContent.Action) -> Void

    /// The design record's `button.harm`.
    static let destructive = Color(hex: 0x8C4A3C)

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let title = content.title { Heading(words: title, below: content.underTitle) }
            if let says = content.says {
                Text(says)
                    .typeStacked(.sentence)
                    .foregroundStyle(OvationPalette.soft)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.bottom, 14)
            }
            Words(actions: content.actions, press: press)
        }
    }

    struct Heading: View {
        let words: String
        let below: CGFloat

        var body: some View {
            Text(words)
                .typeStacked(.panelTitle)
                .foregroundStyle(OvationPalette.ink)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.bottom, below)
                .accessibilityAddTraits(.isHeader)
        }
    }

    struct Words: View {
        let actions: [AskingPanelContent.Action]
        let press: (AskingPanelContent.Action) -> Void

        var body: some View {
            HStack(spacing: 14) {
                Spacer(minLength: 0)
                ForEach(actions) { action in
                    PanelButton(action.word, action.look) { press(action) }
                }
            }
        }
    }

    static func color(of look: AskingPanelContent.Look) -> Color {
        switch look {
        case .quiet: OvationPalette.quiet
        case .destructive: destructive
        case .accent: OvationPalette.accent
        }
    }
}
