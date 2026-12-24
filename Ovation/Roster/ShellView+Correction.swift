// Correcting a sent invoice from the invoice screen (ovation#951, ovation#952): the
// changes to a waiting correction, its asking panel, Review, and Dan's two answers
// about a send Gmail never answered. A draft's lines and shoots are changed through
// the same controls and panel (ovation#1053).
import SwiftData
import SwiftUI

extension ShellView {

    /// One change to the correction, written and then read back, so the band, the
    /// lines, the money block and the foot change together or not at all.
    ///
    /// A REFUSAL IS SAID WHERE THE CHANGE WAS ASKED FOR: a date's or a written
    /// line's in the panel it was typed in while that is open, a line added under
    /// the table, and anything else in the head.
    @discardableResult
    func corrected(_ invoice: PersistentIdentifier, _ change: CorrectionChange) async -> String? {
        guard let write = writeCorrection else { return nil }
        if let panel = Self.panelWaiting(on: change), !goesOut(panel, on: invoice) { return nil }
        let refusal = await write(invoice, change)
        landed(on: invoice) { held in
            switch change {
            case .dueDate: held.dateAnswered(refusal)
            case .shootDay: held.dateAnswered(refusal, fromTheHead: true)
            case .line, .hourlyLine, .removeLine: held.panelAnswered(\.line, refusal)
            case .addLine: held.linesAnswered(refusal)
            case .open, .startTime, .endTime, .removeShoot, .discard: held.headAnswered(refusal)
            }
            if held.presenter?.correction != nil {
                held.payingIsOpen = false
                held.refusedPayment = nil
            }
        }
        return refusal
    }

    /// The panel a change is asked from, which waits on its answer, or nil where it
    /// is asked from none. EVERY CASE IS NAMED, so a new change is placed here.
    static func panelWaiting(on change: CorrectionChange)
        -> WritableKeyPath<InvoiceScreenView.Waiting, PanelAnswer>? {
        switch change {
        case .dueDate, .shootDay: return \.date
        case .line, .hourlyLine, .removeLine: return \.line
        case .open, .startTime, .endTime, .addLine, .removeShoot, .discard: return nil
        }
    }

    /// What the screen does with the correction waiting on the invoice it shows, or
    /// nil where none waits or this launch cannot write one.
    ///
    /// EVERY PANEL IS BUILT FROM WHAT THE SCREEN IS SHOWING, so the question names
    /// the figures Dan is looking at when he presses.
    func correctionControls(for held: OnScreen) -> InvoiceScreenView.CorrectionControls? {
        guard writeCorrection != nil, let facts = held.presenter?.correction else { return nil }
        let invoice = held.id
        var controls = InvoiceScreenView.CorrectionControls(
            change: { change in
                switch change {
                case .startTime, .endTime:
                    timesBeingSaved.save(on: invoice) { await corrected(invoice, change) }
                default:
                    Task { await corrected(invoice, change) }
                }
            },
            askToDiscard: {
                // Opened on the refusal where the screen already knows the
                // correction may not be discarded.
                askAboutTheCorrection(.discard(invoice, question: facts.discardQuestion,
                                               consequence: facts.discardConsequence,
                                               refusal: facts.whyNotDiscarded))
            },
            askToRemoveShoot: { day in
                guard let removal = day.removal else { return }
                askAboutTheCorrection(.removeShoot(invoice, shoot: day.shoot, question: removal.question,
                                                   consequence: removal.consequence))
            })
        if case .accepted = facts.foot {
            controls.applying = held.acceptedApply
            if applyAccepted != nil { controls.tryAgain = { applyTheAcceptedCorrection(pressed: true) } }
        }
        guard reviewer != nil else { return controls }
        controls.review = {
            // WHY IT CANNOT BE SENT IS SAID UNDER THE QUESTION, with only Close,
            // before any sheet opens over the correction.
            review(invoice, correction: true) { refusal in
                askAboutTheCorrection(.cannotBeSent(invoice, question: facts.sendQuestion, refusal: refusal))
            }
        }
        if case .unsettled(let consequence) = facts.foot {
            controls.askWentOut = {
                askAboutTheCorrection(.wentOut(invoice, question: facts.wentOutQuestion,
                                               consequence: consequence))
            }
            controls.askDidNotGoOut = { askAboutTheCorrection(.didNotGoOut(invoice)) }
        }
        return controls
    }

    func markUnsentControl(for held: OnScreen) -> (() -> Void)? {
        guard reviewer != nil, case .lost(let lost)? = held.presenter?.firstSend else { return nil }
        return { askAboutTheCorrection(.markUnsent(held.id, number: lost.number)) }
    }

    func draftControls(for held: OnScreen) -> InvoiceScreenView.DraftControls? {
        guard writeDraft != nil, let screen = held.presenter, screen.correction == nil, screen.mayEdit
        else { return nil }
        let invoice = held.id
        return InvoiceScreenView.DraftControls(
            change: { change in Task { await drafted(invoice, .charges(change)) } },
            askToRemoveShoot: { shoot, removal in
                askAboutTheCorrection(.removeDraftShoot(invoice, shoot: shoot, question: removal.question,
                                                        consequence: removal.consequence,
                                                        booked: removal.asksAboutItsBooking))
            })
    }

