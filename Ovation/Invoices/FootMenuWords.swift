// ovation#1015, PRD 13d and 13e. The Edit menu's actions a sent invoice's foot
// also offers, Edit and resend and Cancel this invoice, drawn ahead of the foot's
// own words, and the quiet word they share with Remind and Send a copy.
//
// WHAT IS DRAWN IS THE PRESENTER'S `footMenuEntries`, read from the menu's own
// rule, and each word is the menu entry's own title, so the foot and the menu
// cannot name or offer different things.
import SwiftUI

struct FootMenuWords: View {
    let entries: [InvoiceEditCommand.Entry]
    let open: InvoiceEditCommand.Open
    /// What each entry runs, the closures the menu is given. An entry with none is
    /// drawn and cannot be pressed, where the menu greys it.
    let actions: [InvoiceEditCommand.Entry: () -> Void]

    var body: some View {
        ForEach(entries, id: \.self) { entry in
            QuietFootWord(word: InvoiceEditCommand.title(entry, open), press: actions[entry])
        }
    }
}

/// A quiet word in the invoice's foot, the design record's `.actsecond`: not the
/// underlined word, which is kept for the action the foot is for (ovation#450).
///
/// NIL DRAWS THE WORD UNPRESSABLE rather than hiding it, so the foot does not
/// change shape with what is wired.
struct QuietFootWord: View {
    let word: String
    let press: (() -> Void)?

    var body: some View {
        Button(word) { press?() }
            .buttonStyle(WholeTarget())
            .font(.system(size: 13))
            .foregroundStyle(press == nil ? OvationPalette.faint : OvationPalette.quiet)
            .disabled(press == nil)
    }
}
