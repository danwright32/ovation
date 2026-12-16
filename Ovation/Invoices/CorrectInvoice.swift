// ovation#951, PRD 11a to 11e. Correcting the sent invoice on screen: the one place
// the screen's changes reach `InvoiceCorrector`, and what its asking panel says.
//
// A REFUSAL IS AN ANSWER, in the sentence of the rule that refused, and so is a
// save that failed: the screen has to be able to say either where the change was
// asked for, so nothing is thrown past it.
import Foundation
import SwiftData

enum CorrectInvoice {

    /// Makes one change to the correction of `invoice` and answers with nil, or
    /// with why nothing was changed.
    ///
    /// THE DAY COMES FROM `now`, which the app reads at its own edge, so a test can
    /// open a correction on a day of its choosing.
    static func run(_ change: CorrectionChange, on invoice: PersistentIdentifier,
                    container: ModelContainer, now: Date) async -> String? {
        do {
            try await InvoiceCorrector(modelContainer: container)
                .make(change, on: invoice, day: .stamping(now))
            return nil
        } catch {
            return sentence(for: error)
        }
    }

    /// What the screen says for a change that was not made: the refusing rule's own
    /// sentence, whichever rule it was, since a correction is changed by the rules
    /// a draft's lines, times and dates are.
    static func sentence(for error: any Error) -> String {
        switch error {
        case let refusal as CorrectionRefusal: return refusal.sentence
        case let refusal as InvoiceChargesRefusal: return refusal.sentence
        case let refusal as InvoiceLineRefusal: return refusal.sentence
        case let refusal as InvoiceDueDateRefusal: return refusal.sentence
        case let refusal as ShootTimesRefusal: return refusal.sentence
        default: return "That change to the correction could not be saved: \(error)"
        }
    }

    // MARK: what the asking panel says

    /// What Discard correction asks. Every sent invoice has a number; one read
    /// without it is still asked about.
    static func discardQuestion(number: Int64?) -> String {
        number.map { "Discard the correction to invoice \($0)?" }
            ?? "Discard the correction to this invoice?"
    }

    /// What discarding leaves: the invoice as the client has it, for the total they
    /// were sent. With no price, nil, and no figure is said.
    static func discardConsequence(number: Int64?, total: String?) -> String {
        "\(number.map { "Invoice \($0)" } ?? "This invoice") stays as the client has it"
            + (total.map { ", for \($0)." } ?? ".")
    }
}

/// The asking panel for a correction, from the press that opens it to the panel
/// closing: Discard correction's question, or why a correction is not discarded. A
/// value the shell holds and a test can drive without a screen.
///
/// A REFUSAL KEEPS THE QUESTION IT ANSWERS ABOVE IT, with only Close
/// (`docs/design/settled/edit-and-resend.html` D10), so the sentence is read
/// as the answer to what was pressed.
struct CorrectionAsking: Equatable {

    enum Step: Equatable {
        /// Discard correction's question, with its two answers.
        case asking
        /// The discard is with the writer.
        case working
        /// Why nothing was discarded, with only Close.
        case refused(String)
    }

    /// What a word in the panel means, which is also its action's id.
    enum Press: String {
        case keep
        case discard
        case close
    }

    /// What a press asks the shell to do.
    enum Effect: Equatable {
        case nothing
        case close
        case discard
    }

    /// What the shell does once the writer has answered.
    enum Finish: Equatable {
        /// The panel stays, saying why nothing was discarded.
        case stay
        case close
    }

    let invoice: PersistentIdentifier
    /// The question, which stays the panel's heading at every step.
    let question: String
    /// What discarding leaves, said under the question while it is asked.
    let consequence: String?
    private(set) var step: Step

    /// Discard correction, opened on the question, or on the refusal where the
    /// screen already knows of one, so a correction that cannot be discarded is
    /// never asked a question whose answer would be refused.
    static func discard(_ invoice: PersistentIdentifier, question: String, consequence: String,
                        refusal: String?) -> CorrectionAsking {
        CorrectionAsking(invoice: invoice, question: question, consequence: consequence,
                         step: refusal.map(Step.refused) ?? .asking)
    }

    var panel: AskingPanelContent {
        switch step {
        case .asking, .working:
            return AskingPanelContent(
                title: question, says: consequence,
                actions: [
                    .init(id: Press.keep.rawValue, word: "Keep editing", look: .quiet),
                    .init(id: Press.discard.rawValue, word: "Discard it", look: .destructive),
                ])
        case .refused(let sentence):
            return AskingPanelContent(
                title: question, says: sentence,
                actions: [.init(id: Press.close.rawValue, word: "Close", look: .accent)])
        }
    }

    /// Whether Escape closes the panel. Not while the discard is with the writer,
    /// whose answer has to have somewhere to be said.
    var escapes: Bool {
        step != .working
    }

    /// What Escape presses: the word that leaves things as they are.
    var wayOut: Press {
        if case .refused = step { return .close }
        return .keep
    }

    mutating func press(_ press: Press) -> Effect {
        switch (step, press) {
        case (.asking, .keep), (.refused, .close):
            return .close
        case (.asking, .discard):
            step = .working
            return .discard
        // A word the panel is not showing, or any word while the writer works.
        case (.asking, .close), (.refused, _), (.working, _):
            return .nothing
        }
    }

    /// - Parameter refusal: why the writer discarded nothing, or nil where it did.
    mutating func finished(refusal: String?) -> Finish {
        guard let refusal else { return .close }
        step = .refused(refusal)
        return .stay
    }
}
