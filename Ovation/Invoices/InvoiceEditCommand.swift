// ovation#457, PRD 5.4a. What the Edit menu offers about the invoice on screen.
//
// WHY A MENU NEEDS AN OBJECT AT ALL. The invoice being worked on is the shell's
// state and the menu is declared on the app, outside every view, so the two
// cannot see each other. This is the one place that says what the menu may do,
// the shell publishes into it, and the app reads it and acts. It is the shape
// `ReviewSamplesCommand` already uses, with the direction reversed: there the
// menu presses and the view listens, here the view publishes and the menu reads.
//
// THE ENTRY IS DRAWN ONLY WHILE THERE IS NO DISCOUNT: hidden, not disabled,
// where one exists. That is `docs/design/invoice.html` round 5, and Dan decided
// on 2026-09-23 to follow it (ovation#495), which retired an earlier version that
// kept the entry and disabled it. Once there is a discount the row carries its
// own controls, and a second way to change it would be the same action twice,
// with the menu copy further from the thing it acts on (L605).
//
// Where there is no discount and it still cannot be added (no invoice open, a
// sent invoice), it stays and is disabled with its reason said out loud, which is
// the menu's own rule for every other entry (L49, L109).
import Foundation
import Observation
import SwiftData

@MainActor
@Observable
final class InvoiceEditCommand {

    /// The invoice on screen, as the menu needs to know it.
    ///
    /// VALUES, NEVER THE OBJECT. This outlives any one read of the store and is
    /// held by the app, so holding a model object here would be the stale
    /// snapshot PRD 51l exists to prevent (ovation#440).
    struct Open: Equatable {
        let id: PersistentIdentifier
        let hasDiscount: Bool
        let sentStatus: SentStatus

        /// Whether a referral credit is already on it, which is what turns the
        /// one credit entry from Apply into Remove (the design record's round 5
        /// draws it as one entry whose word changes, not as two).
        let hasReferralCredit: Bool

        /// Whether the client has anything banked to spend, and whether the
        /// invoice is charging anything to spend it on. BOOLEANS RATHER THAN THE
        /// FIGURES, because the menu never shows either number: it decides only
        /// whether the entry can be pressed, and carrying the amounts here would
        /// be state with no reader (L46).
        let clientHasCreditBanked: Bool
        let isChargingSomething: Bool

        /// Why this is not a draft that can be deleted, in the writer's own answer,
        /// or nil where it is one.
        let whyNotADraftToDelete: DraftDeletionRefusal?
        let gmailShowsItWent: String?
        /// Whether it has been cancelled or deleted, which is not a state of being
        /// sent: a cancelled invoice was sent and stays so.
        let isClosed: Bool
        /// Whether it carries a number, which is what lets a draft never sent be
        /// cancelled rather than deleted (Dan, ovation#45).
        let hasNumber: Bool
        /// Whether every send on record went somewhere other than its client, by
        /// the answer the writer itself deletes on (ovation#1017).
        let isATestInvoice: Bool

        init(_ invoice: Invoice, gmailShowsItWentAt found: Date?, readOn today: BusinessDate) {
            isATestInvoice = invoice.isATestInvoice
            id = invoice.persistentModelID
            isClosed = invoice.closure != nil
            hasNumber = invoice.number != nil
            hasDiscount = invoice.discount != nil
            sentStatus = invoice.sentStatus
            hasReferralCredit = invoice.referralCredit != nil
            clientHasCreditBanked = invoice.clientHasReferralCreditBanked
            isChargingSomething = invoice.pricing.charged > .zero
            whyNotADraftToDelete = invoice.whyItIsNotADraftToDelete(gmailShowsItWentAt: found, readOn: today)
            gmailShowsItWent = invoice.whyItIsHeldAsSent(foundAt: found, readOn: today)
        }
    }

    /// What the shell is showing, or nil while the list is.
    var open: Open?

    /// What adding a discount does, given by the app, or nil where this launch
    /// has no store to write to.
    var addDiscount: ((PersistentIdentifier, Discount) -> Void)?

    /// What applying and removing a referral credit do, given by the app, or nil
    /// where this launch has no store to write to.
    ///
    /// TWO CLOSURES RATHER THAN ONE TAKING A FLAG, because a boolean at the call
    /// site says nothing about which way round it means, and these two do
    /// opposite things to a client's balance.
    var applyReferralCredit: ((PersistentIdentifier) -> Void)?
    var removeReferralCredit: ((PersistentIdentifier) -> Void)?

