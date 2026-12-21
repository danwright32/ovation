import Foundation
import Testing

/// ovation#40, PRD 44a and 5a. What is in the rail, and what happens to a place
/// that empties while you are standing in it.
///
/// TWO RULES SETTLED ON 2026-09-07 AND NEITHER IS EXPRESSIBLE WITHOUT A RAIL,
/// which is why PRD 44a ships one with the first screen rather than after it.
/// The roster is a PLACE, it is there only while it has something in it, and it
/// does not vanish underneath somebody who is standing on it. Answering the last
/// question is the moment Dan most deserves to be told he finished and the worst
/// possible moment for the screen to disappear.
///
/// BOTH DIRECTIONS ARE ASSERTED. A rule about something being ABSENT is
/// satisfied by a rail that holds nothing at all (L98, L159), so every test that
/// expects the roster to be gone is paired with one that expects it present.
@MainActor
struct ShellPresenterTests {

    @Test("the roster is in the rail while something blocks a send")
    func rosterIsThereWhileSomethingBlocks() {
        let shell = ShellPresenter(selected: .invoices, rosterHasWork: { true })
        #expect(shell.destinations.contains(.roster))
    }

    @Test("the roster is gone from the rail once nothing blocks and you are elsewhere")
    func rosterLeavesWhenEmptyAndYouAreElsewhere() {
        let shell = ShellPresenter(selected: .invoices, rosterHasWork: { false })
        #expect(!shell.destinations.contains(.roster))
    }

    /// The exception, and it is the whole reason this is a presenter rather than
    /// a filter on a list.
    @Test("the roster stays in the rail when it empties while you are standing on it")
    func rosterStaysUnderYou() {
        var hasWork = true
        let shell = ShellPresenter(selected: .roster, rosterHasWork: { hasWork })
        #expect(shell.destinations.contains(.roster))

        hasWork = false
        #expect(shell.destinations.contains(.roster))
    }

    /// THE RULE IS IMPLEMENTED AND TODAY IT IS DORMANT, which is recorded here
    /// rather than discovered later. `roster` is the only destination that is
    /// BUILT, and `go(to:)` refuses an unbuilt one, so nothing in the running
    /// app can navigate away from the roster and its entry can never actually
    /// leave the rail. The rule still has to be right, because the day a second
    /// screen ships it starts firing.
    ///
    /// **It FIRED, on 2026-09-20 (ovation#49)**, which is what it was for. The
    /// question it made somebody answer, what the window shows once the roster has
    /// settled and gone, turned out to have been answered already:
    /// `RosterLaunch.presenters` opens on `.invoices` whenever the roster has
    /// nothing to ask, and since ovation#298 the live roster never has. So the
    /// window has been opening on the invoice list all along and the list was what
    /// was missing.
    ///
    /// IT IS INVERTED RATHER THAN DELETED OR SOFTENED. The rule it was dormant
    /// about is live now, so what it asserts is that the leaving rule can fire and
    /// that the two screens still unbuilt cannot select (L252, L430).
    @Test("the invoice list is built, so the leaving rule can now actually fire")
    func theLeavingRuleCanNowFire() {
        #expect(Destination.allCases.filter(\.isBuilt) == [.invoices, .clients, .roster])

        // The rule firing for real: standing on the list, with nothing blocking,
        // the roster is gone from the rail.
        let shell = ShellPresenter(selected: .invoices, rosterHasWork: { false })
        #expect(!shell.destinations.contains(.roster))
        #expect(shell.selected == .invoices)
    }

    @Test("but the rule itself is right: elsewhere plus nothing blocking means gone")
    func theLeavingRuleIsCorrect() {
        let shell = ShellPresenter(selected: .invoices, rosterHasWork: { false })
        #expect(!shell.destinations.contains(.roster))

        let standing = ShellPresenter(selected: .roster, rosterHasWork: { false })
        #expect(standing.destinations.contains(.roster))
    }

    // MARK: the three that are not built yet

    /// PRD 44a. They are PRESENT and they SAY SO. A destination that is simply
    /// absent teaches nothing, and one that is present and silent is a dead
    /// control nobody can ask about (L49, L109).
    @Test("the one still unbuilt destination is in the rail and is marked unbuilt")
    func unbuiltDestinationsArePresentAndMarked() {
        let shell = ShellPresenter(selected: .roster, rosterHasWork: { true })

        #expect(shell.destinations.contains(.invoices))
        #expect(shell.destinations.contains(.expenses))
        #expect(shell.destinations.contains(.clients))

        #expect(!Destination.expenses.isBuilt)
        // ovation#568: the Clients screen is built.
        #expect(Destination.clients.isBuilt)
        #expect(Destination.roster.isBuilt)
        #expect(Destination.invoices.isBuilt)
    }

