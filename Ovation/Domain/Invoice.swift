// ovation#60. The invoice, the shoots it covers, the lines it charges, and the
// arithmetic that decides what a client is asked to pay.
//
// NO @Attribute(.unique) ANYWHERE, INCLUDING ON id. PRD 42c: the attribute does
// not prevent a duplicate, it chooses which failure the duplicate becomes, and
// with it a colliding id destroys the row that was there. Without it the
// collision leaves two rows, which the export reconciliation can find and a
// person can repair. `SwiftDataBehaviourTests` holds both halves against each
// other so the choice is defended rather than inherited.
//
// EXTERNAL IDENTIFIERS ARE ORDINARY LOOKUP FIELDS AND NEVER THE IDENTITY. A
// booking id or a QuickBooks row key is stored so a re-run can FIND an existing
// invoice through Ovation's own lookup, never land on it by construction. A
// lookup needing exactly one row refuses on more than one rather than taking the
// first (L521).
//
// THE RATES ARE FROZEN AT CREATION rather than read from settings when the
// document is rendered, so a settings change can never silently rewrite an
// invoice that has already been sent. PRD 9.5, whether tax applies to rush and
// preview charges, is still open, which is exactly why the rate AND its base
// travel with the invoice.
import Foundation
import SwiftData

/// How an invoice ended, where it ended at all.
///
/// ONE VALUE RATHER THAN TWO OPTIONAL DATES. Cancelled and deleted are mutually
/// exclusive and each carries its own date and reason, so a pair of nullable
/// fields would allow a row that is both, and would let a reader answer "was it
/// deleted" by testing a field that means something else (L163).
enum InvoiceClosure: Equatable, Hashable, Codable, Sendable {
    /// A sent invoice withdrawn. PRD 5.13: if it was issued in a filed tax year
    /// this is a refusal to be raised with the accountant, not a quiet edit.
    case cancelled(on: BusinessDate, reason: String)

    /// A draft Dan deleted because he was never going to bill it (PRD 1b,
    /// corrected 2026-09-20).
    ///
    /// IT WAS `dismissed` UNTIL 2026-09-20, and the rename is a change of
    /// behaviour rather than of wording. Dismissing kept the invoice in the list
    /// in a band of its own; Dan declined that outright ("I'd rather just delete
    /// it if I'm not going to do anything with it"), so the invoice leaves every
    /// surface and `InvoiceBand` claims it for nothing.
    ///
    /// THE ROW SURVIVES FOR EXACTLY ONE READER, and it is not a screen. The
    /// January reconcile (ovation#36) reads Downbeat's own export as its
    /// independent side and names every booking that reached Ovation with no
    /// invoice against it. Without this row a deliberate deletion is
    /// indistinguishable from a shoot lost between the two apps, so the one
    /// report PRD success measure 1 rests on would name three deliberate
    /// deletions every January and stop being read (L258, L36).
    ///
    /// RENAMING THE CASE CHANGED ITS ENCODING, which is safe here and would not
    /// have been a week later: `InvoiceClosure` is a synthesized `Codable`, so
    /// the case name is the stored key. Checked before the rename rather than
    /// assumed: the only production assignment anywhere is
    /// `InvoiceCloser.cancel`, which writes `.cancelled`, so no stored row can
    /// carry the old key and there is nothing to migrate (L186, L640).
    case deleted(on: BusinessDate, reason: String)

    var closedOn: BusinessDate {
        switch self {
        case .cancelled(let on, _), .deleted(let on, _): return on
        }
    }
}

/// Something wrong enough that the invoice must not go out as it stands.
///
/// ONE VOCABULARY, AND EVERY REASON IS IN IT. A surface asking "can this be sent"
/// must get one answer carrying every reason, because a control that asks two
/// independent questions can be enabled by whichever it asked last, and two
/// vocabularies for one decision drift (L118, L53). That is why the footer's two
/// reasons are members here rather than a second enum, and why the unpriced draft
/// (PRD 3c, ovation#117) joined this set rather than standing beside it.
enum InvoiceRefusal: String, CaseIterable, Codable, Hashable, Sendable {
    /// PRD 5.4a. Reported rather than clamped, because clamping destroys the
    /// evidence that somebody typed the wrong number (L340).
    case discountExceedsSubtotal

    /// PRD 5, corrected 2026-09-07 (ovation#128). A missing status is not the
    /// same as not exempt: the tax IS charged and the send is REFUSED until the
    /// status is answered.
    ///
    /// IT WAS A WARNING UNTIL THAT DATE, and the difference is the whole of
    /// ovation#128. Dan chose the refusal over stating the warning and letting
    /// the invoice go, and over asking at the moment of sending (round 7 of
    /// ovation#111). A guard written from the old wording would have shown the
    /// warning and sent anyway, while passing a reading of the requirement.
    case taxStatusNeverRecorded

    /// ovation#458. There is nothing on this invoice to charge for: it carries no
    /// line items at all.
    ///
    /// IT IS NOT "THE TOTAL IS ZERO", and that distinction is the whole reason this
    /// member exists rather than a check on the figure. PRD 5.1b makes a zero total
    /// an ordinary comped invoice that no guard may refuse, and a comped shoot
    /// carries a LINE priced at zero. An invoice with no lines is a different
    /// record saying a different thing, and until this existed the two were
    /// indistinguishable to every surface and to the send gate (L11).
    ///
    /// IT IS NOT `isUnpriced` EITHER. That means the shoot has no duration yet, and
    /// its remedy is the hours (PRD 3c). Here the hours can be perfectly present
    /// and the line was never made, so offering `Add hours` would send Dan to fill
    /// in something already filled in (L111, L342).
    case nothingIsBeingCharged