    /// What asking to delete the draft on screen does, given by the shell: it opens
    /// the panel that asks first. Nil where this launch has no store to write to.
    var askToDeleteTheDraft: ((PersistentIdentifier) -> Void)?
    /// What Cancel this invoice does, given by the shell: it opens the screen's
    /// asking panel and writes nothing itself. Nil where this launch has no store
    /// to write to.
    var cancelInvoice: ((PersistentIdentifier) -> Void)?
    /// What Edit and resend does, given by the shell: it opens the correction to
    /// the invoice on screen, or the one already waiting. Nil where this launch
    /// has no store to write to.
    var editAndResend: ((PersistentIdentifier) -> Void)?
    /// What Delete test invoice does, given by the shell: it opens the screen's
    /// asking panel and writes nothing itself. Nil where this launch has no store
    /// to write to.
    var deleteTestInvoice: ((PersistentIdentifier) -> Void)?

    /// The entry's words, the design record's own.
    static let addDiscountTitle = "Add a discount"

    /// TEN PERCENT, which is round 5's measurement rather than a guess: it is the
    /// commonest of the five discounts in the whole of Dan's history.
    ///
    /// FORCE UNWRAPPED DELIBERATELY AND SAFELY: `Discount(percentBasisPoints:)`
    /// refuses only a share outside nothing to everything, and this is a
    /// constant inside it. A fallback here would be a second answer to a question
    /// that cannot be asked (L11).
    static let whatItAdds = Discount(percentBasisPoints: 1_000)!

    /// Why the entry would do nothing, in Dan's words rather than the code's
    /// (L399), or nil when it can be pressed.
    ///
    /// ONE ANSWER GOVERNS BOTH whether it is disabled and what it says, because
    /// two conditions about one thing are two things that can disagree (L70).
    ///
    /// ASKED ONLY WHILE THERE IS NO DISCOUNT. An invoice that already carries
    /// one does not draw the entry at all (`offersToAddADiscount`, ovation#495),
    /// so the reasons here are only the invoice's own state.
    static func whyADiscountCannotBeAdded(_ open: Open?) -> String? {
        guard let open else { return "No invoice is open." }
        switch open.sentStatus {
        case .notSent: break
        // SAID IN THE WRITER'S OWN WORDS, never a second wording of one fact
        // (L118). `InvoiceDiscountWriter` refuses the same states, because a
        // screen gating a write is not the write being guarded (L196).
        case .sent: return InvoiceDiscountRefusal.invoiceWasSent.sentence
        case .attempting, .couldNotDetermine:
            return InvoiceDiscountRefusal.sendIsUnsettled.sentence
        }
        return open.gmailShowsItWent
    }

    /// Whether the entry is drawn at all. ovation#495.
    ///
    /// ONLY WHILE THERE IS NO DISCOUNT, whatever else is true of the invoice,
    /// because the design record's own test is `if (!DISCOUNT)` and asks nothing
    /// else: a sent invoice carrying one hides the entry too, rather than drawing
    /// it to refuse. With no invoice open there is no discount, so it is drawn.
    static func offersToAddADiscount(_ open: Open?) -> Bool {
        open?.hasDiscount != true
    }

    // MARK: the referral credit, PRD 5.8 and 5.51e

    /// What the credit entry says, which is the whole of its interface.
    ///
    /// ONE ENTRY WHOSE WORD CHANGES, never two. The design record's round 5 draws
    /// it that way (`Apply a referral credit` against `Remove the referral
    /// credit`), and PRD 5.51e says why the menu is the only place it can be
    /// done: the credit "keeps its menu entry, having no controls of its own
    /// anywhere", unlike the discount, which has a line of its own on the
    /// invoice.
    ///
    /// WITH NO INVOICE OPEN IT OFFERS TO APPLY, because that is what the entry
    /// will do the moment there is one, and a menu that renames itself as you
    /// open a screen is harder to learn than one that does not.
    static func referralCreditTitle(_ open: Open?) -> String {
        open?.hasReferralCredit == true ? removeReferralCreditTitle : applyReferralCreditTitle
    }

