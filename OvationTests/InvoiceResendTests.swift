import BackstageGoogle
import Foundation
import SwiftData
import Testing

/// ovation#548. Remind and Send a copy: a sent invoice going out again, through the
/// same review sheet and the same Gmail route as the first send (L263).
///
/// WHAT IS DIFFERENT FROM THE FIRST SEND IS THE WHOLE POINT OF THIS SUITE. A reminder
/// or a copy is sent AFTER the invoice was established as sent, so it must never write
/// the invoice's sent state, never take or hand back a number, and never offer Mark
/// unsent, which is a statement about the FIRST send. Everything else is the first
/// send's: every refusal answered before Gmail is made ready, who it goes to approved
/// on the sheet and checked again at the press (L64, L567), and the answer by its class.
///
/// GMAIL IS A STAND IN in every case here, so nothing in this suite can reach a real
/// mailbox or Google (L2).
@MainActor
struct InvoiceResendTests {

    private static let noon = Date(timeIntervalSince1970: 1_794_531_600)
    private static let firstSent = noon.addingTimeInterval(-20 * 86_400)
    private static let later = noon.addingTimeInterval(4)
    private static let settings = SendingSettings(fromName: "Dan Wright", fromEmail: "dan@studio.example",
                                                  destination: .clients)

    private static func settingsFile() throws -> URL {
        let folder = URL.temporaryDirectory
            .appending(path: "ovation-resend-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appending(path: "sending.json")
        try Data(#"{"fromName":"Dan Wright","fromEmail":"dan@studio.example","destination":"clients"}"#.utf8)
            .write(to: url)
        return url
    }

    /// A sent, numbered invoice, owed in full unless `paid`.
    private static func sent(paid: Bool = false, sent: Bool = true) throws -> (ModelContainer, PersistentIdentifier) {
        let container = try OvationSchema.container(inMemory: true)
        let context = container.mainContext
        let invoice = try InvoiceFixtures.invoice("Ordinary", in: context)
        invoice.client?.setEmail("booker@client.example")
        invoice.number = 1_123
        for shoot in invoice.shoots {
            shoot.shotFrom = ClockTime("19:00")
            shoot.shotUntil = ClockTime("20:00")
        }
        if sent { invoice.recordSendState(.sent(route: .ovationSentIt, at: firstSent)) }
        if paid {
            let day = BusinessDate.stamping(noon.addingTimeInterval(-86_400))
            let payment = Payment(client: invoice.client, amount: try #require(invoice.total.price), method: .zelle, receivedOn: day)
            context.insert(payment)
            context.insert(PaymentAllocation(payment: payment, invoice: invoice, amount: try #require(invoice.total.price),
                                             allocatedOn: day, source: .recordedWithThePayment))
        }
        try context.save()
        return (container, invoice.persistentModelID)
    }

    private static func invoice(_ id: PersistentIdentifier, in container: ModelContainer) throws -> Invoice {
        try #require(try ModelContext(container).fetch(FetchDescriptor<Invoice>())
            .first { $0.persistentModelID == id })
    }

    private static func render(chargedUnder: TaxStatus? = .notExempt) -> RenderedInvoice {
        let bytes = Data("%PDF-1.7 the one render".utf8)
        return RenderedInvoice(bytes: bytes, sha256: DocumentStore.hash(of: bytes), fingerprint: "f",
                               chargedUnder: chargedUnder, figures: InvoiceSenderTests.pageFigures)
    }

    private static func resend(_ kind: InvoiceMailKind, _ id: PersistentIdentifier,
                               in container: ModelContainer,
                               gmail: InvoiceSenderTests.FakeGmail,
                               approved: [String] = ["booker@client.example"],
                               copying: [String] = [],
                               footer: InvoiceFooter = .fixed,
                               launch: LaunchCutoff = .beforeAnyFixture,
                               chargedUnder: TaxStatus?? = nil,
                               readiness: InvoiceSenderTests.Readiness = .init(),
                               sender: InvoiceSender? = nil,
                               saveRecord: InvoiceSender.RecordSave? = nil,
                               findTarget: @escaping InvoiceSender.RecordFind = InvoiceSender.findingRecordTarget,
                               documents: URL? = InvoiceSenderTests.sharedDocuments.root)
        async -> InvoiceSendOutcome {
        let answeredAt = later
        // BY DEFAULT THE PAGE WAS DRAWN UNDER WHAT THE INVOICE WAS CHARGED UNDER, as a
        // real review's is; a case passes another to stage the mismatch.
        let charged = (try? Self.invoice(id, in: container))?.taxStatusCharged
        return await (sender ?? InvoiceSender(modelContainer: container)).resend(
            id, as: kind, render: render(chargedUnder: chargedUnder ?? charged), message: "Hello,\n\nA reminder.\n\nThank you,\nDan",
            settings: settings, footer: footer, launch: launch, approvedRecipients: approved,
            copying: copying, approvedCopied: copying, kindHasPassed: true, through: readiness.route(gmail), keepingIn: documents, clock: { answeredAt }, saveRecord: saveRecord,
            findTarget: findTarget)
    }

    // MARK: the sender

    @Test("a reminder goes to the client with its own subject and the invoice attached, and the sent state is untouched")
    func areminderGoes() async throws {
        let (container, id) = try Self.sent()
        let gmail = InvoiceSenderTests.FakeGmail()

        let outcome = await Self.resend(.reminder, id, in: container, gmail: gmail)

        #expect(outcome == .sent(at: Self.later, to: ["booker@client.example"], copied: []))
        let mail = try #require(gmail.sent.first)
        #expect(mail.subject.hasPrefix("Reminder: Invoice 1123"))
        #expect(mail.attachments.first?.filename == "Invoice 1123.pdf")
        #expect(try Self.invoice(id, in: container).sentStatus == .sent(route: .ovationSentIt, at: Self.firstSent))
    }

    @Test("a copy of a paid invoice goes with its own subject")
    func acopyGoes() async throws {
        let (container, id) = try Self.sent(paid: true)
        let gmail = InvoiceSenderTests.FakeGmail()

        let outcome = await Self.resend(.copy, id, in: container, gmail: gmail)

        #expect(outcome == .sent(at: Self.later, to: ["booker@client.example"], copied: []))
        #expect(gmail.sent.first?.subject.hasPrefix("Copy: Invoice 1123") == true)
    }

    /// THE LAUNCH DAY BILLS NOTHING TWICE ON A REMINDER: the invoice is already out,
    /// so a reminder or a copy about work before launch day still goes (ovation#914).
    @Test("a reminder or a copy of a sent invoice dated before launch day still goes", arguments: [
        InvoiceMailKind.reminder, .copy,
    ])
    func aresendIsNotRefusedByLaunchDay(kind: InvoiceMailKind) async throws {
        for launch in [LaunchCutoff.confirmed(LaunchDay(dayKey: "2026-10-26")!), .notConfirmed] {
            let (container, id) = try Self.sent(paid: kind == .copy)
            let gmail = InvoiceSenderTests.FakeGmail()

            let outcome = await Self.resend(kind, id, in: container, gmail: gmail, launch: launch)

            #expect(outcome == .sent(at: Self.later, to: ["booker@client.example"], copied: []), "\(kind) under \(launch)")
        }
    }

    @Test("an invoice that was never sent is refused before Gmail is made ready", arguments: [
        InvoiceMailKind.reminder, .copy,
    ])
    func adraftIsRefused(kind: InvoiceMailKind) async throws {
        let (container, id) = try Self.sent(sent: false)
        let gmail = InvoiceSenderTests.FakeGmail()
        let readiness = InvoiceSenderTests.Readiness()

        let outcome = await Self.resend(kind, id, in: container, gmail: gmail, readiness: readiness)

        guard case .refused(let sentence) = outcome else { Issue.record("got \(outcome)"); return }
        #expect(sentence.contains("has not been sent"))
        #expect(gmail.sent.isEmpty)
        #expect(readiness.calls == 0, "a refusal made Gmail ready, which can open a browser")
        #expect(try Self.invoice(id, in: container).sentStatus == .notSent)
    }

    /// A CANCELLED INVOICE AND A DELETED ONE ARE DIFFERENT CAUSES (ovation#601, L11), so
    /// each says its own. A deleted invoice was a draft, so its closure is asked before
    /// whether it was sent, or it would be refused as never sent.
    @Test("a closed invoice is refused in the words of how it closed", arguments: [
        (InvoiceMailKind.reminder, "cancelled", true, "This invoice was canceled, so no reminder was sent."),
        (.copy, "cancelled", true, "This invoice was canceled, so no copy was sent."),
        (.reminder, "deleted", false, "This invoice was deleted, so no reminder was sent."),
        (.copy, "deleted", false, "This invoice was deleted, so no copy was sent."),
        (.reminder, "deleted", true, "This invoice was deleted, so no reminder was sent."),
    ])
    func aclosedInvoiceIsRefused(kind: InvoiceMailKind, closure: String, wasSent: Bool, expected: String)
        async throws {
        let (container, id) = try Self.sent(sent: wasSent)
        let context = ModelContext(container)
        let invoice = try #require(try context.fetch(FetchDescriptor<Invoice>()).first { $0.persistentModelID == id })
        let day = BusinessDate.stamping(Self.noon)
        invoice.closure = closure == "cancelled" ? .cancelled(on: day, reason: "called off")
                                                 : .deleted(on: day, reason: "never going to bill it")
        try context.save()
        let gmail = InvoiceSenderTests.FakeGmail()

        let outcome = await Self.resend(kind, id, in: container, gmail: gmail)

        #expect(outcome == .refused(expected))
        #expect(gmail.sent.isEmpty)
    }

    @Test("a reminder about an invoice whose total is below zero is refused as owing nothing")
    func noreminderForABelowZeroInvoice() async throws {
        let (container, id) = try Self.sent()
        let invoice = try #require(try container.mainContext.fetch(FetchDescriptor<Invoice>())
            .first { $0.persistentModelID == id })
        invoice.referralCredit = ReferralCredit(hours: Hours(whole: 40), at: Money(dollars: 250),
                                                earnedFrom: nil)
        try #require(invoice.total.price.map { $0 < .zero } == true, "the fixture no longer totals below zero")
        try container.mainContext.save()
        let gmail = InvoiceSenderTests.FakeGmail()

        let outcome = await Self.resend(.reminder, id, in: container, gmail: gmail)

        guard case .refused(let sentence) = outcome else {
            Issue.record("a reminder about an invoice below zero was not refused: \(outcome)")
            return
        }
        #expect(sentence == InvoiceMailKind.reminderOwesNothing)
        #expect(gmail.sent.isEmpty)
    }

    /// An invoice with no price owes an amount nobody knows, which is not nothing,
    /// however much money is on it.
    @Test("a reminder about an invoice with no price is not refused as owing nothing")
    func areminderForAnUnpricedInvoiceIsNotOwingNothing() throws {
        let (container, id) = try Self.sent()
        let context = container.mainContext
        let invoice = try #require(try context.fetch(FetchDescriptor<Invoice>())
            .first { $0.persistentModelID == id })
        for shoot in invoice.shoots {
            shoot.shotFrom = nil
            shoot.shotUntil = nil
        }
        for line in invoice.lineItems where line.shoot != nil { line.hours = nil }
        let day = try #require(invoice.invoiceDate)
        let payment = Payment(client: invoice.client, amount: Money(dollars: 5_000), method: .zelle, receivedOn: day)
        context.insert(payment)
        context.insert(PaymentAllocation(payment: payment, invoice: invoice, amount: Money(dollars: 5_000),
                                         allocatedOn: day, source: .recordedWithThePayment))
        try context.save()
        try #require(invoice.total == .notPricedYet)

        #expect(InvoiceMailKind.reminder.refusal(for: invoice) == nil)
    }

