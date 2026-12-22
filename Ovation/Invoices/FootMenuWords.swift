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

    static func rows(for entries: [InvoiceEditCommand.Entry], open: InvoiceEditCommand.Open,
                     actions: [InvoiceEditCommand.Entry: () -> Void]) -> [PopupList.Choice] {
        entries.filter { actions[$0] != nil }.map {
            PopupList.Choice(id: InvoiceEditCommand.title($0, open), says: InvoiceEditCommand.title($0, open))
        }
    }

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
