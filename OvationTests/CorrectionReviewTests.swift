import BackstageGoogle
import Foundation
import SwiftData
import Testing

/// ovation#952. A correction from the invoice screen: Review and its refusal, the
/// sheet and its message, the screen while a send is unsettled, Dan's two answers,
/// and the launch that finishes an apply.
@MainActor
struct CorrectionReviewTests {

    private typealias FakeGmail = InvoiceSenderTests.FakeGmail

    private static func settingsFile() throws -> URL {
        let folder = URL.temporaryDirectory
            .appending(path: "ovation-correction-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appending(path: "sending.json")
        try Data(#"{"fromName":"Dan Wright","fromEmail":"dan@studio.example","destination":"clients"}"#.utf8)
            .write(to: url)
        return url
    }

    private static func reviewer(_ world: CorrectionWorld, gmail: FakeGmail = .init(),
                                 at moment: Date = CorrectionWorld.now) throws -> InvoiceReviewer {
        InvoiceReviewer(container: world.container, footer: { .fixed }, launch: { .beforeAnyFixture },
                        settingsFile: try settingsFile(),
                        makeSender: { _ in .success(SendingRoute(sender: gmail, ready: { nil })) },
                        documentsRoot: InvoiceSenderTests.sharedDocuments.root,
                        clock: { moment })
    }

    /// The screen as the app reads it, through a context of its own.
    private static func screen(_ invoice: Invoice, in world: CorrectionWorld) throws -> InvoiceScreenPresenter {
        InvoiceScreenPresenter(invoice: try world.reread(invoice), footer: .fixed, launch: .beforeAnyFixture,
                               today: CorrectionWorld.today, documentsRoot: nil)
    }

    /// A correction whose send Gmail never answered, sent through the reviewer.
    private static func unsettled(paying dollars: Int64) async throws -> (CorrectionWorld, Invoice, InvoiceReviewer) {
        let world = try CorrectionWorld()
        let invoice = try world.sentInvoice()
        try await world.pay(Money(dollars: dollars), onto: invoice)
        try await world.correctByRemovingTheRehearsal(invoice)
        let gmail = FakeGmail()
        gmail.answer = .neverAnswers(URLError(.timedOut))
        let reviewer = try reviewer(world, gmail: gmail)
        let review = try await reviewer.openCorrection(invoice.persistentModelID).get()
        await review.send()
        guard case .couldNotTell = review.state else {
            Issue.record("expected could not tell, got \(review.state)")
            throw CancellationError()
        }
        return (world, invoice, reviewer)
    }

    // MARK: Review

    @Test("Review opens the corrected page under the corrected subject, with a message saying what changed")
    func reviewOpensTheCorrectedPage() async throws {
        let world = try CorrectionWorld()
        let invoice = try world.sentInvoice()
        try await world.pay(Money(dollars: 700), onto: invoice)
        try await world.correctByRemovingTheRehearsal(invoice)

        let review = try await Self.reviewer(world).openCorrection(invoice.persistentModelID).get()

        #expect(review.subject == "Corrected invoice 1042, Side by Side concert")
        #expect(review.presenter.subtitle == "Corrected invoice 1042, Cedar Hill Youth Orchestra")
        #expect(review.number == 1_042)
        #expect(review.goingTo == ["booker@client.example"])
        #expect(review.message == """
            Hello,

            A corrected invoice for Side by Side concert is attached. It replaces the one sent on \
            May 20, 2026. It now comes to $609.70 and was paid May 25, 2026. The $90.30 paid beyond \
            that is being held for you.

            Thank you,
            Dan
            """)
        let page = try review.presenter.rendered()
        #expect(page.figures.total == CorrectionWorld.totalWithoutTheRehearsal)
        #expect(page.figures.paid == CorrectionWorld.totalWithoutTheRehearsal)
        #expect(try world.reread(invoice).charges.shoots.count == 2, "opening the review changed the invoice")
    }

    @Test("the message says what is still owed where the money on the invoice does not cover the correction")
    func theMessageSaysWhatIsOwed() {
        let partly = InvoiceMail.correctionMessage(
            replacing: "May 20, 2026", total: "$609.70", amountDue: "$409.70", dueLine: "by June 3, 2026",
            paidInFull: false, alreadyPaid: true, held: nil, shoots: ["Side by Side concert"], signedBy: nil)
        #expect(partly == "Hello,\n\nA corrected invoice for Side by Side concert is attached. It replaces the "
            + "one sent on May 20, 2026. It now comes to $609.70, and $409.70 is still outstanding, due by "
            + "June 3, 2026.\n\nThank you")

        let unpaid = InvoiceMail.correctionMessage(
            replacing: nil, total: "$609.70", amountDue: "$609.70", dueLine: "by June 3, 2026",
            paidInFull: false, alreadyPaid: false, held: nil, shoots: [], signedBy: "Dan Wright")
        #expect(unpaid == "Hello,\n\nA corrected invoice is attached. It replaces the one you have. "
            + "It now comes to $609.70 and is due by June 3, 2026.\n\nThank you,\nDan")
    }

    @Test("a correction that cannot be sent is refused at Review, in the rule's own sentence, with no sheet")
    func reviewRefusesWhatCannotBeSent() async throws {
        let world = try CorrectionWorld()
        let invoice = try world.sentInvoice()
        try await world.correctByRemovingTheRehearsal(invoice)
        let nextYear = try #require(Calendar(identifier: .gregorian).date(byAdding: .year, value: 1,
                                                                         to: CorrectionWorld.now))

        let opened = try await Self.reviewer(world, at: nextYear).openCorrection(invoice.persistentModelID)

        #expect(opened.refusal == .correctionCannotGo(CorrectionRefusal.changesAnEarlierTaxYear(year: 2026).sentence))
    }

    @Test("Send from the sheet applies the correction, and the sheet says the corrected invoice went")
    func sendingFromTheSheetApplies() async throws {
        let world = try CorrectionWorld()
        let invoice = try world.sentInvoice()
        try await world.pay(Money(dollars: 200), onto: invoice)
        try await world.correctByRemovingTheRehearsal(invoice)
        let gmail = FakeGmail()
        let review = try await Self.reviewer(world, gmail: gmail).openCorrection(invoice.persistentModelID).get()

        await review.send()

        #expect(review.state == .sent(at: CorrectionWorld.now, to: ["booker@client.example"]))
        #expect(review.sentHeading == "Corrected invoice sent")
        #expect(review.sentLine(time: "3:04 PM", to: ["booker@client.example"])
                == "Corrected invoice 1042 sent at 3:04 PM to booker@client.example.")
        #expect(gmail.sent.first?.subject == "Corrected invoice 1042, Side by Side concert")
        #expect(gmail.sent.first?.attachments.first?.data == (try review.presenter.rendered().bytes))

        // The screen is the invoice's own again, carrying the correction.
        let screen = try Self.screen(invoice, in: world)
        #expect(screen.correction == nil)
        #expect(screen.footAction == .recordPayment)
        #expect(screen.money.last?.label == "Outstanding")
        #expect(screen.money.last?.value == "409.70")
        #expect(screen.money.first { $0.label == "Total" }?.value == "609.70")

        // The page a reminder would now attach says it was corrected, that day.
        let page = try InvoiceDocument(invoice: try world.reread(invoice), footer: .fixed)
        #expect(page.correctedLine == "Corrected May 28, 2026")
    }

    @Test("a correction's unsettled send is never offered Mark unsent, which would unsend the invoice")
    func noMarkUnsentForACorrection() async throws {
        let world = try CorrectionWorld()
        let invoice = try world.sentInvoice()
        try await world.correctByRemovingTheRehearsal(invoice)
        let gmail = FakeGmail()
        gmail.answer = .neverAnswers(URLError(.timedOut))
        let review = try await Self.reviewer(world, gmail: gmail).openCorrection(invoice.persistentModelID).get()

        await review.send()

        guard case .couldNotTell = review.state else {
            Issue.record("expected could not tell, got \(review.state)")
            return
        }
        #expect(!review.offersMarkUnsent)
        #expect(try world.reread(invoice).sentStatus == .sent(route: .ovationSentIt, at: CorrectionWorld.firstSentAt))
    }

    // MARK: a correction under the referral credit, ovation#1019

    /// 1042 with three referral hours spent on it as a $750 credit, corrected to
    /// take the rehearsal off: the $560 left holds 2.24 hours, so 0.76 go back.
    private static func creditedAndCorrected() async throws -> (CorrectionWorld, Invoice) {
        let world = try CorrectionWorld()
        let invoice = try await world.sentInvoice(spendingReferralHours: Hours(whole: 3))
        try await world.correctByRemovingTheRehearsal(invoice)
        return (world, invoice)
    }

    private static let hoursBackSentence = "The referral credit on it is now 2.24 hours, and the other "
        + "0.76 hours are back in your referral balance."

    @Test("Review of a correction under the referral credit shows the trimmed credit and the hours going back")
    func reviewShowsTheTrimmedCreditAndTheHoursBack() async throws {
        let (world, invoice) = try await Self.creditedAndCorrected()

        let review = try await Self.reviewer(world).openCorrection(invoice.persistentModelID).get()

        #expect(review.message.contains(Self.hoursBackSentence), "\(review.message)")
        let page = try review.presenter.rendered()
        #expect(page.figures.total == .zero)
        #expect(try world.reread(invoice).referralCredit?.hours == Hours(whole: 3), "opening the review changed the credit")
        #expect(try world.referralBalance() == .zero)
    }

    @Test("the message says the referral hours going back, and where none of the credit stays, says so")
    func theMessageSaysTheHoursGoingBack() {
        let trimmed = InvoiceMail.correctionMessage(
            replacing: nil, total: "$0.00", amountDue: "$0.00", dueLine: "by June 3, 2026",
            paidInFull: false, alreadyPaid: false, held: nil, creditBack: (now: "2.24", back: "0.76"),
            shoots: [], signedBy: nil)
        #expect(trimmed.contains(Self.hoursBackSentence))

        let gone = InvoiceMail.correctionMessage(
            replacing: nil, total: "$0.00", amountDue: "$0.00", dueLine: "by June 3, 2026",
            paidInFull: false, alreadyPaid: false, held: nil, creditBack: (now: nil, back: "3.0"),
            shoots: [], signedBy: nil)
        #expect(gone == "Hello,\n\nA corrected invoice is attached. It replaces the one you have. It now comes "
            + "to $0.00 and is due by June 3, 2026. The referral credit no longer applies to it, and its 3.0 "
            + "hours are back in your referral balance.\n\nThank you")
    }

    @Test("Send from the sheet gives the hours back once, and a second press gives nothing more")
    func sendingGivesTheHoursBackOnce() async throws {
        let (world, invoice) = try await Self.creditedAndCorrected()
        let gmail = FakeGmail()
        let review = try await Self.reviewer(world, gmail: gmail).openCorrection(invoice.persistentModelID).get()

        await review.send()
        #expect(review.state == .sent(at: CorrectionWorld.now, to: ["booker@client.example"]))
        await review.send()

        #expect(gmail.sent.count == 1)
        #expect(try world.reread(invoice).referralCredit?.hours == Hours(hundredths: 224))
        #expect(try world.referralBalance() == Hours(hundredths: 76))
    }

    @Test("a correction's unsettled send answered It went out twice gives the hours back once")
    func anUnsettledSendGivesTheHoursBackOnce() async throws {
        let (world, invoice) = try await Self.creditedAndCorrected()
        let gmail = FakeGmail()
        gmail.answer = .neverAnswers(URLError(.timedOut))
        let reviewer = try Self.reviewer(world, gmail: gmail)
        let review = try await reviewer.openCorrection(invoice.persistentModelID).get()
        await review.send()
        guard case .couldNotTell = review.state else {
            Issue.record("expected could not tell, got \(review.state)")
            return
        }
        #expect(try world.referralBalance() == .zero, "an unsettled send gave the hours back")

        #expect(await reviewer.correctionWentOut(invoice.persistentModelID) == nil)
        // A second answer finds the invoice already corrected, and is done with nothing written.
        #expect(await reviewer.correctionWentOut(invoice.persistentModelID) == nil)

        #expect(try world.reread(invoice).referralCredit?.hours == Hours(hundredths: 224))
        #expect(try world.referralBalance() == Hours(hundredths: 76))
    }

    // MARK: the screen

    @Test("a correction not sent offers Discard correction and Review at its foot")
    func awaitingCorrectionOffersReview() async throws {
        let world = try CorrectionWorld()
        let invoice = try world.sentInvoice()
        try await world.correctByRemovingTheRehearsal(invoice)

        let correcting = try #require(try Self.screen(invoice, in: world).correction)

        #expect(correcting.foot == .review)
        #expect(correcting.band == "Correction to invoice 1042, not sent. The client has the version sent "
            + "20 May, for 881.89.")
        #expect(correcting.sendQuestion == "Send the correction to invoice 1042?")
    }

    @Test("an unsettled send says so in the band, is read only, and offers only the two answers",
          arguments: [(200, "Its total becomes 609.70, with 409.70 outstanding."),
                      (700, "Its total becomes 609.70, with nothing outstanding, and 90.30 of what was "
                          + "paid becomes money held for the client.")])
    func anunsettledSendOffersTheTwoAnswers(paid: Int64, consequence: String) async throws {
        let (world, invoice, _) = try await Self.unsettled(paying: paid)

        let screen = try Self.screen(invoice, in: world)
        let correcting = try #require(screen.correction)

        #expect(correcting.band == "Correction to invoice 1042 may have gone out on 28 May; Ovation could not "
            + "reach Gmail to see. Until it can, the client has either the version sent 20 May, for 881.89, "
            + "or this one.")
        #expect(correcting.foot == .unsettled(wentOutConsequence: consequence))
        #expect(correcting.wentOutQuestion == "Count the correction to invoice 1042?")
        #expect(correcting.bandSends == nil)
        #expect(!correcting.mayChange)
        #expect(correcting.shootDays.isEmpty)
        #expect(screen.lines.allSatisfy { $0.changes == nil })
        #expect(screen.footAction == .correction)
    }

    @Test("a correction Gmail accepted and Ovation has not applied says so, with nothing to press")
    func anacceptedCorrectionSaysItFinishesAtLaunch() async throws {
        let world = try CorrectionWorld()
        let invoice = try world.sentInvoice()
        try await world.correctByRemovingTheRehearsal(invoice)
        let context = ModelContext(world.container)
        let correction = try #require(try context.fetch(FetchDescriptor<InvoiceCorrection>()).first)
        correction.recordSendState(.sent(route: .ovationSentIt, at: CorrectionWorld.now))
        try context.save()

        let correcting = try #require(try Self.screen(invoice, in: world).correction)

        #expect(correcting.foot == .accepted)
        #expect(correcting.band == "Correction to invoice 1042 went out on 28 May, and Ovation has not finished "
            + "recording it. It finishes the next time Ovation opens.")
    }

    // MARK: the two answers

    @Test("It went out counts the correction, and the screen is the corrected invoice's own")
    func itWentOutFromTheScreen() async throws {
        let (world, invoice, reviewer) = try await Self.unsettled(paying: 200)

        #expect(await reviewer.correctionWentOut(invoice.persistentModelID) == nil)

        let screen = try Self.screen(invoice, in: world)
        #expect(screen.correction == nil)
        #expect(screen.footAction == .recordPayment)
        #expect(screen.money.first { $0.label == "Total" }?.value == "609.70")
        let message = try #require(try world.reread(invoice).orderedSentMessages.last)
        #expect(message.kind == .correction)
        #expect(message.establishedBy == .danSaidSo)
    }

    @Test("It did not go out puts the correction back to unsent, to be changed or reviewed again")
    func itDidNotGoOutFromTheScreen() async throws {
        let (world, invoice, reviewer) = try await Self.unsettled(paying: 200)

        #expect(await reviewer.correctionDidNotGoOut(invoice.persistentModelID) == nil)

        let screen = try Self.screen(invoice, in: world)
        let correcting = try #require(screen.correction)
        #expect(correcting.foot == .review)
        #expect(correcting.mayChange)
        #expect(try world.reread(invoice).sentStatus == .sent(route: .ovationSentIt, at: CorrectionWorld.firstSentAt))
    }

    @Test("an answer about a correction that is not unsettled is refused in a sentence, and changes nothing")
    func ananswerWithNothingToSettleIsRefused() async throws {
        let world = try CorrectionWorld()
        let invoice = try world.sentInvoice()
        try await world.correctByRemovingTheRehearsal(invoice)
        let reviewer = try Self.reviewer(world)

        #expect(await reviewer.correctionWentOut(invoice.persistentModelID)
                == CorrectionSettleRefusal.sendNotBegun.sentence)
        #expect(try #require(try world.reread(invoice).correction).sentStatus == .notSent)
    }

    // MARK: the panels

    @Test("Review's refusal is said under its question with only Close")
    func therefusalPanelOnlyCloses() throws {
        let world = try CorrectionWorld()
        let invoice = try world.sentInvoice()
        var asking = CorrectionAsking.cannotBeSent(invoice.persistentModelID,
                                                   question: "Send the correction to invoice 1042?",
                                                   refusal: "It cannot be sent.")

        #expect(asking.panel == AskingPanelContent(
            title: "Send the correction to invoice 1042?", says: "It cannot be sent.",
            actions: [.init(id: "close", word: "Close", look: .accent)]))
        #expect(asking.wayOut == .close)
        #expect(asking.press(.wentOut) == .nothing)
        #expect(asking.press(.discard) == .nothing)
        #expect(asking.press(.close) == .close)
    }

    @Test("each answer asks first, in the settled words, and its own word is the only one that goes ahead")
    func theanswersAskFirst() throws {
        let world = try CorrectionWorld()
        let id = try world.sentInvoice().persistentModelID
        var went = CorrectionAsking.wentOut(id, question: "Count the correction to invoice 1042?",
                                            consequence: "Its total becomes 609.70, with 409.70 outstanding.")
        var didNot = CorrectionAsking.didNotGoOut(id)

        #expect(went.panel == AskingPanelContent(
            title: "Count the correction to invoice 1042?",
            says: "Its total becomes 609.70, with 409.70 outstanding.",
            actions: [.init(id: "keep", word: "Cancel", look: .quiet),
                      .init(id: "wentOut", word: "It went out", look: .accent)]))
        #expect(didNot.panel == AskingPanelContent(
            title: "Put the correction back to unsent?",
            says: "If it did reach the client, sending it again sends them a second copy.",
            actions: [.init(id: "keep", word: "Cancel", look: .quiet),
                      .init(id: "didNotGoOut", word: "It did not go out", look: .accent)]))

        #expect(went.press(.didNotGoOut) == .nothing)
        #expect(went.press(.discard) == .nothing)
        #expect(went.press(.wentOut) == .wentOut)
        #expect(went.press(.wentOut) == .nothing, "a second press while it works did it again")
        #expect(!went.escapes)
        #expect(went.finished(refusal: "It could not be counted.") == .stay)
        #expect(went.panel.says == "It could not be counted.")

        #expect(didNot.press(.wentOut) == .nothing)
        #expect(didNot.press(.didNotGoOut) == .didNotGoOut)
        #expect(didNot.finished(refusal: nil) == .close)
    }

    // MARK: the launch

    @Test("a launch that cannot apply an accepted correction says so, and a later one that can clears it")
    func thelaunchSaysWhatItCouldNotApply() async throws {
        struct Refused: Error {}
        let problems = ProblemsStore(journal: InMemoryProblemsJournal())

        await AcceptedCorrections.apply(
            pass: { .init(applied: 0, failed: [.init(invoice: "invoice 1042", reason: "It would not save.")]) },
            problems: problems, now: CorrectionWorld.now)

        let said = try #require(problems.open.first { $0.kind == .acceptedCorrectionNotApplied })
        #expect(said.sentence == "A correction to invoice 1042 went out, and Ovation could not put its charges "
            + "on the invoice. Ovation will try again next launch.")

        await AcceptedCorrections.apply(pass: { .init(applied: 1) }, problems: problems,
                                        now: CorrectionWorld.now.addingTimeInterval(86_400))
        #expect(!problems.open.contains { $0.kind == .acceptedCorrectionNotApplied })

        await AcceptedCorrections.apply(pass: { throw Refused() }, problems: problems, now: CorrectionWorld.now)
        #expect(problems.open.contains { $0.kind == .acceptedCorrectionNotApplied })
    }

    @Test("the launch entry point applies an accepted correction over a real store and raises nothing")
    func thelaunchEntryPointApplies() async throws {
        let world = try CorrectionWorld()
        let invoice = try world.sentInvoice()
        try await world.correctByRemovingTheRehearsal(invoice)
        // Gmail accepted it, and the app stopped before the apply was saved.
        let context = ModelContext(world.container)
        let read = try #require(try context.fetch(FetchDescriptor<Invoice>()).first)
        let correction = try #require(read.correction)
        let accepted = SentMessage(kind: .correction, recipients: ["booker@client.example"],
                                   sentAt: CorrectionWorld.now, subject: "Corrected invoice 1042",
                                   gmailThreadID: nil, messageID: nil, document: nil,
                                   figures: CorrectionSettlement(of: read)?.figures)
        accepted.establishedBy = .gmailAccepted
        context.insert(accepted)
        accepted.invoice = read
        correction.recordSendState(.sent(route: .ovationSentIt, at: CorrectionWorld.now))
        try context.save()
        let problems = ProblemsStore(journal: InMemoryProblemsJournal())

        await AcceptedCorrections.apply(over: world.container, problems: problems,
                                        now: CorrectionWorld.now.addingTimeInterval(3_600))

        #expect(problems.open.isEmpty)
        let after = try world.reread(invoice)
        #expect(after.correction == nil)
        #expect(after.total == .priced(CorrectionWorld.totalWithoutTheRehearsal))
    }
}

private extension Result {
    var refusal: Failure? {
        if case .failure(let error) = self { return error }
        return nil
    }
}