    /// ovation#319, PRD 9. The foot of the page does not say how to pay.
    ///
    /// THE TWO BELOW ARE NOT PROPERTIES OF AN INVOICE. They come from Settings and
    /// are identical for every invoice in the app, so `Invoice.refusals` never
    /// produces them: `InvoiceFooter.refusals` does, and `ReviewGate` is what puts
    /// the two sets together. They are members of THIS vocabulary rather than a
    /// second one because a surface asking "can this be sent" must get ONE answer
    /// with every reason in it (L118, L53), and so the sentence table stays total
    /// over a single enum.
    case paymentInstructionsNotSet

    /// ovation#319, PRD 9. The foot of the page does not say how to reach Dan.
    case contactDetailsNotSet

    /// PRD 5.4c, ovation#136, Dan's decision 2026-09-19. A referral credit larger
    /// than the charges makes the total negative, and such an invoice may not be
    /// sent: it is a document titled Invoice, with a due date, asking a client for
    /// a negative amount, and it reaches the year end export as negative income on
    /// an accrual return. Dan chose the refusal over sending it with a warning and
    /// over producing a credit note instead.
    ///
    /// THE BOUNDARY IS BELOW ZERO AND NOT AT IT. PRD 5.1b makes a zero total an
    /// ordinary invoice, occasionally wanted for a comped shoot, and "no guard may
    /// refuse" one, so this asks `total < .zero` rather than `<= .zero`.
    ///
    /// IT ASKS THE TOTAL, NOT THE SUBTOTAL, and that is what makes it right about
    /// a percentage discount over a negative subtotal: a hundred percent of a
    /// credit driven subtotal brings the total back to exactly zero, which is a
    /// legitimate invoice rather than this refusal.
    case totalBelowZero

    /// PRD 3c, ovation#117. A shoot on this invoice has not been given both of
    /// its real times, so the invoice has no hours and no amount yet.
    ///
    /// THREE MEMBERS RATHER THAN ONE, and they are the design's own
    /// (`docs/design/rules/waiting.js`). A single "not priced yet" would make the
    /// screen ask for the times again over a draft already carrying its start,
    /// which is the defect that rule was written against (PRD 51b).
    ///
    /// AN UNPRICED DRAFT IS NOT A ZERO INVOICE. PRD 1b makes a zero total ordinary
    /// and says no guard may refuse one, so the two would be indistinguishable on
    /// every surface that shows an amount while needing opposite actions, which is
    /// exactly what L11 exists for. The list draws `no price` for this one and
    /// `comped` for that one, settled with Dan on 2026-09-09.
    case shootTimesNotGiven
    case shootEndTimeNotGiven
    case shootStartTimeNotGiven

    /// PRD 3b and 51c, ovation#43. A shoot on this invoice spans longer than
    /// `ShootDuration.cap`, so it prices nothing and the invoice may not go out.
    ///
    /// REFUSED RATHER THAN CLAMPED, which is PRD 3b's own wording: a span that long
    /// is a typo rather than a shoot, and rounding it into a sendable number
    /// destroys the evidence that somebody typed the wrong time (L340).
    ///
    /// IT IS NOT THE SAME AS NO TIMES AT ALL, and the difference is why it has its
    /// own member. Dan, 2026-09-08, on the design's own rule: both times being
    /// present is a different fact from no times at all, so asking for the times
    /// again here would ask for something already given (L111). The state where a
    /// time has NOT been typed is ovation#117, and it joins this vocabulary rather
    /// than standing beside it.
    case durationLongerThanAShoot

    /// PRD 2a, ovation#914 R2. An invoice made from scratch has not been told what
    /// it is for, so the export could not place it. Only ever on a draft: a blank
    /// one starts at `InvoiceKind.fromScratchBeforeItIsChosen`, and an imported
    /// invoice, whose kind QuickBooks never recorded, is already sent.
    case kindNotChosen

    /// ovation#914 R3. An invoice with no shoot has no date of the work (the sale
    /// day, the license start), which is the date that decides its tax year and its
    /// group in the list, as a shoot's date does.
    ///
    /// ONLY WHERE THERE IS NO SHOOT. An invoice carrying a shoot is dated by it,
    /// and `ReviewGate`'s sentence for that names the shoot's date (L399).
    case workDateNotGiven

    /// PRD 1d, ovation#914 R4. The work is dated before Ovation's launch day, so
    /// QuickBooks bills it and sending it from here would bill the client twice.
    /// Decided by `LaunchDay.whoBills`, the rule booked shoots are drafted by.
    ///
    /// THIS AND THE TWO BELOW COME FROM A SETTING, like the footer's:
    /// `LaunchCutoff.refusals(for:)` produces them, never `Invoice.refusals`.
    case workBeforeLaunchDay

    /// No launch day has been confirmed in Settings, so who bills the work cannot
    /// be told, and an invoice whose biller is unknown does not go out.
    case launchDayNotConfirmed

    /// What Settings holds for the launch day is not a day. Its own member because
    /// the remedy is the same and the cause is not (L11).
    case launchDayUnreadable

}

extension OvationSchemaV12 {
    @Model
    final class Invoice {
        /// Ovation's own identity, minted fresh and never derived from anything
        /// outside the app.
        var id: UUID = UUID()

