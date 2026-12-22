// ovation#457, PRD 4, 4a, 5, 7, 8, 51a to 51l. The invoice, drawn.
//
// TRANSLATED FROM `docs/design/invoice.html`, NOT COPIED, on the same terms as
// `InvoiceListView` and `RosterPassView`: an action is a word rather than a
// button, the window chrome is the system's, and the type is the system's. That
// file is nine rounds settled with Dan, and the geometry below is its own.
//
// IT DECIDES NOTHING. Every string comes from `InvoiceScreenPresenter`. A
// decision made inside a view body can only be checked by rendering it, and the
// states that matter here are the ones no ordinary fixture produces.
//
// IT HOLDS NO CONTEXT AND WRITES NOTHING, which is PRD 51l and ovation#440.
// `scripts/check-forbidden-constructs.sh` refuses a view that holds a
// `ModelContext` or calls `save`, and this screen is the one that rule was
// written ahead of.
//
// THE COLUMNS ARE FIXED RATHER THAN AUTO, which is the design record's own
// reasoning and the same as the list's date column: an auto column is sized per
// row, so the figures stop lining up the moment a second line is added.
//
// WHAT IS NOT HERE YET, and is deliberately not drawn as a control that does
// nothing (L109, ovation#450): adding a line and choosing its type (round A),
// the discount (round 5), the due date terms panel (round 8), the Edit menu's
// rare actions, and recording a payment. Each has
// its own issue and each arrives as a control when it arrives at all. A word
// that looks pressable and is not is the defect this screen must not ship.
import SwiftData
import SwiftUI

struct InvoiceScreenView: View {

    let presenter: InvoiceScreenPresenter

    /// Leaving the invoice. Coming back to a list you recognise is ovation#125,
    /// which owns the scroll position and the row that moved; this is only the
    /// way out.
    let close: () -> Void

    /// Which end of a shoot a time belongs to.
    enum Edge { case start, end }

    /// Writing a time Dan has typed, or nil where nothing can write it (every
    /// hosted test written before this, and any caller with no store). The write
    /// itself is `ShootTimesWriter`, reached through the app, because a view may
    /// not hold a context (PRD 51l, ovation#440).
    var setTime: ((PersistentIdentifier, Edge, ClockTime?) -> Void)?
    /// ovation#473. What saving a due date does, or nil where the caller has
    /// nowhere for it to go yet.
    var setDueDate: ((BusinessDate) -> Void)?
    /// ovation#1014. What each of this screen's panels that asks for a change waits
    /// on, held by whoever hears the answers. A panel closes when its answer is
    /// saved and never on the press, says a refusal inside itself while it is open,
    /// and until the answer arrives cannot be cancelled and no other of its kind
    /// opens, so the answer is said in the panel that asked.
    var waiting = Waiting()

    struct Waiting: Equatable {
        /// The date panels', one for all of them. A date's refusal the panel cannot
        /// say, the head says, so it is never missing and never drawn twice.
        var date = PanelAnswer()
        /// A written line's panel's. Said beneath the lines once the panel is gone.
        var line = PanelAnswer()
        /// The new service type panel's. Said beneath the lines once it is gone.
        var newType = PanelAnswer()
    }

    /// Drops the refusal one panel's answer holds: it has been read, or a change
    /// is about to be asked for that it does not answer.
    var forgetRefusal: ((WritableKeyPath<Waiting, PanelAnswer>) -> Void)?

    /// Which empty time fields Dan has asked to fill in. Local to the screen and
    /// deliberately not stored: it is a state of this viewing, and reopening the
    /// invoice should show the word again rather than a picker over nothing.
    @State private var revealed: Set<String> = []

    /// Why the last write was refused, or nil. Shown in the head, beside the times
    /// it is about, because the thing stopping the invoice should be answerable
    /// where it is said, which is the design record's own rule for the tax status.
    var refused: String?

    /// ovation#914. Choosing the client, the kind or the date of the work on a
    /// draft made from scratch, or nil where the caller has nowhere to put them, in
    /// which case the head says all three as text and offers no control.
    var changeFromScratch: ((FromScratchChange) -> Void)?
    /// ovation#937. Takes the window to the Clients screen, which the client list
    /// of a draft made from scratch offers when the store holds no client.
    var openClients: (() -> Void)?
    /// Whether the panel the date of the work is typed into is open. Held here for
    /// the reason `anotherDateIsOpen` is: the panel floats over this whole screen.
    @State private var workDateIsOpen = false

    /// ovation#457. Recording the client's tax status, or nil where the caller has
    /// nowhere to put it.
    ///
    /// NIL STATES THE QUESTION AND OFFERS NO ANSWERS, rather than two words that
    /// look pressable and are not, which is the defect ovation#450 named and this
    /// screen's own header says it must not ship (L109).
    var answerTax: ((PersistentIdentifier, TaxStatus) -> Void)?
    /// Why the last answer was not recorded, said rather than swallowed (L109).
    var refusedTax: String?

    /// ovation#457, PRD 5.4. Adding a line of a chosen type at a typed amount, or
    /// nil where the caller has nowhere to put it, in which case the word is not
    /// drawn at all rather than drawn dead (L109, ovation#450).
    var addLine: ((PersistentIdentifier, Money) -> Void)?
    /// Making a service type from inside the invoice, or nil where nothing can.
    /// NIL DROPS THE LIST'S TRAILING ENTRY rather than offering a word that opens
    /// nothing.
    var createType: ((String, Money?) -> Void)?
    /// Why the last line or type was not written, said rather than swallowed.
    var refusedLine: String?

    /// ovation#457, PRD 5.4a. Changing this invoice's discount, or taking it off
    /// when given nothing. Nil where the caller has nowhere to put it, in which
    /// case the figure is still drawn and the controls are not (L651).
    var setDiscount: ((Discount?) -> Void)?
    /// How many discount writes have FINISHED, saved or refused, counted by the
    /// shell. The field is refilled from the store each time it moves, because a
    /// refused write changes nothing the store's own reseed can see, and the field
    /// would otherwise keep a value the invoice does not carry (L415, ovation#495).
    var discountSettled = 0

    /// What is in the discount's value field, and which unit it is in.
    ///
    /// THE TYPING IS THIS SCREEN'S AND THE VALUE IS THE STORE'S. The field holds
    /// what is being typed, and every time the store's answer changes it is
    /// seeded again from that answer, so a committed value comes back in its
    /// canonical form and nothing typed is silently kept over what was saved
    /// (L646, L14).
    @State private var discountTyped = ""
    @State private var discountIsPercent = true

    /// The line being added, or nil where none is. Local to this viewing, like
    /// the revealed times above it: a row half built is a state of looking at the
    /// screen, not of the invoice.
    ///
    /// ONE OPTIONAL VALUE (ovation#489). It was a flag and an optional type, kept
    /// apart so "no row" and "a row with no type yet" stayed two facts (L544);
    /// `LineBeingAdded` keeps them two, and nil is "no row". Escape has to see
    /// the type, the amount and the open list at once, which is why they moved
    /// into one value.
    ///
    /// NOT PRIVATE, AND NOTHING IN THE APP SETS IT. The shell builds this screen
    /// without it, so it starts at nil; the shot suites start it with a row open,
    /// because a picture cannot press Add a line (L606).
    @State var lineBeingAdded: LineBeingAdded? = nil
    @State private var panelIsOpen = false
    /// Whether the due date's "Another date..." panel is open. Held here, not in
    /// `DueDateControl`, because the panel floats over this whole screen and the
    /// control is a word in its foot (ovation#547).
    @State private var anotherDateIsOpen = false
    @State private var typedName = ""
    @State private var typedUsual = ""
    /// The name of a type just asked for, until it appears in the list. The
    /// design record settles that a type made from the panel becomes the row's
    /// type, and the name is what identifies it: `ServiceTypeWriter` refuses a
    /// duplicate, so a name names exactly one type.
    @State private var awaitingType: String?

    /// ovation#510. Everything the screen needs to record a payment and clear a
    /// check, or nil where the caller has nowhere for either to go, in which case
    /// the foot draws Record a payment quiet rather than pressable (L678) and no
    /// Mark cleared is offered.
    ///
    /// ONE VALUE RATHER THAN SIX ARGUMENTS, because they are one arrangement: the
    /// host owns whether the sheet is open and whether a press is in flight, and
    /// the screen only asks for those things.
    var payment: PaymentControls?

    struct PaymentControls {
        var isOpen = false
        var isRecording = false
        /// Why the last press was not recorded, in the recorder's own words.
        var refused: String?
        /// Why the last Mark cleared did nothing, said beside the Total (L109).
        var refusedClearing: String?
        var open: () -> Void
        var record: (PaymentEntry) -> Void
        var close: () -> Void
        var markCleared: (PersistentIdentifier) -> Void
        /// The sheet's form changed, so a refusal of the last press no longer
        /// answers anything.
        var edited: () -> Void = {}
    }

    /// ovation#185, PRD 14i and 14j. Putting the client's held money on this
    /// invoice and taking it back off, or nil where the caller has nowhere for
    /// either to go, in which case the held money lines are still said and
    /// neither `Remove` nor `Use it here` is offered (L109).
    var heldMoney: HeldMoneyControls?

    struct HeldMoneyControls {
        /// Why the last press did nothing, in the allocator's own words, said
        /// under the lines it answers (L109).
        var refused: String?
        /// `Use it here` or `Use it`, handed the invoice the offer was made on.
        var apply: (PersistentIdentifier) -> Void
        /// `Remove`, handed the invoice the applied line is on.
        var remove: (PersistentIdentifier) -> Void
    }

    /// ovation#96, ovation#692, PRD 1b and 14o. The deposit panel's state and what
    /// its buttons do, for Delete this draft or for canceling a numbered draft never
    /// sent (ovation#946), or nil where the caller has nowhere for the press to go,
    /// in which case the Edit menu's entry is disabled and no panel opens.
    var deletion: DeletionControls?

