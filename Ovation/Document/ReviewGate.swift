import Foundation

/// Whether Review can be pressed, and the one sentence it says when it cannot
/// (ovation#318 B4, PRD 51b and 52g).
///
/// THE SHEET NEVER OPENS OVER AN INVOICE THAT CANNOT GO OUT. Review is the moment
/// right before sending, so opening it over a refused invoice would offer an
/// approval that cannot be given, and a greyed control with no reason beside it is
/// a dead control (L109).
///
/// ONE SENTENCE, AND THE ORDER IS THE DECISION. A half filled draft carries several
/// refusals at once and a control can say one, so which one is written down here
/// rather than left to whichever the set happens to yield first (L170, L343).
///
/// THE WORDS ARE THE ONES THE INVOICE SCREEN ALREADY USES,
/// `docs/design/rules/waiting.js`, so one condition cannot be worded two ways on
/// two surfaces (L118).
enum ReviewGate {

    nonisolated static func refusal(toSendAgain invoice: Invoice, foundInGmailAt found: Date?) -> String? {
        found.map { FoundNotRecorded.band(number: invoice.number, foundAt: $0) }
    }

    /// Why this invoice cannot be reviewed, or nil when it can.
    ///
    /// IT TAKES THE FOOTER, AND THERE IS NO OVERLOAD THAT DOES NOT (ovation#319).
    /// Two of the reasons come from Settings rather than from the invoice, so a
    /// caller able to ask the invoice-only question would be able to wave through
    /// an invoice whose page cannot say how to pay it. One function taking both
    /// means a caller cannot ask the narrower question by accident (L16, L667).
    ///
    /// NOT BOUND TO THE MAIN ACTOR (ovation#42). The send asks it again AT THE PRESS,
    /// from the actor that owns the send's context, rather than trusting what the sheet
    /// was told when it opened (L567). It reads the invoice, the footer and the launch
    /// day, and nothing that belongs to a screen.
    ///
    /// IT TAKES THE LAUNCH DAY TOO, with no default, for the footer's reason: work
    /// dated before it is billed in QuickBooks, so a caller able to leave it out could
    /// bill a client twice (ovation#914). It covers every unsent invoice, however it
    /// was made, and nothing already sent.
    nonisolated static func refusal(for invoice: Invoice, footer: InvoiceFooter,
                                    launch: LaunchCutoff) -> String? {
        let refusals = invoice.refusals.union(footer.refusals).union(launch.refusals(for: invoice))
        // ASKED IN A WRITTEN ORDER, not over a Set, whose order is not a fact about
        // anything (L343). The two footer reasons come FIRST because they are not
        // about this invoice at all: they stop every invoice in the app, they are
        // fixed once in Settings, and saying "waiting on this client's tax status"
        // to somebody whose real problem is that no invoice can go out would send
        // them to the wrong screen (L111). Below them, the tax status comes before
        // an oversized discount because answering it is a fact about the client
        // that outlives this invoice, while a discount is a number on this one.
        //
        // A NEGATIVE TOTAL COMES LAST, and that is what lets its sentence name the
        // credit (ovation#136). An oversized dollar discount drives the total below
        // zero too, so in that case both refusals are present at once; saying the
        // discount first names the number actually typed wrong, and leaves the
        // negative total sentence to be reached only when the discount is not the
        // cause, which is when the referral credit exceeds the charges.
        for refusal in order where refusals.contains(refusal) {
            return sentence(for: refusal)
        }
        // AND THEN WHATEVER WOULD STOP A PAGE BEING DRAWN AT ALL (ovation#446).
        // `InvoiceDocument` refuses an invoice with no due date, no invoice date,
        // no client, a date that cannot be read or a due date before the invoice
        // date, and says in its own header that the refusal belongs here. It did
        // not: Review opened over every one of them and the sheet then had nothing
        // to show.
        //
        // IT IS ASKED RATHER THAN COPIED, so there is one list of what a page needs
        // and it is the one the page is actually drawn from (L370).
        //
        // LAST IN THE ORDER, ON PURPOSE. Everything above is a state Dan reaches in
        // the ordinary course of filling in a draft, and these mean something is
        // wrong with the record itself. Saying "waiting on a due date" over a draft
        // whose real state is that it has no end time yet is the shape Dan argued
        // against when the order was settled: "what happens if I set the tax status
        // before the hours? That line just disappears and nothing takes its place."
        if let cannotBeDrawn = InvoiceDocument.refusalToRender(invoice, footer: footer) {
            return sentence(forCannotBeDrawn: cannotBeDrawn)
        }
        return nil
    }