        /// Allocated from the one continuous sequence when the invoice is issued.
        /// NIL WHILE IT IS A DRAFT, which is what lets Dan combine two drafts without
        /// burning a number (PRD 5.1a). The allocator itself is ovation#37.
        var number: Int64?

        /// Whether `number` is here only because a review took it, with no message
        /// carrying it ever handed to Gmail (ovation#362, schema version 8).
        ///
        /// WRITTEN IN THE SAME SAVE AS THE NUMBER by `InvoiceNumberAllocator.allocate`,
        /// and let go of by `recordSendState(_:)` the moment any send state is
        /// recorded, which for Ovation's own send is the attempt saved BEFORE Gmail is
        /// called. So a quit on either side of that call can only ever keep a number:
        /// before it, the number is still held and the next launch gives it back;
        /// after it, the number is not held and nothing gives it back, because the
        /// client may have it (PRD 6, L186, L33).
        ///
        /// IT IS NEVER SET AGAIN ONCE LET GO, and that is Dan's rule of 2026-09-21: a
        /// number a send was attempted with stays, even after he says it did not go,
        /// because he can be wrong. Only `allocate` sets it, and `allocate` refuses an
        /// invoice that already has a number.
        ///
        /// FALSE ON EVERY INVOICE NUMBERED BEFORE VERSION 8, and false is the safe
        /// reading rather than a guess: nothing recorded whether a send was attempted
        /// with those numbers, so they are kept, and a gap is explainable where one
        /// number on two invoices is not.
        ///
        /// WHAT ENFORCES WHO WRITES IT, stated as it is rather than as hoped (L407).
        /// PRIVATE TO SET, so the compiler keeps direct writes to three methods of
        /// this class: `recordSendState(_:)`, and the two below. The compiler CANNOT
        /// keep those two to the allocator, because Swift cannot limit a method to one
        /// other file; that half is a convention, and
        /// `ReviewHeldNumberTests.onlyTheAllocatorWritesTheHold` scans the app's
        /// sources and fails on a call from anywhere else.
        private(set) var numberHeldByAReview: Bool = false

        /// A review takes `number` for this invoice. Called only by the allocator, in
        /// the save it reads back, by the convention the field describes.
        func holdNumberForAReview(_ number: Int64) {
            self.number = number
            numberHeldByAReview = true
        }

        /// A review's number goes back into the sequence. Called only by the
        /// allocator, after every refusal has been asked, by the same convention.
        func giveBackReviewedNumber() {
            number = nil
            numberHeldByAReview = false
        }

        /// What the money is for. PRD 5.2a.
        var kind: InvoiceKind = InvoiceKind.photography

        var client: Client?

        /// The date that decides the tax year, stamped at write. Nil only while a
        /// draft has no date at all, which is a real state the invoice list has to
        /// have a group for (ovation#49).
        var invoiceDate: BusinessDate?

        /// PRD 5.7, fourteen days after the invoice date, overridable per client and
        /// per invoice, which is why it is stored rather than derived at read.
        var dueDate: BusinessDate?

        /// Frozen at creation. See the header.
        var hourlyRate: Money = Money.zero
        var taxRate: TaxRate = TaxRate.newYorkCity

        /// PRD 5.4a. Below the subtotal, never a line.
        var discount: Discount?

        /// PRD 5.8 as corrected by round 6 of ovation#111. INSIDE the subtotal, and
        /// also never a line (ovation#126).
        var referralCredit: ReferralCredit?

        /// PRD 5.10a. Only ever observed.
        ///
        /// WRITTEN THROUGH `recordSendState(_:)` AND NOWHERE ELSE (ovation#482),
        /// because a send is also the moment the tax status it went out under is
        /// recorded, and a writer that set this alone would leave a sent invoice
        /// reading its client's status. PRIVATE TO SET, so the compiler is the guard
        /// rather than a scan (L613).
        private(set) var sentStatus: SentStatus = SentStatus.notSent

        /// The client's sales tax status when this invoice went out, or nil while it
        /// has not (ovation#482, PRD 51j1, schema version 6).
        ///
        /// WHAT WENT OUT IS WHAT IT SAYS (Dan, 2026-09-23). PRD 5a1 has an invoice
        /// read its client's status when it is drawn, and a status can now be
        /// corrected on the client's page, so a sent invoice that went on reading the
        /// client would silently re-draw under the corrected one. It is stamped by the
        /// send and by the stage that carried every earlier sent invoice into version
        /// 6, and it is cleared if the send turns out not to have happened, because a
        /// draft follows its client: "the change then applies to drafts and every
        /// invoice from now on".
        var taxStatusWhenSent: TaxStatus?

        var closure: InvoiceClosure?

        // THERE IS NO PER INVOICE NOTE (ovation#382, Dan's decision 2026-09-19).
        // `noteToClient` was stored here, read and written by nothing, and it
        // collided by name with the standing note ovation#319 put in Settings that
        // appears at the foot of every invoice. Two differently scoped things with
        // one name is read as one thing (L263), and stored data needs a reader
        // (L46). Removing it is what made version 2 exist; version 1 still carries
        // it, in OvationSchemaV1Shape.swift, because version 1 had it.

        /// The booking this was drafted from, for LOOKUP only. See the header.
        ///
        /// NOT THE HOME OF THAT KEY, and nothing writes it today (ovation#461).
        /// `Shoot.bookingKey` is the home: PRD 5.1a puts more than one shoot on
        /// one invoice and ovation#147 combines two bookings onto one, so an
        /// invoice has no single booking to be keyed by while a shoot always has
        /// exactly one. `BookingDrafter` asks the SHOOTS whether a booking has
        /// already been drafted, and a writer that stamped this one instead would
        /// mint a second invoice silently (L83). ovation#32 and ovation#68 own
        /// what becomes of this field.
        var bookingKey: String?