    /// The entry's two words, the design record's own.
    static let applyReferralCreditTitle = "Apply a referral credit"
    static let removeReferralCreditTitle = "Remove the referral credit"

    /// Why the credit entry would do nothing, in Dan's words rather than the
    /// code's (L399), or nil when it can be pressed.
    ///
    /// ONE ANSWER GOVERNS BOTH whether it is disabled and what it says, because
    /// two conditions about one thing are two things that can disagree (L70).
    ///
    /// A CREDIT ALREADY ON THE INVOICE CAN ALWAYS COME OFF. The balance and the
    /// charges decide whether one can be SPENT and a removal spends nothing, so
    /// asking them of a removal would strand the credit on the invoice the moment
    /// its last line was deleted.
    ///
    /// THE ORDER IS WRITTEN AND IT MATCHES THE WRITER'S. The invoice's state comes
    /// first, then the balance, then the charges;
    /// `InvoiceReferralCreditWriter.applyReferralCredit` refuses in that same
    /// order, and both say it in the refusal's own sentence, because a screen
    /// gating a write is not the write being guarded (L196, L118).
    static func whyTheReferralCreditCannotChange(_ open: Open?) -> String? {
        guard let open else { return "No invoice is open." }
        switch open.sentStatus {
        case .notSent: break
        case .sent: return InvoiceReferralCreditRefusal.invoiceWasSent.sentence
        case .attempting, .couldNotDetermine:
            return InvoiceReferralCreditRefusal.sendIsUnsettled.sentence
        }
        if let went = open.gmailShowsItWent { return went }
        if open.hasReferralCredit { return nil }
        if !open.clientHasCreditBanked {
            return InvoiceReferralCreditRefusal.noCreditToSpend.sentence
        }
        if !open.isChargingSomething {
            return InvoiceReferralCreditRefusal.nothingIsBeingCharged.sentence
        }
        return nil
    }

    // MARK: deleting a draft, PRD 1b and 14o

    /// The entry's words, the design record's own.
    static let deleteDraftTitle = "Delete this draft"

    /// Whether the entry is drawn at all.
    ///
    /// FOR A DRAFT ONLY, which is the design record's own test: its menu draws the
    /// entry in the draft state and, for a sent invoice, the words for cancelling
    /// instead. With no invoice open nothing has been sent, so it is drawn, as the
    /// discount's entry is.
    static func offersToDeleteTheDraft(_ open: Open?) -> Bool {
        open?.sentStatus.wasSent != true
    }

    /// Why the draft on screen cannot be deleted, or nil when the panel may be
    /// opened on it.
    ///
    /// SAID IN THE WRITER'S OWN WORDS AND DECIDED BY ITS OWN ANSWER, read off the
    /// invoice when it was opened, so the entry never offers a delete the write
    /// would refuse. Money on the draft is not a reason here: the panel asks about
    /// it.
    static func whyTheDraftCannotBeDeleted(_ open: Open?) -> String? {
        guard let open else { return "No invoice is open." }
        return open.whyNotADraftToDelete?.sentence
    }

    // MARK: cancelling, PRD 13 and 13a

    /// The entry's words, the design record's own.
    static let cancelInvoiceTitle = "Cancel this invoice"

    /// Whether the entry is drawn at all: on an open invoice that was sent, or that
    /// carries a number and was never sent (Dan, ovation#45), and nowhere else.
    /// ovation#47.
    ///
    /// AN UNNUMBERED DRAFT IS DELETED, NOT CANCELLED, and the design record's menu
    /// draws one entry or the other by that state. A send Ovation has not settled is
    /// neither, until Mark unsent makes it a draft. An invoice already cancelled has nothing
    /// left to cancel, so offering the word there would name something the rules
    /// never permit.
    ///
    /// AN INVOICE THAT WILL BE REFUSED STILL DRAWS IT, LOOKING LIKE ANY OTHER
    /// ENTRY (Dan, ovation#47): one carrying money, or from a filed year, is told
    /// why in the asking panel after the press, never by greying this.
    static func offersToCancel(_ open: Open?) -> Bool {
        guard let open, !open.isClosed else { return false }
        return open.sentStatus.wasSent || (open.sentStatus == .notSent && open.hasNumber)
    }

