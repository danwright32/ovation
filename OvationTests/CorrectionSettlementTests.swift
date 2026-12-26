import Foundation
import SwiftData
import Testing

/// ovation#952. What a correction comes to against the money on its invoice, and
/// the writing of it onto the invoice once it has gone.
///
/// ONE VALUE IS READ BY THE PAGE AND WRITTEN BY THE APPLY, and these cases hold the
/// two together: the page drawn before the send says what a page drawn from the
/// invoice says once the correction is applied.
@MainActor
struct CorrectionSettlementTests {

    private static func day(_ key: String) throws -> BusinessDate {
        try #require(BusinessCalendar.day(forKey: key))
    }

    private static func share(_ dollars: Int64, held: Bool = false, on key: String,
                              id: UUID = UUID()) throws -> MoneyGivenBack.Share {
        MoneyGivenBack.Share(allocation: id, amount: Money(dollars: dollars), isHeldMoney: held,
                             allocatedOn: try day(key), receivedOn: try day(key))
    }

    // MARK: the plan

    @Test("held money goes back before recorded money, and the newest of each first")
    func heldGoesBackFirst() throws {
        let oldRecorded = try Self.share(300, on: "2026-05-21")
        let newRecorded = try Self.share(300, on: "2026-05-25")
        let oldHeld = try Self.share(100, held: true, on: "2026-05-22")
        let newHeld = try Self.share(100, held: true, on: "2026-05-26")

        let plan = MoneyGivenBack.plan(taking: Money(dollars: 350),
                                       from: [oldRecorded, newHeld, newRecorded, oldHeld], movingRecorded: true)

        #expect(plan.cuts == [
            .init(allocation: newHeld.allocation, back: Money(dollars: 100), stays: .zero),
            .init(allocation: oldHeld.allocation, back: Money(dollars: 100), stays: .zero),
            .init(allocation: newRecorded.allocation, back: Money(dollars: 150), stays: Money(dollars: 150)),
        ])
        #expect(plan.back == Money(dollars: 350))
    }

    @Test("recorded money stays where the plan may only move held money, and nothing over moves nothing")
    func recordedMoneyStaysUnlessItMayMove() throws {
        let recorded = try Self.share(300, on: "2026-05-21")
        let held = try Self.share(100, held: true, on: "2026-05-22")

        let plan = MoneyGivenBack.plan(taking: Money(dollars: 250), from: [recorded, held], movingRecorded: false)

        #expect(plan.cuts == [.init(allocation: held.allocation, back: Money(dollars: 100), stays: .zero)])
        #expect(MoneyGivenBack.plan(taking: .zero, from: [recorded, held], movingRecorded: true) == .nothing)
        #expect(MoneyGivenBack.plan(taking: Money(cents: -1), from: [recorded], movingRecorded: true) == .nothing)
    }

    // MARK: the settlement

    @Test("a corrected total below what was paid counts only the money that stays, and holds the rest")
    func aLowerTotalHoldsTheRest() async throws {
        let world = try CorrectionWorld()
        let invoice = try world.sentInvoice()
        try await world.pay(Money(dollars: 700), onto: invoice)
        try await world.correctByRemovingTheRehearsal(invoice)

        let settlement = try #require(CorrectionSettlement(of: try world.reread(invoice)))

        #expect(settlement.prices.total == CorrectionWorld.totalWithoutTheRehearsal)
        #expect(settlement.paid == CorrectionWorld.totalWithoutTheRehearsal)
        #expect(settlement.held == Money(cents: 9_030))
        #expect(settlement.owed == .zero)
        #expect(settlement.isPaidInFull)
        #expect(settlement.settledOn == (try Self.day("2026-05-25")))
        #expect(settlement.figures == SentFigures(
            total: Money(cents: 60_970), tax: Money(cents: 4_970), discount: .zero,
            paid: Money(cents: 60_970), owed: .zero, chargedUnder: .notExempt, taxRate: .newYorkCity))
    }

    @Test("a corrected total above what was paid leaves the money where it is and says what is owed")
    func aHigherTotalOwesTheDifference() async throws {
        let world = try CorrectionWorld()
        let invoice = try world.sentInvoice()
        try await world.pay(Money(dollars: 200), onto: invoice)
        try await world.correctByRemovingTheRehearsal(invoice)

        let settlement = try #require(CorrectionSettlement(of: try world.reread(invoice)))

        #expect(settlement.moneyBack == .nothing)
        #expect(settlement.paid == Money(dollars: 200))
        #expect(settlement.owed == Money(cents: 40_970))
        #expect(!settlement.isPaidInFull)
    }

    @Test("an invoice with no correction, or one waiting on a shoot's times, has no settlement")
    func noSettlementWithoutAPrice() async throws {
        let world = try CorrectionWorld()
        let invoice = try world.sentInvoice()
        #expect(CorrectionSettlement(of: invoice) == nil)

        var charges = invoice.charges
        charges.shoots[0].shotUntil = nil
        charges.lines[0].hours = nil
        #expect(charges.isUnpriced)
        #expect(CorrectionSettlement(charging: charges, against: []) == nil)
    }

    // MARK: the apply

    /// Sends nothing: writes the message a send Gmail accepted would have, and
    /// applies it, the way the sender does in its one save.
    private static func apply(on invoice: Invoice, in world: CorrectionWorld,
                              at moment: Date = CorrectionWorld.now) throws -> SentMessage {
        try world.applyCorrection(on: invoice, at: moment)
    }

    @Test("applying puts the correction's charges on the invoice, which keeps its number, payments and history")
    func applyingKeepsTheNumberPaymentsAndHistory() async throws {
        let world = try CorrectionWorld()
        let invoice = try world.sentInvoice()
        try await world.pay(Money(dollars: 200), onto: invoice)
        try await world.correctByRemovingTheRehearsal(invoice)
        let corrected = try #require(try world.reread(invoice).correction).charges
        let keptLines = Set(corrected.lines.map(\.id))

        _ = try Self.apply(on: invoice, in: world)

        let read = try world.reread(invoice)
        #expect(read.charges == corrected)
        #expect(read.number == 1_042)
        #expect(read.sentStatus == .sent(route: .ovationSentIt, at: CorrectionWorld.firstSentAt))
        #expect(read.amountPaid == Money(dollars: 200))
        #expect(read.total == .priced(CorrectionWorld.totalWithoutTheRehearsal))
        #expect(Set(read.lineItems.map(\.id)) == keptLines, "a kept line was written as a new row")
        #expect(read.orderedSentMessages.map(\.kind) == [.invoice, .correction])
        #expect(read.correction == nil)
        #expect(read.correctedOn == CorrectionWorld.today)
        #expect(try world.count(InvoiceCorrection.self) == 0)
        #expect(try world.count(CorrectionShoot.self) == 0)
        #expect(try world.count(CorrectionLine.self) == 0)
        #expect(try world.count(Shoot.self) == 1)
        #expect(try world.count(LineItem.self) == 2)
    }

    @Test("the money over a lower total goes back to the client once, however often the apply is asked")
    func theMoneyOverGoesBackOnce() async throws {
        let world = try CorrectionWorld()
        let invoice = try world.sentInvoice()
        try await world.pay(Money(dollars: 700), onto: invoice)
        try await world.correctByRemovingTheRehearsal(invoice)

        let message = try Self.apply(on: invoice, in: world)

        // Asked again, as a launch after the save or a second answer would.
        let context = ModelContext(world.container)
        let again = try #require(try context.fetch(FetchDescriptor<SentMessage>()).first { $0.id == message.id })
        let read = try #require(again.invoice)
        #expect(try CorrectionApply.apply(again, to: read, at: CorrectionWorld.now.addingTimeInterval(60),
                                          in: context) == false)
        #expect(!context.hasChanges)

        // The pass that places held money finds this invoice owing nothing.
        _ = try await PaymentAllocator(modelContainer: world.container).placeHeldMoney(on: CorrectionWorld.today)

        let after = try world.reread(invoice)
        #expect(after.amountPaid == CorrectionWorld.totalWithoutTheRehearsal)
        #expect(after.isPaidInFull)
        let payment = try #require(try ModelContext(world.container).fetch(FetchDescriptor<Payment>()).first)
        #expect(payment.unallocated == Money(cents: 9_030))
        #expect(payment.overpaidInvoice?.number == 1_042)
        #expect(after.allocations.filter { $0.releasedOn == nil }.count == 1)
    }

    @Test("the first version's figures are kept with the correction where no earlier message holds them")
    func theReplacedFiguresAreKeptWhereNothingElseHoldsThem() async throws {
        let world = try CorrectionWorld()
        let unrecorded = try world.sentInvoice(recordingFirstSend: false)
        let before = try #require(SentFigures(of: unrecorded))
        try await world.correctByRemovingTheRehearsal(unrecorded)
        #expect(try Self.apply(on: unrecorded, in: world).replacedFigures == before)

        let other = try CorrectionWorld()
        let recorded = try other.sentInvoice()
        try await other.correctByRemovingTheRehearsal(recorded)
        #expect(try Self.apply(on: recorded, in: other).replacedFigures == nil)
    }

    /// ovation#1003. An invoice billed in QuickBooks went out from somewhere else, so
    /// no message and no PDF hold what the client was first told.
    @Test("a corrected invoice billed in QuickBooks keeps the figures it was billed at with the correction")
    func animportedInvoiceKeepsWhatItWasBilledAt() async throws {
        let world = try CorrectionWorld()
        let client = Client(name: "Ninth Street Players", taxStatus: .notExempt)
        client.setEmail("booker@client.example")
        world.context.insert(client)
        let billed = try #require(BusinessCalendar.day(forKey: "2026-05-01"))
        let invoice = Invoice.imported(number: 1_029, key: QuickBooksImportKey(sources: [.init(fileSHA256: "file", row: 2, rawRowSHA256: "row")]),
                                       batch: UUID(), client: client, invoiceDate: billed,
                                       dueDate: try #require(BusinessCalendar.day(forKey: "2026-05-15")))
        world.context.insert(invoice)
        invoice.add(LineItem.flat(Money(dollars: 960), describedAs: "Production photography"))
        invoice.add(LineItem.flat(Money(dollars: 120), describedAs: "Headshots"))
        invoice.recordSendState(.sent(route: .billedInQuickBooks, at: billed.instant))
        try world.save()
        let before = try #require(SentFigures(of: invoice))
        let id = invoice.persistentModelID
        try await world.corrector().open(id, on: CorrectionWorld.today)
        try await world.corrector().change(id) { charges in
            var less = charges
            less.lines.removeLast()
            return less
        }

        let message = try Self.apply(on: invoice, in: world)

        #expect(message.replacedFigures == before)
        #expect(before.total == Money(dollars: 1_080) + before.tax)
        #expect(try world.reread(invoice).sentMessages.count == 1)
        #expect(try Self.heldBefore(message, on: invoice, in: world) == before)
    }

    // MARK: what the client held before a correction (ovation#1090)

    /// What the client held before `message`, read through a fresh context as the
    /// history reads it.
    private static func heldBefore(_ message: SentMessage, on invoice: Invoice,
                                   in world: CorrectionWorld) throws -> SentFigures? {
        let read = try world.reread(invoice)
        let stored = try #require(read.sentMessages.first { $0.id == message.id })
        return read.figuresHeld(before: stored)
    }

    @Test("a first correction of an invoice whose first send was not recorded reads the figures kept with it")
    func afirstCorrectionOfAnUnrecordedSendReadsItsKeptFigures() async throws {
        let world = try CorrectionWorld()
        let invoice = try world.sentInvoice(recordingFirstSend: false)
        let before = try #require(SentFigures(of: invoice))
        try await world.correctByRemovingTheRehearsal(invoice)

        let message = try Self.apply(on: invoice, in: world)

        #expect(try Self.heldBefore(message, on: invoice, in: world) == before)
        #expect(before.total == CorrectionWorld.total)
    }

    @Test("a first correction of an invoice sent before figures were kept reads the figures kept with it")
    func afirstCorrectionOfASendBeforeVersion11ReadsItsKeptFigures() async throws {
        let world = try CorrectionWorld()
        let invoice = try world.sentInvoice()
        let before = try #require(SentFigures(of: invoice))
        try #require(invoice.issuingMessage).figures = nil
        try world.save()
        try await world.correctByRemovingTheRehearsal(invoice)

        let message = try Self.apply(on: invoice, in: world)

        #expect(message.replacedFigures == before)
        #expect(try Self.heldBefore(message, on: invoice, in: world) == before)
    }

    @Test("a correction of an invoice Ovation sent reads what that send's page said")
    func acorrectionOfAnOvationSendReadsTheSend() async throws {
        let world = try CorrectionWorld()
        let invoice = try world.sentInvoice()
        try await world.pay(Money(dollars: 200), onto: invoice)
        let sent = try #require(invoice.issuingMessage?.figures)
        try await world.correctByRemovingTheRehearsal(invoice)

        let message = try Self.apply(on: invoice, in: world)

        #expect(message.replacedFigures == nil)
        #expect(try Self.heldBefore(message, on: invoice, in: world) == sent)
        #expect(sent.total == CorrectionWorld.total)
        #expect(sent.owed == CorrectionWorld.total, "the page said what was owed when it was sent, not since")
    }

    @Test("a second correction reads what the first correction told the client, never the first send")
    func asecondCorrectionReadsTheFirstCorrection() async throws {
        let world = try CorrectionWorld()
        let invoice = try world.sentInvoice()
        let sent = try #require(invoice.issuingMessage?.figures)
        try await world.pay(Money(dollars: 200), onto: invoice)
        try await world.correctByRemovingTheRehearsal(invoice)
        let first = try Self.apply(on: invoice, in: world)
        let firstSaid = try #require(first.figures)
        let id = invoice.persistentModelID
        try await world.corrector().open(id, on: CorrectionWorld.today)
        try await world.corrector().change(id) { charges in
            try charges.addingLine(UUID(), summary: "Second shooter", unitAmount: Money(dollars: 300),
                                   serviceTypeID: nil)
        }

        let second = try Self.apply(on: invoice, in: world, at: CorrectionWorld.now.addingTimeInterval(3_600))

        #expect(try Self.heldBefore(second, on: invoice, in: world) == firstSaid)
        #expect(firstSaid.total == CorrectionWorld.totalWithoutTheRehearsal)
        #expect(firstSaid.owed == CorrectionWorld.totalWithoutTheRehearsal - Money(dollars: 200))
        #expect(try Self.heldBefore(first, on: invoice, in: world) == sent)
    }

    @Test("a second correction of an invoice whose first send was not recorded still reads the first correction")
    func asecondCorrectionOfAnUnrecordedSendReadsTheFirstCorrection() async throws {
        let world = try CorrectionWorld()
        let invoice = try world.sentInvoice(recordingFirstSend: false)
        let before = try #require(SentFigures(of: invoice))
        try await world.correctByRemovingTheRehearsal(invoice)
        let first = try Self.apply(on: invoice, in: world)
        let id = invoice.persistentModelID
        try await world.corrector().open(id, on: CorrectionWorld.today)
        try await world.corrector().change(id) { charges in
            try charges.addingLine(UUID(), summary: "Second shooter", unitAmount: Money(dollars: 300),
                                   serviceTypeID: nil)
        }

        let second = try Self.apply(on: invoice, in: world, at: CorrectionWorld.now.addingTimeInterval(3_600))

        #expect(second.replacedFigures == nil)
        #expect(try Self.heldBefore(second, on: invoice, in: world) == first.figures)
        #expect(try Self.heldBefore(first, on: invoice, in: world) == before)
    }

    /// Until the charges are put on, the invoice still holds the version the
    /// correction replaces, which is what the apply will keep.
    @Test("a correction that went and is not applied yet reads the invoice as the client still holds it")
    func acorrectionNotAppliedReadsTheInvoiceAsItStands() async throws {
        let world = try CorrectionWorld()
        let invoice = try world.sentInvoice(recordingFirstSend: false)
        let before = try #require(SentFigures(of: invoice))
        try await world.correctByRemovingTheRehearsal(invoice)
        let context = ModelContext(world.container)
        let read = try #require(try context.fetch(FetchDescriptor<Invoice>()).first)
        let settlement = try #require(CorrectionSettlement(of: read))
        let accepted = SentMessage(kind: .correction, recipients: ["booker@client.example"], copied: [], sentAt: CorrectionWorld.now,
                                   subject: "Corrected invoice 1042", gmailThreadID: nil, messageID: nil, gmailMessageID: nil,
                                   document: nil, figures: settlement.figures)
        context.insert(accepted)
        accepted.invoice = read

        #expect(read.figuresHeld(before: accepted) == before)
    }

    @Test("a message that is not a correction replaced nothing")
    func onlyACorrectionReplacedAnything() throws {
        let world = try CorrectionWorld()
        let invoice = try world.sentInvoice()
        #expect(invoice.figuresHeld(before: try #require(invoice.issuingMessage)) == nil)
    }

    @Test("an apply with no correction waiting is refused, and a message of another kind is not applied")
    func onlyACorrectionIsApplied() throws {
        let world = try CorrectionWorld()
        let invoice = try world.sentInvoice()
        let issued = try #require(invoice.issuingMessage)
        #expect(try CorrectionApply.apply(issued, to: invoice, at: CorrectionWorld.now, in: world.context) == false)

        let stray = SentMessage(kind: .correction, recipients: [], copied: [], sentAt: CorrectionWorld.now, subject: nil,
                                gmailThreadID: nil, messageID: nil, gmailMessageID: nil, document: nil, figures: nil)
        world.context.insert(stray)
        stray.invoice = invoice
        #expect(throws: CorrectionRefusal.noCorrectionWaiting) {
            try CorrectionApply.apply(stray, to: invoice, at: CorrectionWorld.now, in: world.context)
        }
    }

    // MARK: the page

    /// Everything a page says, as one comparable value.
    private static func said(_ page: InvoiceDocument) -> [[String]] {
        [[page.title, page.correctedLine ?? "", page.amountDueLabel, page.amountDue, page.dueLine]]
            + page.strip + page.items + page.money
    }

    @Test("the page drawn for the send says what a page drawn from the invoice says once applied",
          arguments: [200, 700])
    func thePageSentIsThePageAfterApply(paid dollars: Int64) async throws {
        let world = try CorrectionWorld()
        let invoice = try world.sentInvoice()
        try await world.pay(Money(dollars: dollars), onto: invoice)
        try await world.correctByRemovingTheRehearsal(invoice)
        let waiting = try world.reread(invoice)
        let settlement = try #require(CorrectionSettlement(of: waiting))
        let sent = try InvoiceDocument(correcting: waiting, settlement: settlement,
                                       correctedOn: CorrectionWorld.today, footer: .fixed)

        _ = try Self.apply(on: invoice, in: world)

        let applied = try world.reread(invoice)
        let after = try InvoiceDocument(invoice: applied, footer: .fixed)
        #expect(Self.said(sent) == Self.said(after))
        #expect(sent.figures == after.figures)
        #expect(sent.figures == SentFigures(of: applied))
        #expect(sent.chargedUnder == after.chargedUnder)
        #expect(sent.correctedLine == "Corrected May 28, 2026")
    }

    @Test("an invoice never corrected has no corrected line, so its page is the one it always drew")
    func anUncorrectedPageHasNoCorrectedLine() throws {
        let world = try CorrectionWorld()
        let page = try InvoiceDocument(invoice: try world.sentInvoice(), footer: .fixed)
        #expect(page.correctedLine == nil)
    }

    @Test("a correction sent under the status the invoice went out with keeps it after the client's changes")
    func theTaxStatusSentUnderIsKept() async throws {
        let world = try CorrectionWorld()
        let invoice = try world.sentInvoice()
        try await world.correctByRemovingTheRehearsal(invoice)
        let context = ModelContext(world.container)
        let client = try #require(try context.fetch(FetchDescriptor<Client>()).first)
        client.taxStatus = .exempt
        try context.save()

        _ = try Self.apply(on: invoice, in: world)

        let read = try world.reread(invoice)
        #expect(read.taxStatusCharged == .notExempt)
        #expect(read.total == .priced(CorrectionWorld.totalWithoutTheRehearsal))
    }

    // MARK: a correction to an invoice carrying a referral credit, ovation#1019

    @Test("a waiting correction is settled under the credit standing on the invoice, kept within what it charges",
          arguments: CreditedCorrection.allCases)
    func theSettlementKeepsTheCreditWithinTheCharges(correction: CreditedCorrection) async throws {
        let (world, invoice) = try await correction.waiting()

        let settlement = try #require(CorrectionSettlement(of: try world.reread(invoice)))

        #expect(settlement.charges.referralCredit?.hours == correction.creditAfter)
        #expect(settlement.charges.referralCredit?.amount
                == correction.creditAfter.map { Money.charge(for: $0, at: Money(dollars: 250)) })
        #expect(settlement.prices.total == correction.totalAfter)
        #expect(settlement.owed == correction.totalAfter)
        #expect(try world.referralBalance() == correction.bankedBefore, "settling it moved the bank")
    }

    @Test("applying a correction leaves the credit its page said and moves the bank once, however often asked",
          arguments: CreditedCorrection.allCases)
    func applyingKeepsTheCreditAndMovesTheBankOnce(correction: CreditedCorrection) async throws {
        let (world, invoice) = try await correction.waiting()
        let waiting = try world.reread(invoice)
        let settlement = try #require(CorrectionSettlement(of: waiting))
        let sent = try InvoiceDocument(correcting: waiting, settlement: settlement,
                                       correctedOn: CorrectionWorld.today, footer: .fixed)

        let message = try Self.apply(on: invoice, in: world)

        let applied = try world.reread(invoice)
        #expect(applied.referralCredit?.hours == correction.creditAfter)
        #expect(applied.total == .priced(correction.totalAfter))
        #expect(try world.referralBalance() == correction.bankedAfter)
        let after = try InvoiceDocument(invoice: applied, footer: .fixed)
        #expect(Self.said(sent) == Self.said(after))
        #expect(sent.figures == SentFigures(of: applied))

        // Asked again, as a launch after the save or a second answer would.
        let context = ModelContext(world.container)
        let again = try #require(try context.fetch(FetchDescriptor<SentMessage>()).first { $0.id == message.id })
        #expect(try CorrectionApply.apply(again, to: try #require(again.invoice),
                                          at: CorrectionWorld.now.addingTimeInterval(60), in: context) == false)
        #expect(!context.hasChanges)
        #expect(try world.referralBalance() == correction.bankedAfter)
        // The ledger and the invoice say one figure: the hours standing spent on the
        // invoice are the hours its credit holds, so none was returned or spent twice.
        #expect(try world.referralHoursSpent(on: invoice) == correction.creditAfter ?? .zero)
        let returns = try ModelContext(world.container).fetch(FetchDescriptor<ReferralLedgerEntry>())
            .filter { $0.hours > .zero && $0.earnedFromBookingKey == nil }
        #expect(Hours(hundredths: returns.map(\.hours.hundredths).reduce(0, +)) == correction.bankedAfter)
        #expect(returns.count == (correction.bankedAfter > .zero ? 1 : 0))
    }
}
