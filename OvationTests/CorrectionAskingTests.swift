import Foundation
import SwiftData
import Testing

/// ovation#951, PRD 11e. What the invoice screen's asking panel says about
/// a correction: Discard correction asks first with its consequence, and a
/// correction that cannot be discarded is told why under the question it was
/// asked, with only Close.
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
        #expect(CorrectInvoice.discardQuestion(number: nil) == "Discard the correction to this invoice?")
        #expect(CorrectInvoice.discardConsequence(number: nil, total: "555.26")
                    == "This invoice stays as the client has it, for 555.26.")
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

    @Test("Remove asks first with Keep it and Remove the shoot drawn as harm, removes that one shoot once, and stays to say a refusal")
    func removeShootAsksFirst() throws {
        let shoot = UUID()
        var asking = CorrectionAsking.removeShoot(
            try Self.invoice(), shoot: shoot,
            question: "Remove Side by Side matinee, 30 Aug 2026?",
            consequence: "Its line, 2 hours for 500.00, comes off the correction, and the total becomes 691.36.")

        #expect(asking.panel == AskingPanelContent(
            title: "Remove Side by Side matinee, 30 Aug 2026?",
            says: "Its line, 2 hours for 500.00, comes off the correction, and the total becomes 691.36.",
            actions: [.init(id: "keep", word: "Keep it", look: .quiet),
                      .init(id: "removeShoot", word: "Remove the shoot", look: .destructive)]))
        #expect(asking.press(.discard) == .nothing, "a word the panel is not showing did something")
        #expect(asking.press(.removeShoot) == .removeShoot(shoot))
        #expect(asking.press(.removeShoot) == .nothing, "a second press removed again")
        #expect(!asking.escapes)

        #expect(asking.finished(refusal: InvoiceChargesRefusal.onlyShoot.sentence) == .stay)
        #expect(asking.panel.says == InvoiceChargesRefusal.onlyShoot.sentence)
        #expect(asking.panel.actions.map(\.word) == ["Close"])

        var kept = CorrectionAsking.removeShoot(try Self.invoice(), shoot: shoot, question: "q", consequence: "c")
        #expect(kept.press(.keep) == .close)
        #expect(!kept.onADraft)
    }

    @Test("Remove on a draft's booked shoot asks Keep it, Bill it on its own invoice, then Never bill it drawn as harm, and answers once")
    func removeABookedShootAsksAboutItsBooking() throws {
        let shoot = UUID()
        let says = "It came from a booking. Its line, 2 hours for 500.00, comes off this draft, and the total "
            + "becomes 691.36. Its booking is then billed nowhere unless you say so."
        var asking = CorrectionAsking.removeDraftShoot(
            try Self.invoice(), shoot: shoot, question: "Remove Side by Side matinee, 30 Aug 2026?",
            consequence: says, booked: true)

        #expect(asking.onADraft)
        #expect(asking.panel == AskingPanelContent(
            title: "Remove Side by Side matinee, 30 Aug 2026?", says: says,
            actions: [.init(id: "keep", word: "Keep it", look: .quiet),
                      .init(id: "billOnItsOwn", word: "Bill it on its own invoice", look: .quiet),
                      .init(id: "neverBill", word: "Never bill it", look: .destructive)]))
        #expect(asking.press(.removeShoot) == .nothing, "a booked shoot came off with its booking undecided")
        #expect(asking.press(.neverBill) == .bookedShoot(shoot, .neverBill))
        #expect(asking.press(.billOnItsOwn) == .nothing, "a second answer was given")
        #expect(!asking.escapes)

        var billed = CorrectionAsking.removeDraftShoot(try Self.invoice(), shoot: shoot, question: "q",
                                                       consequence: "c", booked: true)
        #expect(billed.press(.billOnItsOwn) == .bookedShoot(shoot, .billOnItsOwn))
        var kept = CorrectionAsking.removeDraftShoot(try Self.invoice(), shoot: shoot, question: "q",
                                                     consequence: "c", booked: true)
        #expect(kept.press(.keep) == .close)
    }

    @Test("Remove on a draft's shoot with no booking asks the correction's question, Keep it and Remove the shoot")
    func removeADraftShootWithNoBooking() throws {
        let shoot = UUID()
        var asking = CorrectionAsking.removeDraftShoot(
            try Self.invoice(), shoot: shoot, question: "Remove Side by Side matinee, 30 Aug 2026?",
            consequence: "Its line, 2 hours for 500.00, comes off this draft, and the total becomes 691.36.",
            booked: false)

        #expect(asking.onADraft)
        #expect(asking.panel.actions.map(\.word) == ["Keep it", "Remove the shoot"])
        #expect(asking.press(.neverBill) == .nothing)
        #expect(asking.press(.removeShoot) == .removeShoot(shoot))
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

    @Test("Cancel and Delete test invoice stand their answers 16 under the question, as their own designs do, and every other question 12")
    func howFarAQuestionStandsOff() throws {
        let invoice = try Self.invoice()
        #expect(CancelInvoiceAsking(invoice: invoice, number: 1_042, refusal: nil).panel.underTitle == 16)
        #expect(DeleteTestInvoiceAsking(invoice: invoice, number: 1_042, refusal: nil).panel.underTitle == 16)
        #expect(CancelInvoiceAsking(invoice: invoice, number: 1_042, refusal: "Not now.",
                                    refusalKeepsTheQuestion: true).panel.underTitle == 12)
        #expect(try Self.discarding().panel.underTitle == 12)
    }

    private struct UnknownFailure: Error {}

    @Test("a failure no rule words names what was being changed: the correction by default, the draft from the draft's writer")
    func anUnwordedFailureNamesWhatWasChanged() {
        #expect(CorrectInvoice.sentence(for: UnknownFailure())
                    .hasPrefix("That change to the correction could not be saved: "))
        #expect(CorrectInvoice.sentence(for: UnknownFailure(), changed: "the draft")
                    .hasPrefix("That change to the draft could not be saved: "))
        #expect(CorrectInvoice.sentence(for: InvoiceChargesRefusal.onlyShoot, changed: "the draft")
                    == InvoiceChargesRefusal.onlyShoot.sentence)
    }
}