    /// Why pressing the cancel entry would do nothing right now, or nil when a
    /// press opens the panel. Only the two causes every entry shares: no store, or
    /// a store with nothing registered. The invoice's own reasons are the panel's.
    func whyTheCancelEntryIsDisabled(container: ModelContainer?) -> String? {
        Self.whyNothingWouldRun(writerIsThere: cancelInvoice != nil, container: container)
    }

    // MARK: deleting a test invoice, PRD 1f (ovation#1017)

    /// The entry's words, the settled design's own.
    static let deleteTestInvoiceTitle = "Delete test invoice"

    /// Whether the entry is drawn at all: on an open invoice that is a test
    /// invoice, canceled or not, and nowhere else.
    ///
    /// HIDDEN, NOT DISABLED, ON EVERY OTHER INVOICE (the settled design's D1). A
    /// real invoice is canceled and a draft is deleted, so the word has nothing to
    /// act on there, and an entry that could never be pressed on a client's invoice
    /// is one more thing to read past.
    ///
    /// A TEST INVOICE THAT WILL BE REFUSED STILL DRAWS IT, as cancelling does: one
    /// carrying money or made for a booking is told why in the asking panel.
    static func offersToDeleteTheTestInvoice(_ open: Open?) -> Bool {
        open?.isATestInvoice == true
    }

    /// Why pressing the entry would do nothing right now, or nil when a press
    /// opens the panel. Only the two causes every entry shares.
    func whyTheDeleteTestInvoiceEntryIsDisabled(container: ModelContainer?) -> String? {
        Self.whyNothingWouldRun(writerIsThere: deleteTestInvoice != nil, container: container)
    }

    // MARK: correcting a sent invoice, PRD 11a (ovation#951)

    /// The entry's words, the design record's own, and the words the refusal of a
    /// paid invoice's cancellation sends Dan to.
    static let editAndResendTitle = "Edit and resend"

    /// Whether the entry is drawn at all: on an open invoice the client holds,
    /// and nowhere else.
    ///
    /// DRAWN EXACTLY WHERE A CORRECTION OPENS (`CorrectionRefusal.refusingToOpen`):
    /// a draft is changed as it is, a send Ovation has not settled may be in
    /// nobody's hands, and a closed invoice is no longer owed.
    ///
    /// AN INVOICE ALREADY BEING CORRECTED STILL DRAWS IT, because a second press
    /// opens the correction that is waiting.
    static func offersToEditAndResend(_ open: Open?) -> Bool {
        guard let open, !open.isClosed else { return false }
        return open.sentStatus.wasSent
    }

    /// Why pressing Edit and resend would do nothing right now, or nil when a
    /// press opens the correction. Only the two causes every entry shares.
    func whyTheEditAndResendEntryIsDisabled(container: ModelContainer?) -> String? {
        Self.whyNothingWouldRun(writerIsThere: editAndResend != nil, container: container)
    }

    // MARK: every entry, in the menu's order (ovation#1015)

    /// Each entry the menu draws about the invoice on screen, in the order it draws
    /// them.
    ///
    /// THE MENU IS DRAWN FROM THIS LIST, so an entry cannot be added to the menu
    /// without being added here, and the test holding a sent invoice's foot to the
    /// menu (PRD 13e) reads this list rather than one of its own.
    enum Entry: CaseIterable, Hashable {
        case addDiscount, referralCredit, deleteDraft, editAndResend, cancel
    }

    /// What the entry says.
    static func title(_ entry: Entry, _ open: Open?) -> String {
        switch entry {
        case .addDiscount: addDiscountTitle
        case .referralCredit: referralCreditTitle(open)
        case .deleteDraft: deleteDraftTitle
        case .editAndResend: editAndResendTitle
        case .cancel: cancelInvoiceTitle
        }
    }

    /// Whether the menu draws the entry at all, by each entry's own rule above.
    static func draws(_ entry: Entry, _ open: Open?) -> Bool {
        switch entry {
        case .addDiscount: offersToAddADiscount(open)
        // ONE ENTRY WHOSE WORD CHANGES, drawn always: it is the credit's whole
        // interface, so where it is not drawn it cannot be done at all.
        case .referralCredit: true
        case .deleteDraft: offersToDeleteTheDraft(open)
        case .editAndResend: offersToEditAndResend(open)
        case .cancel: offersToCancel(open)
        }
    }

