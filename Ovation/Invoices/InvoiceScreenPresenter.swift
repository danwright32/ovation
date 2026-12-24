// ovation#457, PRD 4, 4a, 5, 7, 8, 51a to 51l. The screen an invoice is actually
// built on, decided here rather than in a view.
//
// THE DESIGN WAS SETTLED FIRST AND THIS IS IT IN SWIFT. `docs/design/invoice.html`
// is nine rounds agreed with Dan, and every treatment below is that file's rather
// than a fresh judgement. Where a label differs from the PDF's it is because the
// two surfaces settled it separately: the PDF writes "Sales tax (8.875%)" and this
// screen writes "Sales tax, 8.875%", each chosen where it was drawn.
//
// EVERY CHOICE IS A VALUE A TEST CAN READ, which is how the invoice list and the
// review sheet are written too. The states that matter here are the ones no
// ordinary fixture produces: waiting on a time, a credit larger than the charges,
// an invoice already paid. A decision made in a view body can only be checked by
// rendering it.
//
// IT HOLDS NO CONTEXT AND WRITES NOTHING, which is PRD 51l and ovation#440 rather
// than tidiness. A screen holding an object from before an actor wrote to it puts
// its whole stale snapshot back on its next save: the allocated number is
// overwritten, nothing throws, and the surface reports success.
// `scripts/check-forbidden-constructs.sh` refuses a view that holds one.
//
// IT READS NO CLOCK. `today` arrives as an argument, so a screen cannot be right
// this morning and wrong tonight and no case has to wait for a date to pass (L74).
import Foundation
import SwiftData

@MainActor
@Observable
final class InvoiceScreenPresenter {

    /// One charge, as the four columns the design draws.
    struct Line: Identifiable, Equatable {
        let id: PersistentIdentifier
        /// What the line is for: the shoot's name, or the charge's own summary.
        let describes: String
        /// The venue and the day, beneath the description.
        let beneath: String
        /// Blank on a flat charge, which has no hours and must not read as zero.
        let hours: String
        /// Blank on a flat charge for the same reason.
        let rate: String
        let amount: String
        /// Whether `amount` is a word saying what is missing rather than a figure
        /// (round 3). Drawn quieter, and never red: an unpriced draft is work
        /// waiting, not something that has gone wrong (PRD 5.45).
        let amountIsAWord: Bool
        /// What Change on this line starts from, or nil where the line carries no
        /// Change: every line of an invoice with no correction waiting, and the
        /// shoot's own line, whose times price it (ovation#951, PRD 11c).
        var changes: LineChange?
    }

    /// What the panel that changes one written line of a correction starts from.
    struct LineChange: Equatable {
        /// The line in the correction, as the corrector addresses it.
        let line: UUID
        /// What the line is charged as now, which the panel's title and chooser say.
        let name: String
        /// Its amount as a person would type it, or as its hours and rate work it
        /// out where it is charged by its own hours.
        let amount: String
        /// Its hours and rate where it is charged by its own hours, which its panel
        /// changes in place of the amount (ovation#995, PRD 11k). Nil on a flat line.
        let hourly: Hourly?

        init(line: UUID, name: String, amount: String, hourly: Hourly? = nil) {
            self.line = line
            self.name = name
            self.amount = amount
            self.hourly = hourly
        }

        struct Hourly: Equatable {
            let hours: String
            let rate: String

            /// What `hours` at `rate` comes to, by the rule every hourly line is
            /// priced by, or nil where either cannot be read or the hours are not
            /// above zero: that is a line the corrector refuses, and the panel says
            /// no figure for it rather than one it would not save.
            static func workedOut(hours: String, rate: String) -> Money? {
                guard let typed = Hundredths.read(hours), typed > 0,
                      let rate = Money.read(rate) else { return nil }
                return InvoiceCharges.Line.amount(billedHours: Hours(hundredths: typed), unitAmount: rate)
            }
        }
    }

    /// One row of the money block, label and figure.
    struct MoneyRow: Equatable {
        let label: String
        let value: String
        /// Whether it is drawn as the closing figure rather than a step toward it.
        let isTotal: Bool
        /// Whether this is the discount's row, so the screen can put its
        /// controls directly beneath it.
        ///
        /// A FLAG RATHER THAN THE LABEL. The design record puts that line
        /// "beneath it", meaning beneath the discount row and above the tax and
        /// the total, and a view finding the row by matching its words would
        /// break on the first refinement of them, which already differ between
        /// a share and an amount (L103).
        var isDiscount = false
        /// The check that `Mark cleared` on this row clears, or nil where the row
        /// offers no such thing (PRD 51n). Only a check that has not cleared
        /// carries one.
        var clears: PersistentIdentifier?
        /// A quiet line rather than a figure: a check waiting to clear on an
        /// invoice already paid in full, said under the Total (round 2).
        var isQuiet = false
        /// What the screen draws each row under. Two payments can share their
        /// words, "Check, not cleared", and a row keyed by its label would draw
        /// one of them twice and the other not at all.
        var id: String { key ?? label }
        var key: String?
        /// The invoice `Remove` on this row takes the client's held money back off,
        /// or nil where the row offers no such thing (PRD 14i). Only the held money
        /// line carries one.
        var takesOffHeld: PersistentIdentifier?
        /// What pressing this row's word puts the client's held money on, or nil
        /// where it offers nothing (PRD 14i and 14j).
        var offersHeld: HeldOffer?
        /// A sentence rather than a label and a figure: what stays held, or why
        /// nothing was put on this invoice (PRD 14j, 14k). Drawn quiet, across the
        /// block, with no figure beside it.
        var isSentence = false
    }

    /// The word that puts a client's held money on this invoice, and the invoice
    /// it is addressed to, carried rather than looked up again when it is pressed
    /// (L166).
    struct HeldOffer: Equatable {
        /// `Use it here` where the client has more than one open invoice (14j), and
        /// `Use it` where Dan took it off this one with `Remove` (14i).
        let word: String
        let invoice: PersistentIdentifier
    }

    /// What the foot's main action is (round 9, and ovation#510 for a sent one).
    enum FootAction: Equatable {
        /// A draft: Review, which may be refused with the reason beside it.
        case review
        /// Sent and still owed: Record a payment opens the payment sheet.
        case recordPayment
        /// Sent and settled: the foot says Paid in full and offers nothing.
        case paidInFull
        /// Cancelled or deleted: nothing is offered.
        case none
        /// A correction waits on it: Discard correction (ovation#951), and Review once
        /// a correction can be sent (ovation#952).
        case correction
        case markUnsent
    }

    struct PaymentStart: Equatable {
        let amount: String
        let received: BusinessDate
        let method: PaymentMethod
        var heading = ""
    }

    /// One shoot in the head, with the times Dan types and what they produce
    /// (round 4b: "beside the shoot", chosen by Dan and then re-drawn at the
    /// multiple event case he was worried about).
    struct TimedShoot: Identifiable, Equatable {
        let id: PersistentIdentifier
        /// The shoot as the charges name it, which is how a correction's writer is
        /// told which shoot a time or a date is for.
        let charged: UUID
        let name: String
        let start: ClockTime?
        let end: ClockTime?
        /// What the times produce, or what is missing. Empty when there is
        /// nothing to say.
        let derived: String
    }

    /// The four columns, in the design's order.
    static let columns = ["Description", "Hours", "Rate", "Amount"]

    /// The client's name, or `noClient` where the invoice has none.
    let client: String
    /// What stands where a client's name would, on this screen and on the
    /// invoice list's row alike, so one invoice is never nameless in one place and
    /// said to have no client in the other.
    static let noClient = "No client"
    /// The shoot and its date, under the client. Never empty: an invoice with no
    /// shoot says so, because an empty line reads as a screen still loading (L10).
    let shoot: String
    let lines: [Line]
    let money: [MoneyRow]
    let footAction: FootAction
    /// ovation#548. The word beside the main action, or nil where the design draws
    /// none: `Remind` beside Record a payment, `Send a copy` beside Paid in full
    /// (round 9, `footFor`). Each opens the one review sheet on that kind of send.
    ///
    /// DERIVED FROM `footAction` rather than decided again, so the second word can
    /// never sit beside a main action it does not belong with (L16).
    let footSecond: InvoiceMailKind?
    /// ovation#556. What the history pane lists, read from this invoice.
    let history: InvoiceHistory
    /// ovation#949, PRD 11j. What stands under each send in the history, by the
    /// entry's id: Open PDF where the PDF kept for it verified as this screen was
    /// read, or the sentence in its place.
    ///
    /// NEVER READ PER DRAWING, and not per reading of the invoice either: the shell
    /// reads an invoice when it is opened and again after each write, so a kept PDF
    /// that looks untouched since it was last verified keeps the line `keptPDFs`
    /// remembers for it.
    let pdfLines: [String: InvoiceHistory.PDFLine]
    /// What each kept PDF came to when last verified, which a press goes through
    /// so that what it finds is not outlived by an older answer.
    let keptPDFs: InvoiceHistory.KeptPDFVerdicts
    /// Where this launch keeps the PDFs it sent, which a press on Open PDF verifies
    /// against again, or nil in a launch that may touch nothing real.
    let documentsRoot: URL?
    /// Nil wherever the foot does not offer Record a payment.
    let paymentStarts: PaymentStart?
    /// The due date as a date, or empty where there is none. BLANK RATHER THAN A
    /// PLACEHOLDER, which the design record states for the reason PRD 5.1b gives:
    /// a zero is a legitimate comped invoice and a missing value must not look
    /// like one.
    let due: String
    /// The date the invoice was written, rendered, or empty where it has none.
    ///
    /// THE FOOT SAYS BOTH (ovation#473). The design record draws "Dated 29 Aug
    /// 2026, due ...", and the app printed only the second, so the number every
    /// term is counted from appeared on the screen nowhere.
    let issued: String
    /// What the due control offers.
    let dueChoices: [DueChoice]
    /// The shoots this invoice's client has booked, which every date panel's
    /// calendar marks (PRD 51v). Empty where the invoice has no client.
    let bookings: [ClientBooking]
    /// Which the invoice IS, drawn at the top right: "Draft", "Invoice 1042", or a
    /// draft that is holding a number (ovation#411).
    let state: String
    /// Why this invoice cannot be reviewed, or nil when it can.
    let refusal: String?
    /// The refusal the FOOT draws, which is the gate's answer except where the
    /// money block is already stating that same fact with the two answers beside
    /// it. ovation#457.
    ///
    /// EVERY FACT ONCE PER SCREEN (L605). `refusal` is unchanged and still governs
    /// whether Review may be pressed and what it says to a screen reader; this is
    /// only what is DRAWN at the foot, and it exists because the tax question is
    /// the first refusal on this screen with a remedy in the body. Saying it in
    /// both places is the composition defect that shows only when the page is read
    /// as one surface, and it shipped that way until the screen was looked at.
    ///
    /// IT STANDS DOWN ONLY FOR A FACT A CONTROL ON SCREEN IS ANSWERING (L324). A
    /// missing payment line stops every invoice in the app and the gate says it
    /// FIRST, so a rule that went quiet whenever the question was on screen would
    /// hide it and send Dan to answer a tax status that is not what is stopping
    /// him.
    ///
    /// DERIVED FROM `remediesShown` RATHER THAN WRITTEN AS ONE CONDITION PER
    /// CONTROL (ovation#483). The tax question was the first remedy in the body
    /// and is not the last, and a rule each new control has to remember to join is
    /// one the next control forgets, with nothing but a screen that reads slightly
    /// wrong to show for it (L621).
    ///
    /// COMPARED AGAINST THE GATE'S OWN SENTENCE rather than a second copy of those
    /// words here, so the two cannot drift into disagreeing (L118, L370).
    let refusalAtTheFoot: String?
    let heldAtTheFoot: String?