    /// THE SHORT FORM, drawn where the figure would be, for the refusals that have
    /// one (ovation#457, round 3).
    ///
    /// BOTH FORMS LIVE TOGETHER, which is `docs/design/rules/waiting.js`'s own
    /// arrangement and its stated reason: the reason and the two sentences that
    /// carry it come from one place "so the screen cannot say one thing where the
    /// figure is drawn and a different thing under the main action" (L113, L118).
    /// `sentence(for:)` above is that file's `tip`; this is its `says`.
    ///
    /// A SHORT FORM ONLY WHERE A SHOOT'S FIGURE IS WHAT IS MISSING, because the
    /// short form stands in that figure's place: the shoot's times not given, in
    /// part or whole, and times that come to longer than a shoot. `waiting.js`
    /// gives a `says` to exactly those. Every other refusal is nil here, WAITING
    /// OR NOT, and the foot's sentence is where it is said:
    ///
    ///   - the tax status never recorded, which waits on a fact about the client,
    ///     and to which `waiting.js` gives a `tip` and a null `says`;
    ///   - the kind not chosen and the date of the work not given, which wait on
    ///     a draft made from scratch, where no shoot stands behind the invoice
    ///     and so no figure's place exists to say them in. The screen's head
    ///     says them itself, as the words that set them;
    ///   - the discount, the total and the empty invoice, which are about money
    ///     already typed or not yet charged;
    ///   - the footer's lines and the launch day's, which are settings and stop
    ///     more than this invoice.
    ///
    /// A caller with nil draws the figure it has.
    static func says(for refusal: InvoiceRefusal) -> String? {
        switch refusal {
        case .shootTimesNotGiven: return "Needs hours"
        case .shootEndTimeNotGiven: return "Needs the end time"
        case .shootStartTimeNotGiven: return "Needs the start time"
        case .durationLongerThanAShoot: return "Longer than a shoot"
        case .taxStatusNeverRecorded, .discountExceedsSubtotal, .totalBelowZero,
             .paymentInstructionsNotSet, .contactDetailsNotSet, .nothingIsBeingCharged,
             .kindNotChosen, .workDateNotGiven, .workBeforeLaunchDay,
             .launchDayNotConfirmed, .launchDayUnreadable:
            return nil
        }
    }

    /// The one sentence for each way the page itself can be refused. Total over
    /// that vocabulary too, so a precondition added to the renderer cannot take a
    /// default here and read as a deliberate silence (L113).
    static func sentence(forCannotBeDrawn refusal: InvoiceDocument.Refusal) -> String {
        switch refusal {
        // NOT REACHABLE FROM HERE, and that is structural rather than hopeful:
        // `refusalToRender` carries its own stand in past the number, because
        // Review is what issues it. Worded anyway, because a vocabulary a lookup
        // reads must be total whatever the caller happens to do today.
        case .noNumber:
            return "This invoice has no number yet."
        // PRD 7: the invoice is dated its booking's shoot date. So the thing that
        // is missing is the shoot's date, and naming the field rather than the
        // shoot would send Dan looking for a date field that is not what he has to
        // fill in (L399).
        case .noInvoiceDate:
            return "Waiting on the shoot's date, which is this invoice's date."
        case .noDueDate:
            return "Waiting on the date this invoice is due."
        case .noClient:
            return "This invoice has no client, so there is nobody to send it to."
        // THE SAME SENTENCE AS THE INVOICE'S OWN, never a second wording of one
        // condition (L118). Both vocabularies carry this member and either can
        // reach it, so they say the same thing.
        case .discountExceedsSubtotal:
            return sentence(for: .discountExceedsSubtotal)
        case .unreadableDate:
            return "One of this invoice's dates cannot be read, so no page can be made from it."
        case .dueBeforeInvoiceDate:
            return "The due date is before the invoice date."
        // NOT REACHED THROUGH `refusal(for:)`, where the shoot's own missing time is
        // said first, by name. Worded for the reason `.noNumber` is.
        case .notPricedYet:
            return "Waiting on a shoot's times, so this invoice has no price yet."
        }
    }

    /// Every refusal, in the order a control says them.
    ///
    /// DERIVED FROM THE VOCABULARY, never a second list: a refusal added to
    /// `InvoiceRefusal` and not placed here is caught by the suite rather than
    /// silently ranked last (L41, L96).
    ///
    /// THE DURATION COMES BEFORE THE TAX STATUS, which is the design's own order
    /// rather than a fresh judgement: `waiting.js` asks the times, then the duration
    /// they produce, then the tax status. Dan's argument for a fixed order, given
    /// while it was settled: "what happens if I set the tax status before the hours?
    /// That line just disappears and nothing takes its place."
    ///
    /// THE LAUNCH DAY'S TWO SETTINGS SIT WITH THE FOOTER'S, for the footer's reason:
    /// they stop every draft at once and are fixed in Settings. Then the date of the
    /// work and whether it falls before launch day, because those decide whether the
    /// invoice is Ovation's to send at all, and only then what it is for (ovation#914).
    static let order: [InvoiceRefusal] = [
        .paymentInstructionsNotSet, .contactDetailsNotSet,
        .launchDayNotConfirmed, .launchDayUnreadable,
        .workDateNotGiven, .workBeforeLaunchDay, .kindNotChosen,
        .shootTimesNotGiven, .shootEndTimeNotGiven, .shootStartTimeNotGiven,
        .durationLongerThanAShoot,
        .taxStatusNeverRecorded, .nothingIsBeingCharged,
        .discountExceedsSubtotal, .totalBelowZero,
    ]