    /// Whether the menu offers the entry for what the invoice is: drawn, and not
    /// greyed for the invoice's own state. Whether this launch can run it is the
    /// other half of being greyed, and is not about the invoice.
    static func offers(_ entry: Entry, _ open: Open?) -> Bool {
        guard draws(entry, open) else { return false }
        switch entry {
        case .addDiscount: return whyADiscountCannotBeAdded(open) == nil
        case .referralCredit: return whyTheReferralCreditCannotChange(open) == nil
        case .deleteDraft: return whyTheDraftCannotBeDeleted(open) == nil
        // AN INVOICE THAT WILL BE REFUSED STILL OFFERS THESE: the panel or the
        // correction says why after the press, never a greyed entry.
        case .editAndResend, .cancel: return true
        }
    }

    /// Why pressing the entry would do nothing right now, or nil when a press runs.
    func whyTheEntryIsDisabled(_ entry: Entry, container: ModelContainer?) -> String? {
        switch entry {
        case .addDiscount: whyTheDiscountEntryIsDisabled(container: container)
        case .referralCredit: whyTheReferralCreditEntryIsDisabled(container: container)
        case .deleteDraft: whyTheDeleteEntryIsDisabled(container: container)
        case .editAndResend: whyTheEditAndResendEntryIsDisabled(container: container)
        case .cancel: whyTheCancelEntryIsDisabled(container: container)
        }
    }

    // MARK: what the menu draws (ovation#657)

    /// What an entry says when a store IS open and the invoice's screen has not
    /// given the menu anything to run for it.
    ///
    /// SAID BY WHAT WAS MEASURED, a writer missing, never as no store, which is
    /// a different cause read from a different thing (L11, L440). The app builds
    /// every writer from the open store, so with a store open this should not
    /// happen; if it does, it is a fault in what the screen published, and the
    /// sentence says only that the press would do nothing and why.
    static let nothingRegistered = "The invoice on screen has not given the menu "
        + "anything to run for this, so pressing it would do nothing."

    /// Why adding a discount from the menu would do nothing right now, or nil
    /// when a press will run.
    ///
    /// THE INVOICE'S OWN REASON FIRST, THEN WHY NOTHING WOULD RUN. Before
    /// ovation#657 the entry judged only the invoice, so with an invoice open and
    /// no writer registered it was enabled and a press returned silently, leaving
    /// pressing it again as the only diagnosis (L109, L148). The invoice's reason
    /// wins because it would still stop the press once the rest was fixed (L111).
    ///
    /// IT TAKES THE STORE, as the export's and the draft's `whyItCannotRun` do,
    /// so that "no store" is said only where the store itself was read and found
    /// missing. A missing writer with a store open is the other sentence.
    func whyTheDiscountEntryIsDisabled(container: ModelContainer?) -> String? {
        if let why = Self.whyADiscountCannotBeAdded(open) { return why }
        return Self.whyNothingWouldRun(writerIsThere: addDiscount != nil,
                                       container: container)
    }

    /// Why pressing the credit entry would do nothing right now, or nil when a
    /// press will run. The same order and the same two causes as the discount's.
    func whyTheReferralCreditEntryIsDisabled(container: ModelContainer?) -> String? {
        if let why = Self.whyTheReferralCreditCannotChange(open) { return why }
        // ONLY THE WRITER THE WORD POINTS AT. A credit to remove needs the
        // remover and nothing else, so a missing applier must not grey it.
        let writer = open?.hasReferralCredit == true
            ? removeReferralCredit : applyReferralCredit
        return Self.whyNothingWouldRun(writerIsThere: writer != nil, container: container)
    }

    /// Why pressing Delete this draft would do nothing right now, or nil when a
    /// press opens the panel. The same order and the same two causes as the rest.
    func whyTheDeleteEntryIsDisabled(container: ModelContainer?) -> String? {
        if let why = Self.whyTheDraftCannotBeDeleted(open) { return why }
        return Self.whyNothingWouldRun(writerIsThere: askToDeleteTheDraft != nil,
                                       container: container)
    }

    /// Nil while the writer is there, because then a press runs; otherwise the
    /// cause that was actually read: no store, or a store with nothing
    /// registered. One place, so the two entries cannot word it differently.
    private static func whyNothingWouldRun(writerIsThere: Bool,
                                           container: ModelContainer?) -> String? {
        if writerIsThere { return nil }
        return container == nil ? NoStoreOpen.sentence : nothingRegistered
    }
}
