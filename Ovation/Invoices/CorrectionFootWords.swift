// ovation#951, ovation#952 and ovation#1053, PRD 11a to 11h and 11r. What the
// invoice screen does with the correction waiting on its invoice and with a
// draft's lines and shoots, which are changed by the correction's rules, and the
// words its foot carries for a correction
// (`docs/design/settled/edit-and-resend.html`, D4 and the unsettled send).
import SwiftUI

extension InvoiceScreenView {

    /// What this screen does with the correction waiting on its invoice.
    struct CorrectionControls {
        /// One change to the correction, which the shell writes and reads back.
        var change: (CorrectionChange) -> Void
        /// Discard correction, which asks before anything is discarded.
        var askToDiscard: () -> Void
        /// Review, which opens the corrected page for sending or says why it
        /// cannot be sent. Nil where this launch cannot review.
        var review: (() -> Void)?
        /// The two answers about a send Gmail never answered, each of which asks
        /// before anything changes. Nil where this launch cannot record one.
        var askWentOut: (() -> Void)?
        var askDidNotGoOut: (() -> Void)?
        /// Remove at the end of a shoot's row, which asks before the shoot comes
        /// off (ovation#992). Nil where nothing can ask.
        var askToRemoveShoot: ((InvoiceScreenPresenter.Correcting.ShootDay) -> Void)? = nil
        /// Where Gmail accepted it and its charges are not on the invoice: how the
        /// last try at putting them on went, or nil before any, and Try again,
        /// nil where nothing can try (ovation#1018).
        var applying: AcceptedApplyState? = nil
        var tryAgain: (() -> Void)? = nil
    }

    /// What this screen does with a draft's lines and shoots (ovation#1053, PRD 11r),
    /// through the correction's own controls.
    struct DraftControls {
        /// One change to the draft, by the rule a correction is changed by, which
        /// the shell writes and reads back.
        var change: (CorrectionChange) -> Void
        /// Remove at the end of a shoot's row, by the shoot's id, which asks before
        /// the shoot comes off.
        var askToRemoveShoot: (UUID, InvoiceScreenPresenter.ShootRemoval) -> Void
    }
}

/// The words at the foot of an invoice a correction waits on.
///
/// THE ACTION THE FOOT IS FOR IS LAST AND THE QUIET WORD BEFORE IT, as on every
/// other foot. Not sent, that is Discard correction and Review. A send Gmail never
/// answered offers only Dan's two answers, in the same two places. One Gmail
/// accepted offers nothing here: Try again is in the band (PRD 11m).
///
/// A WORD NOBODY CAN USE IS NOT DRAWN, so each is left out where nothing is behind
/// it.
struct CorrectionFootWords: View {
    let foot: InvoiceScreenPresenter.Correcting.Foot?
    let controls: InvoiceScreenView.CorrectionControls
    let onceTyped: (() -> Void) -> Void

    nonisolated static let review = "Review"
    static let discard = "Discard correction"
    static let wentOut = "It went out"
    static let didNotGoOut = "It did not go out"

    var body: some View {
        switch foot {
        case .review?:
            quiet(Self.discard, press: controls.askToDiscard)
            if let review = controls.review {
                ActionWord(word: Self.review, style: .prominentAction, press: { onceTyped(review) }, treatment: .main)
            }
        case .unsettled?:
            if let ask = controls.askDidNotGoOut { quiet(Self.didNotGoOut, press: ask) }
            if let ask = controls.askWentOut {
                ActionWord(word: Self.wentOut, style: .prominentAction, press: ask, treatment: .main)
            }
        case .accepted?, nil:
            EmptyView()
        }
    }

    private func quiet(_ word: String, press: @escaping () -> Void) -> some View {
        Button(word, action: press)
            .buttonStyle(WholeTarget())
            .typeFace(.body)
            .foregroundStyle(OvationPalette.quiet)
    }
}

/// Try again, in the band of a correction Gmail accepted whose charges are not on
/// the invoice (ovation#1018, PRD 11m).
///
/// ONLY ONCE A TRY HAS FAILED. While one runs the band says so with nothing to
/// press (PRD 11n), so a second press cannot start a second try.
struct CorrectionTryAgain: View {
    let correcting: InvoiceScreenPresenter.Correcting
    let controls: InvoiceScreenView.CorrectionControls?

    static let word = "Try again"

    var body: some View {
        if correcting.accepted != nil, case .failed? = controls?.applying, let tryAgain = controls?.tryAgain {
            ActionWord(word: Self.word, style: .body, press: tryAgain, treatment: .heldBack)
                .fixedSize()
        }
    }
}