        /// The day this invoice was created, which the history opens with (PRD
        /// 51d, ovation#510).
        ///
        /// STAMPED WHERE THE INVOICE IS CONSTRUCTED, never on a later write, so a
        /// fresh draft has it from the start (L384). NIL ON EVERY INVOICE WRITTEN
        /// BEFORE VERSION 4, and nil is the truth: that day was never recorded, and
        /// a date standing in for one nobody recorded would be a fact the history
        /// could not support (L192). The history leaves out Draft created rather
        /// than guess it.
        var createdOn: BusinessDate?

        /// The day Dan last took a client's held money back off this invoice with
        /// `Remove`, or nil where he has not (ovation#185, PRD 14i, schema version 5).
        ///
        /// IT IS WHAT MAKES `Remove` A WAY OUT. PRD 14h has Ovation apply held
        /// money by itself wherever the client has exactly one open invoice, so
        /// without a record of the decision the next pass would put straight back
        /// what he had just taken off. While it is set, Ovation applies nothing
        /// here by itself and offers `Use it` instead, and pressing that clears it.
        var heldMoneyRemovedOn: BusinessDate?

        /// The rows this was imported from and the importer that read them, for
        /// lookup only (ovation#68): `QuickBooksImportKey`, which a re-run checks
        /// before writing so an interrupted import started again writes nothing
        /// twice. Nil on every invoice not imported.
        ///
        /// PRIVATE TO SET, with the two fields below, so the only way to have any of
        /// them is `imported(...)`, which sets all three at construction (L384, L593).
        private(set) var importKey: String?

        /// The import run that wrote this invoice (ovation#69, schema version 9).
        ///
        /// NOT THE KEY. The key answers "have I seen this row before"; this answers
        /// "which run wrote it", and a corrected re-import has a new key AND a new
        /// batch. It is what a revert finds a batch by (ovation#70), and what makes
        /// "where did this invoice come from" answerable months later. NIL ON EVERY
        /// INVOICE WRITTEN BEFORE VERSION 9, and nil is the truth: no import wrote
        /// any of them.
        private(set) var importBatchID: UUID?

        /// What this invoice and its lines said when the import wrote them, hashed
        /// (`ImportedState`), so a revert can tell an untouched imported invoice from
        /// one Dan has worked on since (ovation#70). Stamped by the import in the
        /// save that writes it.
        private(set) var importedFingerprint: String?

        /// An invoice an import is writing (ovation#68, ovation#69).
        ///
        /// THE KEY AND THE BATCH ARE TAKEN HERE AND NOWHERE ELSE, so an imported
        /// invoice cannot exist without either: provenance stamped on the path that
        /// constructs the row, not on a later write a new path could skip (L384).
        ///
        /// THE KIND IS NOT RECORDED (PRD 2b), and so is the day it was created:
        /// QuickBooks exports neither, and a value standing in for one nobody
        /// recorded would be a fact the history could not support (L192). The rate
        /// is zero for the same reason: QuickBooks records each line's price, never
        /// an invoice's rate.
        static func imported(number: Int64, key: QuickBooksImportKey, batch: UUID, client: Client,
                             invoiceDate: BusinessDate, dueDate: BusinessDate) -> Invoice {
            let invoice = Invoice(client: client, kind: .fromAnImport, invoiceDate: invoiceDate,
                                  hourlyRate: .zero, taxRate: .newYorkCity, createdOn: nil)
            invoice.number = number
            invoice.dueDate = dueDate
            invoice.importKey = key.value
            invoice.importBatchID = batch
            return invoice
        }

        /// A draft Ovation makes itself, from a booking or from scratch (ovation#914).
        ///
        /// ONE CONSTRUCTOR FOR BOTH, so the rate, the tax rate and the due date taken
        /// from the client's standing terms cannot be right for one and drift for the
        /// other (L370). `workDay` is the shoot's day for a booking and the date of the
        /// work for an invoice made from scratch; it is the invoice date either way.
        static func draft(for client: Client?, kind: InvoiceKind, workDay: BusinessDate?,
                          at rate: Money, createdOn day: BusinessDate) -> Invoice {
            let invoice = Invoice(client: client, kind: kind, invoiceDate: workDay,
                                  hourlyRate: rate, taxRate: .newYorkCity, createdOn: day)
            invoice.dueDate = standingDueDate(for: client, workDay: workDay)
            return invoice
        }

        /// THE CLIENT'S STANDING TERMS, set on the Clients screen (PRD 51j), and PRD
        /// 5.7's fourteen days where none is recorded, counted from the invoice date.
        /// Read through the one mapping the screen shows them by, so the draft is
        /// dated by the term the client's page says. Nil until there is both a client
        /// and a date, because neither half can be guessed.
        static func standingDueDate(for client: Client?, workDay: BusinessDate?) -> BusinessDate? {
            guard let client, let workDay else { return nil }
            let term = PaymentTerms.standing(days: client.paymentTermDays)
            return BusinessCalendar.day(term.days, after: workDay)
        }

        /// Records what this imported invoice says now, as the state a revert
        /// compares against (ovation#70). Does nothing to an invoice no import wrote.
        func recordImportedState() {
            guard importBatchID != nil else { return }
            importedFingerprint = ImportedState.fingerprint(of: self)
        }