    /// One change to the draft, written and read back. A written line's refusal is
    /// said in its panel and a shoot day's in its date panel, each of which closes
    /// on the answer, as a correction's is.
    private func drafted(_ invoice: PersistentIdentifier, _ change: DraftChange) async {
        guard let write = writeDraft else { return }
        var panel: WritableKeyPath<InvoiceScreenView.Waiting, PanelAnswer>?
        if case .charges(let charges) = change { panel = Self.panelWaiting(on: charges) }
        if let panel, !goesOut(panel, on: invoice) { return }
        let refusal = await write(invoice, change)
        landed(on: invoice) { held in
            if panel == \InvoiceScreenView.Waiting.date {
                held.dateAnswered(refusal, fromTheHead: true)
            } else if let panel {
                held.panelAnswered(panel, refusal)
            } else {
                held.linesAnswered(refusal)
            }
        }
    }

    /// Puts on the charges of a correction Gmail accepted, where the invoice on
    /// screen holds one whose charges are not on it (ovation#1018, PRD 11m and 11n):
    /// by itself once each time the invoice is opened, and again at Try again.
    ///
    /// ONE TRY AT A TIME FROM THIS SCREEN, and the writer is safe to run beside
    /// any other, the launch's pass included, since it reads the store's own
    /// record of what is applied under the money write gate.
    func applyTheAcceptedCorrection(pressed: Bool = false) {
        guard let held = onScreen, let applyAccepted, held.presenter?.correction?.foot == .accepted,
              held.acceptedApply != .trying, pressed || !held.acceptedApplyTried else { return }
        let invoice = held.id
        onScreen?.acceptedApplyTried = true
        onScreen?.acceptedApply = .trying
        Task {
            let outcome = await applyAccepted(invoice)
            landed(on: invoice) { held in
                switch outcome {
                case .applied: held.acceptedApply = nil
                case .failed(let why, let at): held.acceptedApply = .failed(why, at: at)
                }
            }
        }
    }

    /// Opens a correction's panel over the invoice it is about. The screen asks one
    /// thing at a time, so nothing opens over the cancel panel, the delete test
    /// invoice panel or another invoice.
    private func askAboutTheCorrection(_ asking: CorrectionAsking) {
        guard let held = onScreen, held.id == asking.invoice,
              held.cancelAsking == nil, held.testDeletionAsking == nil else { return }
        onScreen?.correctionAsking = asking
    }

    func pressedTheCorrectionPanel(_ press: CorrectionAsking.Press) {
        guard var asking = onScreen?.correctionAsking else { return }
        let effect = asking.press(press)
        switch effect {
        case .nothing:
            onScreen?.correctionAsking = asking
        case .close:
            onScreen?.correctionAsking = nil
        case .discard, .wentOut, .didNotGoOut, .markUnsent, .removeShoot, .bookedShoot:
            onScreen?.correctionAsking = asking
            Task { await answeredTheCorrectionPanel(of: asking, effect) }
        }
    }

    /// Does what the panel's word asked, then re-reads the invoice, so the screen
    /// shows what the answer left or stays on the panel saying why nothing changed.
    /// A question about a draft is answered by the draft's writer.
    private func answeredTheCorrectionPanel(of asked: CorrectionAsking,
                                            _ effect: CorrectionAsking.Effect) async {
        let invoice = asked.invoice
        let refusal: String?
        switch effect {
        case .wentOut:
            guard let reviewer else { return }
            refusal = await reviewer.correctionWentOut(invoice)
        case .didNotGoOut:
            guard let reviewer else { return }
            refusal = await reviewer.correctionDidNotGoOut(invoice)
        case .markUnsent:
            guard let reviewer else { return }
            refusal = await reviewer.markNotSent(invoice)
        case .discard:
            guard let write = writeCorrection else { return }
            refusal = await write(invoice, .discard)
        case .removeShoot(let shoot) where asked.onADraft:
            guard let write = writeDraft else { return }
            refusal = await write(invoice, .charges(.removeShoot(shoot)))
        case .removeShoot(let shoot):
            guard let write = writeCorrection else { return }
            refusal = await write(invoice, .removeShoot(shoot))
        case .bookedShoot(let shoot, let answer):
            guard let write = writeDraft else { return }
            refusal = await write(invoice, .bookedShoot(shoot, answer))
        case .nothing, .close:
            return
        }
        guard var asking = onScreen?.correctionAsking, asking.invoice == invoice else {
            // The panel is gone, so there is nowhere to say it; the screen still
            // has to stop describing the invoice as it was.
            landed(on: invoice) { $0.refusedWrite = refusal }
            return
        }
        switch asking.finished(refusal: refusal) {
        case .stay:
            landed(on: invoice) { $0.correctionAsking = asking }
        case .close:
            landed(on: invoice) { $0.correctionAsking = nil }
        }
    }
}
