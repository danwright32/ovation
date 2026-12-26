// ovation#1017, PRD 1f. Deleting the test invoice on screen: what the asking panel
// says at each step, and the one place its answer reaches `TestInvoiceDeleter`.
//
// THE PANEL IS THE SETTLED ONE (`docs/design/settled/delete-test-invoice.html`, D2
// to D4): "Delete test invoice 1042?", one sentence saying it and its sent email
// record are removed for good, then Keep it and Delete it, the destructive word
// last. It is `AskingPanelContent`, the value every question on the invoice screen
// is, so nothing here draws a panel of its own.
//
// A REFUSAL IS SAID IN THE SAME PANEL, IN THE WRITER'S OWN SENTENCE, WITH ONLY
// CLOSE, as cancelling says one. The screen knows before it asks whether the
// invoice carries money or answers for a booking, so such an invoice is never asked
// a question whose answer would be refused. The writer still decides.
//
// ONCE IT IS DELETED THERE IS NO INVOICE TO SAY IT OVER, so the screen goes back to
// the list and the list says what was done.
import Foundation
import SwiftData

enum DeleteTestInvoice {

    /// The one sentence under the question (D3).
    static let consequence = "It and its sent email record are removed for good."

    /// What the panel asks. A test invoice was sent, so it has a number; one read
    /// without it is still asked about, in the menu entry's own words.
    static func question(number: Int64?) -> String {
        number.map { "Delete test invoice \($0)?" } ?? "Delete this test invoice?"
    }

    enum Outcome: Equatable, Sendable {
        /// The delete was saved, and this is what the list says about it: that it
        /// was deleted, or saved with the store not read again to confirm it, and
        /// any kept PDF that stayed behind with why.
        case deleted(String)
        /// This press deleted nothing, and this is why.
        case refused(String)

        var refusal: String? {
            if case .refused(let sentence) = self { return sentence }
            return nil
        }
    }

    /// Deletes the test invoice and answers with what happened.
    ///
    /// A REFUSAL IS AN ANSWER, in the writer's own sentence, and so is a save that
    /// failed: the panel has to be able to say either, so nothing is thrown past it.
    ///
    /// - Parameter readingBack: the writer's seam for its read back after the
    ///   save. Nil in the app.
    static func run(on invoice: PersistentIdentifier, container: ModelContainer,
                    documentsRoot: URL?,
                    readingBack: TestInvoiceDeleter.ReadBack? = nil) async -> Outcome {
        let deleter = TestInvoiceDeleter(modelContainer: container)
        do {
            let done = try await deleter.delete(
                invoice, documentsRoot: documentsRoot,
                stillReferenced: { try TestInvoiceDeleter.storeReferences(of: container) },
                readingBack: readingBack)
            return .deleted(done.sentence)
        } catch let refusal as TestInvoiceRefusal {
            return .refused(refusal.sentence)
        } catch {
            // NOTHING CHANGED IS TRUE OF EVERY ERROR THAT REACHES HERE: the writer
            // throws one only from its write, before the save lands or as the save
            // fails, and answers with what the delete came to for anything after.
            return failed(error)
        }
    }

    /// What the panel says when the writer threw anything but a refusal.
    static func failed(_ error: Error) -> Outcome {
        .refused("That invoice could not be deleted (\(error)). Nothing has been changed.")
    }
}

/// The asking panel for one test invoice's deletion, from the press on the menu
/// entry to the panel closing. A value the shell holds and a test can drive
/// without a screen.
struct DeleteTestInvoiceAsking: Equatable {

    enum Step: Equatable {
        /// The question, with its two answers.
        case asking
        /// The press is with the writer.
        case working
        /// A refusal to read, with only Close.
        case said(String)
    }

    /// What a word in the panel means, which is also its action's id.
    enum Press: String {
        case keep
        case delete
        case close
    }

    /// What a press asks the shell to do.
    enum Effect: Equatable {
        case nothing
        case close
        case write
    }

    /// What the shell does once the writer has answered.
    enum Finish: Equatable {
        /// The panel stays over the invoice, saying why it was not deleted.
        case stay
        /// The invoice is gone: back to the list, which says this.
        case leave(saying: String)
    }

    let invoice: PersistentIdentifier
    let number: Int64?
    private(set) var step: Step

    /// - Parameter refusal: why this invoice may not be deleted, where that is
    ///   already known, and then the panel opens on it rather than on the question.
    init(invoice: PersistentIdentifier, number: Int64?, refusal: String?) {
        self.invoice = invoice
        self.number = number
        step = refusal.map(Step.said) ?? .asking
    }

    var panel: AskingPanelContent {
        switch step {
        case .asking, .working:
            return AskingPanelContent(
                title: DeleteTestInvoice.question(number: number),
                says: DeleteTestInvoice.consequence,
                actions: [
                    .init(id: Press.keep.rawValue, word: "Keep it", look: .quiet),
                    .init(id: Press.delete.rawValue, word: "Delete it", look: .destructive),
                ], underTitle: 16)
        case .said(let sentence):
            return AskingPanelContent(
                title: nil, says: sentence,
                actions: [.init(id: Press.close.rawValue, word: "Close", look: .quiet)])
        }
    }

    /// Whether Escape closes the panel. Not while the press is with the writer,
    /// whose answer has to have somewhere to be said.
    var escapes: Bool {
        step != .working
    }

    /// What Escape presses: the word that leaves things as they are.
    var wayOut: Press {
        if case .said = step { return .close }
        return .keep
    }

    mutating func press(_ press: Press) -> Effect {
        switch (step, press) {
        case (.asking, .keep), (.said, .close):
            return .close
        case (.asking, .delete):
            step = .working
            return .write
        // A word the panel is not showing, or any word while the writer works.
        case (.asking, .close), (.said, _), (.working, _):
            return .nothing
        }
    }

    mutating func finished(_ outcome: DeleteTestInvoice.Outcome) -> Finish {
        switch outcome {
        case .deleted(let said):
            return .leave(saying: said)
        case .refused(let sentence):
            step = .said(sentence)
            return .stay
        }
    }
}