        @Relationship(deleteRule: .cascade, inverse: \Shoot.invoice)
        var shoots: [Shoot] = []

        @Relationship(deleteRule: .cascade, inverse: \LineItem.invoice)
        var lineItems: [LineItem] = []

        /// NULLIFY, NOT CASCADE, and the difference is PRD 5.14d. An allocation is a
        /// statement about money that actually arrived, so it outlives the invoice it
        /// was pointed at; deleting a draft RELEASES it rather than destroying it,
        /// and cancelling an invoice that carries money is refused.
        @Relationship(deleteRule: .nullify, inverse: \PaymentAllocation.invoice)
        var allocations: [PaymentAllocation] = []

        @Relationship(deleteRule: .cascade, inverse: \Refund.invoice)
        var refunds: [Refund] = []

        /// Every message Ovation sent about this invoice and Gmail accepted
        /// (ovation#596, schema version 7). EMPTY ON EVERY INVOICE SENT BEFORE
        /// VERSION 7, and empty is the truth: those sends were not recorded.
        @Relationship(deleteRule: .cascade, inverse: \SentMessage.invoice)
        var sentMessages: [SentMessage] = []

        /// The draft Cancel and redraft made to replace this invoice, and on that
        /// draft, the invoice it replaces (ovation#47, schema version 10). Nil on
        /// every invoice not cancelled that way.
        ///
        /// ONE STORED RELATIONSHIP SEEN FROM BOTH ENDS rather than two ids, so the
        /// two invoices cannot disagree about each other. It is what lets each
        /// history name the other, and what lets a second press of the same Cancel
        /// and redraft find the draft the first one made instead of making another.
        /// `InvoiceCloser.cancelAndRedraft` is its writer.
        @Relationship(deleteRule: .nullify, inverse: \Invoice.replaces)
        var replacedBy: Invoice?
        var replaces: Invoice?

        /// The correction waiting to be sent, where Edit and resend opened one
        /// (schema version 12).
        ///
        /// TO ONE, so an invoice cannot carry two, and CASCADE, because a correction
        /// with no invoice corrects nothing. Nothing on this class reads it to work
        /// out a figure: until its send is accepted the invoice is what the client
        /// has. `InvoiceCorrector` is its writer.
        @Relationship(deleteRule: .cascade, inverse: \InvoiceCorrection.invoice)
        var correction: InvoiceCorrection?

        /// The messages in the order they went, never the store's order (L343).
        var orderedSentMessages: [SentMessage] {
            sentMessages.sorted { ($0.sentAt, $0.id.uuidString) < ($1.sentAt, $1.id.uuidString) }
        }

        /// The send that issued this invoice, where Ovation recorded it: what a
        /// reminder replies onto. Nil for an invoice sent before version 7 or found
        /// in the mailbox, which Ovation did not record.
        var issuingMessage: SentMessage? {
            orderedSentMessages.last { $0.kind.issuesTheInvoice }
        }

        /// `createdOn` HAS NO DEFAULT, deliberately. Each constructor has to say
        /// what day it is creating on, because a default would let one that forgot
        /// stamp the wrong day or none at all, silently (L168): a draft made from a
        /// booking is created today, and an imported invoice was created on a day
        /// only its source knows.
        init(
            client: Client?,
            kind: InvoiceKind,
            invoiceDate: BusinessDate?,
            hourlyRate: Money,
            taxRate: TaxRate,
            createdOn: BusinessDate?
        ) {
            self.createdOn = createdOn
            self.client = client
            self.kind = kind
            self.invoiceDate = invoiceDate
            self.hourlyRate = hourlyRate
            self.taxRate = taxRate
        }

        // MARK: the order things are read in

        /// A collection read from a store carries no order unless the read declares
        /// one (L343), and a relationship is a collection. Both accessors below sort
        /// explicitly rather than rendering whatever came back.
        ///
        /// MEASURED, NOT ASSUMED. Removing the sort here and re-running returns three
        /// lines inserted first, second, third as `["third", "second", "first"]`, so
        /// an invoice rendered straight from the relationship would print its charges
        /// backwards. The rule is not theoretical in this store.
        var orderedLineItems: [LineItem] { lineItems.sorted { $0.sortIndex < $1.sortIndex } }

        var orderedShoots: [Shoot] { shoots.sorted { $0.sortIndex < $1.sortIndex } }

        /// Whether nothing stands behind this invoice: no booking, no import and no
        /// shoot. Its client, kind and date of the work are then Dan's to set, where
        /// a booked invoice takes them from its booking (ovation#914).
        var wasMadeFromScratch: Bool {
            bookingKey == nil && importKey == nil && importBatchID == nil && shoots.isEmpty
        }

        /// Whether the invoice screen offers this invoice's client, kind and date of
        /// the work to choose: nothing stands behind it and it has not gone out. The
        /// one answer the screen's head and the list's `Add date` both read.
        var isADraftFromScratch: Bool { wasMadeFromScratch && sentStatus == .notSent }

        func add(_ item: LineItem) {
            item.sortIndex = (lineItems.map(\.sortIndex).max() ?? -1) + 1
            lineItems.append(item)
        }

