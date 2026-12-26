// ovation#47, PRD 13 and 13a. Cancelling a numbered invoice on screen: what the
// asking panel says at each step, and the one place its answers reach
// `InvoiceCloser`, the deposit panel's cancel on a draft never sent included.
//
// THE QUESTION IS SHORT AND SAYS NOTHING ELSE (Dan, in `docs/design/settled/
// cancel-invoice.html` D1): "Cancel invoice 1042?" with Keep it, Cancel it, and
// Cancel and redraft, in that order. No shoot, no client, no consequence.
//
// A REFUSAL IS SAID IN THE SAME PANEL, IN THE WRITER'S OWN SENTENCE, WITH ONLY
// CLOSE (D4). The screen knows before it asks whether a sent invoice carries money or
// belongs to a filed year, so such an invoice is never asked a question the answer
// to which would be refused. A numbered draft never sent that holds a deposit is
// asked in the deposit panel instead, which takes an answer about the money. The
// writer still decides: what it refuses when the press arrives is said the same way.
//
// NOTHING IS DRAWN WHILE THE WRITER WORKS (D5). The panel goes on showing the
// question, and is deaf to a second press, so one press is one cancellation.
import Foundation
import SwiftData

enum CancelInvoice {

    /// The reason stored with every cancellation made from the invoice screen. The
    /// screen asks for none, and the record of a cancellation carries one.
    static let reason = "Cancelled from the invoice screen"

    /// Which of the panel's two answers was pressed, or the deposit panel's cancel
    /// on a numbered draft never sent, with its answer about the money.
    enum Choice: Equatable, Sendable {
        case cancel
        case cancelAndRedraft
        case cancelSettlingTheDeposit(CancelledInvoiceMoney?)
    }

    enum Outcome: Equatable, Sendable {
        case cancelled
        /// Cancelled, and this is the draft that replaces it.
        case redrafted(PersistentIdentifier)
        /// Nothing was written, and this is why.
        case refused(String)

        var refusal: String? {
            if case .refused(let sentence) = self { return sentence }
            return nil
        }
    }

    /// What the panel says once an invoice has been cancelled.
    static func saidWhenCancelled(number: Int64?) -> String {
        number.map { "Invoice \($0) canceled." } ?? "Invoice canceled."
    }

    /// What the panel asks. Every invoice it asks about has a number; one read without it
    /// is still asked about, in the menu entry's own words.
    static func question(number: Int64?) -> String {
        number.map { "Cancel invoice \($0)?" } ?? "Cancel this invoice?"
    }

    /// Cancels, or cancels and redrafts, and answers with what happened.
    ///
    /// THE DAY AND THE YEAR BOTH COME FROM `now`, which the app reads at its own
    /// edge, so a test can cancel across a year end.
    ///
    /// A REFUSAL IS AN ANSWER, in the writer's own sentence, and so is a save that
    /// failed: the panel has to be able to say either, so nothing is thrown past it.
    static func run(_ choice: Choice, on invoice: PersistentIdentifier,
                    container: ModelContainer, now: Date,
                    foundNotRecorded: @escaping SendFound) async -> Outcome {
        let closer = InvoiceCloser(modelContainer: container)
        let today = BusinessDate.stamping(now)
        do {
            switch choice {
            case .cancel:
                try await closer.cancel(invoice, reason: reason, on: today, now: now,
                                        foundNotRecorded: foundNotRecorded)
                return .cancelled
            case .cancelSettlingTheDeposit(let money):
                try await closer.cancel(invoice, reason: reason, money: money, on: today, now: now,
                                        foundNotRecorded: foundNotRecorded)
                return .cancelled
            case .cancelAndRedraft:
                let draft = try await closer.cancelAndRedraft(invoice, reason: reason,
                                                              on: today, now: now,
                                                              foundNotRecorded: foundNotRecorded)
                return .redrafted(draft)
            }
        } catch let refusal as CancellationRefusal {
            return .refused(refusal.sentence)
        } catch {
            return .refused("That invoice could not be canceled: \(error)")
        }
    }
}

/// The asking panel for one cancellation, from the press on the menu entry to the
/// panel closing. A value the shell holds and a test can drive without a screen.
struct CancelInvoiceAsking: Equatable {

    enum Step: Equatable {
        /// The question, with its three answers.
        case asking
        /// A press is with the writer.
        case working
        /// Something to read, with only Close: a refusal, or what was done.
        case said(String)
    }

    /// What a word in the panel means, which is also its action's id.
    enum Press: String {
        case keep
        case cancel
        case redraft
        case close
    }

    /// What a press asks the shell to do.
    enum Effect: Equatable {
        case nothing
        case close
        case write(CancelInvoice.Choice)
    }

    /// What the shell does once the writer has answered.
    enum Finish: Equatable {
        /// The panel stays, saying what happened.
        case stay
        /// The panel closes and this draft opens.
        case open(PersistentIdentifier)
    }

    let invoice: PersistentIdentifier
    let number: Int64?
    private(set) var step: Step
    /// Whether the refusal the panel opened on is said under the question, with
    /// Close as the word the panel is for. Only a refusal for a correction on
    /// the invoice is drawn so (`docs/design/settled/edit-and-resend.html` D10).
    private let opensOnARefusalUnderTheQuestion: Bool

    /// - Parameter refusal: why this invoice may not be cancelled, where that is
    ///   already known, and then the panel opens on it rather than on the question.
    /// - Parameter refusalKeepsTheQuestion: whether that refusal is said under the
    ///   question it answers.
    init(invoice: PersistentIdentifier, number: Int64?, refusal: String?,
         refusalKeepsTheQuestion: Bool = false) {
        self.invoice = invoice
        self.number = number
        step = refusal.map(Step.said) ?? .asking
        opensOnARefusalUnderTheQuestion = refusal != nil && refusalKeepsTheQuestion
    }

    var panel: AskingPanelContent {
        switch step {
        case .asking, .working:
            return AskingPanelContent(
                title: CancelInvoice.question(number: number), says: nil,
                actions: [
                    .init(id: Press.keep.rawValue, word: "Keep it", look: .quiet),
                    .init(id: Press.cancel.rawValue, word: "Cancel it", look: .destructive),
                    .init(id: Press.redraft.rawValue, word: "Cancel and redraft", look: .accent),
                ], underTitle: 16)
        case .said(let sentence):
            return AskingPanelContent(
                title: opensOnARefusalUnderTheQuestion ? CancelInvoice.question(number: number) : nil,
                says: sentence,
                actions: [.init(id: Press.close.rawValue, word: "Close",
                                look: opensOnARefusalUnderTheQuestion ? .accent : .quiet)])
        }
    }

    /// Whether Escape closes the panel. Not while a press is with the writer, whose
    /// answer has to have somewhere to be said.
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
        case (.asking, .cancel):
            step = .working
            return .write(.cancel)
        case (.asking, .redraft):
            step = .working
            return .write(.cancelAndRedraft)
        // A word the panel is not showing, or any word while the writer works.
        case (.asking, .close), (.said, _), (.working, _):
            return .nothing
        }
    }

    mutating func finished(_ outcome: CancelInvoice.Outcome) -> Finish {
        switch outcome {
        case .cancelled:
            step = .said(CancelInvoice.saidWhenCancelled(number: number))
            return .stay
        case .refused(let sentence):
            step = .said(sentence)
            return .stay
        case .redrafted(let draft):
            return .open(draft)
        }
    }
}
