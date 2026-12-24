import BackstageGoogle
import Foundation
import SwiftData
import Testing

/// ovation#1150. A reminder or a copy writes its row before Gmail is asked, marked
/// unconfirmed and naming its PDF, so a send Gmail never answered keeps its page out
/// of the launch's tidy of unnamed PDFs, while no reader counts it as sent. The
/// hourly look in Gmail's Sent folder then confirms it or leaves it; only Gmail
/// refusing the send removes it.
///
/// GMAIL IS A STAND IN, both the sender and the mailbox, and the clock is passed in,
/// so nothing here reaches Google or waits for real (L2).
@MainActor
struct UnconfirmedResendTests {

    private static let noon = Date(timeIntervalSince1970: 1_794_531_600)
    private static let firstSent = noon.addingTimeInterval(-20 * 86_400)
    /// When every resend here begins, and when an accepted one is answered.
    private static let begun = noon.addingTimeInterval(4)
    /// When the hourly look runs: two hours on, in a later session.
    private static let checkedAt = begun.addingTimeInterval(7_200)
    private static let settings = SendingSettings(fromName: "Dan Wright", fromEmail: "dan@studio.example",
                                                  destination: .clients)
    private static let client = "booker@client.example"

    private static func sent() throws -> (ModelContainer, PersistentIdentifier) {
        let container = try OvationSchema.container(inMemory: true)
        let context = container.mainContext
        let invoice = try InvoiceFixtures.invoice("Ordinary", in: context)
        invoice.client?.setEmail(client)
        invoice.number = 1_123
        for shoot in invoice.shoots {
            shoot.shotFrom = ClockTime("19:00")
            shoot.shotUntil = ClockTime("20:00")
        }
        invoice.recordSendState(.sent(route: .ovationSentIt, at: firstSent))
        try context.save()
        return (container, invoice.persistentModelID)
    }

    /// The send that issued the invoice, recorded with its thread and Message-ID.
    private static func recordIssuingSend(_ id: PersistentIdentifier, in container: ModelContainer) throws {
        let context = ModelContext(container)
        let invoice = try Self.invoice(id, in: context)
        let issuing = SentMessage(kind: .invoice, recipients: [client], sentAt: firstSent,
                                  subject: "Invoice 1123, Autumn Evensong", gmailThreadID: "thread-first",
                                  messageID: "<first@messages.example>", gmailMessageID: nil, document: nil, figures: nil)
        context.insert(issuing)
        issuing.invoice = invoice
        try context.save()
    }

    private static func invoice(_ id: PersistentIdentifier, in context: ModelContext) throws -> Invoice {
        try #require(try context.fetch(FetchDescriptor<Invoice>()).first { $0.persistentModelID == id })
    }

    private static func reread(_ id: PersistentIdentifier, in container: ModelContainer) throws -> Invoice {
        try invoice(id, in: ModelContext(container))
    }

    private static func render() -> RenderedInvoice {
        let bytes = Data("%PDF-1.7 the unconfirmed resend".utf8)
        return RenderedInvoice(bytes: bytes, sha256: DocumentStore.hash(of: bytes), fingerprint: "f",
                               chargedUnder: .notExempt, figures: InvoiceSenderTests.pageFigures)
    }

    private struct DiskFull: LocalizedError {
        var errorDescription: String? { "the disk is full" }
    }

    private static func resend(_ kind: InvoiceMailKind, _ id: PersistentIdentifier, in container: ModelContainer,
                               gmail: InvoiceSenderTests.FakeGmail, documents: URL,
                               savePending: InvoiceSender.RecordSave? = nil,
                               saveRecord: InvoiceSender.RecordSave? = nil) async -> InvoiceSendOutcome {
        let at = begun
        let charged = (try? Self.reread(id, in: container))?.taxStatusCharged
        let page = render()
        return await InvoiceSender(modelContainer: container).resend(
            id, as: kind,
            render: RenderedInvoice(bytes: page.bytes, sha256: page.sha256, fingerprint: "f",
                                    chargedUnder: charged, figures: page.figures),
            message: "Hello,\n\nA reminder.\n\nThank you,\nDan", settings: settings, footer: .fixed,
            launch: .beforeAnyFixture, approvedRecipients: [client],
            through: InvoiceSenderTests.Readiness().route(gmail), keepingIn: documents, clock: { at },
            savePending: savePending, saveRecord: saveRecord)
    }