        /// Take back one shoot's typed times, and the hours stored beside them.
        ///
        /// DAN'S DECISION, 2026-09-19 (ovation#431), put to him against keeping the
        /// last price: clearing a time puts the invoice back to waiting on the
        /// times, exactly as a fresh draft is, and nothing may be sent until they
        /// are typed again.
        ///
        /// WHY THE HOURS GO IN THE SAME WRITE. `LineItem.billedHours` reads the
        /// shoot's times where they exist and the line's own stored hours where they
        /// do not, and that second arm is right for the population it was written
        /// for: a QuickBooks row imported under ovation#68 carries hours and was
        /// never timed, as the design record's own PDF fixtures are. A shoot whose
        /// times have been CLEARED is indistinguishable from one of those in the
        /// data, so the reader cannot tell them apart and the WRITER has to. Left
        /// alone, the invoice would go on pricing from a figure that appears on no
        /// screen (L46, L544).
        ///
        /// ADDRESSED TO THE SHOOT IT WAS ASKED ABOUT, by identity, because PRD 5.1a
        /// puts more than one shoot on an invoice and an action carrying out a
        /// decision must reach only the records that decision was made over (L166).
        func clearTimes(of shoot: Shoot) {
            shoot.shotFrom = nil
            shoot.shotUntil = nil
            for line in lineItems where line.shoot?.id == shoot.id {
                line.hours = nil
            }
        }

        func add(_ shoot: Shoot) {
            shoot.sortIndex = (shoots.map(\.sortIndex).max() ?? -1) + 1
            shoots.append(shoot)
        }

        // MARK: what it comes to

        /// Whether this invoice's client has any referral credit banked to spend.
        ///
        /// ovation#457. ASKED OF THE INVOICE RATHER THAN READ THROUGH IT, because
        /// `InvoiceEditCommand.Open` is the menu's projection of this invoice and
        /// the menu has to know whether applying a credit could do anything.
        ///
        /// The client is bound first, as in `clientTaxStatus` below and across the
        /// app; ovation#497 holds why (a compiler fault that depends on how files
        /// are batched) and the measurement behind it.
        var clientHasReferralCreditBanked: Bool {
            let client = self.client
            return (client?.referralBalance ?? .zero) > .zero
        }

        /// What the referral credit takes off. Zero where there is none.
        var referralCreditAmount: Money { referralCredit?.amount ?? .zero }

        /// Every figure this invoice comes to, priced from its charges by the one
        /// arithmetic a correction is priced by too (ovation#46).
        var pricing: InvoicePricing { charges.pricing }

        /// The lines, LESS the referral credit, because the credit sits inside the
        /// subtotal and the discount applies to what is left (PRD 5.4b).
        ///
        /// THE CREDIT IS NOT AMONG THE LINES (ovation#126). It used to be, as a
        /// negative one, and round 6 of ovation#111 took it out. The conclusion 5.4b
        /// draws is unchanged and its reason is not, so the subtotal composes two
        /// things rather than summing one.
        var subtotal: InvoiceAmount { pricing.subtotal }

        /// What the discount takes off. Zero where there is none, and no price
        /// where the invoice has none.
        var discountAmount: InvoiceAmount { pricing.discount }

        /// What the tax is charged on. PRD 5.4a: the subtotal AFTER the discount.
        var taxableAmount: InvoiceAmount { pricing.taxable }

        /// The tax, or nothing at all for an exempt client.
        ///
        /// A DRAFT READS ITS CLIENT'S STATUS AT RENDER TIME, and that is a decision
        /// rather than the absence of one (PRD 5a1, ovation#122). Dan's own history
        /// has three clients taxed on some invoices and untaxed on others after
        /// sales tax started in 2022, and a fourth with a taxed and an untaxed line
        /// on the same day, which reads as a status that CHANGES. Put to him on
        /// 2026-09-19 with the measurement, he answered that the tax was applied by
        /// hand and sometimes missed, so the history contains mistakes and the
        /// status stays a fact about the client. Every other rate on this invoice is
        /// frozen at creation; this one deliberately is not.
        ///
        /// A SENT INVOICE READS THE STATUS IT WENT OUT UNDER (ovation#482). 5a1
        /// stated its own cost, that a client who does become exempt would re-draw
        /// every invoice already issued, and PRD 51j1 is the correction it
        /// anticipated: a status can now be corrected, and what went out is what it
        /// says. See `taxStatusCharged`.
        var tax: InvoiceAmount { pricing.tax }

        /// The sales tax status this invoice is charged under: the one it was sent
        /// under once it has gone out, and its client's until then. Nil only where
        /// there is no client, which `tax` charges and nothing labels (L67).
        ///
        /// ONE READING, used by the tax itself, the invoice screen's tax row and the
        /// PDF's, so the figure and the word beside it cannot come to read two
        /// different statuses (L544, L370).
        var taxStatusCharged: TaxStatus? {
            if let sentUnder = taxStatusWhenSent { return sentUnder }
            return clientTaxStatus
        }

        /// Records what a send established, and with it the tax status the invoice
        /// went out under (ovation#482).
        ///
        /// THE ONLY WAY THE APP MOVES `sentStatus`, so a send can never be recorded
        /// without the status it was charged under. A state that means the invoice
        /// may have gone (attempting, sent, or a match that could not tell) keeps
        /// the status recorded when the send was first attempted, because the render
        /// that went out was taken then; a state meaning it did not go makes it a
        /// draft again, and a draft follows its client.
        func recordSendState(_ status: SentStatus) {
            sentStatus = status
            // ANY SEND STATE ENDS A REVIEW'S HOLD ON THE NUMBER (ovation#362), and
            // this is the one place every send state is written, so no writer can
            // record an attempt and leave the number looking like a review's to
            // give back. Going back to not sent does not restore it: see the field.
            numberHeldByAReview = false
            if status == .notSent {
                taxStatusWhenSent = nil
            } else {
                _ = stampSentTaxStatusIfMissing()
            }
        }

