import Foundation
import Testing

/// ovation#450. Which of the invoice list's action words has somewhere to go.
///
/// EIGHT WORDS WERE DRAWN AS CONTROLS AND NONE OF THEM DID WHAT THE WORD SAID.
/// That is worse than a greyed control, because it does not look disabled: it
/// looks exactly like the live control it will become, and a dead control with
/// no reason beside it is one somebody presses repeatedly and then works around
/// (L109, L148). The list is also the first screen the app opens on.
///
/// THE ANSWER IS ONE DERIVATION, read both by whether the word is drawn as a
/// control and by what pressing it does, so the two cannot disagree (L70).
struct ActionDestinationTests {

    /// THE ONE THAT IS LIVE, and it is live for a reason that can be checked:
    /// the invoice screen is what the list already opens on a tap, and typing
    /// the shoot's times is what that screen offers (ovation#467).
    @Test("Add hours goes to the invoice screen, which is the screen that types them")
    func addhoursGoesToTheInvoiceScreen() {
        #expect(InvoiceListPresenter.Action.destination(of: InvoiceListPresenter.Action.addHours, onADraftFromScratch: false)
                    == .theInvoiceScreen)
    }

    /// ovation#471. THE WORD FOR A SEND OVATION COULD NOT SETTLE is the one thing
    /// Dan may do about it, clear it, and pressing it settles the send in place
    /// after he confirms, rather than going to a screen.
    @Test("Mark unsent settles the send in place, and counts under To confirm")
    func markunsentSettlesTheSend() {
        let word = InvoiceListPresenter.Action.markUnsent
        #expect(word == "Mark unsent")
        #expect(InvoiceListPresenter.Action.destination(of: word, onADraftFromScratch: false) == .settleTheSend)
        #expect(InvoiceListPresenter.cardLine(for: word) == "To confirm")
    }

    /// ovation#517. SEND OPENS THE REVIEW SHEET over that invoice, the same sheet
    /// the invoice screen's Review opens, so what is sent never depends on where
    /// the press came from.
    @Test("Send opens the review sheet, and still counts under To send")
    func sendOpensTheReviewSheet() {
        let word = InvoiceListPresenter.Action.send
        #expect(InvoiceListPresenter.Action.destination(of: word, onADraftFromScratch: false) == .theReviewSheet)
        #expect(InvoiceListPresenter.cardLine(for: word) == "To send")
    }

    /// ovation#548. REMIND OPENS THE SAME REVIEW SHEET, ON A REMINDER, which is the
    /// invoice screen's own Remind: the two share one implementation, so a reminder
    /// sent from the list and one sent from the invoice cannot differ.
    @Test("Remind opens the review sheet on a reminder, and still counts under To chase")
    func remindOpensTheReminder() {
        let word = InvoiceListPresenter.Action.remind
        #expect(InvoiceListPresenter.Action.destination(of: word, onADraftFromScratch: false) == .theReminderSheet)
        #expect(InvoiceListPresenter.cardLine(for: word) == "To chase")
    }

    /// AND EVERY OTHER WORD HAS NOWHERE TO GO TODAY. Enumerated from the same
    /// list the words themselves come from, so a word added later is answered
    /// here rather than taking a default that reads as a considered decision
    /// (L41, L113).
    @Test("every other word has nowhere to go, and is enumerated rather than assumed")
    func everyotherWordHasNowhereToGo() {
        let live = [InvoiceListPresenter.Action.addHours, InvoiceListPresenter.Action.addALine,
                    InvoiceListPresenter.Action.markUnsent,
                    InvoiceListPresenter.Action.send, InvoiceListPresenter.Action.remind,
                    InvoiceListPresenter.Action.review, InvoiceListPresenter.Action.didItGo]
        let expected = Set(InvoiceListPresenter.Action.all).subtracting(live)

        let nowhere = Set(InvoiceListPresenter.Action.all
            .filter { InvoiceListPresenter.Action.destination(of: $0, onADraftFromScratch: false) == nil })

        #expect(nowhere == expected, "\(nowhere.symmetricDifference(expected)) disagrees")
    }

    /// ovation#914. A DRAFT MADE FROM SCRATCH SETS ITS OWN DATE ON THE INVOICE
    /// SCREEN, so `Add date` on its row has somewhere to go, and on any other row
    /// it still has not. `Choose` is the same: only such a draft chooses
    /// its client on its screen. No other word is moved by which row it is on.
    @Test("on a draft made from scratch Add date and Choose open the invoice screen, and every other word goes where it went")
    func onADraftFromScratchAddDateOpensTheInvoiceScreen() {
        let addDate = InvoiceListPresenter.Action.addDate
        #expect(InvoiceListPresenter.Action.destination(of: addDate, onADraftFromScratch: true)
                == .theInvoiceScreen)
        #expect(InvoiceListPresenter.Action.destination(of: addDate, onADraftFromScratch: false) == nil)
        let chooseAClient = InvoiceListPresenter.Action.chooseAClient
        #expect(InvoiceListPresenter.Action.destination(of: chooseAClient, onADraftFromScratch: true)
                == .theInvoiceScreen)
        #expect(InvoiceListPresenter.Action.destination(of: chooseAClient, onADraftFromScratch: false) == nil)
        #expect(InvoiceListPresenter.cardLine(for: chooseAClient) == nil, "a draft waiting on a client was counted as work to do")
        for word in InvoiceListPresenter.Action.all where word != addDate && word != chooseAClient {
            #expect(InvoiceListPresenter.Action.destination(of: word, onADraftFromScratch: true)
                    == InvoiceListPresenter.Action.destination(of: word, onADraftFromScratch: false),
                    "\(word) goes somewhere else on a draft made from scratch")
        }
    }

    /// ovation#914. A LINE IS ADDED ON THE INVOICE SCREEN, on any draft, so the
    /// word goes there whatever stands behind the row it is on.
    @Test("Add a line opens the invoice screen, on a booked draft and on one made from scratch",
          arguments: [false, true])
    func addALineOpensTheInvoiceScreen(fromScratch: Bool) {
        #expect(InvoiceListPresenter.Action.destination(of: InvoiceListPresenter.Action.addALine,
                                                        onADraftFromScratch: fromScratch)
                == .theInvoiceScreen)
    }

    /// AND THE WORDS THEMSELVES ARE UNCHANGED, which is the constraint ovation#450
    /// names in as many words. PRD 46a counts the list's rows BY their action, so
    /// the sidebar card's five counts come off exactly these strings: a word
    /// softened into "Add hours when you can" would silently move a count (L683).
    @Test("the words are exactly these, the ones the sidebar card counts by among them")
    func thewordsAreUnchanged() {
        #expect(InvoiceListPresenter.Action.all == [
            "Send", "Remind", "Mark cleared", "Mark unsent",
            "Use it here", "Add date", "Add hours", "Add tax status", "Add a line",
            "Choose", "Review", "Did it go?",
        ])
    }

    /// A WORD NOBODY DEFINED IS NOT LIVE. The lookup is over strings, so a typo
    /// at a call site must read as nowhere to go rather than as the live case,
    /// which would put back the dead control this exists to remove (L42).
    @Test("a word that is not one of the list's own has nowhere to go", arguments: [
        "", "add hours", "Add Hours", "Add hours ", "Open",
    ])
    func anunknownWordIsNotLive(word: String) {
        #expect(InvoiceListPresenter.Action.destination(of: word, onADraftFromScratch: false) == nil)
    }
}
