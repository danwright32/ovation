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
                .reportsFootPlace(.menuWord)
        }
    }
}

/// The Edit menu's words behind one quiet More word, where the foot has no room to
/// draw them beside its own (ovation#1080). The list is the product's one popup
/// list, keyboard reachable, and closes on Escape as a popover does.
struct FootMoreWord: View {
    let entries: [InvoiceEditCommand.Entry]
    let open: InvoiceEditCommand.Open
    let actions: [InvoiceEditCommand.Entry: () -> Void]

    @State private var isOpen: Bool

    init(entries: [InvoiceEditCommand.Entry], open: InvoiceEditCommand.Open,
         actions: [InvoiceEditCommand.Entry: () -> Void], startsOpen: Bool = false) {
        self.entries = entries
        self.open = open
        self.actions = actions
        _isOpen = State(initialValue: startsOpen)
    }

    var body: some View {
        let rows = Self.rows(for: entries, open: open, actions: actions)
        QuietFootWord(word: "More", press: rows.isEmpty ? nil : { isOpen.toggle() })
            .accessibilityLabel("More actions")
            .popover(isPresented: $isOpen, arrowEdge: .top) {
                PopupList(choices: rows,
                          whenEmpty: .init(says: "Nothing more can be done to this invoice."),
                          choose: { choice in
                              isOpen = false
                              Self.run(choice, of: entries, open: open, actions: actions)
                          })
            }
            .reportsFootPlace(.more)
    }

    /// NAMED AND STATIC SO IT CAN BE TESTED, as `DueDateControl.rows` is: the list
    /// is presented in a popover, its own window, which no view tree search reaches.
    /// An entry with nothing to run is left out, as the menu leaves it unpressable.
    static func rows(for entries: [InvoiceEditCommand.Entry], open: InvoiceEditCommand.Open,
                     actions: [InvoiceEditCommand.Entry: () -> Void]) -> [PopupList.Choice] {
        entries.filter { actions[$0] != nil }.map {
            PopupList.Choice(id: InvoiceEditCommand.title($0, open), says: InvoiceEditCommand.title($0, open))
        }
    }

    /// Runs what the Edit menu's entry the row names runs.
    static func run(_ choice: PopupList.Choice, of entries: [InvoiceEditCommand.Entry],
                    open: InvoiceEditCommand.Open, actions: [InvoiceEditCommand.Entry: () -> Void]) {
        guard let entry = entries.first(where: { InvoiceEditCommand.title($0, open) == choice.id }) else { return }
        actions[entry]?()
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