    /// A control in the body that answers a refusal where its fact is stated.
    /// ovation#483.
    ///
    /// EACH ONE DECLARES THE REFUSAL IT ANSWERS, through a switch with no default,
    /// so a control added here cannot be added without saying which fact the foot
    /// should then leave to it (L113). A control that answers no refusal is not a
    /// member at all.
    enum BodyRemedy: CaseIterable, Equatable {
        /// The tax status question in the money block, with its two answers.
        case taxQuestion

        /// The refusal this control answers.
        var answers: InvoiceRefusal {
            switch self {
            case .taxQuestion: return .taxStatusNeverRecorded
            }
        }
    }

    /// The body remedies this screen is drawing, in the order they are listed in
    /// `BodyRemedy`.
    ///
    /// READ FROM THE SAME VALUES THE VIEW DRAWS, so the foot stands down only for
    /// a control that is actually on screen (L16).
    let remediesShown: [BodyRemedy]

    /// The shoots, with their times, in the head.
    let shoots: [TimedShoot]
    /// The one question this screen asks about the CLIENT rather than the invoice,
    /// or nil once it has been answered. ovation#457, PRD 5.5.
    ///
    /// IT IS ANSWERABLE WHERE IT IS SAID, which is the design record's own rule:
    /// the two answers sit in the block that states the fact. Until this existed
    /// the foot named the one thing stopping the invoice and offered no way to do
    /// it, and the only place the status could be set was the roster pass, which
    /// is a different screen reached from a different place (L80, L111).
    let taxQuestion: TaxQuestion?

    /// The tax status question, as the design record draws it.
    struct TaxQuestion: Equatable {
        /// The design record's own sentence. It STATES THE FACT AND EXPLAINS NO
        /// INTERFACE (L604): the record settled deliberately that no sentence here
        /// says the answer is recorded on the client, because that was the
        /// interface being explained rather than the domain.
        let says: String
        /// The answers, from `TaxStatus.answers` rather than two strings written
        /// here, so this screen and the roster pass offer one list (L611, L89).
        let answers: [TaxStatus]
        /// WHO IT IS ABOUT, carried by the question rather than looked up again
        /// when it is answered. The answer is a fact about this client, so the
        /// action is addressed by the same thing the question was asked about and
        /// cannot land on another (L166).
        let about: PersistentIdentifier
    }

    /// One service type a line may be added as.
    ///
    /// THE IDENTIFIER IS CARRIED so the write is addressed by the same thing the
    /// choice was made about, rather than looked up again by name when it is
    /// used (L166).
    struct ServiceChoice: Identifiable, Equatable {
        let id: PersistentIdentifier
        let name: String
        /// What it usually charges, which prefills the amount, or nil where it
        /// has none. NIL RATHER THAN ZERO: the design record says in terms that a
        /// type charging nothing and a type with no usual amount are different
        /// things, and one of them would prefill every line with 0.00 (PRD 5.1b).
        let usually: Money?
    }

    /// The types a line may be added as.
    ///
    /// EVERY ACTIVE ONE, including the hourly photography type. Nothing in the
    /// design record takes it out of this list, and leaving it out would be a
    /// change to the list Dan judged rather than an implementation detail.
    ///
    /// IN A DECLARED ORDER, because a collection read from a store carries none
    /// unless the read declares one (L343). It is by name: the seeder's own order
    /// is not recoverable, since nothing records it.
    let serviceTypes: [ServiceChoice]
    /// Whether the types could not be read out of the store, which leaves
    /// `serviceTypes` empty although the store may hold some.
    let serviceTypesCouldNotBeRead: Bool

    /// Whether a line may be added at all.
    ///
    /// AN ORDINARY DRAFT WITH SOMETHING TO CHOOSE, and making a type counts. A word
    /// that opens a list with nothing in it is a control that does nothing, which
    /// is the defect ovation#450 named (L109), and `InvoiceLineWriter` refuses the
    /// same states this hides the word for, because a screen gating a write is not
    /// the write being guarded (L196).
    ///
    /// TWO CONDITIONS, AND THE SECOND HAS TWO WAYS TO HOLD (ovation#490). The list
    /// ends in the word that makes a type, so where the screen can make one it is
    /// never empty; requiring a type to exist hid the only route to creating the
    /// first one. Whether the screen CAN make one is the view's to say, since it
    /// holds the control, so it is asked rather than assumed.
    ///
    /// NOT WHERE THE TYPES COULD NOT BE READ (ovation#936). The list would open
    /// holding only the word that makes a type, which is how a store with no
    /// types looks, and a type made there could be one the store already holds.
    func mayAddLine(canMakeAType: Bool) -> Bool {
        mayEdit && !serviceTypesCouldNotBeRead && (!serviceTypes.isEmpty || canMakeAType)
    }

    /// The discount as its own controls need it, or nil where there is none to
    /// edit or no editing it. ovation#457, PRD 5.4a.
    ///
    /// NO DISCOUNT IS NO LINE. The design record puts it plainly: it "is not on
    /// the screen at all until there is one", because space is earned by
    /// frequency and 96% of issued invoices carry none.
    struct DiscountEdit: Equatable {
        /// A share of the pre tax subtotal, or an amount off it.
        let isPercent: Bool
        /// The value as a person would type it, which is what the field shows.
        let typed: String
    }

    let discountBeingEdited: DiscountEdit?

    /// What the Edit menu needs to know about this invoice. ovation#457.
    ///
    /// BUILT HERE BECAUSE THIS IS WHERE THE INVOICE IS. The menu is declared on
    /// the app, outside every view, and the shell holds only this presenter, so
    /// turning the invoice into the values the menu reads is this type's own job
    /// and is done in the one place that already does it (PRD 51l).
    let editMenuFacts: InvoiceEditCommand.Open

    /// The Edit menu's entries a sent invoice's foot also offers, in the menu's
    /// order, ahead of the foot's own words. ovation#1015, PRD 13d and 13e.
    let footMenuEntries: [InvoiceEditCommand.Entry]

    /// What the Delete this draft panel says and asks about this invoice, or nil
    /// where it is not a draft that can be deleted (PRD 1b, 14o).
    ///
    /// NIL BY THE WRITER'S OWN ANSWER, the one the Edit menu's entry reads through
    /// `editMenuFacts`, so the entry and the panel it opens cannot disagree.
    let deletion: DraftDeletion?

    /// Whether the times may be typed at all.
    ///
    /// AN ORDINARY DRAFT ONLY. A sent invoice's times priced a document a client
    /// holds, and an unsettled send's may already be in their inbox, so the field
    /// is not offered rather than offered and then refused: a control that opens
    /// onto a refusal is a dead control (L651, L109). `ShootTimesWriter` refuses
    /// the same states, because a screen gating a write is not the write being
    /// guarded (L196).
    let mayEdit: Bool

    /// What the head of a draft made from scratch offers, or nil on every other
    /// invoice. ovation#914, PRD 2 and 2a.
    ///
    /// ONLY WHILE NOTHING STANDS BEHIND THE INVOICE AND IT IS UNSENT, which is the
    /// rule `FromScratchDrafter.apply` refuses by, read off the same two facts: a
    /// booked draft takes its client, kind and date from its booking, and a sent
    /// invoice keeps what the client was told.
    let fromScratch: FromScratchHead?

    struct FromScratchHead: Equatable {
        struct ClientChoice: Equatable {
            let id: PersistentIdentifier
            /// What the list tells two clients of one name apart by.
            let key: String
            let name: String
            let isCurrent: Bool
        }

        struct KindChoice: Equatable {
            let kind: InvoiceKind
            let says: String
            let isCurrent: Bool
        }