    struct DeletionControls {
        var isOpen = false
        /// Whether a delete or cancel is being written now, so the panel says it
        /// started and cannot be pressed twice while it is.
        var isDeleting = false
        /// Why the last press deleted or canceled nothing, in the writer's own words.
        var refused: String?
        /// Delete, or Cancel where `cancels`, handed what happened to any money on the draft.
        var delete: (CancelledInvoiceMoney?) -> Void
        var close: () -> Void
        /// The panel's answer changed, so a refusal of the last press no longer
        /// answers anything.
        var edited: () -> Void = {}
        /// Whether the open panel cancels a numbered draft never sent rather than
        /// deleting one, asking about its deposit the same way (ovation#946).
        var cancels = false
    }

    /// Opening the review, or nil where the caller has nowhere for it to go yet.
    /// NIL DRAWS THE WORD QUIET RATHER THAN HIDING IT, so the foot does not change
    /// shape depending on what is wired (L678).
    var review: (() -> Void)?
    /// Why the last Review could not be opened, or nil (ovation#42). Said at the foot,
    /// beside the word it answers, so a press that opened nothing is never silent.
    var refusedReview: String?

    /// ovation#548. Sending this sent invoice again, as a reminder or a copy, through
    /// the one review sheet, or nil where this launch has nowhere to send from. NIL
    /// DRAWS THE WORD UNPRESSABLE rather than hiding it, as Review's nil does, so the
    /// foot does not change shape with what is wired (L678).
    var resend: ((InvoiceMailKind) -> Void)?
    /// Why the last Remind or Send a copy did not open the sheet, said on the line
    /// above the foot (L109, ovation#1080).
    var refusedResend: String?

    /// ovation#1015, PRD 13d. What the Edit menu runs for each of its entries the
    /// foot also draws, the same closures the menu is given. AN ENTRY MISSING HERE
    /// DRAWS ITS WORD UNPRESSABLE, where the menu greys it for the same reason.
    var menuActions: [InvoiceEditCommand.Entry: () -> Void] = [:]

    /// ovation#556, PRD 51d and 51o. The history pane's state and its one control, or
    /// nil where the caller holds no pane, in which case no History word is drawn.
    var history: HistoryControls?

    struct HistoryControls {
        var isOpen: Bool
        /// The entries marked as just recorded, which Record sets (PRD 51o).
        var marked: Set<String>
        /// History and Hide history. Closing clears the mark.
        var toggle: () -> Void
        /// ovation#949, PRD 11j. What pressing Open PDF has come to on this
        /// invoice's sends since it was read.
        var pdfPresses = InvoiceHistory.PDFPresses()
        /// Open PDF on one send, or nil where this launch has nothing to open a
        /// file with. NIL DRAWS THE WORDS UNPRESSABLE rather than hiding them, as
        /// Remind's nil does.
        var openPDF: ((InvoiceHistory.Entry) -> Void)?
    }

    /// PRD 51i. The asking panel floating over this screen, or nil while there is
    /// none. One slot, whatever is being asked, because the screen asks one thing
    /// at a time.
    var asking: AskingControls?

    struct AskingControls {
        var panel: AskingPanelContent
        var press: (AskingPanelContent.Action) -> Void
        /// What Escape does, or nil where the panel is held open.
        var escape: (() -> Void)?
    }

    /// ovation#951, PRD 11a to 11e. What this screen does with the correction
    /// waiting on its invoice, or nil where none waits or nothing can write one,
    /// and then the correction is drawn with nothing to press.
    var correcting: CorrectionControls?

    /// ovation#1053, PRD 11r. What this screen does with a draft's lines and shoots,
    /// or nil where nothing can write one.
    var editingDraft: DraftControls?

    /// The written line whose panel is open, and the shoot whose date panel is.
    /// The screen's own, since each is this viewing's and writes nothing until Save.
    @State private var lineBeingChanged: InvoiceScreenPresenter.LineChange?
    @State private var shootDayBeingChanged: InvoiceScreenPresenter.Correcting.ShootDay?

    /// How a test finds the pane.
    static let historyPaneID = "invoice-history-pane"
    /// What a screen reader hears after the payment just recorded.
    static let justRecorded = "just recorded"

    /// Lets a hosted test reach this screen's `@State` while it is on screen
    /// (ovation#485), which is how the line being added is driven the way Dan
    /// drives it. Nothing in the app sends to it.
    ///
    /// THE SHELL HANDS ITS OWN, because it builds this screen again whenever its
    /// body runs, and a test can only hold the one that outlives each building.
    var inspection = Inspection<InvoiceScreenView>()

    /// The design record's own column widths, named once so the header and every
    /// row are laid out by one declaration and cannot drift apart (L553).
    private enum Column {
        static let hours: CGFloat = 66
        static let rate: CGFloat = 92
        static let amount: CGFloat = 96
        static let gap: CGFloat = 14
        static let sideMargin: CGFloat = 24
    }

