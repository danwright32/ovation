// ovation#951 and ovation#952, PRD 11a to 11h. What the invoice screen does with
// the correction waiting on its invoice, and the words its foot carries for one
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
/// accepted offers nothing: its charges reach the invoice with nothing to press.
///
/// A WORD NOBODY CAN USE IS NOT DRAWN, so each is left out where nothing is behind
/// it.
struct CorrectionFootWords: View {
    let foot: InvoiceScreenPresenter.Correcting.Foot?
    let controls: InvoiceScreenView.CorrectionControls

    static let review = "Review"
    static let discard = "Discard correction"
    static let wentOut = "It went out"
    static let didNotGoOut = "It did not go out"

    var body: some View {
        switch foot {
        case .review?:
            quiet(Self.discard, press: controls.askToDiscard)
            if let review = controls.review {
                ActionWord(word: Self.review, size: 14, press: review, notYet: nil)
            }
        case .unsettled?:
            if let ask = controls.askDidNotGoOut { quiet(Self.didNotGoOut, press: ask) }
            if let ask = controls.askWentOut {
                ActionWord(word: Self.wentOut, size: 14, press: ask, notYet: nil)
            }
        case .accepted?, nil:
            EmptyView()
        }
    }

    private func quiet(_ word: String, press: @escaping () -> Void) -> some View {
        Button(word, action: press)
            .buttonStyle(WholeTarget())
            .font(.system(size: 13))
            .foregroundStyle(OvationPalette.quiet)
    }
}