        /// Every client the store holds and no other, in the Clients screen's order,
        /// or nil where they could not be read out of it. NEVER AN EMPTY LIST
        /// STANDING FOR A FAILURE: a store holding no client is an empty list, and
        /// a list that was never read offers nothing to choose and says why.
        let clients: [ClientChoice]?
        /// Whether the draft has a client. READ OFF THE DRAFT, never off the list,
        /// so clients that could not be read do not make a draft that has one look
        /// like a blank draft, which leaving the screen removes.
        let clientIsChosen: Bool
        /// What the head says where the clients could not be read. It names what
        /// cannot be done here and points at the rail, where the failure itself is
        /// written, as the list's and the Clients screen's own such states do.
        static let clientsCouldNotBeRead = "The clients could not be read, so this invoice's client "
            + "cannot be chosen or changed here. What went wrong is at the foot of the rail."
        /// `InvoiceKind.offered`, in its order.
        let kinds: [KindChoice]
        /// The kind as chosen, or nil until one is.
        var kind: String? { kinds.first(where: \.isCurrent)?.says }
        /// The date of the work, written, or nil until it is given.
        let workDay: String?
        /// The day the screen was read on, which the date panel opens on when the
        /// draft has no date of its own yet.
        let today: BusinessDate
    }

    var mayReview: Bool { refusal == nil }

    /// What pressing Cancel this invoice finds (ovation#47, PRD 13 and 13a).
    struct Cancelling: Equatable {
        /// The number the question names.
        let number: Int64?
        /// Why it may not be cancelled, in the writer's own sentence, or nil where
        /// the panel asks. Read from `CancellationRefusal.refusing`, the rule the
        /// writer itself applies, so the two cannot disagree.
        let refusal: String?
        /// Whether the refusal is said under the question it answers, which only
        /// the one for a waiting correction is.
        var refusalKeepsTheQuestion = false
        /// The deposit standing against a numbered draft never sent, or nil. Where
        /// there is one, Cancel opens the panel that asks what happened to it in
        /// place of the question (Dan, ovation#946).
        var deposit: DraftDeletion? = nil
    }

    /// Nil where there is nothing to cancel: a draft, a send not yet settled, or an
    /// invoice already closed. The Edit menu offers the entry on the same test.
    let cancelling: Cancelling?

    /// What pressing Delete test invoice finds (ovation#1017, PRD 1f).
    struct DeletingTheTest: Equatable {
        /// The number the question names.
        let number: Int64?
        /// Why it may not be deleted, in the writer's own sentence, or nil where the
        /// panel asks. Read from `Invoice.whyItIsNotDeletedAsATest`, the rule the
        /// writer itself applies, so the two cannot disagree.
        let refusal: String?
    }

    /// Nil on every invoice that is not a test invoice. The Edit menu offers the
    /// entry on the same test.
    let deletingTheTest: DeletingTheTest?

    let cancelledBand: String?

    /// A cancelled invoice has no foot, because neither its dates nor its actions
    /// apply any longer (Dan, ovation#47).
    var drawsTheFoot: Bool { cancelledBand == nil }

    /// What the screen says and offers while a correction waits on this invoice, or
    /// nil where none does. ovation#951, PRD 11a to 11e.
    ///
    /// WHILE IT IS SET, the lines, the times, the dates and the money block are the
    /// correction's, and every figure the client was told is read from the invoice.
    let correction: Correcting?

    let firstSend: FirstSend?
    let foundWithoutItsCharges: FoundWithoutItsCharges?

    /// The question Remove asks before a shoot comes off, and what it changes.
    struct ShootRemoval: Equatable {
        let question: String
        /// The lines that come off with it and the total that is left, worked out
        /// from what the correction or the draft holds now.
        let consequence: String
        /// Whether the answers say what happens to the shoot's booking, which only a
        /// draft's shoot from a booking asks (ovation#1053, PRD 11s).
        var asksAboutItsBooking = false
    }

    /// What Remove on each shoot's name line of a draft asks, by the shoot's id
    /// in the draft's charges (ovation#1053, PRD 11r). Empty on anything but an
    /// unsent draft, and without the only shoot, which stays.
    let draftRemovals: [UUID: ShootRemoval]

    /// Each shoot's day on a draft that may still change, in the shoots' order, with
    /// the word that changes it (ovation#1091, PRD 11u). Empty on anything but an
    /// unsent draft. `removal` is nil on each: a draft's Remove is `draftRemovals`'.
    let draftShootDays: [Correcting.ShootDay]

    struct Correcting: Equatable {
        /// One shoot's day, with the word that changes it.
        struct ShootDay: Identifiable, Equatable {
            var id: UUID { shoot }
            let shoot: UUID
            let name: String
            /// The day as written, or what stands for a shoot with none.
            let day: String
            /// The day the date panel opens on where `day` is not a date: the shoot's
            /// own, or the day the screen was read on where it has none.
            let example: BusinessDate
            /// What Remove on its name line asks, or nil where the shoot is
            /// the correction's only one, which stays (ovation#992, PRD 11l).
            var removal: ShootRemoval?
        }

        /// Above the client's name: that this is a correction and is not sent, and
        /// which version the client has.
        let band: String
        /// What the band's own action sends of the version the client has, or nil
        /// where that version offers neither a reminder nor a copy.
        let bandSends: InvoiceMailKind?
        var bandWord: String? {
            switch bandSends {
            case .reminder?: return InvoiceMailKind.reminder.footWord
            case .copy?: return "Send a copy of it"
            case nil: return nil
            }
        }
        /// Whether the correction may still be changed, which it may not once its
        /// own send may have gone out.
        let mayChange: Bool
        /// Each shoot's day, where it may be changed. Empty where nothing may.
        let shootDays: [ShootDay]
        let discardQuestion: String
        /// What discarding leaves, which the panel says before it is confirmed.
        let discardConsequence: String
        /// Why the correction is not discarded, in the writer's own sentence, or nil
        /// where Discard correction asks.
        let whyNotDiscarded: String?
        /// The question a refusal to send it is said under.
        let sendQuestion: String
        /// What It went out asks.
        let wentOutQuestion: String
        /// What the foot offers of the correction itself (ovation#952).
        let foot: Foot
        /// Where Gmail accepted it and its charges are not on the invoice, what the
        /// band says of putting them on; nil in every other state.
        var accepted: Accepted? = nil

        enum Foot: Equatable {
            /// Not sent: Discard correction, and Review.
            case review
            /// Its send was begun and Gmail never answered: It did not go out and
            /// It went out (PRD 11h), with what counting it would change.
            case unsettled(wentOutConsequence: String?)
            /// Gmail accepted it and its charges are not on the invoice yet. The
            /// foot offers nothing; Try again is in the band (PRD 11m, D6).
            case accepted
        }

        /// The band of a correction Gmail accepted whose charges are not on the
        /// invoice (ovation#1018, PRD 11m and 11n).
        struct Accepted: Equatable {
            /// "invoice 1042", as the sentence names it.
            let about: String
            /// " on 6 Oct", or nothing where the day cannot be read.
            let wentOut: String

            /// What the band says while a try runs, after one failed, or, before the
            /// screen has tried at all, that the launch could not put them on.
            func band(_ applying: AcceptedApplyState?) -> String {
                let couldNot = "Correction to \(about) went out\(wentOut). Ovation could not put its charges on "
                    + "the invoice"
                switch applying {
                case nil:
                    return couldNot + "."
                case .trying?:
                    return "Putting the charges of the correction to \(about) on the invoice."
                case .failed(let why, let at)?:
                    return couldNot + ": \(why.why). Last tried \(BusinessCalendar.timeOfDay(for: at))."
                }
            }
        }
    }

