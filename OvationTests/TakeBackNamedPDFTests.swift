import BackstageGoogle
import Foundation
import SwiftData
import Testing

/// ovation#1119. Two sends of one invoice in flight at once keep identical pages, so
/// the second finds the first's PDF already in the documents folder. Where Gmail
/// refuses the send that wrote it and accepts the other, the refused one must not take
/// back the PDF the accepted one's message names, whichever of the two answers first.
///
/// GMAIL IS A STAND IN in every case, so nothing here can reach a real mailbox.
@MainActor
struct TakeBackNamedPDFTests {

    private typealias ScratchDocuments = InvoiceSenderTests.ScratchDocuments

    private static let later = CorrectionWorld.now.addingTimeInterval(4)
    private static let settings = SendingSettings(fromName: "Dan Wright", fromEmail: "dan@studio.example",
                                                  destination: .clients)
    private static let recipients = ["booker@client.example"]

    /// A Gmail stand in whose send waits on the case before it answers.
    final class ScriptedGmail: MailSender, @unchecked Sendable {
        private let accepts: Bool
        private let whileSending: @Sendable () async -> Void
        init(accepts: Bool, whileSending: @escaping @Sendable () async -> Void = {}) {
            self.accepts = accepts
            self.whileSending = whileSending
        }
        func send(_ mail: OutgoingMail) async throws -> SentReceipt {
            await whileSending()
            guard accepts else { throw GmailSendError.api("invalid recipient") }
            return SentReceipt(threadId: "thread-copy", messageID: "<copy@messages.example>")
        }
        func measure(_ mail: OutgoingMail) throws -> MailSizeMeasurement {
            MailSizeMeasurement(encodedBytes: 1, limitBytes: GmailSendLimits.maxRequestBytes)
        }
    }

    /// Something that happens once, which any number of waiters can wait for.
    final class Signal: @unchecked Sendable {
        private let lock = NSLock()
        private var fired = false
        private var waiting: [CheckedContinuation<Void, Never>] = []
        func fire() {
            let woken = lock.withLock { () -> [CheckedContinuation<Void, Never>] in
                fired = true
                defer { waiting = [] }
                return waiting
            }
            woken.forEach { $0.resume() }
        }
        func wait() async {
            await withCheckedContinuation { continuation in
                let now = lock.withLock { () -> Bool in
                    if fired { return true }
                    waiting.append(continuation)
                    return false
                }
                if now { continuation.resume() }
            }
        }
    }

    enum Order: String, CaseIterable, Sendable {
        case copyRecordedFirst = "the copy is recorded before the reminder is refused"
        case reminderRefusedFirst = "the reminder is refused before the copy is recorded"
    }

