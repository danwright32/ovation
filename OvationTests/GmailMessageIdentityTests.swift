import BackstageGoogle
import Foundation
import SwiftData
import Testing

/// ovation#1165. Each sent message keeps Gmail's own id for it, and every match of a
/// message found in Gmail's Sent folder to a send asks first whether a row already
/// holds that id (`RecordedGmailIDs`). Two sends close in time are then each settled
/// onto their own message, by the first send's look, a correction's, and a
/// reminder's or a copy's, while a row from before the id was kept keeps the timing
/// rules.
///
/// GMAIL IS A STAND IN, both the sender and the mailbox, and every clock is passed
/// in, so nothing here reaches Google or waits for real (L2).
@MainActor
struct GmailMessageIdentityTests {

    private static let noon = Date(timeIntervalSince1970: 1_794_531_600)
    private static let firstSent = noon.addingTimeInterval(-20 * 86_400)
    /// When the first of two sends here begins.
    private static let begun = noon.addingTimeInterval(4)
    /// A minute later, when the second begins.
    private static let minuteOn = begun.addingTimeInterval(60)
    /// When the hourly look runs: two hours on, in a later session.
    private static let checkedAt = begun.addingTimeInterval(7_200)
    private static let settings = SendingSettings(fromName: "Dan Wright", fromEmail: "dan@studio.example",
                                                  destination: .clients)
    private static let client = "booker@client.example"

    // MARK: kept when Gmail accepts a send

    @Test("Gmail accepting a send keeps the id it answered with on the row, and an empty one as none")
    func acceptanceKeepsTheID() throws {
        let kept = DocumentReference(relativePath: "a/b.pdf", sha256: "b", byteCount: 1)
        for (answered, expected) in [("18c0ffee", "18c0ffee" as String?), ("  ", nil)] {
            let receipt = SentReceipt(threadId: "thread-1", messageID: "<first@messages.example>",
                                      gmailMessageID: answered)
            let row = InvoiceSender.message(.invoice, to: [Self.client], at: Self.noon, subject: "Invoice 1123",
                                            receipt: receipt, kept: kept, figures: InvoiceSenderTests.pageFigures)
            #expect(row.gmailMessageID == expected)
            #expect(row.messageID == "<first@messages.example>", "Gmail's id was written over the Message-ID")
        }
    }

    @Test("Gmail accepting a reminder or a copy keeps the id it answered with on the row it confirms")
    func aresendKeepsTheID() async throws {
        let (container, id) = try Self.sent()
        let documents = InvoiceSenderTests.ScratchDocuments()
        let gmail = InvoiceSenderTests.FakeGmail()
        gmail.receipt = SentReceipt(threadId: "thread-own", messageID: nil, messageIDDegraded: true,
                                    gmailMessageID: "gm-copy")

        _ = await Self.resend(.copy, id, at: Self.begun, in: container, gmail: gmail, documents: documents.root)

        let row = try #require(try Self.reread(id, in: container).orderedSentMessages.last)
        #expect(row.gmailMessageID == "gm-copy")
        #expect(row.messageID == nil)
    }

    // MARK: a reminder's or a copy's look

    @Test("a send Gmail never answered, a minute after one it accepted without a Message-ID, is found as its own message")
    func alostSendAfterAnAcceptedOne() async throws {
        let (container, id) = try Self.sent()
        let documents = InvoiceSenderTests.ScratchDocuments()
        let accepted = InvoiceSenderTests.FakeGmail()
        accepted.receipt = SentReceipt(threadId: "thread-a", messageID: nil, messageIDDegraded: true,
                                       gmailMessageID: "gm-a")
        _ = await Self.resend(.copy, id, at: Self.begun, in: container, gmail: accepted, documents: documents.root)
        _ = await Self.resend(.copy, id, at: Self.minuteOn, in: container, gmail: Self.unanswered(),
                              documents: documents.root)
        let subject = try Self.subject(id, in: container)

        await Self.check(container, Self.twoMessages(subject)).pass()

        try Self.expectEachOnItsOwn(id, in: container)
    }

