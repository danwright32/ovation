import Foundation
import SwiftData
import Testing

struct SchemaMigrationV21Tests {

    private static let startedAt = Date(timeIntervalSince1970: 1_794_531_600)
    private static let page = DocumentReference(relativePath: "a/b.pdf", sha256: "b", byteCount: 1)

    @Test("a real version 20 store opens under version 21 with every row, no send's charges kept and no look recorded")
    func therealStoreMigrates() async throws {
        try await ScratchStore.with("real-20") { url in
            let attempt = SendAttempt(destination: ["office@calderstreet.example"], copied: [], wasRedirected: false,
                                      renderSHA256: "b", startedAt: Self.startedAt, document: Self.page)
            try await EarlierVersionStore.write(OvationSchemaV20.self, at: url) { context in
                let client = OvationSchemaV20.Client()
                client.name = "Calder Street Theatre"
                client.sendsStillToReadForPastAddresses = false
                let invoice = OvationSchemaV20.Invoice()
                invoice.number = 1_123
                invoice.client = client
                invoice.sentStatus = .attempting(SendAttemptBeforeCopied(
                    destination: attempt.destination, wasRedirected: false, renderSHA256: "b",
                    startedAt: Self.startedAt, document: Self.page))
                let reminder = OvationSchemaV20.SentMessage()
                reminder.kind = .reminder
                reminder.recipients = ["office@calderstreet.example"]
                reminder.sentAt = Self.startedAt
                reminder.gmailMessageID = "18c0ffee"
                reminder.invoice = invoice
                let answer = OvationSchemaV20.UnsentAnswer()
                answer.send = .invoice
                answer.destination = ["office@calderstreet.example"]
                answer.startedAt = Self.startedAt.addingTimeInterval(-60)
                answer.document = Self.page
                answer.invoice = invoice
                for model in [client, invoice, reminder, answer] as [any PersistentModel] { context.insert(model) }
            }
            #expect(StoreCheckpoint.run(storeURL: url) == .checkpointed)

            let context = ModelContext(try OvationSchema.container(at: url))
            #expect(try context.fetchCount(FetchDescriptor<Client>()) == 1)
            let invoice = try #require(try context.fetch(FetchDescriptor<Invoice>()).first)
            #expect(invoice.number == 1_123)
            #expect(invoice.sentStatus == .attempting(attempt))
            #expect(invoice.everySentMessageRow.map(\.gmailMessageID) == ["18c0ffee"])
            let answer = try #require(invoice.unsentAnswers.first)
            #expect(answer.document == Self.page)
            #expect(answer.startedAt == Self.startedAt.addingTimeInterval(-60))
            #expect(answer.charges == nil)
            #expect(answer.foundAt == nil)
            #expect(invoice.chargesOfTheSend == nil)
            #expect(invoice.lastLookedForTheSendAt == nil)
            #expect(!invoice.lastLookCouldNotTell)
            #expect(try context.fetchCount(FetchDescriptor<SendCharges>()) == 0)
        }
    }

    @MainActor
    @Test("the charges a send kept are read back off the disk as they were, and go with their invoice")
    func keptChargesSurviveTheDisk() async throws {
        try await ScratchStore.with("twenty-one") { url in
            let (charged, figures) = try OvationSchema.container(at: url).saveUndoingOnFailure { context in
                let invoice = try InvoiceFixtures.invoice("Ordinary", in: context)
                invoice.discount = try #require(Discount(percentBasisPoints: 1_000))
                invoice.referralCredit = try #require(ReferralCredit(hours: Hours(hundredths: 50), at: invoice.hourlyRate,
                                                                     earnedFrom: nil))
                let charged = invoice.charges
                let figures = try #require(SentFigures(of: invoice))
                let kept = SendCharges(startedAt: Self.startedAt, clientID: invoice.client?.id, charging: charged,
                                       figures: figures)
                context.insert(kept)
                invoice.chargesOfTheSend = kept
                return { (charged, figures) }
            }
            let container = try OvationSchema.container(at: url)
            try container.saveUndoingOnFailure { context in
                let invoice = try #require(try context.fetch(FetchDescriptor<Invoice>()).first)
                let kept = try #require(invoice.chargesOfTheSend)
                #expect(kept.charges == charged)
                #expect(kept.charges.discount?.percentBasisPoints == 1_000)
                #expect(kept.charges.referralCredit?.hours == Hours(hundredths: 50))
                #expect(kept.figures == figures)
                #expect(kept.clientID == invoice.client?.id)
                context.delete(invoice)
                return {}
            }
            let context = ModelContext(container)
            #expect(try context.fetchCount(FetchDescriptor<SendCharges>()) == 0)
            #expect(try context.fetchCount(FetchDescriptor<SendChargesShoot>()) == 0)
            #expect(try context.fetchCount(FetchDescriptor<SendChargesLine>()) == 0)
        }
    }
}