    @Test("a reminder about an invoice paid in full is refused")
    func noreminderForAPaidInvoice() async throws {
        let (container, id) = try Self.sent(paid: true)
        let gmail = InvoiceSenderTests.FakeGmail()

        let outcome = await Self.resend(.reminder, id, in: container, gmail: gmail)

        #expect(outcome == .refused(InvoiceMailKind.reminderPaidInFull))
        #expect(gmail.sent.isEmpty)
    }

    /// THE REVIEW GATE IS ASKED AGAIN AT THE PRESS (L567): Settings emptied of its
    /// payment instructions after the invoice was sent stops a reminder too, because the
    /// page it attaches would no longer say how to pay.
    @Test("the review gate refuses a reminder at the press, before Gmail is made ready")
    func thegateRefuses() async throws {
        let (container, id) = try Self.sent()
        let gmail = InvoiceSenderTests.FakeGmail()
        let readiness = InvoiceSenderTests.Readiness()
        let fixed = InvoiceFooter.fixed
        let emptied = InvoiceFooter(payment: "", note: fixed.note, contact: fixed.contact)

        let outcome = await Self.resend(.reminder, id, in: container, gmail: gmail,
                                        footer: emptied, readiness: readiness)

        #expect(outcome == .refused(ReviewGate.sentence(for: .paymentInstructionsNotSet)))
        #expect(gmail.sent.isEmpty)
        #expect(readiness.calls == 0)
    }

