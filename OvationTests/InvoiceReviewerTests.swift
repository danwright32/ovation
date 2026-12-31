import BackstageGoogle
import Foundation
import os
import PDFKit
import SwiftData
import Testing

/// ovation#42, PRD 10c. Opening the review of a REAL invoice, sending it, and closing it.
///
/// REVIEW TAKES THE NUMBER, AND CLOSING UNSENT GIVES IT BACK (Dan, 2026-09-14, the
/// numbering rule on ovation#42). The render made at Review carries that number, and the
/// send attaches that same render. A number is never handed back from an invoice whose
/// send was accepted or is unsettled, because a client may already hold it (ovation#460).
///
/// THE PRESENTER AND SESSION ARE BUILT ONCE, here, never inside a sheet's content, which
/// re-runs on every body evaluation and would re-render the PDF, so "the preview is the
/// attachment" would quietly stop being true (ovation#42's plan).
@MainActor
struct InvoiceReviewerTests {

    private static let noon = Date(timeIntervalSince1970: 1_794_531_600)

    private static func settingsFile(_ json: String?) throws -> URL {
        let folder = URL.temporaryDirectory
            .appending(path: "ovation-review-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appending(path: "sending.json")
        if let json { try Data(json.utf8).write(to: url) }
        return url
    }

    private static let clients = #"{"fromName":"Dan Wright","fromEmail":"dan@studio.example","destination":"clients"}"#
    private static let test = #"{"fromName":"Dan Wright","fromEmail":"dan@studio.example","destination":"test","testAddress":"second@elsewhere.example"}"#

    /// A reviewable draft with no number yet, the way a real draft reaches Review.
    private static func draft(numbered: Int64? = nil) throws -> (ModelContainer, PersistentIdentifier) {
        let container = try OvationSchema.container(inMemory: true)
        let context = container.mainContext
        let invoice = try InvoiceFixtures.invoice("Ordinary", in: context)
        invoice.client?.setEmail("booker@client.example")
        invoice.number = numbered
        for shoot in invoice.shoots {
            shoot.shotFrom = ClockTime("19:00")
            shoot.shotUntil = ClockTime("20:00")
        }
        try context.save()
        return (container, invoice.persistentModelID)
    }

    private static func reviewer(_ container: ModelContainer, settings: URL?,
                                 gmail: InvoiceSenderTests.FakeGmail = .init(),
                                 senderCalls: SenderCalls = .init(),
                                 footer: @escaping () -> InvoiceFooter = { .fixed },
                                 launch: @escaping () -> LaunchCutoff = { .beforeAnyFixture },
                                 signature: @escaping SignatureLoad = SignatureFixtures.loads,
                                 hand: SecondHand? = nil,
                                 at instant: OSAllocatedUnfairLock<Date>? = nil,
                                 foundNotRecorded: @escaping SendFound = { _, _ in nil },
                                 whyItCannotGo: @escaping InvoiceReviewer.WhyItCannotGo = {
                                     try await $0.whyItCannotGo(in: $1, readOn: $2, foundNotRecorded: $3)
                                 }) -> InvoiceReviewer {
        let noon = Self.noon
        var everySecond = InvoiceReview.everyRealSecond
        var clock: @Sendable () -> Date = { noon }
        if let hand {
            everySecond = { try await hand.tick() }
            clock = hand.now
        }
        if let instant { clock = { instant.withLock { $0 } } }
        return InvoiceReviewer(container: container, footer: footer, launch: launch, foundNotRecorded: foundNotRecorded,
                               sentMatch: .allPassed, settingsFile: settings,
                               makeSender: { _, signature in
                                   senderCalls.count += 1
                                   senderCalls.signatures.append(signature)
                                   return .success(SendingRoute(sender: gmail, ready: {
                                       senderCalls.readies += 1
                                       return nil
                                   }))
                               },
                               loadSignature: signature,
                               everySecond: everySecond,
                               documentsRoot: InvoiceSenderTests.sharedDocuments.root,
                               clock: clock, whyItCannotGo: whyItCannotGo)
    }

    final class SenderCalls: @unchecked Sendable {
        var count = 0
        /// The signature each sender was built to sign with.
        var signatures: [MessageSignature] = []
        /// How often Gmail was made ready, the moment a browser can open.
        var readies = 0
    }

    private static func invoice(_ id: PersistentIdentifier, in container: ModelContainer) throws -> Invoice {
        try #require(try ModelContext(container).fetch(FetchDescriptor<Invoice>())
            .first { $0.persistentModelID == id })
    }

    // MARK: the number

    @Test("opening the review of an unnumbered draft takes the next number, and the page carries it")
    func openingTakesTheNumber() async throws {
        let (container, id) = try Self.draft()

        let review = try await Self.reviewer(container, settings: nil).open(id).get()

        let number = try #require(try Self.invoice(id, in: container).number)
        #expect(review.presenter.subtitle.contains("\(number)"))
        #expect(review.numberTakenHere == number)
    }

