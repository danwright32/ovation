import Foundation
import SwiftData
import Testing

/// ovation#951, PRD 11e and 11f. What the invoice screen's asking panel says about
/// a correction: Discard correction asks first with its consequence, and a
/// correction that cannot be discarded or sent is told why under the question it
/// was asked, with only Close.
@MainActor
struct CorrectionAskingTests {

    private static func invoice() throws -> PersistentIdentifier {
        let context = ModelContext(try OvationSchema.container(inMemory: true))
        let invoice = Invoice(client: nil, kind: .photography, invoiceDate: nil,
                              hourlyRate: Money(dollars: 250), taxRate: .newYorkCity, createdOn: nil)
        context.insert(invoice)
        return invoice.persistentModelID
    }

    private static func discarding(refusal: String? = nil) throws -> CorrectionAsking {
        CorrectionAsking.discard(try invoice(),
                                 question: CorrectInvoice.discardQuestion(number: 1_042),
                                 consequence: CorrectInvoice.discardConsequence(number: 1_042, total: "555.26"),
                                 refusal: refusal)
    }

    @Test("the sentences name the invoice by number, and say this invoice where it has none")
    func theSentencesNameTheInvoice() {
        #expect(CorrectInvoice.discardQuestion(number: 1_042) == "Discard the correction to invoice 1042?")
        #expect(CorrectInvoice.discardConsequence(number: 1_042, total: "555.26")
                    == "Invoice 1042 stays as the client has it, for 555.26.")
        #expect(CorrectInvoice.sendQuestion(number: 1_042) == "Send the correction to invoice 1042?")
        #expect(CorrectInvoice.discardQuestion(number: nil) == "Discard the correction to this invoice?")
        #expect(CorrectInvoice.discardConsequence(number: nil, total: "555.26")
                    == "This invoice stays as the client has it, for 555.26.")
        #expect(CorrectInvoice.sendQuestion(number: nil) == "Send the correction to this invoice?")
    }

    @Test("Discard correction asks with its consequence, Keep editing first and Discard it drawn as destructive")
    func discardAsksFirst() throws {
        let asking = try Self.discarding()

        #expect(asking.panel == AskingPanelContent(
            title: "Discard the correction to invoice 1042?",
            says: "Invoice 1042 stays as the client has it, for 555.26.",
            actions: [
                .init(id: "keep", word: "Keep editing", look: .quiet),
                .init(id: "discard", word: "Discard it", look: .destructive),
            ]))
        #expect(asking.escapes)
        #expect(asking.wayOut == .keep)
    }

    @Test("Keep editing closes the panel and asks the writer for nothing")
    func keepEditingWritesNothing() throws {
        var asking = try Self.discarding()

        #expect(asking.press(.keep) == .close)
    }

    @Test("Discard it is one discard: the panel holds its question, deaf to a second press and to Escape, until the writer answers")
    func discardItIsOnePress() throws {
        var asking = try Self.discarding()
        let question = asking.panel

        #expect(asking.press(.discard) == .discard)

        #expect(asking.press(.discard) == .nothing)
        #expect(asking.press(.keep) == .nothing)
        #expect(!asking.escapes)
        #expect(asking.panel == question)
    }

    @Test("a discard that landed closes the panel, and one the writer refused is said under the question with only Close")
    func theWritersAnswerIsSaid() throws {
        var landed = try Self.discarding()
        _ = landed.press(.discard)
        #expect(landed.finished(refusal: nil) == .close)

        var refused = try Self.discarding()
        _ = refused.press(.discard)
        #expect(refused.finished(refusal: CorrectionRefusal.sendMayHaveGone.sentence) == .stay)
        #expect(refused.panel == AskingPanelContent(
            title: "Discard the correction to invoice 1042?",
            says: CorrectionRefusal.sendMayHaveGone.sentence,
            actions: [.init(id: "close", word: "Close", look: .accent)]))
        #expect(refused.escapes)
        #expect(refused.wayOut == .close)
        #expect(refused.press(.discard) == .nothing, "a refused discard was offered again")
        #expect(refused.press(.close) == .close)
    }

    @Test("a correction the screen already knows cannot be discarded is never asked: the panel opens on why")
    func aKnownRefusalIsNeverAsked() throws {
        var asking = try Self.discarding(refusal: CorrectionRefusal.sendMayHaveGone.sentence)

        #expect(asking.panel.says == CorrectionRefusal.sendMayHaveGone.sentence)
        #expect(asking.panel.actions.map(\.word) == ["Close"])
        #expect(asking.press(.discard) == .nothing)
        #expect(asking.press(.close) == .close)
    }

    @Test("a correction that cannot be sent is told why under Send the correction to invoice 1042?, with only Close")
    func aCorrectionThatCannotBeSentIsToldWhy() throws {
        let sentence = CorrectionRefusal.changesAnEarlierTaxYear(year: 2025).sentence
        var asking = CorrectionAsking.notSent(try Self.invoice(),
                                              question: CorrectInvoice.sendQuestion(number: 1_042),
                                              refusal: sentence)

        #expect(asking.panel == AskingPanelContent(
            title: "Send the correction to invoice 1042?", says: sentence,
            actions: [.init(id: "close", word: "Close", look: .accent)]))
        #expect(asking.wayOut == .close)
        #expect(asking.press(.keep) == .nothing)
        #expect(asking.press(.close) == .close)
    }

    @Test("Cancel this invoice, refused while a correction waits, keeps its question above the refusal, and any other refusal stays as it was")
    func cancelRefusedForACorrectionKeepsItsQuestion() throws {
        let invoice = try Self.invoice()
        let waiting = CancelInvoiceAsking(invoice: invoice, number: 1_042,
                                          refusal: CancellationRefusal.correctionIsWaiting.sentence,
                                          refusalKeepsTheQuestion: true)
        #expect(waiting.panel == AskingPanelContent(
            title: "Cancel invoice 1042?",
            says: "A correction to this invoice is waiting, so it is not canceled. Discard the "
                + "correction first, then cancel it. Nothing has been changed.",
            actions: [.init(id: "close", word: "Close", look: .accent)]))
        #expect(waiting.wayOut == .close)

        let other = CancelInvoiceAsking(invoice: invoice, number: 1_042, refusal: "Refused for another reason.")
        #expect(other.panel == AskingPanelContent(
            title: nil, says: "Refused for another reason.",
            actions: [.init(id: "close", word: "Close", look: .quiet)]))
    }
}
