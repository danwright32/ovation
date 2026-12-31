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
            let row = InvoiceSender.message(.invoice, to: [Self.client], copied: [], at: Self.noon, subject: "Invoice 1123",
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

    // MARK: a missing identifier is read later

    private static func accepted(_ kind: SentMessageKind, _ gmailID: String? = "gm-1", thread: String? = "thread-1",
                                 messageID: String? = nil, at moment: Date = firstSent, on id: PersistentIdentifier,
                                 in container: ModelContainer) throws -> UUID {
        let context = ModelContext(container)
        let row = SentMessage(kind: kind, recipients: [client], copied: [], sentAt: moment, subject: "Invoice 1123",
                              gmailThreadID: thread, messageID: messageID, gmailMessageID: gmailID,
                              document: nil, figures: nil)
        context.insert(row)
        row.invoice = try invoice(id, in: context)
        try context.save()
        return row.id
    }

    private static func row(_ id: UUID, in container: ModelContainer) throws -> SentMessage {
        try #require(try SentMessages.confirmed(id, in: ModelContext(container)))
    }

    private static func answer(_ id: String, thread: String = "thread-gmail", messageID: String?) -> String {
        let header = messageID.map { #"{"name":"Message-Id","value":"\#($0)"}"# } ?? ""
        return #"{"id":"\#(id)","threadId":"\#(thread)","labelIds":["SENT"],"payload":{"headers":[\#(header)]}}"#
    }

    private static func filling(_ container: ModelContainer, perPass: Int = 50,
                                recorder: (any SentFolderRecording)? = nil,
                                _ mailbox: @escaping SentFolderCheck.Mailbox) -> SentFolderCheck {
        SentFolderCheck(recorder: recorder ?? SentFolderRecorder(modelContainer: container), mailbox: mailbox,
                        problems: ProblemsStore(journal: InMemoryProblemsJournal()), now: { checkedAt },
                        hasPassed: { _ in false }, launchedAt: checkedAt, sendsPerPass: perPass,
                        sleep: { _ in throw CancellationError() })
    }

    @Test("an invoice Gmail accepted without telling its Message-ID has it read by the next look, and a reminder then lands in its thread")
    func areminderFindsItsThread() async throws {
        let (container, id) = try Self.sent()
        let documents = InvoiceSenderTests.ScratchDocuments()
        let invoiced = try Self.accepted(.invoice, on: id, in: container)
        let mailbox = FakeMailbox(ids: [], messages: ["gm-1": Self.answer("gm-1", messageID: "<late@messages.example>")])

        await Self.filling(container) { .readable(mailbox) }.pass()

        #expect(try Self.row(invoiced, in: container).messageID == "<late@messages.example>")
        #expect(try Self.row(invoiced, in: container).gmailThreadID == "thread-1", "a thread already held was replaced")
        let gmail = InvoiceSenderTests.FakeGmail()
        let outcome = await Self.resend(.reminder, id, at: Self.checkedAt, in: container, gmail: gmail,
                                        documents: documents.root)
        let mail = try #require(gmail.sent.first, "\(outcome)")
        #expect(mail.threadId == "thread-1")
        #expect(mail.inReplyTo == "<late@messages.example>")
    }

    // MARK: a missing identifier is read as the reminder goes

    private struct Mailbox: GmailMailboxReading {
        let answer: @Sendable (String) async throws -> Data

        func search(_ query: String, maxResults: Int) async throws -> SentFolderSearchPage {
            Issue.record("a reminder searched Gmail")
            return SentFolderSearchPage(messageIDs: [], hasMore: false)
        }

        func message(_ id: String) async throws -> Data { try await answer(id) }
    }

    @Test("a reminder sent before any look, the sign in having just come back, reads the message it answers and lands in its thread",
          arguments: [("thread-1" as String?, nil as String?, "thread-1", "<late@messages.example>"),
                      (nil, "<own@messages.example>", "thread-gmail", "<own@messages.example>"),
                      (nil, nil, "thread-gmail", "<late@messages.example>")])
    func areminderReadsTheMessageItAnswers(_ thread: String?, _ messageID: String?,
                                           _ landsIn: String, _ answers: String) async throws {
        let (container, id) = try Self.sent()
        let documents = InvoiceSenderTests.ScratchDocuments()
        let invoiced = try Self.accepted(.invoice, thread: thread, messageID: messageID, on: id, in: container)
        _ = try Self.accepted(.copy, "gm-2", at: Self.firstSent.addingTimeInterval(60), on: id, in: container)
        let mailbox = FakeMailbox(ids: [], messages: ["gm-1": Self.answer("gm-1", messageID: "<late@messages.example>")])
        let gmail = InvoiceSenderTests.FakeGmail()
        var signedIn = false

        let outcome = await Self.resend(.reminder, id, at: Self.noon, in: container, gmail: gmail,
                                        reading: { signedIn ? .readable(mailbox) : .notSignedIn },
                                        ready: { signedIn = true; return nil }, documents: documents.root)

        let mail = try #require(gmail.sent.first, "\(outcome)")
        #expect(mail.threadId == landsIn)
        #expect(mail.inReplyTo == answers)
        #expect(await mailbox.messagesRead == ["gm-1"])
        #expect(try Self.row(invoiced, in: container).messageID == answers)
        #expect(try Self.row(invoiced, in: container).gmailThreadID == landsIn)
    }

    enum Unhelpful: CaseIterable, Sendable {
        case timesOut, refuses, isGone, cannotBeRead, namesNothing

        func fetch(_ request: URLRequest) throws -> (Data, URLResponse) {
            func answered(_ status: Int, _ body: String) throws -> (Data, URLResponse) {
                (Data(body.utf8), try SignatureFixtures.answer(status, to: request))
            }
            switch self {
            case .timesOut: throw URLError(.timedOut)
            case .refuses: return try answered(500, "")
            case .isGone: return try answered(404, "")
            case .cannotBeRead: return try answered(200, "not a message")
            case .namesNothing: return try answered(200, #"{"id":"gm-1","payload":{"headers":[]}}"#)
            }
        }
    }

    @Test("a reminder still goes, as an email of its own, when the message it answers cannot be read or names nothing",
          arguments: Unhelpful.allCases)
    func areminderIsNeverStoppedByTheRead(_ unhelpful: Unhelpful) async throws {
        let (container, id) = try Self.sent()
        let documents = InvoiceSenderTests.ScratchDocuments()
        _ = try Self.accepted(.invoice, on: id, in: container)
        let asked = SeenRequests()
        let mailbox = GmailRESTMailbox(token: { "a token" }, fetch: { request in
            asked.record(request)
            return try unhelpful.fetch(request)
        })
        let gmail = InvoiceSenderTests.FakeGmail()

        let outcome = await Self.resend(.reminder, id, at: Self.noon, in: container, gmail: gmail,
                                        reading: { .readable(mailbox) }, documents: documents.root)

        #expect(outcome == .sent(at: Self.noon, to: [Self.client], copied: []))
        #expect(asked.all.count == 1)
        #expect(gmail.sent.count == 1)
        #expect(gmail.sent.first?.threadId == nil)
        #expect(gmail.sent.first?.inReplyTo == nil)
    }

    @Test("a copy reads nothing, and neither does a reminder whose message holds both identifiers or no Gmail id",
          arguments: [(InvoiceMailKind.copy, "gm-1" as String?, nil as String?),
                      (.reminder, "gm-1", "<own@messages.example>"), (.reminder, nil, nil)])
    func nothingIsReadWithoutNeed(_ kind: InvoiceMailKind, _ gmailID: String?, _ messageID: String?) async throws {
        let (container, id) = try Self.sent()
        let documents = InvoiceSenderTests.ScratchDocuments()
        _ = try Self.accepted(.invoice, gmailID, messageID: messageID, on: id, in: container)
        let mailbox = FakeMailbox(ids: [], messages: ["gm-1": Self.answer("gm-1", messageID: "<late@messages.example>")])
        let gmail = InvoiceSenderTests.FakeGmail()

        _ = await Self.resend(kind, id, at: Self.noon, in: container, gmail: gmail,
                              reading: { .readable(mailbox) }, documents: documents.root)

        #expect(gmail.sent.count == 1)
        #expect(await mailbox.messagesRead == [])
    }

    enum Meanwhile: CaseIterable, Sendable {
        case paidInFull, addressChanged, removed

        var refusal: String {
            switch self {
            case .paidInFull: return InvoiceMailKind.reminderPaidInFull
            case .addressChanged: return InvoiceMail.recipientsChanged
            case .removed: return "That invoice is no longer there, so nothing was sent."
            }
        }
    }

    private static func change(_ id: PersistentIdentifier, _ meanwhile: Meanwhile, in container: ModelContainer) throws {
        let context = ModelContext(container)
        let changed = try invoice(id, in: context)
        switch meanwhile {
        case .paidInFull:
            let owed = try #require(changed.total.price)
            let day = BusinessDate.stamping(noon)
            let payment = Payment(client: changed.client, amount: owed, method: .zelle, receivedOn: day)
            context.insert(payment)
            context.insert(PaymentAllocation(payment: payment, invoice: changed, amount: owed, allocatedOn: day,
                                             source: .recordedWithThePayment))
        case .addressChanged: changed.client?.setEmail("somebody.else@client.example")
        case .removed: context.delete(changed)
        }
        try context.save()
    }

    @Test("an invoice that changed while Gmail was being read is refused in the words it always is, and nothing goes",
          arguments: Meanwhile.allCases, [true, false])
    func achangeDuringTheReadIsRefused(_ meanwhile: Meanwhile, readAnswers: Bool) async throws {
        let (container, id) = try Self.sent()
        let documents = InvoiceSenderTests.ScratchDocuments()
        _ = try Self.accepted(.invoice, on: id, in: container)
        let mailbox = Mailbox { asked in
            try await Self.change(id, meanwhile, in: container)
            guard readAnswers else { throw GmailReadFailure.unreachable }
            return Data(await Self.answer(asked, messageID: "<late@messages.example>").utf8)
        }
        let gmail = InvoiceSenderTests.FakeGmail()

        let outcome = await Self.resend(.reminder, id, at: Self.noon, in: container, gmail: gmail,
                                        reading: { .readable(mailbox) }, documents: documents.root)

        #expect(outcome == .refused(meanwhile.refusal))
        #expect(gmail.sent.isEmpty)
        #expect(try SentMessages.awaitingGmail(in: ModelContext(container)).isEmpty)
    }

    @Test("a reminder whose task is canceled while Gmail is being read is still handed to Gmail, as one canceled before is")
    func acanceledReadStopsNothing() async throws {
        let (container, id) = try Self.sent()
        let documents = InvoiceSenderTests.ScratchDocuments()
        _ = try Self.accepted(.invoice, on: id, in: container)
        let (reads, read) = AsyncStream.makeStream(of: Void.self)
        let mailbox = Mailbox { _ in
            read.yield()
            try await Task.sleep(for: .seconds(3_600))
            return Data()
        }
        let gmail = InvoiceSenderTests.FakeGmail()

        let send = Task {
            defer { read.finish() }
            return await Self.resend(.reminder, id, at: Self.noon, in: container, gmail: gmail,
                              reading: { .readable(mailbox) }, documents: documents.root)
        }
        var began = false
        for await _ in reads {
            began = true
            break
        }
        send.cancel()

        #expect(began, "nothing was read, so nothing was canceled during it")
        #expect(await send.value == .sent(at: Self.noon, to: [Self.client], copied: []))
        #expect(gmail.sent.count == 1)
    }

    @Test("every kind of message has the identifier it is missing read, and one holding both is not asked about",
          arguments: [SentMessageKind.invoice, .correction, .reminder, .copy])
    func everyKindIsFilled(_ kind: SentMessageKind) async throws {
        let (container, id) = try Self.sent()
        let noMessageID = try Self.accepted(kind, "gm-1", on: id, in: container)
        let noThread = try Self.accepted(kind, "gm-2", thread: nil, messageID: "<own@messages.example>", on: id, in: container)
        _ = try Self.accepted(kind, "gm-3", messageID: "<whole@messages.example>", on: id, in: container)
        _ = try Self.accepted(kind, nil, on: id, in: container)
        let mailbox = FakeMailbox(ids: [], messages: [
            "gm-1": Self.answer("gm-1", messageID: "<one@messages.example>"),
            "gm-2": Self.answer("gm-2", messageID: "<two@messages.example>"),
        ])

        await Self.filling(container) { .readable(mailbox) }.pass()

        #expect(await Set(mailbox.messagesRead) == ["gm-1", "gm-2"])
        #expect(try Self.row(noMessageID, in: container).messageID == "<one@messages.example>")
        #expect(try Self.row(noThread, in: container).gmailThreadID == "thread-gmail")
        #expect(try Self.row(noThread, in: container).messageID == "<own@messages.example>")
    }

    @Test("with nothing missing the look asks Gmail for nothing")
    func nothingMissingAsksNothing() async throws {
        let (container, id) = try Self.sent()
        _ = try Self.accepted(.invoice, messageID: "<whole@messages.example>", on: id, in: container)
        var asked = 0

        await Self.filling(container) { asked += 1; return .notSignedIn }.pass()

        #expect(asked == 0)
    }

    @Test("an identifier Gmail could not be reached for is asked for again by the next look, and that look asks for no other")
    func anUnreachedReadIsTriedAgain() async throws {
        let (container, id) = try Self.sent()
        let first = try Self.accepted(.invoice, "gm-1", on: id, in: container)
        _ = try Self.accepted(.reminder, "gm-2", on: id, in: container)
        let answers = ["gm-1": Self.answer("gm-1", messageID: "<one@messages.example>"),
                       "gm-2": Self.answer("gm-2", messageID: "<two@messages.example>")]
        let down = FakeMailbox(ids: [], messages: answers, messageFailure: .unreachable)
        let up = FakeMailbox(ids: [], messages: answers)
        var reached = false
        let check = Self.filling(container) { .readable(reached ? up : down) }

        await check.pass()
        #expect(await down.messagesRead.count == 1)
        #expect(try Self.row(first, in: container).messageID == nil)

        reached = true
        await check.pass()
        #expect(try Self.row(first, in: container).messageID == "<one@messages.example>")
        #expect(await Set(up.messagesRead) == ["gm-1", "gm-2"])
    }

    @Test("a message Gmail no longer has, or names no Message-ID for, is asked about once and not every hour",
          arguments: [true, false])
    func aSettledAbsenceIsNotAskedForEver(isGone: Bool) async throws {
        let (container, id) = try Self.sent()
        let invoiced = try Self.accepted(.invoice, on: id, in: container)
        let mailbox = FakeMailbox(ids: [], messages: isGone ? [:] : ["gm-1": Self.answer("gm-1", messageID: nil)])
        let check = Self.filling(container) { .readable(mailbox) }

        await check.pass()
        await check.pass()

        #expect(await mailbox.messagesRead == ["gm-1"])
        #expect(try Self.row(invoiced, in: container).messageID == nil)
    }

    @Test("one look asks about no more messages than its limit, and the next takes the rest")
    func alookIsBounded() async throws {
        let (container, id) = try Self.sent()
        var answers: [String: String] = [:]
        for one in 1...3 {
            _ = try Self.accepted(.copy, "gm-\(one)", at: Self.firstSent.addingTimeInterval(Double(one)), on: id, in: container)
        }
        answers["gm-1"] = Self.answer("gm-1", messageID: "<one@messages.example>")
        let mailbox = FakeMailbox(ids: [], messages: answers)
        let check = Self.filling(container, perPass: 2) { .readable(mailbox) }

        await check.pass()
        #expect(await mailbox.messagesRead == ["gm-3", "gm-2"])
        await check.pass()
        #expect(await mailbox.messagesRead == ["gm-3", "gm-2", "gm-1"])
    }

    @Test("an identifier that was read and could not be saved is read again by the next look")
    func anUnsavedReadIsTriedAgain() async throws {
        let (container, id) = try Self.sent()
        let invoiced = try Self.accepted(.invoice, on: id, in: container)
        let mailbox = FakeMailbox(ids: [], messages: ["gm-1": Self.answer("gm-1", messageID: "<one@messages.example>")])
        let recorder = RecorderThatCannotSave(container)
        let check = Self.filling(container, recorder: recorder) { .readable(mailbox) }

        await check.pass()
        #expect(try Self.row(invoiced, in: container).messageID == nil)
        await recorder.mend()
        await check.pass()

        #expect(try Self.row(invoiced, in: container).messageID == "<one@messages.example>")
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

    /// The row from before version 20 is written as one was: confirmed, holding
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
        let earlier = SentMessage(kind: .copy, recipients: [Self.client], copied: [], sentAt: Self.begun.addingTimeInterval(-30),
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

    @Test("a Gmail id one row was confirmed with is never confirmed onto a second row")
    func agmailIDIsTakenOnce() async throws {
        let (container, id) = try Self.sent()
        let documents = InvoiceSenderTests.ScratchDocuments()
        for _ in 1...2 {
            _ = await Self.resend(.copy, id, at: Self.begun, in: container, gmail: Self.unanswered(),
                                  documents: documents.root)
        }
        let recorder = SentFolderRecorder(modelContainer: container)
        let resends = try await recorder.resendsToCheck()
        #expect(resends.count == 2)
        let both = Set(resends.map(\.mail.send))
        let found = resends[0].mail.asGmailHoldsIt("gm-one", at: Self.begun.addingTimeInterval(20), thread: "thread-own")

        let first = try await recorder.settleResend(resends[0], as: found, weighedAgainst: both)
        let second = try await recorder.settleResend(resends[1], as: found, weighedAgainst: both)

        #expect(first == .confirmed)
        #expect(second == .nothingToSettle)
        #expect(try SentMessages.awaitingGmail(in: ModelContext(container)).count == 1)
        let holding = try Self.reread(id, in: container).orderedSentMessages.filter { $0.gmailMessageID == "gm-one" }
        #expect(holding.count == 1)
    }

    @Test("a lost correction is not settled by a message a row has come to hold since the look")
    func arecordedCorrectionIsNotSettled() async throws {
        let (world, invoice, _) = try await CorrectionSenderTests.unsettled()
        let context = ModelContext(world.container)
        let held = SentMessage(kind: .reminder, recipients: CorrectionSenderTests.recipients, copied: [],
                               sentAt: CorrectionWorld.firstSentAt.addingTimeInterval(86_400),
                               subject: "Re: Invoice 1042", gmailThreadID: "thread-r", messageID: nil,
                               gmailMessageID: "gm-held", document: nil, figures: nil)
        context.insert(held)
        held.invoice = try Self.invoice(invoice.persistentModelID, in: context)
        try context.save()
        let lost = try #require(try await SentFolderRecorder(modelContainer: world.container).correctionsToCheck().first)

        let outcome = try await CorrectionSender(modelContainer: world.container)
            .settleFoundInTheMailbox(lost,
                                     foundAt: CorrectionSenderTests.later.addingTimeInterval(30),
                                     gmailMessageID: "gm-held", now: CorrectionWorld.now.addingTimeInterval(3_600))

        #expect(outcome == .nothingToSettle)
        #expect(try CorrectionSenderTests.corrections(on: invoice, in: world).isEmpty)
    }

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
        let match = resends[0].mail.asGmailHoldsIt("gm-one", at: Self.begun.addingTimeInterval(20), thread: "thread-own")

        let verdicts = SentFolderMatch.verdicts(for: [(resends[0].mail, .matches([match])), (resends[1].mail, .matches([]))])
        guard case .found(let found, let weighed) = verdicts[0] else { Issue.record("\(verdicts[0])"); return }
        let settled = try await recorder.settleResend(resends[0], as: found, weighedAgainst: weighed)

        #expect(settled == .nothingToSettle, "the row whose look missed the message was taken as ruled out")
        #expect(try SentMessages.awaitingGmail(in: ModelContext(container)).count == 2)
    }

    // MARK: a first send's look

    @Test("a lost first send is not settled by a message another invoice's row holds")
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
        let itsMessage = SentMessage(kind: .invoice, recipients: [Self.client], copied: [], sentAt: earlierAt,
                                     subject: "Invoice 1123", gmailThreadID: "thread-old",
                                     messageID: "<gm-old@mail.example>",
                                     gmailMessageID: "gm-old", document: nil, figures: nil)
        context.insert(itsMessage)
        itsMessage.invoice = canceled
        let lost = Invoice(client: client, kind: .photography,
                             invoiceDate: BusinessCalendar.day(forKey: "2026-11-14"),
                             hourlyRate: Money(dollars: 250), taxRate: .newYorkCity, createdOn: nil)
        lost.number = 1_123
        lost.recordSendState(.attempting(SendAttempt(destination: [Self.client], copied: [], wasRedirected: false, renderSHA256: "x",
                                                       startedAt: laterAt.addingTimeInterval(-60), document: nil)))
        context.insert(lost)
        try context.save()
        let lostID = lost.persistentModelID
        let mailbox = FakeMailbox(ids: ["gm-new", "gm-old"], messages: [
            "gm-old": Self.firstSend("gm-old", at: earlierAt),
            "gm-new": Self.firstSend("gm-new", at: laterAt),
        ])

        await Self.check(container, mailbox).pass()

        let status = try #require(try ModelContext(container).fetch(FetchDescriptor<Invoice>())
            .first { $0.persistentModelID == lostID }).sentStatus
        #expect(status == .sent(route: .foundInTheMailbox, at: laterAt))
        #expect(await Set(mailbox.messagesRead) == ["gm-new"], "a message a row holds was read for another send")
    }

    // MARK: a correction's look

    @Test("a lost correction is not settled by a message a row holds, and keeps Gmail's id for the one it is")
    func acorrectionIsNotAnotherRowsMessage() async throws {
        let (world, invoice, sheet) = try await CorrectionSenderTests.unsettled()
        let context = ModelContext(world.container)
        let held = SentMessage(kind: .reminder, recipients: CorrectionSenderTests.recipients, copied: [],
                               sentAt: CorrectionWorld.firstSentAt.addingTimeInterval(86_400),
                               subject: "Re: Invoice 1042", gmailThreadID: "thread-r", messageID: nil,
                               gmailMessageID: "gm-held", document: nil, figures: nil)
        context.insert(held)
        held.invoice = try Self.invoice(invoice.persistentModelID, in: context)
        try context.save()
        let heldAt = CorrectionSenderTests.later.addingTimeInterval(10)
        let foundAt = CorrectionSenderTests.later.addingTimeInterval(30)
        let subject = InvoiceMail.correctedSubject(number: 1_042, shoots: sheet.charges.shoots.map(\.name))
        let mailbox = StandInGmail([("gm-held", heldAt), ("c1", foundAt)].map { id, moment in
            .init(id: id, at: moment, to: CorrectionSenderTests.recipients, subject: subject, pdf: "Invoice 1042.pdf")
        })
        let checkedAt = CorrectionWorld.now.addingTimeInterval(7_200)

        await SentFolderCheck(recorder: SentFolderRecorder(modelContainer: world.container),
                              mailbox: { .readable(mailbox) },
                              problems: ProblemsStore(journal: InMemoryProblemsJournal()), now: { checkedAt },
                              hasPassed: { _ in true }, launchedAt: checkedAt,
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
                               reading mailbox: @escaping SentFolderCheck.Mailbox = { .doesNotReachGmail },
                               ready: @escaping @Sendable @MainActor () async -> SenderUnavailable? = { nil },
                               documents: URL) async -> InvoiceSendOutcome {
        let charged = (try? Self.reread(id, in: container))?.taxStatusCharged
        let bytes = Data("%PDF-1.7 the copy".utf8)
        return await InvoiceSender(modelContainer: container).resend(
            id, as: kind,
            render: RenderedInvoice(bytes: bytes, sha256: DocumentStore.hash(of: bytes), fingerprint: "f",
                                    chargedUnder: charged, figures: InvoiceSenderTests.pageFigures),
            message: "Hello,\n\nA copy.\n\nThank you,\nDan", settings: settings, footer: .fixed,
            launch: .beforeAnyFixture, approvedRecipients: [client], copying: [], approvedCopied: [],
            kindHasPassed: true, through: SendingRoute(sender: gmail, ready: ready, mailbox: { mailbox() }),
            keepingIn: documents, clock: { moment })
    }

    /// One message as Gmail answers a reminder's or a copy's look.
    private static func message(_ id: String, at moment: Date, subject: String) -> String {
        let millis = Int64(moment.timeIntervalSince1970 * 1_000)
        return #"{"id":"\#(id)","threadId":"thread-\#(id)","labelIds":["SENT"],"internalDate":"\#(millis)","payload":{"headers":[{"name":"To","value":"\#(client)"},{"name":"Subject","value":"\#(subject)"}]}}"#
    }

    private static func firstSend(_ id: String, at moment: Date) -> String {
        let millis = Int64(moment.timeIntervalSince1970 * 1_000)
        return #"{"id":"\#(id)","labelIds":["SENT"],"internalDate":"\#(millis)","payload":{"headers":[{"name":"To","value":"\#(client)"},{"name":"Subject","value":"Invoice 1123"}]}}"#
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
                        hasPassed: { _ in true }, launchedAt: checkedAt,
                        sleep: { _ in throw CancellationError() })
    }
}
