// ovation#40, PRD 44a and 44. The window: the espresso rail, and whatever screen
// you are standing on.
//
// THE RAIL IS FULL HEIGHT AND CARRIES THE COLOUR (PRD 44). In the design file
// the traffic lights are drawn on it by hand; here the system draws them, which
// is one of the three web idioms the design record says must be translated
// rather than copied.
//
// THE CARD SAYS WHAT IS TRUE ON DAY ONE. PRD 46a's five counts are counts of
// INVOICES, and Ovation holds none, so the card says `Nothing waiting` rather
// than borrowing the invoice list's fixture numbers. A number in this card means
// this many things need you (PRD 46b), and drawing four that nothing can produce
// would break that promise on the first screen that ever states it.
//
// MONEY HELD IS NOT DRAWN AT ALL YET, and that is the zero rule rather than an
// omission: PRD 46b makes it a quantity, and a quantity of nothing is not drawn.
import SwiftData
import SwiftUI

struct ShellView: View {
    @Bindable var shell: ShellPresenter
    @Bindable var roster: RosterPresenter
    /// WHERE A LAUNCH NOTICE LANDS ONCE THE SHELL OWNS THE WINDOW. `RootView` is
    /// the one surface every launch time condition reaches Dan through
    /// (ovation#59), and this view REPLACES it, so without the status block at
    /// the foot of the rail a foreign store, a failed backup or a stale export
    /// would be raised, recorded, and seen by nobody (L242, L98).
    ///
    /// NOT OPTIONAL AND WITH NO DEFAULT, deliberately. A default would let a
    /// future call site forget the wiring and still compile, which is the whole
    /// shape of this failure (L168).
    @Bindable var problems: ProblemsStore
    /// When "I have read this" was pressed, stamped on the acknowledgement. The app
    /// passes the real clock and a test a fixed one, the same seam `RootView` has.
    var now: () -> Date
    /// ovation#162. The year end export, so a run in progress is said at the foot
    /// of the rail. Nil where this launch has no export control, and in hosted tests
    /// written before the shell carried it.
    var exportCommand: YearEndExportCommand?

    /// The invoice list, or nil where it could not be read out of the store.
    /// NOT OPTIONAL BECAUSE IT IS OPTIONAL TO PASS: the nil means one thing only,
    /// that the read failed and a problem was raised for it.
    var invoices: InvoiceListPresenter?

    /// What Ovation is holding across every client, drawn under the card (PRD 46b),
    /// and nil where it is holding nothing, because a quantity of nothing is not
    /// drawn.
    var heldMoney: String?

    /// ovation#457. How to build the screen for a row, or nil where nothing can
    /// (every hosted test written before this, and every launch with no store).
    ///
    /// A CLOSURE RATHER THAN THE SOURCE ITSELF, so this view cannot reach a
    /// `ModelContext` even by accident: the resolution lives on
    /// `InvoiceListSource`, which owns the container (PRD 51l, ovation#440).
    var openInvoice: ((PersistentIdentifier) -> InvoiceScreenPresenter?)?

    /// ovation#457. Writing a time Dan typed, which is what makes a draft sendable
    /// (PRD 3c). Nil where nothing can write. The write itself is
    /// `ShootTimesWriter`; this view only says which shoot and which end.
    var writeTime: ((PersistentIdentifier, InvoiceScreenView.Edge, ClockTime?) async -> String?)?
    /// ovation#473. What saving a due date does, and what it says when it does
    /// not. Nil where this launch has no store to write to.
    var writeDueDate: ((PersistentIdentifier, BusinessDate) async -> String?)?
    /// ovation#457, PRD 5.5. Recording the client's sales tax status, which is
    /// the one question this screen asks about the client rather than the
    /// invoice. Nil where this launch has no store to write to.
    var writeTaxStatus: ((PersistentIdentifier, TaxStatus) async -> String?)?
    /// ovation#457, PRD 5.4. Adding a line of a chosen type at a typed amount,
    /// and making a service type from inside the invoice. Nil where this launch
    /// has no store to write to.
    var writeLine: ((PersistentIdentifier, PersistentIdentifier, Money) async -> String?)?
    var writeServiceType: ((String, Money?) async -> String?)?
    /// ovation#457, PRD 5.4a. Changing this invoice's discount, or taking it off
    /// when given nothing. Nil where this launch has no store to write to.
    var writeDiscount: ((PersistentIdentifier, Discount?) async -> String?)?
    /// ovation#457, PRD 5.8 and 5.51e. Putting the client's referral credit on
    /// this invoice or taking it back off. Nil where this launch has no store to
    /// write to.
    var writeReferralCredit: ((PersistentIdentifier, ReferralCreditChange) async -> String?)?
    /// ovation#510, PRD 51m and 51n. Recording a payment on the invoice on
    /// screen, and clearing a check, each answering with a sentence where it did
    /// nothing. Nil where this launch has no store to write to.
    var writePayment: ((PersistentIdentifier, PaymentEntry) async -> String?)?
    var writeCleared: ((PersistentIdentifier) async -> String?)?
    /// ovation#185, PRD 14i and 14j. Putting the client's held money on the
    /// invoice on screen, or taking it back off. Nil where this launch has no
    /// store to write to.
    var writeHeldMoney: ((PersistentIdentifier, HeldMoneyChange) async -> String?)?
    /// ovation#96, ovation#692, PRD 1b and 14o. Deleting the draft on screen, handed
    /// what happened to any money on it, answering with a sentence where it
    /// deleted nothing. Nil where this launch has no store to write to.
    var writeDeletion: ((PersistentIdentifier, CancelledInvoiceMoney?) async -> String?)?
    /// ovation#47, PRD 13 and 13a. Cancelling the numbered invoice on screen, or
    /// cancelling and redrafting it, or canceling a numbered draft never sent with its
    /// deposit answered (ovation#946), answering with what happened. Nil where this
    /// launch has no store to write to, and then the Edit menu has no action.
    var writeCancellation: ((PersistentIdentifier, CancelInvoice.Choice) async -> CancelInvoice.Outcome)?
    /// ovation#1017, PRD 1f. Deleting the test invoice on screen outright, answering
    /// with what happened. Nil where this launch has no store to write to, and then
    /// the Edit menu has no action.
    var writeTestInvoiceDeletion: ((PersistentIdentifier) async -> DeleteTestInvoice.Outcome)?
    /// ovation#951, PRD 11a to 11e. One change to the correction of the sent
    /// invoice on screen: opening it, changing it or discarding it, answering with a
    /// sentence where it changed nothing. Nil where this launch has no store to
    /// write to, and then the Edit menu has no action and the screen no controls.
    var writeCorrection: ((PersistentIdentifier, CorrectionChange) async -> String?)?
    /// ovation#1053, PRD 11r and 11s. One change to the draft on screen, answering
    /// with a sentence where it changed nothing. Nil where this launch has no store
    /// to write to, and then the draft's lines and shoots carry no Change or Remove.
    var writeDraft: ((PersistentIdentifier, DraftChange) async -> String?)?
    /// ovation#1018, PRD 11m. Putting on the charges of a correction Gmail accepted
    /// on one invoice, which opening it and Try again do. Nil where nothing can write.
    var applyAccepted: ((PersistentIdentifier) async -> AcceptedApplyOutcome)?

    /// ovation#568. The Clients screen, derived in the same read as the list, or
    /// nil where that read failed (or in a hosted test written before it existed).
    var clients: ClientsPresenter?
    /// ovation#568, PRD 51j and 38c. Recording a client's standing payment terms,
    /// and saying a shared address is correct. Nil where nothing can write. The tax
    /// status is `writeTaxStatus`, the one write every screen that asks it uses.
    var writePaymentTerm: ((PersistentIdentifier, PaymentTerm) async -> String?)?
    var acknowledgeSharedAddress: ((PersistentIdentifier) async -> String?)?
    /// ovation#1055. Removing an address a client used before.
    var writePastAddressRemoval: ((PersistentIdentifier, String) async -> String?)?
    var writeDeposit: ((PersistentIdentifier, PaymentEntry) async -> String?)?
    var writeDraftAgain: ((PersistentIdentifier) async -> String?)?

    /// What the Edit menu is allowed to offer about the invoice on screen. The
    /// menu is declared on the app, outside every view, so this is how what is
    /// open reaches it (ovation#457).
    var edits: InvoiceEditCommand?
    /// ovation#42. Opening the review of the invoice on screen, sending it, and closing
    /// it, as ONE value rather than a closure per act, so a layer cannot pass half of it
    /// (ovation#485). Nil where this launch has no store, and then Review is not offered.
    var reviewer: InvoiceReviewer?

    /// ovation#914. One change to a draft made from scratch: its client, its kind,
    /// its date of the work, or that it was left. Nil where this launch has no store
    /// to write to.
    var writeFromScratch: ((PersistentIdentifier, FromScratchChange) async -> String?)?
    /// File > New invoice, declared on the app outside every view. The shell opens
    /// the draft each press makes, and tells the menu when it cannot take one.
    var newInvoice: NewInvoiceCommand?

    /// ovation#949, PRD 11j. Handing a verified copy of a kept PDF to whatever opens
    /// PDFs on this Mac, answering with a sentence where it could not. Nil where
    /// nothing may be opened, and then Open PDF is drawn and cannot be pressed.
    var openFile: ((URL) async -> String?)?
    var quitting: SavesBeforeQuitting?