    /// The one sentence for each refusal. Total over the vocabulary, so a new member
    /// cannot take a default and read as a deliberate silence (L113).
    static func sentence(for refusal: InvoiceRefusal) -> String {
        switch refusal {
        case .taxStatusNeverRecorded:
            return "Waiting on this client's tax status."
        case .discountExceedsSubtotal:
            return "The discount is larger than everything on this invoice."
        // ovation#458. NAMES WHAT IS ABSENT rather than the figure it produces. A
        // sentence about the total being zero would be wrong about the comped
        // invoice PRD 5.1b protects, and would send Dan to look at a number when
        // what is missing is a line.
        case .nothingIsBeingCharged:
            return "There is nothing on this invoice to charge for."
        // NAMES THE SCREEN TO GO TO, because neither is anything to do with the
        // invoice in front of him and nothing on this one can fix it (L111, L399).
        case .paymentInstructionsNotSet:
            return "Settings has no payment instructions, so no invoice can be sent."
        case .contactDetailsNotSet:
            return "Settings has no contact details, so no invoice can be sent."
        // NAMES WHERE TO LOOK, in the order the causes can happen (ovation#501). An
        // oversized DISCOUNT is said first and by its own name, so by here it is not
        // the cause. The credit is capped at what the invoice charges (ovation#457),
        // so the route the app itself offers is a line typed as a negative amount;
        // the credit can still do it only in a record written from outside, which is
        // why it is named second rather than dropped. A sentence naming a cause that
        // cannot be the cause sends somebody to change a number that changes
        // nothing (L111).
        case .totalBelowZero:
            return "This invoice comes to less than nothing. Look for a line entered as a negative amount, or a credit larger than the charges."
        // THE DESIGN'S OWN SENTENCES, `waiting.js`, word for word, and each names
        // the thing that is actually missing rather than its class (PRD 51b).
        // `scripts/check-waiting-sentences-agree.sh` is what holds them to it.
        case .shootTimesNotGiven:
            return "Waiting on the shoot's start and end times."
        case .shootEndTimeNotGiven:
            return "Waiting on the time the shoot ended."
        case .shootStartTimeNotGiven:
            return "Waiting on the time the shoot started."
        // THE DESIGN'S OWN SENTENCE, `waiting.js`, word for word, and the number in
        // it comes from the rule rather than from a second copy typed here (L370).
        // PRD 51c: it says the times cannot be right rather than asking for times
        // that have already been given.
        case .durationLongerThanAShoot:
            return "That is more than \(ShootDuration.cap.hundredths / 100) hours, "
                + "so it prices nothing. Check the times."
        // ovation#914. THE KINDS ARE READ FROM THE VOCABULARY, never typed here, so a
        // kind added later is offered in this sentence without anyone remembering to.
        case .kindNotChosen:
            return "Waiting on what this invoice is for: \(choosableKinds)."
        case .workDateNotGiven:
            return "Waiting on the date of the work, which is this invoice's date."
        case .workBeforeLaunchDay:
            return "Work dated before Ovation's launch day is billed in QuickBooks, "
                + "so this invoice cannot be sent from here."
        // NAMES THE SCREEN TO GO TO, in the words `LaunchCutoff.whyDraftingWaits`
        // uses for the same setting (L111, L399).
        case .launchDayNotConfirmed:
            return "Confirm Ovation's launch day in Settings, under Bookings, first. "
                + "Work before that day is billed in QuickBooks, and sending it from "
                + "here would bill the client twice."
        case .launchDayUnreadable:
            return "The launch day saved in Settings could not be read, so Ovation "
                + "cannot tell whether QuickBooks bills this work. Confirm it again in "
                + "Settings, under Bookings."
        }
    }

    /// "photography, print sale, licensing or other": every kind Dan can pick.
    private static var choosableKinds: String {
        let names = InvoiceKind.offered.map { $0.exportLabel.lowercased() }
        guard let last = names.last else { return "" }
        let rest = names.dropLast()
        return rest.isEmpty ? last : rest.joined(separator: ", ") + " or " + last
    }
}
