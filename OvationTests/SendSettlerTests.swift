import Foundation
import SwiftData
import Testing

/// ovation#471. Dan saying an invoice whose send Ovation could not settle did not go.
///
/// HE MAY CLEAR ONE, NEVER ASSERT ONE (Dan, 2026-09-21), so this writes exactly one
/// transition, an unsettled send back to a draft, and refuses every other. The
/// number stays: he can be wrong, and a kept number turns a wrong answer into a
/// duplicate of one document rather than two invoices sharing a number.
///
/// EVERY CASE DRIVES THE ACTOR FROM A DIFFERENT CONTEXT THAN THE ONE READING THE
/// RESULT BACK, as the other writers' tests do.
@MainActor
struct SendSettlerTests {

    private static let noon = Date(timeIntervalSince1970: 1_794_531_600)

    private static func invoice(_ status: SentStatus, number: Int64? = 1_123) throws
        -> (ModelContainer, PersistentIdentifier) {
        let container = try OvationSchema.container(inMemory: true)
        let context = ModelContext(container)
        let client = Client(name: "Cedar Hill Youth Orchestra", taxStatus: .notExempt)
        context.insert(client)
        let invoice = Invoice(client: client, kind: .photography,
                              invoiceDate: BusinessCalendar.day(forKey: "2026-11-12"),
                              hourlyRate: Money(dollars: 250), taxRate: .newYorkCity, createdOn: nil)
        invoice.number = number
        invoice.recordSendState(status)
        context.insert(invoice)
        try context.save()
        return (container, invoice.persistentModelID)
    }

    private static let attempt = SentStatus.attempting(SendAttempt(
        destination: ["booker@client.example"], wasRedirected: false,
        renderSHA256: "abc", startedAt: noon, document: nil))