    /// Everything the shell holds about the invoice on screen, as ONE value.
    ///
    /// REPLACED WHOLE WHEN ANOTHER INVOICE IS SHOWN, never emptied a field at a
    /// time, so nothing said about one invoice can be drawn over the next: a fact
    /// added here starts empty with every invoice without anyone remembering to
    /// empty it. One invoice takes another's place with no list between them when
    /// New invoice is pressed over an open one (ovation#914).
    ///
    /// HELD HERE RATHER THAN IN THE SCREEN, because the screen is rebuilt after
    /// every write, and a sheet that closed itself on the rebuild would lose the
    /// refusal it was showing (ovation#510).
    struct OnScreen {
        /// Which invoice, so the screen can be built again after a write changes it.
        let id: PersistentIdentifier
        /// Where it was opened from, which every way off it returns to (ovation#1022).
        let origin: InvoiceOrigin
        /// The invoice as last read, or nil where that read failed (ovation#457).
        ///
        /// WHAT A PRESS ON OPEN PDF WAS REFUSED FOR IS DROPPED WITH THE READING it
        /// was pressed on. The new reading states each line itself, from the verdict
        /// remembered for a file that still looks untouched or from a fresh one.
        var presenter: InvoiceScreenPresenter? {
            didSet { pdfPresses.readAgain() }
        }
        /// ovation#949, PRD 11j. What pressing Open PDF has come to on this invoice's
        /// sends since it was read.
        var pdfPresses = InvoiceHistory.PDFPresses()
        /// ovation#510. Whether the payment sheet is open, whether a press is being
        /// recorded, and why the last payment or clearing did nothing.
        var payingIsOpen = false
        var paymentIsRecording = false
        var refusedPayment: String?
        var refusedClearing: String?
        /// Why the last Use it here, Use it or Remove did nothing.
        var refusedHeldMoney: String?
        /// What each panel of the screen that asks for a change waits on
        /// (ovation#1014). One date answer whichever control asked, so the panel
        /// that is open never says an older refusal.
        var waiting = InvoiceScreenView.Waiting()

        /// What writing a date came to. `fromTheHead` is a date asked for in the
        /// head, whose answer is the head's last write as much as any other change
        /// made there, so a refusal the head was saying gives way to it.
        mutating func dateAnswered(_ refusal: String?, fromTheHead: Bool = false) {
            waiting.date.answered(refusal)
            if fromTheHead { refusedWrite = nil }
        }

        /// What a change made in the head came to. The head says its last write's
        /// refusal and no older one, a date's among them.
        mutating func headAnswered(_ refusal: String?) {
            refusedWrite = refusal
            waiting.date.forget()
        }

        /// What a change asked for from a written line's panel or the new type
        /// panel came to. Beneath the lines says the last write's refusal and no
        /// older one, so the others' are dropped.
        mutating func panelAnswered(_ panel: WritableKeyPath<InvoiceScreenView.Waiting, PanelAnswer>,
                                    _ refusal: String?) {
            waiting[keyPath: panel].answered(refusal)
            refusedLine = nil
            for other in [\InvoiceScreenView.Waiting.line, \.newType] where other != panel {
                waiting[keyPath: other].forget()
            }
        }

        /// What a write said beneath the lines came to, by the same rule.
        mutating func linesAnswered(_ refusal: String?) {
            refusedLine = refusal
            waiting.line.forget()
            waiting.newType.forget()
        }

        mutating func reviewHeldBack(by refusal: String) {
            headAnswered(refusal)
            if refusedLine == refusal { refusedLine = nil }
            if refusedTax == refusal { refusedTax = nil }
            if refusedHeldMoney == refusal { refusedHeldMoney = nil }
            if refusedClearing == refusal { refusedClearing = nil }
        }

        /// Why the last write was refused, or nil. A refusal here is a race (the row
        /// went, or the invoice was sent from elsewhere), because the field is not
        /// offered at all on an invoice that may not be edited. It is still SAID: a
        /// write that silently does nothing leaves typing it again as the only
        /// diagnosis.
        var refusedWrite: String?
        /// Why the last tax status was not recorded, or nil.
        var refusedTax: String?
        /// Why the last line added, discount or referral credit was not written, or
        /// nil. A written line's and a new type's refusals are their panels'.
        var refusedLine: String?
        var discountSettled = 0
        /// Why the last Review could not be opened, or nil. Said, never swallowed: a
        /// control that silently does nothing leaves pressing it again as the only
        /// diagnosis.
        var refusedReview: String?
        /// ovation#548. Why the last Remind or Send a copy could not open the sheet,
        /// said at the foot beside the word that was pressed.
        var refusedResend: String?
        /// ovation#556. Whether the invoice's history pane is open, and which of its
        /// entries are the payment just recorded (PRD 51o). Record, which finishes in
        /// the shell, is what opens it.
        var historyIsOpen = false
        var historyMarks: Set<String> = []
        /// Whether the deposit panel is open, whether its delete or cancel is being
        /// written, and why the last press closed nothing.
        var deletingIsOpen = false
        var deletionIsRunning = false
        var refusedDeletion: String?
        /// Outlives the refusal's sentence, which an edit to the panel clears, so
        /// closing the panel still reads the refused draft again.
        var deletionWasRefused = false
        /// ovation#946. Whether that panel is open to cancel a numbered draft never
        /// sent that holds a deposit, rather than to delete one. The state above is
        /// the panel's either way.
        var depositPanelCancels = false
        /// ovation#47. The asking panel for cancelling this invoice, or nil while it
        /// is closed. A panel kept inside the screen would lose the outcome it was
        /// about to say when the screen is rebuilt after the write.
        var cancelAsking: CancelInvoiceAsking?
        var correctionAsking: CorrectionAsking?
        /// ovation#1017. The asking panel for deleting this test invoice, or nil
        /// while it is closed. Held here for the reason the cancel panel is.
        var testDeletionAsking: DeleteTestInvoiceAsking?
        /// ovation#1018. Where a correction Gmail accepted is not yet on this
        /// invoice: how the last try at putting it on went, and whether this opening
        /// has tried by itself, which it does once.
        var acceptedApply: AcceptedApplyState?
        var acceptedApplyTried = false

        /// Whether one of the screen's asking panels is open. The screen asks one
        /// thing at a time, so each panel opens only while this is false.
        var isAsking: Bool {
            cancelAsking != nil || correctionAsking != nil || testDeletionAsking != nil
        }
    }

    /// The invoice being worked on and what the shell holds about it, or nil while
    /// the list is showing (ovation#457).
    @State var onScreen: OnScreen?

    /// Which client's page is open on the Clients screen. Held here because the
    /// screen is rebuilt after every write, and a selection kept inside it would be
    /// lost each time (ovation#568).
    @State private var selectedClient: UUID?
    @State private var clientPageScroll = ClientPageScroll()
    /// Which invoice is selected. It lives here rather than inside the list
    /// because coming back from an invoice has to find the row again (ovation#125).
    @State private var selectedInvoice: PersistentIdentifier?
    /// The review open over the invoice, or nil (ovation#42).
    @State private var openReview: InvoiceReview?
    @State var changesBeingSaved = ChangesBeingSaved()
    @State var reviewsOpening: Set<PersistentIdentifier> = []
    @State private var reviewOnScreen = ReviewOnScreen<InvoiceReview>()
    @State private var saidOnTheList: String?
    @State private var doneOnTheClientsPage: (client: UUID?, said: String)?
    @State private var clientDeposit: ClientDeposit?

    /// What a destination with no screen behind it says about itself. A constant
    /// because a test counts them, and because the same words appear once per
    /// unbuilt entry and must not drift between them.
    static let notBuiltMark = "not built yet"

    /// ovation#485. Lets a hosted test read this view while it is on screen, which is
    /// the only way to reach the invoice it keeps open in `@State`, and so the only
    /// way to prove the writes it is given reach that screen and the Edit menu. It
    /// never fires in the app (see `Inspection`).
    let inspection = Inspection<Self>()

    /// The same for the invoice screen this shell draws. HELD HERE AND HANDED DOWN,
    /// because the screen is built again each time this body runs and a hook made
    /// there would be a different one each time, which no test could hold on to.
    /// The screen's own `@State` reads as it is on screen only through this.
    let screenInspection = Inspection<InvoiceScreenView>()

    var body: some View {
        HStack(spacing: 0) {
            rail
            VStack(spacing: 0) {
                titleBar
                content
            }
        }
        // THE RAIL RUNS TO THE TOP OF THE WINDOW (ovation#593, the design record's
        // window top). The title bar is transparent, so the rail carries the traffic
        // lights and `titleBar` is the chrome over the content. The rail's 34 point
        // top padding was always the design's room for the traffic lights; it sat
        // under a system title bar only because this never reached the top.
        .ignoresSafeArea(.container, edges: .top)
        // The window's space, from its top left corner, where a panel floated over
        // a screen finds the whole window to dim and to be placed on.
        .ovationWindowSpace()
        // THE MINIMUM IS HALF DAN'S SCREEN (ovation#110), from `OvationWindow`,
        // which the design record's check reads too. It was a literal 900 here,
        // chosen rather than measured and wider than the half screen he uses.
        .frame(minWidth: OvationWindow.minimumWidth, minHeight: OvationWindow.minimumHeight, alignment: .topLeading)
        .ovationAppearance()
        // THE SHEET BELONGS TO THE WINDOW (PRD 52a) AND FLOATS OVER IT (PRD 48a,
        // ovation#547), centred below the title bar with every corner rounded, which a
        // system sheet cannot be: it hangs from the title bar with its top flat. Every
        // way it closes, Cancel, Close, Done or the Escape key, goes through the reviewer,
        // which gives back a number the review took and nothing was sent under (Dan,
        // 2026-09-14). A send in flight holds it open, so Escape does nothing then.
        .overlay {
            if let review = openReview {
                FloatingSheet(below: Self.titleBarHeight, dim: .deep, reach: .container, place: .centered,
                              lift: .sheet, escape: review.state.holdsTheSheetOpen
                                  ? nil : { finishReview(review) }) {
                    ReviewSheet(presenter: review.presenter, review: review,
                                close: { finishReview(review) })
                }
                .ignoresSafeArea(.container, edges: .top)
            }
        }
        // THE OPEN INVOICE FOLLOWS EVERY WRITE, not only this screen's own
        // (ovation#185). The list is read again after every committed write, and
        // some of those change the invoice on screen without it having asked: the
        // held money pass puts money on a draft the moment its times price it,
        // after this screen has already read it back. Keyed on the list's reading,
        // because a new list is exactly what a write produces (L14), and on a
        // stored value rather than the list's address, which the next list can be
        // handed once this one is freed (ovation#685, L1019).
        .onChange(of: invoices?.reading) { _, _ in readAgain() }
        .onChange(of: problems.open.filter { $0.kind == .foundSendNotRecorded }.map(\.id)) { _, _ in readAgain() }
        // ovation#914. EVERY PRESS OF NEW INVOICE MAKES A NEW DRAFT, so every press
        // changes what is asked for and the shell opens it.
        .onChange(of: newInvoice?.asked) { _, asked in
            if let asked { openOnTheInvoiceScreen(asked) }
        }
        .onChange(of: whyNoNewInvoiceNow, initial: true) { _, why in
            newInvoice?.whyTheScreenIsBusy = why
        }
        .onAppear {
            changesBeingSaved.watchForPresses()
            changesBeingSaved.refused = sayWhatWasRefusedOnceLeft
            quitting?.changes = changesBeingSaved
        }
        .onDisappear { changesBeingSaved.stopWatchingForPresses() }
        .onReceive(inspection.notice) { inspection.visit(self, $0) }
    }