    private static func refusing() -> InvoiceSenderTests.FakeGmail {
        let gmail = InvoiceSenderTests.FakeGmail()
        gmail.answer = .refuses(GmailSendError.api("invalid recipient"))
        return gmail
    }

    private static func unanswered() -> InvoiceSenderTests.FakeGmail {
        let gmail = InvoiceSenderTests.FakeGmail()
        gmail.answer = .neverAnswers(URLError(.timedOut))
        return gmail
    }

    // MARK: the sender

    @Test("a reminder or a copy Gmail never answered leaves its row unconfirmed and naming its PDF, which the store names as kept",
          arguments: [InvoiceMailKind.reminder, .copy])
    func anunansweredResendKeepsItsPDF(kind: InvoiceMailKind) async throws {
        let (container, id) = try Self.sent()
        let documents = InvoiceSenderTests.ScratchDocuments()

        let outcome = await Self.resend(kind, id, in: container, gmail: Self.unanswered(), documents: documents.root)

        guard case .couldNotTell = outcome else { Issue.record("got \(outcome)"); return }
        let invoice = try Self.reread(id, in: container)
        let row = try #require(invoice.everySentMessageRow.first)
        #expect(invoice.everySentMessageRow.count == 1)
        #expect(row.unconfirmedSince == Self.begun)
        #expect(row.kind == SentMessageKind(kind))
        let document = try #require(row.document)
        // WHAT THE LAUNCH'S TIDY ASKS: is the file named by a record. It is, so it stays.
        let named = try NamedDocuments.paths(in: ModelContext(container))
        #expect(named.contains(document.relativePath), "the tidy would take a PDF the client may hold")
        #expect(documents.store.verifiedBytes(document).verdict == .verified)
    }

    @Test("an unconfirmed reminder or copy is counted by no reader: not a message the client got, not in the history's messages")
    func anunconfirmedRowIsNotCounted() async throws {
        let (container, id) = try Self.sent()
        try Self.recordIssuingSend(id, in: container)
        let documents = InvoiceSenderTests.ScratchDocuments()

        _ = await Self.resend(.reminder, id, in: container, gmail: Self.unanswered(), documents: documents.root)

        let context = ModelContext(container)
        let invoice = try Self.invoice(id, in: context)
        #expect(invoice.orderedSentMessages.map(\.kind) == [.invoice])
        #expect(try SentMessages.confirmed(in: context).map(\.kind) == [.invoice])
        #expect(try SentMessages.awaitingGmail(in: context).map(\.kind) == [.reminder])
        #expect(invoice.everySentMessageRow.map(\.kind).sorted { $0.rawValue < $1.rawValue } == [.invoice, .reminder])
        #expect(invoice.messageOfTheVersionHeld?.kind == .invoice)
    }

    @Test("the row is in the store, unconfirmed, while Gmail has the message")
    func therowIsWrittenBeforeGmail() async throws {
        let (container, id) = try Self.sent()
        let documents = InvoiceSenderTests.ScratchDocuments()
        let gmail = InvoiceSenderTests.FakeGmail()
        let seen = Seen()
        gmail.whileSending = {
            let rows = (try? SentMessages.everyRow(in: ModelContext(container))) ?? []
            seen.set(rows.map(\.isConfirmed))
        }

        _ = await Self.resend(.copy, id, in: container, gmail: gmail, documents: documents.root)

        #expect(seen.value == [false])
    }

