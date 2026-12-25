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
    /// a draft's lines, times and dates are. `changed` names what a save that failed
    /// was a change to.
    static func sentence(for error: any Error, changed: String = "the correction") -> String {
        switch error {
        case let refusal as CorrectionRefusal: return refusal.sentence
        case let refusal as InvoiceChargesRefusal: return refusal.sentence
        case let refusal as InvoiceLineRefusal: return refusal.sentence
        case let refusal as InvoiceDueDateRefusal: return refusal.sentence
        case let refusal as ShootTimesRefusal: return refusal.sentence
        default: return "That change to \(changed) could not be saved: \(error)"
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

    /// The question Review's refusal is said under (D11).
    static func sendQuestion(number: Int64?) -> String {
        number.map { "Send the correction to invoice \($0)?" } ?? "Send the correction to this invoice?"
    }

    /// What It went out asks, of a correction Gmail never answered about.
    static func wentOutQuestion(number: Int64?) -> String {
        number.map { "Count the correction to invoice \($0)?" } ?? "Count the correction to this invoice?"
    }

    /// What counting it changes, from what the correction comes to against the
    /// money on the invoice. Nil where it has no price, and no figure is said.
    static func wentOutConsequence(total: String?, owed: String?, held: String?) -> String? {
        guard let total else { return nil }
        if let held {
            return "Its total becomes \(total), with nothing outstanding, "
                + "and \(held) of what was paid becomes money held for the client."
        }
        return "Its total becomes \(total), with \(owed ?? "nothing") outstanding."
    }

    static let didNotGoOutQuestion = "Put the correction back to unsent?"
    static let didNotGoOutConsequence = "If it did reach the client, sending it again sends them a second copy."
}

/// The asking panel for a correction, from the press that opens it to the panel
/// closing: Discard correction's question, Remove's question about one shoot, the
/// two answers about a send Gmail never answered, or why a correction is not
/// discarded or sent. Remove on a draft's shoot asks through it too (ovation#1053),
/// with a third answer where the shoot came from a booking. A value the shell
/// holds and a test can drive without a screen.
///
/// A REFUSAL KEEPS THE QUESTION IT ANSWERS ABOVE IT, with only Close
/// (`docs/design/settled/edit-and-resend.html` D10), so the sentence is read
/// as the answer to what was pressed.
struct CorrectionAsking: Equatable {

    enum Step: Equatable {
        /// The question, with its answers.
        case asking
        /// The answer is with the writer.
        case working
        /// Why nothing was changed, with only Close.
        case refused(String)
    }

    /// What a word in the panel means, which is also its action's id.
    enum Press: String {
        case keep
        case discard
        case close
        case wentOut
        case didNotGoOut
        case markUnsent
        case removeShoot
        case billOnItsOwn
        case neverBill
    }

    /// What a press asks the shell to do.
    enum Effect: Equatable {
        case nothing
        case close
        case discard
        case wentOut
        case didNotGoOut
        case markUnsent
        /// Remove the shoot, by the id the correction's or the draft's charges carry
        /// for it.
        case removeShoot(UUID)
        /// Take a draft's booked shoot off, with this answer about its booking.
        case bookedShoot(UUID, BookedShootAnswer)
    }

    /// What the panel is asking about, which decides the panel's words and what
    /// each one does.
    enum About: Equatable {
        case discarding
        /// Review of a correction that cannot be sent, which is only ever its refusal.
        case sending
        /// It went out, of a send Gmail never answered.
        case countingItAsSent
        /// It did not go out, of the same.
        case puttingItBackToUnsent
        case markingTheInvoiceUnsent
        /// Remove at the end of one shoot's row (D24, D25).
        case removingShoot(UUID)
        /// Remove at the end of a draft's shoot that came from a booking (D29, D30).
        case removingBookedShoot(UUID)
    }

    /// What the shell does once the writer has answered.
    enum Finish: Equatable {
        /// The panel stays, saying why nothing was changed.
        case stay
        case close
    }

    let invoice: PersistentIdentifier
    /// The question, which stays the panel's heading at every step.
    let question: String
    /// What the answer changes, said under the question while it is asked.
    let consequence: String?
    var about = About.discarding
    /// Whether the question is about a draft, whose answer the draft's writer makes.
    var onADraft = false
    private(set) var step: Step

    /// Discard correction, opened on the question, or on the refusal where the
    /// screen already knows of one, so a correction that cannot be discarded is
    /// never asked a question whose answer would be refused.
    static func discard(_ invoice: PersistentIdentifier, question: String, consequence: String,
                        refusal: String?) -> CorrectionAsking {
        CorrectionAsking(invoice: invoice, question: question, consequence: consequence,
                         step: refusal.map(Step.refused) ?? .asking)
    }

    /// Review of a correction that cannot be sent (D11): the refusing rule's
    /// sentence under the question it answers, with only Close.
    static func cannotBeSent(_ invoice: PersistentIdentifier, question: String, refusal: String) -> CorrectionAsking {
        CorrectionAsking(invoice: invoice, question: question,
                         consequence: nil, about: .sending, step: .refused(refusal))
    }

    /// It went out, asked before the correction is counted as the invoice.
    static func wentOut(_ invoice: PersistentIdentifier, question: String, consequence: String?) -> CorrectionAsking {
        CorrectionAsking(invoice: invoice, question: question,
                         consequence: consequence, about: .countingItAsSent, step: .asking)
    }

    /// Remove at the end of a shoot's row, asked before that shoot and every line
    /// it prices come off the correction.
    static func removeShoot(_ invoice: PersistentIdentifier, shoot: UUID, question: String,
                            consequence: String) -> CorrectionAsking {
        CorrectionAsking(invoice: invoice, question: question, consequence: consequence,
                         about: .removingShoot(shoot), step: .asking)
    }

    /// Remove at the end of a draft's shoot row (D29, D30, D33): asked with Keep it
    /// and Remove the shoot, or, where the shoot came from a booking, with what
    /// happens to the booking in place of a plain Remove.
    static func removeDraftShoot(_ invoice: PersistentIdentifier, shoot: UUID, question: String,
                                 consequence: String, booked: Bool) -> CorrectionAsking {
        CorrectionAsking(invoice: invoice, question: question, consequence: consequence,
                         about: booked ? .removingBookedShoot(shoot) : .removingShoot(shoot),
                         onADraft: true, step: .asking)
    }

    /// It did not go out, asked before the correction goes back to unsent.
    static func didNotGoOut(_ invoice: PersistentIdentifier) -> CorrectionAsking {
        CorrectionAsking(invoice: invoice, question: CorrectInvoice.didNotGoOutQuestion,
                         consequence: CorrectInvoice.didNotGoOutConsequence,
                         about: .puttingItBackToUnsent, step: .asking)
    }

    static func markUnsent(_ invoice: PersistentIdentifier, number: Int64?) -> CorrectionAsking {
        CorrectionAsking(invoice: invoice, question: "\(InvoiceScreenView.markUnsent)?",
                         consequence: SendSettler.confirmation(number: number),
                         about: .markingTheInvoiceUnsent, step: .asking)
    }

    var nameWithNoCorrection: String? {
        if about == .markingTheInvoiceUnsent { return InvoiceScreenView.markUnsent }
        return onADraft ? "Remove shoot" : nil
    }

    private var goAhead: [AskingPanelContent.Action] {
        switch about {
        case .discarding: return [.init(id: Press.discard.rawValue, word: "Discard it", look: .destructive)]
        case .countingItAsSent: return [.init(id: Press.wentOut.rawValue, word: "It went out", look: .accent)]
        case .puttingItBackToUnsent:
            return [.init(id: Press.didNotGoOut.rawValue, word: "It did not go out", look: .accent)]
        case .markingTheInvoiceUnsent:
            return [.init(id: Press.markUnsent.rawValue, word: InvoiceScreenView.markUnsent, look: .destructive)]
        case .removingShoot:
            return [.init(id: Press.removeShoot.rawValue, word: "Remove the shoot", look: .destructive)]
        case .removingBookedShoot:
            return [.init(id: Press.billOnItsOwn.rawValue, word: "Bill it on its own invoice", look: .quiet),
                    .init(id: Press.neverBill.rawValue, word: "Never bill it", look: .destructive)]
        case .sending: return []
        }
    }

    /// The word that leaves things as they are.
    private var stayWord: String {
        switch about {
        case .discarding: return "Keep editing"
        case .removingShoot, .removingBookedShoot: return "Keep it"
        case .sending, .countingItAsSent, .puttingItBackToUnsent, .markingTheInvoiceUnsent: return "Cancel"
        }
    }

    var panel: AskingPanelContent {
        switch step {
        case .asking, .working:
            let stay = AskingPanelContent.Action(id: Press.keep.rawValue, word: stayWord, look: .quiet)
            return AskingPanelContent(title: question, says: consequence, actions: [stay] + goAhead)
        case .refused(let sentence):
            return AskingPanelContent(
                title: question, says: sentence,
                actions: [.init(id: Press.close.rawValue, word: "Close", look: .accent)])
        }
    }

    /// Whether Escape closes the panel. Not while the write is with the writer,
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
        case (.asking, .discard) where about == .discarding:
            step = .working
            return .discard
        case (.asking, .wentOut) where about == .countingItAsSent:
            step = .working
            return .wentOut
        case (.asking, .didNotGoOut) where about == .puttingItBackToUnsent:
            step = .working
            return .didNotGoOut
        case (.asking, .markUnsent) where about == .markingTheInvoiceUnsent:
            step = .working
            return .markUnsent
        case (.asking, .removeShoot):
            guard case .removingShoot(let shoot) = about else { return .nothing }
            step = .working
            return .removeShoot(shoot)
        case (.asking, .billOnItsOwn), (.asking, .neverBill):
            guard case .removingBookedShoot(let shoot) = about else { return .nothing }
            step = .working
            return .bookedShoot(shoot, press == .neverBill ? .neverBill : .billOnItsOwn)
        // A word the panel is not showing, or any word while the writer works.
        case (.asking, _), (.refused, _), (.working, _):
            return .nothing
        }
    }

    /// - Parameter refusal: why the writer changed nothing, or nil where it did.
    mutating func finished(refusal: String?) -> Finish {
        guard let refusal else { return .close }
        step = .refused(refusal)
        return .stay
    }
}