    // MARK: an invoice from scratch (ovation#914)

    /// Why New invoice cannot open a draft at this moment, or nil. A sheet or a
    /// panel over the window belongs to the invoice under it, and a draft opened
    /// beneath one would take away the invoice it is asking about, with a write it
    /// had already started left nowhere to answer.
    private var whyNoNewInvoiceNow: String? {
        if openReview != nil {
            return "A review is open. Close it before starting a new invoice."
        }
        if onScreen?.payingIsOpen == true || clientDeposit != nil {
            return "A payment is being recorded. Close it before starting a new invoice."
        }
        if onScreen?.deletingIsOpen == true {
            let title = onScreen?.depositPanelCancels == true
                ? InvoiceEditCommand.cancelInvoiceTitle : InvoiceEditCommand.deleteDraftTitle
            return "The \(title) panel is open. Close it before starting a new invoice."
        }
        if onScreen?.cancelAsking != nil {
            return "The \(InvoiceEditCommand.cancelInvoiceTitle) panel is open. "
                 + "Close it before starting a new invoice."
        }
        if let asking = onScreen?.correctionAsking {
            if let panel = asking.nameWithNoCorrection {
                return "The \(panel) panel is open. Close it before starting a new invoice."
            }
            return "A question about this invoice's correction is open. "
                 + "Close it before starting a new invoice."
        }
        if onScreen?.testDeletionAsking != nil {
            return "The \(InvoiceEditCommand.deleteTestInvoiceTitle) panel is open. "
                 + "Close it before starting a new invoice."
        }
        return nil
    }

    /// Opens an invoice on the invoice screen from somewhere other than the list,
    /// whatever the window was showing: the draft New invoice has just made, or
    /// one pressed in a client's history (PRD 13c).
    ///
    /// THE LIST'S SELECTION IS LEFT AS IT WAS. It is the row Dan last chose on the
    /// list, and an invoice opened elsewhere may not be on the list at all: a
    /// canceled one is not (PRD 13b), and selecting it would have the list say a
    /// row had left it on every visit until another row was chosen.
    private func openOnTheInvoiceScreen(_ id: PersistentIdentifier) {
        let origin = InvoiceOrigin.opening(showing: shell.selected, over: onScreen?.origin,
                                           client: selectedClient, scrolledTo: clientPageScroll.offset)
        shell.go(to: .invoices)
        show((id, origin))
    }

    /// Tells the writer the invoice on screen is being left, which removes a draft
    /// made from scratch that was never given a client and has nothing typed on
    /// it. Asked of every such draft with no client, and the writer decides from
    /// the store whether it is kept, because this screen is a photograph of it.
    private func tellTheWriterItWasLeft() {
        guard let held = onScreen, let writeFromScratch,
              held.presenter?.fromScratch?.clientIsChosen == false else { return }
        changesBeingSaved.save(on: held.id) { await writeFromScratch(held.id, .left) }
    }

    private func sayWhatWasRefusedOnceLeft(_ invoice: PersistentIdentifier, _ refusal: String) {
        guard !isShowing(invoice) else { return }
        sayWhereItLanded(refusal)
    }

    private func isShowing(_ invoice: PersistentIdentifier) -> Bool {
        onScreen?.id == invoice && shell.selected == .invoices
    }

    // MARK: the invoice on screen

    /// Puts an invoice on screen with where it was opened from, or nothing where
    /// `shown` is nil, as a NEW value. The one way what is shown changes, so
    /// nothing held about the last invoice outlasts it. An invoice cannot be shown
    /// without its origin, so none can return somewhere nobody chose.
    ///
    /// AND THE ONE PLACE AN INVOICE IS LEFT FROM, so the writer hears of every
    /// leaving, by Back, a delete, a second New invoice or a redraft taking its
    /// place, with no route to remember it on.
    private func show(_ shown: (id: PersistentIdentifier, origin: InvoiceOrigin)?) {
        let id = shown?.id
        if onScreen?.id != id { tellTheWriterItWasLeft() }
        if id != nil {
            saidOnTheList = nil
            doneOnTheClientsPage = nil
        }
        onScreen = shown.map { OnScreen(id: $0.id, origin: $0.origin, presenter: openInvoice?($0.id)) }
        publishWhatIsOpen()
        applyTheAcceptedCorrection()
    }

    /// Reads the invoice on screen again from the store, keeping what is held
    /// about it.
    private func readAgain() {
        guard let id = onScreen?.id else { return }
        onScreen?.presenter = openInvoice?(id)
        applyTheAcceptedCorrection()
    }

    /// What a write that has just landed came to: the invoice is read again and
    /// `note` records what the write said about it.
    ///
    /// ONLY WHILE THE INVOICE THE WRITE WAS STARTED ON IS STILL THE ONE ON SCREEN.
    /// An invoice can be left while a write is in flight, and what the write said
    /// is then about an invoice that is no longer on screen, which is never drawn
    /// over the one that is.
    func landed(on id: PersistentIdentifier?,
                _ note: (inout OnScreen) -> Void = { _ in }) {
        guard let id, var held = onScreen, held.id == id else { return }
        held.presenter = openInvoice?(id)
        note(&held)
        onScreen = held
        publishWhatIsOpen()
        applyTheAcceptedCorrection()
    }

    /// One change from the draft's head, written and then read back, so the head,
    /// the foot's refusal and the due date change together or not at all.
    private func changeFromScratch(_ change: FromScratchChange, on id: PersistentIdentifier) {
        let isTheDate = if case .workDay = change { true } else { false }
        if isTheDate, !goesOut(\.date, on: id) { return }
        changesBeingSaved.save(on: id) {
            let refusal = await writeFromScratch?(id, change)
            landed(on: id) {
                if isTheDate { $0.dateAnswered(refusal, fromTheHead: true) } else { $0.headAnswered(refusal) }
            }
            return refusal
        }
    }

    /// Marks a change asked for from one of the screen's panels as with its writer
    /// on the invoice on screen, or answers false where one already is: that press
    /// is ignored, as a second Record is while a payment is being recorded, so no
    /// change is written twice and no answer arrives for one other than the one
    /// being waited on.
    func goesOut(_ panel: WritableKeyPath<InvoiceScreenView.Waiting, PanelAnswer>,
                 on id: PersistentIdentifier) -> Bool {
        guard var held = onScreen, held.id == id, held.waiting[keyPath: panel].goesOut() else { return false }
        onScreen = held
        return true
    }

    // MARK: the review (ovation#42)

    private func startReview() {
        guard let id = onScreen?.id else { return }
        onScreen?.refusedReview = nil
        review(id) { refusal in landed(on: id) { $0.refusedReview = refusal } }
    }

    private func reviewOnceSaved() {
        guard let id = onScreen?.id else { return }
        DigitsKeys.leaveTheFieldBeingTypedIn()
        let saved = changesBeingSaved.savedAsThePressBegan(on: id)
        guard changesBeingSaved.made(on: id) > saved else { return }
        Task {
            if let refusal = await changesBeingSaved.refusal(on: id, after: saved) {
                landed(on: id) { $0.reviewHeldBack(by: refusal) }
            } else if isShowing(id), onScreen?.presenter?.mayReview == true {
                startReview()
            }
        }
    }

    /// ovation#517. Send from the list: the same review, opened over the list, so
    /// closing it leaves Dan on the list (Dan, 2026-09-24). A refusal is said on
    /// the list, where the press was.
    private func startReviewFromTheList(_ invoiceID: PersistentIdentifier,
                                        as kind: InvoiceMailKind? = nil) {
        review(invoiceID, as: kind) { refusal in saidOnTheList = refusal }
    }

    /// ovation#548. Remind or Send a copy from the invoice screen's foot: the same
    /// review, on that kind of send, with a refusal said beside the word pressed.
    private func startResend(_ kind: InvoiceMailKind) {
        guard let id = onScreen?.id else { return }
        onScreen?.refusedResend = nil
        review(id, as: kind) { refusal in landed(on: id) { $0.refusedResend = refusal } }
    }

    static let mostOpenings = 3
    static let keptChanging = "The invoice kept changing while the review was opening, so the review did not open. Press Review again."