    @Test("Gmail accepting a reminder confirms its one row with what Gmail reported, at the moment it answered")
    func anacceptedResendIsConfirmed() async throws {
        let (container, id) = try Self.sent()
        try Self.recordIssuingSend(id, in: container)
        let documents = InvoiceSenderTests.ScratchDocuments()
        let gmail = InvoiceSenderTests.FakeGmail()
        gmail.receipt = SentReceipt(threadId: "thread-first", messageID: "<reminder@messages.example>")

        let outcome = await Self.resend(.reminder, id, in: container, gmail: gmail, documents: documents.root)

        #expect(outcome == .sent(at: Self.begun, to: [Self.client]))
        let invoice = try Self.reread(id, in: container)
        #expect(invoice.everySentMessageRow.count == 2, "the reminder wrote a second row")
        let reminder = try #require(invoice.orderedSentMessages.last)
        #expect(reminder.kind == .reminder)
        #expect(reminder.isConfirmed)
        #expect(reminder.threadAskedFor == nil)
        #expect(reminder.gmailThreadID == "thread-first")
        #expect(reminder.messageID == "<reminder@messages.example>")
        #expect(reminder.establishedBy == nil, "an acceptance was recorded as some other evidence")
    }

    @Test("a row that cannot be written before Gmail refuses the send, asks Gmail nothing, and takes its PDF back")
    func arowNotWrittenRefuses() async throws {
        let (container, id) = try Self.sent()
        let documents = InvoiceSenderTests.ScratchDocuments()
        let gmail = InvoiceSenderTests.FakeGmail()

        let outcome = await Self.resend(.reminder, id, in: container, gmail: gmail, documents: documents.root,
                                        savePending: { _ in throw DiskFull() })

        #expect(outcome == .refused(InvoiceMail.notBegun("reminder", "the disk is full")))
        #expect(gmail.sent.isEmpty, "Gmail was asked with nothing naming the PDF")
        #expect(try Self.reread(id, in: container).everySentMessageRow.isEmpty)
        #expect(try documents.store.allFiles().isEmpty, "the PDF outlived a reminder that never went")
    }

    @Test("a reminder or a copy Gmail refuses removes its unconfirmed row and takes back its PDF",
          arguments: [InvoiceMailKind.reminder, .copy])
    func arefusalRemovesTheRow(kind: InvoiceMailKind) async throws {
        let (container, id) = try Self.sent()
        let documents = InvoiceSenderTests.ScratchDocuments()

        let outcome = await Self.resend(kind, id, in: container, gmail: Self.refusing(), documents: documents.root)

        guard case .refused(let said) = outcome else { Issue.record("got \(outcome)"); return }
        #expect(!said.hasSuffix(SendPDF.leftBehind))
        #expect(try Self.reread(id, in: container).everySentMessageRow.isEmpty, "the refused \(kind.noun)'s row was kept")
        #expect(try documents.store.allFiles().isEmpty, "the PDF outlived a \(kind.noun) that never went")
    }

    @Test("a refusal whose removal cannot be saved leaves the row unconfirmed and its PDF named and kept",
          arguments: [InvoiceMailKind.reminder, .copy])
    func arefusalNotSavedLeavesTheRow(kind: InvoiceMailKind) async throws {
        let (container, id) = try Self.sent()
        let documents = InvoiceSenderTests.ScratchDocuments()

        let outcome = await Self.resend(kind, id, in: container, gmail: Self.refusing(), documents: documents.root,
                                        saveRecord: { _ in throw DiskFull() })

        guard case .refused(let said) = outcome else { Issue.record("got \(outcome)"); return }
        #expect(said.hasSuffix(SendPDF.leftBehind))
        let invoice = try Self.reread(id, in: container)
        let row = try #require(invoice.everySentMessageRow.first, "the row went though its removal was not saved")
        #expect(!row.isConfirmed)
        #expect(invoice.orderedSentMessages.isEmpty)
        let document = try #require(row.document)
        #expect(try NamedDocuments.paths(in: ModelContext(container)).contains(document.relativePath))
        #expect(documents.store.verifiedBytes(document).verdict == .verified)
    }

