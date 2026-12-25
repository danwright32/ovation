import BackstageGoogle
import Foundation
import SwiftData
import Testing

/// ovation#1075. Every kind of send keeps its PDF before Gmail is called: the first
/// send, a correction, a reminder and a copy. Whatever refuses one of them, the
/// documents folder must be left holding no PDF that no record names.
///
/// NAMED IS MEASURED THROUGH THE BACKUP'S OWN READER. The store is on disk and its
/// references are read by `StoreDocumentReferences`, the reader the backup's orphan
/// check uses, so a file this suite calls named is one the backup calls named too.
///
/// GMAIL IS A STAND IN in every case, so nothing here can reach a real mailbox.
@MainActor
struct RefusedSendPDFTests {

    typealias FakeGmail = InvoiceSenderTests.FakeGmail
    private typealias Readiness = InvoiceSenderTests.Readiness
    private typealias ScratchDocuments = InvoiceSenderTests.ScratchDocuments

    enum Kind: String, CaseIterable, Sendable {
        case firstSend = "first send"
        case correction
        case reminder
        case copy
    }

    /// Every way a send can be refused once it has been asked for.
    enum Ending: String, CaseIterable, Sendable {
        case notReady = "Gmail could not be made ready"
        case accessExpired = "Gmail access had expired"
        case tooLarge = "Gmail said it was too large"
        case refusedByGmail = "Gmail refused it"
        case notConnected = "Gmail was not connected"
        case attemptNotSaved = "the attempt could not be saved"
        case refusalNotSaved = "Gmail refused it and that could not be saved"

        /// Only a first send and a correction save an attempt before Gmail.
        func applies(to kind: Kind) -> Bool {
            switch self {
            case .attemptNotSaved, .refusalNotSaved: return kind == .firstSend || kind == .correction
            default: return true
            }
        }

        var gmailAnswer: FakeGmail.Answer {
            switch self {
            case .accessExpired: return .refuses(GmailSendError.authExpired)
            case .tooLarge: return .refuses(GmailSendError.tooLarge(encodedBytes: 40_000_000, limitBytes: 36_700_160))
            case .notConnected: return .refuses(MailSenderError.notConfigured)
            case .notReady, .attemptNotSaved: return .accepts
            case .refusedByGmail, .refusalNotSaved: return .refuses(GmailSendError.api("invalid recipient"))
            }
        }
    }

    struct Case: CustomTestStringConvertible, Sendable {
        let kind: Kind
        let ending: Ending
        var testDescription: String { "\(kind.rawValue): \(ending.rawValue)" }

        static let all: [Case] = Kind.allCases.flatMap { kind in
            Ending.allCases.filter { $0.applies(to: kind) }.map { Case(kind: kind, ending: $0) }
        }
    }

    private static let later = CorrectionWorld.now.addingTimeInterval(4)
    private static let settings = SendingSettings(fromName: "Dan Wright", fromEmail: "dan@studio.example",
                                                  destination: .clients)
    private static let recipients = ["booker@client.example"]

    /// The store's own save for the first `left` saves, and a refusal after that.
    private final class SavesBeforeFailing: @unchecked Sendable {
        struct Refused: Error {}
        private let lock = NSLock()
        private var left: Int
        init(_ left: Int) { self.left = left }
        func save(_ context: ModelContext) throws {
            let allowed = lock.withLock { () -> Bool in
                defer { left -= 1 }
                return left > 0
            }
            guard allowed else { try Self.refuse(context) }
            try context.save()
        }

        /// A save refused, with the changes it was handed dropped, so the context
        /// holding them lets the store on disk close with the case.
        static func refuse(_ context: ModelContext) throws -> Never {
            context.rollback()
            throw Refused()
        }
    }