    /// A rail entry that cannot be reached must not be SELECTABLE, or pressing
    /// it takes Dan to a blank screen and the mark beside it was decoration.
    ///
    /// DRIVEN ON A DESTINATION THAT IS STILL UNBUILT. It used to press `.invoices`,
    /// which is now built, and a test proving a refusal has to be driven on a case
    /// that is actually refused or it proves the opposite by accident (L159).
    @Test("pressing a destination that is not built does not move you")
    func pressingAnUnbuiltDestinationDoesNothing() {
        let shell = ShellPresenter(selected: .roster, rosterHasWork: { true })

        shell.go(to: .expenses)

        #expect(shell.selected == .roster)
    }

    @Test("and pressing one that IS built moves you")
    func pressingABuiltDestinationMoves() {
        // The positive control for the test above: without it, a `go(to:)` that
        // refused everything would pass it (L159).
        let shell = ShellPresenter(selected: .roster, rosterHasWork: { true })

        shell.go(to: .invoices)

        #expect(shell.selected == .invoices)
    }

    @Test("every destination has a name, and no two share one")
    func everyDestinationIsNamedOnce() {
        let names = Destination.allCases.map(\.title)
        #expect(names.count == Destination.allCases.count)
        #expect(Set(names).count == names.count)
        // Computed outside the macro: `#expect` rewrites `contains(where:)`
        // into a rethrowing call and then needs a `try` it cannot have.
        let anyBlank = names.contains { $0.isEmpty }
        #expect(!anyBlank)
    }
}

/// ovation#568. The Clients screen is built, so pressing it in the rail moves there.
@MainActor
struct ClientsDestinationTests {
    @Test("pressing Clients in the rail goes to the Clients screen")
    func clientsCanBeReached() {
        let shell = ShellPresenter(selected: .invoices, rosterHasWork: { false })
        shell.go(to: .clients)
        #expect(shell.selected == .clients)
    }
}

/// ovation#1022. Every way off an invoice returns the window to where the invoice
/// was opened: the list, a client's page scrolled as it was left, or the roster.
@MainActor
struct InvoiceOriginTests {
    nonisolated private static let client = UUID(uuidString: "00000000-0000-0000-0000-000000000001")!

    @Test("an invoice opened on a client's page returns to that client's page, scrolled as it was left")
    func openedOnAClientsPageReturnsThere() {
        let origin = InvoiceOrigin.opening(showing: .clients, over: nil,
                                           client: Self.client, scrolledTo: 420)
        #expect(origin == .clientPage(client: Self.client, scrolledTo: 420))
        #expect(origin.returning(from: .invoices) == .clients)
    }

    @Test("an invoice opened on the list returns to the list")
    func openedOnTheListReturnsToTheList() {
        let origin = InvoiceOrigin.opening(showing: .invoices, over: nil,
                                           client: Self.client, scrolledTo: 420)
        #expect(origin == .list)
        #expect(origin.returning(from: .invoices) == .invoices)
    }

    @Test("an invoice opened on the roster returns to the roster")
    func openedOnTheRosterReturnsToTheRoster() {
        let origin = InvoiceOrigin.opening(showing: .roster, over: nil,
                                           client: Self.client, scrolledTo: 420)
        #expect(origin == .roster)
        #expect(origin.returning(from: .invoices) == .roster)
    }

    @Test("an invoice taking the place of the one on screen returns to where that one was opened",
          arguments: [InvoiceOrigin.list, .roster, .clientPage(client: client, scrolledTo: 420)])
    func takingItsPlaceKeepsItsOrigin(held: InvoiceOrigin) {
        let origin = InvoiceOrigin.opening(showing: .invoices, over: held,
                                           client: nil, scrolledTo: 0)
        #expect(origin == held)
    }

    @Test("an invoice opened on a client's page while another is open behind it returns to that page")
    func theWindowsScreenWinsOverAnInvoiceLeftOpenBehindIt() {
        let origin = InvoiceOrigin.opening(showing: .clients, over: .list,
                                           client: Self.client, scrolledTo: 90)
        #expect(origin == .clientPage(client: Self.client, scrolledTo: 90))
    }

    @Test("a sentence about an invoice left for the roster is said nowhere, so the list never says it later")
    func aSentenceAfterLeavingForTheRosterIsNotKeptForTheList() {
        #expect(InvoiceOrigin.sentenceAfterLeaving(on: .roster) == nil)
    }

    @Test("a sentence about an invoice just left is said on the list or the client's page the window landed on",
          arguments: [Destination.invoices, .clients])
    func aSentenceAfterLeavingIsSaidWhereTheWindowLanded(on landed: Destination) {
        #expect(InvoiceOrigin.sentenceAfterLeaving(on: landed) == landed)
    }

    @Test("an invoice left while the window shows another screen leaves the window where it is",
          arguments: [Destination.clients, .roster])
    func leftFromElsewhereMovesNothing(showing: Destination) {
        #expect(InvoiceOrigin.list.returning(from: showing) == nil)
        #expect(InvoiceOrigin.clientPage(client: Self.client, scrolledTo: 420)
            .returning(from: showing) == nil)
    }
}