    /// The page attached must be the one the invoice was charged under, the first
    /// send's own rule (ovation#600): a page drawn under another tax status states a
    /// different bill from the one the client holds.
    @Test("a page drawn under a tax status the invoice was not charged under is refused")
    func achargedStatusMismatchRefuses() async throws {
        let (container, id) = try Self.sent()
        let gmail = InvoiceSenderTests.FakeGmail()
        let charged = try Self.invoice(id, in: container).taxStatusCharged
        let other: TaxStatus = charged == .exempt ? .notExempt : .exempt

        let outcome = await Self.resend(.reminder, id, in: container, gmail: gmail,
                                        chargedUnder: .some(other))

        #expect(outcome == .refused(InvoiceMail.taxStatusChanged))
        #expect(gmail.sent.isEmpty)
    }

    @Test("who it goes to changed after the sheet opened, so nothing goes")
    func achangedRecipientRefuses() async throws {
        let (container, id) = try Self.sent()
        let gmail = InvoiceSenderTests.FakeGmail()

        let outcome = await Self.resend(.reminder, id, in: container, gmail: gmail,
                                        approved: ["someone@else.example"])

        #expect(outcome == .refused(InvoiceMail.recipientsChanged))
        #expect(gmail.sent.isEmpty)
    }

    @Test("Gmail refusing says nothing went, and the invoice is still sent rather than a draft")
    func gmailRefuses() async throws {
        let (container, id) = try Self.sent()
        let gmail = InvoiceSenderTests.FakeGmail()
        gmail.answer = .refuses(GmailSendError.api("invalid recipient"))

        let outcome = await Self.resend(.reminder, id, in: container, gmail: gmail)

        guard case .refused(let sentence) = outcome else { Issue.record("got \(outcome)"); return }
        #expect(sentence.contains("Nothing was sent"))
        #expect(!sentence.contains("draft"), "a sent invoice is not a draft: \(sentence)")
        #expect(try Self.invoice(id, in: container).sentStatus == .sent(route: .ovationSentIt, at: Self.firstSent))
    }

    @Test("Gmail never answering cannot tell whether it went, and writes nothing")
    func gmailNeverAnswers() async throws {
        let (container, id) = try Self.sent()
        let gmail = InvoiceSenderTests.FakeGmail()
        gmail.answer = .neverAnswers(URLError(.timedOut))

        let outcome = await Self.resend(.reminder, id, in: container, gmail: gmail)

        guard case .couldNotTell(let sentence) = outcome else { Issue.record("got \(outcome)"); return }
        #expect(sentence.contains("Sent folder"))
        #expect(try Self.invoice(id, in: container).sentStatus == .sent(route: .ovationSentIt, at: Self.firstSent))
    }

    // MARK: the PDF a reminder or a copy carried is kept (ovation#949)