    @Test("the sentence for a reminder whose row could not be written, word for word")
    func thenotBegunSentence() {
        #expect(InvoiceMail.notBegun("reminder", "the disk is full")
                    == "Ovation could not record that this reminder was going (the disk is full), so nothing was sent.")
    }

    /// DECIDED: an unconfirmed reminder neither blocks a later one nor is threaded
    /// onto, because Gmail may never have had it, and the sheet already tells Dan to
    /// look in the Sent folder before sending again.
    @Test("a reminder Gmail never answered does not stop the next, which replies onto the issuing send, not onto it")
    func anunconfirmedReminderDoesNotBlockTheNext() async throws {
        let (container, id) = try Self.sent()
        try Self.recordIssuingSend(id, in: container)
        let documents = InvoiceSenderTests.ScratchDocuments()
        _ = await Self.resend(.reminder, id, in: container, gmail: Self.unanswered(), documents: documents.root)
        let gmail = InvoiceSenderTests.FakeGmail()
        gmail.receipt = SentReceipt(threadId: "thread-first", messageID: "<second@messages.example>")

        let outcome = await Self.resend(.reminder, id, in: container, gmail: gmail, documents: documents.root)

        #expect(outcome == .sent(at: Self.begun, to: [Self.client]))
        let mail = try #require(gmail.sent.first)
        #expect(mail.threadId == "thread-first")
        #expect(mail.inReplyTo == "<first@messages.example>")
        #expect(mail.subject == "Re: Invoice 1123, Autumn Evensong")
        let invoice = try Self.reread(id, in: container)
        #expect(invoice.orderedSentMessages.map(\.messageID) == ["<first@messages.example>", "<second@messages.example>"])
        let waiting = invoice.everySentMessageRow.filter { !$0.isConfirmed }
        #expect(waiting.count == 1)
        #expect(waiting.first?.threadAskedFor == "thread-first")
    }

    @Test("a copy whose answer never came is not learned as a past address of the client's")
    func anunconfirmedCopyTeachesNoAddress() async throws {
        let (container, id) = try Self.sent()
        let documents = InvoiceSenderTests.ScratchDocuments()
        _ = await Self.resend(.copy, id, in: container, gmail: Self.unanswered(), documents: documents.root)
        let context = ModelContext(container)
        let row = try #require(try SentMessages.awaitingGmail(in: context).first)
        row.recipients = ["elsewhere@client.example"]
        try context.save()

        let client = try #require(try Self.invoice(id, in: ModelContext(container)).client)
        #expect(client.addressesItsSendsWentToElsewhere(skipping: []).isEmpty)

        row.confirm(at: Self.begun, gmailThreadID: "thread-first", messageID: "<copy@messages.example>",
                    gmailMessageID: "gm-copy", by: nil)
        try context.save()
        let confirmed = try #require(try Self.invoice(id, in: ModelContext(container)).client)
        #expect(confirmed.addressesItsSendsWentToElsewhere(skipping: []) == ["elsewhere@client.example"],
                "the same address is learned once its row is confirmed, so the empty answer above is the guard's")
    }

    // MARK: the hourly look in Gmail's Sent folder

    /// A Sent folder answering every search with the same messages.
    actor Mailbox: GmailMailboxReading {
        var precise: [String] = []
        var messages: [String: String] = [:]
        var failing: GmailReadFailure?
        private(set) var queries: [String] = []

        init(precise: [String] = [], messages: [String: String] = [:], failing: GmailReadFailure? = nil) {
            self.precise = precise
            self.messages = messages
            self.failing = failing
        }

        func search(_ query: String, maxResults: Int) async throws -> SentFolderSearchPage {
            queries.append(query)
            if let failing { throw failing }
            return SentFolderSearchPage(messageIDs: precise, hasMore: false)
        }

        func message(_ id: String) async throws -> Data { try await messageForAResend(id) }

        func messageForAResend(_ id: String) async throws -> Data {
            guard let json = messages[id] else { throw GmailReadFailure.answered(status: 404) }
            return Data(json.utf8)
        }
    }

    /// One message as Gmail answers it.
    private static func message(_ id: String, at moment: Date, to address: String = client,
                                subject: String, thread: String = "thread-elsewhere",
                                messageID: String? = nil, labels: [String] = ["SENT"]) -> String {
        let millis = Int64(moment.timeIntervalSince1970 * 1_000)
        let labelled = labels.map { "\"\($0)\"" }.joined(separator: ",")
        var headers = [#"{"name":"To","value":"\#(address)"}"#, #"{"name":"Subject","value":"\#(subject)"}"#]
        if let messageID { headers.append(#"{"name":"Message-ID","value":"\#(messageID)"}"#) }
        return #"{"id":"\#(id)","threadId":"\#(thread)","labelIds":[\#(labelled)],"internalDate":"\#(millis)","payload":{"headers":[\#(headers.joined(separator: ","))]}}"#
    }

    private static func check(_ container: ModelContainer, _ mailbox: Mailbox, now: Date = checkedAt,
                              launchedAt: Date = checkedAt,
                              passed: Set<SentMatchKind> = Set(SentMatchKind.allCases)) -> SentFolderCheck {
        SentFolderCheck(recorder: SentFolderRecorder(modelContainer: container),
                        mailbox: { .readable(mailbox) },
                        problems: ProblemsStore(journal: InMemoryProblemsJournal()), now: { now },
                        hasPassed: { passed.contains($0) }, launchedAt: launchedAt,
                        sleep: { _ in throw CancellationError() })
    }

    /// An invoice with one unanswered resend of `kind`, and that resend's subject.
    private static func waiting(_ kind: InvoiceMailKind, threaded: Bool = false)
        async throws -> (ModelContainer, PersistentIdentifier, String, InvoiceSenderTests.ScratchDocuments) {
        let (container, id) = try Self.sent()
        if threaded { try Self.recordIssuingSend(id, in: container) }
        let documents = InvoiceSenderTests.ScratchDocuments()
        _ = await Self.resend(kind, id, in: container, gmail: Self.unanswered(), documents: documents.root)
        let row = try #require(try SentMessages.awaitingGmail(in: ModelContext(container)).first)
        return (container, id, try #require(row.subject), documents)
    }

    private static func waitingRows(_ container: ModelContainer) throws -> [SentMessage] {
        try SentMessages.awaitingGmail(in: ModelContext(container))
    }

    @Test("a reminder or a copy found once in the Sent folder, exactly as it went, is confirmed as found there",
          arguments: [(InvoiceMailKind.reminder, true), (.copy, false), (.reminder, false)])
    func onematchConfirms(kind: InvoiceMailKind, threaded: Bool) async throws {
        let (container, id, subject, _) = try await Self.waiting(kind, threaded: threaded)
        let foundAt = Self.begun.addingTimeInterval(20)
        let mailbox = Mailbox(precise: ["m1"], messages: [
            "m1": Self.message("m1", at: foundAt, subject: subject,
                               thread: threaded ? "thread-first" : "thread-own", messageID: "<found@messages.example>"),
        ])

        await Self.check(container, mailbox).pass()

        #expect(try Self.waitingRows(container).isEmpty)
        let found = try #require(try Self.reread(id, in: container).orderedSentMessages.last)
        #expect(found.kind == SentMessageKind(kind))
        #expect(found.establishedBy == .foundInTheMailbox)
        #expect(found.sentAt == foundAt)
        #expect(found.messageID == "<found@messages.example>")
        #expect(found.gmailThreadID == (threaded ? "thread-first" : "thread-own"))
        let query = try #require(await mailbox.queries.first)
        #expect(query.hasPrefix(#"in:sent subject:""#))
        #expect(query.contains(#"filename:"Invoice 1123.pdf""#))
    }

    @Test("two messages that could each be it leave the row unconfirmed and its PDF named")
    func twomatchesLeaveIt() async throws {
        let (container, _, subject, _) = try await Self.waiting(.copy)
        let mailbox = Mailbox(precise: ["m1", "m2"], messages: [
            "m1": Self.message("m1", at: Self.begun.addingTimeInterval(20), subject: subject, messageID: "<a@x.example>"),
            "m2": Self.message("m2", at: Self.begun.addingTimeInterval(40), subject: subject, messageID: "<b@x.example>"),
        ])

        await Self.check(container, mailbox).pass()

        #expect(try Self.waitingRows(container).count == 1)
    }

    @Test("a search Gmail fails, or a Gmail that cannot be reached, leaves the row unconfirmed",
          arguments: [GmailReadFailure.answered(status: 500), .unreachable, .unreadable])
    func afailedSearchLeavesIt(failure: GmailReadFailure) async throws {
        let (container, _, _, _) = try await Self.waiting(.reminder)

        await Self.check(container, Mailbox(failing: failure)).pass()

        #expect(try Self.waitingRows(container).count == 1)
    }

    @Test("a search Gmail answers with no match leaves the row unconfirmed and its PDF named, however long after",
          arguments: [1_800, 7_200, 30 * 86_400] as [TimeInterval])
    func nothingFoundLeavesIt(after: TimeInterval) async throws {
        let (container, id, _, documents) = try await Self.waiting(.copy)
        let mailbox = Mailbox()

        await Self.check(container, mailbox, now: Self.begun.addingTimeInterval(after), launchedAt: Self.begun).pass()

        let row = try #require(try Self.waitingRows(container).first)
        #expect(try Self.reread(id, in: container).everySentMessageRow.count == 1)
        let document = try #require(row.document)
        #expect(try NamedDocuments.paths(in: ModelContext(container)).contains(document.relativePath))
        #expect(documents.store.verifiedBytes(document).verdict == .verified)
        #expect(await mailbox.queries.count == 1, "the search was not asked")
    }

    @Test("a message that differs in one way is not this one",
          arguments: ["another subject", "other recipients", "after the window", "before the send began",
                      "another thread", "a draft", "a message already recorded"])
    func onedifferenceIsNotIt(difference: String) async throws {
        let (container, id, subject, _) = try await Self.waiting(.reminder, threaded: true)
        let inWindow = Self.begun.addingTimeInterval(20)
        let json: String
        switch difference {
        case "another subject":
            json = Self.message("m1", at: inWindow, subject: subject + " (2)", thread: "thread-first")
        case "other recipients":
            json = Self.message("m1", at: inWindow, to: "someone@else.example", subject: subject, thread: "thread-first")
        case "after the window":
            json = Self.message("m1", at: Self.begun.addingTimeInterval(UnconfirmedResends.window + 1),
                                subject: subject, thread: "thread-first")
        case "before the send began":
            json = Self.message("m1", at: Self.begun.addingTimeInterval(-1), subject: subject, thread: "thread-first")
        case "another thread":
            json = Self.message("m1", at: inWindow, subject: subject, thread: "thread-other")
        case "a draft":
            json = Self.message("m1", at: inWindow, subject: subject, thread: "thread-first", labels: ["DRAFT"])
        default:
            json = Self.message("m1", at: inWindow, subject: subject, thread: "thread-first",
                                messageID: "<first@messages.example>")
        }
        let mailbox = Mailbox(precise: ["m1"], messages: ["m1": json])

        await Self.check(container, mailbox).pass()

        let invoice = try Self.reread(id, in: container)
        #expect(!invoice.orderedSentMessages.contains { $0.kind == .reminder }, "\(difference) was taken for the reminder")
    }

    @Test("a later reminder Gmail accepted is not taken for the one it never answered, which stays unconfirmed")
    func alaterAcceptedReminderIsNotIt() async throws {
        let (container, id, subject, documents) = try await Self.waiting(.reminder, threaded: true)
        let gmail = InvoiceSenderTests.FakeGmail()
        gmail.receipt = SentReceipt(threadId: "thread-first", messageID: "<second@messages.example>")
        _ = await Self.resend(.reminder, id, in: container, gmail: gmail, documents: documents.root)
        let second = Self.message("m2", at: Self.begun.addingTimeInterval(20), subject: subject,
                                  thread: "thread-first", messageID: "<second@messages.example>")
        let mailbox = Mailbox(precise: ["m2"], messages: ["m2": second])

        await Self.check(container, mailbox).pass()

        let invoice = try Self.reread(id, in: container)
        let waiting = invoice.everySentMessageRow.filter { !$0.isConfirmed }
        #expect(waiting.count == 1)
        #expect(invoice.orderedSentMessages.map(\.messageID) == ["<first@messages.example>", "<second@messages.example>"])
    }

    @Test("a reminder's ten minutes open with the whole second it began in, and close ten minutes after it began",
          arguments: [(-1, false), (0, true), (600_750, true), (600_751, false)])
    func theTenMinutesOpenOnTheWholeSecond(milliseconds: Int, isInside: Bool) {
        let resend = ResendToCheck(kind: .reminder, row: UUID(), number: 1_123, client: nil, recipients: [Self.client],
                                   subject: "Re: Invoice 1123", since: Self.noon.addingTimeInterval(0.75),
                                   threadAskedFor: nil, recorded: [], unidentifiedNearby: false, recordedGmailIDs: .none)
        let candidate = UnconfirmedResends.Candidate(
            gmailMessageID: "m1", sent: true, at: Self.noon.addingTimeInterval(Double(milliseconds) / 1_000),
            sameRecipients: true, sameSubject: true, threadID: nil, messageID: nil)

        #expect(UnconfirmedResends.isThisOne(candidate, resend) == isInside)
    }

    @Test("a second unanswered reminder could be the message over the same ten minutes",
          arguments: [(-1, false), (0, true), (600_750, true), (600_751, false)])
    func aSecondReminderIsWeighedOverTheSameTenMinutes(milliseconds: Int, isInside: Bool) {
        func reminder() -> SentMessage {
            SentMessage(kind: .reminder, recipients: [Self.client], sentAt: Self.noon, subject: "Re: Invoice 1123",
                        gmailThreadID: nil, messageID: nil, gmailMessageID: nil, document: nil, figures: nil)
        }
        let other = reminder()
        other.unconfirmedSince = Self.noon.addingTimeInterval(0.75)

        #expect(UnconfirmedResends.couldAlsoBe(other, reminder(),
                                               at: Self.noon.addingTimeInterval(Double(milliseconds) / 1_000),
                                               thread: nil) == isInside)
    }

    @Test("a lost reminder or copy whose number another open invoice carries is neither listed nor confirmed",
          arguments: [InvoiceMailKind.reminder, .copy])
    func asharedNumberConfirmsNoResend(kind: InvoiceMailKind) async throws {
        let (container, _, _, _) = try await Self.waiting(kind)
        let recorder = SentFolderRecorder(modelContainer: container)
        let lost = try #require(try await recorder.resendsToCheck().first)
        let sharing = try LostSendFixture.add(.notSent, to: container)
        let found = ResendVerdict.found(at: Self.begun.addingTimeInterval(20), gmailThreadID: nil, messageID: nil,
                                        gmailMessageID: "m1")

        #expect(try await recorder.resendsToCheck().isEmpty)
        #expect(try await recorder.settleResend(lost, as: found) == .nothingToSettle)
        try LostSendFixture.cancel(sharing, in: container)
        #expect(try await recorder.settleResend(lost, as: found) == .confirmed)
    }

    @Test("a lost reminder on a canceled invoice is still looked for")
    func acanceledInvoicesReminderIsStillLookedFor() async throws {
        let (container, id, _, _) = try await Self.waiting(.reminder)
        try LostSendFixture.cancel(id, in: container)

        #expect(try await SentFolderRecorder(modelContainer: container).resendsToCheck().count == 1)
    }

    @Test("one Sent folder message that either of two unanswered reminders could be confirms neither")
    func onemessageTwoRowsConfirmsNeither() async throws {
        let (container, id, subject, documents) = try await Self.waiting(.reminder)
        _ = await Self.resend(.reminder, id, in: container, gmail: Self.unanswered(), documents: documents.root)
        #expect(try Self.waitingRows(container).count == 2)
        let mailbox = Mailbox(precise: ["m1"], messages: [
            "m1": Self.message("m1", at: Self.begun.addingTimeInterval(20), subject: subject,
                               messageID: "<one@messages.example>"),
        ])

        await Self.check(container, mailbox).pass()

        let invoice = try Self.reread(id, in: container)
        #expect(invoice.orderedSentMessages.filter { $0.kind == .reminder }.isEmpty,
                "one message was taken for a reminder either could be")
        #expect(try Self.waitingRows(container).count == 2)
    }

    @Test("a Message-ID another row of the invoice already holds is never confirmed onto a second row")
    func amessageIDIsTakenOnce() async throws {
        let (container, id, _, documents) = try await Self.waiting(.reminder)
        _ = await Self.resend(.copy, id, in: container, gmail: Self.unanswered(), documents: documents.root)
        let recorder = SentFolderRecorder(modelContainer: container)
        let resends = try await recorder.resendsToCheck()
        #expect(resends.count == 2)
        let found = ResendVerdict.found(at: Self.begun.addingTimeInterval(20), gmailThreadID: "thread-own",
                                        messageID: "<one@messages.example>", gmailMessageID: nil)

        let first = try await recorder.settleResend(resends[0], as: found)
        let second = try await recorder.settleResend(resends[1], as: found)

        #expect(first == .confirmed)
        #expect(second == .nothingToSettle)
        let invoice = try Self.reread(id, in: container)
        #expect(invoice.orderedSentMessages.filter { $0.messageID == "<one@messages.example>" }.count == 1)
        #expect(try Self.waitingRows(container).count == 1)
    }

    @Test("a message with no Message-ID, once confirmed onto one row, is not confirmed onto another row of the invoice")
    func amessageWithoutAnIDIsTakenOnce() async throws {
        let (container, id, _, documents) = try await Self.waiting(.reminder)
        _ = await Self.resend(.copy, id, in: container, gmail: Self.unanswered(), documents: documents.root)
        let recorder = SentFolderRecorder(modelContainer: container)
        let resends = try await recorder.resendsToCheck()
        #expect(resends.count == 2)
        let found = ResendVerdict.found(at: Self.begun.addingTimeInterval(20), gmailThreadID: "thread-own",
                                        messageID: nil, gmailMessageID: nil)

        let first = try await recorder.settleResend(resends[0], as: found)
        let second = try await recorder.settleResend(resends[1], as: found)

        #expect(first == .confirmed)
        #expect(second == .nothingToSettle)
        #expect(try Self.waitingRows(container).count == 1)
    }

    @Test("a reminder or a copy is not looked for until its own kind has a probe pass",
          arguments: [InvoiceMailKind.reminder, .copy])
    func nothingBeforeItsOwnPass(kind: InvoiceMailKind) async throws {
        let (container, _, subject, _) = try await Self.waiting(kind)
        let own: SentMatchKind = kind == .copy ? .copy : .reminder
        let mailbox = Mailbox(precise: ["m1"], messages: [
            "m1": Self.message("m1", at: Self.begun.addingTimeInterval(20), subject: subject),
        ])

        await Self.check(container, mailbox, passed: Set(SentMatchKind.allCases).subtracting([own])).pass()
        #expect(try Self.waitingRows(container).count == 1)
        #expect(await mailbox.queries.isEmpty)

        await Self.check(container, mailbox, passed: [own]).pass()
        #expect(try Self.waitingRows(container).isEmpty)
    }

    @Test("a send begun in this session that may still be with Gmail is not looked for")
    func asendStillUnderWayIsNotLookedFor() async throws {
        let (container, _, _, _) = try await Self.waiting(.copy)
        let mailbox = Mailbox()

        await Self.check(container, mailbox, now: Self.begun.addingTimeInterval(60), launchedAt: Self.noon).pass()

        #expect(try Self.waitingRows(container).count == 1)
        #expect(await mailbox.queries.isEmpty, "a resend still under way was searched for")
    }
}

/// What a closure run during a send saw, read once it is over.
private final class Seen: @unchecked Sendable {
    private(set) var value: [Bool]?
    func set(_ value: [Bool]) { self.value = value }
}