    /// Opens the review of one invoice, whichever screen asked, through the one
    /// reviewer, so what is sent never depends on where the press came from.
    func review(_ invoiceID: PersistentIdentifier, as kind: InvoiceMailKind? = nil,
                correction: Bool = false, refused: @escaping (String) -> Void) {
        guard let reviewer else { return }
        DigitsKeys.leaveTheFieldBeingTypedIn()
        guard reviewsOpening.insert(invoiceID).inserted else { return }
        var counted = changesBeingSaved.savedAsThePressBegan(on: invoiceID)
        let wasShowing = isShowing(invoiceID)
        Task {
            defer { reviewsOpening.remove(invoiceID) }
            for _ in 0..<Self.mostOpenings {
                if let refusal = await changesBeingSaved.refusal(on: invoiceID, after: counted) {
                    return holdBackTheReview(of: invoiceID, by: refusal, elsewhere: refused)
                }
                counted = changesBeingSaved.made(on: invoiceID)
                let opened = correction ? await reviewer.openCorrection(invoiceID)
                                        : await reviewer.open(invoiceID, as: kind)
                let isUpToDate = changesBeingSaved.made(on: invoiceID) == counted
                switch opened {
                case .success(let review) where isUpToDate:
                    guard openReview == nil, !wasShowing || isShowing(invoiceID) else {
                        return await reviewer.close(review)
                    }
                    reviewOnScreen.opened(review)
                    openReview = review
                    return readAgain()
                case .success(let review):
                    _ = await changesBeingSaved.refusal(on: invoiceID, after: counted)
                    await reviewer.close(review)
                case .failure(let refusal) where isUpToDate:
                    return refused(refusal.sentence)
                case .failure:
                    break
                }
            }
            holdBackTheReview(of: invoiceID, by: Self.keptChanging, elsewhere: refused)
        }
    }

    private func holdBackTheReview(of invoice: PersistentIdentifier, by refusal: String,
                                   elsewhere: (String) -> Void) {
        guard onScreen?.id == invoice else { return elsewhere(refusal) }
        landed(on: invoice) { $0.reviewHeldBack(by: refusal) }
    }

    /// Closes the review ONCE, however many routes arrive: a second press of Cancel
    /// or Close, or Escape landing with it, finds nothing left to settle and hands nothing
    /// back twice.
    private func finishReview(_ review: InvoiceReview) {
        guard reviewOnScreen.settle() === review else { return }
        openReview = nil
        Task {
            await reviewer?.close(review)
            readAgain()
            publishWhatIsOpen()
        }
    }

    // MARK: the title bar

    /// The design record's `.titlebar`: 38 points of `--chrome` over the content,
    /// ending in a one point `--rule`, with no title (ovation#123). It draws nothing
    /// else and is not a control, so a screen reader skips it and reads the
    /// window's own hidden title instead.
    static let titleBarHeight: CGFloat = 38

    private var titleBar: some View {
        OvationPalette.chrome
            .frame(height: Self.titleBarHeight)
            .overlay(alignment: .bottom) {
                OvationPalette.rule.frame(height: 1)
            }
            .accessibilityHidden(true)
    }

    // MARK: the rail

    private var rail: some View {
        VStack(alignment: .leading, spacing: 1) {
            card
            ForEach(shell.destinations, id: \.self) { destination in
                railItem(destination)
            }
            Spacer(minLength: 14)
            status
        }
        .padding(.horizontal, RailFoot.railInset)
        .padding(.top, 34)
        .padding(.bottom, 12)
        .frame(width: OvationWindow.railWidth, alignment: .topLeading)
        .background(OvationPalette.rail)
    }

