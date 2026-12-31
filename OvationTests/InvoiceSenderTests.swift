import BackstageGoogle
import Foundation
import SwiftData
import Testing

/// ovation#42. Ovation's own send: everything answerable is answered first, then the
/// attempt is written, then Gmail is asked, then the answer is recorded BY ITS CLASS.
///
/// THE ORDER IS THE SAFETY. The attempt is written before the call because an invoice
/// left `notSent` across it let a timeout hand its number back, and the next review
/// issued that number to an invoice a client may already hold (ovation#460). And every
/// refusal comes BEFORE the write, so an ordinary refusal leaves nothing behind for a
/// person to clear (L667).
///
/// GMAIL IS A STAND IN in every case here, recording what it was handed, so nothing in
/// this suite can reach a real mailbox (L2).
@MainActor
struct InvoiceSenderTests {

    private static let noon = Date(timeIntervalSince1970: 1_794_531_600)
    private static let later = noon.addingTimeInterval(4)
    private static let settings = SendingSettings(fromName: "Dan Wright", fromEmail: "dan@studio.example",
                                                  destination: .clients)
    private static let footer = InvoiceFooter.fixed

    /// A stand in for Gmail: what it was handed, and how it answers.
    final class FakeGmail: MailSender, @unchecked Sendable {
        enum Answer { case accepts, refuses(Error), neverAnswers(Error) }
        var answer: Answer = .accepts
        private(set) var sent: [OutgoingMail] = []
        var limit = GmailSendLimits.maxRequestBytes
        /// What Gmail reports on an accepted send: the thread and the Message-ID it
        /// stamped, which Ovation records as reported (L127).
        var receipt = SentReceipt(threadId: "thread-1", messageID: "<first@messages.example>")

        /// Runs while the message is with Gmail, which is where a case puts whatever
        /// happens to the store in the time a real send takes (ovation#70).
        var whileSending: (@Sendable () -> Void)?

        func send(_ mail: OutgoingMail) async throws -> SentReceipt {
            sent.append(mail)
            whileSending?()
            switch answer {
            case .accepts: return receipt
            case .refuses(let error), .neverAnswers(let error): throw error
            }
        }

        func measure(_ mail: OutgoingMail) throws -> MailSizeMeasurement {
            MailSizeMeasurement(encodedBytes: mail.attachments.reduce(0) { $0 + $1.data.count }, limitBytes: limit)
        }
    }

    /// The figures the stand in page says, unlike any invoice's own, so a send that
    /// recorded the invoice's figures in place of the page's would not match.
    static let pageFigures = SentFigures(total: Money(cents: 40_828), tax: Money(cents: 3_328),
                                         discount: .zero, paid: Money(dollars: 100), owed: Money(cents: 30_828),
                                         chargedUnder: .notExempt, taxRate: TaxRate(thousandthsOfAPercent: 8_875))

    private static func render() -> (bytes: Data, sha256: String) {
        let bytes = Data("%PDF-1.7 the one render".utf8)
        return (bytes, DocumentStore.hash(of: bytes))
    }

    /// The render as the review sheet would have taken it: under the tax status the
    /// invoice is charged under in the store right now.
    private static func renderAsStored(_ id: PersistentIdentifier, in container: ModelContainer) -> RenderedInvoice {
        (try? .standIn(for: id, in: container, bytes: render().bytes, footer: footer))
            ?? RenderedInvoice(bytes: render().bytes, sha256: render().sha256, fingerprint: "no page",
                               chargedUnder: nil, figures: pageFigures)
    }

    /// A numbered draft that nothing refuses, built the way ReviewGate's suite builds one.
    private static func draft(number: Int64? = 1_123,
                              in given: ModelContainer? = nil) throws -> (ModelContainer, PersistentIdentifier) {
        let container = try given ?? OvationSchema.container(inMemory: true)
        let context = ModelContext(container)
        let invoice = try InvoiceFixtures.invoice("Ordinary", in: context)
        invoice.client?.setEmail("booker@client.example")
        invoice.number = number
        invoice.recordSendState(.notSent)
        for shoot in invoice.shoots {
            shoot.shotFrom = ClockTime("19:00")
            shoot.shotUntil = ClockTime("20:00")
        }
        try context.save()
        return (container, invoice.persistentModelID)
    }

