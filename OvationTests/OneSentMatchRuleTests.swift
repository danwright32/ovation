import BackstageGoogle
import Foundation
import SwiftData
import Testing

@MainActor
struct OneSentMatchRuleTests {

    private static let begun = Date(timeIntervalSince1970: 1_794_531_600)
    private static let foundAt = begun.addingTimeInterval(20)
    private static let looked = begun.addingTimeInterval(7_200)
    private static let client = ["accounts@client.example", "booker@client.example"]
    private static let settings = SendingSettings(fromName: "Dan Wright", fromEmail: "dan@studio.example",
                                                  destination: .clients)

    @Test("a first send found in Gmail's Sent folder keeps its subject, its thread, its Message-ID and Gmail's own id, and the next reminder replies in that thread",
          arguments: [false, true])
    func areminderAfterAFoundFirstSendReplies(markedUnsent: Bool) async throws {
        let (container, id, mail) = try await Self.lostFirstSend()
        if markedUnsent { try await SendSettler(modelContainer: container).markNotSent(id) }

        await Self.look(container, StandInGmail([Self.asGmailHoldsIt(mail)]))

        let found = try #require(try Self.reread(id, in: container).orderedSentMessages.first)
        #expect(found.establishedBy == .foundInTheMailbox)
        #expect(found.subject == mail.subject)
        #expect(found.gmailThreadID == "thread-lost")
        #expect(found.messageID == "<lost@messages.example>")
        #expect(found.gmailMessageID == "lost")
        let reminder = try await Self.remind(id, in: container)
        #expect(reminder.threadId == "thread-lost")
        #expect(reminder.inReplyTo == "<lost@messages.example>")
        #expect(reminder.subject == "Re: " + mail.subject)
    }

    @Test("a correction found in Gmail's Sent folder keeps the same four, and the next reminder replies in its thread")
    func areminderAfterAFoundCorrectionReplies() async throws {
        let (world, invoice, sheet) = try await CorrectionSenderTests.unsettled(paying: 100, to: Self.client)
        let subject = InvoiceMail.correctedSubject(number: 1_042, shoots: sheet.charges.shoots.map(\.name))
        let gmail = StandInGmail([
            .init(id: "lost", thread: "thread-lost", at: CorrectionSenderTests.later.addingTimeInterval(20),
                  to: Self.client, subject: subject, messageID: "<lost@messages.example>",
                  pdf: "Invoice 1042.pdf"),
        ])

        await Self.look(world.container, gmail, at: CorrectionSenderTests.later.addingTimeInterval(7_200))

        let found = try #require(try CorrectionSenderTests.corrections(on: invoice, in: world).first)
        #expect(found.establishedBy == .foundInTheMailbox)
        #expect(found.subject == subject)
        #expect(found.gmailThreadID == "thread-lost")
        #expect(found.messageID == "<lost@messages.example>")
        #expect(found.gmailMessageID == "lost")
        let reminder = try await Self.remind(invoice.persistentModelID, in: world.container)
        #expect(reminder.threadId == "thread-lost")
        #expect(reminder.inReplyTo == "<lost@messages.example>")
        #expect(reminder.subject == "Re: " + subject)
    }

    enum Kind: String, CaseIterable, Sendable {
        case firstSend, firstSendMarkedUnsent, correction, reminder, copy
    }

    enum NotTheSend: CaseIterable, Sendable {
        case aNoteTypedByHand, theSameSubjectWithoutThePDF, anotherSubjectWithThePDF, anotherInvoicesEmail
        case anAbandonedDraft, onlySomeOfTheAddresses, oneAddressMore, aMessageAlreadyRecorded
        case beforeItBegan, afterItsTenMinutes

        func made(from sent: StandInGmail.Message) -> StandInGmail.Message {
            var other = sent
            switch self {
            case .aNoteTypedByHand:
                other.subject = "About your invoice"
                other.pdf = nil
                other.text = "Did Invoice 1123 reach you? Invoice 1042 went with it. Corrected invoice 1042 too."
            case .theSameSubjectWithoutThePDF: other.pdf = nil
            case .anotherSubjectWithThePDF: other.subject = "Another go at this. " + (sent.subject ?? "")
            case .anotherInvoicesEmail:
                other.subject = sent.subject?.replacingOccurrences(of: "1123", with: "1124")
                    .replacingOccurrences(of: "1042", with: "1043")
                other.pdf = "Invoice 1124.pdf"
            case .anAbandonedDraft: other.labels = ["DRAFT"]
            case .onlySomeOfTheAddresses: other.to = Array((sent.to ?? []).prefix(1))
            case .oneAddressMore: other.to = (sent.to ?? []) + ["dan.own@icloud.example"]
            case .aMessageAlreadyRecorded: break
            case .beforeItBegan: other.at = sent.at?.addingTimeInterval(-21)
            case .afterItsTenMinutes: other.at = sent.at?.addingTimeInterval(581)
            }
            return other
        }
    }