    private var card: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text("Needs you")
                .typeFace(.railLabel)
                .textCase(.uppercase)
                .kerning(1.3)
                .foregroundStyle(OvationPalette.railCardHeading)
            Text("Nothing waiting")
                .typeFace(.detail)
                .foregroundStyle(OvationPalette.railCardLine)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 11)
        .padding(.vertical, 10)
        .background(OvationPalette.railCardBackground)
        .overlay(RoundedRectangle(cornerRadius: 6).stroke(OvationPalette.railCardBorder))
        .padding(.horizontal, 3)
        .padding(.bottom, 10)
    }

    private func railItem(_ destination: Destination) -> some View {
        let isHere = destination == shell.selected
        return Button {
            shell.go(to: destination)
        } label: {
            HStack(spacing: 8) {
                Text(destination.title)
                    .typeFace(.body)
                    .foregroundStyle(isHere ? OvationPalette.railOnText : OvationPalette.railItem)
                Spacer()
                if !destination.isBuilt {
                    // PRESENT AND SAYING SO (PRD 44a). A destination that is
                    // present and silent is a dead control nobody can ask about,
                    // and one that is simply absent teaches nothing (L49, L109).
                    Text(Self.notBuiltMark)
                        .typeFace(.tiny)
                        .foregroundStyle(OvationPalette.railDim)
                }
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 6)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(isHere ? OvationPalette.railOnBackground : Color.clear)
            .clipShape(RoundedRectangle(cornerRadius: 5))
        }
        // THE WHOLE ROW IS THE TARGET, highlighted or not (ovation#615). Only the
        // current destination paints a background, so a plain button answered
        // across its width there and only on the title of every other row.
        .buttonStyle(WholeTarget(RoundedRectangle(cornerRadius: 5)))
        .disabled(!destination.isBuilt)
    }

    // MARK: what is open, at the foot of the rail (ovation#99, ovation#566)

    /// THE ZERO RULE, FOR THE PROBLEM AND NOTICE LINES ONLY. With nothing open none
    /// is drawn, rather than saying nothing is wrong in the place reserved for
    /// things that are. The line saying Ovation only looks while it is open stays
    /// every day (Dan, 2026-09-27, "Keep that line", PRD 32), so a quiet foot still
    /// says Ovation is checking.
    ///
    /// A RUNNING YEAR END EXPORT IS SAID HERE, as a live line counting its seconds,
    /// because the shell now always owns the window and the problems window that
    /// used to carry it is never shown beside a store. Its outcome arrives as a
    /// notice in this same foot when it ends.
    ///
    /// EACH OPEN THING ON ITS OWN LINE, by its short name with its own Read beside
    /// it, newest first, at most two, then "and N more" (Dan, 2026-09-26). No count:
    /// read and unread look the same, because a notice closes once read and what
    /// stays is a standing problem, open until its condition clears. The sentence is
    /// behind Read, in a popover anchored to it, so nothing else on screen moves and
    /// an open invoice stays open.
    @ViewBuilder
    private var status: some View {
        let lines = RailFoot.lines(for: problems.open)
        VStack(alignment: .leading, spacing: 5) {
                if let command = exportCommand, case .running = command.progress {
                    RunningExportView(command: command, now: now, onRail: true)
                }
                ForEach(lines.shown) { problem in
                    footLine(problem, named: lines.grouping.name(of: problem), in: lines.grouping)
                }
                if let more = RailFoot.moreSentence(lines.more) {
                    // A CONTROL LIKE READ (Dan, 2026-09-26): what it opens lists every
                    // open thing, so nothing past the first two is out of reach.
                    ActionWord(word: more, style: RailFoot.readStyle,
                               press: { shell.readEverything() },
                               ground: .rail, spoken: "Read all \(problems.open.count) open")
                        .popover(isPresented: readingEverythingBinding, arrowEdge: .trailing) {
                            everything()
                        }
                }
                Text(RailFoot.onlyWhileOpen)
                    .typeFace(.closeNote)
                    .foregroundStyle(OvationPalette.railDim)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, RailFoot.footPadding)
            .padding(.top, 10)
            .padding(.bottom, 4)
            .overlay(alignment: .top) { Divider().overlay(OvationPalette.railStatusBorder) }
            .padding(.horizontal, RailFoot.footInset)
    }

    /// One open thing, with what its Read opens anchored to that Read.
    private func footLine(_ problem: Problem, named name: String,
                          in grouping: RailFoot.Grouping) -> some View {
        RailFootLine(name: name,
                     read: { shell.read(problem.id) },
                     isReading: readingBinding(problem.id),
                     reading: reading(for: problem, in: grouping))
    }

    /// Whether this line's popover is open. Clicking away closes it, which is not
    /// reading it: only "I have read this" marks it read.
    private func readingBinding(_ id: Problem.ID) -> Binding<Bool> {
        Binding(get: { shell.reading == id },
                set: { if !$0, shell.reading == id { shell.stopReading() } })
    }

    private var readingEverythingBinding: Binding<Bool> {
        Binding(get: { shell.readingEverything },
                set: { if !$0 { shell.stopReadingEverything() } })
    }

    /// What "and N more" opens: every open thing, newest first, each with its own
    /// "I have read this". Named for the same reason `reading(for:)` is.
    func everything() -> FootReadingList {
        FootReadingList(problems: problems, read: { problem in
            problems.acknowledge(problem.id, now: now())
        })
    }

    /// What Read opens for one problem, and what "I have read this" does. Named so a
    /// test can take the popover's content from the same place the popover does,
    /// since a popover is its own window and no view tree test reaches it.
    ///
    /// A LINE SHARED BY SEVERAL (ovation#609) reads every one of them and is read
    /// as a whole: "I have read this" marks each member read.
    func reading(for problem: Problem, in grouping: RailFoot.Grouping? = nil) -> FootReading {
        let members = (grouping ?? RailFoot.Grouping(problems.open)).members(of: problem)
        return FootReading(sentence: RailFoot.sentence(for: members), done: {
            for member in members { problems.acknowledge(member.id, now: now()) }
            shell.stopReading()
        })
    }

    // MARK: what you are standing on

    private func saveTime(_ shoot: PersistentIdentifier, _ edge: InvoiceScreenView.Edge,
                          _ time: ClockTime?, on invoice: PersistentIdentifier) {
        changesBeingSaved.save(on: invoice) { await typed(shoot, edge, time, on: invoice) }
    }

    private func typed(_ shoot: PersistentIdentifier, _ edge: InvoiceScreenView.Edge,
                       _ time: ClockTime?, on invoice: PersistentIdentifier) async -> String? {
        let refusal = await writeTime?(shoot, edge, time)
        landed(on: invoice) { $0.headAnswered(refusal) }
        return refusal
    }

    /// The same shape for the due date: write, then re-read, so the foot and
    /// everything derived from the date change together or not at all (L14).
    private func saveDueDate(_ due: BusinessDate, on id: PersistentIdentifier) {
        guard goesOut(\.date, on: id) else { return }
        changesBeingSaved.save(on: id) {
            let refusal = await writeDueDate?(id, due)
            landed(on: id) { $0.dateAnswered(refusal) }
            return refusal
        }
    }

    /// ovation#510. The payment controls the invoice screen asks for, or nil where
    /// this launch cannot record a payment AND clear a check. Both are asked for,
    /// because the controls offer both, and Mark cleared with nowhere to write
    /// would be a word that does nothing (L109).
    private func paymentControls(for held: OnScreen) -> InvoiceScreenView.PaymentControls? {
        guard writePayment != nil, writeCleared != nil else { return nil }
        return InvoiceScreenView.PaymentControls(
            isOpen: held.payingIsOpen, isRecording: held.paymentIsRecording,
            refused: held.refusedPayment, refusedClearing: held.refusedClearing,
            open: {
                onScreen?.refusedPayment = nil
                onScreen?.refusedClearing = nil
                onScreen?.payingIsOpen = true
            },
            record: { entry in record(entry, on: held.id) },
            close: {
                onScreen?.payingIsOpen = false
                onScreen?.refusedPayment = nil
            },
            markCleared: { check in markCleared(check, on: held.id) },
            edited: { onScreen?.refusedPayment = nil })
    }

    /// Records one payment, then re-reads the invoice, so the lines under the Total,
    /// the foot and the sheet all change together or not at all (L14). The sheet
    /// says Recording while the write is in flight and closes only on success; a
    /// refusal stays in the sheet, beside the Record it answers (L608).
    ///
    /// ovation#556, PRD 51o. ONCE RECORD IS PRESSED THE HISTORY OPENS WITH THE NEW
    /// PAYMENT MARKED. The new payment is whatever payment entry the re-read has that
    /// the screen before it did not, found by identity (L237); a refused press finds
    /// none and opens nothing.
    private func record(_ entry: PaymentEntry, on invoice: PersistentIdentifier) {
        guard let held = onScreen, held.id == invoice, !held.paymentIsRecording else { return }
        onScreen?.paymentIsRecording = true
        changesBeingSaved.save(on: invoice) {
            let before = onScreen?.presenter?.history.entries ?? []
            let refusal = await writePayment?(invoice, entry)
            landed(on: invoice) { now in
                now.paymentIsRecording = false
                now.refusedPayment = refusal
                guard refusal == nil else { return }
                now.payingIsOpen = false
                let recorded = InvoiceHistory.newlyRecorded(
                    before: before, after: now.presenter?.history.entries ?? [])
                if !recorded.isEmpty {
                    now.historyMarks = recorded
                    now.historyIsOpen = true
                }
            }
            return refusal
        }
    }

    /// ovation#556. The history pane's state and its one control.
    ///
    /// THE MARK LASTS UNTIL THE HISTORY IS CLOSED (PRD 51o), so a payment is not still
    /// marked new an hour of edits later.
    private func historyControls(for held: OnScreen) -> InvoiceScreenView.HistoryControls {
        InvoiceScreenView.HistoryControls(
            isOpen: held.historyIsOpen, marked: held.historyMarks,
            toggle: {
                onScreen?.historyIsOpen.toggle()
                if onScreen?.historyIsOpen == false { onScreen?.historyMarks = [] }
            },
            pdfPresses: held.pdfPresses,
            openPDF: openFile == nil ? nil : { entry in openPDF(entry) })
    }

    /// ovation#949, PRD 11j. Open PDF on one send of the history.
    ///
    /// THE PRESS IS SHOWN BEFORE ANYTHING IS READ, and whatever it comes to is said
    /// where the control was: a PDF that no longer verifies, a copy that could not
    /// be made and a Mac that could not open it each put their sentence there, so
    /// a press that opened nothing is never silent, with Try again under it, which
    /// comes back through here.
    ///
    /// ONLY WHILE THE INVOICE IT WAS PRESSED ON IS STILL THE ONE ON SCREEN, as a
    /// write that lands is: what a press came to is never drawn over another invoice,
    /// nor over the same invoice opened again since.
    private func openPDF(_ entry: InvoiceHistory.Entry) {
        guard let openFile, var held = onScreen, let presenter = held.presenter,
              held.pdfPresses.press(entry.id) else { return }
        onScreen = held
        let id = held.id
        let openedAs = held.pdfPresses.openedAs
        Task {
            let refusal = await presenter.keptPDFs.press(entry, in: presenter.documentsRoot,
                                                         handingTo: openFile)
            guard onScreen?.id == id else { return }
            onScreen?.pdfPresses.finish(entry.id, pressedOn: openedAs, refusal: refusal)
        }
    }

    /// ovation#185. The held money controls, or nil where nothing can write them.
    private func heldMoneyControls(for held: OnScreen) -> InvoiceScreenView.HeldMoneyControls? {
        guard writeHeldMoney != nil else { return nil }
        return InvoiceScreenView.HeldMoneyControls(
            refused: held.refusedHeldMoney,
            apply: { invoice in moveHeldMoney(invoice, .apply) },
            remove: { invoice in moveHeldMoney(invoice, .remove) })
    }

    /// Puts held money on or takes it off, then re-reads the invoice, so the held
    /// money line, Outstanding, the foot and the sheet's starting amount all
    /// change together or not at all (L14).
    private func moveHeldMoney(_ invoice: PersistentIdentifier, _ change: HeldMoneyChange) {
        let id = onScreen?.id
        changesBeingSaved.save(on: id ?? invoice) {
            let refusal = await writeHeldMoney?(invoice, change)
            landed(on: id) { $0.refusedHeldMoney = refusal }
            return refusal
        }
    }

    /// The deposit panel's controls, for Delete this draft or for canceling a
    /// numbered draft never sent, or nil where the writer that panel presses is missing.
    private func deletionControls(for held: OnScreen) -> InvoiceScreenView.DeletionControls? {
        // The writer the open panel presses: cancel's where it cancels.
        guard held.depositPanelCancels ? writeCancellation != nil : writeDeletion != nil else { return nil }
        return InvoiceScreenView.DeletionControls(
            isOpen: held.deletingIsOpen, isDeleting: held.deletionIsRunning,
            refused: held.refusedDeletion,
            delete: { money in
                guard onScreen?.id == held.id, onScreen?.deletionIsRunning == false else { return }
                onScreen?.deletionIsRunning = true
                changesBeingSaved.save(on: held.id) {
                    held.depositPanelCancels ? await cancelledSettlingTheDeposit(money, on: held.id)
                                             : await deleted(money, on: held.id)
                }
            },
            close: { closeTheDeletePanel() },
            edited: { onScreen?.refusedDeletion = nil },
            cancels: held.depositPanelCancels)
    }

    /// Cancels the numbered draft on screen with the panel's answer about its
    /// deposit, then reads it again, so the band, the foot and the menu all say it
    /// was cancelled. A refusal stays on the panel, beside the button it answers,
    /// as a delete's does.
    private func cancelledSettlingTheDeposit(_ money: CancelledInvoiceMoney?,
                                             on invoice: PersistentIdentifier) async -> String? {
        guard let write = writeCancellation else { return nil }
        let outcome = await write(invoice, .cancelSettlingTheDeposit(money))
        guard onScreen?.id == invoice else { return outcome.refusal }
        onScreen?.deletionIsRunning = false
        switch outcome {
        case .cancelled, .redrafted:
            onScreen?.deletingIsOpen = false
            onScreen?.depositPanelCancels = false
            readAgain()
            publishWhatIsOpen()
        case .refused(let sentence):
            onScreen?.refusedDeletion = sentence
            onScreen?.deletionWasRefused = true
        }
        return outcome.refusal
    }

    /// Deletes the draft on screen, then leaves it for the list, where a deleted
    /// draft is not drawn. A refusal stays on the panel, beside the button it
    /// answers, and the invoice stays open under it.
    private func deleted(_ money: CancelledInvoiceMoney?, on invoice: PersistentIdentifier) async -> String? {
        let refusal = await writeDeletion?(invoice, money)
        if refusal == nil { changesBeingSaved.wasDeleted(invoice) }
        // The draft can be left while the delete is in flight, and what the write
        // said is then about an invoice that is no longer on screen.
        guard onScreen?.id == invoice else { return refusal }
        guard let refusal else {
            leaveTheInvoice()
            return nil
        }
        onScreen?.deletionIsRunning = false
        onScreen?.refusedDeletion = refusal
        onScreen?.deletionWasRefused = true
        return refusal
    }

    /// Keep it, Escape and a click outside the panel.
    ///
    /// AFTER A REFUSAL THE INVOICE IS READ AGAIN, because a refusal means the draft
    /// was not what the screen thought it was, and the screen behind the panel
    /// would otherwise go on showing what was refused. Where the read finds
    /// nothing the invoice is gone, and the list is what is left to show.
    private func closeTheDeletePanel() {
        guard var held = onScreen else { return }
        held.deletingIsOpen = false
        held.depositPanelCancels = false
        guard held.deletionWasRefused else {
            onScreen = held
            return
        }
        held.refusedDeletion = nil
        held.deletionWasRefused = false
        if let fresh = openInvoice?(held.id) {
            held.presenter = fresh
            onScreen = held
            publishWhatIsOpen()
        } else {
            leaveTheInvoice()
        }
    }

    /// Off the invoice, with nothing of it left open behind it, back to where it was
    /// opened from (ovation#1022). The one route off an invoice, whichever control
    /// asked.
    private func leaveTheInvoice() {
        let origin = onScreen?.origin
        show(nil)
        guard let destination = origin?.returning(from: shell.selected) else { return }
        if case .clientPage(let client, let scrolledTo) = origin {
            selectedClient = client
            clientPageScroll.pending = scrolledTo
        }
        shell.go(to: destination)
    }

    private func markCleared(_ check: PersistentIdentifier, on invoice: PersistentIdentifier) {
        changesBeingSaved.save(on: invoice) {
            let refusal = await writeCleared?(check)
            landed(on: invoice) { $0.refusedClearing = refusal }
            return refusal
        }
    }

    /// The same shape again for the tax status: write, then re-read, so the tax
    /// row, the total, the question itself and the Review refusal all change
    /// together or not at all (L14). This is the one write on this screen that
    /// changes a fact about the CLIENT, so everything derived from it moves at
    /// once and none of it is edited in place.
    private func answerTax(_ client: PersistentIdentifier, _ status: TaxStatus, on id: PersistentIdentifier) {
        changesBeingSaved.save(on: id) {
            let refusal = await writeTaxStatus?(client, status)
            landed(on: id) { $0.refusedTax = refusal }
            return refusal
        }
    }

    /// The same shape again for a line: write, then re-read, so the row, the
    /// money block and the Review refusal all change together or not at all
    /// (L14).
    private func addLine(_ type: PersistentIdentifier, _ amount: Money, on id: PersistentIdentifier) {
        changesBeingSaved.save(on: id) {
            let refusal = await writeLine?(id, type, amount)
            landed(on: id) { $0.linesAnswered(refusal) }
            return refusal
        }
    }

    /// And for a new service type, which changes what the list offers rather
    /// than the invoice, so the screen is rebuilt for the same reason.
    ///
    /// The panel it was asked from waits on this answer, as a date panel does.
    private func madeType(_ name: String, _ usual: Money?) async {
        guard let id = onScreen?.id, goesOut(\.newType, on: id) else { return }
        let refusal = await writeServiceType?(name, usual)
        landed(on: id) { $0.panelAnswered(\.newType, refusal) }
    }

    /// The same shape again for the discount: write, then re-read, so the line,
    /// the taxable figure, the total and the Review refusal all change together
    /// or not at all (L14).
    /// ADDRESSED BY THE INVOICE THE DECISION WAS MADE ABOUT, never by whatever
    /// is open when the write lands. The menu presses on the invoice it was
    /// describing, and using the screen's own id instead would act on a
    /// different one if it had changed in between (L166).
    private func setDiscount(_ discount: Discount?, on invoice: PersistentIdentifier) {
        changesBeingSaved.save(on: invoice) {
            let refusal = await writeDiscount?(invoice, discount)
            landed(on: invoice) {
                $0.linesAnswered(refusal)
                $0.discountSettled += 1
            }
            return refusal
        }
    }

    /// The same shape again for the referral credit, which moves the client's
    /// balance as well as the invoice, so BOTH surfaces showing either have to be
    /// rebuilt from the store rather than from what this thought it wrote (L14).
    private func changeCredit(_ invoice: PersistentIdentifier, _ change: ReferralCreditChange) {
        changesBeingSaved.save(on: invoice) {
            let refusal = await writeReferralCredit?(invoice, change)
            landed(on: invoice) { $0.linesAnswered(refusal) }
            return refusal
        }
    }

    /// Tells the Edit menu what it is looking at.
    ///
    /// PUBLISHED FROM THE ONE PLACE THE SCREEN IS BUILT, so the menu can never
    /// describe an invoice that is no longer on screen: every path that changes
    /// what is open goes through `onScreen` and then through here (L14).
    private func publishWhatIsOpen() {
        edits?.open = onScreen?.presenter?.editMenuFacts
        // WHAT THE MENU DOES IS GIVEN HERE, because writing and then re-reading
        // the screen is the shell's job: a menu that only wrote would change the
        // store and leave the invoice on screen describing what it used to be
        // (L14).
        edits?.addDiscount = writeDiscount == nil ? nil : { invoice, discount in
            setDiscount(discount, on: invoice)
        }
        // PUBLISHED IN THE SAME BREATH AS THE REST, which is what stops the menu
        // describing an invoice it cannot act on: this function is the only place
        // that says what is open, so an entry whose action was set anywhere else
        // would go stale the first time the screen changed (L14).
        edits?.applyReferralCredit = writeReferralCredit == nil ? nil : { invoice in
            changeCredit(invoice, .apply)
        }
        edits?.removeReferralCredit = writeReferralCredit == nil ? nil : { invoice in
            changeCredit(invoice, .remove)
        }
        // ASKED ABOUT THE INVOICE THE MENU WAS DESCRIBING, and opened only while
        // that is still the one on screen, so the panel never asks about a
        // different draft from the one the entry named.
        edits?.askToDeleteTheDraft = writeDeletion == nil ? nil : { invoice in
            guard var held = onScreen, held.id == invoice else { return }
            held.refusedDeletion = nil
            held.deletionWasRefused = false
            held.depositPanelCancels = false
            held.deletingIsOpen = true
            onScreen = held
        }
        edits?.cancelInvoice = askingToCancel
        edits?.editAndResend = openingTheCorrection
        edits?.deleteTestInvoice = writeTestInvoiceDeletion == nil ? nil : { invoice in
            askToDeleteTheTest(invoice)
        }
    }

    /// What Cancel this invoice and Edit and resend run, in the Edit menu and in a
    /// sent invoice's foot alike (ovation#1015). ONE DEFINITION FOR BOTH, so the two
    /// cannot open different things or be pressable at different times.
    private var askingToCancel: ((PersistentIdentifier) -> Void)? {
        writeCancellation == nil ? nil : { invoice in askToCancel(invoice) }
    }

    private var openingTheCorrection: ((PersistentIdentifier) -> Void)? {
        writeCorrection == nil ? nil : { invoice in correct(invoice, .open) }
    }

    /// The foot's copies of the menu's entries, aimed at the invoice on screen.
    private func menuActions(for invoice: PersistentIdentifier) -> [InvoiceEditCommand.Entry: () -> Void] {
        var actions: [InvoiceEditCommand.Entry: () -> Void] = [:]
        if let ask = askingToCancel { actions[.cancel] = { ask(invoice) } }
        if let open = openingTheCorrection { actions[.editAndResend] = { open(invoice) } }
        return actions
    }

    // MARK: cancelling (ovation#47)

    /// Opens the asking panel for the invoice the menu was describing, on the
    /// question, or on the refusal where the screen already knows of one.
    ///
    /// ONLY FOR THE INVOICE ON SCREEN, and only where it has something to cancel:
    /// the panel floats over that screen and names its number, so a press that
    /// arrives about any other invoice opens nothing.
    ///
    /// A NUMBERED DRAFT NEVER SENT THAT HOLDS A DEPOSIT OPENS THE DEPOSIT PANEL in
    /// place of the question (Dan, ovation#946), because cancelling it needs an
    /// answer about the money that the question has nowhere to ask.
    private func askToCancel(_ invoice: PersistentIdentifier) {
        guard let held = onScreen, held.id == invoice, !held.isAsking, !held.deletingIsOpen,
              let facts = held.presenter?.cancelling else { return }
        if facts.refusal == nil, facts.deposit != nil {
            onScreen?.refusedDeletion = nil
            onScreen?.deletionWasRefused = false
            onScreen?.depositPanelCancels = true
            onScreen?.deletingIsOpen = true
            return
        }
        onScreen?.cancelAsking = CancelInvoiceAsking(
            invoice: invoice, number: facts.number, refusal: facts.refusal,
            refusalKeepsTheQuestion: facts.refusalKeepsTheQuestion)
    }

    /// The panel as the screen draws it, or nil while it is closed. The screen asks
    /// one thing at a time, and each panel is opened only while no other is.
    private func askingControls(for held: OnScreen) -> InvoiceScreenView.AskingControls? {
        if let asking = held.correctionAsking, asking.invoice == held.id {
            return InvoiceScreenView.AskingControls(
                panel: asking.panel,
                press: { action in
                    guard let press = CorrectionAsking.Press(rawValue: action.id) else { return }
                    pressedTheCorrectionPanel(press)
                },
                escape: asking.escapes ? { pressedTheCorrectionPanel(asking.wayOut) } : nil)
        }
        if let asking = held.testDeletionAsking, asking.invoice == held.id {
            return InvoiceScreenView.AskingControls(
                panel: asking.panel,
                press: { action in
                    guard let press = DeleteTestInvoiceAsking.Press(rawValue: action.id) else { return }
                    pressedTheTestDeletionPanel(press)
                },
                escape: asking.escapes ? { pressedTheTestDeletionPanel(asking.wayOut) } : nil)
        }
        guard let asking = held.cancelAsking, asking.invoice == held.id else { return nil }
        return InvoiceScreenView.AskingControls(
            panel: asking.panel,
            press: { action in
                guard let press = CancelInvoiceAsking.Press(rawValue: action.id) else { return }
                pressedTheCancelPanel(press)
            },
            escape: asking.escapes ? { pressedTheCancelPanel(asking.wayOut) } : nil)
    }

    private func pressedTheCancelPanel(_ press: CancelInvoiceAsking.Press) {
        guard var asking = onScreen?.cancelAsking else { return }
        switch asking.press(press) {
        case .nothing:
            onScreen?.cancelAsking = asking
        case .close:
            onScreen?.cancelAsking = nil
        case .write(let choice):
            onScreen?.cancelAsking = asking
            changesBeingSaved.save(on: asking.invoice) { await cancelled(asking.invoice, choice) }
        }
    }

    /// Writes the cancellation, then re-reads the invoice, so the band, the foot
    /// and the menu all change together or not at all.
    ///
    /// A REDRAFT OPENS THE DRAFT IT MADE, in place of the invoice it cancelled,
    /// which is the whole of the one step: the mistake is corrected on the draft.
    private func cancelled(_ invoice: PersistentIdentifier, _ choice: CancelInvoice.Choice) async -> String? {
        guard let write = writeCancellation else { return nil }
        let outcome = await write(invoice, choice)
        guard let held = onScreen, var asking = held.cancelAsking, asking.invoice == invoice else {
            // The panel is gone, so there is nowhere to say it; the screen still
            // has to stop describing the invoice as it was.
            readAgain()
            publishWhatIsOpen()
            return outcome.refusal
        }
        switch asking.finished(outcome) {
        case .stay:
            onScreen?.cancelAsking = asking
            readAgain()
            publishWhatIsOpen()
        // The draft arrives as a new value, so nothing said about the invoice it
        // was made from, the panel included, is drawn over it.
        case .open(let draft):
            // It takes the invoice's place, and so where that was opened from.
            show((draft, held.origin))
        }
        return outcome.refusal
    }

    // MARK: deleting a test invoice (ovation#1017)

    /// Opens the asking panel for the test invoice the menu was describing, on the
    /// question, or on the refusal where the screen already knows of one.
    ///
    /// ONLY FOR THE INVOICE ON SCREEN, and only where it is a test invoice: the
    /// panel floats over that screen and names its number.
    private func askToDeleteTheTest(_ invoice: PersistentIdentifier) {
        guard let held = onScreen, held.id == invoice, !held.isAsking,
              let facts = held.presenter?.deletingTheTest else { return }
        onScreen?.testDeletionAsking = DeleteTestInvoiceAsking(
            invoice: invoice, number: facts.number, refusal: facts.refusal)
    }

    private func pressedTheTestDeletionPanel(_ press: DeleteTestInvoiceAsking.Press) {
        guard var asking = onScreen?.testDeletionAsking else { return }
        switch asking.press(press) {
        case .nothing:
            onScreen?.testDeletionAsking = asking
        case .close:
            onScreen?.testDeletionAsking = nil
        case .write:
            onScreen?.testDeletionAsking = asking
            changesBeingSaved.save(on: asking.invoice) { await deletedTheTest(asking.invoice) }
        }
    }

    /// Deletes the test invoice, then leaves it for where it was opened from. What
    /// was done is said on the list or the client's page the window lands on, there
    /// being no invoice left to say it over, and not said where it lands on the
    /// roster, which has no place for it. A refusal stays in the panel, over the
    /// invoice read again.
    private func deletedTheTest(_ invoice: PersistentIdentifier) async -> String? {
        guard let write = writeTestInvoiceDeletion else { return nil }
        let outcome = await write(invoice)
        if case .deleted = outcome { changesBeingSaved.wasDeleted(invoice) }
        guard var asking = onScreen?.testDeletionAsking, asking.invoice == invoice else {
            // The panel is gone, so a refusal has nowhere to be said. A delete that
            // landed is still said, once the invoice is no longer what is showing.
            readAgain()
            publishWhatIsOpen()
            if case .deleted(let said) = outcome, onScreen == nil { sayWhereItLanded(said) }
            return outcome.refusal
        }
        switch asking.finished(outcome) {
        case .stay:
            onScreen?.testDeletionAsking = asking
            readAgain()
            publishWhatIsOpen()
        case .leave(let said):
            leaveTheInvoice()
            sayWhereItLanded(said)
        }
        return outcome.refusal
    }

    /// Says what leaving an invoice did on the screen the window landed on, so it
    /// is never said later on a screen it is not about.
    private func sayWhereItLanded(_ done: String) {
        switch InvoiceOrigin.sentenceAfterLeaving(on: shell.selected) {
        case .invoices: saidOnTheList = done
        case .clients: doneOnTheClientsPage = (selectedClient, done)
        case .roster, .expenses, nil: break
        }
    }

    /// Which foot a sentence is said on, so a reader can tell the list's from a
    /// client's page's.
    static let listFootID = "invoice-list-foot"
    static let clientsPageFootID = "clients-page-foot"

    /// What a screen's foot says once an invoice has been left for it, the list's
    /// and a client's page's alike, reserved at the foot rather than laid over rows.
    private func footSentence(_ said: String, id: String) -> some View {
        Text(said)
            .typeFace(.detail)
            .foregroundStyle(OvationPalette.ink)
            .padding(.horizontal, 24)
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityAddTraits(.isStaticText)
            .accessibilityIdentifier(id)
    }

    private func actOnTheList(_ act: () -> Void) {
        saidOnTheList = nil
        act()
    }

    @ViewBuilder
    private var content: some View {
        switch shell.selected {
        case .roster:
            RosterPassView(presenter: roster)
        case .invoices:
            // THE SCREEN THE WINDOW OPENS ON (ovation#49). `RosterLaunch` selects
            // this whenever the roster has nothing to ask, which since ovation#298
            // is always, so this is the first thing Dan sees.
            //
            // A LIST THAT COULD NOT BE READ IS NOT AN EMPTY LIST. When the fetch
            // threw, `InvoiceListSource` raised a problem and produced nothing,
            // and the rail's status block carries it; drawing the empty state here
            // would say every invoice is paid and cleared, on no evidence (L10).
            // ovation#457. THE INVOICE TAKES THE WHOLE CONTENT AREA (round 1), so
            // the list goes away while it is open rather than sitting beside it.
            // Coming back to a list you recognise, with its scroll position and
            // the row that moved, is ovation#125.
            if let held = onScreen, let open = held.presenter {
                InvoiceScreenView(
                    presenter: open,
                    close: { leaveTheInvoice() },
                    setTime: writeTime == nil ? nil : { shoot, edge, time in
                        saveTime(shoot, edge, time, on: held.id)
                    },
                    setDueDate: writeDueDate == nil ? nil : { due in
                        saveDueDate(due, on: held.id)
                    },
                    waiting: held.waiting,
                    forgetRefusal: { onScreen?.waiting[keyPath: $0].forget() },
                    refused: held.refusedWrite,
                    changeFromScratch: writeFromScratch == nil ? nil : { change in
                        changeFromScratch(change, on: held.id)
                    },
                    // The rail's own move to Clients, so the two cannot differ.
                    openClients: { shell.go(to: .clients) },
                    answerTax: writeTaxStatus == nil ? nil : { client, status in
                        answerTax(client, status, on: held.id)
                    },
                    refusedTax: held.refusedTax,
                    addLine: writeLine == nil ? nil : { type, amount in
                        addLine(type, amount, on: held.id)
                    },
                    createType: writeServiceType == nil ? nil : { name, usual in
                        Task { await madeType(name, usual) }
                    },
                    refusedLine: held.refusedLine,
                    setDiscount: writeDiscount == nil ? nil : { discount in
                        setDiscount(discount, on: held.id)
                    },
                    discountSettled: held.discountSettled,
                    payment: paymentControls(for: held),
                    heldMoney: heldMoneyControls(for: held),
                    deletion: deletionControls(for: held),
                    review: reviewer == nil ? nil : { startReview() },
                    reviewOnceSaved: reviewOnceSaved,
                    refusedReview: held.refusedReview,
                    resend: reviewer == nil ? nil : { kind in startResend(kind) },
                    refusedResend: held.refusedResend,
                    menuActions: menuActions(for: held.id),
                    history: historyControls(for: held),
                    asking: askingControls(for: held),
                    correcting: correctionControls(for: held),
                    editingDraft: draftControls(for: held),
                    markUnsent: markUnsentControl(for: held),
                    now: now,
                    leaving: quitting?.leaving,
                    inspection: screenInspection)
                // THE SCREEN IS THE INVOICE'S, NOT THIS PLACE IN THE WINDOW'S. One
                // invoice can take another's place without the list between them
                // (New invoice pressed over an open one), and a screen kept by its
                // place would keep what it holds for itself, a panel left open or
                // a line half added, and draw it over the invoice that arrived.
                // The same invoice read again after a write keeps its identity,
                // and so keeps what is being typed.
                .id(held.id)
            } else if let invoices {
                InvoiceListView(presenter: invoices, heldMoney: heldMoney,
                                selected: $selectedInvoice,
                                open: openInvoice == nil ? nil : { id in actOnTheList { show((id, .list)) } },
                                review: reviewer == nil ? nil : { id in
                                    actOnTheList { startReviewFromTheList(id) }
                                },
                                remind: reviewer == nil ? nil : { id in
                                    actOnTheList { startReviewFromTheList(id, as: .reminder) }
                                })
                    // RESERVED AT THE FOOT, never laid over the rows, so a refusal
                    // cannot cover the last one at the real count (L189).
                    .safeAreaInset(edge: .bottom, spacing: 0) {
                        if let said = saidOnTheList { footSentence(said, id: Self.listFootID) }
                    }
                    .onDisappear { saidOnTheList = nil }
            } else {
                couldNotBeRead
            }
        case .clients:
            // ovation#568. A CLIENTS SCREEN THAT COULD NOT BE READ IS NOT AN EMPTY
            // ONE: it comes from the same read as the list, which raised a problem
            // for the failure, and drawing no names would say there are no clients.
            if let clients {
                ClientsView(presenter: clients, selected: $selectedClient,
                            writeTax: writeTaxStatus, writeTerm: writePaymentTerm,
                            acknowledgeShared: acknowledgeSharedAddress,
                            removePastAddress: writePastAddressRemoval,
                            open: openInvoice == nil ? nil : { id in openOnTheInvoiceScreen(id) },
                            recordPayment: writeDeposit == nil ? nil : { page in
                                doneOnTheClientsPage = nil
                                clientDeposit = ClientDeposit(for: page, today: .stamping(now()))
                            },
                            draftAgain: writeDraftAgain,
                            scroll: clientPageScroll)
                    .safeAreaInset(edge: .bottom, spacing: 0) {
                        if let done = doneOnTheClientsPage {
                            footSentence(done.said, id: Self.clientsPageFootID)
                        }
                    }
                    // About one client's page on one visit: another client's page,
                    // or the page met again later, is not what it describes.
                    .onChange(of: selectedClient) { _, now in
                        if doneOnTheClientsPage?.client != now { doneOnTheClientsPage = nil }
                    }
                    .onDisappear { doneOnTheClientsPage = nil }
                    .modifier(ClientDepositSheet(deposit: $clientDeposit, write: writeDeposit) { deposit, said in
                        guard shell.selected == .clients,
                              clients.page(for: selectedClient)?.clientID == deposit.clientID else { return }
                        doneOnTheClientsPage = (selectedClient, said)
                    })
            } else {
                clientsCouldNotBeRead
            }
        case .expenses:
            // Reachable only from a test today, because `go(to:)` refuses an
            // unbuilt destination. It is drawn rather than left blank so that
            // the state has a sentence if it is ever reached (L10).
            VStack(alignment: .leading, spacing: 6) {
                Text(shell.selected.title)
                    .typeStyle(.pageTitle)
                    .foregroundStyle(OvationPalette.ink)
                Text("This screen has not been built yet.")
                    .typeFace(.body)
                    .foregroundStyle(OvationPalette.soft)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .padding(24)
            .background(OvationPalette.background)
        }
    }

    /// The same state for the Clients screen, which comes from the same read.
    private var clientsCouldNotBeRead: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("The clients could not be read")
                .typeStyle(.pageTitle)
                .foregroundStyle(OvationPalette.ink)
            Text("No client's details can be seen or corrected until this is fixed. "
                 + "What went wrong is at the foot of the rail.")
                .typeFace(.body)
                .foregroundStyle(OvationPalette.soft)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .padding(24)
        .background(OvationPalette.background)
    }

    /// The state where the store opened and its invoices did not come out of it.
    /// It names what cannot be done rather than only that something failed, and it
    /// points at the rail, where the problem itself is written (L11, L111).
    private var couldNotBeRead: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("The invoices could not be read")
                .typeStyle(.pageTitle)
                .foregroundStyle(OvationPalette.ink)
            Text("Nothing can be sent, chased or marked paid until this is fixed. "
                 + "What went wrong is at the foot of the rail.")
                .typeFace(.body)
                .foregroundStyle(OvationPalette.soft)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .padding(24)
        .background(OvationPalette.background)
    }
}

