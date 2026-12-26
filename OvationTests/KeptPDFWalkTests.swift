import BackstageGoogle
import Foundation
import SwiftData
import Testing

/// ovation#955. Every way a send can end, for a first send, a correction, a reminder
/// and a copy, walked through the app's own writers from a send that kept its PDF.
/// Whatever the walk ends on, every PDF left in the documents folder is named: by
/// the take back's reading and by the backup's, and the launch tidy moves none of
/// them. Only a PDF a refusal deliberately took back may be gone.
///
/// GMAIL IS A STAND IN in every case, so nothing here can reach a real mailbox.
@MainActor
struct KeptPDFWalkTests {

    typealias FakeGmail = InvoiceSenderTests.FakeGmail
    private typealias Readiness = InvoiceSenderTests.Readiness
    private typealias ScratchDocuments = InvoiceSenderTests.ScratchDocuments

    private static let later = CorrectionWorld.now.addingTimeInterval(4)
    private static let foundAt = later.addingTimeInterval(60)
    private static let settings = SendingSettings(fromName: "Dan Wright", fromEmail: "dan@studio.example",
                                                  destination: .clients)
    private static let recipients = ["booker@client.example"]
    private static let noAnswer = FakeGmail.Answer.neverAnswers(URLError(.timedOut))
    private static let refusal = FakeGmail.Answer.refuses(GmailSendError.api("invalid recipient"))

    /// One way a send ends, as the steps that lead there.
    enum Path: String, CaseIterable, Sendable {
        case firstSendAccepted = "a first send Gmail accepted"
        case firstSendRefused = "a first send Gmail refused"
        case firstSendUnanswered = "a first send Gmail never answered"
        case firstSendFound = "a first send never answered, found in Gmail's Sent folder"
        case firstSendMarkedUnsent = "a first send never answered, marked unsent"
        case firstSendMarkedUnsentThenFound = "marked unsent, then found in Gmail's Sent folder"
        case firstSendMarkedUnsentThenSentAgain = "marked unsent, then sent again and accepted"
        case firstSendMarkedUnsentTwice = "marked unsent, sent again unanswered, marked unsent again"
        case correctionAccepted = "a correction Gmail accepted"
        case correctionRefused = "a correction Gmail refused"
        case correctionUnanswered = "a correction Gmail never answered"
        case correctionWentOut = "a correction never answered, said to have gone out"
        case correctionDidNotGoOut = "a correction never answered, said not to have gone out"
        case correctionDidNotGoOutThenSentAgain = "said not to have gone out, then sent again and accepted"
        case correctionFound = "a correction never answered, found in Gmail's Sent folder"
        case reminderAccepted = "a reminder Gmail accepted"
        case reminderRefused = "a reminder Gmail refused"
        case reminderUnanswered = "a reminder Gmail never answered"
        case reminderUnansweredThenFound = "a reminder never answered, found in Gmail's Sent folder"
        case copyUnansweredThenFound = "a copy never answered, found in Gmail's Sent folder"

        /// Whether the walk ends on a refusal that took its only PDF back.
        var takesItsPDFBack: Bool {
            switch self {
            case .firstSendRefused, .correctionRefused, .reminderRefused: return true
            default: return false
            }
        }

        /// A store on disk stays open for longer than the scratch store waits once a
        /// found reminder or copy is settled, so those two walk an in memory store,
        /// whose sent message rows are the backup's own table either way.
        var walksInMemory: Bool {
            self == .reminderUnansweredThenFound || self == .copyUnansweredThenFound
        }
    }

    @Test("every way a send ends leaves every kept PDF named, so the launch tidy moves none",
          arguments: Path.allCases)
    func everyEndingKeepsItsPDFsNamed(_ path: Path) async throws {
        guard !path.walksInMemory else {
            try await Self.measure(path, in: try OvationSchema.container(inMemory: true), storeAt: nil)
            return
        }
        try await ScratchStore.with("kept-pdf-walk") { url in
            try await Self.measure(path, in: try OvationSchema.container(at: url), storeAt: url)
        }
    }