    @Test("a send Gmail never answered, a minute before one it accepted without a Message-ID, is found as its own message")
    func alostSendBeforeAnAcceptedOne() async throws {
        let (container, id) = try Self.sent()
        let documents = InvoiceSenderTests.ScratchDocuments()
        _ = await Self.resend(.copy, id, at: Self.begun, in: container, gmail: Self.unanswered(),
                              documents: documents.root)
        let accepted = InvoiceSenderTests.FakeGmail()
        accepted.receipt = SentReceipt(threadId: "thread-b", messageID: nil, messageIDDegraded: true,
                                       gmailMessageID: "gm-b")
        _ = await Self.resend(.copy, id, at: Self.minuteOn, in: container, gmail: accepted, documents: documents.root)
        let subject = try Self.subject(id, in: container)

        await Self.check(container, Self.twoMessages(subject)).pass()

        try Self.expectEachOnItsOwn(id, in: container)
    }

    @Test("two sends Gmail never answered, a minute apart, each found in the Sent folder, are each confirmed onto their own")
    func twolostSendsAMinuteApart() async throws {
        let (container, id) = try Self.sent()
        let documents = InvoiceSenderTests.ScratchDocuments()
        _ = await Self.resend(.copy, id, at: Self.begun, in: container, gmail: Self.unanswered(),
                              documents: documents.root)
        _ = await Self.resend(.copy, id, at: Self.minuteOn, in: container, gmail: Self.unanswered(),
                              documents: documents.root)
        #expect(try SentMessages.awaitingGmail(in: ModelContext(container)).count == 2)
        let subject = try Self.subject(id, in: container)

        await Self.check(container, Self.twoMessages(subject)).pass()

        try Self.expectEachOnItsOwn(id, in: container)
        let rows = try Self.reread(id, in: container).orderedSentMessages.filter { $0.kind == .copy }
        #expect(rows.allSatisfy { $0.establishedBy == .foundInTheMailbox })
        #expect(rows.map(\.sentAt) == [Self.begun.addingTimeInterval(5), Self.minuteOn.addingTimeInterval(5)])
    }

    /// The row from before version 19 is written as one was: confirmed, holding
    /// neither Gmail's id nor a Message-ID. Holding Gmail's id is the one difference
    /// between the two cases, so the rule that settles the second is the id.
    @Test("a row from before the id was kept still holds a lost send near it unconfirmed, and the same row holding an id does not",
          arguments: [false, true])
    func arowFromBeforeKeepsTheTimingRule(holdsAnID: Bool) async throws {
        let (container, id) = try Self.sent()
        let documents = InvoiceSenderTests.ScratchDocuments()
        _ = await Self.resend(.copy, id, at: Self.begun, in: container, gmail: Self.unanswered(),
                              documents: documents.root)
        let subject = try Self.subject(id, in: container)
        let context = ModelContext(container)
        let earlier = SentMessage(kind: .copy, recipients: [Self.client], sentAt: Self.begun.addingTimeInterval(-30),
                                  subject: subject, gmailThreadID: "thread-old", messageID: nil,
                                  gmailMessageID: holdsAnID ? "gm-old" : nil, document: nil, figures: nil)
        context.insert(earlier)
        earlier.invoice = try Self.invoice(id, in: context)
        try context.save()
        let mailbox = UnconfirmedResendTests.Mailbox(precise: ["gm-a"], messages: [
            "gm-a": Self.message("gm-a", at: Self.begun.addingTimeInterval(5), subject: subject),
        ])

        await Self.check(container, mailbox).pass()

        let waiting = try SentMessages.awaitingGmail(in: ModelContext(container))
        if holdsAnID {
            #expect(waiting.isEmpty, "a row holding Gmail's id was still taken as one only timing can tell apart")
        } else {
            #expect(waiting.count == 1, "a row from before the id was kept no longer holds the lost send back")
        }
    }

