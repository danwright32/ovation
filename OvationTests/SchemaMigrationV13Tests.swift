import Foundation
import SwiftData
import Testing

/// ovation#952. Version 13 records, on the message a sent correction went out as,
/// when it was applied, who said it went and the figures of the version it
/// replaced, and on a correction the figures and the attempt of its own send. A real version
/// 12 store, written through version 12's own frozen classes, opens under version
/// 13 with every row it held.
///
/// THE FIXTURE HOLDS A CORRECTION WHOSE SEND HAD BEGUN, its status `.attempting`.
/// So the message opens with no applied day, no word on who said it went and no
/// replaced figures, and the correction with no figures sent, while the
/// correction's send attempt is not empty: it reads as the attempt that status
/// was written with.
///
/// KEPT OUT OF `SchemaMigrationTests` for the reason `SchemaMigrationV11Tests` gives.
struct SchemaMigrationV13Tests {

    private static let told = SentFigures(
        total: Money(cents: 55_526), tax: Money(cents: 4_526), discount: .zero,
        paid: Money(cents: 55_526), owed: .zero, chargedUnder: .notExempt, taxRate: .newYorkCity)

    @Test("a real version 12 store opens under version 13 with its correction, and nothing says one was sent")
    func therealStoreMigratesFromVersionTwelve() async throws {
        let reference = DocumentReference(relativePath: "ab/abc123.pdf", sha256: "abc123", byteCount: 4_096)
        let begunAt = Date(timeIntervalSince1970: 1_796_000_000)
        let attempt = SendAttempt(destination: ["office@calder.example"], copied: [], wasRedirected: false,
                                  renderSHA256: "def456", startedAt: begunAt, document: reference)
        try await ScratchStore.with("real-12") { url in
            try await EarlierVersionStore.write(OvationSchemaV12.self, at: url) { context in
                let client = OvationSchemaV12.Client()
                client.name = "Calder Street Theatre"
                let sent = OvationSchemaV12.Invoice()
                sent.number = 1_042
                sent.client = client
                sent.hourlyRate = Money(dollars: 250)
                sent.sentStatus = .sent(route: .ovationSentIt, at: Date(timeIntervalSince1970: 1_794_531_600))
                sent.taxStatusWhenSent = .notExempt
                let message = OvationSchemaV12.SentMessage()
                message.kind = .invoice
                message.subject = "Invoice 1042, Side by Side concert"
                message.document = reference
                message.figures = Self.told
                message.invoice = sent
                let correction = OvationSchemaV12.InvoiceCorrection()
                correction.hourlyRate = Money(dollars: 275)
                correction.taxRate = TaxRate(thousandthsOfAPercent: 8_875)
                correction.taxStatus = .notExempt
                correction.discount = Discount(percentBasisPoints: 1_000)
                correction.sentStatus = .attempting(SendAttemptBeforeCopied(
                    destination: ["office@calder.example"], wasRedirected: false, renderSHA256: "def456",
                    startedAt: begunAt, document: reference))
                correction.invoice = sent
                let line = OvationSchemaV12.CorrectionLine()
                line.summary = "Gallery prints"
                line.unitAmount = Money(dollars: 60)
                line.correction = correction
                for model in [client, sent, message, correction, line] as [any PersistentModel] {
                    context.insert(model)
                }
            }
            #expect(StoreCheckpoint.run(storeURL: url) == .checkpointed)

            let container = try OvationSchema.container(at: url)
            let context = ModelContext(container)
            let invoice = try #require(try context.fetch(FetchDescriptor<Invoice>()).first { $0.number == 1_042 },
                                       "the invoice was lost on the way")
            #expect(invoice.hourlyRate == Money(dollars: 250))
            let message = try #require(invoice.sentMessages.first)
            #expect(message.figures == Self.told, "version 12's kept figures were lost or changed on the way")
            #expect(message.document == reference)
            #expect(message.appliedAt == nil, "a message that carried no correction says one was applied")
            #expect(message.establishedBy == nil)
            #expect(message.replacedFigures == nil)
            let correction = try #require(invoice.correction, "version 12's correction was lost on the way")
            #expect(correction.hourlyRate == Money(dollars: 275), "the correction's own rate was lost or changed")
            #expect(correction.taxRate == TaxRate(thousandthsOfAPercent: 8_875))
            #expect(correction.discount == Discount(percentBasisPoints: 1_000))
            #expect(correction.sentStatus == .attempting(attempt))
            #expect(correction.lines.map(\.unitAmount) == [Money(dollars: 60)])
            #expect(correction.figuresSent == nil, "figures appeared on a correction whose send carried none")
            #expect(correction.sendAttempt == attempt, "the attempt its status carries was not read as its send's")
        }
    }

    @Test("what version 13 adds is read back off the disk beside what was already there, each its own value")
    func thenewValuesSurviveASaveBesideTheOld() async throws {
        let replaced = SentFigures(
            total: Money(cents: 40_000), tax: Money(cents: 3_000), discount: Money(cents: 500),
            paid: Money(cents: 10_000), owed: Money(cents: 30_000), chargedUnder: .exempt,
            taxRate: TaxRate(thousandthsOfAPercent: 4_000))
        let carried = SentFigures(
            total: Money(cents: 69_136), tax: Money(cents: 5_636), discount: .zero,
            paid: Money(cents: 55_526), owed: Money(cents: 13_610), chargedUnder: .notExempt,
            taxRate: .newYorkCity)
        let appliedAt = Date(timeIntervalSince1970: 1_796_100_000)
        let attempt = SendAttempt(
            destination: ["office@calder.example", "books@calder.example"], copied: [], wasRedirected: false,
            renderSHA256: "abc", startedAt: appliedAt,
            document: DocumentReference(relativePath: "ab/abc123.pdf", sha256: "abc123", byteCount: 4_096))
        try await ScratchStore.with("thirteen") { url in
            do {
                let context = ModelContext(try OvationSchema.container(at: url))
                let message = SentMessage(kind: .correction, recipients: ["office@calder.example"], copied: [],
                                          sentAt: Date(timeIntervalSince1970: 1_796_000_000),
                                          subject: "Corrected invoice 1042", gmailThreadID: nil, messageID: nil, gmailMessageID: nil,
                                          document: nil, figures: Self.told)
                message.appliedAt = appliedAt
                message.establishedBy = .danSaidSo
                message.replacedFigures = replaced
                context.insert(message)
                let correction = InvoiceCorrection(openedOn: .stamping(appliedAt), chargedUnder: .notExempt)
                correction.hourlyRate = Money(dollars: 275)
                correction.discount = Discount(percentBasisPoints: 1_000)
                correction.recordSendBegan(attempt, carrying: carried)
                // A later look for the send that could not reach Gmail leaves only
                // a time in the status.
                correction.recordSendState(.couldNotDetermine(checkedAt: appliedAt.addingTimeInterval(3_600)))
                context.insert(correction)
                let unsent = InvoiceCorrection(openedOn: .stamping(appliedAt), chargedUnder: .notExempt)
                unsent.hourlyRate = Money(dollars: 300)
                context.insert(unsent)
                try context.save()
            }
            let context = ModelContext(try OvationSchema.container(at: url))
            let message = try #require(try context.fetch(FetchDescriptor<SentMessage>()).first)
            #expect(message.appliedAt == appliedAt)
            #expect(message.establishedBy == .danSaidSo)
            #expect(message.figures == Self.told)
            #expect(message.replacedFigures == replaced, "the two sets of figures on one message were read as one")
            let corrections = try context.fetch(FetchDescriptor<InvoiceCorrection>())
            let correction = try #require(corrections.first { $0.hourlyRate == Money(dollars: 275) })
            #expect(correction.figuresSent == carried)
            #expect(correction.sentStatus == .couldNotDetermine(checkedAt: appliedAt.addingTimeInterval(3_600)))
            #expect(correction.sendAttempt == attempt, "the attempt did not outlive the status it began under")
            let unsent = try #require(corrections.first { $0.hourlyRate == Money(dollars: 300) })
            #expect(unsent.sendAttempt == nil, "a correction never sent reads as carrying an attempt")
            #expect(unsent.figuresSent == nil)
            #expect(correction.hourlyRate == Money(dollars: 275), "the figures were read over the correction's own rate")
            #expect(correction.taxRate == .newYorkCity)
            #expect(correction.discount == Discount(percentBasisPoints: 1_000))
        }
    }
}
