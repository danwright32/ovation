// ovation#457. The one popup list every picker in Ovation draws its choices with.
//
// THE DESIGN RECORD SAYS IT IS ONE OBJECT AND SAYS WHY. `docs/design/invoice.html`
// builds the service types that hang off a line's description cell and the
// payment terms that hang off the foot from a single `popList`, and records that
// they were built as two, `.typelist` and `.duelist`, and merged in the same
// change rather than left as a cleanup, "because the second copy is what makes
// the first stop being the single site" (L370, L613).
//
// IT IS A SHORT LIST OF CHOICES WITH AN OPTIONAL TRAILING ENTRY THAT ASKS A
// QUESTION. Three dots on that entry say a question is coming, which is the macOS
// convention: each site that offers one opens a panel rather than doing anything.
//
// AND IT ALWAYS SAYS WHY IT HAS NOTHING TO LIST (ovation#937). The sentence is a
// required argument with no default, so no picker can be written that opens empty
// and silent.
//
// IT SETS ITS OWN FACE RATHER THAN INHERITING. A site can sit inside something
// with a face of its own, the foot being monospace, and the design
// record records the consequence of inheriting: the terms were silently drawn in
// the wrong one. This screen's rule is words in Archivo and figures in the mono
// face, and a list carries both.
//
// AND IT SETS ITS OWN APPEARANCE. Each site presents it in a popover, which is
// its own window and does not inherit the screen's, so `AppearanceParityTests`
// cannot capture it (PRD 43, ovation#474).
import SwiftUI

struct PopupList: View {

    /// One row: the words, and the quiet figure beside them where the choice is
    /// only meaningful as something it produces.
    struct Choice: Identifiable, Equatable {
        let id: String
        let says: String
        /// Empty where the choice is only its name, which is every service type.
        /// A row with nothing to put here draws no second column rather than an
        /// empty one holding the space open (L626).
        var beside: String = ""
        /// Whether this is the one already in force.
        var isCurrent: Bool = false
    }

    /// What a list with no choice in it says in their place.
    struct WhenEmpty {
        let says: String
        /// A word that goes where the remedy is, or nil where there is nowhere to go.
        var go: Go?

        struct Go {
            let word: String
            let press: () -> Void
        }
    }

    let choices: [Choice]
    /// REQUIRED, WITH NO DEFAULT, so no list can be written that opens empty and
    /// silent (ovation#937).
    let whenEmpty: WhenEmpty
    /// The trailing entry's words, or nil where this list asks nothing.
    var asks: String?
    /// What that entry does. Each site that offers one opens a panel.
    var ask: (() -> Void)?
    let choose: (Choice) -> Void

    private static let rowPadding: CGFloat = 4
    static let rowHeight: CGFloat = OvationType.body.line + 2 * rowPadding

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if choices.isEmpty {
                empty
            }
            ForEach(choices) { choice in
                Button { choose(choice) } label: { row(choice) }
                    .buttonStyle(WholeTarget())
                    .accessibilityLabel(spoken(choice))
                    .accessibilityAddTraits(choice.isCurrent ? [.isButton, .isSelected]
                                                             : [.isButton])
            }
            if let asks, let ask {
                trailing(asks, action: ask)
            }
        }
        .padding(.vertical, 5)
        .frame(minWidth: 186, alignment: .leading)
        .background(OvationPalette.chrome)
        .ovationAppearance()
    }

    /// The sentence in place of the choices, and the word that goes to the remedy.
    ///
    /// AS WIDE AS THE SETTLED DESIGN DRAWS IT, 280 (docs/design/settled/
    /// empty-pickers.html), so the sentence wraps inside the list rather than
    /// setting the popover's width to its own length on one line.
    @ViewBuilder private var empty: some View {
        Text(whenEmpty.says)
            .typeFace(.emptyChoices)
            .foregroundStyle(OvationPalette.soft)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 16)
            .padding(.top, 4)
            .padding(.bottom, 6)
            .frame(width: 280, alignment: .leading)
            .accessibilityAddTraits(.isStaticText)
        if let go = whenEmpty.go {
            trailing(go.word, action: go.press)
        }
    }

    /// An entry below a rule that does something other than choose: the same
    /// treatment for a question and for a way to somewhere else.
    @ViewBuilder private func trailing(_ words: String, action: @escaping () -> Void) -> some View {
        Divider().overlay(OvationPalette.rule).padding(.vertical, 4)
        // AN ENTRY OF THE LIST, SO AS WIDE AS THE LIST (ovation#615): the
        // padding is inside the label, where a click on it lands.
        Button(action: action) {
            Text(words)
                .typeFace(.body)
                .foregroundStyle(OvationPalette.soft)
                .padding(.horizontal, 16)
                .padding(.bottom, 5)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .buttonStyle(WholeTarget())
    }

    /// THE WORDS AND THE FIGURE KEEP THEIR OWN FACES, which is this screen's rule
    /// rather than a choice made here.
    private func row(_ choice: Choice) -> some View {
        HStack(spacing: 18) {
            Text(choice.says)
                .typeFace(.body)
                .foregroundStyle(OvationPalette.ink)
            if !choice.beside.isEmpty {
                Spacer(minLength: 12)
                Text(choice.beside)
                    .typeFace(.figure)
                    .foregroundStyle(OvationPalette.faint)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, Self.rowPadding)
        // AS WIDE AS THE LIST, not as its words (ovation#615): a short entry is a
        // row of a list its longest entry or its minimum sets the width of.
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// One utterance for a row that draws as two, so a screen reader is not read
    /// the words and the figure as separate things (PRD 47).
    private func spoken(_ choice: Choice) -> String {
        choice.beside.isEmpty ? choice.says : "\(choice.says), \(choice.beside)"
    }
}