/// ovation#99 and ovation#566. The foot of the rail's measurements and vocabulary, in
/// one place, because `RailFootTests` measures every short name against the same
/// column the view lays out.
enum RailFoot {
    /// The most open things named before the rest become "and N more".
    static let most = 2
    static let nameStyle: OvationType = .faultName
    static let readStyle: OvationType = .detail
    /// The space between a name and its Read, the design record's `gap: 8px`.
    static let gap: CGFloat = 8
    static let readWord = "Read"
    static let readIt = "I have read this"
    static let onlyWhileOpen = "Ovation only looks while it is open."

    /// The rail's own side padding, the foot's inset inside it, and the foot's
    /// padding inside its rule, each used by the view.
    static let railInset: CGFloat = 9
    static let footInset: CGFloat = 3
    static let footPadding: CGFloat = 9
    /// What a line has to itself: 166 points in a 208 point rail.
    static let column: CGFloat = OvationWindow.railWidth - 2 * (railInset + footInset + footPadding)

    struct Lines: Equatable {
        let shown: [Problem]
        let more: Int
        /// The grouping the lines were cut from, so a view names each line from the
        /// one pass rather than working it out again per line.
        let grouping: Grouping
    }

    /// Newest first, by when each was last raised, so a standing condition found
    /// again at this launch comes back to the top. A tie goes to the one recorded
    /// later. Problems that share one line (ovation#609) stand as their newest, and
    /// "and N more" counts lines, not problems.
    static func lines(for open: [Problem]) -> Lines {
        let grouping = Grouping(open)
        let newest = grouping.lines
        return Lines(shown: Array(newest.prefix(most)), more: max(newest.count - most, 0),
                     grouping: grouping)
    }

