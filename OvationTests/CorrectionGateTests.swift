import Foundation
import SwiftData
import Testing

/// ovation#952. Everything that can refuse a correction's send, asked before it
/// goes: once Gmail accepts, the client holds it, so nothing here may first be
/// found afterwards.
@MainActor
struct CorrectionGateTests {

    /// The gate's answer for `invoice` as the store holds it, after `change` is made
    /// to it in one context.
    private static func refusal(_ invoice: Invoice, in world: CorrectionWorld,
                                now: Date = CorrectionWorld.now,
                                after change: (Invoice, InvoiceCorrection?) throws -> Void = { _, _ in })
    throws -> String? {
        let context = ModelContext(world.container)
        let id = invoice.persistentModelID
        let read = try #require(try context.fetch(FetchDescriptor<Invoice>()).first { $0.persistentModelID == id })
        try change(read, read.correction)
        return CorrectionGate.refusal(for: read, footer: .fixed, launch: .beforeAnyFixture, now: now,
                                      serviceTypes: try world.serviceTypes(in: context))
    }

    @Test("a correction nothing is wrong with is not refused")
    func anOrdinaryCorrectionGoes() async throws {
        let world = try CorrectionWorld()
        let invoice = try world.sentInvoice()
        try await world.correctByRemovingTheRehearsal(invoice)

        #expect(try Self.refusal(invoice, in: world) == nil)
    }

    @Test("an invoice with no correction waiting is refused in those words")
    func noCorrectionIsRefused() throws {
        let world = try CorrectionWorld()
        let invoice = try world.sentInvoice()

        #expect(try Self.refusal(invoice, in: world) == CorrectionRefusal.noCorrectionWaiting.sentence)
    }

    @Test("a correction whose send was begun is not sent again, and one Gmail accepted says so")
    func abegunSendIsNotRepeated() async throws {
        let world = try CorrectionWorld()
        let invoice = try world.sentInvoice()
        try await world.correctByRemovingTheRehearsal(invoice)
        let attempt = SendAttempt(destination: ["booker@client.example"], copied: [], wasRedirected: false,
                                  renderSHA256: "abc", startedAt: CorrectionWorld.now, document: nil)

        #expect(try Self.refusal(invoice, in: world) { _, correction in
            correction?.recordSendState(.attempting(attempt))
        } == CorrectionGate.sendHasBegun)
        #expect(try Self.refusal(invoice, in: world) { _, correction in
            correction?.recordSendState(.sent(route: .ovationSentIt, at: CorrectionWorld.now))
        } == CorrectionGate.alreadyAccepted)
    }

    @Test("what a correction charges is held to a draft's rules, in the draft's words")
    func theChargesAreHeldToADraftsRules() async throws {
        let world = try CorrectionWorld()
        let invoice = try world.sentInvoice()
        try await world.correctByRemovingTheRehearsal(invoice)

        #expect(try Self.refusal(invoice, in: world) { _, correction in
            correction?.discount = Discount(dollars: Money(dollars: 10_000))
        } == ReviewGate.sentence(for: .discountExceedsSubtotal))
        #expect(try Self.refusal(invoice, in: world) { _, correction in
            correction?.lines.removeAll()
        } == ReviewGate.sentence(for: .nothingIsBeingCharged))
        #expect(try Self.refusal(invoice, in: world) { _, correction in
            correction?.shoots.first?.shotUntil = nil
            for line in correction?.lines ?? [] where line.hours != nil { line.hours = nil }
        } == ReviewGate.sentence(for: .shootEndTimeNotGiven))
    }

    /// ovation#1019, Dan's decision of 2026-12-17: the credit is trimmed to what the
    /// corrected charges hold, as a draft's is, rather than the correction refused.
    @Test("a referral credit larger than the correction's charges is not refused, since the apply trims it")
    func acreditLargerThanTheChargesGoes() async throws {
        let world = try CorrectionWorld()
        let invoice = try world.sentInvoice()
        try await world.correctByRemovingTheRehearsal(invoice)
        let credit = ReferralCredit(hours: Hours(whole: 4), at: Money(dollars: 250), earnedFrom: nil)

        #expect(try Self.refusal(invoice, in: world) { read, correction in
            // The credit sits on the invoice and its correction alike: a correction
            // never changes it.
            read.referralCredit = credit
            correction?.referralCredit = credit
        } == nil)
    }

    @Test("no correction is refused for its referral credit", arguments: CreditedCorrection.allCases)
    func noCorrectionIsRefusedForItsCredit(correction: CreditedCorrection) async throws {
        let (world, invoice) = try await correction.waiting()

        #expect(try Self.refusal(invoice, in: world) == nil)
    }

    @Test("a correction carrying a referral credit where the invoice has none is not refused, and charges none")
    func acreditOnlyTheCorrectionCarriesIsLeftOut() async throws {
        let world = try CorrectionWorld()
        let invoice = try world.sentInvoice()
        try await world.correctByRemovingTheRehearsal(invoice)

        let context = ModelContext(world.container)
        let read = try #require(try context.fetch(FetchDescriptor<Invoice>()).first)
        read.correction?.referralCredit = ReferralCredit(hours: Hours(whole: 1), at: Money(dollars: 250),
                                                         earnedFrom: nil)

        #expect(CorrectionGate.refusal(for: read, footer: .fixed, launch: .beforeAnyFixture,
                                       now: CorrectionWorld.now,
                                       serviceTypes: try world.serviceTypes(in: context)) == nil)
        let settlement = try #require(CorrectionSettlement(of: read))
        #expect(settlement.charges.referralCredit == nil)
        #expect(settlement.prices.total == CorrectionWorld.totalWithoutTheRehearsal)
    }

    @Test("a correction to an invoice of an earlier tax year is refused where it changes that year's income")
    func anEarlierTaxYearIsRefused() async throws {
        let world = try CorrectionWorld()
        let invoice = try world.sentInvoice()
        try await world.correctByRemovingTheRehearsal(invoice)
        let nextYear = try #require(Calendar(identifier: .gregorian).date(byAdding: .year, value: 1,
                                                                         to: CorrectionWorld.now))

        #expect(try Self.refusal(invoice, in: world, now: nextYear)
                == CorrectionRefusal.changesAnEarlierTaxYear(year: 2026).sentence)
    }

    @Test("a line charged as a type Ovation no longer holds is refused before the send")
    func agoneServiceTypeIsRefused() async throws {
        let world = try CorrectionWorld()
        let invoice = try world.sentInvoice()
        try await world.correctByRemovingTheRehearsal(invoice)

        let said = try Self.refusal(invoice, in: world) { _, correction in
            correction?.lines.first { $0.summary == "Concert photography" }?.serviceTypeID = UUID()
        }
        #expect(said == CorrectedWriteRefusal.serviceTypeIsGone(line: "Concert photography").sentence)
    }
}
