import Foundation
import SwiftData
import Testing

struct SchemaMigrationV22Tests {

    private static let startedAt = Date(timeIntervalSince1970: 1_794_531_600)
    private static let page = DocumentReference(relativePath: "a/b.pdf", sha256: "b", byteCount: 1)
    private static let office = ["office@calderstreet.example"]
    private static let copied = ["bookkeeper@cedarhillyo.example", "treasurer@cedarhillyo.example"]

    private static func attempt(copied: [String] = []) -> SendAttempt {
        SendAttempt(destination: office, copied: copied, wasRedirected: false, renderSHA256: "b",
                    startedAt: startedAt, document: page)
    }

    @Test("a real version 21 store opens under version 22 with every send as it was and nobody copied on any")
    func therealStoreMigrates() async throws {
        try await ScratchStore.with("real-21") { url in
            try await EarlierVersionStore.write(OvationSchemaV21.self, at: url) { context in
                let begun = SendAttemptBeforeCopied(destination: Self.office, wasRedirected: false, renderSHA256: "b",
                                                    startedAt: Self.startedAt, document: Self.page)
                let invoice = OvationSchemaV21.Invoice()
                invoice.number = 1_123
                invoice.sentStatus = .attempting(begun)
                let reminder = OvationSchemaV21.SentMessage()
                reminder.kind = .reminder
                reminder.recipients = Self.office
                reminder.sentAt = Self.startedAt
                reminder.unconfirmedSince = Self.startedAt
                reminder.invoice = invoice
                let answer = OvationSchemaV21.UnsentAnswer()
                answer.destination = Self.office
                answer.startedAt = Self.startedAt
                answer.document = Self.page
                answer.invoice = invoice
                let correction = OvationSchemaV21.InvoiceCorrection()
                correction.sentStatus = .attempting(begun)
                correction.attemptBegun = begun
                correction.invoice = invoice
                for model in [invoice, reminder, answer, correction] as [any PersistentModel] { context.insert(model) }
            }
            #expect(StoreCheckpoint.run(storeURL: url) == .checkpointed)

            let context = ModelContext(try OvationSchema.container(at: url))
            let invoice = try #require(try context.fetch(FetchDescriptor<Invoice>()).first)
            #expect(invoice.sentStatus == .attempting(Self.attempt()))
            let reminder = try #require(invoice.everySentMessageRow.first)
            #expect(reminder.recipients == Self.office)
            #expect(reminder.copied.isEmpty)
            let answer = try #require(invoice.unsentAnswers.first)
            #expect(answer.destination == Self.office)
            #expect(answer.copied.isEmpty)
            let correction = try #require(invoice.correction)
            #expect(correction.sendAttempt == Self.attempt())
            #expect(correction.sendAttempt?.copied == [])
            #expect(correction.attemptBegun == Self.attempt())
        }
    }

    @MainActor
    @Test("who was copied is read back off the disk from a send under way, a message, an answer and a correction")
    func whoWasCopiedSurvivesTheDisk() async throws {
        try await ScratchStore.with("twenty-two") { url in
            try OvationSchema.container(at: url).saveUndoingOnFailure { context in
                let invoice = try InvoiceFixtures.invoice("Ordinary", in: context)
                UnsentAnswer.record(.invoice, clearing: Self.attempt(copied: Self.copied), on: invoice, in: context)
                invoice.recordSendState(.attempting(Self.attempt(copied: Self.copied)))
                let message = SentMessage(kind: .copy, recipients: Self.office, copied: Self.copied,
                                          sentAt: Self.startedAt, subject: nil, gmailThreadID: nil, messageID: nil,
                                          gmailMessageID: nil, document: nil, figures: nil)
                context.insert(message)
                message.invoice = invoice
                let correction = InvoiceCorrection(openedOn: .stamping(Self.startedAt), chargedUnder: .notExempt)
                context.insert(correction)
                correction.recordSendBegan(Self.attempt(copied: Self.copied), carrying: try #require(SentFigures(of: invoice)))
                invoice.correction = correction
                return {}
            }

            let context = ModelContext(try OvationSchema.container(at: url))
            let invoice = try #require(try context.fetch(FetchDescriptor<Invoice>()).first)
            #expect(invoice.sentStatus == .attempting(Self.attempt(copied: Self.copied)))
            #expect(invoice.everySentMessageRow.first?.copied == Self.copied)
            #expect(invoice.unsentAnswers.first?.copied == Self.copied)
            #expect(invoice.correction?.sentStatus == .attempting(Self.attempt(copied: Self.copied)))
            #expect(invoice.correction?.attemptBegun?.copied == Self.copied)
        }
    }
}