    @Test("a message a row already holds is never confirmed onto a waiting row, though it matches in every other way")
    func aheldMessageIsNeverTaken() async throws {
        let (container, id) = try Self.sent()
        let documents = InvoiceSenderTests.ScratchDocuments()
        let accepted = InvoiceSenderTests.FakeGmail()
        accepted.receipt = SentReceipt(threadId: "thread-a", messageID: "<a@messages.example>", gmailMessageID: "gm-a")
        _ = await Self.resend(.copy, id, at: Self.minuteOn, in: container, gmail: accepted, documents: documents.root)
        _ = await Self.resend(.copy, id, at: Self.begun, in: container, gmail: Self.unanswered(),
                              documents: documents.root)
        let subject = try Self.subject(id, in: container)
        let mailbox = UnconfirmedResendTests.Mailbox(precise: ["gm-a"], messages: [
            "gm-a": Self.message("gm-a", at: Self.minuteOn.addingTimeInterval(5), subject: subject),
        ])

        await Self.check(container, mailbox).pass()

        #expect(try SentMessages.awaitingGmail(in: ModelContext(container)).count == 1)
        let held = try Self.reread(id, in: container).orderedSentMessages.filter { $0.gmailMessageID == "gm-a" }
        #expect(held.count == 1)
    }

    // MARK: the checks under the write gate, reached directly

    /// A reminder and a copy, so their subjects differ and neither could be the
    /// other's message by the timing rule; the first row confirmed holds Gmail's id
    /// and no Message-ID, so only the id can stop the second settle.
    @Test("a Gmail id one row was confirmed with is never confirmed onto a second row")
    func agmailIDIsTakenOnce() async throws {
        let (container, id) = try Self.sent()
        let documents = InvoiceSenderTests.ScratchDocuments()
        _ = await Self.resend(.reminder, id, at: Self.begun, in: container, gmail: Self.unanswered(),
                              documents: documents.root)
        _ = await Self.resend(.copy, id, at: Self.begun, in: container, gmail: Self.unanswered(),
                              documents: documents.root)
        let recorder = SentFolderRecorder(modelContainer: container)
        let resends = try await recorder.resendsToCheck()
        #expect(resends.count == 2)
        let found = ResendVerdict.found(at: Self.begun.addingTimeInterval(20), gmailThreadID: "thread-own",
                                        messageID: nil, gmailMessageID: "gm-one")

        let first = try await recorder.settleResend(resends[0], as: found)
        let second = try await recorder.settleResend(resends[1], as: found)

        #expect(first == .confirmed)
        #expect(second == .nothingToSettle)
        #expect(try SentMessages.awaitingGmail(in: ModelContext(container)).count == 1)
        let holding = try Self.reread(id, in: container).orderedSentMessages.filter { $0.gmailMessageID == "gm-one" }
        #expect(holding.count == 1)
    }