        /// The client's recorded status, which `SentTaxStamping` stamps from
        /// (ovation#482). The rule itself lives on that protocol, shared with the
        /// stage that carried version 5's sent invoices into version 6.
        var clientTaxStatus: TaxStatus? {
            let client = self.client
            return client?.taxStatus
        }

        /// Not a number while `isUnpriced` (ovation#924): see `InvoiceAmount`.
        var total: InvoiceAmount { pricing.total }

        // MARK: what has been paid against it

        /// CALCULATED, NEVER TYPED (PRD 5.14). It reads through the allocations that
        /// still stand, so a released one stops counting the moment it is released
        /// and nothing has to remember to undo a flag.
        var amountPaid: Money {
            Money.sum(of: allocations.filter { $0.releasedOn == nil }.map(\.amount))
        }

        /// The total less what is applied, which goes below nothing once more money
        /// is applied than the invoice comes to. That overpayment is real money, so
        /// arithmetic and the record read this; nothing shown to a person does.
        var amountOutstanding: InvoiceAmount { total.less(amountPaid) }

        /// What is still owed, never below $0.00: the one figure anything shown to a
        /// person states, so no two surfaces give two answers for one invoice.
        /// `check-forbidden-constructs.sh` refuses `amountOutstanding` outside
        /// Domain and Export.
        var amountDue: InvoiceAmount { amountOutstanding.neverBelowZero }

        /// The day the money that settled this invoice arrived, where it is
        /// settled by money at all.
        ///
        /// THE LATEST STANDING ALLOCATION'S PAYMENT, because an invoice can be
        /// settled by more than one, and what a receipt states is the day it
        /// became paid rather than the day the first instalment turned up
        /// (ovation#326). Released allocations are excluded for the same reason
        /// `amountPaid` excludes them: they are money that no longer stands
        /// against this invoice.
        ///
        /// NIL WHERE NOTHING WAS APPLIED, and nil is not a date to be defaulted:
        /// a receipt with no payment date is a receipt that should not have been
        /// drawn, and `InvoiceDocument` refuses rather than printing one (L67).
        var settledOn: BusinessDate? {
            allocations
                .filter { $0.releasedOn == nil }
                .compactMap { $0.payment?.receivedOn }
                .max { $0.dayKey < $1.dayKey }
        }

        /// Releases every allocation that still stands against this invoice.
        ///
        /// RELEASED, NEVER DELETED (PRD 5.14d). An allocation is a statement about
        /// money that actually arrived, so it outlives the invoice it was pointed
        /// at, and the money returns to the client's unallocated balance rather
        /// than disappearing.
        ///
        /// IT IS HERE RATHER THAN IN EACH WRITER because two writers need it,
        /// `PaymentAllocator` and `InvoiceCloser`, and each one saves in its own
        /// context. Sharing the DATA while copying the code that applies it is not
        /// consolidation: the shared field reads as the single source of truth and
        /// nobody then asks whether the logic beside it was duplicated (L370).
        func releaseActiveAllocations(on day: BusinessDate) {
            for allocation in allocations where allocation.releasedOn == nil {
                allocation.releasedOn = day
            }
        }

        /// PRD 3c. It has no duration yet, so it has no hours and no amount.
        ///
        /// A NAME RATHER THAN A NIL AT EACH SURFACE (ovation#117). Every screen that
        /// shows an amount has to tell this from a comped invoice that really does
        /// come to nothing, and a surface inferring it from a zero would draw the two
        /// the same way while they need opposite actions. The list asks this and
        /// draws `no price`; its action word is `Add hours` (PRD 46f).
        /// ASKED OF WHAT THE INVOICE CHARGES, by `InvoiceCharges.shootsWithNoHours`,
        /// which `refusals` reads too. A surface reading this and a send control
        /// reading `refusals` must never disagree about one invoice, and two
        /// predicates over the same facts is how they come to. A shoot that IS
        /// timed and simply has no line yet is not waiting on anything a person
        /// can give it, so it is not this state.
        var isUnpriced: Bool {
            charges.isUnpriced
        }

        /// Where this invoice stands on money alone.
        ///
        /// IT SAYS NOTHING ABOUT SENDING OR CANCELLING, which are different facts on
        /// different fields. The invoice list's groups (ovation#49) and the export's
        /// payment state column (ovation#61) compose this with `sentStatus` and
        /// `closure`; folding them together here would give one field two meanings
        /// and make a cancelled unpaid invoice indistinguishable from an open one.
        ///
        /// CLEARED IS DELIBERATELY NOT ONE OF THESE. PRD 5.15 puts cleared on the
        /// payment, so one check clears once however many invoices it settled, and an
        /// invoice can never be cleared on its own.
        ///
        /// AN UNPRICED DRAFT IS NEVER PAID (ovation#582). Its total is no price at
        /// all, so nothing paid against it can be all of it: reading it as paid would
        /// take it out of PRD 14j's count of open invoices and let 14h put held money
        /// on the other one by itself. Paid needs money recorded against a known
        /// amount; PRD 5.1b's legitimate zero is a PRICED comp, which still reads as
        /// paid. Money on an invoice whose price is not yet known is part of it.
        /// Asked here, where standing is derived, so every reader agrees (L16).
        var paymentState: InvoicePaymentState {
            InvoicePaymentState.standing(paid: amountPaid, total: total)
        }

