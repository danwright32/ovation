import BackstageGoogle
import Foundation
import SwiftData
import Testing

@MainActor
struct LateGmailAnswerTests {

    private static let begun = Date(timeIntervalSince1970: 1_794_531_600)
    private static let foundAt = begun.addingTimeInterval(20)
    private static let recipients = ["booker@client.example"]
    private static let settings = SendingSettings(fromName: "Dan Wright", fromEmail: "dan@studio.example",
                                                  destination: .clients)

    final class GmailAnsweringLate: MailSender, @unchecked Sendable {
        private let meanwhile: @Sendable () async throws -> Void
        private let answer: Result<SentReceipt, any Error>
        private(set) var failure: (any Error)?

        init(_ answer: Result<SentReceipt, any Error>, meanwhile: @escaping @Sendable () async throws -> Void) {
            self.answer = answer
            self.meanwhile = meanwhile
        }

        func send(_ mail: OutgoingMail) async throws -> SentReceipt {
            do { try await meanwhile() } catch { failure = error }
            return try answer.get()
        }

        func measure(_ mail: OutgoingMail) throws -> MailSizeMeasurement {
            MailSizeMeasurement(encodedBytes: 1, limitBytes: GmailSendLimits.maxRequestBytes)
        }
    }

    @Test("while Gmail holds a first send it is under way, not lost, whatever is pressed meanwhile; once it is unanswered it is lost")
    func asendStillWithGmailIsNotLost() async throws {
        let (container, id) = try Self.draft()
        @Sendable func lost() async throws -> LostFirstSend? {
            try await MainActor.run {
                LostFirstSend(try Self.reread(id, in: container), numbersShared: [],
                              underWay: SendsUnderWay.shared.invoices)
            }
        }
        struct Unanswered: Error {}
        let gmail = GmailAnsweringLate(.failure(Unanswered())) {
            let before = try await lost()
            #expect(before == nil)
            let again = await Self.send(id, in: container, gmail: GmailAnsweringLate(.failure(Unanswered())) {})
            guard case .refused = again else {
                Issue.record("a second press was not refused: \(again)")
                return
            }
            let after = try await lost()
            #expect(after == nil)
        }

        _ = await Self.send(id, in: container, gmail: gmail)

        #expect(gmail.failure == nil)
        #expect(try await lost()?.look == .notYet)
    }

    @Test("a late acceptance of a send already found in Gmail's Sent folder adds no second message",
          arguments: ["m1", nil])
    func alateAcceptanceAddsNoSecondMessage(gmailMessageID: String?) async throws {
        let (container, id) = try Self.draft()
        let gmail = GmailAnsweringLate(.success(Self.receipt(gmailMessageID))) {
            try await Self.recordFound(id, as: "m1", in: container)
        }

        let outcome = await Self.send(id, in: container, gmail: gmail)

        #expect(gmail.failure == nil)
        #expect(outcome == .sent(at: Self.begun, to: Self.recipients))
        let invoice = try Self.reread(id, in: container)
        #expect(invoice.sentStatus == .sent(route: .foundInTheMailbox, at: Self.foundAt))
        #expect(invoice.orderedSentMessages.map(\.gmailMessageID) == ["m1"])
    }

    @Test("a late acceptance of a send already found completes its record, keeping when and how it was found")
    func alateAcceptanceCompletesTheFoundRecord() async throws {
        let (container, id) = try Self.draft()
        let gmail = GmailAnsweringLate(.success(Self.receipt("m1"))) {
            try await Self.recordFound(id, as: "m1", in: container)
        }

        _ = await Self.send(id, in: container, gmail: gmail)

        #expect(gmail.failure == nil)
        let found = try #require(try Self.reread(id, in: container).orderedSentMessages.first)
        #expect(found.subject?.hasPrefix("Invoice 1123") == true)
        #expect(found.gmailThreadID == "thread-1")
        #expect(found.messageID == "<first@messages.example>")
        #expect(found.figures == InvoiceSenderTests.pageFigures)
        #expect(found.document != nil)
        #expect(found.sentAt == Self.foundAt)
        #expect(found.establishedBy == .foundInTheMailbox)
    }

    @Test("a late acceptance changes nothing a recorded message already says")
    func alateAcceptanceOverwritesNothing() async throws {
        let (container, id) = try Self.draft()
        let gmail = GmailAnsweringLate(.success(Self.receipt("m1"))) {
            try await Self.recordFound(id, as: "m1", subject: "Invoice 1123, as it went", thread: "thread-found",
                                       in: container)
        }

        _ = await Self.send(id, in: container, gmail: gmail)

        #expect(gmail.failure == nil)
        let found = try #require(try Self.reread(id, in: container).orderedSentMessages.first)
        #expect(found.subject == "Invoice 1123, as it went")
        #expect(found.gmailThreadID == "thread-found")
    }