    @Test("a first send found as a message a row has come to hold since the look is not recorded as sent")
    func arecordedFirstSendIsNotWritten() async throws {
        let container = try OvationSchema.container(inMemory: true)
        let context = ModelContext(container)
        let client = Client(name: "Cedar Hill Youth Orchestra", taxStatus: .notExempt)
        client.setEmail(Self.client)
        context.insert(client)
        let other = Invoice(client: client, kind: .photography,
                            invoiceDate: BusinessCalendar.day(forKey: "2026-11-10"),
                            hourlyRate: Money(dollars: 250), taxRate: .newYorkCity, createdOn: nil)
        other.number = 1_122
        other.recordSendState(.sent(route: .ovationSentIt, at: Self.firstSent))
        context.insert(other)
        let holding = SentMessage(kind: .invoice, recipients: [Self.client], sentAt: Self.firstSent,
                                  subject: "Invoice 1122", gmailThreadID: "thread-old", messageID: nil,
                                  gmailMessageID: "gm-held", document: nil, figures: nil)
        context.insert(holding)
        holding.invoice = other
        let unsure = Invoice(client: client, kind: .photography,
                             invoiceDate: BusinessCalendar.day(forKey: "2026-11-14"),
                             hourlyRate: Money(dollars: 250), taxRate: .newYorkCity, createdOn: nil)
        unsure.number = 1_123
        unsure.recordSendState(.couldNotDetermine(checkedAt: Self.noon))
        context.insert(unsure)
        try context.save()
        let unsureID = unsure.persistentModelID

        let changed = try await SentFolderRecorder(modelContainer: container)
            .record(.sentByUser(messageID: "gm-held", at: Self.noon), number: 1_123, now: Self.checkedAt)

        #expect(changed == 0)
        let status = try #require(try ModelContext(container).fetch(FetchDescriptor<Invoice>())
            .first { $0.persistentModelID == unsureID }).sentStatus
        #expect(status == .couldNotDetermine(checkedAt: Self.noon))
    }

    @Test("a lost correction is not settled by a message a row has come to hold since the look")
    func arecordedCorrectionIsNotSettled() async throws {
        let (world, invoice, _) = try await CorrectionSenderTests.unsettled()
        let context = ModelContext(world.container)
        let held = SentMessage(kind: .reminder, recipients: CorrectionSenderTests.recipients,
                               sentAt: CorrectionWorld.firstSentAt.addingTimeInterval(86_400),
                               subject: "Re: Invoice 1042", gmailThreadID: "thread-r", messageID: nil,
                               gmailMessageID: "gm-held", document: nil, figures: nil)
        context.insert(held)
        held.invoice = try Self.invoice(invoice.persistentModelID, in: context)
        try context.save()
        let attempt = try #require(try world.reread(invoice).correction?.sendAttempt)

        let outcome = try await CorrectionSender(modelContainer: world.container)
            .settleFoundInTheMailbox(invoice.persistentModelID, attempt: attempt,
                                     foundAt: CorrectionSenderTests.later.addingTimeInterval(30),
                                     gmailMessageID: "gm-held", now: CorrectionWorld.now.addingTimeInterval(3_600))

        #expect(outcome == .nothingToSettle)
        #expect(try CorrectionSenderTests.corrections(on: invoice, in: world).isEmpty)
    }

    /// Two copies begun together, so either could be the message by the timing
    /// rule. The second one's own look came back without it, as Gmail can answer
    /// two searches differently, so the pairing never weighed it against the first.
    @Test("a row read in the same pass whose own look did not see the message still holds the other back")
    func arowWhoseLookMissedTheMessageStillHoldsBack() async throws {
        let (container, id) = try Self.sent()
        let documents = InvoiceSenderTests.ScratchDocuments()
        _ = await Self.resend(.copy, id, at: Self.begun, in: container, gmail: Self.unanswered(),
                              documents: documents.root)
        _ = await Self.resend(.copy, id, at: Self.begun, in: container, gmail: Self.unanswered(),
                              documents: documents.root)
        let recorder = SentFolderRecorder(modelContainer: container)
        let resends = try await recorder.resendsToCheck()
        #expect(resends.count == 2)
        let match = UnconfirmedResends.Match(gmailMessageID: "gm-one", at: Self.begun.addingTimeInterval(20),
                                             threadID: "thread-own", messageID: nil)

        let verdicts = UnconfirmedResends.verdicts(for: [(resends[0], .matches([match])),
                                                         (resends[1], .matches([]))])
        let settled = try await recorder.settleResend(resends[0], as: verdicts[0])

        #expect(settled == .nothingToSettle, "the row whose look missed the message was taken as ruled out")
        #expect(try SentMessages.awaitingGmail(in: ModelContext(container)).count == 2)
    }

    // MARK: a first send's look

    /// The invoice the number was on before was canceled after it went; its message
    /// holds Gmail's id. The look for the invoice now on the number finds both.
    @Test("a first send whose outcome could not be told is not settled by a message another invoice's row holds")
    func afirstSendIsNotAnotherInvoicesMessage() async throws {
        let container = try OvationSchema.container(inMemory: true)
        let earlierAt = Date(timeIntervalSince1970: 1_794_400_000)
        let laterAt = Date(timeIntervalSince1970: 1_794_500_000)
        let context = ModelContext(container)
        let client = Client(name: "Cedar Hill Youth Orchestra", taxStatus: .notExempt)
        client.setEmail(Self.client)
        context.insert(client)
        let canceled = Invoice(client: client, kind: .photography,
                               invoiceDate: BusinessCalendar.day(forKey: "2026-11-12"),
                               hourlyRate: Money(dollars: 250), taxRate: .newYorkCity, createdOn: nil)
        canceled.number = 1_123
        canceled.recordSendState(.sent(route: .ovationSentIt, at: earlierAt))
        canceled.closure = .cancelled(on: try #require(BusinessCalendar.day(forKey: "2026-11-13")), reason: "wrong client")
        context.insert(canceled)
        let itsMessage = SentMessage(kind: .invoice, recipients: [Self.client], sentAt: earlierAt,
                                     subject: "Invoice 1123", gmailThreadID: "thread-old", messageID: nil,
                                     gmailMessageID: "gm-old", document: nil, figures: nil)
        context.insert(itsMessage)
        itsMessage.invoice = canceled
        let unsure = Invoice(client: client, kind: .photography,
                             invoiceDate: BusinessCalendar.day(forKey: "2026-11-14"),
                             hourlyRate: Money(dollars: 250), taxRate: .newYorkCity, createdOn: nil)
        unsure.number = 1_123
        unsure.recordSendState(.couldNotDetermine(checkedAt: Self.noon))
        context.insert(unsure)
        try context.save()
        let unsureID = unsure.persistentModelID
        let mailbox = FakeMailbox(ids: ["gm-new", "gm-old"], messages: [
            "gm-old": Self.firstSend("gm-old", at: earlierAt),
            "gm-new": Self.firstSend("gm-new", at: laterAt),
        ])

        await Self.check(container, mailbox).pass()

        let status = try #require(try ModelContext(container).fetch(FetchDescriptor<Invoice>())
            .first { $0.persistentModelID == unsureID }).sentStatus
        #expect(status == .sent(route: .foundInTheMailbox, at: laterAt))
        #expect(await mailbox.messagesRead == ["gm-new"], "a message a row holds was read for another send")
    }

    // MARK: a correction's look

    @Test("a lost correction is not settled by a message a row holds, and keeps Gmail's id for the one it is")
    func acorrectionIsNotAnotherRowsMessage() async throws {
        let (world, invoice, _) = try await CorrectionSenderTests.unsettled()
        let context = ModelContext(world.container)
        let held = SentMessage(kind: .reminder, recipients: CorrectionSenderTests.recipients,
                               sentAt: CorrectionWorld.firstSentAt.addingTimeInterval(86_400),
                               subject: "Re: Invoice 1042", gmailThreadID: "thread-r", messageID: nil,
                               gmailMessageID: "gm-held", document: nil, figures: nil)
        context.insert(held)
        held.invoice = try Self.invoice(invoice.persistentModelID, in: context)
        try context.save()
        let heldAt = CorrectionSenderTests.later.addingTimeInterval(10)
        let foundAt = CorrectionSenderTests.later.addingTimeInterval(30)
        let query = SentFolderMatch.correctionQuery(for: 1_042)
        let mailbox = QueryMailbox(answers: [query: ["gm-held", "c1"]], messages: [
            "gm-held": Self.firstSend("gm-held", at: heldAt),
            "c1": Self.firstSend("c1", at: foundAt),
        ])
        let checkedAt = CorrectionWorld.now.addingTimeInterval(7_200)

        await SentFolderCheck(recorder: SentFolderRecorder(modelContainer: world.container),
                              mailbox: { .readable(mailbox) },
                              problems: ProblemsStore(journal: InMemoryProblemsJournal()), now: { checkedAt },
                              mayRecord: { true }, maySettleCorrections: { true }, launchedAt: checkedAt,
                              sleep: { _ in throw CancellationError() }).pass()

        let found = try #require(try CorrectionSenderTests.corrections(on: invoice, in: world).first)
        #expect(found.sentAt == foundAt, "the correction was settled by the message the reminder holds")
        #expect(found.gmailMessageID == "c1")
        #expect(found.establishedBy == .foundInTheMailbox)
    }

    // MARK: helpers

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

    private static func invoice(_ id: PersistentIdentifier, in context: ModelContext) throws -> Invoice {
        try #require(try context.fetch(FetchDescriptor<Invoice>()).first { $0.persistentModelID == id })
    }

    private static func reread(_ id: PersistentIdentifier, in container: ModelContainer) throws -> Invoice {
        try invoice(id, in: ModelContext(container))
    }

    /// The subject every copy of the invoice goes under.
    private static func subject(_ id: PersistentIdentifier, in container: ModelContainer) throws -> String {
        try #require(try reread(id, in: container).everySentMessageRow.compactMap(\.subject).first)
    }

    private static func unanswered() -> InvoiceSenderTests.FakeGmail {
        let gmail = InvoiceSenderTests.FakeGmail()
        gmail.answer = .neverAnswers(URLError(.timedOut))
        return gmail
    }

    private static func resend(_ kind: InvoiceMailKind, _ id: PersistentIdentifier, at moment: Date,
                               in container: ModelContainer, gmail: InvoiceSenderTests.FakeGmail,
                               documents: URL) async -> InvoiceSendOutcome {
        let charged = (try? Self.reread(id, in: container))?.taxStatusCharged
        let bytes = Data("%PDF-1.7 the copy".utf8)
        return await InvoiceSender(modelContainer: container).resend(
            id, as: kind,
            render: RenderedInvoice(bytes: bytes, sha256: DocumentStore.hash(of: bytes), fingerprint: "f",
                                    chargedUnder: charged, figures: InvoiceSenderTests.pageFigures),
            message: "Hello,\n\nA copy.\n\nThank you,\nDan", settings: settings, footer: .fixed,
            launch: .beforeAnyFixture, approvedRecipients: [client],
            through: InvoiceSenderTests.Readiness().route(gmail), keepingIn: documents, clock: { moment })
    }

    /// One message as Gmail answers a reminder's or a copy's look.
    private static func message(_ id: String, at moment: Date, subject: String) -> String {
        let millis = Int64(moment.timeIntervalSince1970 * 1_000)
        return #"{"id":"\#(id)","threadId":"thread-\#(id)","labelIds":["SENT"],"internalDate":"\#(millis)","payload":{"headers":[{"name":"To","value":"\#(client)"},{"name":"Subject","value":"\#(subject)"}]}}"#
    }

    /// One message as Gmail answers a first send's or a correction's look.
    private static func firstSend(_ id: String, at moment: Date) -> String {
        let millis = Int64(moment.timeIntervalSince1970 * 1_000)
        return #"{"id":"\#(id)","labelIds":["SENT"],"internalDate":"\#(millis)","payload":{"headers":[{"name":"To","value":"\#(client)"}]}}"#
    }

    /// Two messages under the same subject to the same client: `gm-a` just after
    /// the first send began and `gm-b` just after the second, each inside the other
    /// send's window where it can be.
    private static func twoMessages(_ subject: String) -> UnconfirmedResendTests.Mailbox {
        UnconfirmedResendTests.Mailbox(precise: ["gm-b", "gm-a"], messages: [
            "gm-a": message("gm-a", at: begun.addingTimeInterval(5), subject: subject),
            "gm-b": message("gm-b", at: minuteOn.addingTimeInterval(5), subject: subject),
        ])
    }

    /// The copy begun first holds `gm-a` and the one begun a minute later `gm-b`,
    /// each confirmed, none left waiting.
    private static func expectEachOnItsOwn(_ id: PersistentIdentifier, in container: ModelContainer) throws {
        #expect(try SentMessages.awaitingGmail(in: ModelContext(container)).isEmpty, "a copy was left unconfirmed")
        let copies = try reread(id, in: container).orderedSentMessages.filter { $0.kind == .copy }
        #expect(copies.map(\.gmailMessageID) == ["gm-a", "gm-b"])
    }

    private static func check(_ container: ModelContainer, _ mailbox: any GmailMailboxReading) -> SentFolderCheck {
        SentFolderCheck(recorder: SentFolderRecorder(modelContainer: container),
                        mailbox: { .readable(mailbox) },
                        problems: ProblemsStore(journal: InMemoryProblemsJournal()), now: { checkedAt },
                        mayRecord: { true }, maySettleCorrections: { false }, launchedAt: checkedAt,
                        sleep: { _ in throw CancellationError() })
    }
}