    @Test("a reminder or a copy keeps its PDF before Gmail, and its record names it with the page's figures",
          arguments: [InvoiceMailKind.reminder, .copy])
    func aresendKeepsItsPDF(kind: InvoiceMailKind) async throws {
        let (container, id) = try Self.sent()
        let documents = InvoiceSenderTests.ScratchDocuments()
        let page = Self.render()
        let expected = DocumentReference(relativePath: DocumentStore.path(for: page.sha256, extension: "pdf"),
                                         sha256: page.sha256, byteCount: page.bytes.count)
        let gmail = InvoiceSenderTests.FakeGmail()
        let keptWhileSending = InvoiceSenderTests.VerdictBox()
        gmail.whileSending = { [root = documents.root] in
            keptWhileSending.verdict = DocumentStore(root: root).verify(expected)
        }

        _ = await Self.resend(kind, id, in: container, gmail: gmail, documents: documents.root)

        #expect(keptWhileSending.verdict == .verified, "Gmail had the \(kind.noun) before its PDF was kept")
        let recorded = try #require(try Self.messages(id, in: container).first)
        #expect(recorded.document == expected)
        #expect(recorded.figures == InvoiceSenderTests.pageFigures)
        let attached = try #require(gmail.sent.first?.attachments.first)
        #expect(DocumentStore.hash(of: attached.data) == recorded.document?.sha256,
                "the PDF Gmail carried is not the one kept")
    }

    @Test("a reminder or a copy Gmail refused takes back the PDF kept for it, which no record names",
          arguments: [InvoiceMailKind.reminder, .copy])
    func arefusedResendTakesBackItsPDF(kind: InvoiceMailKind) async throws {
        let (container, id) = try Self.sent()
        let documents = InvoiceSenderTests.ScratchDocuments()
        let gmail = InvoiceSenderTests.FakeGmail()
        gmail.answer = .refuses(GmailSendError.api("invalid recipient"))

        let outcome = await Self.resend(kind, id, in: container, gmail: gmail, documents: documents.root)

        guard case .refused = outcome else { Issue.record("got \(outcome)"); return }
        #expect(try documents.store.allFiles().isEmpty, "the PDF outlived a \(kind.noun) that never went")
        #expect(try Self.messages(id, in: container).isEmpty)
    }

    @Test("a reminder or a copy whose PDF cannot be kept refuses before Gmail, and records nothing",
          arguments: [InvoiceMailKind.reminder, .copy])
    func aresendWhosePDFCannotBeKeptRefuses(kind: InvoiceMailKind) async throws {
        let (container, id) = try Self.sent()
        let unwritable = try InvoiceSenderTests.UnwritableDocuments()
        let gmail = InvoiceSenderTests.FakeGmail()

        let outcome = await Self.resend(kind, id, in: container, gmail: gmail, documents: unwritable.file)

        guard case .refused(let sentence) = outcome else { Issue.record("got \(outcome)"); return }
        #expect(sentence.hasPrefix("Ovation could not keep a copy of this PDF ("), "said: \(sentence)")
        #expect(gmail.sent.isEmpty, "Gmail was asked with no PDF kept")
        #expect(try ModelContext(container).fetch(FetchDescriptor<SentMessage>()).isEmpty)
    }

    /// The reminder went and its confirm could not be saved, so the row written before
    /// Gmail was asked stays unconfirmed and still names the PDF (ovation#1150).
    @Test("a reminder that went but could not be confirmed leaves its row unconfirmed, still naming its kept PDF")
    func anunrecordedResendLeavesItsPDFNamed() async throws {
        let (container, id) = try Self.sent()
        let documents = InvoiceSenderTests.ScratchDocuments()
        let page = Self.render()

        _ = await Self.resend(.reminder, id, in: container, gmail: InvoiceSenderTests.FakeGmail(),
                              saveRecord: Self.failingSave, documents: documents.root)

        let rows = try SentMessages.everyRow(in: ModelContext(container))
        #expect(rows.map(\.isConfirmed) == [false])
        #expect(rows.first?.document?.relativePath == DocumentStore.path(for: page.sha256, extension: "pdf"))
        #expect(try documents.store.unreferencedFiles(given: rows.compactMap(\.document)).isEmpty)
    }

    // MARK: the reviewer and the sheet

    private static func reviewer(_ container: ModelContainer, gmail: InvoiceSenderTests.FakeGmail = .init(),
                                 settings: URL?,
                                 sentMatch: SentMatchPasses = .nonePassed,
                                 saveRecord: InvoiceSender.RecordSave? = nil)
        -> InvoiceReviewer {
        let noon = Self.noon
        return InvoiceReviewer(container: container, footer: { .fixed }, launch: { .beforeAnyFixture }, foundNotRecorded: { _, _ in nil },
                               sentMatch: sentMatch, settingsFile: settings,
                               makeSender: { _, _ in .success(SendingRoute(sender: gmail, ready: { nil })) },
                               loadSignature: SignatureFixtures.loads,
                               documentsRoot: InvoiceSenderTests.sharedDocuments.root,
                               clock: { noon }, saveRecord: saveRecord)
    }

    @Test("Remind opens the sheet on a reminder: its subject and message, no number taken")
    func remindOpensAReminder() async throws {
        let (container, id) = try Self.sent()

        let review = try await Self.reviewer(container, settings: try Self.settingsFile())
            .open(id, as: .reminder).get()

        #expect(review.kind == .reminder)
        #expect(review.subject.hasPrefix("Reminder: Invoice 1123"))
        #expect(review.message.contains("$272.19"))
        #expect(review.message.contains("still outstanding"))
        #expect(review.numberTakenHere == nil)
        #expect(review.goingTo == ["booker@client.example"])
    }

    @Test("sending the reminder from the sheet says sent, to whom, and leaves the invoice as it was")
    func thesheetSendsTheReminder() async throws {
        let (container, id) = try Self.sent()
        let gmail = InvoiceSenderTests.FakeGmail()
        let reviewer = Self.reviewer(container, gmail: gmail, settings: try Self.settingsFile())
        let review = try await reviewer.open(id, as: .reminder).get()

        await review.send()
        await reviewer.close(review)

        #expect(review.state == .sent(at: Self.noon, to: ["booker@client.example"], copied: []))
        #expect(gmail.sent.first?.body == review.message)
        let after = try Self.invoice(id, in: container)
        #expect(after.number == 1_123)
        #expect(after.sentStatus == .sent(route: .ovationSentIt, at: Self.firstSent))
    }

    /// ovation#46, R6. While a correction waits, a reminder or a copy is drawn from
    /// the invoice the client has, so its page, its message and the figures recorded
    /// for it are the ones the client was told, never the correction's.
    @Test("a reminder or a copy sent while a correction waits says the figures the client has", arguments: [
        InvoiceMailKind.reminder, .copy,
    ])
    func awaitingCorrectionIsNeverWhatIsSent(kind: InvoiceMailKind) async throws {
        let (container, id) = try Self.sent(paid: kind == .copy)
        let settings = try Self.settingsFile()
        let told = try await Self.reviewer(container, settings: settings).open(id, as: kind).get()
        let toldTotal = try Self.invoice(id, in: container).total
        let corrector = InvoiceCorrector(modelContainer: container)
        try await corrector.open(id, on: .stamping(Self.noon))
        try await corrector.change(id) { charges in
            var changed = charges
            changed.lines = changed.lines.map { line in
                var raised = line
                raised.unitAmount = line.unitAmount + Money(dollars: 100)
                return raised
            }
            return changed
        }
        let waiting = try #require(try Self.invoice(id, in: container).correction)
        #expect(waiting.charges.pricing.total != toldTotal, "the correction charges the same, so this tests nothing")

        let gmail = InvoiceSenderTests.FakeGmail()
        let reviewer = Self.reviewer(container, gmail: gmail, settings: settings)
        let review = try await reviewer.open(id, as: kind).get()
        await review.send()

        #expect(review.message == told.message)
        #expect(review.subject == told.subject)
        let recorded = try #require(try Self.messages(id, in: container).last)
        #expect(recorded.kind == SentMessageKind(kind))
        #expect(recorded.figures.map { InvoiceAmount.priced($0.total) } == toldTotal, "the message went out saying the correction's total")
        #expect(try Self.invoice(id, in: container).total == toldTotal)
    }

    @Test("Remind on an invoice that was never sent does not open, and says why", arguments: [
        InvoiceMailKind.reminder, .copy,
    ])
    func resendingADraftDoesNotOpen(kind: InvoiceMailKind) async throws {
        let (container, id) = try Self.sent(sent: false)

        let opened = await Self.reviewer(container, settings: try Self.settingsFile()).open(id, as: kind)

        guard case .failure(let refusal) = opened else { Issue.record("it opened"); return }
        #expect(refusal.sentence.contains("has not been sent"))
        #expect(try Self.invoice(id, in: container).number == 1_123)
    }

    @Test("a copy of a paid invoice says it was paid and carries no due date warning")
    func acopySaysPaid() async throws {
        let (container, id) = try Self.sent(paid: true)

        let review = try await Self.reviewer(container, settings: try Self.settingsFile())
            .open(id, as: .copy).get()

        #expect(review.subject.hasPrefix("Copy: Invoice 1123"))
        #expect(review.message.contains("was paid"))
        #expect(review.presenter.dueDateWarning == nil, "a paid invoice is not late")
    }

    @Test("a copy of a sent invoice that came to $0.00 with no money on it carries no due date warning, though its due date has passed")
    func acopyOfAnInvoiceOwingNothingHasNoBand() async throws {
        let (container, id) = try Self.sent()
        let invoice = try #require(try container.mainContext.fetch(FetchDescriptor<Invoice>()).first)
        invoice.discount = Discount(percentBasisPoints: 10_000)
        try container.mainContext.save()
        try #require(invoice.total.price == .zero && invoice.amountPaid == .zero && !invoice.isPaidInFull,
                     "the fixture does not come to $0.00 with no money on it")
        let due = try #require(invoice.dueDate)
        let dueStart = try #require(BusinessCalendar.startOfDay(forDayKey: due.dayKey))
        try #require(BusinessCalendar.dayNumber(for: Self.noon) > BusinessCalendar.dayNumber(for: dueStart),
                     "the fixture is not past its due date")

        let review = try await Self.reviewer(container, settings: try Self.settingsFile())
            .open(id, as: .copy).get()

        #expect(try review.presenter.rendered().figures.owed == .zero)
        #expect(review.presenter.dueDateWarning == nil)
    }

    @Test("a reminder Gmail never answered offers no Mark unsent, because the first send is not in question")
    func noMarkUnsentOnAReminder() async throws {
        let (container, id) = try Self.sent()
        let gmail = InvoiceSenderTests.FakeGmail()
        gmail.answer = .neverAnswers(URLError(.timedOut))
        let review = try await Self.reviewer(container, gmail: gmail, settings: try Self.settingsFile())
            .open(id, as: .reminder).get()
        await review.send()
        guard case .couldNotTell = review.state else { Issue.record("got \(review.state)"); return }

        #expect(!review.offersMarkUnsent)
        await review.markNotSent()

        guard case .couldNotTell = review.state else { Issue.record("Mark unsent acted on a reminder"); return }
        #expect(try Self.invoice(id, in: container).sentStatus == .sent(route: .ovationSentIt, at: Self.firstSent))
    }

    // MARK: each one recorded, and a reminder threaded (ovation#596)

    private static func messages(_ id: PersistentIdentifier, in container: ModelContainer) throws -> [SentMessage] {
        try Self.invoice(id, in: container).orderedSentMessages
    }

    /// The send that issued the invoice, recorded as the first send records it.
    private static func recordIssuingSend(_ id: PersistentIdentifier, in container: ModelContainer,
                                          thread: String? = "thread-first",
                                          messageID: String? = "<first@messages.example>",
                                          subject: String? = asItWent) throws {
        let context = ModelContext(container)
        let invoice = try #require(try context.fetch(FetchDescriptor<Invoice>()).first { $0.persistentModelID == id })
        let issuing = SentMessage(kind: .invoice, recipients: ["booker@client.example"], copied: [], sentAt: firstSent,
                                  subject: subject, gmailThreadID: thread, messageID: messageID, gmailMessageID: nil,
                                  document: nil, figures: nil)
        context.insert(issuing)
        issuing.invoice = invoice
        try context.save()
    }

    /// The first send's subject AS RECORDED, deliberately unlike what composing it
    /// today would give, so a reminder that re-composed its subject would not match.
    private static let asItWent = "Invoice 1123, Autumn Evensong (as it went)"

    /// Dan, 2026-09-28: a reminder's subject is "Re: " and the original send's subject
    /// exactly, so Gmail files it in the original thread, whose subject must match.
    @Test("a reminder's subject is Re: and the first send's recorded subject exactly, and is recorded")
    func areminderSubjectIsAReply() async throws {
        let (container, id) = try Self.sent()
        try Self.recordIssuingSend(id, in: container)
        let gmail = InvoiceSenderTests.FakeGmail()

        _ = await Self.resend(.reminder, id, in: container, gmail: gmail)

        #expect(gmail.sent.first?.subject == "Re: " + Self.asItWent)
        #expect(try Self.messages(id, in: container).last?.subject == "Re: " + Self.asItWent)
    }

    @Test("Remind opens the sheet on the subject the reminder will be sent under")
    func thesheetShowsTheReplySubject() async throws {
        let (container, id) = try Self.sent()
        try Self.recordIssuingSend(id, in: container)

        let review = try await Self.reviewer(container, settings: try Self.settingsFile())
            .open(id, as: .reminder).get()

        #expect(review.subject == "Re: " + Self.asItWent)
    }

    @Test("with no recorded first send, a reminder keeps its own subject, since there is no thread to join")
    func areminderWithNoRecordKeepsItsSubject() {
        #expect(InvoiceMailKind.reminder.subject(number: 1_123, shoots: ["Autumn Evensong"], onto: nil)
                    == "Reminder: Invoice 1123, Autumn Evensong")
    }

    @Test("a reminder or a copy Gmail accepted is recorded, with who it went to and what Gmail reported",
          arguments: [InvoiceMailKind.reminder, .copy])
    func aresendIsRecorded(kind: InvoiceMailKind) async throws {
        let (container, id) = try Self.sent()
        let gmail = InvoiceSenderTests.FakeGmail()
        gmail.receipt = SentReceipt(threadId: "thread-2", messageID: "<second@messages.example>")

        _ = await Self.resend(kind, id, in: container, gmail: gmail)

        let recorded = try Self.messages(id, in: container)
        #expect(recorded.map(\.kind) == [SentMessageKind(kind)])
        #expect(recorded.first?.recipients == ["booker@client.example"])
        #expect(recorded.first?.sentAt == Self.later)
        #expect(recorded.first?.gmailThreadID == "thread-2")
        #expect(recorded.first?.messageID == "<second@messages.example>")
        #expect(try Self.invoice(id, in: container).sentStatus == .sent(route: .ovationSentIt, at: Self.firstSent),
                "recording the reminder does not move the send that issued the invoice")
    }

    @Test("a reminder Gmail refused or never answered records nothing", arguments: ["refused", "unanswered"])
    func anunacceptedResendRecordsNothing(answer: String) async throws {
        let (container, id) = try Self.sent()
        let gmail = InvoiceSenderTests.FakeGmail()
        gmail.answer = answer == "refused" ? .refuses(GmailSendError.api("quota"))
                                           : .neverAnswers(URLError(.timedOut))

        _ = await Self.resend(.reminder, id, in: container, gmail: gmail)

        #expect(try Self.messages(id, in: container).isEmpty)
    }

    /// A REMINDER REPLIES ONTO THE SEND THAT ISSUED THE INVOICE, by the thread and the
    /// Message-ID Gmail reported for it, so the client sees one conversation.
    @Test("a reminder replies onto the thread and Message-ID the invoice's own send recorded")
    func areminderIsThreaded() async throws {
        let (container, id) = try Self.sent()
        try Self.recordIssuingSend(id, in: container)
        let gmail = InvoiceSenderTests.FakeGmail()

        _ = await Self.resend(.reminder, id, in: container, gmail: gmail)

        let mail = try #require(gmail.sent.first)
        #expect(mail.threadId == "thread-first")
        #expect(mail.inReplyTo == "<first@messages.example>")
        #expect(mail.references == "<first@messages.example>")
    }

    /// The correction applied after the first send, recorded as its send records it.
    private static func recordAppliedCorrection(_ id: PersistentIdentifier, in container: ModelContainer) throws {
        let context = ModelContext(container)
        let invoice = try #require(try context.fetch(FetchDescriptor<Invoice>()).first { $0.persistentModelID == id })
        let corrected = SentMessage(kind: .correction, recipients: ["booker@client.example"], copied: [],
                                    sentAt: firstSent.addingTimeInterval(3_600),
                                    subject: correctedAsItWent, gmailThreadID: "thread-corrected",
                                    messageID: "<corrected@messages.example>", gmailMessageID: nil, document: nil, figures: nil)
        corrected.establishedBy = .gmailAccepted
        corrected.appliedAt = firstSent.addingTimeInterval(3_600)
        context.insert(corrected)
        corrected.invoice = invoice
        try context.save()
    }

    private static let correctedAsItWent = "Corrected invoice 1123, Autumn Evensong (as it went)"

    /// ovation#1003. The client holds the corrected version, so a reminder is about it.
    @Test("a reminder after a correction replies onto the corrected email's thread, Message-ID and subject")
    func areminderAfterACorrectionRepliesOntoIt() async throws {
        let (container, id) = try Self.sent()
        try Self.recordIssuingSend(id, in: container)
        try Self.recordAppliedCorrection(id, in: container)
        let gmail = InvoiceSenderTests.FakeGmail()

        _ = await Self.resend(.reminder, id, in: container, gmail: gmail)

        let mail = try #require(gmail.sent.first)
        #expect(mail.threadId == "thread-corrected")
        #expect(mail.inReplyTo == "<corrected@messages.example>")
        #expect(mail.references == "<corrected@messages.example>")
        #expect(mail.subject == "Re: " + Self.correctedAsItWent)

        let review = try await Self.reviewer(container, settings: try Self.settingsFile())
            .open(id, as: .reminder).get()
        #expect(review.subject == "Re: " + Self.correctedAsItWent, "the sheet shows another subject than the one sent")
    }

    @Test("a copy starts its own thread, even where the invoice's send was recorded")
    func acopyIsNotThreaded() async throws {
        let (container, id) = try Self.sent(paid: true)
        try Self.recordIssuingSend(id, in: container)
        let gmail = InvoiceSenderTests.FakeGmail()

        _ = await Self.resend(.copy, id, in: container, gmail: gmail)

        let mail = try #require(gmail.sent.first)
        #expect(mail.threadId == nil)
        #expect(mail.inReplyTo == nil)
        #expect(mail.subject.hasPrefix("Copy: Invoice 1123"), "a copy keeps its own subject")
    }

    /// AN INVOICE SENT BEFORE SENDS WERE RECORDED HAS NO THREAD TO REPLY ONTO, and none
    /// is guessed; nor does a recorded send whose Message-ID Gmail did not report.
    @Test("a reminder with no recorded thread to reply onto starts its own", arguments: ["no record", "no message id"])
    func areminderWithNothingToReplyOnto(situation what: String) async throws {
        let (container, id) = try Self.sent()
        if what == "no message id" { try Self.recordIssuingSend(id, in: container, messageID: nil) }
        let gmail = InvoiceSenderTests.FakeGmail()

        let outcome = await Self.resend(.reminder, id, in: container, gmail: gmail)

        #expect(outcome == .sent(at: Self.later, to: ["booker@client.example"], copied: []))
        let mail = try #require(gmail.sent.first)
        #expect(mail.threadId == nil)
        #expect(mail.inReplyTo == nil)
        #expect(mail.references == nil)
    }

    /// A save that fails as a full disk would, so the path that says a reminder went
    /// but was not recorded runs rather than only its sentence (ovation#608, L1).
    private struct DiskFull: LocalizedError {
        var errorDescription: String? { "the disk is full" }
    }
    private static let failingSave: InvoiceSender.RecordSave = { _ in throw DiskFull() }

    @Test("a reminder or a copy that went but could not be recorded says so, still reads as sent, and counts nothing",
          arguments: [InvoiceMailKind.reminder, .copy])
    func anunrecordedResendIsSaid(kind: InvoiceMailKind) async throws {
        let (container, id) = try Self.sent()
        let gmail = InvoiceSenderTests.FakeGmail()

        let outcome = await Self.resend(kind, id, in: container, gmail: gmail,
                                        copying: ["bookkeeper@client.example"], saveRecord: Self.failingSave)

        #expect(outcome == .sent(at: Self.later, to: ["booker@client.example"], copied: ["bookkeeper@client.example"],
                                 notRecorded: InvoiceMail.notRecordedYet(kind.noun, "the disk is full", isLookedFor: true)))
        #expect(gmail.sent.count == 1, "it went, whatever happened to its record")
        #expect(try Self.messages(id, in: container).isEmpty)
        #expect(try ModelContext(container).fetch(FetchDescriptor<SentMessage>()).map(\.isConfirmed) == [false],
                "the row written before Gmail was asked was lost, or counted as confirmed")
        #expect(try Self.invoice(id, in: container).sentStatus == .sent(route: .ovationSentIt, at: Self.firstSent))
    }

    /// ovation#70. The invoice can go while Gmail has the message: a QuickBooks
    /// import revert removes it. The reminder went, and there is nothing left to
    /// record it against, which is said as exactly that.
    @Test("a reminder whose invoice was removed while it went says so, and records nothing")
    func aremovedInvoiceIsSaid() async throws {
        let (container, id) = try Self.sent()
        let gmail = InvoiceSenderTests.FakeGmail()
        gmail.whileSending = {
            let context = ModelContext(container)
            if let invoice = try? context.fetch(FetchDescriptor<Invoice>()).first(where: { $0.persistentModelID == id }) {
                context.delete(invoice)
                try? context.save()
            }
        }

        let outcome = await Self.resend(.reminder, id, in: container, gmail: gmail,
                                        copying: ["bookkeeper@client.example"])

        #expect(outcome == .sent(at: Self.later, to: ["booker@client.example"], copied: ["bookkeeper@client.example"],
                                 notRecorded: InvoiceMail.notRecorded("reminder", "the invoice was removed while it was going")))
        #expect(try ModelContext(container).fetch(FetchDescriptor<SentMessage>()).isEmpty,
                "a record was saved against an invoice that is gone")
    }

    /// AND A READ THAT FAILED IS NOT AN INVOICE THAT IS GONE (L11): the reason it
    /// gives is the failure, never a removal nothing measured.
    @Test("a reminder whose invoice could not be read back says the read failed, not that it was removed")
    func afailedReadIsNotARemoval() async throws {
        let (container, id) = try Self.sent()
        let gmail = InvoiceSenderTests.FakeGmail()

        let outcome = await Self.resend(.reminder, id, in: container, gmail: gmail,
                                        copying: ["bookkeeper@client.example"],
                                        findTarget: { _, _ in throw DiskFull() })

        #expect(outcome == .sent(at: Self.later, to: ["booker@client.example"], copied: ["bookkeeper@client.example"],
                                 notRecorded: InvoiceMail.notRecordedYet(
                                    "reminder", "Ovation could not read the invoice back: the disk is full", isLookedFor: true)))
        #expect(try Self.invoice(id, in: container).orderedSentMessages.isEmpty)
    }

    /// THE FAILED RECORD IS ROLLED BACK, not merely left unsaved: the same sender's next
    /// save would otherwise write it alongside its own, and the history would list a
    /// reminder under the time the failed one went as well as the one that was saved.
    @Test("the next reminder's save does not carry the one whose record failed")
    func afailedRecordIsNotSavedByTheNext() async throws {
        let (container, id) = try Self.sent()
        let sender = InvoiceSender(modelContainer: container)
        let gmail = InvoiceSenderTests.FakeGmail()

        _ = await Self.resend(.reminder, id, in: container, gmail: gmail, sender: sender,
                              saveRecord: Self.failingSave)
        gmail.receipt = SentReceipt(threadId: "thread-2", messageID: "<second@messages.example>")
        let second = await Self.resend(.reminder, id, in: container, gmail: gmail, sender: sender)

        #expect(second == .sent(at: Self.later, to: ["booker@client.example"], copied: []))
        let recorded = try Self.messages(id, in: container)
        #expect(recorded.map(\.messageID) == ["<second@messages.example>"])
    }

    @Test("the sheet says a reminder went and that its record could not be kept")
    func thesheetSaysItWasNotRecorded() async throws {
        let (container, id) = try Self.sent()
        let reviewer = Self.reviewer(container, settings: try Self.settingsFile(), sentMatch: .allPassed,
                                     saveRecord: Self.failingSave)
        let review = try await reviewer.open(id, as: .reminder).get()

        await review.send()

        #expect(review.state == .sent(at: Self.noon, to: ["booker@client.example"], copied: [],
                                      notRecorded: InvoiceMail.notRecordedYet("reminder", "the disk is full", isLookedFor: true)))
    }

    @Test("a reminder or a copy sent before its kind has a pass from the probe promises no look, and one sent after it does",
          arguments: InvoiceMailKind.allCases)
    func anunrecordedResendNobodyLooksFor(kind: InvoiceMailKind) async throws {
        let (container, id) = try Self.sent()
        let throwaway = try ThrowawayDefaults()
        let probePass = SentMatchProbePass(defaults: throwaway.defaults)
        for other in SentMatchKind.allCases where other != kind.lookedForAs {
            probePass.record(other, met: other.requiredMarks, at: Self.noon)
        }
        let reviewer = Self.reviewer(container, settings: try Self.settingsFile(), sentMatch: SentMatchPasses(probePass),
                                     saveRecord: Self.failingSave)
        func said() async throws -> ReviewSendState {
            let review = try await reviewer.open(id, as: kind).get()
            await review.send()
            return review.state
        }

        #expect(try await said() == .sent(at: Self.noon, to: ["booker@client.example"], copied: [], notRecorded:
            "Ovation could not add this \(kind.noun) to the invoice's history yet (the disk is full). Ovation cannot look "
                + "for it in Gmail's Sent folder yet. Check Gmail's Sent folder yourself."))

        probePass.record(kind.lookedForAs, met: kind.lookedForAs.requiredMarks, at: Self.noon)
        #expect(try await said() == .sent(at: Self.noon, to: ["booker@client.example"], copied: [], notRecorded:
            InvoiceMail.notRecordedYet(kind.noun, "the disk is full", isLookedFor: true)))
    }

    enum NotLookedFor: String, CaseIterable, CustomTestStringConvertible {
        case numberShared, amessageNearbyHasNoID
        var testDescription: String { rawValue }
    }

    @Test("a reminder or a copy the hourly look skips, for a number two open invoices carry or a message nearby with no id, promises no look",
          arguments: InvoiceMailKind.allCases, NotLookedFor.allCases)
    func anunrecordedResendTheLookSkips(kind: InvoiceMailKind, because reason: NotLookedFor) async throws {
        let (container, id) = try Self.sent()
        let context = ModelContext(container)
        let invoice = try #require(try context.fetch(FetchDescriptor<Invoice>()).first)
        let lookForIt: () -> Void
        switch reason {
        case .numberShared:
            let other = Invoice(client: invoice.client, kind: .photography, invoiceDate: invoice.invoiceDate,
                                hourlyRate: invoice.hourlyRate, taxRate: invoice.taxRate, createdOn: nil)
            context.insert(other)
            other.number = invoice.number
            lookForIt = { other.number = 1_124 }
        case .amessageNearbyHasNoID:
            let nameless = SentMessage(kind: SentMessageKind(kind), recipients: ["booker@client.example"], copied: [], sentAt: Self.noon,
                                       subject: nil, gmailThreadID: nil, messageID: nil, gmailMessageID: nil,
                                       document: nil, figures: nil)
            nameless.establishedBy = .gmailAccepted
            context.insert(nameless)
            nameless.invoice = invoice
            lookForIt = { nameless.gmailMessageID = "gm-told-apart" }
        }
        try context.save()
        let reviewer = Self.reviewer(container, settings: try Self.settingsFile(), sentMatch: .allPassed,
                                     saveRecord: Self.failingSave)
        func said() async throws -> ReviewSendState {
            let review = try await reviewer.open(id, as: kind).get()
            await review.send()
            return review.state
        }

        #expect(try await said() == .sent(at: Self.noon, to: ["booker@client.example"], copied: [], notRecorded:
            InvoiceMail.notRecordedYet(kind.noun, "the disk is full", isLookedFor: false)))

        lookForIt()
        try context.save()
        #expect(try await said() == .sent(at: Self.noon, to: ["booker@client.example"], copied: [], notRecorded:
            InvoiceMail.notRecordedYet(kind.noun, "the disk is full", isLookedFor: true)))
    }

    @Test("the sentence for a reminder that went but could not be recorded, word for word")
    func thenotRecordedSentence() {
        #expect(InvoiceMail.notRecorded("reminder", "the disk is full")
                    == "Ovation could not add this reminder to the invoice's history (the disk is full), so the history will not show it.")
    }

    @Test("the sentence for a reminder that went and whose record the hourly look can still add, word for word")
    func thenotRecordedYetSentence() {
        #expect(InvoiceMail.notRecordedYet("reminder", "the disk is full", isLookedFor: true)
                    == "Ovation could not add this reminder to the invoice's history yet (the disk is full). It will add it if its hourly look in Gmail's Sent folder finds it.")
    }

    // MARK: the words

    @Test("the reminder and the copy say what was sent, never that it was recorded against the invoice")
    func theoutcomeLines() {
        #expect(InvoiceMailKind.reminder.sentLine(time: "3:04 PM", to: ["a@b.example"], copied: [])
                    == "Reminder sent at 3:04 PM to a@b.example.")
        #expect(InvoiceMailKind.copy.sentLine(time: "3:04 PM", to: ["a@b.example"], copied: [])
                    == "Copy sent at 3:04 PM to a@b.example.")
    }

    @Test("the reminder's and the copy's messages, word for word, owed their cold read (PRD 41a)")
    func themessages() {
        #expect(InvoiceMail.reminderMessage(amountDue: "$272.19", dueLine: "by November 8, 2026",
                                            shoots: ["Autumn Evensong"], signedBy: "Dan Wright")
                    == "Hello,\n\nA reminder about the invoice for Autumn Evensong, attached again here. "
                    + "$272.19 is still outstanding, and was due by November 8, 2026.\n\nThank you,\nDan")
        #expect(InvoiceMail.copyMessage(amountDue: "$272.19", dueLine: "paid November 11, 2026",
                                        paidInFull: true, shoots: ["Autumn Evensong"], signedBy: "Dan Wright")
                    == "Hello,\n\nA copy of the invoice for Autumn Evensong is attached. "
                    + "It came to $272.19 and was paid November 11, 2026.\n\nThank you,\nDan")
    }

    // MARK: the foot

    @Test("the foot offers Remind beside Record a payment, and Send a copy beside Paid in full")
    func thefoot() throws {
        let today = BusinessDate.stamping(Self.noon)
        let (owedContainer, owedID) = try Self.sent()
        let owed = InvoiceScreenPresenter(invoice: try Self.invoice(owedID, in: owedContainer),
                                          footer: .fixed, launch: .beforeAnyFixture, today: today, documentsRoot: nil)
        #expect(owed.footAction == .recordPayment)
        #expect(owed.footSecond == .reminder)

        let (paidContainer, paidID) = try Self.sent(paid: true)
        let paid = InvoiceScreenPresenter(invoice: try Self.invoice(paidID, in: paidContainer),
                                          footer: .fixed, launch: .beforeAnyFixture, today: today, documentsRoot: nil)
        #expect(paid.footAction == .paidInFull)
        #expect(paid.footSecond == .copy)

        let (draftContainer, draftID) = try Self.sent(sent: false)
        let draft = InvoiceScreenPresenter(invoice: try Self.invoice(draftID, in: draftContainer),
                                           footer: .fixed, launch: .beforeAnyFixture, today: today, documentsRoot: nil)
        #expect(draft.footSecond == nil)
    }

    /// Held money counts as paid: `amountPaid` reads every standing allocation, held
    /// money included, so an invoice settled wholly by what the client was holding is
    /// paid in full and offers Send a copy (L16).
    @Test("an invoice settled wholly by held money is paid in full and offers Send a copy")
    func settledByHeldMoney() throws {
        let (container, id) = try Self.sent()
        let context = container.mainContext
        let invoice = try #require(try context.fetch(FetchDescriptor<Invoice>())
            .first { $0.persistentModelID == id })
        let day = BusinessDate.stamping(Self.noon)
        let deposit = Payment(client: invoice.client, amount: try #require(invoice.total.price), method: .zelle,
                              receivedOn: BusinessDate.stamping(Self.firstSent))
        context.insert(deposit)
        context.insert(PaymentAllocation(payment: deposit, invoice: invoice, amount: try #require(invoice.total.price),
                                         allocatedOn: day, source: .heldMoney))
        try context.save()

        #expect(invoice.isPaidInFull)
        let presenter = InvoiceScreenPresenter(invoice: invoice, footer: .fixed, launch: .beforeAnyFixture, today: day, documentsRoot: nil)
        #expect(presenter.footAction == .paidInFull)
        #expect(presenter.footSecond == .copy)
    }

    @Test("the words on the foot are the design record's")
    func thewords() {
        #expect(InvoiceMailKind.reminder.footWord == "Remind")
        #expect(InvoiceMailKind.copy.footWord == "Send a copy")
    }
}
