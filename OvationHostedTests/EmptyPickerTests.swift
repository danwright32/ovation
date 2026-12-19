import AppKit
import SwiftUI
import Testing
import ViewInspector
@testable import Ovation

/// ovation#937. Every picker opened with nothing in it says so.
///
/// EACH PICKER IS OPENED THROUGH ITS OWN SITE'S LIST, never through `PopupList`
/// handed a sentence here, so a site that drew its list some other way would fail
/// rather than pass on the test's own words. The lists hang in popovers, which are
/// windows no view tree test reaches, so each site builds its list in a static
/// function a test can call.
///
/// THE WORDS ARE WRITTEN OUT IN FULL, because the sentence on screen is the thing
/// under test: a test comparing against the site's own constant would pass any
/// sentence at all, an empty one included.
@MainActor
@Suite(.timeLimit(.minutes(1)), .leavesNoWindow)
struct EmptyPickerTests {

    private static func words(in view: some View) throws -> [String] {
        try view.inspect().findAll(ViewType.Text.self).compactMap { try? $0.string() }
    }

    // MARK: the client picker, the one a real store can open empty

    @Test("the client picker with no clients says there are none yet, where they come from, and offers the Clients screen")
    func theclientPickerSaysThereAreNone() throws {
        let list = FromScratchHeading.clientList([], openClients: {}, choose: { _ in })

        #expect(try Self.words(in: list)
                == ["There are no clients yet. Ovation brings them across from Downbeat.",
                    "Go to Clients"])
    }

    @Test("pressing Go to Clients asks for the Clients screen and chooses no client")
    func goingToClientsAsksForTheClientsScreen() throws {
        var asked = 0
        var chosen: [String] = []
        let list = FromScratchHeading.clientList([], openClients: { asked += 1 },
                                                 choose: { chosen.append($0.id) })

        try list.inspect().find(ViewType.Button.self, where: { button in
            (try? button.find(text: "Go to Clients")) != nil
        }).tap()

        #expect(asked == 1)
        #expect(chosen.isEmpty)
    }

    /// NO WORD THAT GOES NOWHERE. Where nothing can take the window to Clients,
    /// the sentence still names it and no word offers to go there (L109).
    @Test("with nowhere to go, the client picker still says where clients come from and offers no word")
    func withNowhereToGoTheSentenceStands() throws {
        let list = FromScratchHeading.clientList([], openClients: nil, choose: { _ in })

        #expect(try Self.words(in: list)
                == ["There are no clients yet. Ovation brings them across from Downbeat."])
        #expect(try list.inspect().findAll(ViewType.Button.self).isEmpty)
    }

    /// A LIST WITH ROWS IS SIZED FROM ITS ROW COUNT, so the empty one takes its own
    /// height, or it would be its padding alone and cut the sentence off. Measured from the drawn view,
    /// against one row and the padding, the height a list of one client takes.
    @Test("the empty client list is drawn tall enough for its sentence and its word")
    func theemptyClientListIsTallEnough() throws {
        let one = NSHostingView(rootView: FromScratchHeading.clientList(
            [PopupList.Choice(id: "a", says: "Gallery Nine")], openClients: {}, choose: { _ in }))
        let none = NSHostingView(rootView: FromScratchHeading.clientList(
            [], openClients: {}, choose: { _ in }))

        #expect(none.fittingSize.height > one.fittingSize.height,
                "the empty list is \(none.fittingSize.height) tall, one client's is \(one.fittingSize.height)")
    }

    // MARK: the line type picker, which a store with no types opens empty

    @Test("the line type picker with no types says there are none yet and still offers a new one")
    func thelineTypePickerSaysThereAreNone() throws {
        let list = TypeChooser.list([], askNewType: {}, choose: { _ in })

        #expect(try Self.words(in: list) == ["There are no types yet.", "New type..."])
    }

    // MARK: the lists that can never be empty, still given a true sentence

    @Test("the kind picker with no kinds says there are none to choose from")
    func thekindPickerSaysThereAreNone() throws {
        let list = FromScratchHeading.kindList([], choose: { _ in })

        #expect(try Self.words(in: list) == ["There are no kinds to choose from."])
    }

    /// WHY IT CAN NEVER BE EMPTY: the kinds are the vocabulary's own cases.
    @Test("and the kinds offered are never empty")
    func thekindsOfferedAreNeverEmpty() {
        #expect(!InvoiceKind.offered.isEmpty)
    }

    @Test("the due date terms with none to offer say the invoice has no date to count from")
    func theDueTermsSayThereIsNoDate() throws {
        let list = DueDateControl.termList([], ask: nil, choose: { _ in })

        #expect(try Self.words(in: list) == ["This invoice has no date to count a term from."])
    }

    @Test("a client's payment terms with none to offer say there are none to choose from")
    func theclientTermsSayThereAreNone() throws {
        let list = ClientsView.termList([], choose: { _ in })

        #expect(try Self.words(in: list) == ["There are no payment terms to choose from."])
    }

    /// WHY IT CAN NEVER BE EMPTY: the terms are a fixed list in the code.
    @Test("and the payment terms are never empty")
    func thepaymentTermsAreNeverEmpty() {
        #expect(!PaymentTerms.all.isEmpty)
    }

    // MARK: the positive control

    /// Without it a list that always drew its empty sentence would pass every
    /// case above (L1).
    @Test("a list with choices in it draws no empty sentence")
    func alistWithChoicesSaysNothingAboutBeingEmpty() throws {
        let list = FromScratchHeading.clientList(
            [PopupList.Choice(id: "a", says: "Gallery Nine")], openClients: {}, choose: { _ in })

        #expect(try Self.words(in: list) == ["Gallery Nine"])
    }
}