    private static func read(_ id: PersistentIdentifier, in container: ModelContainer) throws -> Invoice {
        try #require(try ModelContext(container).fetch(FetchDescriptor<Invoice>())
            .first { $0.persistentModelID == id })
    }

    @Test("an unsettled send goes back to a draft and keeps its number", arguments: [
        "attempting", "could not determine",
    ])
    func anunsettledSendBecomesADraft(state: String) async throws {
        let status = state == "attempting" ? Self.attempt : .couldNotDetermine(checkedAt: Self.noon)
        let (container, id) = try Self.invoice(status)

        try await SendSettler(modelContainer: container).markNotSent(id)

        let after = try Self.read(id, in: container)
        #expect(after.sentStatus == .notSent)
        #expect(after.number == 1_123)
    }

    /// ovation#482. A draft follows its client's tax status, so marking a send as not
    /// having happened takes away the status it was recorded under.
    @Test("an unsettled send marked unsent no longer carries the tax status of the send")
    func anunsentInvoiceLosesItsSentTaxStatus() async throws {
        let (container, id) = try Self.invoice(.notSent)
        do {
            let context = ModelContext(container)
            let invoice = try #require(try context.fetch(FetchDescriptor<Invoice>()).first)
            invoice.recordSendState(Self.attempt)
            try context.save()
        }
        #expect(try Self.read(id, in: container).taxStatusWhenSent == .notExempt)

        try await SendSettler(modelContainer: container).markNotSent(id)

        #expect(try Self.read(id, in: container).taxStatusWhenSent == nil)
    }

    @Test("a sent invoice is refused, and stays sent")
    func asentInvoiceIsRefused() async throws {
        let sent = SentStatus.sent(route: .ovationSentIt, at: Self.noon)
        let (container, id) = try Self.invoice(sent)

        await #expect(throws: SendSettleRefusal.invoiceWasSent) {
            try await SendSettler(modelContainer: container).markNotSent(id)
        }
        #expect(try Self.read(id, in: container).sentStatus == sent)
    }

    @Test("an ordinary draft is refused, because there is nothing to settle")
    func adraftIsRefused() async throws {
        let (container, id) = try Self.invoice(.notSent)

        await #expect(throws: SendSettleRefusal.nothingToSettle) {
            try await SendSettler(modelContainer: container).markNotSent(id)
        }
    }

    /// ovation#46. A correction corrects a sent invoice, so the invoice does not go
    /// back to a draft underneath one that is waiting.
    @Test("an unsettled invoice with a correction waiting is not marked unsent")
    func awaitingCorrectionRefuses() async throws {
        let (container, id) = try Self.invoice(Self.attempt)
        let context = ModelContext(container)
        let invoice = try #require(try context.fetch(FetchDescriptor<Invoice>()).first)
        let correction = InvoiceCorrection(openedOn: .stamping(Self.noon))
        context.insert(correction)
        invoice.correction = correction
        try context.save()

        await #expect(throws: SendSettleRefusal.correctionIsWaiting) {
            try await SendSettler(modelContainer: container).markNotSent(id)
        }

        let after = try Self.read(id, in: container)
        #expect(after.sentStatus == Self.attempt)
        #expect(after.correction != nil)
        #expect(SendSettleRefusal.correctionIsWaiting.sentence
                    == "A correction to this invoice is waiting, so it is not marked unsent. Nothing has been changed.")
    }

    /// A correction opens only on a sent invoice, so a refusal there must say the
    /// invoice was sent: discarding the correction would change nothing.
    @Test("a sent invoice with a correction waiting is refused as sent")
    func aSentInvoiceWithACorrectionIsRefusedAsSent() async throws {
        let (container, id) = try Self.invoice(.sent(route: .ovationSentIt, at: Self.noon))
        let context = ModelContext(container)
        let invoice = try #require(try context.fetch(FetchDescriptor<Invoice>()).first)
        let correction = InvoiceCorrection(openedOn: .stamping(Self.noon))
        context.insert(correction)
        invoice.correction = correction
        try context.save()

        await #expect(throws: SendSettleRefusal.invoiceWasSent) {
            try await SendSettler(modelContainer: container).markNotSent(id)
        }
    }

    @Test("each refusal says what happened")
    func eachRefusalIsSaid() {
        #expect(SendSettleRefusal.invoiceWasSent.sentence == "This invoice was sent, so it cannot be marked unsent.")
        #expect(SendSettleRefusal.nothingToSettle.sentence == "This invoice is already a draft, so there is nothing to settle.")
        #expect(SendSettleRefusal.noSuchInvoice.sentence == "That invoice is no longer there, so nothing changed.")
    }

    /// ovation#933. The hourly Gmail check leaves Dan's answer alone, so the store has
    /// to know it was his.
    @Test("Mark unsent records the draft as Dan's answer", arguments: ["attempting", "could not determine"])
    func markUnsentIsRecordedAsDansAnswer(state: String) async throws {
        let status = state == "attempting" ? Self.attempt : .couldNotDetermine(checkedAt: Self.noon)
        let (container, id) = try Self.invoice(status)
        #expect(try Self.read(id, in: container).notSentIsDansAnswer == false)

        try await SendSettler(modelContainer: container).markNotSent(id)

        #expect(try Self.read(id, in: container).notSentIsDansAnswer)
    }

    /// His answer was about the send in question; any send state recorded after it,
    /// a draft again from another route included, is a new question.
    @Test("any send state recorded after Dan's answer ends it", arguments: [
        "attempting", "sent", "could not determine", "not sent",
    ])
    func alaterSendStateEndsDansAnswer(state: String) async throws {
        let (container, id) = try Self.invoice(.couldNotDetermine(checkedAt: Self.noon))
        try await SendSettler(modelContainer: container).markNotSent(id)

        let context = ModelContext(container)
        let invoice = try #require(try context.fetch(FetchDescriptor<Invoice>()).first { $0.persistentModelID == id })
        invoice.recordSendState(state == "attempting" ? Self.attempt
            : state == "sent" ? .sent(route: .ovationSentIt, at: Self.noon)
            : state == "could not determine" ? .couldNotDetermine(checkedAt: Self.noon) : .notSent)
        try context.save()

        #expect(try Self.read(id, in: container).notSentIsDansAnswer == false)
    }

    /// SWIFT CANNOT LIMIT A METHOD TO ONE OTHER FILE, so "only Mark unsent records
    /// Dan's answer" is a convention, and this is what holds it. A second caller would
    /// make the hourly check leave alone a draft Dan never answered for.
    @Test("only SendSettler records a not sent as Dan's answer, anywhere in the app")
    func onlyTheSettlerRecordsDansAnswer() throws {
        #expect(try Self.callers(of: "recordDansAnswerNotSent") == ["SendSettler.swift"])
        // The control: a scan that read nothing would find no callers of anything.
        #expect(try Self.callers(of: "markNotSent").count >= 1)
    }

    /// The app's source files calling `name(`, by file name, the declaration aside.
    private static func callers(of name: String, _ file: StaticString = #filePath) throws -> Set<String> {
        let root = URL(fileURLWithPath: "\(file)").deletingLastPathComponent().deletingLastPathComponent()
            .appending(path: "Ovation")
        var found: Set<String> = []
        let walker = FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil)
        while let url = walker?.nextObject() as? URL {
            guard url.pathExtension == "swift" else { continue }
            let text = try String(contentsOf: url, encoding: .utf8)
            let calls = text.components(separatedBy: "\(name)(").count - 1
            let declarations = text.components(separatedBy: "func \(name)(").count - 1
            if calls > declarations { found.insert(url.lastPathComponent) }
        }
        return found
    }

    /// WHAT THE CONFIRMATION SAYS is derived from the invoice it acts on (L180), and
    /// names both halves of the consequence: what changes, and the risk Dan takes.
    @Test("the confirmation names the number it keeps and the risk of sending twice")
    func theconfirmationNamesTheConsequence() {
        #expect(SendSettler.confirmation(number: 1_123)
                == "Invoice 1123 goes back to being a draft and keeps its number. If it did reach the client, sending it again sends the same invoice twice.")
    }
}