    @Test("a late acceptance of a send Dan marked unsent still records it as sent, once")
    func alateAcceptanceAfterMarkUnsentIsRecorded() async throws {
        let (container, id) = try Self.draft()
        let gmail = GmailAnsweringLate(.success(Self.receipt("m1"))) {
            try await SendSettler(modelContainer: container).markNotSent(id)
        }

        _ = await Self.send(id, in: container, gmail: gmail)

        #expect(gmail.failure == nil)
        let invoice = try Self.reread(id, in: container)
        #expect(invoice.sentStatus == .sent(route: .ovationSentIt, at: Self.begun))
        #expect(invoice.orderedSentMessages.map(\.gmailMessageID) == ["m1"])
    }

    @Test("a late refusal of a send Dan marked unsent leaves a second send that went as it was recorded")
    func alateRefusalLeavesALaterSendAlone() async throws {
        let (container, id) = try Self.draft()
        let gmail = GmailAnsweringLate(.failure(GmailSendError.api("invalid recipient"))) {
            try await SendSettler(modelContainer: container).markNotSent(id)
            _ = await Self.send(id, in: container,
                                gmail: GmailAnsweringLate(.success(Self.receipt("m2")), meanwhile: {}))
        }

        _ = await Self.send(id, in: container, gmail: gmail)

        #expect(gmail.failure == nil)
        let invoice = try Self.reread(id, in: container)
        #expect(invoice.sentStatus == .sent(route: .ovationSentIt, at: Self.begun))
        #expect(invoice.orderedSentMessages.map(\.gmailMessageID) == ["m2"])
    }

    private static func receipt(_ gmailMessageID: String?) -> SentReceipt {
        SentReceipt(threadId: "thread-1", messageID: "<first@messages.example>", gmailMessageID: gmailMessageID)
    }

    private static func recordFound(_ id: PersistentIdentifier, as gmailMessageID: String,
                                    subject: String? = nil, thread: String? = nil, in container: ModelContainer) async throws {
        let context = ModelContext(container)
        let invoice = try #require(try context.fetch(FetchDescriptor<Invoice>()).first { $0.persistentModelID == id })
        let found = SentMessage(kind: .invoice, recipients: recipients, sentAt: foundAt, subject: subject,
                                gmailThreadID: thread, messageID: nil, gmailMessageID: gmailMessageID, document: nil,
                                figures: nil)
        found.establishedBy = .foundInTheMailbox
        context.insert(found)
        found.invoice = invoice
        invoice.recordSendState(.sent(route: .foundInTheMailbox, at: foundAt))
        try context.save()
    }

    private static func draft() throws -> (ModelContainer, PersistentIdentifier) {
        let container = try OvationSchema.container(inMemory: true)
        let context = ModelContext(container)
        let invoice = try InvoiceFixtures.invoice("Ordinary", in: context)
        invoice.client?.setEmail(recipients[0])
        invoice.number = 1_123
        for shoot in invoice.shoots {
            shoot.shotFrom = ClockTime("19:00")
            shoot.shotUntil = ClockTime("20:00")
        }
        try context.save()
        return (container, invoice.persistentModelID)
    }

    private static func reread(_ id: PersistentIdentifier, in container: ModelContainer) throws -> Invoice {
        try #require(try ModelContext(container).fetch(FetchDescriptor<Invoice>()).first { $0.persistentModelID == id })
    }

    private static func send(_ id: PersistentIdentifier, in container: ModelContainer,
                             gmail: GmailAnsweringLate) async -> InvoiceSendOutcome {
        let charged = (try? reread(id, in: container))?.taxStatusCharged
        let bytes = Data("%PDF-1.7 the one render".utf8)
        let answeredAt = begun
        return await InvoiceSender(modelContainer: container).send(
            id,
            render: RenderedInvoice(bytes: bytes, sha256: DocumentStore.hash(of: bytes), fingerprint: "f",
                                    chargedUnder: charged, figures: InvoiceSenderTests.pageFigures),
            message: "Hello,\n\nThe invoice is attached.\n\nDan", settings: settings, footer: .fixed,
            launch: .beforeAnyFixture, approvedRecipients: recipients, foundNotRecorded: { _ in nil },
            through: SendingRoute(sender: gmail, ready: { nil }),
            keepingIn: InvoiceSenderTests.sharedDocuments.root, clock: { answeredAt })
    }
}