    @Test("an email that is not the send settles nothing, for every kind, and the send itself beside it settles it",
          arguments: Kind.allCases, NotTheSend.allCases)
    func whatIsNotTheSendSettlesNothing(kind: Kind, other: NotTheSend) async throws {
        let lost = try await Self.lost(kind)
        #expect(lost.sent.to?.count == 2)
        var look = other.made(from: lost.sent)
        look.id = "other"
        look.messageID = "<other@messages.example>"
        if other == .aMessageAlreadyRecorded { try Self.recordOnAnotherInvoice("other", in: lost.container) }

        await Self.look(lost.container, StandInGmail([look]), at: lost.looked)
        #expect(try lost.isStillLost())
        #expect(try Self.holding("other", in: lost.container) == (other == .aMessageAlreadyRecorded ? 1 : 0))

        await Self.look(lost.container, StandInGmail([look, lost.sent]), at: lost.looked)
        #expect(try !lost.isStillLost())
        #expect(try Self.holding("lost", in: lost.container) == 1)
    }

    @Test("two emails that could each be the send settle nothing, for every kind", arguments: Kind.allCases)
    func twoEmailsSettleNothing(kind: Kind) async throws {
        let lost = try await Self.lost(kind)
        var twin = lost.sent
        twin.id = "twin"
        twin.messageID = "<twin@messages.example>"
        twin.at = lost.sent.at?.addingTimeInterval(30)

        await Self.look(lost.container, StandInGmail([lost.sent, twin]), at: lost.looked)

        #expect(try lost.isStillLost())
    }

    @Test("one email that two reminders, or two copies, could each be is neither's", arguments: [Kind.reminder, .copy])
    func oneEmailForTwoResendsSettlesNeither(kind: Kind) async throws {
        let lost = try await Self.lost(kind)
        let id = try #require(try ModelContext(lost.container).fetch(FetchDescriptor<Invoice>()).first).persistentModelID
        _ = await Self.resend(kind == .copy ? .copy : .reminder, id, in: lost.container, gmail: Self.unanswered())
        #expect(try SentMessages.awaitingGmail(in: ModelContext(lost.container)).count == 2)

        await Self.look(lost.container, StandInGmail([lost.sent]), at: lost.looked)

        #expect(try SentMessages.awaitingGmail(in: ModelContext(lost.container)).count == 2)
        #expect(try Self.holding("lost", in: lost.container) == 0)
    }

    private struct Lost {
        let container: ModelContainer
        let sent: StandInGmail.Message
        let looked: Date
        let isStillLost: () throws -> Bool
    }

    private static func lost(_ kind: Kind) async throws -> Lost {
        switch kind {
        case .firstSend, .firstSendMarkedUnsent:
            let (container, id, mail) = try await lostFirstSend()
            if kind == .firstSendMarkedUnsent { try await SendSettler(modelContainer: container).markNotSent(id) }
            return Lost(container: container, sent: asGmailHoldsIt(mail), looked: looked) {
                try !reread(id, in: container).sentStatus.wasSent
            }
        case .correction:
            let (world, invoice, sheet) = try await CorrectionSenderTests.unsettled(to: client)
            let subject = InvoiceMail.correctedSubject(number: 1_042, shoots: sheet.charges.shoots.map(\.name))
            let sent = StandInGmail.Message(
                id: "lost", at: CorrectionSenderTests.later.addingTimeInterval(20), to: client,
                subject: subject, messageID: "<lost@messages.example>", pdf: "Invoice 1042.pdf")
            return Lost(container: world.container, sent: sent,
                        looked: CorrectionSenderTests.later.addingTimeInterval(7_200)) {
                try world.reread(invoice).correction != nil
            }
        case .reminder, .copy:
            let (container, id) = try sentInvoice()
            let gmail = unanswered()
            _ = await resend(kind == .copy ? .copy : .reminder, id, in: container, gmail: gmail)
            let mail = try #require(gmail.sent.first)
            return Lost(container: container, sent: asGmailHoldsIt(mail), looked: looked) {
                try !SentMessages.awaitingGmail(in: ModelContext(container)).isEmpty
            }
        }
    }

    private static func holding(_ gmailMessageID: String, in container: ModelContainer) throws -> Int {
        try SentMessages.everyRow(in: ModelContext(container)).filter { $0.gmailMessageID == gmailMessageID }.count
    }

    private static func recordOnAnotherInvoice(_ gmailMessageID: String, in container: ModelContainer) throws {
        let other = try LostSendFixture.add(.sent(route: .ovationSentIt, at: begun), number: 1_130, to: container)
        let context = ModelContext(container)
        let row = SentMessage(kind: .invoice, recipients: client, copied: [], sentAt: foundAt, subject: "Invoice 1130",
                              gmailThreadID: "thread-other", messageID: "<elsewhere@messages.example>",
                              gmailMessageID: gmailMessageID, document: nil, figures: nil)
        context.insert(row)
        row.invoice = try #require(try context.fetch(FetchDescriptor<Invoice>()).first { $0.persistentModelID == other })
        try context.save()
    }