    /// Every line, newest first, each standing as its newest member: the foot's
    /// order and the list behind "and N more", which groups exactly as the foot does
    /// so two backups of one day are one entry there too.
    static func everyLine(for open: [Problem]) -> [Problem] { Grouping(open).lines }

    /// Every open problem on the same line as this one, newest first: itself alone
    /// unless its kind shares a line (ovation#609).
    static func members(of problem: Problem, among open: [Problem]) -> [Problem] {
        Grouping(open).members(of: problem)
    }

    /// What the open problems come to in the foot, worked out ONCE per render: each
    /// problem's name, which line it stands on, and each line's members (ovation#609).
    /// Names depend on what else is open, so asking per problem rescanned the whole
    /// list for every line drawn (L383, L471).
    struct Grouping: Equatable {
        /// One problem per line, newest first.
        let lines: [Problem]
        private let names: [Problem.ID: String]
        private let keys: [Problem.ID: String]
        private let membersByKey: [String: [Problem]]

        init(_ open: [Problem]) {
            var perKind: [ProblemKind: Int] = [:]
            for problem in open { perKind[problem.kind, default: 0] += 1 }
            var names: [Problem.ID: String] = [:]
            var keys: [Problem.ID: String] = [:]
            var members: [String: [Problem]] = [:]
            var lines: [Problem] = []
            for problem in RailFoot.newestFirst(open) {
                let name = problem.shortName(sharingKind: (perKind[problem.kind] ?? 0) > 1)
                // A kind that shares one line per name (ovation#609) is keyed by that
                // name; every other problem has a line of its own.
                let key = ProblemKind.sharingOneLine.contains(problem.kind)
                    ? "line:\(problem.kind.rawValue):\(name)" : "problem:\(problem.id)"
                names[problem.id] = name
                keys[problem.id] = key
                if members[key] == nil { lines.append(problem) }
                members[key, default: []].append(problem)
            }
            self.lines = lines
            self.names = names
            self.keys = keys
            self.membersByKey = members
        }