    @Test("the review's due date band is judged by the reviewer's clock, not the real one")
    func theBandReadsTheReviewersClock() async throws {
        let (container, id) = try Self.draft()
        let due = BusinessDate.stamping(Self.noon)
        try #require(try container.mainContext.fetch(FetchDescriptor<Invoice>()).first).dueDate = due
        try container.mainContext.save()

        let written = try #require(BusinessCalendar.shortDate(due))

        let review = try await Self.reviewer(container, settings: nil).open(id).get()

        #expect(review.presenter.dueDateWarning == "This is due today, \(written).")
    }

    @Test("an invoice that owes nothing with no money on it is reviewed with no due date band, though it is due today",
          arguments: ["comes to $0.00", "totals below zero"])
    func anInvoiceOwingNothingHasNoBand(owingNothing: String) async throws {
        let (container, id) = try Self.draft()
        let invoice = try #require(try container.mainContext.fetch(FetchDescriptor<Invoice>()).first)
        invoice.dueDate = .stamping(Self.noon)
        if owingNothing == "totals below zero" {
            invoice.referralCredit = ReferralCredit(hours: Hours(whole: 2), at: Money(dollars: 250), earnedFrom: nil)
        } else {
            invoice.discount = Discount(percentBasisPoints: 10_000)
        }
        try container.mainContext.save()
        let total = try #require(invoice.total.price)
        try #require(owingNothing == "totals below zero" ? total < .zero : total == .zero,
                     "the fixture totals \(total), so it is not the case named")
        try #require(invoice.amountPaid == .zero && !invoice.isPaidInFull, "the fixture has money on it")

        let review = try await Self.reviewer(container, settings: nil).open(id).get()