    private static func measure(_ path: Path, in container: ModelContainer, storeAt url: URL?) async throws {
        let documents = ScratchDocuments()
        try FileManager.default.createDirectory(at: documents.root, withIntermediateDirectories: true)

        try await walk(path, in: container, documents: documents.root)

        let files = Set(try documents.store.allFiles())
        if path.takesItsPDFBack {
            #expect(files.isEmpty, "a refusal left its PDF")
            return
        }
        #expect(!files.isEmpty, "the walk kept no PDF, so it measured nothing")
        let named = try container.reading { try NamedDocuments.paths(in: $0) }
        #expect(files.subtracting(named).isEmpty,
                "PDFs no record names after \(path.rawValue): \(files.subtracting(named).sorted())")

        if let url {
            try #require(checkpointed(url), "the store could not be checkpointed, so it cannot be read")
            let backup = Set(try StoreDocumentReferences.read(storeURL: url).map(\.relativePath))
            #expect(files.subtracting(backup).isEmpty,
                    "PDFs the backup lists as unreferenced after \(path.rawValue): \(files.subtracting(backup).sorted())")
        }

        let gate = MoneyWriteGates.gate(for: container)
        let held = await gate.lock()
        defer { gate.unlock() }
        var trashed: [String] = []
        let sweep = try documents.store.trashUnnamedPDFs(namedIn: container, holding: held,
                                                         writtenBefore: .distantFuture,
                                                         trash: { trashed.append($0.lastPathComponent) })
        #expect(sweep.moved == 0, "the launch tidy would move \(trashed) after \(path.rawValue)")
    }

    @Test("a send marked unsent and then found in Gmail's Sent folder names its kept PDF on the message")
    func aFoundSendNamesTheKeptPDF() async throws {
        let container = try OvationSchema.container(inMemory: true)
        let documents = ScratchDocuments()
        let id = try Self.draft(in: container)
        _ = try await Self.firstSend(id, "first", answer: Self.noAnswer, in: container, documents: documents.root)
        let kept = try #require(Self.keptDocument(of: try Self.invoice(id, in: container)))

        try await SendSettler(modelContainer: container).markNotSent(id)
        #expect(try await Self.settleTheLostSend(foundAt: Self.foundAt, as: "found-1", in: container) == .recorded)

        let invoice = try Self.invoice(id, in: container)
        #expect(invoice.sentStatus == .sent(route: .foundInTheMailbox, at: Self.foundAt))
        let message = try #require(invoice.issuingMessage, "the found send left no message naming its PDF")
        #expect(message.document == kept)
        #expect(message.establishedBy == .foundInTheMailbox)
        #expect(message.recipients == Self.recipients)
        #expect(message.sentAt == Self.foundAt)
        #expect(message.subject == InvoiceMail.subject(number: try #require(invoice.number),
                                                       shoots: invoice.shootNamesInOrder))
        #expect(message.messageID == nil)
        #expect(message.gmailMessageID == "found-1", "the message found is matched to no row, so a resend could take it")
    }

    @Test("a message from before the marked send began is not that send, and the answer still names its PDF")
    func anEarlierMessageNamesNoPDF() async throws {
        let container = try OvationSchema.container(inMemory: true)
        let documents = ScratchDocuments()
        let id = try Self.draft(in: container)
        _ = try await Self.firstSend(id, "first", answer: Self.noAnswer, in: container, documents: documents.root)
        let kept = try #require(Self.keptDocument(of: try Self.invoice(id, in: container)))

        try await SendSettler(modelContainer: container).markNotSent(id)
        let before = Self.later.addingTimeInterval(-3_600)
        #expect(try await Self.settleTheLostSend(foundAt: before, as: "found-0", in: container) == .nothingToSettle)

        let invoice = try Self.invoice(id, in: container)
        #expect(invoice.sentStatus == .notSent)
        #expect(invoice.issuingMessage == nil)
        #expect(try container.reading { try NamedDocuments.paths(in: $0) } == [kept.relativePath])
    }

    // MARK: the walk

    private static func walk(_ path: Path, in container: ModelContainer, documents: URL) async throws {
        switch path {
        case .firstSendAccepted, .firstSendRefused, .firstSendUnanswered, .firstSendFound, .firstSendMarkedUnsent,
             .firstSendMarkedUnsentThenFound, .firstSendMarkedUnsentThenSentAgain, .firstSendMarkedUnsentTwice:
            let id = try draft(in: container)
            let answer: FakeGmail.Answer = switch path {
            case .firstSendAccepted: .accepts
            case .firstSendRefused: refusal
            default: noAnswer
            }
            _ = try await firstSend(id, "first", answer: answer, in: container, documents: documents)
            switch path {
            case .firstSendAccepted, .firstSendRefused, .firstSendUnanswered: return
            case .firstSendFound:
                guard try await settleTheLostSend(foundAt: foundAt, as: "found-1", in: container) == .recorded else {
                    throw Walked.endedElsewhere("the lost send was not settled")
                }
                return
            default: break
            }
            try await SendSettler(modelContainer: container).markNotSent(id)
            switch path {
            case .firstSendMarkedUnsentThenFound:
                guard try await settleTheLostSend(foundAt: foundAt, as: "found-1", in: container) == .recorded else {
                    throw Walked.endedElsewhere("the lost send was not settled")
                }
            case .firstSendMarkedUnsentThenSentAgain:
                let outcome = try await firstSend(id, "second", answer: .accepts, in: container, documents: documents)
                guard case .sent = outcome else { throw Walked.endedElsewhere("\(outcome)") }
            case .firstSendMarkedUnsentTwice:
                _ = try await firstSend(id, "second", answer: noAnswer, in: container, documents: documents)
                try await SendSettler(modelContainer: container).markNotSent(id)
            default: break
            }

        case .correctionAccepted, .correctionRefused, .correctionUnanswered, .correctionWentOut,
             .correctionDidNotGoOut, .correctionDidNotGoOutThenSentAgain, .correctionFound:
            let world = try CorrectionWorld(container: container)
            let invoice = try world.sentInvoice()
            try await world.correctByRemovingTheRehearsal(invoice)
            let id = invoice.persistentModelID
            let answer: FakeGmail.Answer = switch path {
            case .correctionAccepted: .accepts
            case .correctionRefused: refusal
            default: noAnswer
            }
            _ = try await correctionSend(invoice, "first", answer: answer, in: world, documents: documents)
            let sender = CorrectionSender(modelContainer: container)
            switch path {
            case .correctionWentOut:
                try await sender.itWentOut(id, now: foundAt)
            case .correctionDidNotGoOut:
                try await sender.itDidNotGoOut(id)
            case .correctionDidNotGoOutThenSentAgain:
                try await sender.itDidNotGoOut(id)
                let outcome = try await correctionSend(invoice, "second", answer: .accepts, in: world,
                                                       documents: documents)
                guard case .sent = outcome else { throw Walked.endedElsewhere("\(outcome)") }
            case .correctionFound:
                let recorder = SentFolderRecorder(modelContainer: container)
                let lost = try #require(try await recorder.correctionsToCheck().first)
                let settled = try await recorder.settleCorrection(lost, foundAt: foundAt,
                                                                  gmailMessageID: "gm-found-correction", now: foundAt)
                guard settled == .applied else { throw Walked.endedElsewhere("\(settled)") }
            default: break
            }

        case .reminderAccepted, .reminderRefused, .reminderUnanswered, .reminderUnansweredThenFound,
             .copyUnansweredThenFound:
            let world = try CorrectionWorld(container: container)
            let id = try world.sentInvoice().persistentModelID
            let kind: InvoiceMailKind = path == .copyUnansweredThenFound ? .copy : .reminder
            let gmail = FakeGmail()
            gmail.answer = switch path {
            case .reminderAccepted: .accepts
            case .reminderRefused: refusal
            default: noAnswer
            }
            let answeredAt = later
            _ = await InvoiceSender(modelContainer: container).resend(
                id, as: kind, render: try render(of: id, "resend", in: container),
                message: "Hello,\n\nThe invoice again.\n\nDan", settings: settings, footer: .fixed,
                launch: .beforeAnyFixture, approvedRecipients: recipients,
                copying: [], approvedCopied: [], kindHasPassed: true, through: Readiness().route(gmail),
                keepingIn: documents, clock: { answeredAt })
            guard path == .reminderUnansweredThenFound || path == .copyUnansweredThenFound else { return }
            let recorder = SentFolderRecorder(modelContainer: container)
            let waiting = try #require(try await recorder.resendsToCheck().first)
            let settled = try await recorder.settleResend(
                waiting, as: waiting.mail.asGmailHoldsIt("gm-found", at: foundAt, thread: waiting.mail.threadAskedFor,
                                                         messageID: "<found@messages.example>"), weighedAgainst: [])
            guard settled == .confirmed else { throw Walked.endedElsewhere("\(settled)") }
        }
    }

    enum Walked: Error { case endedElsewhere(String) }

    private static func settleTheLostSend(foundAt: Date, as gmailMessageID: String,
                                          in container: ModelContainer) async throws -> InvoiceSender.FoundOutcome {
        let recorder = SentFolderRecorder(modelContainer: container)
        let lost = try #require(try await recorder.lostSendsToCheck().first)
        return try await recorder.settleSend(lost, foundAt: foundAt, gmailMessageID: gmailMessageID, now: foundAt)
    }

    // MARK: the sends

    private static func firstSend(_ id: PersistentIdentifier, _ page: String, answer: FakeGmail.Answer,
                                  in container: ModelContainer, documents: URL) async throws -> InvoiceSendOutcome {
        let gmail = FakeGmail()
        gmail.answer = answer
        let answeredAt = later
        return await InvoiceSender(modelContainer: container).send(
            id, render: try render(of: id, page, in: container), message: "Hello,\n\nThe invoice is attached.\n\nDan",
            settings: settings, footer: .fixed, launch: .beforeAnyFixture, approvedRecipients: recipients,
            copying: [], approvedCopied: [], foundNotRecorded: { _, _ in nil },
            through: Readiness().route(gmail), keepingIn: documents, clock: { answeredAt })
    }

    private static func correctionSend(_ invoice: Invoice, _ page: String, answer: FakeGmail.Answer,
                                       in world: CorrectionWorld, documents: URL) async throws -> InvoiceSendOutcome {
        let settlement = try #require(CorrectionSettlement(of: try world.reread(invoice)))
        let bytes = Data("%PDF-1.7 the corrected page, \(page)".utf8)
        let render = RenderedInvoice(bytes: bytes, sha256: DocumentStore.hash(of: bytes), fingerprint: "f",
                                     chargedUnder: settlement.charges.taxStatus, figures: settlement.figures)
        let gmail = FakeGmail()
        gmail.answer = answer
        let answeredAt = later
        return await CorrectionSender(modelContainer: world.container).send(
            invoice.persistentModelID, render: render, charging: settlement.charges,
            correctedOn: .stamping(later), message: "Hello,\n\nA corrected invoice is attached.\n\nDan",
            settings: settings, footer: .fixed, launch: .beforeAnyFixture, approvedRecipients: recipients,
            copying: [], approvedCopied: [],
            through: Readiness().route(gmail), keepingIn: documents, clock: { answeredAt })
    }

    /// A numbered draft that nothing refuses, built as the sender's own suite builds one.
    private static func draft(in container: ModelContainer) throws -> PersistentIdentifier {
        let context = ModelContext(container)
        let invoice = try InvoiceFixtures.invoice("Ordinary", in: context)
        invoice.client?.setEmail("booker@client.example")
        invoice.number = 1_123
        invoice.recordSendState(.notSent)
        for shoot in invoice.shoots {
            shoot.shotFrom = ClockTime("19:00")
            shoot.shotUntil = ClockTime("20:00")
        }
        try context.save()
        return invoice.persistentModelID
    }

    /// A page drawn under the tax status the invoice is charged under, its bytes
    /// differing by `page`, so two sends of one invoice keep two PDFs.
    private static func render(of id: PersistentIdentifier, _ page: String,
                               in container: ModelContainer) throws -> RenderedInvoice {
        let invoice = try invoice(id, in: container)
        let bytes = Data("%PDF-1.7 the page for \(String(invoice.number ?? 0)), \(page)".utf8)
        return try .standIn(for: id, in: container, bytes: bytes)
    }

    /// The PDF the invoice's send under way kept, or nil where none is under way.
    private static func keptDocument(of invoice: Invoice) -> DocumentReference? {
        guard case .attempting(let attempt) = invoice.sentStatus else { return nil }
        return attempt.document
    }

    private static func invoice(_ id: PersistentIdentifier, in container: ModelContainer) throws -> Invoice {
        try #require(try ModelContext(container).fetch(FetchDescriptor<Invoice>()).first { $0.persistentModelID == id })
    }

    /// Whether the store's log was folded into its file, so a raw read sees every save.
    private static func checkpointed(_ url: URL) -> Bool {
        for _ in 0..<200 where StoreCheckpoint.run(storeURL: url) == .checkpointed { return true }
        return false
    }
}