        /// What the foot calls this problem, the same as `Problem.shortName(among:)`.
        func name(of problem: Problem) -> String { names[problem.id] ?? problem.shortName }

        func members(of problem: Problem) -> [Problem] {
            keys[problem.id].flatMap { membersByKey[$0] } ?? [problem]
        }
    }

    /// What Read opens for a line: its one sentence, or each member's in turn, a
    /// broken backup's led by its time so two of one day are told apart (Dan,
    /// 2026-09-30).
    static func sentence(for members: [Problem]) -> String {
        guard members.count > 1 else { return members.first?.sentence ?? "" }
        return members.map { member in
            ProblemKind.archiveTime(member.subject).map { "Taken at \($0). \(member.sentence)" }
                ?? member.sentence
        }.joined(separator: "\n\n")
    }

    /// The one order the foot and the list behind "and N more" share.
    static func newestFirst(_ open: [Problem]) -> [Problem] {
        open.enumerated()
            .sorted { a, b in
                a.element.placedAt != b.element.placedAt
                    ? a.element.placedAt > b.element.placedAt
                    : a.offset > b.offset
            }
            .map(\.element)
    }

    /// Nothing at all when nothing is left over, because "and 0 more" is noise.
    static func moreSentence(_ more: Int) -> String? {
        more > 0 ? "and \(more) more" : nil
    }
}

/// One line of the foot: the short name, and Read at the line's right edge, where
/// every line's Read lines up, with what Read opens in a popover pointing at it.
///
/// ITS OWN VIEW SO ITS REAL WIDTH CAN BE MEASURED. The first build put a Spacer
/// between the name and Read inside a spaced stack, which spent the gap twice and
/// cut "2026 export written" short, while arithmetic over the name's width said it
/// fitted. `RailFootLineTests` lays this view out for every name and holds it to
/// the column.
struct RailFootLine: View {
    let name: String
    let read: () -> Void
    @Binding var isReading: Bool
    let reading: FootReading

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 0) {
            Text(name)
                .typeFace(RailFoot.nameStyle)
                .foregroundStyle(OvationPalette.railFault)
                .lineLimit(1)
            Spacer(minLength: RailFoot.gap)
            ActionWord(word: RailFoot.readWord, style: RailFoot.readStyle, press: read,
                       ground: .rail, spoken: "\(RailFoot.readWord): \(name)")
                .popover(isPresented: $isReading, arrowEdge: .trailing) { reading }
        }
    }
}

/// What Read opens: the whole sentence and "I have read this", on the page's paper,
/// in a popover pointing at Read. It sets its own appearance, because a popover is
/// its own window and does not inherit the screen's (PRD 43).
struct FootReading: View {
    let sentence: String
    let done: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(sentence)
                .typeFace(.sentence)
                .foregroundStyle(OvationPalette.ink)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
            ActionWord(word: RailFoot.readIt, style: .body, press: done)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .frame(width: 300, alignment: .leading)
        .background(OvationPalette.background)
        .ovationAppearance()
    }
}

/// What "and N more" opens: every open thing, newest first as the foot is, each with
/// its whole sentence and its own "I have read this". It reads the store as it draws,
/// so a notice read here leaves the list and a standing problem stays in it, exactly
/// as in the foot. Scrolls past a height, because the open list has no bound.
struct FootReadingList: View {
    @Bindable var problems: ProblemsStore
    let read: (Problem) -> Void

    var body: some View {
        let grouping = RailFoot.Grouping(problems.open)
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(Array(grouping.lines.enumerated()), id: \.element.id) { index, problem in
                    if index > 0 { Divider().overlay(OvationPalette.rule) }
                    let name = grouping.name(of: problem)
                    // ONE ENTRY PER FOOT LINE (ovation#609): a line shared by several
                    // reads each of them, and is read as a whole.
                    let members = grouping.members(of: problem)
                    VStack(alignment: .leading, spacing: 6) {
                        // Headed by the name the foot calls it, as the design record
                        // draws the list (rules/rail-foot.js, PRD 44f).
                        Text(name)
                            .typeFace(.railName)
                            .foregroundStyle(OvationPalette.ink)
                        Text(RailFoot.sentence(for: members))
                            .typeFace(.sentence)
                            .foregroundStyle(OvationPalette.ink)
                            .fixedSize(horizontal: false, vertical: true)
                            .textSelection(.enabled)
                        ActionWord(word: RailFoot.readIt, style: .body,
                                   press: { members.forEach(read) },
                                   spoken: "\(RailFoot.readIt): \(name)")
                    }
                    .padding(.vertical, 10)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 2)
        }
        .frame(width: 320)
        .frame(maxHeight: 440)
        .fixedSize(horizontal: false, vertical: true)
        .background(OvationPalette.background)
        .ovationAppearance()
    }
}