    private static func status(_ id: PersistentIdentifier, in container: ModelContainer) throws -> SentStatus {
        try #require(try ModelContext(container).fetch(FetchDescriptor<Invoice>())
            .first { $0.persistentModelID == id }).sentStatus
    }

    private static func send(_ id: PersistentIdentifier, in container: ModelContainer, gmail: FakeGmail,
                             settings: SendingSettings = settings,
                             message: String = "Hello,\n\nThe invoice is attached.\n\nThank you,\nDan",
                             approved: [String]? = nil, readiness: Readiness = .init(),
                             rendered: RenderedInvoice? = nil,
                             launch: LaunchCutoff = .beforeAnyFixture,
                             documents: URL? = sharedDocuments.root)
    async -> InvoiceSendOutcome {
        let answeredAt = later
        // WHAT THE SHEET SHOWED, by default exactly who this settings file sends to.
        let shown = approved ?? settings.destination.recipients(forClient: ["booker@client.example"])
        return await InvoiceSender(modelContainer: container).send(
            id, render: rendered ?? renderAsStored(id, in: container), message: message, settings: settings, footer: footer,
            launch: launch, approvedRecipients: shown,
            copying: [], approvedCopied: [], foundNotRecorded: { _, _ in nil }, through: readiness.route(gmail),
            keepingIn: documents, clock: { answeredAt })
    }

    /// The folder every case that is not about keeping the PDF sends into. One render's
    /// bytes always land at one path, so cases sharing it cannot disturb each other.
    /// AT ONE FIXED PATH, because a static is never deinitialized and a fresh folder
    /// per run would be left behind every time. The PDFs are content addressed, so
    /// runs and cases writing the same bytes agree on the file.
    static let sharedDocuments = ScratchDocuments(at: URL.temporaryDirectory
        .appending(path: "ovation-sender-tests-documents", directoryHint: .isDirectory))

    /// Counts the moment Gmail is made ready, which is when a browser can open.
    final class Readiness: @unchecked Sendable {
        var calls = 0
        var fails: String?
        func route(_ gmail: any MailSender) -> SendingRoute {
            SendingRoute(sender: gmail, ready: {
                self.calls += 1
                return self.fails.map { SenderUnavailable(sentence: $0) }
            })
        }
    }

    // MARK: it goes, and it is recorded as observed

    @Test("an accepted send records the invoice as sent by Ovation, at the moment Gmail answered")
    func anacceptedSendIsRecorded() async throws {
        let (container, id) = try Self.draft()
        let gmail = FakeGmail()

        let outcome = await Self.send(id, in: container, gmail: gmail)

        #expect(outcome == .sent(at: Self.later, to: ["booker@client.example"], copied: []))
        #expect(try Self.status(id, in: container) == .sent(route: .ovationSentIt, at: Self.later))
    }

    /// WHAT WAS SENT is the render, attached, under the subject the design settled, to
    /// the client's recipients, from the sending settings (PRD 10c, L64).
    @Test("the message carries the one render as a PDF, the settled subject and the client's recipients")
    func themessageIsTheReviewedOne() async throws {
        let (container, id) = try Self.draft()
        let gmail = FakeGmail()

        _ = await Self.send(id, in: container, gmail: gmail)

        let mail = try #require(gmail.sent.first)
        #expect(mail.to == ["booker@client.example"])
        #expect(mail.subject.hasPrefix("Invoice 1123"))
        #expect(mail.attachments.count == 1)
        #expect(mail.attachments.first?.data == Self.render().bytes)
        #expect(mail.attachments.first?.mimeType == "application/pdf")
        #expect(mail.attachments.first?.filename == "Invoice 1123.pdf")
    }

    @Test("a send to the test address goes there, and the attempt records it as redirected")
    func atestSendIsRedirected() async throws {
        let (container, id) = try Self.draft()
        let gmail = FakeGmail()
        gmail.answer = .neverAnswers(URLError(.timedOut))
        let test = SendingSettings(fromName: "Dan Wright", fromEmail: "dan@studio.example",
                                   destination: .testAddress("second@elsewhere.example"))

        _ = await Self.send(id, in: container, gmail: gmail, settings: test)

        #expect(gmail.sent.first?.to == ["second@elsewhere.example"])
        guard case .attempting(let attempt) = try Self.status(id, in: container) else {
            Issue.record("the unanswered send left no attempt"); return
        }
        #expect(attempt.destination == ["second@elsewhere.example"])
        #expect(attempt.wasRedirected)
        #expect(attempt.renderSHA256 == Self.render().sha256)
    }

    // MARK: who it went to, and its thread (ovation#596)

    private static func messages(_ id: PersistentIdentifier, in container: ModelContainer) throws -> [SentMessage] {
        try Self.stored(id, in: container).orderedSentMessages
    }

    @Test("an accepted send records who it went to and the thread and Message-ID Gmail reported")
    func anacceptedSendRecordsTheMessage() async throws {
        let (container, id) = try Self.draft()
        let gmail = FakeGmail()
        gmail.receipt = SentReceipt(threadId: "thread-77", messageID: "<abc@messages.example>")

        _ = await Self.send(id, in: container, gmail: gmail)

        let recorded = try Self.messages(id, in: container)
        #expect(recorded.count == 1)
        let message = try #require(recorded.first)
        #expect(message.kind == .invoice)
        #expect(message.recipients == ["booker@client.example"])
        #expect(message.sentAt == Self.later)
        #expect(message.sentOn == .stamping(Self.later))
        #expect(message.gmailThreadID == "thread-77")
        #expect(message.subject == gmail.sent.first?.subject, "the subject as it went, which a reminder replies under")
        #expect(message.messageID == "<abc@messages.example>")
    }

    /// A DEGRADED RECEIPT RECORDS NOTHING IN PLACE OF WHAT GMAIL DID NOT SAY
    /// (backstage#483, #2647): the receipt's "" stand in would be replied onto.
    @Test("a receipt without a readable thread or Message-ID records neither, rather than a stand in")
    func adegradedReceiptRecordsNoIdentifiers() async throws {
        let (container, id) = try Self.draft()
        let gmail = FakeGmail()
        gmail.receipt = SentReceipt(threadId: "", messageID: nil, threadIdDegraded: true, messageIDDegraded: true)

        _ = await Self.send(id, in: container, gmail: gmail)

        let message = try #require(try Self.messages(id, in: container).first)
        #expect(message.recipients == ["booker@client.example"], "it still went, to whom it went")
        #expect(message.gmailThreadID == nil)
        #expect(message.messageID == nil)
    }

    /// SENT IS OBSERVED, NEVER ASSERTED (ovation#45): a send Gmail refused, or never
    /// answered, records no message.
    @Test("a send Gmail refused or never answered records no message", arguments: ["refused", "unanswered"])
    func anunacceptedSendRecordsNoMessage(answer: String) async throws {
        let (container, id) = try Self.draft()
        let gmail = FakeGmail()
        gmail.answer = answer == "refused" ? .refuses(GmailSendError.api("invalid recipient"))
                                           : .neverAnswers(URLError(.timedOut))

        _ = await Self.send(id, in: container, gmail: gmail)

        #expect(try Self.messages(id, in: container).isEmpty)
        #expect(try ModelContext(container).fetch(FetchDescriptor<SentMessage>()).isEmpty)
    }

    // MARK: the tax it went out with (ovation#482)

    private static func stored(_ id: PersistentIdentifier, in container: ModelContainer) throws -> Invoice {
        try #require(try ModelContext(container).fetch(FetchDescriptor<Invoice>())
            .first { $0.persistentModelID == id })
    }

    /// WHAT WENT OUT IS WHAT IT SAYS (Dan, 2026-09-23, PRD 51j1): the send records the
    /// status the render was taken under, so a later correction on the client's page
    /// cannot re-draw it. Asked for an accepted send and for one Gmail never answered,
    /// because an unanswered send may have gone.
    @Test("a send records the client's tax status on the invoice", arguments: ["accepted", "unanswered"])
    func asendRecordsTheTaxStatus(answer: String) async throws {
        let (container, id) = try Self.draft()
        let gmail = FakeGmail()
        if answer == "unanswered" { gmail.answer = .neverAnswers(URLError(.timedOut)) }

        _ = await Self.send(id, in: container, gmail: gmail)

        let invoice = try Self.stored(id, in: container)
        let client = invoice.client
        #expect(invoice.taxStatusWhenSent != nil)
        #expect(invoice.taxStatusWhenSent == client?.taxStatus)
    }

    /// THE STATUS THE PDF WAS RENDERED UNDER IS THE ONE THAT GOES OUT (review of
    /// ovation#600, L567). The sheet renders when it opens and the send is pressed
    /// later; a status corrected on the client's page in between would stamp the new
    /// status on an invoice whose attached page shows the old one. So it is refused,
    /// the way a changed recipient is, and nothing is written.
    @Test("a tax status that moved after the sheet rendered refuses the send, and nothing is written")
    func amovedTaxStatusRefuses() async throws {
        let (container, id) = try Self.draft()
        let gmail = FakeGmail()
        let rendered = Self.renderAsStored(id, in: container)
        do {
            let context = ModelContext(container)
            let client = try #require(try context.fetch(FetchDescriptor<Client>()).first)
            client.taxStatus = client.taxStatus == .exempt ? .notExempt : .exempt
            try context.save()
        }

        let outcome = await Self.send(id, in: container, gmail: gmail, rendered: rendered)

        #expect(outcome == .refused(InvoiceMail.taxStatusChanged))
        #expect(gmail.sent.isEmpty)
        #expect(try Self.status(id, in: container) == .notSent)
        #expect(try Self.stored(id, in: container).taxStatusWhenSent == nil)
    }

    @Test("a send Gmail refused records no tax status, because the invoice is still a draft")
    func arefusedSendRecordsNoTaxStatus() async throws {
        let (container, id) = try Self.draft()
        let gmail = FakeGmail()
        gmail.answer = .refuses(GmailSendError.api("invalid recipient"))

        _ = await Self.send(id, in: container, gmail: gmail)

        #expect(try Self.stored(id, in: container).taxStatusWhenSent == nil)
    }

    // MARK: a failed save

    /// The store's own save for the first `left` saves, and a full disk after that.
    private final class SavesBeforeFailing: @unchecked Sendable {
        private let lock = NSLock()
        private var left: Int
        init(_ left: Int) { self.left = left }
        func save(_ context: ModelContext) throws {
            let allowed = lock.withLock { () -> Bool in
                defer { left -= 1 }
                return left > 0
            }
            guard allowed else { throw FailingSaves.DiskFull() }
            try context.save()
        }
    }

    @Test("a send whose start could not be recorded sends nothing, and the next save does not record it")
    func afailedStartIsNotLeftBehind() async throws {
        let (container, id) = try Self.draft()
        let gmail = FakeGmail()

        SaveStandIns.set({ _ in throw FailingSaves.DiskFull() }, for: container)
        let refused = await Self.send(id, in: container, gmail: gmail)
        SaveStandIns.set(nil, for: container)
        try FailingSaves.saveSomethingElse(in: container)

        guard case .refused = refused else {
            Issue.record("a send whose start was never recorded was not refused: \(refused)")
            return
        }
        #expect(gmail.sent.isEmpty)
        #expect(try Self.status(id, in: container) == .notSent)
    }

    @Test("a send whose start could not be recorded takes back the PDF kept for it, and leaves one already there")
    func afailedStartTakesBackItsPDF() async throws {
        let (container, id) = try Self.draft()
        let documents = ScratchDocuments()
        let gmail = FakeGmail()

        SaveStandIns.set({ _ in throw FailingSaves.DiskFull() }, for: container)
        defer { SaveStandIns.set(nil, for: container) }
        let refused = await Self.send(id, in: container, gmail: gmail, documents: documents.root)
        guard case .refused = refused else {
            Issue.record("a send whose start was never recorded was not refused: \(refused)")
            return
        }
        #expect(try documents.store.allFiles().isEmpty, "the PDF outlived the attempt that was to name it")

        // The same bytes kept earlier, which another record may name.
        let already = try documents.store.store(Self.renderAsStored(id, in: container).bytes, extension: "pdf")
        _ = await Self.send(id, in: container, gmail: gmail, documents: documents.root)
        #expect(documents.store.verify(already) == .verified)
        #expect(gmail.sent.isEmpty)
    }

    @Test("a send whose answer could not be recorded says so and stays attempting, after the next save too")
    func afailedAnswerIsNotLeftBehind() async throws {
        let (container, id) = try Self.draft()
        let gmail = FakeGmail()

        let saves = SavesBeforeFailing(1)
        SaveStandIns.set({ try saves.save($0) }, for: container)
        let unrecorded = await Self.send(id, in: container, gmail: gmail)
        SaveStandIns.set(nil, for: container)
        try FailingSaves.saveSomethingElse(in: container)

        guard case .couldNotTell = unrecorded else {
            Issue.record("a send whose answer was never recorded did not say so: \(unrecorded)")
            return
        }
        #expect(gmail.sent.count == 1)
        let status = try Self.status(id, in: container)
        guard case .attempting = status else {
            Issue.record("the unrecorded answer was stored by the next save: \(status)")
            return
        }
        #expect(try Self.messages(id, in: container).isEmpty)
    }

    // MARK: Gmail said no, so nothing went

    @Test("a send Gmail refused leaves a draft, and says so")
    func arefusedSendIsStillADraft() async throws {
        let (container, id) = try Self.draft()
        let gmail = FakeGmail()
        gmail.answer = .refuses(GmailSendError.api("invalid recipient"))

        let outcome = await Self.send(id, in: container, gmail: gmail)

        guard case .refused(let sentence) = outcome else { Issue.record("got \(outcome)"); return }
        #expect(sentence.contains("Nothing was sent"))
        #expect(try Self.status(id, in: container) == .notSent)
    }

    @Test("expired Gmail access is a refusal that names reconnecting, and leaves a draft")
    func expiredAccessIsARefusal() async throws {
        let (container, id) = try Self.draft()
        let gmail = FakeGmail()
        gmail.answer = .refuses(GmailSendError.authExpired)

        let outcome = await Self.send(id, in: container, gmail: gmail)

        guard case .refused(let sentence) = outcome else { Issue.record("got \(outcome)"); return }
        #expect(sentence.contains("connect"))
        #expect(try Self.status(id, in: container) == .notSent)
    }

    // MARK: no answer at all, so it stays unsettled and keeps its number

    /// A TIMEOUT IS NOT A REFUSAL. The message may have gone, so the invoice stays
    /// attempting: it cannot be sent again without a person, and its number cannot be
    /// handed back (ovation#460, Dan 2026-09-21).
    @Test("a send Gmail never answered stays unsettled rather than going back to a draft")
    func anunansweredSendStaysUnsettled() async throws {
        let (container, id) = try Self.draft()
        let gmail = FakeGmail()
        gmail.answer = .neverAnswers(URLError(.timedOut))

        let outcome = await Self.send(id, in: container, gmail: gmail)

        guard case .couldNotTell(let sentence) = outcome else { Issue.record("got \(outcome)"); return }
        // It says what Ovation does, never a control that is not built yet (ovation#471).
        #expect(sentence.contains("It will not be sent again until that is settled."))
        guard case .attempting = try Self.status(id, in: container) else {
            Issue.record("it went back to a draft, so its number could be reissued"); return
        }
    }

    // MARK: two presses at once

    /// How long a held send waits for the other before the case fails. A send
    /// refused before it reaches the hold never arrives, and without this the
    /// other would wait for ever and hang the suite.
    static let holdDeadline: Duration = .seconds(10)

    /// Waits until `arrived` is true, or records a failure saying `waiting` once
    /// `holdDeadline` has passed and stops waiting.
    @MainActor
    static func hold(until arrived: () -> Bool, waiting: @autoclosure () -> String) async {
        let giveUp = ContinuousClock.now + holdDeadline
        while !arrived() {
            guard ContinuousClock.now < giveUp else {
                Issue.record("a held send waited \(holdDeadline) for \(waiting()), so the hold gave up")
                return
            }
            await Task.yield()
        }
    }

    /// Holds every send at the moment Gmail is made ready until `expected` sends
    /// have reached it, so each has made its refusals before any has written.
    @MainActor
    final class HeldReadiness: @unchecked Sendable {
        let expected: Int
        private(set) var arrived = 0
        init(expected: Int) { self.expected = expected }
        func route(_ gmail: FakeGmail) -> SendingRoute {
            SendingRoute(sender: gmail, ready: {
                self.arrived += 1
                await InvoiceSenderTests.hold(until: { self.arrived >= self.expected },
                                              waiting: "\(self.expected) sends to reach Gmail, and \(self.arrived) did")
                return nil
            })
        }
    }

    @Test("two presses that both pass the refusals send once, on one sender or two: the attempt is written only over a draft",
          arguments: ["one sender", "a sender each"])
    func twoPressesSendOnce(senders: String) async throws {
        let (container, id) = try Self.draft()
        let gmail = FakeGmail()
        let shared = InvoiceSender(modelContainer: container)
        let held = HeldReadiness(expected: 2)
        let render = Self.renderAsStored(id, in: container)
        let answeredAt = Self.later
        let route = held.route(gmail)
        let presses = (1...2).map { _ in
            let sender = senders == "one sender" ? shared : InvoiceSender(modelContainer: container)
            return Task {
                await sender.send(id, render: render, message: "Hello,\n\nThe invoice is attached.",
                                  settings: Self.settings, footer: Self.footer, launch: .beforeAnyFixture,
                                  approvedRecipients: ["booker@client.example"],
                                  copying: [], approvedCopied: [], foundNotRecorded: { _, _ in nil }, through: route,
                                  keepingIn: Self.sharedDocuments.root, clock: { answeredAt })
            }
        }
        var outcomes: [InvoiceSendOutcome] = []
        for press in presses { outcomes.append(await press.value) }

        #expect(gmail.sent.count == 1, "the invoice went to the client \(gmail.sent.count) times: \(outcomes)")
        #expect(outcomes.contains(.sent(at: answeredAt, to: ["booker@client.example"], copied: [])))
        #expect(outcomes.contains(.refused("A send for this invoice has not settled, so it was not sent again."))
                || outcomes.contains(.refused("This invoice has already been sent, so it was not sent again.")))
    }

    /// Holds a send inside its attempt write, after it read the invoice and before
    /// it saves, until the other send has got there too or is queued on the gate.
    @MainActor
    final class HeldWrite: @unchecked Sendable {
        let gate: MoneyWriteGate
        private(set) var arrived = 0
        init(_ gate: MoneyWriteGate) { self.gate = gate }
        func hold() async {
            arrived += 1
            await InvoiceSenderTests.hold(until: { self.arrived >= 2 || self.gate.waiting > 0 },
                                          waiting: "the other send to reach the write or queue on the gate")
        }
    }

    @Test("two senders that each read the invoice as a draft inside the write send once, because the write is gated")
    func twoSendersInsideTheWriteSendOnce() async throws {
        let (container, id) = try Self.draft()
        let gmail = FakeGmail()
        let held = HeldWrite(MoneyWriteGates.gate(for: container))
        let render = Self.renderAsStored(id, in: container)
        let answeredAt = Self.later
        let route = Readiness().route(gmail)
        let presses = (1...2).map { _ in
            let sender = InvoiceSender(modelContainer: container)
            return Task {
                await sender.send(id, render: render, message: "Hello,\n\nThe invoice is attached.",
                                  settings: Self.settings, footer: Self.footer, launch: .beforeAnyFixture,
                                  approvedRecipients: ["booker@client.example"],
                                  copying: [], approvedCopied: [], foundNotRecorded: { _, _ in nil }, through: route,
                                  keepingIn: Self.sharedDocuments.root, clock: { answeredAt },
                                  beforeSavingAttempt: { await held.hold() })
            }
        }
        var outcomes: [InvoiceSendOutcome] = []
        for press in presses { outcomes.append(await press.value) }

        #expect(gmail.sent.count == 1, "the invoice went to the client \(gmail.sent.count) times: \(outcomes)")
        #expect(outcomes.contains(.sent(at: answeredAt, to: ["booker@client.example"], copied: [])))
        #expect(outcomes.contains(.refused("A send for this invoice has not settled, so it was not sent again."))
                || outcomes.contains(.refused("This invoice has already been sent, so it was not sent again.")))
    }

    // MARK: refused before anything is written

    @Test("each refusal is said before anything is written or sent", arguments: [
        "no number", "empty message", "no recipients", "already sent", "too large",
    ])
    func everyRefusalComesFirst(reason: String) async throws {
        let (container, id) = try Self.draft(number: reason == "no number" ? nil : 1_123)
        let gmail = FakeGmail()
        var message = "Hello"
        switch reason {
        case "empty message": message = "  \n "
        case "no recipients":
            let context = ModelContext(container)
            try #require(try context.fetch(FetchDescriptor<Invoice>()).first).client?.setEmail("")
            try context.save()
        case "already sent":
            let context = ModelContext(container)
            try #require(try context.fetch(FetchDescriptor<Invoice>()).first)
                .recordSendState(.sent(route: .ovationSentIt, at: Self.noon))
            try context.save()
        case "too large": gmail.limit = 1
        default: break
        }
        let before = try Self.status(id, in: container)
        let readiness = Readiness()

        let outcome = await Self.send(id, in: container, gmail: gmail, message: message,
                                      readiness: readiness)

        guard case .refused = outcome else { Issue.record("\(reason): got \(outcome)"); return }
        #expect(gmail.sent.isEmpty, "\(reason) reached Gmail")
        // AN ORDINARY REFUSAL NEVER OPENS A BROWSER: Gmail is made ready only once
        // every refusal has been answered (L667).
        #expect(readiness.calls == 0, "\(reason) made Gmail ready first")
        #expect(try Self.status(id, in: container) == before, "\(reason) wrote something")
    }

    @Test("Gmail is made ready once, after every refusal and before anything is written")
    func gmailIsMadeReadyLast() async throws {
        let (container, id) = try Self.draft()
        let gmail = FakeGmail()
        let readiness = Readiness()

        let outcome = await Self.send(id, in: container, gmail: gmail, readiness: readiness)

        guard case .sent = outcome else { Issue.record("got \(outcome)"); return }
        #expect(readiness.calls == 1)
    }

    @Test("a Gmail that cannot be made ready refuses by its own sentence, and nothing is written")
    func anunreadyGmailRefuses() async throws {
        let (container, id) = try Self.draft()
        let gmail = FakeGmail()
        let readiness = Readiness()
        readiness.fails = "Gmail could not be connected (cancelled), so nothing was sent."

        let outcome = await Self.send(id, in: container, gmail: gmail, readiness: readiness)

        #expect(outcome == .refused("Gmail could not be connected (cancelled), so nothing was sent."))
        #expect(gmail.sent.isEmpty)
        #expect(try Self.status(id, in: container) == .notSent)
    }

    /// An invoice number is an identifier, so it is never grouped: "invoice 1,123" is a
    /// number nobody issued.
    @Test("the sent line names the invoice number as issued, with no thousands separator")
    func theSentLineNamesTheNumberAsIssued() {
        let line = InvoiceMail.sentLine(time: "10:13 AM", to: ["a@example.com", "b@example.com"], copied: [],
                                        number: 1_123)
        #expect(line == "Sent at 10:13 AM to a@example.com, b@example.com, and recorded against invoice 1123.")
    }

    /// WHO IT GOES TO IS WHO THE SHEET SHOWED (L64). The sheet lists its recipients
    /// when it opens; a settings file or a client address changed since then would
    /// send somewhere Dan never approved, so the send refuses instead.
    @Test("a send to anyone other than who the sheet showed is refused before anything is written")
    func adifferentRecipientIsRefused() async throws {
        let (container, id) = try Self.draft()
        let gmail = FakeGmail()

        let outcome = await Self.send(id, in: container, gmail: gmail,
                                      approved: ["second@elsewhere.example"])

        guard case .refused(let sentence) = outcome else { Issue.record("got \(outcome)"); return }
        #expect(sentence == InvoiceMail.recipientsChanged)
        #expect(gmail.sent.isEmpty)
        #expect(try Self.status(id, in: container) == .notSent)
    }

    /// THE GATE IS ASKED AGAIN AT THE PRESS, not trusted from when the sheet opened
    /// (L567): a refusal the invoice acquired meanwhile stops the send.
    @Test("an invoice the review gate refuses is not sent")
    func thegateIsAskedAtThePress() async throws {
        let (container, id) = try Self.draft()
        let context = ModelContext(container)
        try #require(try context.fetch(FetchDescriptor<Invoice>()).first).client?.taxStatus = .neverRecorded
        try context.save()
        let gmail = FakeGmail()

        let outcome = await Self.send(id, in: container, gmail: gmail)

        guard case .refused(let sentence) = outcome else { Issue.record("got \(outcome)"); return }
        #expect(sentence == "Waiting on this client's tax status.")
        #expect(gmail.sent.isEmpty)
    }

    // MARK: the PDF the client got is kept, before Gmail is asked (ovation#949)

    /// R8. The PDF is in the documents folder by the time Gmail has the message, so a
    /// send that crashes the moment Gmail accepts still left the client's PDF behind,
    /// and R1: the recorded send names it, with the figures that page said.
    @Test("the PDF is kept before Gmail is called, and the recorded send names it with the page's figures")
    func thePDFIsKeptBeforeGmail() async throws {
        let (container, id) = try Self.draft()
        let documents = ScratchDocuments()
        let expected = DocumentReference(
            relativePath: DocumentStore.path(for: Self.render().sha256, extension: "pdf"),
            sha256: Self.render().sha256, byteCount: Self.render().bytes.count)
        let gmail = FakeGmail()
        let keptWhileSending = VerdictBox()
        gmail.whileSending = { [root = documents.root] in
            keptWhileSending.verdict = DocumentStore(root: root).verify(expected)
        }

        let outcome = await Self.send(id, in: container, gmail: gmail, documents: documents.root)

        #expect(outcome == .sent(at: Self.later, to: ["booker@client.example"], copied: []))
        #expect(keptWhileSending.verdict == .verified, "Gmail had the message before the PDF was kept")
        let issuing = try #require(try ModelContext(container).fetch(FetchDescriptor<Invoice>())
            .first { $0.persistentModelID == id }?.issuingMessage)
        #expect(issuing.document == expected)
        #expect(issuing.figures == Self.pageFigures)
        #expect(documents.store.verify(expected) == .verified)
        let attached = try #require(gmail.sent.first?.attachments.first)
        #expect(DocumentStore.hash(of: attached.data) == issuing.document?.sha256,
                "the PDF Gmail carried is not the one kept")
    }

    /// R8. The backup checks every document the store points at, read off the raw
    /// store before it opens, so a kept PDF has to be one of them.
    @Test("a sent invoice's kept PDF is among the documents the backup checks")
    func thekeptPDFIsFoundByTheBackup() async throws {
        try await ScratchStore.with("sender-kept-pdf") { url in
            let (container, id) = try Self.draft(in: try OvationSchema.container(at: url))
            let documents = ScratchDocuments()

            _ = await Self.send(id, in: container, gmail: FakeGmail(), documents: documents.root)

            var attempts = 0
            while attempts < 200, StoreCheckpoint.run(storeURL: url) != .checkpointed { attempts += 1 }
            let referenced = try StoreDocumentReferences.read(storeURL: url)
            #expect(referenced == [ReferencedDocument(
                relativePath: DocumentStore.path(for: Self.render().sha256, extension: "pdf"),
                sha256: Self.render().sha256)])
            #expect(try documents.store.unreferencedFiles(given: [DocumentReference(
                relativePath: referenced.first?.relativePath ?? "", sha256: referenced.first?.sha256 ?? "",
                byteCount: 0)]).isEmpty, "the kept PDF would read as an orphan")
        }
    }

    /// R8. A SEND GMAIL NEVER ANSWERED MAY HAVE REACHED THE CLIENT, and no message is
    /// recorded for it, so the attempt is what names the PDF: without that the file
    /// reads as spare in every backup, and clearing spares would delete the page the
    /// client may hold.
    @Test("a send Gmail never answered names its kept PDF on the attempt, and the backup finds it")
    func anunansweredSendNamesItsPDF() async throws {
        try await ScratchStore.with("sender-unanswered") { url in
            let (container, id) = try Self.draft(in: try OvationSchema.container(at: url))
            let documents = ScratchDocuments()
            let expected = DocumentReference(
                relativePath: DocumentStore.path(for: Self.render().sha256, extension: "pdf"),
                sha256: Self.render().sha256, byteCount: Self.render().bytes.count)
            let gmail = FakeGmail()
            gmail.answer = .neverAnswers(URLError(.timedOut))

            let outcome = await Self.send(id, in: container, gmail: gmail, documents: documents.root)

            guard case .couldNotTell = outcome else { Issue.record("got \(outcome)"); return }
            guard case .attempting(let attempt) = try Self.status(id, in: container) else {
                Issue.record("the send did not stay unsettled"); return
            }
            #expect(attempt.document == expected)
            var attempts = 0
            while attempts < 200, StoreCheckpoint.run(storeURL: url) != .checkpointed { attempts += 1 }
            let referenced = try StoreDocumentReferences.read(storeURL: url)
            #expect(referenced == [ReferencedDocument(relativePath: expected.relativePath, sha256: expected.sha256)])
            #expect(try documents.store.unreferencedFiles(given: [expected]).isEmpty)
        }
    }

    @Test("a PDF that cannot be kept refuses before Gmail, by its own sentence, and nothing is written")
    func aPDFThatCannotBeKeptRefuses() async throws {
        let (container, id) = try Self.draft()
        let unwritable = try UnwritableDocuments()
        let gmail = FakeGmail()

        let outcome = await Self.send(id, in: container, gmail: gmail, documents: unwritable.file)

        guard case .refused(let sentence) = outcome else { Issue.record("got \(outcome)"); return }
        #expect(sentence.hasPrefix("Ovation could not keep a copy of this PDF ("), "said: \(sentence)")
        #expect(sentence.hasSuffix("), so nothing was sent."), "said: \(sentence)")
        #expect(gmail.sent.isEmpty, "Gmail was asked with no PDF kept")
        #expect(try Self.status(id, in: container) == .notSent, "an attempt was left behind")
        #expect(try ModelContext(container).fetch(FetchDescriptor<SentMessage>()).isEmpty)
    }

    @Test("a run with no documents folder refuses before Gmail is made ready, and nothing is written")
    func noDocumentsFolderRefuses() async throws {
        let (container, id) = try Self.draft()
        let gmail = FakeGmail()
        let readiness = Readiness()

        let outcome = await Self.send(id, in: container, gmail: gmail, readiness: readiness, documents: nil)

        #expect(outcome == .refused(InvoiceMail.noDocumentsFolder))
        #expect(InvoiceMail.noDocumentsFolder
                    == "This copy of Ovation has nowhere to keep the PDF it sends, so nothing was sent.")
        #expect(readiness.calls == 0, "Gmail was made ready for a send that could only be refused")
        #expect(gmail.sent.isEmpty)
        #expect(try Self.status(id, in: container) == .notSent)
    }

    /// R1 AND R8, THROUGH THE HISTORY'S OWN OPEN PDF. Two sends of one invoice with two
    /// different pages: each one's entry reopens exactly the bytes Gmail carried for
    /// it, each record still reads the figures its own page said, and neither a later
    /// send nor writing into an opened copy changes what an earlier one reopens as.
    @Test("R1 and R8: every PDF a client was sent reopens from the history exactly as Gmail carried it, with its own figures, whatever was sent or opened since")
    func everySentPDFReopensExactly() async throws {
        let (container, id) = try Self.draft()
        let documents = ScratchDocuments()
        let opened = ScratchDocuments()
        let gmail = FakeGmail()
        // Each page drawn under what the invoice is charged under, as a real review's is.
        let firstBytes = Data("%PDF-1.7 as first sent".utf8)
        let first = try RenderedInvoice.standIn(for: id, in: container, bytes: firstBytes, footer: Self.footer)
        let laterFigures = SentFigures(total: Money(cents: 40_828), tax: Money(cents: 3_328), discount: .zero,
                                       paid: Money(dollars: 250), owed: Money(cents: 15_828),
                                       chargedUnder: .notExempt, taxRate: TaxRate(thousandthsOfAPercent: 8_875))
        let laterBytes = Data("%PDF-1.7 as reminded, after a payment".utf8)

        let went = await Self.send(id, in: container, gmail: gmail, rendered: first, documents: documents.root)
        try #require(went == .sent(at: Self.later, to: ["booker@client.example"], copied: []), "the invoice did not go: \(went)")
        let reminded = RenderedInvoice(bytes: laterBytes, sha256: DocumentStore.hash(of: laterBytes), fingerprint: "f",
                                       chargedUnder: try Self.stored(id, in: container).taxStatusCharged,
                                       figures: laterFigures)
        let answeredAt = Self.later.addingTimeInterval(3 * 86_400)
        let outcome = await InvoiceSender(modelContainer: container).resend(
            id, as: .reminder, render: reminded, message: "Hello,\n\nA reminder.\n\nThank you,\nDan",
            settings: Self.settings, footer: Self.footer, launch: .beforeAnyFixture,
            approvedRecipients: ["booker@client.example"],
            copying: [], approvedCopied: [], kindHasPassed: true, through: Readiness().route(gmail),
            keepingIn: documents.root, clock: { answeredAt })
        try #require(outcome == .sent(at: answeredAt, to: ["booker@client.example"], copied: []), "the reminder did not go: \(outcome)")
        try #require(gmail.sent.count == 2)

        let carried = try gmail.sent.map { try #require($0.attachments.first).data }
        #expect(carried == [firstBytes, laterBytes])
        let sends: [(what: String, bytes: Data, figures: SentFigures)] = [
            ("Sent", firstBytes, Self.pageFigures), ("Reminder sent", laterBytes, laterFigures),
        ]
        // Twice over: the second pass runs after every copy the first opened was
        // written into, which is what saving from a PDF reader does.
        for pass in 1...2 {
            let invoice = try Self.stored(id, in: container)
            let history = InvoiceHistory(invoice, readOn: .inTheFixturesYear)
            let messages = invoice.orderedSentMessages
            #expect(history.entries.filter { $0.pdf != nil }.map(\.what) == sends.map(\.what))
            for (index, send) in sends.enumerated() {
                let entry = try #require(history.entries.first { $0.what == send.what })
                #expect(entry.pdfLine(in: documents.root) == .openPDF, "pass \(pass): \(send.what) carries no Open PDF")
                guard case .open(let copy) = entry.openPDF(in: documents.root, copyingInto: opened.root) else {
                    Issue.record("pass \(pass): \(send.what) did not reopen")
                    continue
                }
                let reopened = try Data(contentsOf: copy)
                #expect(reopened == send.bytes, "pass \(pass): \(send.what) reopened as another page")
                let message = try #require(messages.first { $0.document?.sha256 == DocumentStore.hash(of: send.bytes) })
                #expect(DocumentStore.hash(of: reopened) == message.document?.sha256)
                #expect(message.figures == send.figures, "pass \(pass): \(send.what) lost the figures it went out with")
                #expect(reopened == carried[index])
                try Data("%PDF-1.7 saved over by a reader".utf8).write(to: copy, options: .atomic)
            }
        }
    }

    /// What the stand in Gmail saw of the documents folder while it held the message.
    final class VerdictBox: @unchecked Sendable {
        var verdict: DocumentVerdict?
    }

    // MARK: what the launch day stops (ovation#914)

    @Test("an unsent draft dated before launch day is not sent, and stays a draft", arguments: [
        "confirmed the day after the work", "not confirmed",
    ])
    func adraftBeforeLaunchDayIsNotSent(launch: String) async throws {
        let (container, id) = try Self.draft()
        let gmail = FakeGmail()
        let readiness = Readiness()
        // The fixture's work is dated 2026-10-25.
        let cutoff: LaunchCutoff = launch == "not confirmed"
            ? .notConfirmed : .confirmed(try #require(LaunchDay(dayKey: "2026-10-26")))
        let expected = ReviewGate.sentence(for: launch == "not confirmed" ? .launchDayNotConfirmed : .workBeforeLaunchDay)

        let outcome = await Self.send(id, in: container, gmail: gmail, readiness: readiness, launch: cutoff)

        guard case .refused(let sentence) = outcome else { Issue.record("\(launch): got \(outcome)"); return }
        #expect(sentence == expected)
        #expect(gmail.sent.isEmpty)
        #expect(readiness.calls == 0, "\(launch): Gmail was made ready")
        #expect(try Self.status(id, in: container) == .notSent)
    }

    @Test("an unsent draft dated on launch day is sent")
    func adraftOnLaunchDayIsSent() async throws {
        let (container, id) = try Self.draft()
        let gmail = FakeGmail()
        let launch = LaunchCutoff.confirmed(try #require(LaunchDay(dayKey: "2026-10-25")))

        let outcome = await Self.send(id, in: container, gmail: gmail, launch: launch)

        guard case .sent = outcome else { Issue.record("got \(outcome)"); return }
        #expect(gmail.sent.count == 1)
    }
}