    var body: some View {
        // WHERE THERE IS ROOM THE PANE PUSHES THE INVOICE ACROSS (PRD 51d, Dan
        // 2026-09-07): it takes its width from the layout, so the invoice beside it
        // genuinely narrows, and the two move together on the app's one slide.
        // WHERE THERE IS NOT, IT COVERS THE RIGHT OF THE INVOICE BELOW ITS HEAD (Dan,
        // 2026-09-28, ovation#597): the invoice keeps its full width underneath and
        // nothing reflows, and the head, with Hide history and Back to the list,
        // stays whole. Which one is decided by the width alone (`HistoryLayout`).
        GeometryReader { space in
            let layout = HistoryLayout.forWidth(space.size.width)
            if let history, layout == .cover {
                VStack(alignment: .leading, spacing: 0) {
                    top
                    ZStack(alignment: .topTrailing) {
                        invoiceBody
                        historyPane(history, covering: true)
                    }
                }
                // THE WHOLE WIDTH, SAID HERE rather than left to whatever the body
                // inside happens to ask for, because keeping it is the promise the
                // cover makes (PRD 51d): the push branch below says the same.
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            } else {
                HStack(spacing: 0) {
                    VStack(alignment: .leading, spacing: 0) {
                        top
                        invoiceBody
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    if let history { historyPane(history, covering: false) }
                }
            }
        }
        .ovationMotion(.slide, value: history?.isOpen ?? false)
        .background(OvationPalette.background)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .overlay {
            // FLOATING, never a system sheet, which would hang from the title bar
            // (PRD 48a). Delete this draft, the asking panel, the line panel and a
            // date panel reach the whole window, as their settled designs draw them.
            // The payment sheet and the new service type panel reach this screen
            // alone.
            if let deletion, deletion.isOpen,
               let facts = deletion.cancels ? presenter.cancelling?.deposit : presenter.deletion {
                DeleteDraftPanel(facts: facts, refused: deletion.refused,
                                 isDeleting: deletion.isDeleting, delete: deletion.delete,
                                 close: deletion.close, edited: deletion.edited)
            } else if let asking {
                Self.askingSheet(asking)
            } else if let payment, payment.isOpen, let starts = presenter.paymentStarts {
                PaymentSheet(number: starts.number, starts: starts, refused: payment.refused,
                             isRecording: payment.isRecording, record: payment.record,
                             close: payment.close, edited: payment.edited)
            } else if panelIsOpen {
                FloatingSheet(below: 0, escape: cancelTheNewType) { newTypePanel }
            } else if let line = lineBeingChanged, let change = changeTheLines {
                Self.lineSheet(line, types: presenter.serviceTypes, refused: waiting.line.refused,
                               change: change, close: cancelTheLine,
                               edited: { drop(\.line) })
            } else if let day = shootDayBeingChanged, let change = changeTheLines {
                Self.shootDaySheet(day, booked: presenter.bookings, refused: waiting.date.refused,
                                   change: change, close: cancelTheDate, edited: { drop(\.date) })
            } else if anotherDateIsOpen, presenter.mayEdit, let save = dueSetter,
                      let first = presenter.dueChoices.first {
                Self.dateSheet(AnotherDatePanel(
                    due: presenter.due, example: first.day, booked: presenter.bookings,
                    refused: waiting.date.refused, save: save, close: cancelTheDate,
                    edited: { drop(\.date) }))
            } else if workDateIsOpen, let head = presenter.fromScratch,
                      let change = changeFromScratch {
                Self.dateSheet(AnotherDatePanel(
                    asks: .workDay, due: head.workDay ?? "", example: head.today,
                    booked: presenter.bookings, refused: waiting.date.refused,
                    save: { change(.workDay($0)) }, close: cancelTheDate,
                    edited: { drop(\.date) }))
            }
        }
        // A PANEL CLOSES ON THE ANSWER, never on the press: a change that was read
        // can still be refused by whatever writes it, and the panel is where that
        // is said.
        .onChange(of: waiting.date.saved) { _, _ in closeTheDatePanels() }
        .onChange(of: waiting.line.saved) { _, _ in lineBeingChanged = nil }
        .onChange(of: waiting.newType.saved) { _, _ in panelIsOpen = false }
        .onChange(of: presenter.fromScratch == nil) { _, gone in
            if gone { workDateIsOpen = false }
        }
        // A panel that can no longer be drawn is closed, not left pending to open
        // on its own when the invoice can be edited again.
        .onChange(of: canAskAnotherDate) { _, can in
            if !can { anotherDateIsOpen = false }
        }
        .onChange(of: changeTheLines == nil) { _, gone in
            if gone {
                lineBeingChanged = nil
                shootDayBeingChanged = nil
            }
        }
        .ovationAppearance()
        .onReceive(inspection.notice) { inspection.visit(self, $0) }
    }

    /// The band a waiting correction says itself in, then the head.
    private var top: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let correcting = presenter.correction { correctionBand(correcting) }
            head
        }
    }

    /// How a test finds the band.
    static let correctionBandID = "invoice-correction-band"

    /// A CORRECTION SAYS IT IS ONE, AND THAT IT IS NOT SENT, ABOVE THE CLIENT'S NAME
    /// (`docs/design/settled/edit-and-resend.html`, D3), so no figure beneath it is
    /// read as what the client was told. Its one word sends the version the client
    /// has, which is the foot's own second word moved to where that version is named.
    private func correctionBand(_ correcting: InvoiceScreenPresenter.Correcting) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(correcting.accepted?.band(self.correcting?.applying) ?? correcting.band)
                    .font(.system(size: 13))
                    .foregroundStyle(OvationPalette.soft)
                    .fixedSize(horizontal: false, vertical: true)
                if let kind = correcting.bandSends, let word = correcting.bandWord, let resend {
                    ActionWord(word: word, size: 13, press: { resend(kind) }, treatment: .heldBack)
                        .fixedSize()
                }
                CorrectionTryAgain(correcting: correcting, controls: self.correcting)
            }
            if let refusedResend {
                Text(refusedResend)
                    .font(.system(size: 12.5))
                    .foregroundStyle(OvationPalette.soft)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.horizontal, Column.sideMargin)
        .padding(.vertical, 9)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(OvationPalette.sunk)
        .overlay(alignment: .bottom) { Divider().overlay(OvationPalette.rule) }
        .accessibilityIdentifier(Self.correctionBandID)
    }

    /// What changes the waiting correction, or nil where there is none to change:
    /// no correction waits, its send may have gone out, or nothing can write it.
    private var changeTheCorrection: ((CorrectionChange) -> Void)? {
        guard presenter.correction?.mayChange == true else { return nil }
        return correcting?.change
    }

    /// What changes a written line, redates a shoot or takes one off: the waiting
    /// correction where one waits, and the draft otherwise, where it may still change.
    private var changeTheLines: ((CorrectionChange) -> Void)? {
        guard presenter.correction == nil else { return changeTheCorrection }
        guard presenter.mayEdit else { return nil }
        return editingDraft?.change
    }

    /// What a time typed in the head does: it changes the waiting correction where
    /// one waits, and the draft otherwise. DECIDED BY WHAT THE SCREEN DRAWS, so a
    /// draft's writer is never handed a correction's row.
    private var timeSetter: ((InvoiceScreenPresenter.TimedShoot, Edge, ClockTime?) -> Void)? {
        guard presenter.correction == nil else {
            return changeTheCorrection.map { change in
                { shoot, edge, time in
                    guard let time else { return }
                    change(edge == .start ? .startTime(shoot: shoot.charged, time)
                                          : .endTime(shoot: shoot.charged, time))
                }
            }
        }
        return setTime.map { set in { shoot, edge, time in set(shoot.id, edge, time) } }
    }

    /// The same for the due date.
    private var dueSetter: ((BusinessDate) -> Void)? {
        guard presenter.correction == nil else {
            return changeTheCorrection.map { change in { change(.dueDate($0)) } }
        }
        return setDueDate
    }

    /// And for a line added beneath the table.
    private var lineAdder: ((PersistentIdentifier, Money) -> Void)? {
        guard presenter.correction == nil else {
            return changeTheCorrection.map { change in
                { type, amount in change(.addLine(type: type, amount: amount)) }
            }
        }
        return addLine
    }

    /// Everything below the head: the lines, the money and the foot, which the pane
    /// covers the right of at half screen.
    private var invoiceBody: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let band = presenter.cancelledBand { cancelledBand(band) }
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    columnHeader
                    ForEach(presenter.lines) { line(for: $0) }
                    if lineBeingAdded != nil {
                        addingRow
                        cancelWord
                    } else if offersALine {
                        addWord
                    }
                    if let refusedBeneathTheLines { refusal(refusedBeneathTheLines) }
                    money
                    if let question = presenter.taxQuestion { taxQuestion(question) }
                }
            }
            Spacer(minLength: 0)
            if presenter.drawsTheFoot {
                footWarnings
                foot
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        // THE WIDTH IT WAS LAID OUT AT, published so the promise that the invoice
        // keeps its full width under the covering pane is measured on the laid out
        // screen rather than read off the source (ovation#597, L606).
        .background {
            GeometryReader { laid in
                Color.clear.preference(key: InvoiceBodyWidth.self, value: laid.size.width)
            }
        }
    }

    /// The asking panel as this screen floats it: over the whole window, on the
    /// veil its settled designs draw, closing on Escape only where the panel allows.
    /// Named so the design score draws the same composition the screen does.
    static func askingSheet(_ asking: AskingControls) -> some View {
        FloatingSheet(below: 0, dim: .faint, reach: .window, place: .top(AskingPanel.top),
                      lift: .panel, escape: asking.escape) {
            AskingPanel(content: asking.panel, press: asking.press)
        }
    }

    /// The panel that changes one written line of a correction, as this screen
    /// floats it: over the asking panel's own veil, which its settled design draws
    /// it on. Named so the design score draws the same composition the screen does.
    ///
    /// IT LEAVES THE PANEL OPEN ON SAVE AND ON REMOVE: whoever hears the corrector's
    /// answer closes it once the change is saved, and hands a refusal back as
    /// `refused`.
    static func lineSheet(_ line: InvoiceScreenPresenter.LineChange,
                          types: [InvoiceScreenPresenter.ServiceChoice],
                          refused: String? = nil,
                          change: @escaping (CorrectionChange) -> Void,
                          close: @escaping () -> Void,
                          edited: @escaping () -> Void = {}) -> some View {
        FloatingSheet(below: 0, dim: .faint, reach: .window, place: .top(AskingPanel.top),
                      lift: .panel, escape: close) {
            CorrectionLinePanel(
                line: line, types: types, refused: refused,
                save: { type, priced in
                    switch priced {
                    case .amount(let amount):
                        change(.line(line.line, type: type, amount: amount))
                    case .hours(let hours, let rate):
                        change(.hourlyLine(line.line, type: type, hours: hours, rate: rate))
                    }
                },
                remove: { change(.removeLine(line.line)) },
                close: close, edited: edited)
        }
    }

    /// The panel that changes the day of one shoot of a correction or a draft, as
    /// this screen floats it.
    static func shootDaySheet(_ day: InvoiceScreenPresenter.Correcting.ShootDay,
                              booked: [ClientBooking],
                              refused: String? = nil,
                              change: @escaping (CorrectionChange) -> Void,
                              close: @escaping () -> Void,
                              edited: @escaping () -> Void = {}) -> some View {
        dateSheet(AnotherDatePanel(asks: .shootDay, due: day.day, example: day.example,
                                   booked: booked, refused: refused,
                                   save: { change(.shootDay(shoot: day.shoot, $0)) },
                                   close: close, edited: edited))
    }

    /// A date panel as this screen floats it, whichever date it asks for: on the
    /// asking panel's veil over the whole window, its top where the settled design
    /// puts it. Named so the design score and the hosted tests draw the
    /// composition the screen does.
    static func dateSheet(_ panel: AnotherDatePanel) -> some View {
        FloatingSheet(below: 0, dim: .faint, reach: .window, place: .top(56), lift: .panel,
                      escape: panel.close) { panel }
    }

    // MARK: asking for a date

    /// Whether a date panel is on screen. EACH FLAG WITH THE OVERLAY'S OWN
    /// CONDITION FOR DRAWING IT, so a refusal that also takes the panel away is
    /// said in the head in the same pass, not hidden behind a flag with no panel
    /// under it.
    private var aDatePanelIsOpen: Bool {
        (anotherDateIsOpen && canAskAnotherDate)
            || (workDateIsOpen && presenter.fromScratch != nil && changeFromScratch != nil)
            || (shootDayBeingChanged != nil && changeTheLines != nil)
    }

    /// A date's refusal where no panel is open to say it: a term chosen from the
    /// due date's list, which closes on the press, or a date whose panel went
    /// because the invoice changed underneath the screen.
    private var refusedDateAtRest: String? {
        waiting.date.refusedAtRest(panelIsOpen: aDatePanelIsOpen)
    }

    /// A line's or a type's refusal where no panel is open to say it. The shell
    /// keeps only the last of them, so at most one is said.
    private var refusedBeneathTheLines: String? {
        refusedLine
            ?? waiting.line.refusedAtRest(panelIsOpen: lineBeingChanged != nil && changeTheLines != nil)
            ?? waiting.newType.refusedAtRest(panelIsOpen: panelIsOpen)
    }

    /// Drops the refusal one panel's answer holds, where there is one: it has been
    /// read, or it is not about the change now being asked for.
    private func drop(_ panel: WritableKeyPath<Waiting, PanelAnswer>) {
        if waiting[keyPath: panel].refused != nil { forgetRefusal?(panel) }
    }

    /// Opens a panel with nothing said in it: a refusal of an earlier change is not
    /// the answer to the one about to be typed. NOT WHILE A CHANGE OF ITS KIND IS
    /// WITH ITS WRITER, or that change's answer would be said in this panel.
    private func ask(_ panel: WritableKeyPath<Waiting, PanelAnswer>, _ open: () -> Void) {
        guard waiting[keyPath: panel].mayClose else { return }
        drop(panel)
        open()
    }

    private func askForADate(_ open: () -> Void) { ask(\.date, open) }

    private func closeTheDatePanels() {
        anotherDateIsOpen = false
        workDateIsOpen = false
        shootDayBeingChanged = nil
    }

    /// Cancel and Escape. A refusal read in the panel goes with it, or the head
    /// would start saying it once the panel is gone. NOT WHILE A DATE IS WITH ITS
    /// WRITER: the date may already be saved, and the answer to the press is what
    /// closes the panel then.
    private func cancelTheDate() {
        guard waiting.date.mayClose else { return }
        closeTheDatePanels()
        drop(\.date)
    }

    /// Cancel and Escape on a written line's panel, by the date panels' rule.
    private func cancelTheLine() {
        guard waiting.line.mayClose else { return }
        lineBeingChanged = nil
        drop(\.line)
    }

    /// Cancel and Escape on the new type panel, by the same rule.
    private func cancelTheNewType() {
        guard waiting.newType.mayClose else { return }
        panelIsOpen = false
        drop(\.newType)
    }

    /// How a test finds the band.
    static let cancelledBandID = "invoice-cancelled-band"

    /// A CANCELLED INVOICE SAYS SO ABOVE ITS LINES, UNDER THE HEAD, where it is
    /// read before anything else (Dan, ovation#47). The lines beneath stay at full
    /// strength, so the invoice as it was sent is still legible.
    private func cancelledBand(_ says: String) -> some View {
        Text(says)
            .font(.system(size: 13, weight: .medium))
            .foregroundStyle(OvationPalette.ink)
            .padding(.horizontal, Column.sideMargin)
            .padding(.vertical, 9)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(OvationPalette.chrome)
            .overlay(alignment: .bottom) { Divider().overlay(OvationPalette.rule) }
            .accessibilityIdentifier(Self.cancelledBandID)
    }

    /// The width the invoice's lines, money and foot were laid out at, or -1 before
    /// any layout.
    struct InvoiceBodyWidth: PreferenceKey {
        static let defaultValue: CGFloat = -1
        static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
            value = max(value, nextValue())
        }
    }

    // MARK: the history (ovation#556)

    /// THE WIDTH IS 300, DAN'S (PRD 51d), and the CONTENT is held at that width while
    /// the pane's own width slides, so the text does not squash and re-wrap on every
    /// frame of the slide, which is the design record's `.hpane > *` rule.
    private func historyPane(_ history: HistoryControls, covering: Bool) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("History")
                .font(.system(size: 10.5, weight: .bold))
                .tracking(1.37)
                .textCase(.uppercase)
                .foregroundStyle(OvationPalette.faint)
                .padding(.horizontal, 18)
                .padding(.top, 13)
                .padding(.bottom, 10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .overlay(alignment: .bottom) { Divider().overlay(OvationPalette.rule) }
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    let entries = presenter.history.entries
                    ForEach(Array(entries.enumerated()), id: \.element.id) { index, entry in
                        historyRow(entry,
                                   pdf: history.pdfPresses.line(for: entry.id,
                                                                atRest: presenter.pdfLines[entry.id]),
                                   open: history.openPDF,
                                   marked: history.marked.contains(entry.id),
                                   last: index == entries.count - 1)
                    }
                    // WHAT WAS NEVER RECORDED IS SAID, quietly, beneath what was,
                    // rather than guessed at (L192).
                    ForEach(presenter.history.unrecorded, id: \.self) { missing in
                        Text(missing)
                            .font(.system(size: 11.5))
                            .foregroundStyle(OvationPalette.quiet)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.horizontal, 18)
                            .padding(.top, 10)
                    }
                }
                .padding(.vertical, 6)
            }
        }
        .frame(width: Self.historyWidth, alignment: .topLeading)
        .frame(maxHeight: .infinity, alignment: .top)
        .frame(width: history.isOpen ? Self.historyWidth : 0, alignment: .leading)
        .clipped()
        .background(OvationPalette.chrome)
        .overlay(alignment: .leading) {
            if history.isOpen { Rectangle().fill(OvationPalette.rule).frame(width: 1) }
        }
        // LYING OVER THE INVOICE IT CASTS A SHADOW, the round's own (ovation#597), so it
        // reads as a pane above the page rather than the page ending there. Pushing,
        // it sits beside the invoice and casts none. COMPOSITED FIRST, so the shadow
        // is the pane's outline: without it every row with a background of its own,
        // the payment just recorded among them, cast one of its own inside the pane.
        .compositingGroup()
        .shadow(color: covering && history.isOpen ? OvationPalette.coverShadow : .clear,
                radius: 13, x: -10, y: 0)
        // CLOSED IS GONE for a screen reader too, not a list read out from behind
        // a pane nobody can see.
        .accessibilityHidden(!history.isOpen)
        .accessibilityIdentifier(Self.historyPaneID)
    }

    /// PRD 51d's width, settled against 220, 272 and 330.
    static let historyWidth: CGFloat = 300

    /// Whether the history pushes the invoice across or covers the right of it.
    enum HistoryLayout: Equatable {
        case push
        case cover

        /// PRD 51d: the narrowest the invoice may be beside the pane, the width it has
        /// in the full 1064 point window.
        static let narrowestInvoice: CGFloat = 556

        /// BY THE WIDTH LEFT TO THE INVOICE BESIDE THE PANE, never by a window size
        /// named here (ovation#597): at 1064 the screen is 856 wide and the invoice
        /// keeps 556 beside the pane, so it pushes; at 860 the screen is 652 and only
        /// 352 would be left, so it covers.
        static func forWidth(_ width: CGFloat) -> HistoryLayout {
            width - historyWidth >= narrowestInvoice ? .push : .cover
        }
    }

    /// One entry: when, in the figures face, and what was done with the detail
    /// beneath it (the design record's `.hev`).
    ///
    /// A SEND CARRIES ONE MORE LINE (ovation#949, PRD 11j): Open PDF under who it
    /// went to, or the sentence that stands in its place. A press that opened
    /// nothing says why and keeps a control under the sentence, Try again, so the
    /// way back is where the fault is said.
    ///
    /// THE ENTRY IS ONE ELEMENT TO A SCREEN READER AND OPEN PDF IS ANOTHER. An
    /// element said as one sentence swallows any button inside it, so the control
    /// sits outside the words it belongs to.
    private func historyRow(_ entry: InvoiceHistory.Entry, pdf: InvoiceHistory.PDFLine?,
                            open: ((InvoiceHistory.Entry) -> Void)?,
                            marked: Bool, last: Bool) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(entry.when)
                .font(.system(size: 11.5, design: .monospaced))
                .monospacedDigit()
                .foregroundStyle(OvationPalette.faint)
                .frame(width: 74, alignment: .leading)
                // Said with the entry's own sentence, below.
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(entry.what)
                        .font(.system(size: 13))
                        .foregroundStyle(OvationPalette.ink)
                    ForEach([entry.more, entry.was].compactMap { $0 }, id: \.self) { quiet in
                        Text(quiet)
                            .font(.system(size: 11.5))
                            .foregroundStyle(OvationPalette.quiet)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if let pdf, let said = pdf.said {
                        pdfSaid(said, isAFault: pdf.isARefusal)
                            .padding(.top, 2)
                    }
                }
                .accessibilityElement(children: .combine)
                .accessibilityLabel(Self.spoken(entry, marked: marked, said: pdf?.said))
                if let pdf, let word = pdf.word {
                    ActionWord(word: word, size: 11.5,
                               press: open.map { open in { open(entry) } },
                               notYet: Self.nothingOpensAFile,
                               spoken: InvoiceHistory.spokenOpenPDF(entry, again: pdf != .openPDF),
                               treatment: .heldBack)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 9)
        .background(marked ? OvationPalette.selection : Color.clear)
        .overlay(alignment: .bottom) {
            if !last { Divider().overlay(OvationPalette.ruleSoft) }
        }
    }

    /// What stands where Open PDF would be. That no PDF was kept, and that one is
    /// being opened, are the entry's quiet detail (the design's `.hmore`); a kept
    /// PDF that cannot be opened is said in the face a refusal is said in
    /// everywhere on this screen (`.hpdfsaid`).
    private func pdfSaid(_ sentence: String, isAFault: Bool) -> some View {
        Text(sentence)
            .font(.system(size: isAFault ? 12.5 : 11.5))
            .lineSpacing(isAFault ? 2 : 0)
            .foregroundStyle(isAFault ? OvationPalette.soft : OvationPalette.quiet)
            .fixedSize(horizontal: false, vertical: true)
    }

    /// Why Open PDF cannot be pressed where the screen was given nothing to open a
    /// file with, said to a screen reader after the words.
    static let nothingOpensAFile = "this copy of Ovation has nothing to open a file with."

    /// What a screen reader says for one entry, with the mark said rather than only
    /// colored, since a color is not read out, and with whatever stands in Open
    /// PDF's place.
    static func spoken(_ entry: InvoiceHistory.Entry, marked: Bool, said: String? = nil) -> String {
        var parts = [entry.when, entry.what].filter { !$0.isEmpty }
        if let more = entry.more { parts.append(more) }
        if let was = entry.was { parts.append(was) }
        if let said { parts.append(said) }
        if marked { parts.append(justRecorded) }
        return parts.joined(separator: ", ")
    }

    // MARK: the head

    /// THE CLIENT IS THE HEADING AND THE SHOOT SITS UNDER IT, which is the Clients
    /// detail pane's treatment reused rather than a new one invented here.
    /// THE TIMES RUN THE FULL WIDTH BENEATH THE HEADING ROW, not beside the words at
    /// the right (ovation#556). With the history pane open the invoice is 556 wide,
    /// and a head whose right hand words sat beside the times squeezed the duration
    /// sentence into a column one word wide.
    private var head: some View {
        VStack(alignment: .leading, spacing: 0) {
            headingRow
            times
            if let head = presenter.fromScratch, head.clients == nil {
                // SAID WHERE THE CLIENT IS CHOSEN, in the face a refused write is
                // said in, and on its own lines beneath the heading: the heading's
                // row has no room for a sentence at half the screen.
                Text(InvoiceScreenPresenter.FromScratchHead.clientsCouldNotBeRead)
                    .font(.system(size: 12.5))
                    .foregroundStyle(OvationPalette.soft)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 4)
            }
            if let refused { refusedInTheHead(refused) }
            if let refusedDateAtRest { refusedInTheHead(refusedDateAtRest) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, Column.sideMargin)
        .padding(.top, 14)
        .padding(.bottom, 12)
        .overlay(alignment: .bottom) { Divider().overlay(OvationPalette.rule) }
    }

    /// NEVER RED. A refused write is not something that went wrong with the
    /// invoice, it is a state that changed underneath the screen, and red belongs
    /// only where something genuinely is (PRD 5.45).
    private func refusedInTheHead(_ says: String) -> some View {
        Text(says)
            .font(.system(size: 12.5))
            .foregroundStyle(OvationPalette.soft)
            .padding(.top, 4)
    }

    private var headingRow: some View {
        HStack(alignment: .firstTextBaseline, spacing: 16) {
            if let head = presenter.fromScratch, let change = changeFromScratch {
                // ovation#914. NOT COMBINED INTO ONE ELEMENT, as the heading below
                // is, because each word here is a control of its own and combining
                // would swallow all three.
                FromScratchHeading(client: presenter.client, head: head, change: change,
                                   askForTheDate: { askForADate { workDateIsOpen = true } },
                                   openClients: openClients)
                    // OFFERED THE ROOM BEFORE THE REST OF THE ROW. Its second row
                    // never shrinks, so where that row is the wider one the head
                    // reads as a fixed width, the row offers it an even share, and
                    // the client's name is cut short with room to spare beside it.
                    .layoutPriority(1)
            } else {
                VStack(alignment: .leading, spacing: 3) {
                    Text(presenter.client)
                        .font(.system(size: 25, weight: .regular, design: .serif))
                        .foregroundStyle(OvationPalette.ink)
                        .lineLimit(1)
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(presenter.shoot)
                            .font(.system(size: 13))
                            .foregroundStyle(OvationPalette.quiet)
                            .lineLimit(1)
                        // THE ONE SHOOT OF A CORRECTION OR A DRAFT IS REDATED BESIDE
                        // ITS DATE (D8, D35).
                        if let day = soleShootDay { changeDay(day) }
                    }
                }
                // ONE ELEMENT FOR WHAT THE INVOICE IS, and the two words beside it stay
                // buttons of their own (L20). Combining the whole row made VoiceOver read
                // one label and swallowed History and Back to the list with it. Where
                // the shoot carries Change the children are kept, for the same reason.
                .accessibilityElement(children: soleShootDay == nil ? .combine : .contain)
                .accessibilityLabel("\(presenter.client), \(presenter.shoot), \(presenter.state)")
            }
            Spacer(minLength: 0)
            // WHICH THE INVOICE IS, which the design record draws at the top right
            // and which carries ovation#411's held number.
            // THE WORDS AT THE RIGHT NEVER WRAP; the client's name gives way first,
            // which is what its own one line limit is for.
            Text(presenter.state)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(OvationPalette.faint)
                .fixedSize()
                // Said once, in the element above, never twice (L605). A draft made
                // from scratch has no such element, so there it is said here.
                .accessibilityHidden(presenter.fromScratch == nil || changeFromScratch == nil)
            // THE WORD STAYS IN THE HEADER (PRD 51d), kept against the foot, an edge
            // pull and the View menu, and it says what pressing it will do.
            if let history {
                Button(history.isOpen ? "Hide history" : "History", action: history.toggle)
                    .buttonStyle(WholeTarget())
                    .font(.system(size: 12.5))
                    .foregroundStyle(OvationPalette.quiet)
                    .accessibilityValue(history.isOpen ? "expanded" : "collapsed")
                    .fixedSize()
            }
            Button("Back to the list", action: close)
                .buttonStyle(WholeTarget())
                .font(.system(size: 13))
                .foregroundStyle(OvationPalette.quiet)
                .fixedSize()
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    /// THE TIMES SIT BESIDE THE SHOOT (round 4b), one labelled pair per shoot, and
    /// they are the piece that makes a draft sendable: PRD 3c says a draft carries
    /// no duration and cannot go out until Dan supplies one, and this is where he
    /// supplies it.
    ///
    /// ONE PAIR PER SHOOT, because PRD 5.1a puts more than one on a combined
    /// invoice and Dan asked for that case to be drawn before he chose this
    /// placement: "I worry about how it would work for invoices with multiple
    /// events."
    @ViewBuilder
    private var times: some View {
        if !presenter.shoots.isEmpty {
            VStack(alignment: .leading, spacing: 5) {
                ForEach(presenter.shoots) { shoot in
                    // TWO LINES AT EVERY WIDTH (D36), so the name line never shares
                    // its width with the time fields and the sentence, which is
                    // what cut a name short in the smallest window.
                    VStack(alignment: .leading, spacing: 3) {
                        if presenter.shoots.count > 1 { nameLine(shoot) }
                        timesLine(shoot)
                    }
                }
            }
            .padding(.top, 8)
        }
    }

    /// One of several shoots' first line: its name, its date, Change, and Remove
    /// where the shoot may come off. The only shoot has none, since the head names it.
    private func nameLine(_ shoot: InvoiceScreenPresenter.TimedShoot) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            // A name too long for the line wraps, so it is never cut short.
            Text(shoot.name)
                .font(.system(size: 12.5))
                .foregroundStyle(OvationPalette.quiet)
                .fixedSize(horizontal: false, vertical: true)
            // With more than one shoot the head names only the first,
            // so each is redated in its own row, beside its date.
            if let day = shootDay(of: shoot) {
                Text(day.day)
                    .font(.system(size: 12.5))
                    .foregroundStyle(OvationPalette.quiet)
                    .fixedSize()
                changeDay(day)
            }
            // EACH SHOOT'S NAME LINE CARRIES REMOVE (D23), so it is plain
            // which shoot comes off.
            if let day = shootDay(of: shoot), day.removal != nil,
               let ask = correcting?.askToRemoveShoot {
                ActionWord(word: "Remove", size: 12, press: { ask(day) },
                           spoken: "Remove \(day.name)", treatment: .heldBack)
                    .fixedSize()
                    .padding(.leading, 6)
            }
            if let removal = draftRemoval(of: shoot), let ask = editingDraft?.askToRemoveShoot {
                ActionWord(word: "Remove", size: 12, press: { ask(shoot.charged, removal) },
                           spoken: "Remove \(shoot.name)", treatment: .heldBack)
                    .fixedSize()
                    .padding(.leading, 6)
            }
        }
    }

    /// A shoot's times: Ran, when it started, to, when it ended, then what is billed.
    private func timesLine(_ shoot: InvoiceScreenPresenter.TimedShoot) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text("Ran").font(.system(size: 12.5))
                .foregroundStyle(OvationPalette.quiet)
            timeField(shoot, .start, shoot.start, label: "Start time")
            Text("to").font(.system(size: 12.5))
                .foregroundStyle(OvationPalette.quiet)
            timeField(shoot, .end, shoot.end, label: "End time")
            if !shoot.derived.isEmpty {
                Text(shoot.derived)
                    .font(.system(size: 12.5))
                    .foregroundStyle(OvationPalette.quiet)
            }
        }
    }

    /// The shoots' days where a new one can be written: the waiting correction's
    /// where one waits, and the draft's otherwise (D8, D35). Empty where nothing
    /// writes one, so Change is never drawn with nothing behind it.
    private var changeableShootDays: [InvoiceScreenPresenter.Correcting.ShootDay] {
        guard changeTheLines != nil else { return [] }
        return presenter.correction?.shootDays ?? presenter.draftShootDays
    }

    /// The one shoot whose day may be changed, where the head names it with its
    /// date; nil with several, which are each redated in their own row.
    private var soleShootDay: InvoiceScreenPresenter.Correcting.ShootDay? {
        let days = changeableShootDays
        return days.count == 1 ? days.first : nil
    }

    /// What Remove asks of one shoot of a draft that may still change (D27), or nil.
    private func draftRemoval(of shoot: InvoiceScreenPresenter.TimedShoot) -> InvoiceScreenPresenter.ShootRemoval? {
        guard presenter.correction == nil, changeTheLines != nil else { return nil }
        return presenter.draftRemovals[shoot.charged]
    }

    private func shootDay(of shoot: InvoiceScreenPresenter.TimedShoot)
        -> InvoiceScreenPresenter.Correcting.ShootDay? {
        changeableShootDays.first { $0.shoot == shoot.charged }
    }

    /// Change, beside the date it changes, in the held back treatment the settled
    /// design gives every such word.
    private func changeDay(_ day: InvoiceScreenPresenter.Correcting.ShootDay) -> some View {
        ActionWord(word: "Change", size: 12, press: { askForADate { shootDayBeingChanged = day } },
                   spoken: "Change the date of \(day.name)", treatment: .heldBack)
            .fixedSize()
    }

    /// ONE TIME, AS THE PLATFORM'S OWN CONTROL. The design record says so in as many
    /// words: "In the real app this is a SwiftUI DatePicker in its field style,
    /// which is exactly this: a compact field of segments with a stepper. So this
    /// rendering approximates the PLATFORM control rather than inventing one."
    ///
    /// IN THE BUSINESS ZONE, NOT THE MAC'S. A `DatePicker` renders its `Date` in the
    /// environment's time zone, so on a Mac set to anything but New York the hour
    /// drawn would not be the hour stored. `BusinessCalendar.timeZone` is the one
    /// zone every date in this app goes through (plan 1.5, L39), and it is put into
    /// the environment rather than read from `Calendar.current`, which the
    /// forbidden constructs scanner refuses for exactly this reason.
    @ViewBuilder
    private func timeField(_ shoot: InvoiceScreenPresenter.TimedShoot, _ edge: Edge,
                           _ time: ClockTime?, label: String) -> some View {
        if presenter.mayEdit, let setTime = timeSetter {
            // A TIME THAT IS NOT GIVEN IS NOT DRAWN AS A TIME, and this is the one
            // place the platform control cannot do what the design record's own can.
            // `DatePicker` has no empty state: handed a placeholder it renders it as
            // a real time, and a draft with no end time drew "Ran 7:00 PM to
            // 12:00 AM", which is a plausible shoot ending at midnight. A
            // placeholder for a missing required value is a detection, not a label
            // (L67), and the design record has `.tempty` for exactly this.
            //
            // SO IT IS REVEALED RATHER THAN PRE-FILLED. Until Dan asks for the
            // field, the word says there is no time. Asking for it shows the picker
            // seeded at the shoot's start, and NOTHING IS WRITTEN until he moves it,
            // so the seed is a starting point he can see rather than a value that
            // arrived on its own. PRD 3c rejected pre-filling an hour for the same
            // reason: a figure nobody typed is indistinguishable from one somebody
            // did, on exactly the shoots where the mistake matters.
            if time == nil && !revealed.contains(Self.key(shoot, edge)) {
                Button("Not given") { revealed.insert(Self.key(shoot, edge)) }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .font(.system(size: 12.5))
                    .foregroundStyle(OvationPalette.faint)
                    .accessibilityLabel("\(label) for \(shoot.name), not given")
            } else {
                DatePicker(
                    label,
                    selection: Binding(
                        get: { Self.date(of: time ?? shoot.start) },
                        set: { setTime(shoot, edge, Self.clockTime(of: $0)) }),
                    displayedComponents: .hourAndMinute)
                    .datePickerStyle(.field)
                    .labelsHidden()
                    .environment(\.timeZone, BusinessCalendar.timeZone)
                    .accessibilityLabel("\(label) for \(shoot.name)")
                    .fixedSize()
            }
        } else {
            // NOT OFFERED RATHER THAN OFFERED AND REFUSED. A sent invoice's times
            // priced a document a client holds, and a control that opens onto a
            // refusal is a dead control (L651, L109).
            Text(time.map(Self.written) ?? "not given")
                .font(.system(size: 13, design: .monospaced))
                .foregroundStyle(time == nil ? OvationPalette.faint : OvationPalette.ink)
        }
    }

    /// The gregorian calendar pinned to the one zone every date in this app goes
    /// through (plan 1.5, L39). `Calendar.current` is refused by the forbidden
    /// constructs scanner, and this is why: an hour drawn in the Mac's zone and
    /// stored in New York's are different hours the day Dan travels.
    private static var businessCalendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = BusinessCalendar.timeZone
        return calendar
    }

    /// A clock time as a `Date` the picker can show, on an arbitrary day.
    ///
    /// BUILT FROM COMPONENTS, NOT BY ADDING SECONDS TO A REFERENCE DATE. The
    /// reference date is midnight UTC, which is 19:00 the previous day in New York,
    /// so adding the minutes to it drew an hour five off the one stored.
    static func date(of time: ClockTime?) -> Date {
        let minutes = time?.minutesSinceMidnight ?? 0
        var parts = DateComponents()
        parts.year = 2000; parts.month = 1; parts.day = 1
        parts.hour = minutes / 60
        parts.minute = minutes % 60
        return businessCalendar.date(from: parts) ?? Date(timeIntervalSinceReferenceDate: 0)
    }

    /// And back again, through the same zone the picker drew it in.
    static func clockTime(of date: Date) -> ClockTime? {
        let parts = businessCalendar.dateComponents([.hour, .minute], from: date)
        guard let hour = parts.hour, let minute = parts.minute else { return nil }
        return ClockTime(hour: hour, minute: minute)
    }

    /// One field's identity, so revealing the end of one shoot does not reveal the
    /// end of another (L166).
    static func key(_ shoot: InvoiceScreenPresenter.TimedShoot, _ edge: Edge) -> String {
        "\(shoot.id)-\(edge == .start ? "start" : "end")"
    }

    /// `19:00`, the way the duration rule reads and writes one.
    static func written(_ time: ClockTime) -> String {
        let hour = time.minutesSinceMidnight / 60, minute = time.minutesSinceMidnight % 60
        return String(format: "%02d:%02d", hour, minute)
    }

    // MARK: the lines

    private var columnHeader: some View {
        HStack(spacing: Column.gap) {
            Text(InvoiceScreenPresenter.columns[0]).frame(maxWidth: .infinity, alignment: .leading)
            Text(InvoiceScreenPresenter.columns[1]).frame(width: Column.hours, alignment: .trailing)
            Text(InvoiceScreenPresenter.columns[2]).frame(width: Column.rate, alignment: .trailing)
            Text(InvoiceScreenPresenter.columns[3]).frame(width: Column.amount, alignment: .trailing)
        }
        .font(.system(size: 10.5, weight: .bold))
        .tracking(1.26)
        .textCase(.uppercase)
        .foregroundStyle(OvationPalette.faint)
        .padding(.horizontal, Column.sideMargin)
        .padding(.top, 12)
        .padding(.bottom, 8)
        .overlay(alignment: .bottom) { Divider().overlay(OvationPalette.ruleSoft) }
        .accessibilityHidden(true)
    }

    private func line(for row: InvoiceScreenPresenter.Line) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: Column.gap) {
            VStack(alignment: .leading, spacing: 1) {
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Text(row.describes)
                        .font(.system(size: 14.5))
                        .foregroundStyle(OvationPalette.ink)
                        .lineLimit(1)
                    // A WRITTEN LINE OF A CORRECTION OR A DRAFT CARRIES CHANGE BESIDE
                    // ITS NAME (D6, D27).
                    if let changes = row.changes, changeTheLines != nil {
                        ActionWord(word: "Change", size: 12, press: { ask(\.line) { lineBeingChanged = changes } },
                                   spoken: "Change \(changes.name)", treatment: .heldBack)
                            .fixedSize()
                    }
                }
                if !row.beneath.isEmpty {
                    Text(row.beneath)
                        .font(.system(size: 12.5))
                        .foregroundStyle(OvationPalette.quiet)
                        .lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            figure(row.hours, width: Column.hours)
            figure(row.rate, width: Column.rate)
            // A WORD WHERE THE AMOUNT WOULD BE (round 3), drawn in the reading
            // face rather than the figures face, because it is not a figure. Never
            // red: an unpriced draft is work waiting, not something gone wrong
            // (PRD 5.45).
            if row.amountIsAWord {
                // IT DOES NOT WRAP, which is the design record's own `white-space:
                // nowrap` on this word. At the amount column's 96px "Needs the end
                // time" breaks over two lines and the row grows taller than every
                // other, so the word takes the width it needs and runs leftward
                // into the space the figures are not using.
                Text(row.amount)
                    .font(.system(size: 12.5))
                    .foregroundStyle(OvationPalette.quiet)
                    .fixedSize(horizontal: true, vertical: false)
                    .frame(minWidth: Column.amount, alignment: .trailing)
            } else {
                figure(row.amount, width: Column.amount)
            }
        }
        .padding(.horizontal, Column.sideMargin)
        .padding(.vertical, 8)
        .overlay(alignment: .bottom) { Divider().overlay(OvationPalette.ruleSoft) }
        // ONE ELEMENT READ AS ONE LINE, in the order the line reads, which is what
        // the list already does for its rows. A line carrying Change keeps its
        // children, or the word would be swallowed into the line's own label.
        .accessibilityElement(
            children: row.changes != nil && changeTheLines != nil ? .contain : .combine)
        .accessibilityLabel(Self.spoken(row))
    }

    /// A figure, in tabular monospaced digits so the columns line up down the page.
    private func figure(_ text: String, width: CGFloat) -> some View {
        Text(text)
            .font(.system(size: 13.5, design: .monospaced))
            .monospacedDigit()
            .foregroundStyle(OvationPalette.ink)
            .frame(width: width, alignment: .trailing)
    }

    /// What a screen reader says for one line. A blank column is left out rather
    /// than read as an empty pause, because a flat charge genuinely has no hours
    /// and saying nothing is what the column draws.
    static func spoken(_ row: InvoiceScreenPresenter.Line) -> String {
        var parts = [row.describes]
        if !row.beneath.isEmpty { parts.append(row.beneath) }
        if !row.hours.isEmpty { parts.append("\(row.hours) hours at \(row.rate)") }
        parts.append(row.amount)
        return parts.joined(separator: ", ")
    }

    // MARK: adding a line

    /// A REFUSED LINE IS SAID ON THE PAGE, never only inside the panel that may
    /// already have closed, because a refusal whose only surface dies with the
    /// attempt leaves pressing it again as the only diagnosis (L148, L109).
    private func refusal(_ sentence: String) -> some View {
        Text(sentence)
            .font(.system(size: 12))
            .foregroundStyle(OvationPalette.quiet)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, Column.sideMargin)
            .padding(.bottom, 4)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// Whether the word is drawn at all.
    ///
    /// TWO CONDITIONS READ ONCE, so whether the word is there and whether
    /// pressing it can do anything come from one answer rather than two that can
    /// disagree (L70). `InvoiceLineWriter` refuses the same states, because a
    /// screen gating a write is not the write being guarded (L196).
    private var offersALine: Bool { presenter.mayAddLine(canMakeAType: createType != nil) && lineAdder != nil }

    /// THE WORD IS QUIET AND IT IS A BUTTON, which is the design record's own
    /// `.laddbtn`: a word with padding, no border and no underline. It is not
    /// `ActionWord`, whose underline is the treatment reserved for the one action
    /// a surface is for, and `check-one-action-word.sh` refuses a second
    /// underline anywhere in the app's Swift.
    ///
    /// THE WORD IS THE LIST'S, read from the one place it is written, because the
    /// list's row says it to bring Dan here and the two must stay one word.
    private var addWord: some View {
        quietWord(InvoiceListPresenter.Action.addALine) { lineBeingAdded = LineBeingAdded() }
    }

    /// CANCEL TAKES ADD A LINE'S PLACE, IN THE SAME SPOT, while a line is being
    /// added, and Add a line comes back when the row is written or cancelled
    /// (Dan, 2026-09-29, PRD 51p). Kept against Cancel beside Choose a type and
    /// Cancel in the row's empty Rate cell: the word that opened the row is the
    /// word that closes it, and the row itself is unchanged.
    ///
    /// DRAWN WHENEVER A ROW IS, not only where Add a line would be, because a row
    /// with no way out is the defect ovation#489 was filed for.
    ///
    /// IT WRITES NOTHING, whatever is typed, which is the difference between it
    /// and leaving the field (PRD 51q).
    private var cancelWord: some View {
        quietWord("Cancel") { lineBeingAdded = nil }
    }

    /// The one quiet word beneath the table, so Cancel is Add a line's own
    /// treatment rather than a copy of it that can drift (L613).
    private func quietWord(_ words: String, _ action: @escaping () -> Void) -> some View {
        Button(words, action: action)
            .buttonStyle(WholeTarget())
            .font(.system(size: 13.5))
            .foregroundStyle(OvationPalette.quiet)
            .padding(.horizontal, Column.sideMargin)
            .padding(.top, 10)
            .padding(.bottom, 2)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// The row being filled in, which is its own view so that every state of it
    /// is a case a test can produce (L442).
    private var addingRow: some View {
        AddingLineRow(
            // A SET AFTER THE ROW HAS GONE IS DROPPED rather than making a new
            // row: the list's popover can report itself closed after Cancel has
            // already cleared the line, and that must not bring it back.
            line: Binding(get: { lineBeingAdded ?? LineBeingAdded() },
                          set: { if lineBeingAdded != nil { lineBeingAdded = $0 } }),
            types: Self.typeRows(for: presenter.serviceTypes),
            askNewType: createType == nil ? nil : {
                ask(\.newType) {
                    typedName = ""
                    typedUsual = ""
                    panelIsOpen = true
                }
            },
            choose: { row in
                // FOUND BACK BY THE ROW'S OWN IDENTITY rather than by position,
                // because a list addressed by position writes whatever currently
                // occupies it (L237).
                //
                // A ROW THAT NAMES NO TYPE ON OFFER STILL CLOSES THE LIST, and
                // chooses nothing rather than the nearest type (L75). The list can
                // outlive a type retired meanwhile, and a press that left it
                // standing with nothing chosen would be a dead control (L109).
                guard let chosen = presenter.serviceTypes
                    .first(where: { $0.name == row.id }) else {
                    lineBeingAdded?.listIsOpen = false
                    return
                }
                lineBeingAdded?.choose(chosen)
            },
            commit: commitLine,
            escape: {
                if lineBeingAdded?.escape() == .lineCancelled { lineBeingAdded = nil }
            },
            columns: (Column.hours, Column.rate, Column.amount,
                      Column.gap, Column.sideMargin))
        // A TYPE MADE FROM THE PANEL BECOMES THIS ROW'S TYPE, which the design
        // record settles. It is picked up when the list it was written to comes
        // back, because the write is an actor's and the screen is rebuilt from
        // the store rather than edited in place (L14).
        .onChange(of: presenter.serviceTypes) { _, types in
            guard let awaitingType,
                  let made = Self.newlyMade(named: awaitingType, in: types) else { return }
            self.awaitingType = nil
            lineBeingAdded?.choose(made)
        }
    }

    /// The types as the one list draws them.
    ///
    /// NAMED AND STATIC SO IT CAN BE TESTED, for the reason `DueDateControl.rows`
    /// is: the list lives in a popover, which is its own window and beyond any
    /// view tree test, so this translation is the part a test can hold and it is
    /// the part that decides which type a press writes (L442).
    ///
    /// NOTHING BESIDE THE NAME, which is what the design record's own type list
    /// draws: its rows carry a label and no second column.
    static func typeRows(for types: [InvoiceScreenPresenter.ServiceChoice])
        -> [PopupList.Choice] {
        types.map { PopupList.Choice(id: $0.name, says: $0.name) }
    }

    /// The type a name was just asked for, once it is there.
    ///
    /// BY NAME, because that is what was typed and `ServiceTypeWriter` refuses a
    /// duplicate, so a name names exactly one type. Trimmed on both sides, since
    /// the writer stores the trimmed form and the panel holds what was typed
    /// (L185).
    static func newlyMade(named typed: String,
                          in types: [InvoiceScreenPresenter.ServiceChoice])
        -> InvoiceScreenPresenter.ServiceChoice? {
        let wanted = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        return types.first { $0.name == wanted }
    }

    /// Whether a name can make a type.
    ///
    /// THE CONTROL LOOKS INERT RATHER THAN REFUSING AFTER THE PRESS, which is the
    /// design record's own reasoning and L109's: a control that does nothing and
    /// gives no reason leaves pressing it again as the only diagnosis.
    /// `ServiceTypeWriter` refuses the same thing, because a screen gating a
    /// write is not the write being guarded (L196).
    static func canCreate(_ typed: String) -> Bool {
        !typed.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// Writes the row being filled in, or leaves it alone.
    ///
    /// AN AMOUNT IT CANNOT READ LEAVES THE ROW WHERE IT IS, rather than adding a
    /// line worth nothing that would be indistinguishable from a comped one,
    /// which is the design record's own rule and PRD 5.1b's reason.
    private func commitLine() {
        guard let written = lineBeingAdded?.written else { return }
        lineAdder?(written.type, written.amount)
        lineBeingAdded = nil
    }

    /// A NEW SERVICE TYPE. It asks one question beyond the name, what the type
    /// usually charges, which a `ServiceType` genuinely carries and none of the
    /// three seeded ones has, and which is what prefills every line it is used on.
    ///
    /// IT DOES NOT ASK FOR THE ROLE. That is code's rather than Dan's: exactly one
    /// type is the hourly photography line and a second would make the invoice's
    /// own pricing ambiguous, so everything made here is ordinary.
    private var newTypePanel: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("A new service type")
                .font(.system(size: 21, design: .serif))
                .foregroundStyle(OvationPalette.ink)
            Text("Name")
                .font(.system(size: 12))
                .foregroundStyle(OvationPalette.quiet)
            TextField("", text: $typedName)
                .textFieldStyle(.roundedBorder)
                .font(.system(size: 13.5))
                .frame(width: 280)
                .accessibilityLabel("Name")
            Text("What it usually charges, if it has a usual amount")
                .font(.system(size: 12))
                .foregroundStyle(OvationPalette.quiet)
            TextField("", text: $typedUsual)
                .textFieldStyle(.roundedBorder)
                .font(.system(size: 13.5, design: .monospaced))
                .frame(width: 280)
                .accessibilityLabel("What it usually charges")
                .onSubmit(commitType)
            if let refused = waiting.newType.refused {
                Text(refused)
                    .font(.system(size: 12))
                    .foregroundStyle(OvationPalette.quiet)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(width: 280, alignment: .leading)
            }
            HStack(spacing: 14) {
                Spacer(minLength: 0)
                Button("Cancel", action: cancelTheNewType)
                    .buttonStyle(WholeTarget())
                    .foregroundStyle(OvationPalette.quiet)
                Button("Create", action: commitType)
                    .buttonStyle(WholeTarget())
                    .fontWeight(Self.canCreate(typedName) ? .semibold : .regular)
                    .foregroundStyle(Self.canCreate(typedName)
                                     ? OvationPalette.accent : OvationPalette.faint)
                    .disabled(!Self.canCreate(typedName))
            }
            .font(.system(size: 13.5))
        }
        .padding(20)
        .frame(minWidth: 344, alignment: .leading)
        // A refusal answers the type that was typed when Create was pressed.
        .onChange(of: typedName) { _, _ in drop(\.newType) }
        .onChange(of: typedUsual) { _, _ in drop(\.newType) }
    }

    /// Asks for the type, leaving the panel open until the answer: it closes once
    /// the type is written and says a refusal where the name was typed.
    ///
    /// AN AMOUNT IT CANNOT READ IS NO AMOUNT, never a zero, which is what keeps a
    /// type that charges nothing and a type with no usual amount different things.
    ///
    /// A CREATE WHILE ONE IS OUT DOES NOTHING HERE EITHER. The name stays editable
    /// while the panel waits, and the answer chooses the type by the name asked
    /// for, so an edited name must not replace it.
    private func commitType() {
        guard Self.canCreate(typedName), !waiting.newType.isOut else { return }
        awaitingType = typedName
        createType?(typedName, Money.read(typedUsual))
    }

    // MARK: the money

    private var money: some View {
        VStack(alignment: .trailing, spacing: 0) {
            ForEach(presenter.money, id: \.id) { row in
                if row.isSentence {
                    heldSentence(row.label)
                } else if let offer = row.offersHeld {
                    heldOffer(row, offer)
                } else {
                    moneyRow(row)
                }
            }
            if let refused = heldMoney?.refused {
                heldSentence(refused)
            }
        }
        .padding(.horizontal, Column.sideMargin)
        .padding(.top, 10)
    }

    /// The width of the totals block, the design record's own 318px, which every
    /// held money line is laid out against so each shares the one right edge.
    private static let totalsWidth: CGFloat = 318

    /// What stays held, or why nothing was put on this invoice (PRD 14j, 14k):
    /// quiet, under the figures, the design record's `.heldwhy`.
    private func heldSentence(_ words: String) -> some View {
        Text(words)
            .font(.system(size: 12))
            .foregroundStyle(OvationPalette.quiet)
            .frame(width: Self.totalsWidth, alignment: .leading)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.top, 2)
    }

    /// The client's holding and the word that puts it here (PRD 14i and 14j), the
    /// design record's `.heldoffer`: the words, the figure in the mono face, and
    /// the word at the right edge.
    private func heldOffer(_ row: InvoiceScreenPresenter.MoneyRow,
                           _ offer: InvoiceScreenPresenter.HeldOffer) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(row.label)
                    .font(.system(size: 13))
                    .foregroundStyle(OvationPalette.soft)
                Text(row.value)
                    .font(.system(size: 13, design: .monospaced))
                    .monospacedDigit()
                    .foregroundStyle(OvationPalette.ink)
            }
            Spacer(minLength: 0)
            if let heldMoney {
                Button { heldMoney.apply(offer.invoice) } label: {
                    Text(offer.word)
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(OvationPalette.accent)
                        .padding(.horizontal, 11)
                        .padding(.vertical, 3)
                        .background(
                            RoundedRectangle(cornerRadius: 4)
                                .fill(OvationPalette.background)
                                .overlay(RoundedRectangle(cornerRadius: 4)
                                    .stroke(OvationPalette.accent, lineWidth: 1))
                        )
                }
                .buttonStyle(WholeTarget(RoundedRectangle(cornerRadius: 4)))
            }
        }
        .frame(width: Self.totalsWidth)
        .padding(.top, 9)
        .padding(.bottom, 2)
        .accessibilityElement(children: .contain)
    }

    private func moneyRow(_ row: InvoiceScreenPresenter.MoneyRow) -> some View {
        VStack(alignment: .trailing, spacing: 0) {
            HStack(spacing: Column.gap) {
                Spacer(minLength: 0)
                Text(row.label)
                    .font(.system(size: row.isTotal ? 14 : (row.isQuiet ? 12.5 : 13),
                                  weight: row.isTotal ? .semibold : .regular))
                    .foregroundStyle(row.isTotal ? OvationPalette.ink : OvationPalette.quiet)
                // BESIDE THE WORDS IT ACTS ON, the way held money carries
                // Remove (PRD 51n, rounds 2 and 5). Only a check that has not
                // cleared carries one, and only where something can clear it.
                // ActionWord, the one underlined control (ovation#450).
                if let check = row.clears, let payment {
                    ActionWord(word: "Mark cleared", size: 12,
                               press: { payment.markCleared(check) }, notYet: nil)
                }
                // PRD 14i: Remove sits on the held money line, beside the
                // words it acts on, and is the same word the discount uses.
                if let invoice = row.takesOffHeld, let heldMoney {
                    ActionWord(word: "Remove", size: 11.5,
                               press: { heldMoney.remove(invoice) }, notYet: nil)
                }
                Text(row.value)
                    .font(.system(size: row.isTotal ? 15 : 13.5, design: .monospaced))
                    .monospacedDigit()
                    .fontWeight(row.isTotal ? .semibold : .regular)
                    // The held money figure is the design's softer ink
                    // (`.heldline .fig`): money moved, not money charged.
                    .foregroundStyle(row.takesOffHeld == nil ? OvationPalette.ink
                                                             : OvationPalette.soft)
                    .frame(width: Column.amount, alignment: .trailing)
            }
            .padding(.vertical, row.isTotal ? 8 : 4)
            .overlay(alignment: .top) {
                if row.isTotal { Divider().overlay(OvationPalette.rule) }
            }
            .accessibilityElement(children: .combine)
            .accessibilityLabel("\(row.label), \(row.value)")
            // BENEATH THE ROW IT BELONGS TO, above the tax and the total,
            // which is where the design record puts it. It was beneath the
            // whole block until the picture was looked at, which put it
            // four rows from the figure it changes.
            if row.isDiscount, let editing = presenter.discountBeingEdited,
               setDiscount != nil {
                discountControls(editing)
            }
        }
    }

    // MARK: the discount

    /// The discount's own line, seeded from the store and handing back what was
    /// typed.
    ///
    /// AN UNREADABLE VALUE IS A ZERO OF THE UNIT IN FORCE, which is how the
    /// design record's own field handles it and what Dan decided on 2026-09-23
    /// (ovation#495). `InvoiceScreenPresenter.discountAsked` says what a typed
    /// value asks for.
    private func discountControls(_ editing: InvoiceScreenPresenter.DiscountEdit) -> some View {
        DiscountLine(isPercent: discountIsPercent,
                     value: $discountTyped,
                     width: 318,
                     setUnit: { wantsPercent in
                         discountIsPercent = wantsPercent
                         commitDiscount()
                     },
                     commit: commitDiscount,
                     remove: { setDiscount?(nil) })
            // NO SIDE MARGIN OF ITS OWN: it is inside the money block, which
            // already carries it, and a second one would put this line's right
            // edge off the one every figure above it shares (L553).
            // SEEDED FROM THE STORE, INCLUDING THE FIRST TIME. `initial: true` is
            // what makes an invoice opened with a discount already on it show
            // that discount rather than an empty field, which no later change
            // would ever fix.
            .onChange(of: presenter.discountBeingEdited, initial: true) { _, _ in
                discountTyped = editing.typed
                discountIsPercent = editing.isPercent
            }
            // AND AGAIN WHEN A WRITE FINISHES, which is the case the line above
            // cannot see: a refused write leaves the stored discount where it was,
            // after `commitDiscount` has already put the would be value in the
            // field.
            .onChange(of: discountSettled) { _, _ in
                discountTyped = editing.typed
                discountIsPercent = editing.isPercent
            }
    }

    /// Reads what was typed and saves it, or leaves the discount as it is where
    /// the value is one the discount refuses. The field then shows what was
    /// saved, for the reason `InvoiceScreenPresenter.discountCommitted` gives.
    private func commitDiscount() {
        guard let commit = InvoiceScreenPresenter.discountCommitted(
            typed: discountTyped, isPercent: discountIsPercent) else { return }
        setDiscount?(commit.discount)
        discountTyped = commit.fieldShows
    }

    // MARK: the tax status question

    /// THE TWO ANSWERS SIT IN THE BLOCK THAT STATES THE FACT, which is the design
    /// record's own rule: "the thing stopping the invoice should be answerable
    /// where it is said."
    ///
    /// THEY ARE ON THEIR OWN LINE BENEATH THE SENTENCE, and that is measured
    /// rather than chosen: the record notes that at the block's width the
    /// sentence and two controls do not fit on one line and the second answer
    /// wrapped under the first.
    ///
    /// NO SENTENCE EXPLAINS THAT THE ANSWER IS RECORDED ON THE CLIENT. The design
    /// record settled that deliberately and says why: that was the interface being
    /// explained rather than the domain (L604).
    @ViewBuilder
    private func taxQuestion(_ question: InvoiceScreenPresenter.TaxQuestion) -> some View {
        VStack(alignment: .trailing, spacing: 6) {
            Text(question.says)
                .font(.system(size: 12.5))
                .foregroundStyle(OvationPalette.quiet)
                .multilineTextAlignment(.trailing)
            if let answerTax {
                // The one chip for this question, the roster pass's too (ovation#480).
                TaxAnswerChips(answers: question.answers) { answerTax(question.about, $0) }
            }
            if let refusedTax {
                Text(refusedTax)
                    .font(.system(size: 12))
                    .foregroundStyle(OvationPalette.quiet)
                    .multilineTextAlignment(.trailing)
            }
        }
        .frame(maxWidth: .infinity, alignment: .trailing)
        .padding(.horizontal, Column.sideMargin)
        .padding(.top, 8)
    }

    // MARK: the foot

    /// Whether "Another date..." can open its panel: the invoice may be edited, a
    /// date has somewhere to be saved, and there is a date to count from.
    private var canAskAnotherDate: Bool {
        presenter.mayEdit && dueSetter != nil && !presenter.dueChoices.isEmpty
    }

    /// WHAT THE FOOT CARRIES CHANGES WITH THE INVOICE'S STATE (round 9), and the
    /// refusal sits beside the action rather than replacing it: a greyed control
    /// with no reason is a dead control (L109).
    private var foot: some View {
        Group {
            if presenter.footMenuEntries.isEmpty {
                footRow(allWords: true)
            } else {
                // Where the menu's words and the foot's own do not fit one row beside
                // the date, the menu's go behind More, so the foot keeps one row (ovation#1080).
                ViewThatFits(in: .horizontal) {
                    footRow(allWords: true)
                    footRow(allWords: false)
                }
            }
        }
        .frame(minHeight: FootBand.line)
        .padding(.horizontal, Column.sideMargin)
        .padding(.top, FootBand.rule + FootBand.above)
        .padding(.bottom, FootBand.below)
        .background(OvationPalette.sunk)
        .overlay(alignment: .top) { Divider().overlay(OvationPalette.rule) }
        .reportsFootPlace(.band)
    }

    /// The warnings that belong to the foot's actions, on their own line above it so
    /// the foot keeps one row at every width (ovation#1080).
    @ViewBuilder
    private var footWarnings: some View {
        let said = footSentences
        if !said.isEmpty {
            VStack(alignment: .trailing, spacing: 4) {
                ForEach(Array(said.enumerated()), id: \.offset) { _, sentence in
                    Text(sentence.words)
                        .font(.system(size: 13))
                        .foregroundStyle(sentence.color)
                        .multilineTextAlignment(.trailing)
                        .reportsFootPlace(.sentence)
                }
            }
            .frame(maxWidth: .infinity, alignment: .trailing)
            .padding(.horizontal, Column.sideMargin)
            .padding(.bottom, 8)
        }
    }

    // Review's refusal belongs to Review, so a sent invoice, which offers no Review,
    // does not carry it beside its payment.
    private var footSentences: [(words: String, color: Color)] {
        switch presenter.footAction {
        case .review:
            return [presenter.refusalAtTheFoot.map { ($0, OvationPalette.quiet) },
                    refusedReview.map { ($0, OvationPalette.soft) }].compactMap { $0 }
        case .recordPayment, .paidInFull:
            return [payment?.refusedClearing.map { ($0, OvationPalette.soft) },
                    refusedResend.map { ($0, OvationPalette.soft) }].compactMap { $0 }
        case .correction, .none:
            return []
        }
    }

    private func footRow(allWords: Bool) -> some View {
        HStack(alignment: .center, spacing: allWords ? FootBand.gap : FootBand.narrowGap) {
            // ovation#473. WHEN IT WAS WRITTEN AND WHEN IT IS DUE, and the second
            // is a control. PRD 5.7 makes the due date overridable per invoice and
            // the app printed it as text, so the one thing the requirement says can
            // be changed could not be.
            DueDateControl(issued: presenter.issued, due: presenter.due,
                           choices: presenter.dueChoices,
                           save: presenter.mayEdit ? dueSetter : nil,
                           // ONLY WHERE THE PANEL CAN BE DRAWN, the overlay's own
                           // conditions, or the flag would stand with nothing on
                           // screen and the panel would open later, unasked.
                           askAnotherDate: canAskAnotherDate
                               ? { askForADate { anotherDateIsOpen = true } } : nil)
                // The date keeps its whole width so the sentence beside it wraps instead (ovation#930).
                .fixedSize()
                .reportsFootPlace(.date)
            Spacer(minLength: 0)
            // ovation#1015, PRD 13d. FIRST OF THE ACTIONS, whatever the foot's own.
            if allWords {
                FootMenuWords(entries: presenter.footMenuEntries, open: presenter.editMenuFacts,
                              actions: menuActions)
            } else {
                FootMoreWord(entries: presenter.footMenuEntries, open: presenter.editMenuFacts,
                             actions: menuActions)
            }
            // THE FOOT DOES NOT REPEAT WHAT THE BODY IS ALREADY ANSWERING, which
            // the presenter decides, because a view deciding it could only be
            // checked by rendering (L605).
            switch presenter.footAction {
            case .review:
                reviewWord
            case .recordPayment:
                secondWord
                    .reportsFootPlace(.second)
                ActionWord(word: "Record a payment", size: 14, press: payment?.open, notYet: nil)
            case .paidInFull:
                Text("Paid in full")
                    .font(.system(size: 12.5))
                    .foregroundStyle(OvationPalette.quiet)
                secondWord
            case .correction:
                // Nothing is drawn where nothing can write the correction.
                if let correcting {
                    CorrectionFootWords(foot: presenter.correction?.foot, controls: correcting)
                }
            case .none:
                EmptyView()
            }
        }
    }

    /// THE WORD IS DRAWN QUIET AND UNPRESSABLE WHEN IT CANNOT BE PRESSED, rather
    /// than pressable with nothing behind it. It is the honest option ovation#450
    /// names: the foot says what is needed without offering to do it.
    ///
    /// AND IT IS `ActionWord`, THE ONE COMPONENT, rather than the copy that used
    /// to be here. There were two of these, this and the list's action, and a
    /// second hand rolled one is what ovation#450's own guard now refuses (L613).
    /// ovation#548. The word beside the main action, `Remind` or `Send a copy`, in
    /// the design record's `.actsecond` treatment: a quiet word, not the underlined
    /// one, which is reserved for the action the foot is for (ovation#450).
    @ViewBuilder
    private var secondWord: some View {
        if let kind = presenter.footSecond {
            QuietFootWord(word: kind.footWord, press: resend.map { resend in { resend(kind) } })
        }
    }

    private var reviewWord: some View {
        ActionWord(word: "Review", size: 14,
                   press: presenter.mayReview ? review : nil,
                   notYet: presenter.refusal)
    }
}