        /// Whether money recorded against this invoice covers what it came to, which is
        /// what `Paid in full` on the page, on the screen's foot and on a copy all mean.
        ///
        /// ONE PREDICATE, read by the PDF, the invoice screen and the review sheet, so
        /// no two of them can disagree about one invoice (L16). It is `paymentState`'s
        /// paid, so ovation#582's rule holds here too: an unpriced draft is never paid.
        /// AND MONEY MUST HAVE ARRIVED: a priced comp totalling nothing reads as paid
        /// there, but nobody paid it, so nothing may say Paid in full of it (L11).
        /// AND THE TOTAL IS NOT BELOW ZERO (ovation#971): credit, not money, is what
        /// covers such an invoice, and Paid in full would sit beside a negative figure.
        /// `paymentState` still reads it as paid, because it owes nothing and so must
        /// stay out of the open invoices held money is offered to.
        var isPaidInFull: Bool {
            guard paymentState == .paid, amountPaid > .zero, case .priced(let total) = total else { return false }
            return total >= .zero
        }

        // MARK: what it says about itself

        /// Every reason THIS INVOICE must not go out as it stands, in one place.
        ///
        /// ONE ANSWER RATHER THAN TWO LISTS. A send control asking two independent
        /// questions is one that can be enabled by whichever it asks last, and
        /// two vocabularies for one decision drift (L53, L118). ovation#117's
        /// unpriced draft joins this set rather than standing beside it.
        ///
        /// IT IS THE NARROW QUESTION, AND THERE IS NO LONGER A BOOLEAN OVER IT
        /// (ovation#384). Since ovation#319 two of the reasons an invoice may not
        /// go out live on the footer, in Settings, and an invoice cannot read a
        /// setting. `ReviewGate.refusal(for:footer:launch:)` is the send gate because it
        /// takes the footer and the launch day as well. A `maySend` property used to sit here answering the narrow
        /// question under the whole question's name, with a comment saying so, and
        /// a comment is enforced by nothing while reading as binding (L407): the
        /// token is now refused by `scripts/check-forbidden-constructs.sh`, so the
        /// name cannot come back. Asking this set directly is also the better
        /// assertion, because it names WHICH refusal rather than that there was
        /// one (L140).
        var refusals: Set<InvoiceRefusal> {
            var found: Set<InvoiceRefusal> = []
            // THE DISCOUNT IS ONLY BLAMED WHERE IT IS THE CAUSE (ovation#136). Every
            // positive dollar discount is larger than a NEGATIVE subtotal, so without
            // this condition the discount refusal fires on every credit driven
            // invoice that happens to carry one, and it sends Dan to reduce a number
            // whose reduction changes nothing (L111). Where the subtotal has not gone
            // below zero on its own, an oversized discount genuinely is what takes
            // the invoice under, and it keeps its own name.
            // With no price there is no subtotal to exceed, and the refusals for
            // the missing times say what the invoice waits on.
            if case .priced(let subtotal) = subtotal, subtotal >= .zero,
               discount?.exceeds(subtotal) == true {
                found.insert(.discountExceedsSubtotal)
            }
            if clientTaxStatus == .neverRecorded { found.insert(.taxStatusNeverRecorded) }
            // ovation#914. ASKED OF A DRAFT ONLY, so an imported invoice, whose kind
            // was never recorded and which is already sent, can still be reminded.
            if case .notSent = sentStatus, !kind.wasRecorded { found.insert(.kindNotChosen) }
            if invoiceDate == nil, shoots.isEmpty { found.insert(.workDateNotGiven) }
            // ovation#458. ASKED OF THE LINES AND NEVER OF THE TOTAL, because PRD
            // 5.1b protects a zero total and a comped invoice is exactly that: a
            // line priced at zero. What cannot be sent is a document with nothing
            // on it, which came to zero, rendered cleanly and passed every other
            // refusal.
            if lineItems.isEmpty { found.insert(.nothingIsBeingCharged) }
            // PRD 5.4c. Below zero, never at it: a zero total is the comped invoice
            // PRD 5.1b says no guard may refuse.
            // An invoice with no price is not known to be below zero; the refusals
            // for its missing times below say what it waits on.
            if case .priced(let total) = total, total < .zero { found.insert(.totalBelowZero) }
            // PRD 3b. ASKED OF EVERY SHOOT, because PRD 5.1a puts more than one on
            // an invoice and a rule reading only the first would pass an invoice
            // whose second shoot is the mistyped one.
            if shoots.contains(where: \.isLongerThanAShoot) {
                found.insert(.durationLongerThanAShoot)
            }
            // PRD 3c. EVERY SHOOT WITH NO HOURS IS ASKED, and each names what IT is
            // waiting on, so an invoice covering two shoots can be waiting on two
            // different things at once. ReviewGate's order decides which one a
            // control says.
            let waiting = Set(charges.shootsWithNoHours.map(\.id))
            for shoot in shoots where waiting.contains(shoot.id) {
                switch shoot.timesMissing {
                case .both: found.insert(.shootTimesNotGiven)
                case .end: found.insert(.shootEndTimeNotGiven)
                case .start: found.insert(.shootStartTimeNotGiven)
                case nil: break
                }
            }
            return found
        }
    }
}

// THE NAME THE REST OF THE APP USES (ovation#134). The type belongs to a
// schema VERSION, because a version has to be able to describe a shape that
// is no longer current. Everything outside the store speaks about the shape
// in force, so it says the bare name and this is what points that name at the
// version in force. When a newer version exists, this line moves to it and
// every call site is already correct.
typealias Invoice = OvationSchemaV12.Invoice

extension OvationSchemaV12.Invoice: SentTaxStamping {}