        #expect(try review.presenter.rendered().figures.owed == .zero)
        #expect(review.presenter.dueDateWarning == nil)
    }

    @Test("a send in flight counts its seconds on the reviewer's clock")
    func theSendingSecondsReadTheReviewersClock() async throws {
        let (container, id) = try Self.draft()
        let review = try await Self.reviewer(container, settings: nil).open(id).get()
        #expect(review.secondsSending == nil)

        review.state = .working(since: Self.noon.addingTimeInterval(-5))

        #expect(review.secondsSending == 5)
    }

    @Test("closing the review without sending gives the number back")
    func closingUnsentGivesItBack() async throws {
        let (container, id) = try Self.draft()
        let reviewer = Self.reviewer(container, settings: nil)
        let review = try await reviewer.open(id).get()

        await reviewer.close(review)

        #expect(try Self.invoice(id, in: container).number == nil)
    }

    @Test("an invoice that already had a number keeps it, and closing does not touch it")
    func anumberedInvoiceKeepsItsNumber() async throws {
        let (container, id) = try Self.draft(numbered: 1_123)
        let reviewer = Self.reviewer(container, settings: nil)

        let review = try await reviewer.open(id).get()
        await reviewer.close(review)

        #expect(review.numberTakenHere == nil)
        #expect(try Self.invoice(id, in: container).number == 1_123)
    }

    @Test("closing after a send Gmail accepted keeps the number")
    func closingAfterASendKeepsIt() async throws {
        let (container, id) = try Self.draft()
        let reviewer = Self.reviewer(container, settings: try Self.settingsFile(Self.clients))
        let review = try await reviewer.open(id).get()
        await review.send()

        await reviewer.close(review)

        #expect(try Self.invoice(id, in: container).number != nil)
        #expect(try Self.invoice(id, in: container).sentStatus.wasSent)
    }

    @Test("closing after a send Gmail never answered keeps the number too")
    func closingAfterAnUnsettledSendKeepsIt() async throws {
        let (container, id) = try Self.draft()
        let gmail = InvoiceSenderTests.FakeGmail()
        gmail.answer = .neverAnswers(URLError(.timedOut))
        let reviewer = Self.reviewer(container, settings: try Self.settingsFile(Self.clients), gmail: gmail)
        let review = try await reviewer.open(id).get()
        await review.send()

        await reviewer.close(review)

        #expect(try Self.invoice(id, in: container).number != nil)
    }

    // MARK: the send, from the sheet

    @Test("Send refuses, and Gmail is asked for nothing, where the hourly look marked the invoice sent while its review was open")
    func sendAfterTheLookFoundTheEarlierSendIsRefused() async throws {
        let (container, id) = try Self.draft(numbered: 1_123)
        let begun = Self.noon.addingTimeInterval(-3_600)
        try LostSendFixture.sendAgain(id, .attempting(LostSendFixture.attempt(from: begun)), in: container)
        try await LostSendFixture.markUnsent(id, in: container)
        let gmail = InvoiceSenderTests.FakeGmail()
        let calls = SenderCalls()
        let review = try await Self.reviewer(container, settings: try Self.settingsFile(Self.clients), gmail: gmail,
                                             senderCalls: calls).open(id).get()
        let recorder = SentFolderRecorder(modelContainer: container)
        let lost = try #require(try await recorder.lostSendsToCheck().first)
        let foundAt = begun.addingTimeInterval(30)
        #expect(try await recorder.settleSend(lost, foundAt: foundAt, gmailMessageID: "m1", now: foundAt) == .recorded)

        await review.send()

        #expect(review.state == .refused("This invoice has already been sent, so it was not sent again."))
        #expect(gmail.sent.isEmpty)
        #expect(calls.readies == 0)
        let invoice = try Self.invoice(id, in: container)
        #expect(invoice.sentStatus == .sent(route: .foundInTheMailbox, at: foundAt))
        #expect(invoice.orderedSentMessages.map(\.gmailMessageID) == ["m1"])
    }

    @Test("the review of a draft Gmail shows went out does not open, and the draft keeps its number, until that is recorded")
    func areviewOfAFoundDraftDoesNotOpen() async throws {
        let (container, id) = try Self.draft(numbered: 1_123)
        let problems = ProblemsStore(journal: InMemoryProblemsJournal())
        let reviewer = try Self.reviewer(container, settings: Self.settingsFile(Self.clients),
                                         foundNotRecorded: problems.sendFound)
        let found = FoundNotRecorded(email: .invoice, id: try Self.invoice(id, in: container).id, number: 1_123,
                                     client: nil, foundAt: Self.noon)
        let raised = problems.raise(kind: .foundSendNotRecorded, subject: found.subject, sentence: found.sentence,
                                    now: Self.noon, ifOpenAndRead: .updateQuietly)
        _ = problems.acknowledge(raised.id, now: Self.noon)

        let refused = await reviewer.open(id)

        #expect(refused.map(\.number) == .failure(.foundInGmail(FoundNotRecorded.band(number: 1_123, foundAt: Self.noon,
                                                                                      readOn: .stamping(Self.noon)))))
        #expect(try Self.invoice(id, in: container).number == 1_123)

        _ = problems.resolve(raised.id, because: "the email is recorded", now: Self.noon)
        #expect(await reviewer.open(id).map(\.number) == .success(1_123))
    }

    @Test("a review that could not read the invoices says so with the error, and gives the draft no number")
    func areviewThatCannotReadTheInvoicesSaysSo() async throws {
        struct Locked: LocalizedError { var errorDescription: String? { "the store is locked" } }
        let (container, id) = try Self.draft()

        let refused = await (try Self.reviewer(container, settings: Self.settingsFile(Self.clients),
                                               whyItCannotGo: { _, _, _, _ in throw Locked() })).open(id)

        guard case .failure(let refusal) = refused else { Issue.record("the review opened"); return }
        #expect(refusal.sentence
                    == "Ovation could not read its invoices (the store is locked), so there is nothing to review.")
        #expect(try Self.invoice(id, in: container).number == nil)
    }

    @Test("with no sending settings, Send refuses by name and never asks for Gmail")
    func nosettingsRefusesBeforeGmail() async throws {
        let (container, id) = try Self.draft()
        let calls = SenderCalls()
        let missing = try Self.settingsFile(nil)
        let review = try await Self.reviewer(container, settings: missing, senderCalls: calls).open(id).get()

        await review.send()

        #expect(review.state == .refused(SendingSettingsRefusal.noFile(path: missing.path).sentence))
        #expect(calls.count == 0)
    }

    @Test("a build with no sending settings at all says it does not send")
    func abuildThatDoesNotSendSaysSo() async throws {
        let (container, id) = try Self.draft()
        let review = try await Self.reviewer(container, settings: nil).open(id).get()

        await review.send()

        guard case .refused(let sentence) = review.state else { Issue.record("got \(review.state)"); return }
        #expect(sentence.contains("does not send"))
    }

    @Test("an accepted send leaves the sheet saying sent, to whom")
    func anacceptedSendIsSaid() async throws {
        let (container, id) = try Self.draft()
        let review = try await Self.reviewer(container, settings: try Self.settingsFile(Self.clients)).open(id).get()

        await review.send()

        #expect(review.state == .sent(at: Self.noon, to: ["booker@client.example"], copied: []))
    }

    /// THE FOOTER IS ASKED AGAIN AT THE PRESS (L567). A footer changed after the sheet
    /// opened is refused whether or not the new one is complete: an incomplete one must
    /// not go out, and a complete one is not what the page Dan approved carries.
    @Test("a footer changed after the sheet opened stops the send before Gmail", arguments: [
        "payment cleared", "payment reworded",
    ])
    func achangedFooterStopsTheSend(change: String) async throws {
        let (container, id) = try Self.draft()
        let gmail = InvoiceSenderTests.FakeGmail()
        let calls = SenderCalls()
        let current = FooterBox()
        let review = try await Self.reviewer(container, settings: try Self.settingsFile(Self.clients),
                                             gmail: gmail, senderCalls: calls,
                                             footer: { current.footer }).open(id).get()
        let fixed = InvoiceFooter.fixed
        current.footer = InvoiceFooter(payment: change == "payment cleared" ? "" : "Pay by bank transfer.",
                                       note: fixed.note, contact: fixed.contact)

        await review.send()

        guard case .refused(let sentence) = review.state else { Issue.record("\(change): \(review.state)"); return }
        #expect(sentence == InvoiceReviewer.footerChanged)
        #expect(calls.count == 0, "\(change) asked for Gmail")
        #expect(gmail.sent.isEmpty)
        #expect(try Self.invoice(id, in: container).sentStatus == .notSent)
    }

    final class FooterBox { var footer = InvoiceFooter.fixed }

    /// THE LAUNCH DAY IS READ AT THE PRESS (ovation#914), like the footer: a day
    /// confirmed after the sheet opened, and after this draft's work, stops the send.
    @Test("a launch day confirmed after the sheet opened, later than the work, stops the send")
    func alaunchDayReadAtThePressStopsTheSend() async throws {
        let (container, id) = try Self.draft()
        let gmail = InvoiceSenderTests.FakeGmail()
        let current = LaunchBox()
        let review = try await Self.reviewer(container, settings: try Self.settingsFile(Self.clients),
                                             gmail: gmail, launch: { current.launch }).open(id).get()
        // The fixture's work is dated 2026-10-25.
        current.launch = .confirmed(try #require(LaunchDay(dayKey: "2026-10-26")))

        await review.send()

        guard case .refused(let sentence) = review.state else { Issue.record("got \(review.state)"); return }
        #expect(sentence == ReviewGate.sentence(for: .workBeforeLaunchDay))
        #expect(gmail.sent.isEmpty)
        #expect(try Self.invoice(id, in: container).sentStatus == .notSent)
    }

    final class LaunchBox { var launch = LaunchCutoff.beforeAnyFixture }

    /// THE SHEET SAID CLIENT, THE FILE NOW SAYS TEST (or the reverse): the send
    /// refuses rather than going somewhere the sheet never showed.
    @Test("a destination changed after the sheet opened stops the send")
    func achangedDestinationStopsTheSend() async throws {
        let (container, id) = try Self.draft()
        let gmail = InvoiceSenderTests.FakeGmail()
        let calls = SenderCalls()
        let file = try Self.settingsFile(Self.clients)
        let review = try await Self.reviewer(container, settings: file, gmail: gmail,
                                             senderCalls: calls).open(id).get()
        try Data(Self.test.utf8).write(to: file)

        await review.send()

        #expect(review.state == .refused(InvoiceMail.recipientsChanged))
        #expect(gmail.sent.isEmpty)
        #expect(calls.readies == 0, "a refused send made Gmail ready, which can open a browser")
    }

    private static let fromLaunchDay = #"{"fromName":"Dan Wright","fromEmail":"dan@studio.example","destination":"clientsFromLaunchDay","testAddress":"second@elsewhere.example"}"#

    @Test("a review opened before launch midnight and sent after it sends nothing, and opened again it goes to the client")
    func aReviewOpenAcrossLaunchMidnightSendsNothing() async throws {
        let (container, id) = try Self.draft()
        let gmail = InvoiceSenderTests.FakeGmail()
        let workDay = "2026-10-25"
        let launch = LaunchCutoff.confirmed(try #require(LaunchDay(dayKey: workDay)))
        let midnight = try #require(BusinessCalendar.startOfDay(forDayKey: workDay))
        let instant = OSAllocatedUnfairLock(initialState: midnight.addingTimeInterval(-60))
        let reviewer = Self.reviewer(container, settings: try Self.settingsFile(Self.fromLaunchDay), gmail: gmail,
                                     launch: { launch }, at: instant)
        let before = try await reviewer.open(id).get()
        #expect(before.goingTo == ["second@elsewhere.example"])
        #expect(before.destinationWarning?.contains("second@elsewhere.example") == true)

        instant.withLock { $0 = midnight }
        await before.send()

        #expect(before.state == .refused(InvoiceMail.recipientsChanged))
        #expect(gmail.sent.isEmpty)
        await reviewer.close(before)

        let after = try await reviewer.open(id).get()
        #expect(after.goingTo == ["booker@client.example"])
        #expect(after.destinationWarning == nil)
        await after.send()

        #expect(gmail.sent.map(\.to) == [["booker@client.example"]])
    }

    /// THE PREVIEW IS THE ATTACHMENT (PRD 10c): the bytes sent are the bytes the
    /// session rendered for the page, and the session rendered once.
    @Test("what is attached is the one render the page shows")
    func theattachmentIsTheRender() async throws {
        let (container, id) = try Self.draft()
        let gmail = InvoiceSenderTests.FakeGmail()
        let review = try await Self.reviewer(container, settings: try Self.settingsFile(Self.clients),
                                             gmail: gmail).open(id).get()

        await review.send()

        #expect(gmail.sent.first?.attachments.first?.data == (try review.presenter.renderedBytes()))
        #expect(review.presenter.renderCount == 1)
    }

    // MARK: what the sheet says

    @Test("a reminder's and a copy's message and every subject name the shoots in the order the invoice lists them, on the sheet and as sent")
    func theShootsAreNamedInTheInvoicesOrder() async throws {
        let (container, id) = try Self.draft()
        let context = container.mainContext
        let invoice = try #require(try context.fetch(FetchDescriptor<Invoice>())
            .first { $0.persistentModelID == id })
        let first = try #require(invoice.shoots.first)
        first.name = "Sixth"
        first.sortIndex = 5
        for (index, name) in ["First", "Second", "Third", "Fourth", "Fifth"].enumerated().reversed() {
            let shoot = Shoot(name: name, when: first.when, venue: nil)
            shoot.shotFrom = ClockTime("19:00")
            shoot.shotUntil = ClockTime("20:00")
            invoice.add(shoot)
            shoot.sortIndex = index
        }
        try context.save()

        let gmail = InvoiceSenderTests.FakeGmail()
        let reviewer = Self.reviewer(container, settings: try Self.settingsFile(Self.clients), gmail: gmail)
        let inOrder = "First and Second and Third and Fourth and Fifth and Sixth"
        let saidInOrder = "the invoice for First, Second, Third, Fourth, Fifth, and Sixth (#1123)"
        func sendAndCheck(_ kind: InvoiceMailKind?) async throws {
            let review = try await reviewer.open(id, as: kind).get()
            #expect(review.message.contains(saidInOrder) == (kind != nil), "the message reads: \(review.message)")
            #expect(review.subject.hasSuffix(", \(inOrder)"), "the sheet's subject reads: \(review.subject)")
            await review.send()
            #expect(gmail.sent.last?.subject == review.subject)
        }
        try await sendAndCheck(nil)
        try await sendAndCheck(.reminder)
        try await sendAndCheck(.copy)

        for message in try context.fetch(FetchDescriptor<SentMessage>()) { message.subject = nil }
        try context.save()
        try await sendAndCheck(.reminder)

        #expect(gmail.sent.count == 4)
        #expect(gmail.sent.last?.subject.hasPrefix("Reminder: ") == true)
    }

    @Test("a draft below zero with a deposit on it is reviewed as $0.00 due, never Paid in full")
    func abelowZeroDraftIsNotReviewedAsPaid() async throws {
        let (container, id) = try Self.draft()
        let context = container.mainContext
        let invoice = try #require(try context.fetch(FetchDescriptor<Invoice>())
            .first { $0.persistentModelID == id })
        invoice.referralCredit = ReferralCredit(hours: Hours(whole: 2), at: Money(dollars: 250),
                                                earnedFrom: nil)
        let deposit = Payment(client: invoice.client, amount: Money(dollars: 50), method: .zelle,
                              receivedOn: .stamping(Self.noon))
        context.insert(deposit)
        context.insert(PaymentAllocation(payment: deposit, invoice: invoice, amount: Money(dollars: 50),
                                         allocatedOn: .stamping(Self.noon), source: .recordedWithThePayment))
        try context.save()
        try #require(invoice.total.price.map { $0 < .zero } == true, "the fixture no longer totals below zero")

        let review = try await Self.reviewer(container, settings: try Self.settingsFile(Self.clients)).open(id).get()

        let page = try #require(PDFDocument(data: try review.presenter.renderedBytes()))
        let letters = (page.string ?? "").uppercased().filter { !$0.isWhitespace }
        #expect(!letters.contains("PAIDINFULL"))
        #expect(letters.contains("AMOUNTDUE"))
        #expect(try review.presenter.rendered().figures.owed == .zero)
        #expect(review.message.contains("Your invoice is attached.\n\n"), "the message reads: \(review.message)")
        #expect(!review.message.contains("$"))
    }

    @Test("an emptied message refuses the send with the settled sentence")
    func anemptyMessageRefuses() async throws {
        let (container, id) = try Self.draft()
        let review = try await Self.reviewer(container, settings: try Self.settingsFile(Self.clients)).open(id).get()
        review.message = "   "

        #expect(review.whySendIsWaiting == InvoiceMail.emptyMessage)
    }

    @Test("a test destination is said on the sheet before anything is pressed")
    func atestDestinationIsSaid() async throws {
        let (container, id) = try Self.draft()
        let review = try await Self.reviewer(container, settings: try Self.settingsFile(Self.test)).open(id).get()

        #expect(review.destinationWarning?.contains("second@elsewhere.example") == true)
        #expect(review.subject.hasPrefix("Invoice "))
    }

    /// WHO IT GOES TO IS PART OF WHAT IS APPROVED (L64). With sends redirected, the sheet
    /// lists the test address the message will reach, never the client it will not.
    @Test("the sheet lists where the message actually goes, the test address when redirected")
    func thesheetListsTheRealDestination() async throws {
        let (container, id) = try Self.draft()

        let redirected = try await Self.reviewer(container, settings: try Self.settingsFile(Self.test)).open(id).get()
        #expect(redirected.goingTo == ["second@elsewhere.example"])

        let (container2, id2) = try Self.draft()
        let ordinary = try await Self.reviewer(container2, settings: try Self.settingsFile(Self.clients)).open(id2).get()
        #expect(ordinary.goingTo == ["booker@client.example"])
    }
    // MARK: marking an unsettled send as not sent (ovation#471)

    /// FROM THE SHEET, AFTER GMAIL NEVER ANSWERED: the invoice goes back to a draft
    /// and the sheet back to ready, and the number the review took STAYS, even when
    /// the sheet is closed afterwards. Closing hands back a number this review took,
    /// so settling has to stop that, or a wrong answer would put two invoices on one
    /// number (Dan, 2026-09-21).
    @Test("marking as not sent from the sheet makes it a draft that keeps its number, even after closing")
    func markingFromTheSheetKeepsTheNumber() async throws {
        let (container, id) = try Self.draft()
        let gmail = InvoiceSenderTests.FakeGmail()
        gmail.answer = .neverAnswers(URLError(.timedOut))
        let reviewer = Self.reviewer(container, settings: try Self.settingsFile(Self.clients), gmail: gmail)
        let review = try await reviewer.open(id).get()
        let number = review.number
        await review.send()
        guard case .couldNotTell = review.state else { Issue.record("got \(review.state)"); return }

        await review.markNotSent()
        await reviewer.close(review)

        #expect(review.state == .ready)
        let after = try Self.invoice(id, in: container)
        #expect(after.sentStatus == .notSent)
        #expect(after.number == number)
    }

    /// A CLOSE THAT LANDS WHILE THE SETTLE IS SAVING must not hand the number back.
    /// The settle here closes the review right after its write, which is the worst
    /// timing a Close pressed mid-save can have: the invoice is a draft again, so the
    /// allocator would allow the release if the review still claimed the number (L157).
    @Test("a close landing while Mark unsent is saving does not hand the number back")
    func acloseMidSettleKeepsTheNumber() async throws {
        let (container, id) = try Self.draft()
        let gmail = InvoiceSenderTests.FakeGmail()
        gmail.answer = .neverAnswers(URLError(.timedOut))
        let reviewer = Self.reviewer(container, settings: try Self.settingsFile(Self.clients), gmail: gmail)
        let real = try await reviewer.open(id).get()
        let number = real.number
        let noon = Self.noon
        let probe = InvoiceReview(
            invoiceID: real.invoiceID, number: real.number, numberTakenHere: real.numberTakenHere,
            presenter: real.presenter, subject: real.subject, message: real.message,
            destinationWarning: real.destinationWarning, goingTo: real.goingTo,
            send: { _ in },
            settle: { review in
                let refusal = await reviewer.markNotSent(review.invoiceID)
                await reviewer.close(review)
                return refusal
            },
            loadSignature: SignatureFixtures.loads,
            clock: { noon }, everySecond: InvoiceReview.everyRealSecond)
        await real.send()
        probe.state = real.state
        guard case .couldNotTell = probe.state else { Issue.record("got \(probe.state)"); return }

        await probe.markNotSent()

        let after = try Self.invoice(id, in: container)
        #expect(after.sentStatus == .notSent)
        #expect(after.number == number, "a close mid-settle handed the number back")
    }

    @Test("marking as not sent settles the send and keeps the number")
    func markingAsNotSentSettles() async throws {
        let (container, id) = try Self.draft(numbered: 1_123)
        let context = ModelContext(container)
        try #require(try context.fetch(FetchDescriptor<Invoice>()).first)
            .recordSendState(.couldNotDetermine(checkedAt: Self.noon))
        try context.save()
        let reviewer = Self.reviewer(container, settings: nil)

        let refusal = await reviewer.markNotSent(id)

        #expect(refusal == nil)
        #expect(try Self.invoice(id, in: container).sentStatus == .notSent)
        #expect(try Self.invoice(id, in: container).number == 1_123)
    }

    @Test("marking a sent invoice as not sent is refused, by name")
    func markingASentInvoiceIsRefused() async throws {
        let (container, id) = try Self.draft(numbered: 1_123)
        let context = ModelContext(container)
        try #require(try context.fetch(FetchDescriptor<Invoice>()).first)
            .recordSendState(.sent(route: .ovationSentIt, at: Self.noon))
        try context.save()

        let refusal = await Self.reviewer(container, settings: nil).markNotSent(id)

        #expect(refusal == SendSettleRefusal.invoiceWasSent.sentence)
    }

    // MARK: the signature (ovation#1012, PRD 52i to 52k)

    @Test("Send waits while the signature is asked of Gmail, and is free once it has loaded")
    func sendWaitsOnTheSignature() async throws {
        let (container, id) = try Self.draft()
        let gate = SignatureGate()
        let reviewer = Self.reviewer(container, settings: try Self.settingsFile(Self.clients),
                                     signature: gate.holding(SignatureFixtures.loads))
        let review = try await reviewer.open(id).get()

        #expect(review.signature == .loading)
        #expect(review.whySendIsWaiting == "Waiting on your signature.")

        gate.open()
        await review.signatureSettled()

        #expect(review.signature == .loaded(try SignatureFixtures.signature))
        #expect(review.whySendIsWaiting == nil)
    }

    @Test("a signature that did not load greys Send with the settled sentence, and a send then refuses with nothing handed to Gmail")
    func nothingGoesWithoutTheSignature() async throws {
        let (container, id) = try Self.draft()
        let gmail = InvoiceSenderTests.FakeGmail()
        let calls = SenderCalls()
        let reviewer = Self.reviewer(container, settings: try Self.settingsFile(Self.clients), gmail: gmail,
                                     senderCalls: calls, signature: { _ in .failure(.notSignedIn) })
        let review = try await reviewer.open(id).get()
        await review.signatureSettled()

        #expect(review.signature == .didNotLoad)
        #expect(review.whySendIsWaiting == "Your signature didn't load from Gmail.")

        await review.send()

        #expect(review.state == .refused("Your signature didn't load from Gmail."))
        #expect(gmail.sent.isEmpty)
        #expect(calls.count == 0, "a sender was built for a send that had no signature")
        #expect(try !Self.invoice(id, in: container).sentStatus.wasSent)
    }

    @Test("opening a review asks for the signature without leave to sign in, and Try again asks with it")
    func tryAgainAsksAgain() async throws {
        let (container, id) = try Self.draft()
        let asks = SignatureAsks()
        let reviewer = Self.reviewer(container, settings: try Self.settingsFile(Self.clients),
                                     signature: { mayAskToSignIn in
                                         asks.mayAskToSignIn.append(mayAskToSignIn)
                                         if asks.mayAskToSignIn.count == 1 { return .failure(.notSignedIn) }
                                         return await SignatureFixtures.loads(mayAskToSignIn)
                                     })
        let review = try await reviewer.open(id).get()
        await review.signatureSettled()
        #expect(review.signature == .didNotLoad)

        review.tryLoadingSignatureAgain()
        #expect(review.signature == .loading, "asking again shows the bars again")
        await review.signatureSettled()

        #expect(asks.mayAskToSignIn == [false, true])
        #expect(review.signature == .loaded(try SignatureFixtures.signature))
        #expect(review.whySendIsWaiting == nil)
    }

    @Test("Try again does nothing to a signature that loaded")
    func tryAgainLeavesALoadedSignature() async throws {
        let (container, id) = try Self.draft()
        let asks = SignatureAsks()
        let reviewer = Self.reviewer(container, settings: try Self.settingsFile(Self.clients),
                                     signature: { mayAskToSignIn in
                                         asks.mayAskToSignIn.append(mayAskToSignIn)
                                         return await SignatureFixtures.loads(mayAskToSignIn)
                                     })
        let review = try await reviewer.open(id).get()
        await review.signatureSettled()

        review.tryLoadingSignatureAgain()
        await review.signatureSettled()

        #expect(asks.mayAskToSignIn == [false])
    }

    @Test("a send pressed twice while the signature is still being asked for waits for it, then goes once, signed with it")
    func aSendWaitsForTheSignature() async throws {
        let (container, id) = try Self.draft()
        let gmail = InvoiceSenderTests.FakeGmail()
        let calls = SenderCalls()
        let gate = SignatureGate()
        let reviewer = Self.reviewer(container, settings: try Self.settingsFile(Self.clients), gmail: gmail,
                                     senderCalls: calls, signature: gate.holding(SignatureFixtures.loads))
        let review = try await reviewer.open(id).get()

        let first = Task { await review.send() }
        let second = Task { await review.send() }
        await gate.reached()
        for _ in 0..<20 { await Task.yield() }
        #expect(gmail.sent.isEmpty, "a send went before the signature had loaded")

        gate.open()
        await first.value
        await second.value

        #expect(gmail.sent.count == 1)
        #expect(calls.signatures == [try SignatureFixtures.signature.message])
    }

    @Test("somebody copied after Send was pressed, while the signature is still being asked for, sends nothing")
    func whoIsCopiedIsFixedWhenSendIsPressed() async throws {
        let (container, id) = try Self.draft()
        let gmail = InvoiceSenderTests.FakeGmail()
        let gate = SignatureGate()
        let reviewer = Self.reviewer(container, settings: try Self.settingsFile(Self.clients), gmail: gmail,
                                     signature: gate.holding(SignatureFixtures.loads))
        let review = try await reviewer.open(id).get()
        func copy(_ address: String) {
            review.copyTo.addSomeone()
            review.copyTo.type(address)
            review.finishCopyingTo()
        }
        copy("bookkeeper@client.example")

        let sending = Task { await review.send() }
        await gate.reached()
        for _ in 0..<20 { await Task.yield() }
        copy("treasurer@client.example")
        gate.open()
        await sending.value

        #expect(gmail.sent.isEmpty)
        #expect(review.state == .refused(InvoiceMail.recipientsChanged))
    }

    @Test("closing a review stops an ask still in flight, and its late answer changes nothing")
    func closingStopsTheAsk() async throws {
        let (container, id) = try Self.draft()
        let gate = SignatureGate()
        let asks = SignatureAsks()
        let reviewer = Self.reviewer(container, settings: try Self.settingsFile(Self.clients),
                                     signature: { mayAskToSignIn in
                                         await gate.wait()
                                         asks.stoppedWhenAnswering = Task.isCancelled
                                         return await SignatureFixtures.loads(mayAskToSignIn)
                                     })
        let review = try await reviewer.open(id).get()
        await gate.reached()

        await reviewer.close(review)
        gate.open()
        await review.signatureSettled()

        #expect(asks.stoppedWhenAnswering == true, "the ask was not told its sheet had closed")
        #expect(review.signature == .loading)
    }

    @Test("past two seconds of asking, the sheet says Still loading your signature and counts the seconds, and stops saying it once the signature is here")
    func aLongLoadSaysItIsStillLoading() async throws {
        let (container, id) = try Self.draft()
        let gate = SignatureGate()
        let hand = SecondHand(from: Self.noon)
        defer { hand.stop() }
        let reviewer = Self.reviewer(container, settings: try Self.settingsFile(Self.clients),
                                     signature: gate.holding(SignatureFixtures.loads), hand: hand)
        let review = try await reviewer.open(id).get()
        await gate.reached()
        #expect(review.signatureStillLoading == nil)

        try await hand.pass(seconds: 1)
        #expect(review.signatureStillLoading == nil, "one second is not yet long enough to say anything")
        try await hand.pass(seconds: 1)
        #expect(review.signatureStillLoading == "Still loading your signature, 2s")
        try await hand.pass(seconds: 3)
        #expect(review.signatureStillLoading == "Still loading your signature, 5s")
        #expect(review.signature == .loading)
        #expect(review.whySendIsWaiting == InvoiceMail.waitingOnSignature)

        gate.open()
        await review.signatureSettled()
        #expect(review.signatureStillLoading == nil)
    }

    @Test("a second ask counts its own seconds from nothing")
    func tryAgainCountsFromNothing() async throws {
        let (container, id) = try Self.draft()
        let hand = SecondHand(from: Self.noon)
        defer { hand.stop() }
        let gate = SignatureGate()
        let asks = SignatureAsks()
        let reviewer = Self.reviewer(container, settings: try Self.settingsFile(Self.clients),
                                     signature: { mayAskToSignIn in
                                         asks.mayAskToSignIn.append(mayAskToSignIn)
                                         if asks.mayAskToSignIn.count == 1 { return .failure(.notSignedIn) }
                                         await gate.wait()
                                         return await SignatureFixtures.loads(mayAskToSignIn)
                                     }, hand: hand)
        let review = try await reviewer.open(id).get()
        await review.signatureSettled()
        #expect(review.signature == .didNotLoad)
        #expect(review.signatureStillLoading == nil)

        review.tryLoadingSignatureAgain()
        await gate.reached()
        #expect(review.signatureStillLoading == nil)
        try await hand.pass(seconds: 2)
        #expect(review.signatureStillLoading == "Still loading your signature, 2s")
    }

    /// The settled design's D6. The mail is read back from the request Gmail would
    /// have been posted, through the app's own sender, so both halves come from the
    /// one value the review holds: what the sheet draws, and what the client gets.
    @Test("the mail Gmail is posted carries the signature the review showed, its HTML untouched and its words in the plain part")
    func theMailCarriesTheReviewedSignature() async throws {
        let (container, id) = try Self.draft()
        let posted = SeenRequests()
        let connection = FakeConnection(connected: true, connectFails: false)
        let noon = Self.noon
        let reviewer = InvoiceReviewer(
            container: container, footer: { .fixed }, launch: { .beforeAnyFixture },
            foundNotRecorded: { _, _ in nil }, sentMatch: .allPassed, settingsFile: try Self.settingsFile(Self.clients),
            makeSender: { settings, signature in
                OvationGmail.sender(
                    for: settings, signature: signature, connection: { connection },
                    fetch: { request in
                        posted.record(request)
                        return (Data(#"{"id":"m1","threadId":"t1"}"#.utf8),
                                try SignatureFixtures.answer(200, to: request))
                    })
            },
            loadSignature: SignatureFixtures.loads,
            documentsRoot: InvoiceSenderTests.sharedDocuments.root, clock: { noon })
        let review = try await reviewer.open(id).get()
        await review.signatureSettled()
        guard case .loaded(let shown) = review.signature else {
            Issue.record("the signature is \(review.signature)")
            return
        }
        let html = try #require(shown.message.html)

        await review.send()

        let posts = posted.all.filter { $0.httpMethod == "POST" }
        #expect(posts.count == 1)
        let raw = try GmailSenderSetupTests.rawMessage(posts.first)
        #expect(shown.drawn == SignatureMarkup(html: html), "the sheet drew something other than the HTML the mail carries")
        #expect(raw.contains(html))
        #expect(raw.contains(review.message + "\n\n" + shown.message.plainText))
        #expect(raw.components(separatedBy: html).count == 2, "the signature is in the mail more than once")
    }

    final class SignatureAsks: @unchecked Sendable {
        var mayAskToSignIn: [Bool] = []
        var stoppedWhenAnswering: Bool?
    }
}

/// Holds a signature's ask until a case lets it go, so the case can look at the
/// review while Gmail has not answered.
@MainActor
final class SignatureGate {
    private var opened = false
    private var held: [CheckedContinuation<Void, Never>] = []
    private var arrivals: [CheckedContinuation<Void, Never>] = []
    private var arrived = false

    func wait() async {
        arrived = true
        arrivals.forEach { $0.resume() }
        arrivals = []
        if opened { return }
        await withCheckedContinuation { held.append($0) }
    }

    /// Returns once an ask is waiting here.
    func reached() async {
        if arrived { return }
        await withCheckedContinuation { arrivals.append($0) }
    }

    func open() {
        opened = true
        held.forEach { $0.resume() }
        held = []
    }

    /// `load`, answered only once this is opened.
    func holding(_ load: @escaping SignatureLoad) -> SignatureLoad {
        { mayAskToSignIn in
            await self.wait()
            return await load(mayAskToSignIn)
        }
    }
}