    @Test("no refused send of any kind leaves a PDF that no record names", arguments: Case.all)
    func norefusedSendLeavesAnUnnamedPDF(_ asked: Case) async throws {
        try await ScratchStore.with("refused-send-pdf") { url in
            let container = try OvationSchema.container(at: url)
            let documents = ScratchDocuments()
            // Made first, so a send refused before keeping anything reads as an empty folder.
            try FileManager.default.createDirectory(at: documents.root, withIntermediateDirectories: true)
            let gmail = FakeGmail()
            gmail.answer = asked.ending.gmailAnswer
            let readiness = Readiness()
            if asked.ending == .notReady { readiness.fails = "Gmail could not be reached." }

            let outcome = try await Self.send(asked, in: container, gmail: gmail, readiness: readiness,
                                              documents: documents.root)
            SaveStandIns.set(nil, for: container)

            switch (asked.ending, outcome) {
            case (.refusalNotSaved, .couldNotTell), (_, .refused): break
            default: Issue.record("\(asked.testDescription) ended as \(outcome)")
            }
            try #require(Self.checkpointed(url), "the store could not be checkpointed, so it cannot be read")
            let named = try StoreDocumentReferences.read(storeURL: url).map {
                DocumentReference(relativePath: $0.relativePath, sha256: $0.sha256, byteCount: 0)
            }
            #expect(try documents.store.unreferencedFiles(given: named).isEmpty,
                    "a PDF is left that no record names")
            if asked.ending == .refusalNotSaved {
                // The attempt still names it, and the client may yet be asked about it.
                #expect(try documents.store.allFiles().count == 1, "the PDF the attempt names was taken")
            } else {
                #expect(try documents.store.allFiles().isEmpty, "a refused send left a PDF")
            }
        }
    }

    /// A refused send whose PDF could not be taken back says where it is, rather than
    /// leaving it unsaid.
    @Test("a refused send whose PDF cannot be taken back says the copy is left in the documents folder",
          arguments: Kind.allCases)
    func aPDFThatCannotBeTakenBackIsSaid(kind: Kind) async throws {
        try await ScratchStore.with("refused-send-pdf-left") { url in
            let container = try OvationSchema.container(at: url)
            let documents = ScratchDocuments()
            let gmail = FakeGmail()
            gmail.answer = .refuses(GmailSendError.api("invalid recipient"))
            // WHILE GMAIL HAS IT, the folder holding the PDF stops taking removals.
            let locked = LockedFolders()
            gmail.whileSending = { [root = documents.root] in locked.lockEveryFolder(under: root) }
            defer { locked.unlock() }

            let outcome = try await Self.send(Case(kind: kind, ending: .refusedByGmail), in: container,
                                              gmail: gmail, readiness: Readiness(), documents: documents.root)
            locked.unlock()

            guard case .refused(let sentence) = outcome else { Issue.record("got \(outcome)"); return }
            #expect(sentence.hasSuffix(SendPDF.leftBehind), "said: \(sentence)")
            #expect(try documents.store.allFiles().count == 1)
        }
    }

    // MARK: a delete while Gmail has a first send (ovation#1124)

    /// Every way the app removes an invoice, or deletes one Dan made, tried while Gmail
    /// holds the invoice's first send, each answering by its own refusal. So the
    /// refusal that follows finds its invoice and takes the PDF back.
    ///
    /// THE INVOICE IS ONE THE TEST INVOICE DELETE ACCEPTS before the send: its one
    /// earlier message went to an address that is not the client's. Draft deletion
    /// and both from scratch removals cannot be given such an invoice, since a first
    /// send needs a number and a client and each of those refuses either; draft
    /// deletion asks the send state first, so its refusal still names the send.
    ///
    /// A QuickBooks import revert is not tried: it removes only imported invoices,
    /// which the import records as sent, so none of them can be in a first send.
    @Test("no delete lands while Gmail is refusing an invoice's first send, so the refusal still takes its PDF back")
    func noDeleteLandsDuringARefusedFirstSend() async throws {
        let container = try OvationSchema.container(inMemory: true)
        let documents = ScratchDocuments()
        let id = try Self.draft(in: container)
        try Self.sentEarlier(id, to: "dan.own@studio.example", in: container)
        let before = try #require(try ModelContext(container).fetch(FetchDescriptor<Invoice>())
            .first { $0.persistentModelID == id })
        #expect(before.whyItIsNotDeletedAsATest == nil, "the test invoice delete would refuse it unsent too")
        #expect(before.whyItIsNotADraftToDelete == .numbered(1_123))
        let tried = DeletesTried()
        let gmail = TakeBackNamedPDFTests.ScriptedGmail(accepts: false) { [root = documents.root] in
            await Self.tryEveryDelete(of: id, in: container, documentsRoot: root, noting: tried)
        }

        let answeredAt = Self.later
        let outcome = await InvoiceSender(modelContainer: container).send(
            id, render: try Self.render(of: id, in: container), message: "Hello,\n\nThe invoice is attached.\n\nDan",
            settings: Self.settings, footer: .fixed, launch: .beforeAnyFixture, approvedRecipients: Self.recipients, foundNotRecorded: { _ in nil },
            through: SendingRoute(sender: gmail, ready: { nil }), keepingIn: documents.root,
            clock: { answeredAt })

        #expect(tried.answers == [
            DeletesTried.Answer(delete: "delete a draft",
                                said: String(describing: DraftDeletionRefusal.sendIsUnsettled), invoiceIsThere: true),
            DeletesTried.Answer(delete: "leave a draft from scratch",
                                said: String(describing: FromScratchLeaving.keptWithItsClient), invoiceIsThere: true),
            DeletesTried.Answer(delete: "discard blank drafts", said: "0", invoiceIsThere: true),
            DeletesTried.Answer(delete: "delete a test invoice",
                                said: String(describing: TestInvoiceRefusal.ownSendUnderWay), invoiceIsThere: true),
        ])
        guard case .refused = outcome else { Issue.record("ended as \(outcome)"); return }
        #expect(try documents.store.allFiles().isEmpty, "the refused send left its PDF")
    }

    /// What each delete answered, a result or the error it threw, and whether the
    /// invoice was still there after it.
    private final class DeletesTried: @unchecked Sendable {
        struct Answer: Equatable, CustomStringConvertible {
            let delete: String
            let said: String
            let invoiceIsThere: Bool
            var description: String { "\(delete): \(said), \(invoiceIsThere ? "still there" : "removed")" }
        }
        private(set) var answers: [Answer] = []
        func note(_ delete: String, _ said: String, invoiceIsThere: Bool) {
            answers.append(Answer(delete: delete, said: said, invoiceIsThere: invoiceIsThere))
        }
    }

    private static func tryEveryDelete(of id: PersistentIdentifier, in container: ModelContainer,
                                       documentsRoot: URL, noting tried: DeletesTried) async {
        func isThere() -> Bool {
            ((try? ModelContext(container).fetch(FetchDescriptor<Invoice>())) ?? [])
                .contains { $0.persistentModelID == id }
        }
        func said(_ answer: () async throws -> Any) async -> String {
            do { return String(describing: try await answer()) } catch { return String(describing: error) }
        }
        let draft = await said {
            try await InvoiceCloser(modelContainer: container).delete(id, reason: "", money: nil, on: .stamping(later))
            return "deleted"
        }
        tried.note("delete a draft", draft, invoiceIsThere: isThere())
        let left = await said { try await FromScratchDrafter(modelContainer: container).leave(id) }
        tried.note("leave a draft from scratch", left, invoiceIsThere: isThere())
        let discarded = await said { try await FromScratchDrafter(modelContainer: container).discardDraftsLeftBlank() }
        tried.note("discard blank drafts", discarded, invoiceIsThere: isThere())
        let test = await said {
            try await TestInvoiceDeleter(modelContainer: container)
                .delete(id, documentsRoot: documentsRoot, stillReferenced: { [] })
        }
        tried.note("delete a test invoice", test, invoiceIsThere: isThere())
    }

    /// An earlier message of the invoice, to `address`, as a send to Dan's own
    /// address leaves one.
    private static func sentEarlier(_ id: PersistentIdentifier, to address: String,
                                    in container: ModelContainer) throws {
        let context = ModelContext(container)
        let invoice = try #require(try context.fetch(FetchDescriptor<Invoice>()).first { $0.persistentModelID == id })
        let message = SentMessage(kind: .invoice, recipients: [address], sentAt: later, subject: "Invoice 1123",
                                  gmailThreadID: nil, messageID: nil, gmailMessageID: nil, document: nil, figures: nil)
        context.insert(message)
        message.invoice = invoice
        try context.save()
    }

    /// Folders made read only for a case, and given back afterwards.
    private final class LockedFolders: @unchecked Sendable {
        private var folders: [URL] = []
        func lockEveryFolder(under root: URL) {
            let found = FileManager.default.enumerator(at: root, includingPropertiesForKeys: [.isDirectoryKey])
            while let next = found?.nextObject() as? URL {
                guard (try? next.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true else { continue }
                try? FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: next.path)
                folders.append(next)
            }
        }
        func unlock() {
            for folder in folders {
                try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: folder.path)
            }
        }
    }

    // MARK: the four sends

    private static func send(_ asked: Case, in container: ModelContainer, gmail: FakeGmail,
                             readiness: Readiness, documents: URL) async throws -> InvoiceSendOutcome {
        switch asked.kind {
        case .firstSend:
            let id = try draft(in: container)
            switch asked.ending {
            case .attemptNotSaved: SaveStandIns.set({ try SavesBeforeFailing.refuse($0) }, for: container)
            case .refusalNotSaved:
                let saves = SavesBeforeFailing(1)
                SaveStandIns.set({ try saves.save($0) }, for: container)
            default: break
            }
            let answeredAt = later
            return await InvoiceSender(modelContainer: container).send(
                id, render: try render(of: id, in: container), message: "Hello,\n\nThe invoice is attached.\n\nDan",
                settings: settings, footer: .fixed, launch: .beforeAnyFixture, approvedRecipients: recipients, foundNotRecorded: { _ in nil },
                through: readiness.route(gmail), keepingIn: documents, clock: { answeredAt })

        case .correction:
            let world = try CorrectionWorld(container: container)
            let invoice = try world.sentInvoice()
            try await world.correctByRemovingTheRehearsal(invoice)
            let sheet = try corrected(invoice, in: world)
            var begun: CorrectionSender.SettleSave?
            switch asked.ending {
            case .attemptNotSaved: begun = { try SavesBeforeFailing.refuse($0) }
            case .refusalNotSaved:
                begun = { try $0.save() }
                SaveStandIns.set({ try SavesBeforeFailing.refuse($0) }, for: container)
            default: break
            }
            let answeredAt = later
            return await CorrectionSender(modelContainer: container).send(
                invoice.persistentModelID, render: sheet.render, charging: sheet.charges,
                correctedOn: .stamping(later), message: "Hello,\n\nA corrected invoice is attached.\n\nDan",
                settings: settings, footer: .fixed, launch: .beforeAnyFixture, approvedRecipients: recipients,
                through: readiness.route(gmail), keepingIn: documents, clock: { answeredAt }, saveBegun: begun)

        case .reminder, .copy:
            let world = try CorrectionWorld(container: container)
            let id = try world.sentInvoice().persistentModelID
            let answeredAt = later
            return await InvoiceSender(modelContainer: container).resend(
                id, as: asked.kind == .reminder ? .reminder : .copy, render: try render(of: id, in: container),
                message: "Hello,\n\nA reminder.\n\nDan", settings: settings, footer: .fixed,
                launch: .beforeAnyFixture, approvedRecipients: recipients, through: readiness.route(gmail),
                keepingIn: documents, clock: { answeredAt })
        }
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

    /// A page drawn under the tax status the invoice is charged under, as a review's is.
    private static func render(of id: PersistentIdentifier, in container: ModelContainer) throws -> RenderedInvoice {
        let invoice = try #require(try ModelContext(container).fetch(FetchDescriptor<Invoice>())
            .first { $0.persistentModelID == id })
        let bytes = Data("%PDF-1.7 the page for \(String(invoice.number ?? 0))".utf8)
        return RenderedInvoice(bytes: bytes, sha256: DocumentStore.hash(of: bytes), fingerprint: "f",
                               chargedUnder: invoice.taxStatusCharged, figures: InvoiceSenderTests.pageFigures)
    }

    /// What the correction's review sheet would hold: a page saying the settlement's figures.
    private static func corrected(_ invoice: Invoice, in world: CorrectionWorld)
    throws -> (render: RenderedInvoice, charges: InvoiceCharges) {
        let settlement = try #require(CorrectionSettlement(of: try world.reread(invoice)))
        let bytes = Data("%PDF-1.7 the corrected page".utf8)
        return (RenderedInvoice(bytes: bytes, sha256: DocumentStore.hash(of: bytes), fingerprint: "f",
                                chargedUnder: settlement.charges.taxStatus, figures: settlement.figures),
                settlement.charges)
    }

    /// Whether the store's log was folded into its file, so a raw read sees every save.
    private static func checkpointed(_ url: URL) -> Bool {
        for _ in 0..<200 where StoreCheckpoint.run(storeURL: url) == .checkpointed { return true }
        return false
    }
}