    /// - Parameter serviceTypes: what a line may be added as, or nil where they could
    ///   not be read out of the store.
    /// - Parameter clients: what a draft made from scratch chooses its client from,
    ///   or nil where they could not be read out of the store.
    /// - Parameter documentsRoot: the folder every PDF sent is kept in, or nil in a
    ///   launch that may touch nothing real, where a kept PDF says it cannot be opened.
    ///   It has no default, because a caller that left it out would build a screen
    ///   whose every kept PDF says it cannot be opened, and nothing would say why.
    /// - Parameter keptPDFs: what is remembered of each kept PDF from earlier readings,
    ///   or nil to verify every one from its file.
    init(invoice: Invoice, footer: InvoiceFooter, launch: LaunchCutoff, today: BusinessDate,
         serviceTypes: [ServiceType]? = [], clients: [Client]? = [], documentsRoot: URL?,
         keptPDFs: InvoiceHistory.KeptPDFVerdicts? = nil,
         firstSendFacts: FirstSendFacts = FirstSendFacts()) {
        let firstSend = FirstSend(invoice, knowing: firstSendFacts)
        self.firstSend = firstSend
        serviceTypesCouldNotBeRead = serviceTypes == nil
        // RETIRED RATHER THAN DELETED (PRD 5.30), so a retired type is still in
        // the store and is kept out here rather than found not to be there.
        self.serviceTypes = (serviceTypes ?? [])
            .filter { $0.retiredOn == nil }
            .map { ServiceChoice(id: $0.persistentModelID, name: $0.name,
                                 usually: $0.defaultUnitAmount) }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        // Bound first rather than read as `invoice.client?.member`: that form trips a
        // compiler fault that depends on how files are batched (ovation#497).
        let invoiceClient = invoice.client
        client = invoiceClient?.name ?? Self.noClient
        bookings = ClientBooking.of(invoiceClient)
        // ONE READING OF WHAT IS DRAWN, the invoice's own charges or the waiting
        // correction's, so the head, the table and the money block cannot be drawn
        // from two different versions of one invoice.
        let waiting = invoice.correction
        let drawn = waiting.map { Drawn($0, on: invoice) } ?? Drawn(invoice)
        let mayChange = waiting.map { !$0.sendMayHaveGone } ?? false
        // A DRAFT IS CHANGED BY THE CORRECTION'S OWN CONTROLS (ovation#1053, PRD 11r).
        let isADraft = invoice.sentStatus == .notSent && firstSend == nil
        let draftMayChange = waiting == nil && isADraft && invoice.closure == nil
        shoot = Self.shootLine(drawn)
        lines = Self.rows(of: drawn) { line in
            guard mayChange || draftMayChange, line.shootID == nil else { return nil }
            // The figure's formatter writes no sign, and a field that dropped one
            // would turn an amount taken off into a charge on Save.
            func typed(_ money: Money) -> String { (money < .zero ? "-" : "") + PDFText.amount(money) }
            guard let hours = line.hours else {
                return LineChange(line: line.id, name: line.summary, amount: typed(line.unitAmount))
            }
            return LineChange(line: line.id, name: line.summary,
                              amount: typed(drawn.charges.amount(of: line)),
                              hourly: .init(hours: PDFText.hoursSaid(hours), rate: typed(line.unitAmount)))
        }
        // WHAT THE CLIENT HAS, asked of the invoice whether or not a correction
        // waits, because the band's action sends that version.
        let standing = firstSend?.footAction ?? Self.footAction(for: invoice)
        if let waiting {
            let charged = Self.moneyRows(drawn.charges, totalCarriesTheWeight: false)
            let totalHasAFigure = charged.contains { $0.label == "Total" && !$0.value.isEmpty }
            money = charged + (totalHasAFigure ? Self.paidAndOwedOnceSent(waiting, on: invoice) : [])
            footAction = .correction
        } else {
            let charged = Self.moneyRows(
                drawn.charges, totalCarriesTheWeight: !Self.outstandingIsDrawn(on: invoice))
            // HELD MONEY IS DRAWN ONLY BENEATH A TOTAL WITH A FIGURE, for the reason
            // the design record gives the Total itself: a figure taken off a price
            // nobody has established asserts something the screen cannot support.
            let totalHasAFigure = charged.contains { $0.label == "Total" && !$0.value.isEmpty }
            money = charged
                + (totalHasAFigure ? Self.heldRows(invoice, today: today) : [])
                + Self.paymentRows(invoice)
            footAction = standing
        }
        switch footAction {
        case .recordPayment: footSecond = .reminder
        case .paidInFull: footSecond = .copy
        case .review, .none, .correction, .markUnsent: footSecond = nil
        }
        history = InvoiceHistory(invoice)
        foundWithoutItsCharges = FoundWithoutItsCharges(invoice, history: history)
        self.documentsRoot = documentsRoot
        let keptPDFs = keptPDFs ?? InvoiceHistory.KeptPDFVerdicts()
        self.keptPDFs = keptPDFs
        pdfLines = keptPDFs.lines(for: history, in: documentsRoot)
        paymentStarts = Self.paymentStarts(on: invoice, foot: footAction, today: today)
        heldAtTheFoot = footAction == .review ? Self.heldWhileNothingIsOwed(on: invoice) : nil
        due = drawn.charges.dueDate.flatMap(BusinessCalendar.shortDate) ?? ""
        issued = drawn.charges.invoiceDate.flatMap(BusinessCalendar.shortDate) ?? ""
        dueChoices = Self.dueChoices(issued: drawn.charges.invoiceDate, due: drawn.charges.dueDate)
        state = Self.state(of: invoice, knowing: firstSend)
        // ASKED OF THE SEND GATE, never decided again here, so the sentence on this
        // screen and the one the review refuses with cannot name different things
        // about one invoice (L118, L370). It is the whole question including the
        // footer's two reasons, because a screen offering Review must refuse
        // exactly what Review refuses (L651).
        refusal = ReviewGate.refusal(for: invoice, footer: footer, launch: launch)
        // ONE READING, used by the question itself and by the foot's decision
        // about whether to repeat it, so the two cannot disagree (L16).
        // THE FIGURE IS DRAWN ON A SENT INVOICE AND THE CONTROLS ARE NOT, which
        // is the rule the times and the due date already keep: what a client was
        // told stays on the page, and a control that opens onto a refusal is a
        // dead control (L651).
        discountBeingEdited = isADraft
            ? Self.discountEdit(invoice.discount) : nil
        editMenuFacts = InvoiceEditCommand.Open(invoice)
        // THE MENU'S OWN RULE, ASKED OF THE SAME FACTS, so each word is drawn exactly
        // where its menu entry is offered. A SENT INVOICE ONLY: what a draft's foot
        // offers from the menu is ovation#1072's. WHILE A CORRECTION WAITS THE FOOT
        // HOLDS BACK EDIT AND RESEND AND CANCEL, though the menu still offers both:
        // Cancel there opens only its refusal and Edit and resend reopens the
        // correction already on screen, and a control that cannot be used is not
        // shown.
        let menuFacts = editMenuFacts
        let heldBack: Set<InvoiceEditCommand.Entry> = waiting == nil ? [] : [.editAndResend, .cancel]
        footMenuEntries = menuFacts.sentStatus.wasSent
            ? InvoiceEditCommand.Entry.allCases.filter {
                InvoiceEditCommand.offers($0, menuFacts) && !heldBack.contains($0)
            }
            : []
        deletion = invoice.whyItIsNotADraftToDelete == nil
            ? DraftDeletion(invoice, client: client, shoot: shoot, today: today) : nil
        let asking = Self.taxQuestion(for: invoice)
        taxQuestion = asking
        let shown = BodyRemedy.allCases.filter { remedy in
            switch remedy {
            case .taxQuestion: return asking != nil
            }
        }
        remediesShown = shown
        let answered = shown.map { ReviewGate.sentence(for: $0.answers) }
        refusalAtTheFoot = refusal.map(answered.contains) == true ? nil : refusal
        shoots = drawn.shoots.map(Self.timed)
        // A CORRECTION IS CHANGED WHERE A DRAFT IS, in the same fields, until its
        // own send may have gone out.
        mayEdit = waiting == nil ? isADraft : mayChange
        correction = waiting.map {
            Self.correcting($0, on: invoice, drawn: drawn, sends: standing, today: today)
        }
        draftRemovals = draftMayChange
            ? drawn.charges.shoots.reduce(into: [:]) { found, shoot in
                found[shoot.id] = Self.removal(of: shoot, from: drawn.charges, onADraft: true)
            }
            : [:]
        draftShootDays = draftMayChange
            ? drawn.shoots.map { Self.shootDay(of: $0.shoot, today: today, removal: nil) }
            : []
        fromScratch = invoice.isADraftFromScratch && isADraft
            ? FromScratchHead(
                clients: clients.map { read in
                    ClientsPresenter.inNameOrder(read).map {
                        FromScratchHead.ClientChoice(
                            id: $0.persistentModelID, key: $0.id.uuidString, name: $0.name,
                            isCurrent: $0.persistentModelID == invoiceClient?.persistentModelID)
                    }
                },
                clientIsChosen: invoiceClient != nil,
                kinds: InvoiceKind.offered.map {
                    FromScratchHead.KindChoice(kind: $0, says: $0.exportLabel,
                                               isCurrent: $0 == invoice.kind)
                },
                workDay: invoice.invoiceDate.flatMap(BusinessCalendar.shortDate),
                today: today)
            : nil
        // THE SAME TEST THE EDIT MENU DRAWS ITS ENTRY ON, asked of the same facts,
        // so an entry that is drawn always has something to open.
        let whyNotCancelled = CancellationRefusal.refusing(invoice, now: today.instant)
        let depositToCancel = whyNotCancelled == nil && !invoice.sentStatus.wasSent
            ? DraftDeletion(invoice, client: client, shoot: shoot, today: today,
                            closing: .cancel(number: invoice.number))
            : nil
        cancelling = InvoiceEditCommand.offersToCancel(editMenuFacts)
            ? Cancelling(number: invoice.number, refusal: whyNotCancelled?.sentence,
                         refusalKeepsTheQuestion: whyNotCancelled.map {
                             [.correctionIsWaiting, .correctionMayHaveGone, .correctionWentOut].contains($0)
                         } ?? false,
                         deposit: depositToCancel?.deposit == nil ? nil : depositToCancel)
            : nil
        deletingTheTest = InvoiceEditCommand.offersToDeleteTheTestInvoice(editMenuFacts)
            ? DeletingTheTest(number: invoice.number,
                              refusal: invoice.whyItIsNotDeletedAsATest?.sentence)
            : nil
        if case .cancelled(let on, _) = invoice.closure {
            cancelledBand = ["Canceled", BusinessCalendar.shortDate(on)]
                .compactMap { $0 }.joined(separator: " ")
        } else {
            cancelledBand = nil
        }
    }

    /// One term the due control offers.
    struct DueChoice: Identifiable, Equatable, Sendable {
        var id: String { says }
        /// What the list calls it, from `PaymentTerms` rather than written again.
        let says: String
        /// The day it lands on, said beside the label rather than left to be
        /// counted, which is what the design record's own list draws.
        let lands: String
        let day: BusinessDate
        /// Whether the invoice is already on this term.
        let isCurrent: Bool
    }

    /// The terms, each counted from the INVOICE date.
    ///
    /// FROM THE INVOICE DATE, NEVER FROM TODAY, so the four dates in the list are
    /// the same ones tomorrow. A term computed at read time from the clock can
    /// never age, because every evaluation moves it forward (L74).
    ///
    /// AN INVOICE WITH NO DATE OFFERS NOTHING, because there is nothing to count
    /// from. Four entries all landing on today would be four guesses presented as
    /// the recorded answer (L192).
    ///
    /// AND A DUE DATE ON NO TERM MARKS NONE OF THEM rather than the nearest: a
    /// date Dan typed is its own answer, and marking a term beside it would claim
    /// he had chosen that term (L11).
    private static func dueChoices(issued: BusinessDate?, due: BusinessDate?) -> [DueChoice] {
        guard let issued else { return [] }
        return PaymentTerms.all.compactMap { term in
            guard let day = term.from(issued),
                  let lands = BusinessCalendar.shortDate(day) else { return nil }
            return DueChoice(says: term.says, lands: lands, day: day,
                             isCurrent: due?.dayKey == day.dayKey)
        }
    }

    /// What the head, the table and the money block are drawn from: what the
    /// invoice charges, or what the correction waiting on it would charge.
    private struct Drawn {
        struct TimedRow {
            /// The stored row the shoot is drawn under.
            let row: PersistentIdentifier
            let shoot: InvoiceCharges.Shoot
        }