    private static func asGmailHoldsIt(_ mail: OutgoingMail, at moment: Date = foundAt) -> StandInGmail.Message {
        .init(id: "lost", thread: "thread-lost", at: moment, to: mail.to, subject: mail.subject,
              messageID: "<lost@messages.example>", pdf: mail.attachments.first?.filename)
    }

    static func look(_ container: ModelContainer, _ gmail: StandInGmail, at moment: Date = looked) async {
        await SentFolderCheck(recorder: SentFolderRecorder(modelContainer: container), mailbox: { .readable(gmail) },
                              problems: ProblemsStore(journal: InMemoryProblemsJournal()), now: { moment },
                              hasPassed: { _ in true }, launchedAt: moment,
                              sleep: { _ in throw CancellationError() }).pass()
    }

    static func unanswered() -> InvoiceSenderTests.FakeGmail {
        let gmail = InvoiceSenderTests.FakeGmail()
        gmail.answer = .neverAnswers(URLError(.timedOut))
        return gmail
    }

    static func sentInvoice() throws -> (ModelContainer, PersistentIdentifier) {
        let (container, id) = try draft()
        try LostSendFixture.sendAgain(id, .sent(route: .ovationSentIt, at: begun.addingTimeInterval(-86_400)),
                                      in: container)
        return (container, id)
    }

    static func draft() throws -> (ModelContainer, PersistentIdentifier) {
        let container = try OvationSchema.container(inMemory: true)
        let context = ModelContext(container)
        let invoice = try InvoiceFixtures.invoice("Ordinary", in: context)
        invoice.client?.setEmail(client.joined(separator: ", "))
        invoice.number = 1_123
        for shoot in invoice.shoots {
            shoot.shotFrom = ClockTime("19:00")
            shoot.shotUntil = ClockTime("20:00")
        }
        try context.save()
        return (container, invoice.persistentModelID)
    }

    private static func lostFirstSend() async throws -> (ModelContainer, PersistentIdentifier, OutgoingMail) {
        let (container, id) = try draft()
        let gmail = unanswered()
        let page = try render(id, in: container)
        let moment = begun
        _ = await InvoiceSender(modelContainer: container).send(
            id, render: page, message: "Hello,\n\nThe invoice is attached.\n\nDan", settings: settings,
            footer: .fixed, launch: .beforeAnyFixture, approvedRecipients: client,
            copying: [], approvedCopied: [], foundNotRecorded: { _, _ in nil },
            through: InvoiceSenderTests.Readiness().route(gmail),
            keepingIn: InvoiceSenderTests.sharedDocuments.root, clock: { moment })
        return (container, id, try #require(gmail.sent.first))
    }

    private static func render(_ id: PersistentIdentifier, in container: ModelContainer) throws -> RenderedInvoice {
        let document = try InvoiceDocument(invoice: reread(id, in: container), footer: .fixed)
        let bytes = Data("%PDF-1.7 the one render".utf8)
        return RenderedInvoice(bytes: bytes, sha256: DocumentStore.hash(of: bytes),
                               fingerprint: ReviewSession.fingerprint(of: document),
                               chargedUnder: document.chargedUnder, figures: document.figures)
    }

    static func resend(_ kind: InvoiceMailKind, _ id: PersistentIdentifier, in container: ModelContainer,
                       gmail: any MailSender) async -> InvoiceSendOutcome {
        guard let page = try? render(id, in: container) else { return .refused("no page") }
        let moment = begun
        return await InvoiceSender(modelContainer: container).resend(
            id, as: kind, render: page, message: "Hello,\n\nThe invoice again.\n\nDan", settings: settings,
            footer: .fixed, launch: .beforeAnyFixture, approvedRecipients: client, copying: [], approvedCopied: [],
            kindHasPassed: true, through: InvoiceSenderTests.Readiness().route(gmail),
            keepingIn: InvoiceSenderTests.sharedDocuments.root, clock: { moment })
    }

    private static func remind(_ id: PersistentIdentifier, in container: ModelContainer) async throws -> OutgoingMail {
        let gmail = InvoiceSenderTests.FakeGmail()
        let outcome = await resend(.reminder, id, in: container, gmail: gmail)
        guard case .sent = outcome else { Issue.record("the reminder did not go: \(outcome)"); throw CancellationError() }
        return try #require(gmail.sent.first)
    }

    private static func reread(_ id: PersistentIdentifier, in container: ModelContainer) throws -> Invoice {
        try LostSendFixture.reread(id, in: container)
    }
}
