import Foundation
import SwiftData
import Testing

/// ovation#1006. A referral credit stays within a draft's charges whenever the
/// charges change, and the hours that no longer fit go back to the client's bank
/// in the same save.
///
/// THE CREDIT IS CAPPED WHEN IT IS APPLIED, and that cap is only true of the
/// charges at that moment. A shortened shoot, a removed line or a negative line
/// added afterwards leaves a credit spending hours the invoice cannot hold, so
/// every change to a draft's charges asks the same rule again. Dan decided on
/// 2026-12-16 that the change is saved and the excess hours are returned, as a
/// canceled invoice returns its hours.
///
/// EVERY CASE DRIVES THE DRAFT'S OWN WRITER where the app has one, from a
/// different context than the one reading the result back, so what is measured
/// is what the screen's write does.
@MainActor
struct ReferralCreditWithinChargesTests {

    private static let dayKey = "2026-11-12"

    private static func day() throws -> BusinessDate {
        try #require(BusinessCalendar.day(forKey: dayKey))
    }

    /// A draft at $250 an hour with two timed shoots, two hours and one, each
    /// priced by its photography line, and a $300 flat rush line: $1,050 charged.
    /// The client earned ten hours and the credit writer spent the 4.2 that fit,
    /// so 5.8 stay banked.
    struct Draft {
        let container: ModelContainer
        let invoice: PersistentIdentifier
        let client: PersistentIdentifier
        let longShoot: PersistentIdentifier
        let shortShoot: PersistentIdentifier
        let rush: PersistentIdentifier
        let rushType: PersistentIdentifier
    }

    static let creditApplied = Hours(hundredths: 420)
    static let bankedAfterApplying = Hours(hundredths: 580)

    private static func draft() async throws -> Draft {
        let container = try OvationSchema.container(inMemory: true)
        let day = try day()
        let context = ModelContext(container)
        let client = Client(name: "Cedar Hill Youth Orchestra", taxStatus: .notExempt)
        context.insert(client)
        let invoice = Invoice(client: client, kind: .photography, invoiceDate: day,
                              hourlyRate: Money(dollars: 250), taxRate: .newYorkCity, createdOn: nil)
        invoice.dueDate = BusinessCalendar.day(forKey: "2026-11-26")
        context.insert(invoice)
        let long = Shoot(name: "Autumn Evensong", when: .dayOnly(day), venue: "St Anne's")
        long.shotFrom = ClockTime(hour: 19, minute: 0)
        long.shotUntil = ClockTime(hour: 21, minute: 0)
        invoice.add(long)
        let short = Shoot(name: "Rehearsal", when: .dayOnly(day), venue: "St Anne's")
        short.shotFrom = ClockTime(hour: 19, minute: 0)
        short.shotUntil = ClockTime(hour: 20, minute: 0)
        invoice.add(short)
        for shoot in [long, short] {
            let line = LineItem.hourly(hours: Hours(whole: 1), at: Money(dollars: 250),
                                       describedAs: "Photography", for: shoot)
            line.hours = nil
            invoice.add(line)
        }
        let type = ServiceType(name: "Rush turnaround", role: .ordinary,
                               defaultUnitAmount: Money(dollars: 300))
        context.insert(type)
        let rush = LineItem.flat(Money(dollars: 300), describedAs: "Rush turnaround")
        rush.serviceType = type
        invoice.add(rush)
        try context.save()

        try await ReferralLedger(modelContainer: container)
            .earn(Hours(whole: 10), for: client.persistentModelID,
                  fromBooking: "cedar-hill-2026-10-01", on: day)
        try await InvoiceReferralCreditWriter(modelContainer: container)
            .applyReferralCredit(on: invoice.persistentModelID, on: day)

        return Draft(container: container, invoice: invoice.persistentModelID,
                     client: client.persistentModelID, longShoot: long.persistentModelID,
                     shortShoot: short.persistentModelID, rush: rush.persistentModelID,
                     rushType: type.persistentModelID)
    }