        struct LineRow {
            /// The stored row the line is drawn under.
            let row: PersistentIdentifier
            let line: InvoiceCharges.Line
            /// The shoot the line names, which on an invoice need not be one the
            /// invoice carries.
            let names: InvoiceCharges.Shoot?
        }

        let charges: InvoiceCharges
        let shoots: [TimedRow]
        let lines: [LineRow]
        /// What a shoot with nothing priced against it says where its amount would
        /// be, in the gate's own short form, or nil where the gate has no word.
        let waitingWord: String?
        let wasMadeFromScratch: Bool

        init(_ invoice: Invoice) {
            let charges = invoice.charges
            self.charges = charges
            let shootRows = Dictionary(invoice.shoots.map { ($0.id, $0.persistentModelID) },
                                       uniquingKeysWith: { first, _ in first })
            shoots = charges.shoots.compactMap { shoot in
                shootRows[shoot.id].map { TimedRow(row: $0, shoot: shoot) }
            }
            let items = Dictionary(invoice.lineItems.map { ($0.id, $0) },
                                   uniquingKeysWith: { first, _ in first })
            lines = charges.lines.compactMap { line in
                guard let item = items[line.id] else { return nil }
                // Bound first, for the compiler fault ovation#497 records.
                let named = item.shoot
                return LineRow(row: item.persistentModelID, line: line, names: named?.asCharged)
            }
            // THE SHORT FORM THE GATE OWNS, never a second wording written here, so
            // the word beside the figure and the sentence under the action come from
            // one place (L118, L370).
            waitingWord = ReviewGate.order
                .first { invoice.refusals.contains($0) && ReviewGate.says(for: $0) != nil }
                .flatMap(ReviewGate.says)
            wasMadeFromScratch = invoice.wasMadeFromScratch
        }

        init(_ correction: InvoiceCorrection, on invoice: Invoice) {
            // PRICED AS THE SHEET, THE PAGE AND THE APPLY PRICE IT, with the referral
            // credit kept within what the correction charges, so the figures here
            // are the ones the client is sent.
            let charges = correction.charges(onceAppliedTo: invoice)
            self.charges = charges
            let shootRows = Dictionary(correction.shoots.map { ($0.id, $0.persistentModelID) },
                                       uniquingKeysWith: { first, _ in first })
            shoots = charges.shoots.compactMap { shoot in
                shootRows[shoot.id].map { TimedRow(row: $0, shoot: shoot) }
            }
            let lineRows = Dictionary(correction.lines.map { ($0.id, $0.persistentModelID) },
                                      uniquingKeysWith: { first, _ in first })
            lines = charges.lines.compactMap { line in
                lineRows[line.id].map { LineRow(row: $0, line: line, names: charges.shoot(of: line)) }
            }
            // A sent invoice's shoots were all priced, so the only times a correction
            // can hold that price nothing are ones too far apart to be a shoot.
            let tooLong = charges.shoots.contains { shoot in
                guard let start = shoot.shotFrom, let end = shoot.shotUntil else { return false }
                if case .longerThanAShoot = ShootDuration.between(start, and: end) { return true }
                return false
            }
            waitingWord = tooLong ? ReviewGate.says(for: .durationLongerThanAShoot) : nil
            wasMadeFromScratch = invoice.wasMadeFromScratch
        }
    }

    /// One shoot's times and what they produce.
    private static func timed(_ timed: Drawn.TimedRow) -> TimedShoot {
        TimedShoot(id: timed.row, charged: timed.shoot.id, name: timed.shoot.name,
                   start: timed.shoot.shotFrom, end: timed.shoot.shotUntil,
                   derived: derived(from: timed.shoot.shotFrom, until: timed.shoot.shotUntil))
    }

    /// What the band, the panels and the shoot's date word say for a waiting
    /// correction.
    ///
    /// - Parameter sends: the foot the invoice would draw with no correction
    ///   waiting, which says what can be sent of the version the client has.
    private static func correcting(_ correction: InvoiceCorrection, on invoice: Invoice,
                                   drawn: Drawn, sends: FootAction,
                                   today: BusinessDate) -> Correcting {
        let told = Self.priceOrNil(invoice.total)
        let about = invoice.number.map { "invoice \($0)" } ?? "this invoice"
        // A DAY IT CANNOT READ IS LEFT OUT, never drawn as a gap.
        var version = "the version sent"
        if case .sent(_, let at) = invoice.sentStatus,
           let day = BusinessCalendar.day(forKey: BusinessCalendar.dayKey(for: at)),
           let written = BusinessCalendar.dayAndMonth(day) {
            version += " \(written)"
        }
        version += told.map { ", for \($0)" } ?? ""
        func on(_ moment: Date) -> String {
            BusinessCalendar.day(forKey: BusinessCalendar.dayKey(for: moment))
                .flatMap(BusinessCalendar.dayAndMonth).map { " on \($0)" } ?? ""
        }
        let mayChange = !correction.sendMayHaveGone
        var bandSends: InvoiceMailKind?
        let band: String
        let foot: Correcting.Foot
        var accepted: Correcting.Accepted?
        // WHAT COUNTING IT WOULD CHANGE, from the settlement the apply writes, so
        // the panel names the figures the invoice then carries.
        func wentOutConsequence() -> String? {
            let settlement = CorrectionSettlement(of: invoice)
            return CorrectInvoice.wentOutConsequence(
                total: settlement.map { PDFText.amount($0.prices.total) },
                owed: settlement.flatMap { $0.owed > .zero ? PDFText.amount($0.owed) : nil },
                held: settlement.flatMap { $0.held > .zero ? PDFText.amount($0.held) : nil })
        }
        let unsettled = "Ovation could not reach Gmail to see. Until it can, the client has either "
            + "\(version), or this one."
        switch correction.waiting {
        case .notSent:
            band = "Correction to \(about), not sent. The client has \(version)."
            switch sends {
            case .recordPayment: bandSends = .reminder
            case .paidInFull: bandSends = .copy
            case .review, .none, .correction, .markUnsent: bandSends = nil
            }
            foot = .review
        case .unconfirmed:
            // The day is the attempt's, which the correction keeps whatever its
            // status has moved on to; one with no attempt kept names no day.
            let began = correction.sendAttempt.map { on($0.startedAt) } ?? ""
            band = "Correction to \(about) may have gone out\(began); \(unsettled)"
            foot = .unsettled(wentOutConsequence: wentOutConsequence())
        case .accepted(let at):
            let made = Correcting.Accepted(about: about, wentOut: on(at))
            accepted = made
            band = made.band(nil)
            foot = .accepted
        }
        return Correcting(
            band: band,
            bandSends: bandSends,
            mayChange: mayChange,
            shootDays: mayChange ? drawn.shoots.map { timed in
                shootDay(of: timed.shoot, today: today,
                         removal: removal(of: timed.shoot, from: drawn.charges, onADraft: false))
            } : [],
            discardQuestion: CorrectInvoice.discardQuestion(number: invoice.number),
            discardConsequence: CorrectInvoice.discardConsequence(number: invoice.number, total: told),
            // THE WRITER'S OWN RULE AND SENTENCE, so Discard correction is answered
            // here exactly where `InvoiceCorrector.discard` would refuse it.
            whyNotDiscarded: mayChange ? nil : CorrectionRefusal.sendMayHaveGone.sentence,
            sendQuestion: CorrectInvoice.sendQuestion(number: invoice.number),
            wentOutQuestion: CorrectInvoice.wentOutQuestion(number: invoice.number),
            foot: foot,
            accepted: accepted)
    }

    /// One shoot's day as the word that changes it reads it, on a correction and on a
    /// draft alike.
    private static func shootDay(of shoot: InvoiceCharges.Shoot, today: BusinessDate,
                                 removal: ShootRemoval?) -> Correcting.ShootDay {
        let day = shoot.when?.day
        return Correcting.ShootDay(shoot: shoot.id, name: shoot.name,
                                   day: day.flatMap(BusinessCalendar.shortDate) ?? "",
                                   example: day ?? today, removal: removal)
    }

    /// What Remove asks of one shoot (D24, D29, D33): the shoot and its date, every
    /// line that comes off with it, and the total left, and on a draft, of a shoot
    /// from a booking, that the booking is then billed nowhere unless Dan says so.
    /// Nil where the rule keeps the shoot.
    ///
    /// ASKED OF THE SAME RULE THE WRITERS RUN, `InvoiceCharges.removingShoot`,
    /// so the lines named and the total said are the ones Remove the shoot leaves.
    private static func removal(of shoot: InvoiceCharges.Shoot, from charges: InvoiceCharges,
                                onADraft: Bool) -> ShootRemoval? {
        guard let left = try? charges.removingShoot(shoot.id) else { return nil }
        let from = onADraft ? "this draft" : "the correction"
        let asksAboutItsBooking = onADraft && shoot.bookingKey != nil
        let date = shoot.when.flatMap { BusinessCalendar.shortDate($0.day) }
        let going = charges.lines.filter { $0.shootID == shoot.id }.map { line -> String in
            guard let hours = charges.billedHours(of: line) else { return line.summary }
            let unit = hours == Hours(whole: 1) ? "hour" : "hours"
            return "\(PDFText.hoursSaid(hours)) \(unit) for \(PDFText.amount(charges.amount(of: line)))"
        }
        let lines: String
        switch going.count {
        case 0: lines = "Nothing it prices comes off \(from)"
        case 1: lines = "Its line, \(going[0]), comes off \(from)"
        default:
            lines = "Its lines, \(going.dropLast().joined(separator: ", ")) and \(going.last ?? ""), "
                + "come off \(from)"
        }
        let total = priceOrNil(left.pricing.total).map { ", and the total becomes \($0)." }
            ?? ", and its total is worked out once every shoot left has its times."
        let consequence = asksAboutItsBooking
            ? "It came from a booking. \(lines)\(total) Its booking is then billed nowhere unless you say so."
            : lines + total
        return ShootRemoval(question: "Remove \(shoot.name)\(date.map { ", \($0)" } ?? "")?",
                            consequence: consequence, asksAboutItsBooking: asksAboutItsBooking)
    }

