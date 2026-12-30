import Foundation
import SwiftData
import Testing

/// ovation#949. Version 11 keeps, on every message Ovation sends, the PDF it carried
/// and the figures it went out with. A real version 10 store, written through
/// version 10's own frozen classes, opens under version 11 with every row it held
/// and NO kept PDF or figures on any message: nothing was kept before version 11, so
/// a reference appearing on one would point at a file nobody stored.
///
/// KEPT OUT OF `SchemaMigrationTests` because that file already carries one case
/// per earlier version; this one is the same shape for the newest step.
struct SchemaMigrationV11Tests {

    @Test("a real version 10 store opens under version 11, and no message arrives with a PDF or figures")
    func therealStoreMigratesFromVersionTen() async throws {
        try await ScratchStore.with("real-10") { url in
            try await EarlierVersionStore.write(OvationSchemaV10.self, at: url) { context in
                let client = OvationSchemaV10.Client()
                client.name = "Calder Street Theatre"
                let cancelled = OvationSchemaV10.Invoice()
                cancelled.number = 1_133
                cancelled.client = client
                let draft = OvationSchemaV10.Invoice()
                draft.client = client
                cancelled.replacedBy = draft
                let sent = OvationSchemaV10.SentMessage()
                sent.kind = .invoice
                sent.recipients = ["office@calder.example"]
                sent.subject = "Invoice 1133, Autumn Evensong"
                sent.invoice = cancelled
                let reminder = OvationSchemaV10.SentMessage()
                reminder.kind = .reminder
                reminder.invoice = cancelled
                let unanswered = OvationSchemaV10.Invoice()
                unanswered.number = 1_134
                unanswered.client = client
                unanswered.sentStatus = .attempting(SendAttemptBeforeKeptPDF(
                    destination: ["office@calder.example"], wasRedirected: false,
                    renderSHA256: "abc123", startedAt: Date(timeIntervalSince1970: 1_794_531_600)))
                for model in [client, cancelled, draft, sent, reminder, unanswered] as [any PersistentModel] {
                    context.insert(model)
                }
            }
            #expect(StoreCheckpoint.run(storeURL: url) == .checkpointed)

            let container = try OvationSchema.container(at: url)
            let context = ModelContext(container)
            let messages = try context.fetch(FetchDescriptor<SentMessage>())
            #expect(messages.count == 2, "a message was lost on the way")
            #expect(messages.allSatisfy { $0.document == nil && $0.figures == nil },
                    "a kept PDF or figures appeared on a message sent before anything was kept")
            let first = try #require(messages.first { $0.kind == .invoice })
            #expect(first.subject == "Invoice 1133, Autumn Evensong", "version 10's own field was lost")
            #expect(first.recipients == ["office@calder.example"])
            #expect(first.invoice?.number == 1_133)
            let invoices = try context.fetch(FetchDescriptor<Invoice>())
            let cancelled = try #require(invoices.first { $0.number == 1_133 })
            #expect(cancelled.replacedBy != nil, "version 10's link was lost on the way")
            let unanswered = try #require(invoices.first { $0.number == 1_134 })
            #expect(unanswered.sentStatus == .attempting(SendAttempt(
                destination: ["office@calder.example"], copied: [], wasRedirected: false, renderSHA256: "abc123",
                startedAt: Date(timeIntervalSince1970: 1_794_531_600), document: nil)),
                    "an unfinished send lost its attempt, or arrived naming a PDF nothing kept")
        }
    }

    @Test("a message keeps its PDF reference and its figures through a save")
    func thekeptPDFAndFiguresSurviveASave() throws {
        let container = try OvationSchema.container(inMemory: true)
        let context = ModelContext(container)
        let reference = DocumentReference(relativePath: "ab/abc123.pdf", sha256: "abc123", byteCount: 4_096)
        let figures = SentFigures(total: Money(cents: 108_875), tax: Money(cents: 8_875),
                                  discount: Money(dollars: 50), paid: Money(dollars: 250),
                                  owed: Money(cents: 83_875), chargedUnder: .notExempt, taxRate: .newYorkCity)
        let message = SentMessage(kind: .invoice, recipients: ["office@calder.example"], copied: [],
                                  sentAt: Date(timeIntervalSince1970: 1_794_531_600),
                                  subject: "Invoice 1133", gmailThreadID: nil, messageID: nil, gmailMessageID: nil,
                                  document: reference, figures: figures)
        let bare = SentMessage(kind: .reminder, recipients: [], copied: [], sentAt: Date(timeIntervalSince1970: 1_794_531_700),
                               subject: nil, gmailThreadID: nil, messageID: nil, gmailMessageID: nil,
                               document: nil, figures: nil)
        context.insert(message)
        context.insert(bare)
        try context.save()

        let read = try ModelContext(container).fetch(FetchDescriptor<SentMessage>())
        let kept = try #require(read.first { $0.id == message.id })
        #expect(kept.document == reference)
        #expect(kept.figures == figures)
        let none = try #require(read.first { $0.id == bare.id })
        #expect(none.document == nil)
        #expect(none.figures == nil)
    }
}
