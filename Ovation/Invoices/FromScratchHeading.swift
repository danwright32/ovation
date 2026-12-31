// ovation#914, PRD 2 and 2a. The heading of a draft made from scratch: who it is
// for and the date of the work, each a word that is a control.
//
// IT SITS WHERE THE CLIENT AND THE SHOOT SIT on every other invoice, in the same
// faces, because it states the same two facts. What differs is that nothing
// stands behind this invoice to supply them, so each is chosen here.
//
// EVERY CONTROL IS ONE THE SCREEN ALREADY HAS: `ActionWord`, the product's one
// word that is a control, opening `PopupList`, the one list, the arrangement
// `DueDateControl` uses at the foot. The date is typed into the panel the due
// date's "Another date..." opens, which the screen floats.
//
// THE CLIENT IS PICKED FROM THE CLIENTS OVATION HOLDS AND CANNOT BE TYPED, because
// Ovation never creates a client here.
import SwiftUI

struct FromScratchHeading: View {

    /// The client's name, or what the screen says where there is none.
    let client: String
    let head: InvoiceScreenPresenter.FromScratchHead
    let change: (FromScratchChange) -> Void
    /// Asks the screen to float the panel the date of the work is typed into.
    let askForTheDate: () -> Void
    /// Takes the window to the Clients screen, offered by the client list when it
    /// has no client. Nil offers no such word, rather than one that goes nowhere.
    var openClients: (() -> Void)?

    @State private var clientsAreOpen = false

    /// How tall the client list may grow before it scrolls. It ends part way
    /// through a row, so a list longer than this visibly continues.
    static let tallestClientList: CGFloat = 330
    /// One row of `PopupList`, and the padding above and below its rows.
    private static let rowHeight: CGFloat = PopupList.rowHeight
    private static let listPadding: CGFloat = 10

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(client)
                    .typeStyle(.headName)
                    .foregroundStyle(OvationPalette.ink)
                    .lineLimit(1)
                // NO WORD WHERE THE CLIENTS COULD NOT BE READ. A word that opens a
                // list with nothing in it reads as a store holding no client, so
                // the screen's head says what happened in its place.
                if let clients = head.clients, !head.clientIsFixed {
                    ActionWord(word: head.clientIsChosen
                                   ? "Change" : InvoiceListPresenter.Action.chooseAClient,
                               style: .body,
                               press: { clientsAreOpen.toggle() },
                               spoken: head.clientIsChosen ? "Change the client" : "Choose a client")
                        .fixedSize()
                        .popover(isPresented: $clientsAreOpen, arrowEdge: .bottom) {
                            clientList(of: clients)
                        }
                }
            }
            ActionWord(word: head.workDay ?? "Set the date of the work", style: .body, press: askForTheDate,
                       spoken: head.workDay.map { "Date of the work, \($0)" }
                           ?? "Set the date of the work")
                .fixedSize()
        }
    }

    // MARK: the lists

    /// THE ONE LIST, SCROLLED, because a studio's clients outgrow a window where the
    /// four payment terms never could.
    private func clientList(
        of clients: [InvoiceScreenPresenter.FromScratchHead.ClientChoice]) -> some View {
        Self.clientList(Self.clientRows(for: clients),
                        openClients: openClients.map { open in
                            {
                                clientsAreOpen = false
                                open()
                            }
                        },
                        choose: { choice in
            clientsAreOpen = false
            guard let asked = Self.change(choosing: choice, among: clients) else { return }
            change(asked)
        })
    }

    /// What the client list says with no client in it
    /// (docs/design/settled/empty-pickers.html): Ovation never creates a client
    /// here, so it says where clients come from.
    static let noClients = "There are no clients yet. Ovation brings them across from Downbeat."

    /// Static so the list can be photographed at a studio's count: it hangs in a
    /// popover, which is a window of its own that no picture of the screen holds.
    ///
    /// EMPTY, IT IS NOT SIZED FROM ITS ROWS. A height counted from no rows is the
    /// padding alone and would cut the sentence off, so the list takes its own.
    @ViewBuilder
    static func clientList(_ rows: [PopupList.Choice], openClients: (() -> Void)?,
                           choose: @escaping (PopupList.Choice) -> Void) -> some View {
        let list = PopupList(choices: rows,
                             whenEmpty: .init(says: noClients,
                                              go: openClients.map { .init(word: "Go to Clients", press: $0) }),
                             choose: choose)
        if rows.isEmpty {
            list
        } else {
            let whole = CGFloat(rows.count) * rowHeight + listPadding
            ScrollView { list }
                .frame(height: min(whole, tallestClientList))
                .background(OvationPalette.chrome)
                .ovationAppearance()
        }
    }

    // NAMED AND STATIC SO THEY CAN BE TESTED. The list is presented in a popover,
    // which is its own window and beyond any view tree test, so these translations
    // are the part of the picker a test can hold, and the part that decides which
    // client a press writes.

    /// The clients as the one list draws them, each under its own identity, never
    /// its name, which two clients can share.
    static func clientRows(for clients: [InvoiceScreenPresenter.FromScratchHead.ClientChoice])
        -> [PopupList.Choice] {
        clients.map { PopupList.Choice(id: $0.key, says: $0.name, isCurrent: $0.isCurrent) }
    }

    /// What pressing a row of the client list writes, found back through the row's
    /// identity and never its position.
    static func change(choosing row: PopupList.Choice,
                       among clients: [InvoiceScreenPresenter.FromScratchHead.ClientChoice])
        -> FromScratchChange? {
        clients.first(where: { $0.key == row.id }).map { .client($0.id) }
    }
}