    /// THE ROUNDING IS NEVER SILENT, AND IT SAYS WHICH RULE MOVED THE FIGURE, which
    /// round 4 settled and neither of the two files the design record was merged
    /// from ever drew: both stopped at "billed as 1.50", so the reason the figure
    /// moved was on the page nowhere. `ShootDuration.Priced.atMinimum` has existed
    /// since it was written and nothing had read it (L46).
    private static func derived(from start: ClockTime?, until end: ClockTime?) -> String {
        guard let start, let end else {
            // Nothing to derive yet, and the row already carries the waiting word,
            // so the head says nothing rather than saying it twice (L605).
            return ""
        }
        switch ShootDuration.between(start, and: end) {
        case .priced(let priced):
            // THE REASON IS ALWAYS GIVEN, which is what round 4 settled, and it is
            // not a claim that the figure moved: it names the rule that produced
            // it. An earlier version here gave it only when the figure had moved
            // UP, which left the design's own worked example ("1h 32m, billed as
            // 1.50 hours, rounded to the nearest quarter") unexplained, because
            // 1.53 hours rounds DOWN to the quarter.
            let why = priced.atMinimum
                ? "the one hour minimum"
                : "rounded to the nearest quarter"
            return "\(elapsed(priced.elapsedMinutes)), billed as "
                + "\(PDFText.hoursFigure(priced.billed)) hours, \(why)"
        case .longerThanAShoot:
            // The gate's own short word, never a second wording of it (L118).
            return ReviewGate.says(for: .durationLongerThanAShoot) ?? ""
        }
    }

    /// What the head's state word says.
    ///
    /// AN UNSENT INVOICE IS A DRAFT HOWEVER FAR ALONG IT IS, which is PRD 46g and
    /// ovation#364: a number means the client has it, not that one was reserved.
    ///
    /// AND A DRAFT HOLDING A NUMBER SAYS SO (ovation#411, Dan 2026-09-21). PRD 10c
    /// gives a number back only while nothing was numbered after it, so an invoice
    /// that took one at Review and was never sent holds it permanently until it is
    /// sent or closed, and NOTHING anywhere said so: the list reads it as a draft
    /// by design, which is right there and left the number with no surface at all.
    /// Dan chose this screen over saying nothing and over reporting it only in the
    /// year end reconciliation, because here the number is a fact about the thing
    /// in front of him.
    private static func state(of invoice: Invoice, knowing firstSend: FirstSend?) -> String {
        guard !invoice.sentStatus.wasSent, firstSend == nil else {
            return invoice.number.map { "Invoice \($0)" } ?? "Draft"
        }
        return invoice.number.map { "Draft, holding \($0)" } ?? "Draft"
    }

    /// The shoot and its day, or what the invoice has instead.
    private static func shootLine(_ drawn: Drawn) -> String {
        let charges = drawn.charges
        let shoots = charges.shoots
        if drawn.wasMadeFromScratch {
            // ovation#914. An invoice with nothing behind it says what it is for and
            // the date of the work where a booked one names its shoot, and says
            // which of the two is still missing.
            let kind = charges.kind.wasRecorded ? charges.kind.exportLabel : "No kind chosen"
            let day = charges.invoiceDate.flatMap(BusinessCalendar.shortDate) ?? "no date given"
            return "\(kind), \(day)"
        }
        guard let first = shoots.first else {
            // PRD 4 puts rush turnaround and preview images on the invoice rather
            // than on a shoot, so an invoice can legitimately have none. It says so
            // rather than drawing a blank where a name belongs.
            return "No shoot on this invoice"
        }
        var parts = [first.name]
        if let day = first.when?.day, let written = BusinessCalendar.shortDate(day) {
            parts.append(written)
        }
        // PRD 5.1a puts more than one shoot on a combined invoice, and the head
        // names the first and its date, then a count rather than a list that would
        // not fit (D26).
        let more = shoots.count > 1 ? " and \(shoots.count - 1) more" : ""
        return parts.joined(separator: ", ") + more
    }

    /// Every row the table draws.
    ///
    /// A SHOOT IS A ROW WHETHER OR NOT IT HAS BEEN PRICED, which is round 2 and
    /// round 3 of the design: the hours are typed into a plain field in the line,
    /// so the line has to exist before there are any hours to type into it. A
    /// table built from the LINE ITEMS alone draws nothing at all for the ordinary
    /// draft, which is the state every invoice starts in (PRD 3c).
    ///
    /// FOUND BY LOOKING AT THE RENDERING. Built from line items, the commonest
    /// screen in the product was a column header over an empty space (L606).
    ///
    /// - Parameter changing: what Change on a line starts from, or nil for a line
    ///   that carries none.
    private static func rows(of drawn: Drawn,
                             changing: (InvoiceCharges.Line) -> LineChange?) -> [Line] {
        // GROUPED AND PRICED BY THE CHARGES, the value the total is summed from, so
        // each line is placed under the shoot the total prices it by, and a line
        // whose shoot is not this invoice's is drawn with the extras rather than
        // lost. A shoot's lines without hours are still left off where another
        // line on that shoot has some.
        let charges = drawn.charges
        let byShoot = Dictionary(grouping: drawn.lines) { charges.shoot(of: $0.line)?.id }
        let line = { (row: Drawn.LineRow) in
            Self.line(row, pricedBy: charges, changes: changing(row.line))
        }
        var rows: [Line] = []
        for shoot in drawn.shoots {
            // PRICED MEANS A LINE CARRIES HOURS, which is the domain's own predicate
            // (`InvoiceCharges.shootsWithNoHours`) and not "a line exists". A real draft is
            // a shoot AND its photography line with no hours, because that is what
            // `Invoice.clearTimes(of:)` leaves and it is the shape that does not
            // dead end on `nothingIsBeingCharged`. Asked as "a line exists", that
            // draft drew the line, and a line with no hours reports its RATE as its
            // amount, so an unpriced draft read `250.00` (L16, L342).
            let priced = (byShoot[shoot.shoot.id] ?? []).filter {
                charges.billedHours(of: $0.line) != nil
            }
            if priced.isEmpty {
                rows.append(Self.waitingRow(for: shoot, saying: drawn.waitingWord))
            } else {
                rows += priced.map(line)
            }
        }
        // PRD 4: rush turnaround and preview images belong to the INVOICE rather
        // than to a shoot, so they follow the shoots rather than being lost.
        rows += (byShoot[nil] ?? []).map(line)
        return rows
    }

    /// A shoot with nothing priced against it yet: a word where the amount would
    /// be, in the design record's own short form.
    private static func waitingRow(for shoot: Drawn.TimedRow, saying word: String?) -> Line {
        Line(id: shoot.row,
             describes: shoot.shoot.name,
             beneath: Self.beneath(shoot.shoot),
             hours: "", rate: "",
             amount: word ?? "",
             amountIsAWord: word != nil)
    }