    private static func read(_ id: PersistentIdentifier, in container: ModelContainer) throws -> Invoice {
        try #require(try ModelContext(container).fetch(FetchDescriptor<Invoice>())
            .first { $0.persistentModelID == id })
    }

    private static func balance(_ id: PersistentIdentifier, in container: ModelContainer) throws -> Hours {
        try #require(try ModelContext(container).fetch(FetchDescriptor<Client>())
            .first { $0.persistentModelID == id }).referralBalance
    }

    /// Writes a change the app has no draft writer for through the one place a
    /// draft's charges are put back, under the money gate as a writer would be.
    private static func writeBack(_ draft: Draft,
                                  _ change: (InvoiceCharges, Invoice, ModelContext) throws -> InvoiceCharges)
        async throws {
        let gate = MoneyWriteGates.gate(for: draft.container)
        await gate.lock()
        defer { gate.unlock() }
        let context = ModelContext(draft.container)
        let invoice = try #require(try context.fetch(FetchDescriptor<Invoice>())
            .first { $0.persistentModelID == draft.invoice })
        try invoice.write(change(invoice.charges, invoice, context), in: context, on: day())
        try context.save()
    }

    private static func uuid<T: PersistentModel>(of id: PersistentIdentifier, as type: T.Type,
                                                 in context: ModelContext,
                                                 _ key: KeyPath<T, UUID>) throws -> UUID {
        try #require(try context.fetch(FetchDescriptor<T>()).first { $0.persistentModelID == id })[keyPath: key]
    }

    /// Every way `InvoiceCharges` changes a draft's charges, by the name of the
    /// function that makes the change. `everyChangeIsHere` reads those names out
    /// of the source, so a change added there without a case here fails.
    enum Change: String, CaseIterable, CustomTestStringConvertible {
        case settingStart, settingEnd, removingLine, removingShoot, addingLine
        case editingLine, chargingLine, movingShoot, dueOn

        var testDescription: String { rawValue }

        /// TAKING A SHOOT AWAY IS NOT SAVED ON A DRAFT: `Invoice.write` refuses a
        /// value missing one of the invoice's shoots, and only a correction offers
        /// it (ovation#992). Should a draft ever save it, `write` asks the rule and
        /// this case's figures are the ones it must meet.
        var isRefusedOnADraft: Bool { self == .removingShoot }

        /// The hours the change leaves the credit unable to hold, worked out by
        /// hand from the fixture rather than read back.
        var excess: Hours {
            switch self {
            // The long shoot cut to one hour: $800 charged holds 3.2 hours.
            case .settingStart, .settingEnd, .removingShoot: return Hours(hundredths: 100)
            // The rush line gone or comped: $750 holds 3.0 hours.
            case .removingLine, .editingLine: return Hours(hundredths: 120)
            // A $200 allowance, or the rush line charged at $100: $850 holds 3.4.
            case .addingLine, .chargingLine: return Hours(hundredths: 80)
            // A day or a due date moves no charge.
            case .movingShoot, .dueOn: return .zero
            }
        }

        /// Makes the change as the app makes it on a draft.
        @MainActor
        func make(on draft: Draft) async throws {
            typealias Suite = ReferralCreditWithinChargesTests
            let day = try Suite.day()
            let times = ShootTimesWriter(modelContainer: draft.container)
            let lines = InvoiceLineWriter(modelContainer: draft.container)
            switch self {
            case .settingStart:
                try await times.setStart(ClockTime(hour: 20, minute: 0), on: draft.longShoot, on: day)
            case .settingEnd:
                try await times.setEnd(ClockTime(hour: 20, minute: 0), on: draft.longShoot, on: day)
            case .removingLine:
                try await lines.removeLine(draft.rush, on: day)
            case .editingLine:
                try await lines.editLine(draft.rush, summary: "Rush turnaround", hours: nil,
                                         unitAmount: .zero, on: day)
            case .addingLine:
                try await lines.addLine(ofType: draft.rushType, amount: Money(dollars: -200),
                                        to: draft.invoice, on: day)
            case .movingShoot:
                try await times.moveShoot(draft.shortShoot, to: try #require(BusinessCalendar.day(forKey: "2026-11-13")),
                                          on: day)
            case .removingShoot:
                try await Suite.writeBack(draft) { charges, _, context in
                    try charges.removingShoot(Suite.uuid(of: draft.shortShoot, as: Shoot.self, in: context, \.id))
                }
            case .chargingLine:
                try await Suite.writeBack(draft) { charges, _, context in
                    let rush = try Suite.uuid(of: draft.rush, as: LineItem.self, in: context, \.id)
                    let type = try Suite.uuid(of: draft.rushType, as: ServiceType.self, in: context, \.id)
                    return try charges.chargingLine(rush, as: "Rush turnaround", serviceTypeID: type,
                                                    unitAmount: Money(dollars: 100))
                }
            case .dueOn:
                try await Suite.writeBack(draft) { charges, _, _ in
                    try charges.dueOn(try #require(BusinessCalendar.day(forKey: "2026-12-12")))
                }
            }
        }
    }

    @Test("every change to a draft's charges leaves its referral credit within them, and banks exactly the excess",
          arguments: Change.allCases)
    func everyChangeKeepsTheCreditWithinTheCharges(change: Change) async throws {
        let draft = try await Self.draft()
        #expect(try Self.read(draft.invoice, in: draft.container).referralCredit?.hours == Self.creditApplied)
        #expect(try Self.balance(draft.client, in: draft.container) == Self.bankedAfterApplying)

        if change.isRefusedOnADraft {
            await #expect(throws: InvoiceChargesRefusal.notWrittenHere) { try await change.make(on: draft) }
            #expect(try Self.read(draft.invoice, in: draft.container).referralCredit?.hours == Self.creditApplied)
            #expect(try Self.balance(draft.client, in: draft.container) == Self.bankedAfterApplying)
            return
        }
        try await change.make(on: draft)

        let invoice = try Self.read(draft.invoice, in: draft.container)
        let charged = invoice.pricing.charged
        let credit = try #require(invoice.referralCredit)
        #expect(credit.amount <= charged, "\(change): a credit of \(credit.amount) against \(charged) charged")
        #expect(credit.hours == ReferralCredit.mostThatFits(in: charged, at: invoice.hourlyRate)
                    || change.excess == .zero,
                "\(change): the credit was not cut to what fits")
        #expect(credit.hours == Hours(hundredths: Self.creditApplied.hundredths - change.excess.hundredths))
        #expect(try Self.balance(draft.client, in: draft.container)
                    == Self.bankedAfterApplying + change.excess,
                "\(change): the bank did not rise by exactly the excess")
    }

    /// Adding a line twice adds two lines, and a line or shoot removed once is not
    /// there to remove again, so those three are not the same change made twice;
    /// the re-cap asked again after a removal is the case below.
    @Test("the same change made twice returns its hours once",
          arguments: Change.allCases.filter { ![.addingLine, .removingLine, .removingShoot].contains($0) })
    func theSameChangeTwiceReturnsOnce(change: Change) async throws {
        let draft = try await Self.draft()

        try await change.make(on: draft)
        try await change.make(on: draft)

        #expect(try Self.balance(draft.client, in: draft.container)
                    == Self.bankedAfterApplying + change.excess)
        #expect(try Self.read(draft.invoice, in: draft.container).referralCredit?.hours
                    == Hours(hundredths: Self.creditApplied.hundredths - change.excess.hundredths))
    }

    @Test("the re-cap asked twice of the same draft returns nothing the second time")
    func theRecapAskedTwiceReturnsNothingMore() async throws {
        let draft = try await Self.draft()
        try await Change.removingLine.make(on: draft)
        let banked = try Self.balance(draft.client, in: draft.container)

        try await Self.writeBack(draft) { charges, _, _ in charges }

        #expect(try Self.balance(draft.client, in: draft.container) == banked)
    }

    /// A NEGATIVE LINE CAN TAKE THE CHARGES TO NOTHING, and then no credit fits at
    /// all: the credit comes off and every hour goes back.
    @Test("charges taken to nothing take the whole credit off and bank every hour")
    func chargesTakenToNothingTakeTheWholeCredit() async throws {
        let draft = try await Self.draft()

        try await InvoiceLineWriter(modelContainer: draft.container)
            .addLine(ofType: draft.rushType, amount: Money(dollars: -1_050), to: draft.invoice, on: Self.day())

        #expect(try Self.read(draft.invoice, in: draft.container).referralCredit == nil)
        #expect(try Self.balance(draft.client, in: draft.container) == Hours(whole: 10))
    }

    /// A RETURN IS PART OF WHAT STANDS SPENT ON THE INVOICE, so taking the rest of
    /// the credit off gives back only what is left, never the hours already
    /// returned a second time.
    @Test("removing the credit after a shortened shoot gives back only what was left on it")
    func removingTheCreditAfterAReturnGivesBackTheRest() async throws {
        let draft = try await Self.draft()
        try await Change.settingEnd.make(on: draft)

        try await InvoiceReferralCreditWriter(modelContainer: draft.container)
            .removeReferralCredit(on: draft.invoice, on: Self.day())

        #expect(try Self.read(draft.invoice, in: draft.container).referralCredit == nil)
        #expect(try Self.balance(draft.client, in: draft.container) == Hours(whole: 10))
    }

    /// A SHOOT WAITING ON A TIME HAS NO PRICE, so there is nothing to fit the
    /// credit inside, and cutting it to the rate that the line falls back to would
    /// spend Dan's clearing of a time on returning hours he did not mean to give
    /// back. The next time typed prices the draft again, and the cap runs then.
    @Test("clearing a time leaves the credit, and the time typed again caps it")
    func clearingATimeLeavesTheCreditUntilItIsPriced() async throws {
        let draft = try await Self.draft()
        let times = ShootTimesWriter(modelContainer: draft.container)

        try await times.setEnd(nil, on: draft.longShoot, on: Self.day())
        #expect(try Self.read(draft.invoice, in: draft.container).referralCredit?.hours == Self.creditApplied)
        #expect(try Self.balance(draft.client, in: draft.container) == Self.bankedAfterApplying)

        try await times.setEnd(ClockTime(hour: 20, minute: 0), on: draft.longShoot, on: Self.day())
        #expect(try Self.read(draft.invoice, in: draft.container).referralCredit?.hours == Hours(hundredths: 320))
        #expect(try Self.balance(draft.client, in: draft.container) == Hours(hundredths: 680))
    }

    /// A shortened shoot whose save fails returns nothing, and a later change that
    /// moves no charge must carry none of the failed one with it.
    @Test("a shortened shoot that cannot be saved returns no hours, and the next change carries none of it")
    func afailedShorteningReturnsNothing() async throws {
        let draft = try await Self.draft()
        let times = ShootTimesWriter(modelContainer: draft.container)
        struct Failed: Error {}

        SaveStandIns.set({ _ in throw Failed() }, for: draft.container)
        await #expect(throws: Failed.self) {
            try await times.setEnd(ClockTime(hour: 20, minute: 0), on: draft.longShoot, on: Self.day())
        }
        SaveStandIns.set(nil, for: draft.container)
        #expect(try Self.read(draft.invoice, in: draft.container).referralCredit?.hours == Self.creditApplied)
        #expect(try Self.balance(draft.client, in: draft.container) == Self.bankedAfterApplying)

        try await times.setStart(ClockTime(hour: 19, minute: 0), on: draft.shortShoot, on: Self.day())
        let read = try Self.read(draft.invoice, in: draft.container)
        #expect(read.referralCredit?.hours == Self.creditApplied)
        #expect(read.shoots.first { $0.persistentModelID == draft.longShoot }?.shotUntil
            == ClockTime(hour: 21, minute: 0))
        #expect(try Self.balance(draft.client, in: draft.container) == Self.bankedAfterApplying)
    }

    // MARK: a return never gives back hours nobody spent

    /// Asks `ReferralLedger.recordReturn` for `hours` back on the draft, under the
    /// money gate as its callers hold it, and saves only if it was taken.
    private static func recordReturn(_ hours: Hours, on draft: Draft) async throws {
        let gate = MoneyWriteGates.gate(for: draft.container)
        await gate.lock()
        defer { gate.unlock() }
        let context = ModelContext(draft.container)
        let invoiceID = try uuid(of: draft.invoice, as: Invoice.self, in: context, \.id)
        try ReferralLedger.recordReturn(hours, onInvoice: invoiceID, on: day(),
                                        note: "Returned by the test", in: context)
        try context.save()
    }

    @Test("a return of more than stands spent on the invoice is refused, and banks nothing")
    func aReturnOfMoreThanWasSpentIsRefused() async throws {
        let draft = try await Self.draft()
        let invoiceID = try Self.uuid(of: draft.invoice, as: Invoice.self,
                                      in: ModelContext(draft.container), \.id)

        await #expect(throws: ReferralRefusal.noSpendOnInvoice(id: invoiceID)) {
            try await Self.recordReturn(Hours(hundredths: 421), on: draft)
        }
        #expect(try Self.balance(draft.client, in: draft.container) == Self.bankedAfterApplying)

        // The control: exactly what stands spent is taken.
        try await Self.recordReturn(Self.creditApplied, on: draft)
        #expect(try Self.balance(draft.client, in: draft.container) == Hours(whole: 10))
    }

    @Test("a return of no hours is refused, and banks nothing")
    func aReturnOfNoHoursIsRefused() async throws {
        let draft = try await Self.draft()

        await #expect(throws: ReferralRefusal.hoursAreNotPositive(asked: .zero)) {
            try await Self.recordReturn(.zero, on: draft)
        }
        #expect(try Self.balance(draft.client, in: draft.container) == Self.bankedAfterApplying)
    }

    @Test("a return on an invoice nothing was spent on is refused")
    func aReturnWithNoSpendIsRefused() async throws {
        let draft = try await Self.draft()
        try await InvoiceReferralCreditWriter(modelContainer: draft.container)
            .removeReferralCredit(on: draft.invoice, on: Self.day())
        let invoiceID = try Self.uuid(of: draft.invoice, as: Invoice.self,
                                      in: ModelContext(draft.container), \.id)

        await #expect(throws: ReferralRefusal.noSpendOnInvoice(id: invoiceID)) {
            try await Self.recordReturn(Hours(hundredths: 1), on: draft)
        }
        #expect(try Self.balance(draft.client, in: draft.container) == Hours(whole: 10))
    }

    /// AN IMPORT CAN RECORD A CREDIT WITH NO SPEND BEHIND IT. The credit is still
    /// cut to the charges, and nothing goes back, since returning it would invent
    /// hours the client never spent.
    @Test("a credit with no spend behind it is cut to the charges, and gives nothing back")
    func aCreditWithNoSpendIsCutWithNothingReturned() async throws {
        let draft = try await Self.draft()
        let context = ModelContext(draft.container)
        let invoiceID = try Self.uuid(of: draft.invoice, as: Invoice.self, in: context, \.id)
        let spends = try context.fetch(FetchDescriptor<ReferralLedgerEntry>())
            .filter { $0.spentOnInvoiceID == invoiceID }
        try #require(!spends.isEmpty, "the fixture spent nothing, so there is no spend to take away")
        spends.forEach(context.delete)
        try context.save()
        let banked = try Self.balance(draft.client, in: draft.container)

        try await Change.settingEnd.make(on: draft)

        #expect(try Self.read(draft.invoice, in: draft.container).referralCredit?.hours == Hours(hundredths: 320))
        #expect(try Self.balance(draft.client, in: draft.container) == banked)
        #expect(try ModelContext(draft.container).fetch(FetchDescriptor<ReferralLedgerEntry>())
            .filter { $0.spentOnInvoiceID == invoiceID }.isEmpty)
    }

    // MARK: a cut credit keeps the rate it was applied at (ovation#1042)

    /// Charges of one flat line of `charged` at `rate`, holding `credit`.
    private static func charges(_ charged: Money, at rate: Money, holding credit: ReferralCredit?) -> InvoiceCharges {
        InvoiceCharges(kind: .photography, invoiceDate: nil, dueDate: nil, hourlyRate: rate,
                       taxRate: .newYorkCity, taxStatus: nil, discount: nil, referralCredit: credit,
                       shoots: [],
                       lines: [InvoiceCharges.Line(id: UUID(), summary: "Photography", hours: nil,
                                                   unitAmount: charged, serviceTypeID: nil, shootID: nil)])
    }

    @Test("a credit applied at $250 and cut on a draft now at $300 gives back hours at $250")
    func aCutCreditKeepsTheRateItWasAppliedAt() throws {
        let credit = try #require(ReferralCredit(hours: Hours(hundredths: 420), at: Money(dollars: 250),
                                                 earnedFrom: nil))

        let cut = try #require(Self.charges(Money(dollars: 800), at: Money(dollars: 300), holding: credit)
            .referralCreditThatFits)

        #expect(cut.hours == Hours(hundredths: 320))
        #expect(cut.amount == Money(dollars: 800))
    }

    /// THE AWKWARD RATES ARE THE POINT: an amount that is not a whole number of
    /// cents per hundredth rounds, and the cut must round the same way the credit
    /// did without ever passing the charges. Every charge in cents below each
    /// credit is asked, at a current rate unlike any of them.
    @Test("a cut credit is the most hundredths that fit at its own amount per hour, never a penny over the charges",
          arguments: [(8_750, 777), (13_333, 101), (25_000, 420), (9_999, 1)] as [(Int64, Int64)])
    func aCutCreditIsTheMostThatFitsAtItsOwnRate(rateCents: Int64, hundredths: Int64) throws {
        let credit = try #require(ReferralCredit(hours: Hours(hundredths: hundredths),
                                                 at: Money(cents: rateCents), earnedFrom: nil))
        let amount = credit.amount.cents
        var wrong: [String] = []
        for charged in Int64(0)..<amount {
            let cut = Self.charges(Money(cents: charged), at: Money(cents: 19_999), holding: credit)
                .referralCreditThatFits
            let h = cut?.hours.hundredths ?? 0
            let proportional = Rounding.halfAwayFromZero(amount * h, over: hundredths)
            let next = Rounding.halfAwayFromZero(amount * (h + 1), over: hundredths)
            if (cut?.amount.cents ?? 0) != proportional || proportional > charged
                || (h < hundredths && next <= charged) || h >= hundredths || (cut != nil && h == 0) {
                wrong.append("\(charged)c: \(h) hundredths for \(cut?.amount.cents ?? 0)c")
            }
            if wrong.count > 5 { break }
        }
        #expect(wrong.isEmpty, "\(wrong)")
    }

    @Test("a credit at the draft's own rate is cut exactly as before")
    func aCreditAtTheCurrentRateCutsAsBefore() throws {
        let rate = Money(dollars: 250)
        let credit = try #require(ReferralCredit(hours: Hours(hundredths: 420), at: rate, earnedFrom: nil))
        var wrong: [Int64] = []
        for charged in stride(from: Int64(1), to: credit.amount.cents, by: 7) {
            let before = ReferralCredit.mostThatFits(in: Money(cents: charged), at: rate)
            let cut = Self.charges(Money(cents: charged), at: rate, holding: credit).referralCreditThatFits
            if cut?.hours ?? .zero != before || cut?.amount ?? .zero != Money.charge(for: before, at: rate) {
                wrong.append(charged)
            }
        }
        #expect(wrong.isEmpty, "charges in cents cut differently: \(wrong.prefix(5))")
    }

    @Test("a draft whose rate rose after its credit was applied banks the hours cut at the applied rate")
    func aDraftWhoseRateRoseBanksHoursAtTheAppliedRate() async throws {
        let draft = try await Self.draft()
        try await Self.writeBack(draft) { charges, _, _ in
            var raised = charges
            raised.hourlyRate = Money(dollars: 300)
            return raised
        }
        #expect(try Self.read(draft.invoice, in: draft.container).referralCredit?.hours == Self.creditApplied)

        try await Change.settingEnd.make(on: draft)

        let invoice = try Self.read(draft.invoice, in: draft.container)
        #expect(invoice.hourlyRate == Money(dollars: 300))
        #expect(invoice.referralCredit?.hours == Hours(hundredths: 320))
        #expect(invoice.referralCredit?.amount == Money(dollars: 800))
        #expect(try Self.balance(draft.client, in: draft.container) == Hours(hundredths: 680))
    }

    // MARK: no change is left out

    private static func source(_ file: StaticString = #filePath) throws -> String {
        let root = URL(fileURLWithPath: "\(file)").deletingLastPathComponent().deletingLastPathComponent()
        return try String(contentsOf: root.appending(path: "Ovation/Domain/InvoiceCharges.swift"), encoding: .utf8)
    }

    /// THE LIST IS READ FROM THE CODE, every function of `InvoiceCharges` that
    /// returns a changed `InvoiceCharges`, so a new change cannot be saved on a
    /// draft without a case above proving it keeps the credit within the charges.
    @Test("every function that changes a draft's charges has a case proving it keeps the credit within them")
    func everyChangeIsHere() throws {
        let pattern = /func\s+(\w+)\s*\([^)]*\)\s*(?:throws\s*)?->\s*InvoiceCharges\s*\{/
        let found = Set(try Self.source().matches(of: pattern).map { String($0.output.1) })

        #expect(found.count >= 9, "only \(found.count) changes were found, so the source is not being read")
        #expect(found == Set(Change.allCases.map(\.rawValue)),
                "changes with no case: \(found.subtracting(Change.allCases.map(\.rawValue)).sorted()); cases with no change: \(Set(Change.allCases.map(\.rawValue)).subtracting(found).sorted())")
    }
}