    @Test("a refused reminder leaves the PDF an accepted copy of the same page names", arguments: Order.allCases)
    func aRefusedReminderLeavesTheCopysPDF(_ order: Order) async throws {
        let world = try CorrectionWorld()
        let id = try world.sentInvoice().persistentModelID
        let documents = ScratchDocuments()
        let render = try Self.render(of: id, in: world.container)
        let container = world.container
        let root = documents.root

        let copyWithGmail = Signal()
        let reminderDone = Signal()
        let copyGmail = ScriptedGmail(accepts: true) {
            copyWithGmail.fire()
            if order == .reminderRefusedFirst { await reminderDone.wait() }
        }
        let copySend = Signal()
        let copyOutcome = Task { () -> InvoiceSendOutcome in
            await copySend.wait()
            return await Self.resend(.copy, id, render: render, in: container, gmail: copyGmail, documents: root)
        }
        // THE REMINDER WRITES THE FILE: the copy is started only once the reminder is
        // with Gmail, so the copy finds the reminder's file already there.
        let reminderGmail = ScriptedGmail(accepts: false) {
            copySend.fire()
            await copyWithGmail.wait()
            if order == .copyRecordedFirst { _ = await copyOutcome.value }
        }
        let reminderOutcome = await Self.resend(.reminder, id, render: render, in: container,
                                                gmail: reminderGmail, documents: root)
        reminderDone.fire()
        let copied = await copyOutcome.value

        guard case .refused = reminderOutcome else { Issue.record("the reminder ended as \(reminderOutcome)"); return }
        guard case .sent(_, _, _, nil) = copied else { Issue.record("the copy ended as \(copied)"); return }
        let message = try #require(try ModelContext(container).fetch(FetchDescriptor<SentMessage>())
            .first { $0.kind == .copy })
        let named = try #require(message.document, "the copy's message names no PDF")
        #expect(documents.store.verify(named) == .verified, "the PDF the copy's message names is gone")
    }

    // MARK: the take back itself, whoever calls it

    enum Namer: String, CaseIterable, Sendable {
        case sentMessage = "a sent message"
        case invoiceAttempt = "an invoice's send under way"
        case receipt = "an expense's receipt"
        case correctionAttempt = "a correction's send under way"
        case correctionBegun = "a correction's send begun whose outcome could not be told"
        case unsentAnswer = "Dan's answer that a send did not go"
    }

    @Test("a take back leaves a file that a saved record names, though this caller wrote it",
          arguments: Namer.allCases)
    func aNamedFileIsNotTakenBack(_ namer: Namer) async throws {
        let records = try OvationSchema.container(inMemory: true)
        let documents = ScratchDocuments()
        let kept = try documents.store.storeNoting(Data("%PDF-1.7 one page".utf8), extension: "pdf")
        #expect(!kept.wasAlreadyThere)
        try Self.save(namer, naming: kept.reference, in: records)

        let gate = MoneyWriteGates.gate(for: records)
        let held = await gate.lock()
        defer { gate.unlock() }
        try documents.store.takeBack(kept, unlessNamedIn: records, holding: held)

        #expect(documents.store.verify(kept.reference) == .verified, "\(namer.rawValue) lost its file")
    }

    @Test("a take back whose gate taking was let go removes nothing and says so")
    func aTakeBackAfterTheGateIsLetGoRemovesNothing() async throws {
        let records = try OvationSchema.container(inMemory: true)
        let documents = ScratchDocuments()
        let kept = try documents.store.storeNoting(Data("%PDF-1.7 one page".utf8), extension: "pdf")
        let gate = MoneyWriteGates.gate(for: records)
        let stale = await gate.lock()
        gate.unlock()
        // Taken again by another writer, so the gate is held, but not by `stale`.
        await gate.lock()
        defer { gate.unlock() }

        #expect(throws: DocumentStoreError.gateNotHeld(kept.reference.relativePath)) {
            try documents.store.takeBack(kept, unlessNamedIn: records, holding: stale)
        }
        #expect(documents.store.verify(kept.reference) == .verified)
    }

    @Test("a take back holding another store's gate removes nothing and says so")
    func aTakeBackUnderAnotherStoresGateRemovesNothing() async throws {
        let records = try OvationSchema.container(inMemory: true)
        let other = try OvationSchema.container(inMemory: true)
        let documents = ScratchDocuments()
        let kept = try documents.store.storeNoting(Data("%PDF-1.7 one page".utf8), extension: "pdf")
        let gate = MoneyWriteGates.gate(for: other)
        let held = await gate.lock()
        defer { gate.unlock() }

        #expect(throws: DocumentStoreError.gateNotHeld(kept.reference.relativePath)) {
            try documents.store.takeBack(kept, unlessNamedIn: records, holding: held)
        }
        #expect(documents.store.verify(kept.reference) == .verified)
    }

    @Test("a take back under the gate removes a file it wrote that no record names")
    func anUnnamedFileIsTakenBack() async throws {
        let records = try OvationSchema.container(inMemory: true)
        let documents = ScratchDocuments()
        let kept = try documents.store.storeNoting(Data("%PDF-1.7 one page".utf8), extension: "pdf")
        try Self.save(.sentMessage, naming: try documents.store.store(Data("another".utf8), extension: "pdf"),
                      in: records)
        let gate = MoneyWriteGates.gate(for: records)
        let held = await gate.lock()
        defer { gate.unlock() }

        try documents.store.takeBack(kept, unlessNamedIn: records, holding: held)

        #expect(documents.store.verify(kept.reference) == .absent)
    }

    @Test("a send that found its page already kept, then kept it again after another send took it back, takes it back when refused")
    func aPageKeptAgainIsTakenBackOnRefusal() async throws {
        let records = try OvationSchema.container(inMemory: true)
        let documents = ScratchDocuments()
        let page = Data("%PDF-1.7 one page".utf8)
        let wrote = try SendPDF.keep(page, in: documents.root, namedIn: records).get()
        var found = try SendPDF.keep(page, in: documents.root, namedIn: records).get()
        let gate = MoneyWriteGates.gate(for: records)
        let held = await gate.lock()
        defer { gate.unlock() }

        _ = wrote.refused("refused", holding: held)
        #expect(documents.store.verify(found.reference) == .absent)
        try found.keepAgain(holding: held)
        _ = found.refused("refused", holding: held)

        #expect(documents.store.verify(found.reference) == .absent)
    }

    @Test("a refused send whose PDF is already gone, as after a keep again that could not write, says nothing is left behind")
    func aPDFAlreadyGoneIsNotSaidLeft() async throws {
        let records = try OvationSchema.container(inMemory: true)
        let documents = ScratchDocuments()
        let pdf = try SendPDF.keep(Data("%PDF-1.7 one page".utf8), in: documents.root, namedIn: records).get()
        let gate = MoneyWriteGates.gate(for: records)
        let held = await gate.lock()
        defer { gate.unlock() }
        _ = pdf.refused("Nothing was sent.", holding: held)
        #expect(documents.store.verify(pdf.reference) == .absent)

        #expect(pdf.refused("Nothing was sent.", holding: held) == "Nothing was sent.")
    }

    @Test("a removal leaves a file that a saved record names, and answers that it is not gone",
          arguments: Namer.allCases)
    func aNamedFileIsNotRemoved(_ namer: Namer) async throws {
        let records = try OvationSchema.container(inMemory: true)
        let documents = ScratchDocuments()
        let reference = try documents.store.store(Data("%PDF-1.7 one page".utf8), extension: "pdf")
        try Self.save(namer, naming: reference, in: records)

        let gate = MoneyWriteGates.gate(for: records)
        let held = await gate.lock()
        defer { gate.unlock() }
        let gone = try documents.store.remove(reference, unlessNamedIn: records, holding: held)

        #expect(!gone)
        #expect(documents.store.verify(reference) == .verified, "\(namer.rawValue) lost its file")
    }

    @Test("a removal whose gate taking was let go removes nothing and says so")
    func aRemovalAfterTheGateIsLetGoRemovesNothing() async throws {
        let records = try OvationSchema.container(inMemory: true)
        let documents = ScratchDocuments()
        let reference = try documents.store.store(Data("%PDF-1.7 one page".utf8), extension: "pdf")
        let gate = MoneyWriteGates.gate(for: records)
        let stale = await gate.lock()
        gate.unlock()

        #expect(throws: DocumentStoreError.gateNotHeld(reference.relativePath)) {
            try documents.store.remove(reference, unlessNamedIn: records, holding: stale)
        }
        #expect(documents.store.verify(reference) == .verified)
    }

    // MARK: what the take back asks

    /// NAMED IS MEASURED AGAINST THE BACKUP'S OWN READER, which finds a referencing
    /// table by its columns rather than by a list, so a model that starts naming
    /// documents and is missing from `NamedDocuments` fails here.
    @Test("every table the store keeps a document's path and hash in is one the take back reads")
    func everyReferencingTableIsRead() throws {
        try ScratchStore.with("named-documents") { url in
            let records = try OvationSchema.container(at: url)
            var expected = Set<String>()
            for namer in Namer.allCases {
                let bytes = Data("%PDF-1.7 named by \(namer.rawValue)".utf8)
                let reference = DocumentReference(relativePath: DocumentStore.path(for: DocumentStore.hash(of: bytes),
                                                                                    extension: "pdf"),
                                                  sha256: DocumentStore.hash(of: bytes), byteCount: bytes.count)
                try Self.save(namer, naming: reference, in: records)
                expected.insert(reference.relativePath)
            }
            try #require(Self.checkpointed(url), "the store could not be checkpointed, so it cannot be read")

            let tables = Set(try StoreDocumentReferences.referencingTables(storeURL: url))
            #expect(!tables.isEmpty)
            #expect(tables.subtracting(NamedDocuments.tables).isEmpty,
                    "tables naming documents that the take back does not read: \(tables.subtracting(NamedDocuments.tables))")
            let named = try records.reading { try NamedDocuments.paths(in: $0) }
            #expect(named == expected)
            let backup = Set(try StoreDocumentReferences.read(storeURL: url).map(\.relativePath))
            #expect(backup.isSubset(of: named), "the backup reads \(backup), the take back \(named)")
        }
    }

    /// Whether the store's log was folded into its file, so a raw read sees every save.
    private static func checkpointed(_ url: URL) -> Bool {
        for _ in 0..<200 where StoreCheckpoint.run(storeURL: url) == .checkpointed { return true }
        return false
    }

    // MARK: helpers

    /// Saves a record of `namer`'s kind naming `reference`.
    static func save(_ namer: Namer, naming reference: DocumentReference, in records: ModelContainer) throws {
        let context = ModelContext(records)
        switch namer {
        case .sentMessage:
            context.insert(SentMessage(kind: .copy, recipients: recipients, copied: [], sentAt: later, subject: "Invoice",
                                       gmailThreadID: nil, messageID: nil, gmailMessageID: nil, document: reference, figures: nil))
        case .invoiceAttempt:
            let invoice = try InvoiceFixtures.invoice("Ordinary", in: context)
            invoice.recordSendState(.attempting(SendAttempt(destination: recipients, copied: [], wasRedirected: false,
                                                            renderSHA256: reference.sha256, startedAt: later,
                                                            document: reference)))
        case .unsentAnswer:
            let invoice = try InvoiceFixtures.invoice("Ordinary", in: context)
            UnsentAnswer.record(.invoice, clearing: SendAttempt(destination: recipients, copied: [], wasRedirected: false,
                                                                renderSHA256: reference.sha256, startedAt: later,
                                                                document: reference),
                                on: invoice, in: context)
        case .receipt:
            context.insert(Expense(amount: Money(dollars: 20), incurredOn: .stamping(later),
                                   receipt: .file(sha256: reference.sha256, relativePath: reference.relativePath)))
        case .correctionAttempt, .correctionBegun:
            let invoice = try InvoiceFixtures.invoice("Ordinary", in: context)
            let correction = InvoiceCorrection(openedOn: .stamping(later))
            invoice.correction = correction
            let attempt = SendAttempt(destination: recipients, copied: [], wasRedirected: false,
                                      renderSHA256: reference.sha256, startedAt: later, document: reference)
            if namer == .correctionAttempt {
                correction.recordSendState(.attempting(attempt))
            } else {
                correction.recordSendBegan(attempt, carrying: try #require(SentFigures(of: invoice)))
                correction.recordSendState(.couldNotDetermine(checkedAt: later))
            }
        }
        try context.save()
    }

    private static func resend(_ kind: InvoiceMailKind, _ id: PersistentIdentifier, render: RenderedInvoice,
                               in container: ModelContainer, gmail: ScriptedGmail,
                               documents: URL) async -> InvoiceSendOutcome {
        let answeredAt = later
        return await InvoiceSender(modelContainer: container).resend(
            id, as: kind, render: render, message: "Hello,\n\nThe invoice again.\n\nDan", settings: settings,
            footer: .fixed, launch: .beforeAnyFixture, approvedRecipients: recipients, copying: [], approvedCopied: [],
            kindHasPassed: true, through: SendingRoute(sender: gmail, ready: { nil }), keepingIn: documents, clock: { answeredAt })
    }

    /// One page for both sends, drawn under the tax status the invoice is charged under.
    private static func render(of id: PersistentIdentifier, in container: ModelContainer) throws -> RenderedInvoice {
        let invoice = try #require(try ModelContext(container).fetch(FetchDescriptor<Invoice>())
            .first { $0.persistentModelID == id })
        let bytes = Data("%PDF-1.7 the page sent twice".utf8)
        return RenderedInvoice(bytes: bytes, sha256: DocumentStore.hash(of: bytes), fingerprint: "f",
                               chargedUnder: invoice.taxStatusCharged, figures: InvoiceSenderTests.pageFigures)
    }
}