    /// Where the shoot was and when, under its description.
    ///
    /// ovation#95. THE VENUE IS HOW A SHOOT IS RECOGNISED: two invoices for one
    /// client in one week are told apart by where they were, not by the name
    /// repeated on both, and every handoff record Downbeat writes carries one.
    ///
    /// A MISSING ONE IS NAMED RATHER THAN LEFT AS A GAP. A required value shown
    /// as a blank is indistinguishable from one nobody needed (L67), and an
    /// omitted element does not remove the space it occupied, so the line simply
    /// read as a date sitting where a place should be (L626). A venue of
    /// whitespace drew a leading comma, which reads as a layout fault.
    ///
    /// ONE DERIVATION FOR BOTH LINES, the priced one and the one still waiting on
    /// a time, because they are two renderings of one fact and written twice they
    /// drift (L370).
    private static func beneath(_ shoot: InvoiceCharges.Shoot) -> String {
        let venue = (shoot.venue ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        var parts = [venue.isEmpty ? "No venue recorded" : venue]
        if let day = shoot.when?.day, let written = BusinessCalendar.shortDate(day) {
            parts.append(written)
        }
        return parts.joined(separator: ", ")
    }

    /// One line's four columns.
    ///
    /// DERIVED THE SAME WAY THE PAGE DERIVES THEM (`InvoiceDocument.row`), because
    /// the figure a client reads and the figure Dan approves are one fact. What
    /// differs is only the formatting helper each surface uses.
    private static func line(_ row: Drawn.LineRow, pricedBy charges: InvoiceCharges,
                             changes: LineChange?) -> Line {
        let charge = row.line
        let billedHours = charges.billedHours(of: charge)
        return Line(
            id: row.row,
            describes: row.names?.name ?? charge.summary,
            beneath: row.names.map(Self.beneath) ?? "",
            // A FLAT CHARGE DRAWS NEITHER, blank rather than zero. The design
            // record says it in as many words: a value the invoice has no number
            // for yet is blank, never zero, because a zero is legitimate.
            hours: billedHours.map(PDFText.hours) ?? "",
            rate: billedHours == nil ? "" : PDFText.amount(charge.unitAmount),
            // A correction is a line below zero, and the lines must add up to the
            // total printed beneath them, so its minus is kept.
            amount: PDFText.signed(charges.amount(of: charge), dollarSign: false),
            amountIsAWord: false,
            changes: changes)
    }

    /// The money block, in the design's order.
    ///
    /// THE FIGURES ARE THE CHARGES' OWN PRICING, the arithmetic the invoice's total
    /// and the PDF read, never recomputed here, so this screen and the PDF cannot
    /// come to disagree about what an invoice comes to (L107).
    ///
    /// - Parameter totalCarriesTheWeight: whether Total is the closing figure, which
    ///   it is not where a row beneath it says what is owed.
    private static func moneyRows(_ charges: InvoiceCharges, totalCarriesTheWeight: Bool) -> [MoneyRow] {
        // BLANK, NEVER ZERO, while the invoice has no number for these yet. The
        // design record states it exactly: "A value the invoice has no number for
        // yet. Blank, never zero: a zero total is a legitimate comped invoice (PRD
        // 5.1b) and the two must never look alike."
        //
        // FOUND BY LOOKING AT THE RENDERING (ovation#457). A draft waiting on the
        // time its shoot ended drew `Subtotal 0.00`, `Sales tax 0.00`, `Total 0.00`,
        // which is the same page a comped invoice draws, and is ovation#458's
        // defect class arriving on the screen instead of in the gate.
        let pricing = charges.pricing
        let prices = pricing.prices
        func figure(_ amount: InvoiceAmount) -> String { priceOrNil(amount) ?? "" }
        var rows: [MoneyRow] = []
        // PRD 8, round 6: the credit is its OWN block between the lines and the
        // subtotal, never a line among the charges, and the lines are totalled as
        // `Services` above it so the subtotal still explains itself.
        //
        // WITH NO CREDIT THE TWO ARE ONE NUMBER, so only the subtotal is drawn. A
        // `Services` row above an identical `Subtotal` states one fact twice (L605).
        if pricing.referralCredit > .zero {
            rows.append(MoneyRow(label: "Services",
                                 value: prices.map {
                                     PDFText.signed($0.subtotal + pricing.referralCredit, dollarSign: false)
                                 } ?? "",
                                 isTotal: false))
            rows.append(MoneyRow(label: "Referral credit",
                                 value: prices == nil ? "" : "-" + PDFText.amount(pricing.referralCredit),
                                 isTotal: false))
        }
        rows.append(MoneyRow(label: "Subtotal", value: figure(pricing.subtotal), isTotal: false))
        // PRD 4a: below the subtotal, and the tax is charged on what is left, so
        // `Taxable` follows or the subtotal stops explaining the tax.
        if let discount = charges.discount {
            let share = discount.percentBasisPoints.map { ", \(percent($0))" } ?? ""
            rows.append(MoneyRow(label: "Discount" + share,
                                 value: prices.map { "-" + PDFText.amount($0.discount) } ?? "",
                                 isTotal: false, isDiscount: true))
            rows.append(MoneyRow(label: "Taxable", value: figure(pricing.taxable),
                                 isTotal: false))
        }
        // NEVER RECORDED IS NOT THE SAME AS NOT EXEMPT, which PRD 5.5 states
        // outright, and neither the tax nor the total is drawn until it has been
        // answered. The design record draws exactly this: "a figure taken off a
        // price nobody has established asserts something the screen cannot
        // support."
        //
        // THE DEFECT THIS FIXES (ovation#457, found 2026-09-22). `isTaxed` answers
        // TRUE for a status nobody recorded, deliberately, so a tax return can
        // never under collect on an unknown. The screen read that as a decision
        // and printed "Sales tax, 8.875%" with a real figure and a total beneath
        // it, which is a tax decision the app does not have rendered as the
        // recorded one (L192). The two zeroes on this screen are different things
        // and so are the two taxed states: an exempt client's $0.00 is a MEASURED
        // value, and an unanswered status has no value at all.
        //
        // AND A CLIENTLESS INVOICE IS THE SAME CASE, found in this diff rather than
        // separately (L387). `invoice.tax` charges it, because its own guard reads
        // `client?.taxStatus.isTaxed ?? true`, while the label here read `== true`
        // and so called it exempt: one row asserting an exemption over a charged
        // figure. Nothing recorded a status for a client that does not exist, so
        // neither row is drawn, and `ReviewGate` already refuses the invoice
        // through `InvoiceDocument.refusalToRender`.
        //
        // ONE READING OF THE STATUS decides both the label and whether the row is
        // there, so the word and the figure beside it cannot disagree again (L544).
        // Bound first rather than read as `invoice.client?.member`: that form trips a
        // compiler fault that depends on how files are batched (ovation#497).
        // THE STATUS THE INVOICE IS CHARGED UNDER, which for a sent one is the one it
        // went out with rather than the client's today (ovation#482, PRD 51j1).
        guard let status = charges.taxStatus, status != .neverRecorded else {
            return rows
        }
        // THE DESIGN'S OWN SEPARATOR, a comma rather than the PDF's parenthesis.
        // Both were settled on the surface they are drawn on.
        let rate = status.isTaxed ? charges.taxRate.description : "exempt"
        rows.append(MoneyRow(label: "Sales tax, \(rate)", value: figure(pricing.tax),
                             isTotal: false))
        rows.append(MoneyRow(label: "Total", value: priceOrNil(pricing.total) ?? "",
                             isTotal: totalCarriesTheWeight))
        return rows
    }

    /// An amount as the screen writes it, or nil where it has no price yet, which
    /// the screen draws blank (the design record's "Blank, never zero"). Below zero
    /// it keeps its minus, as the list and the page write it (ovation#983).
    private static func priceOrNil(_ amount: InvoiceAmount) -> String? {
        switch amount {
        case .priced(let amount): return PDFText.signed(amount, dollarSign: false)
        case .notPricedYet: return nil
        }
    }

    /// Whether some of a priced amount is still owed. An amount with no price is
    /// owed something nobody knows yet, which is not nothing.
    private static func isOwed(_ amount: InvoiceAmount) -> Bool {
        switch amount {
        case .priced(let amount): return amount > .zero
        case .notPricedYet: return true
        }
    }

    /// Whether an invoice with no correction waiting draws Outstanding beneath its
    /// Total.
    ///
    /// WHERE OUTSTANDING IS DRAWN IT CARRIES THE WEIGHT, and Total drops to an
    /// ordinary line (PRD 14m). Only then: on almost every invoice the Total IS
    /// what is owed and stays heavy (ovation#510).
    ///
    /// HELD MONEY DRAWS ITS OWN Outstanding where no payment stands beside it,
    /// at 0.00 too, which is the design record's own treatment: it states what
    /// the held money left owed rather than leaving a subtraction (14k).
    private static func outstandingIsDrawn(on invoice: Invoice) -> Bool {
        let standing = invoice.allocations.filter { $0.releasedOn == nil && $0.payment != nil }
        let payments = standing.filter { !$0.isHeldMoney }
        let heldIsOn = standing.contains(where: \.isHeldMoney)
        return payments.isEmpty ? heldIsOn : isOwed(invoice.amountDue) || isAnUnsentDraft(invoice)
    }

    private static func isAnUnsentDraft(_ invoice: Invoice) -> Bool {
        invoice.sentStatus == .notSent && invoice.closure == nil
    }

    private static func heldWhileNothingIsOwed(on invoice: Invoice) -> String? {
        guard PaymentAllocator.holdsEveryDeposit(on: invoice),
              let client = invoice.client, client.moneyHeld > .zero else { return nil }
        return "\(PDFText.money(client.moneyHeld)) is held for \(client.name). Nothing is owed on this draft yet."
    }

    private static func paymentStarts(on invoice: Invoice, foot: FootAction, today: BusinessDate) -> PaymentStart? {
        let heading: String
        switch foot {
        case .recordPayment:
            heading = "Record a payment on invoice \(invoice.number.map(String.init) ?? "")"
        case .review where PaymentAllocator.takesADeposit(invoice):
            heading = "Record a payment on this draft"
        case .review, .paidInFull, .none, .correction, .markUnsent:
            return nil
        }
        let owed = invoice.amountDue
        return PaymentStart(amount: isOwed(owed) ? priceOrNil(owed) ?? "" : "", received: today,
                            method: .zelle, heading: heading)
    }
    /// Beneath a waiting correction's Total: the money already on the invoice, one
    /// line for each payment, and what the client would owe once the correction is
    /// sent (ovation#951, PRD 11c).
    ///
    /// NOT Outstanding UNTIL IT HAS GONE OUT, since Outstanding is what an invoice
    /// is owed now and nothing here is owed until then. Once Gmail accepted it the
    /// client was told this figure, so it is Outstanding (ovation#1018, PRD 11o).
    private static func paidAndOwedOnceSent(_ correction: InvoiceCorrection,
                                            on invoice: Invoice) -> [MoneyRow] {
        var rows: [MoneyRow] = []
        let held = heldMoneyOn(invoice)
        if held > .zero { rows.append(heldAppliedRow(held, on: invoice)) }
        rows += standingPayments(on: invoice).compactMap(paymentLine)
        var wentOut = false
        if case .sent = correction.sentStatus { wentOut = true }
        rows.append(MoneyRow(label: wentOut ? "Outstanding" : "Owed once sent",
                             value: priceOrNil(correction.owed(onceAppliedTo: invoice)) ?? "", isTotal: true))
        return rows
    }

    /// The foot's action, from the invoice's state.
    private static func footAction(for invoice: Invoice) -> FootAction {
        if invoice.closure != nil { return .none }
        guard case .sent = invoice.sentStatus else { return .review }
        // A COMPED INVOICE WAS NOT PAID. One totalling nothing (PRD 5.1b) with no
        // payment against it owes nothing, and saying Paid in full would claim a
        // payment that never arrived (L11), so the foot says nothing. Both are read
        // from `isPaidInFull`, the one predicate the page and the sheet read (L16).
        if invoice.isPaidInFull { return .paidInFull }
        return isOwed(invoice.amountDue) ? .recordPayment : .none
    }

    /// The payments under the Total (PRD 51n, 14k, 14m), oldest first.
    ///
    /// STILL OWED: one line per payment and Outstanding beneath them carrying the
    /// weight, which takes it from the Total (14m). A check that has not cleared
    /// says "Check, not cleared" and carries Mark cleared (round 5); any other
    /// payment says when it arrived and how.
    private static func paymentRows(_ invoice: Invoice) -> [MoneyRow] {
        let standing = standingPayments(on: invoice)
        guard !standing.isEmpty else { return [] }

        if !isOwed(invoice.amountDue), !isAnUnsentDraft(invoice) {
            return standing.compactMap { allocation in
                guard let payment = allocation.payment, payment.isWaitingToClear else { return nil }
                return MoneyRow(label: checkNotCleared, value: "", isTotal: false,
                                clears: payment.persistentModelID, isQuiet: true,
                                key: paymentKey(payment))
            }
        }
        var rows = standing.compactMap(paymentLine)
        rows.append(MoneyRow(label: "Outstanding", value: priceOrNil(invoice.amountDue) ?? "",
                             isTotal: true))
        return rows
    }

    private static let checkNotCleared = "Check, not cleared"

    private static func paymentKey(_ payment: Payment) -> String { "payment-\(payment.id.uuidString)" }

    /// The payments standing against an invoice, oldest first.
    ///
    /// HELD MONEY IS NOT A PAYMENT LINE. It has its own line, carrying Remove
    /// (PRD 14i), and drawn among these it would be the same money stated twice.
    private static func standingPayments(on invoice: Invoice) -> [PaymentAllocation] {
        invoice.allocations
            .filter { $0.releasedOn == nil && $0.payment != nil && !$0.isHeldMoney }
            .sorted { ($0.payment?.receivedOn.dayKey ?? "", $0.allocatedOn.dayKey)
                    < ($1.payment?.receivedOn.dayKey ?? "", $1.allocatedOn.dayKey) }
    }

    /// One payment's line with its figure: when it arrived and how, or that its
    /// check has not cleared, with Mark cleared.
    private static func paymentLine(_ allocation: PaymentAllocation) -> MoneyRow? {
        guard let payment = allocation.payment else { return nil }
        let figure = "-" + PDFText.amount(allocation.amount)
        if payment.isWaitingToClear {
            return MoneyRow(label: checkNotCleared, value: figure, isTotal: false,
                            clears: payment.persistentModelID, key: paymentKey(payment))
        }
        // A DAY IT CANNOT READ IS LEFT OUT, never drawn as a gap: "Paid by
        // Zelle" claims only what is known (L11).
        let method = payment.method.inASentence
        let label = BusinessCalendar.dayAndMonth(payment.receivedOn)
            .map { "Paid \($0) by \(method)" } ?? "Paid by \(method)"
        return MoneyRow(label: label, value: figure, isTotal: false, key: paymentKey(payment))
    }

    /// The client's held money standing on an invoice.
    private static func heldMoneyOn(_ invoice: Invoice) -> Money {
        Money.sum(of: invoice.allocations
            .filter { $0.releasedOn == nil && $0.isHeldMoney }.map(\.amount))
    }

    /// The applied held money's line, carrying Remove.
    private static func heldAppliedRow(_ on: Money, on invoice: Invoice) -> MoneyRow {
        MoneyRow(label: "Held money applied", value: "-" + PDFText.amount(on),
                 isTotal: false, key: "held-applied",
                 takesOffHeld: invoice.persistentModelID)
    }

    /// The client's held money on this invoice, under the Total (PRD 14h to 14k),
    /// in the design record's order: the applied line carrying Remove, then
    /// Outstanding where no payment line will draw it, then what stays held; or,
    /// where nothing is applied, the offer and why.
    ///
    /// A PAID INVOICE GETS NO OFFER, and a client holding nothing gets nothing
    /// here at all (14h). Refusing only the arithmetic left the design record
    /// reading Paid in full beside a control asking whether to put more money on
    /// it, which is the same money counted twice.
    ///
    /// WHICH INVOICES ARE OPEN is the allocator's own reading,
    /// `InvoiceStanding.invoicesOpenForHeldMoney`, so the sentence saying how many
    /// are open and the pass that declined to choose between them cannot disagree
    /// (L16).
    private static func heldRows(_ invoice: Invoice, today: BusinessDate) -> [MoneyRow] {
        guard let client = invoice.client else { return [] }
        let held = client.moneyHeld
        let on = heldMoneyOn(invoice)
        let payments = standingPayments(on: invoice)

        if on > .zero {
            var rows = [heldAppliedRow(on, on: invoice)]
            // Where a payment stands too, its block draws the one Outstanding, so
            // the figure is stated once (the design record's own rule).
            if payments.isEmpty {
                rows.append(MoneyRow(label: "Outstanding",
                                     value: priceOrNil(invoice.amountDue) ?? "",
                                     isTotal: true))
            }
            // WHAT IS LEFT IS SAID, never left as a subtraction (14k, 5.14e).
            if held > .zero {
                rows.append(MoneyRow(label: "$\(PDFText.amount(held)) stays held on the client.",
                                     value: "", isTotal: false, isSentence: true))
            }
            return rows
        }

        guard held > .zero else { return [] }
        let open = InvoiceStanding.invoicesOpenForHeldMoney(of: client, on: today)
        guard open.contains(where: { $0.id == invoice.id }) else { return [] }
        let manyOpen = open.count > 1
        var rows = [MoneyRow(label: "\(client.name) is holding", value: "$" + PDFText.amount(held),
                             isTotal: false, key: "held-offer",
                             offersHeld: HeldOffer(word: manyOpen ? "Use it here" : "Use it",
                                                   invoice: invoice.persistentModelID))]
        // Round C3: nothing was applied anywhere, and the invoice says why, or it
        // reads as the money having gone missing. With one open invoice the money
        // is off because Dan took it off, which he knows.
        if manyOpen {
            let which = open.count == 2 ? "either" : "any of them"
            rows.append(MoneyRow(
                label: "\(open.count) invoices are open for this client, so it was not put on \(which).",
                value: "", isTotal: false, isSentence: true))
        }
        return rows
    }

    /// What a value typed into the discount's field asks for. ovation#495.
    ///
    /// AN UNREADABLE VALUE IS A ZERO OF THE UNIT IN FORCE, which is how
    /// `docs/design/invoice.html` handles it: its field reads `isFinite(n) ? n :
    /// 0` and keeps `DISCOUNT.kind`. Dan decided on 2026-09-23 that the app
    /// follows the record here, which retired an earlier version that left the
    /// discount alone.
    ///
    /// WHAT IS READABLE IS `Hundredths`'s answer, the one parser every typed
    /// figure goes through (L370), each unit stripping only its own sign so a
    /// figure typed into one cannot be read as the other's (L118).
    ///
    /// READABLE BUT REFUSED IS NIL, and the discount is left where it is. A share
    /// outside nothing to everything and a negative amount are what `Discount`'s
    /// own initialisers refuse, and the decision is about a value that cannot be
    /// read, not about one that can.
    static func discountAsked(typed: String, isPercent: Bool) -> Discount? {
        let read = Hundredths.read(typed, stripping: isPercent ? "%" : "$") ?? 0
        return isPercent
            ? Discount(percentBasisPoints: read)
            : Discount(dollars: Money(cents: read))
    }

    /// What committing a typed discount saves, and what the field then shows.
    /// ovation#495.
    ///
    /// THE FIELD SHOWS WHAT WAS SAVED, as the design record's redraw does. The
    /// store's own reseed fires only when the discount CHANGES, so an unreadable
    /// value typed over a discount already at zero would otherwise stay in the
    /// field while the invoice carried the zero, and the field would say
    /// something the invoice does not. Nil where the discount refuses the value
    /// and nothing is saved.
    struct DiscountCommit: Equatable {
        let discount: Discount
        let fieldShows: String
    }

    static func discountCommitted(typed: String, isPercent: Bool) -> DiscountCommit? {
        guard let discount = discountAsked(typed: typed, isPercent: isPercent),
              let shown = discountEdit(discount) else { return nil }
        return DiscountCommit(discount: discount, fieldShows: shown.typed)
    }

    /// The discount as the field shows it.
    ///
    /// THE SHARE, NOT THE FIGURE IT COMES TO, because the share is what Dan
    /// typed and what he would change (PRD 5.4a). It goes out through the same
    /// `Hundredths` that reads it back, so editing a discount cannot change it
    /// by looking at it (L317).
    static func discountEdit(_ discount: Discount?) -> DiscountEdit? {
        guard let discount else { return nil }
        if let points = discount.percentBasisPoints {
            return DiscountEdit(isPercent: true, typed: Hundredths.text(points))
        }
        guard let dollars = discount.dollarsOff else { return nil }
        return DiscountEdit(isPercent: false, typed: PDFText.amount(dollars))
    }

    /// The tax status question, asked only while it is outstanding.
    ///
    /// AND ONLY WHERE THERE IS SOMEBODY TO ANSWER ABOUT. A clientless invoice has
    /// no recorded status either, but the answer is a fact about a client, so a
    /// question with nowhere to put its answer is not asked (L109).
    private static func taxQuestion(for invoice: Invoice) -> TaxQuestion? {
        guard let client = invoice.client, client.taxStatus == .neverRecorded else { return nil }
        return TaxQuestion(says: "Tax status never recorded for this client.",
                           answers: TaxStatus.answers,
                           about: client.persistentModelID)
    }

    /// "20m", "1h", "1h 32m": the design record's own `elapsedText`. A zero hour
    /// and a zero minute are each left out rather than written, because "0h 20m"
    /// and "1h 0m" are both a quantity of nothing drawn.
    private static func elapsed(_ minutes: Int) -> String {
        let hours = minutes / 60, rest = minutes % 60
        guard hours > 0 else { return "\(rest)m" }
        return rest > 0 ? "\(hours)h \(rest)m" : "\(hours)h"
    }

    /// A percentage as the design writes it, from basis points.
    private static func percent(_ basisPoints: Int64) -> String {
        let whole = basisPoints / 100
        let fraction = abs(basisPoints % 100)
        guard fraction != 0 else { return "\(whole)%" }
        var digits = String(format: "%02d", fraction)
        while digits.hasSuffix("0") { digits.removeLast() }
        return "\(whole).\(digits)%"
    }
}
