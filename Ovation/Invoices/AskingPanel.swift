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
//
// IT DRAWS NO DIM AND DOES NOT FLOAT ITSELF. `FloatingSheet` does both for every
// sheet in the app, and the screen puts this inside one that reaches the whole
// window: the settled designs draw the veil over the rail and the title bar too,
// and the panel centered across the window, `top` below the window's top.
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
}

struct AskingPanel: View {

    let content: AskingPanelContent
    let press: (AskingPanelContent.Action) -> Void

    /// The design record's `.askpanel`, border to border.
    static let width: CGFloat = 380
    /// The design record's `.newpanel` top, measured from the top of the window.
    static let top: CGFloat = 210
    /// The design record's `button.harm`.
    static let destructive = Color(hex: 0x8C4A3C)

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let title = content.title {
                Text(title)
                    .font(.system(size: 21, design: .serif))
                    .foregroundStyle(OvationPalette.ink)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.bottom, 16)
                    .accessibilityAddTraits(.isHeader)
            }
            if let says = content.says {
                Text(says)
                    .font(.system(size: 13))
                    .lineSpacing(4)
                    .foregroundStyle(OvationPalette.soft)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.bottom, 14)
            }
            HStack(spacing: 14) {
                Spacer(minLength: 0)
                ForEach(content.actions) { action in
                    Button(action.word) { press(action) }
                        .buttonStyle(WholeTarget())
                        .fontWeight(action.look == .quiet ? .regular : .semibold)
                        .foregroundStyle(Self.color(of: action.look))
                }
            }
            .font(.system(size: 13.5))
        }
        .padding(.top, 16)
        .padding(.horizontal, 18)
        .padding(.bottom, 14)
        .frame(width: Self.width, alignment: .leading)
    }

    static func color(of look: AskingPanelContent.Look) -> Color {
        switch look {
        case .quiet: OvationPalette.quiet
        case .destructive: destructive
        case .accent: OvationPalette.accent
        }
    }
}
