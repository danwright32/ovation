import BackstageGoogle
import Foundation
import SwiftData
import Testing

/// ovation#914, PRD 2 and 2a. An invoice made from scratch, with no booking behind it,
/// held to the five rules decided with Dan on 2026-12-12 (R1 to R5).
///
/// ON THE MAIN ACTOR, because `ReviewGate.refusal` and the reviewer are: the cases ask
/// what the screen and the send would say, and those are main actor isolated.
@MainActor
struct FromScratchInvoiceTests {

    /// Noon in New York on 2026-11-12, the day every draft here is made on.
    private static let noon = Date(timeIntervalSince1970: 1_794_502_800)
    private static let madeOn = BusinessDate.stamping(noon)
    private static let rate = Money(dollars: 250)

    private static func day(_ key: String) throws -> BusinessDate {
        try #require(BusinessCalendar.day(forKey: key))
    }

    /// A client Ovation holds, with an address and an answered tax status, so nothing
    /// about the client stands between a finished draft and its send.
    private static func storeWithAClient(termDays: Int? = nil) throws
        -> (ModelContainer, PersistentIdentifier) {
        let container = try OvationSchema.container(inMemory: true)
        let context = container.mainContext
        let client = Client(name: "Gallery Nine", taxStatus: .notExempt)
        client.setEmail("accounts@gallery.example")
        client.paymentTermDays = termDays
        context.insert(client)
        try context.save()
        return (container, client.persistentModelID)
    }

    private static func invoice(_ id: PersistentIdentifier,
                                in container: ModelContainer) throws -> Invoice? {
        try container.mainContext.fetch(FetchDescriptor<Invoice>())
            .first { $0.persistentModelID == id }
    }

    /// A line typed by hand, through the line writer the invoice screen uses.
    private static func addLine(_ amount: Money, to id: PersistentIdentifier,
                                in container: ModelContainer) async throws {
        let context = container.mainContext
        let type = ServiceType(name: "Print, 16 by 20", role: .ordinary, defaultUnitAmount: amount)
        context.insert(type)
        try context.save()
        try await InvoiceLineWriter(modelContainer: container)
            .addLine(ofType: type.persistentModelID, amount: amount, to: id, on: .stamping(Self.noon))
    }

    // MARK: making one

    @Test("a draft from scratch for a held client takes the rate, the tax rate and the client's standing terms")
    func adraftTakesTheSharedTerms() async throws {
        let (container, clientID) = try Self.storeWithAClient(termDays: 30)
        let workDay = try Self.day("2026-11-10")

        let id = try await FromScratchDrafter(modelContainer: container)
            .draft(for: clientID, kind: .printSale, workDay: workDay, at: Self.rate, on: Self.madeOn)

        let made = try #require(try Self.invoice(id, in: container))
        #expect(made.kind == .printSale)
        #expect(made.invoiceDate == workDay)
        #expect(made.hourlyRate == Self.rate)
        #expect(made.taxRate == .newYorkCity)
        #expect(made.createdOn == Self.madeOn)
        #expect(made.dueDate == BusinessCalendar.day(30, after: workDay))
        #expect(made.shoots.isEmpty)
        #expect(made.lineItems.isEmpty)
    }

    @Test("a client the store does not hold is refused, and no client is created")
    func aclientNotHeldIsRefused() async throws {
        let (container, _) = try Self.storeWithAClient()
        let (elsewhere, foreignClient) = try Self.storeWithAClient()
        _ = elsewhere

        await #expect(throws: FromScratchDraftRefusal.clientNotHeld) {
            _ = try await FromScratchDrafter(modelContainer: container)
                .draft(for: foreignClient, kind: .licensing, workDay: nil,
                       at: Self.rate, on: Self.madeOn)
        }
        #expect(try container.mainContext.fetch(FetchDescriptor<Client>()).count == 1)
        #expect(try container.mainContext.fetch(FetchDescriptor<Invoice>()).isEmpty)
    }

    // MARK: R1

    @Test("R1: an invoice made from scratch is numbered, sent and paid through the paths a booked one takes")
    func r1numberedSentAndPaidLikeABookedOne() async throws {
        let (container, clientID) = try Self.storeWithAClient()
        let id = try await FromScratchDrafter(modelContainer: container)
            .draft(for: clientID, kind: .licensing, workDay: try Self.day("2026-11-10"),
                   at: Self.rate, on: Self.madeOn)
        try await Self.addLine(Money(dollars: 400), to: id, in: container)

        let folder = URL.temporaryDirectory
            .appending(path: "ovation-from-scratch-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let settings = folder.appending(path: "sending.json")
        try Data(#"{"fromName":"Dan Wright","fromEmail":"dan@studio.example","destination":"clients"}"#.utf8)
            .write(to: settings)
        let gmail = InvoiceSenderTests.FakeGmail()
        let noon = Self.noon
        let reviewer = InvoiceReviewer(
            container: container, footer: { .fixed }, launch: { .beforeAnyFixture }, foundNotRecorded: { _, _ in nil }, sentMatch: .allPassed, settingsFile: settings,
            makeSender: { _, _ in .success(SendingRoute(sender: gmail, ready: { nil })) },
            loadSignature: SignatureFixtures.loads,
            documentsRoot: InvoiceSenderTests.sharedDocuments.root,
            clock: { noon })

        let review = try await reviewer.open(id).get()
        let number = try #require(try Self.invoice(id, in: container)?.number)
        #expect(review.numberTakenHere == number)

        await review.send()
        guard case .sent(_, let to, _, _) = review.state else {
            Issue.record("the send did not go: \(review.state)")
            return
        }
        #expect(to == ["accounts@gallery.example"])
        #expect(gmail.sent.count == 1)
        #expect(try Self.invoice(id, in: container)?.sentStatus.wasSent == true)

        let sent = try #require(try Self.invoice(id, in: container))
        let total = try #require(sent.total.price)
        let paid = try await PaymentAllocator(modelContainer: container)
            .record(total, method: .zelle, receivedOn: Self.madeOn, onto: id, press: UUID())
        #expect(paid.allocated == total)
        #expect(try Self.invoice(id, in: container)?.isPaidInFull == true)
    }

    // MARK: R2

    @Test("R2: a draft from scratch with no kind is refused by name, offering every kind there is")
    func r2nokindIsRefusedByName() async throws {
        let (container, clientID) = try Self.storeWithAClient()
        let id = try await FromScratchDrafter(modelContainer: container)
            .draft(for: clientID, kind: nil, workDay: try Self.day("2026-11-10"),
                   at: Self.rate, on: Self.madeOn)
        try await Self.addLine(Money(dollars: 400), to: id, in: container)
        let made = try #require(try Self.invoice(id, in: container))

        #expect(made.refusals.contains(.kindNotChosen))
        let said = try #require(ReviewGate.refusal(for: made, footer: .fixed, launch: .beforeAnyFixture))
        #expect(said == ReviewGate.sentence(for: .kindNotChosen))
        for kind in InvoiceKind.allCases where kind.wasRecorded {
            #expect(said.contains(kind.exportLabel.lowercased()), "\(kind) is not offered")
        }

        made.kind = .printSale
        #expect(!made.refusals.contains(.kindNotChosen))
        #expect(ReviewGate.refusal(for: made, footer: .fixed, launch: .beforeAnyFixture) == nil)
    }

    /// A QuickBooks invoice as the import writes one: kind not recorded, dated before
    /// launch day, and sent by the QuickBooks route.
    private static func imported(in container: ModelContainer) throws -> Invoice {
        let context = container.mainContext
        let client = Client(name: "Gallery Nine", taxStatus: .notExempt)
        context.insert(client)
        let key = QuickBooksImportKey(sources: [.init(fileSHA256: "a1", row: 6, rawRowSHA256: "b2")])
        let invoice = Invoice.imported(number: 412, key: key, batch: UUID(), client: client,
                                       invoiceDate: try Self.day("2025-03-01"),
                                       dueDate: try Self.day("2025-03-15"))
        context.insert(invoice)
        invoice.recordSendState(.sent(route: .billedInQuickBooks, at: Self.noon))
        return invoice
    }

    @Test("R2: an imported invoice, whose kind was never recorded, is not refused for it")
    func r2animportedInvoiceIsNotRefusedForItsKind() throws {
        let container = try OvationSchema.container(inMemory: true)
        let imported = try Self.imported(in: container)

        #expect(imported.kind == .notRecorded)
        #expect(!imported.refusals.contains(.kindNotChosen))
    }

    // MARK: R3

    @Test("R3: a draft from scratch with no date of the work is refused by name")
    func r3nodateIsRefusedByName() async throws {
        let (container, clientID) = try Self.storeWithAClient()
        let id = try await FromScratchDrafter(modelContainer: container)
            .draft(for: clientID, kind: .printSale, workDay: nil, at: Self.rate, on: Self.madeOn)
        try await Self.addLine(Money(dollars: 400), to: id, in: container)
        let made = try #require(try Self.invoice(id, in: container))

        #expect(made.refusals.contains(.workDateNotGiven))
        let said = try #require(ReviewGate.refusal(for: made, footer: .fixed, launch: .beforeAnyFixture))
        #expect(said == "Waiting on the date of the work, which is this invoice's date.")
    }

    @Test("R3: the date of the work decides the tax year and the list group as a shoot date does")
    func r3thedateOfTheWorkActsAsAShootDate() async throws {
        let (container, clientID) = try Self.storeWithAClient()
        let workDay = try Self.day("2026-11-10")
        let id = try await FromScratchDrafter(modelContainer: container)
            .draft(for: clientID, kind: .printSale, workDay: workDay, at: Self.rate, on: Self.madeOn)
        let fromScratch = try #require(try Self.invoice(id, in: container))
        let client = try #require(fromScratch.client)
        let booked = Invoice.draft(for: client, kind: .fromABooking, workDay: workDay,
                                   at: Self.rate, createdOn: Self.madeOn)
        booked.add(Shoot(name: "Recital", when: .dayOnly(workDay), venue: nil))

        #expect(fromScratch.invoiceDate?.year == booked.invoiceDate?.year)
        #expect(fromScratch.invoiceDate?.year == 2026)
        for today in [try Self.day("2026-11-10"), try Self.day("2026-11-01"), try Self.day("2027-01-20")] {
            let scratchStanding = InvoiceStanding(of: fromScratch, today: today, couldSettleMoreThanOne: false)
            let bookedStanding = InvoiceStanding(of: booked, today: today, couldSettleMoreThanOne: false)
            #expect(scratchStanding.shootDay != nil)
            #expect(scratchStanding.shootDay == bookedStanding.shootDay)
            #expect(InvoiceBand.allCases.filter { $0.claims(scratchStanding) }
                    == InvoiceBand.allCases.filter { $0.claims(bookedStanding) })
        }
    }

    // MARK: R4

    @Test("R4: work dated before launch day is refused by the launch rule, and work on launch day is not")
    func r4workBeforeLaunchDayIsRefused() async throws {
        let (container, clientID) = try Self.storeWithAClient()
        let drafter = FromScratchDrafter(modelContainer: container)
        let before = try #require(try Self.invoice(
            try await drafter.draft(for: clientID, kind: .printSale, workDay: try Self.day("2026-09-11"),
                                    at: Self.rate, on: Self.madeOn), in: container))
        let onTheDay = try #require(try Self.invoice(
            try await drafter.draft(for: clientID, kind: .printSale, workDay: try Self.day("2026-09-12"),
                                    at: Self.rate, on: Self.madeOn), in: container))
        let launch = LaunchCutoff.confirmed(try #require(LaunchDay(dayKey: "2026-09-12")))

        #expect(launch.refusals(for: before) == [.workBeforeLaunchDay])
        #expect(launch.refusals(for: onTheDay).isEmpty)
        #expect(ReviewGate.sentence(for: .workBeforeLaunchDay).contains("billed in QuickBooks"))
    }

    @Test("R4: with no launch day confirmed, or one that cannot be read, the work is refused by name")
    func r4anunsettledLaunchDayRefuses() async throws {
        let (container, clientID) = try Self.storeWithAClient()
        let made = try #require(try Self.invoice(
            try await FromScratchDrafter(modelContainer: container)
                .draft(for: clientID, kind: .printSale, workDay: try Self.day("2026-11-10"),
                       at: Self.rate, on: Self.madeOn), in: container))

        #expect(LaunchCutoff.notConfirmed.refusals(for: made) == [.launchDayNotConfirmed])
        #expect(LaunchCutoff.unreadable(stored: "soon").refusals(for: made) == [.launchDayUnreadable])
    }

    @Test("R4: an invoice already sent is never refused by the launch rule, so a QuickBooks invoice can be chased")
    func r4asentInvoiceIsNotAskedAboutLaunchDay() throws {
        let container = try OvationSchema.container(inMemory: true)
        let imported = try Self.imported(in: container)
        let launch = LaunchCutoff.confirmed(try #require(LaunchDay(dayKey: "2026-09-12")))

        #expect(launch.refusals(for: imported).isEmpty)
    }

    // MARK: R5

    @Test("R5: a draft left without a client and with nothing on it is discarded, even with its kind and date chosen")
    func r5adraftWithNoClientAndNothingOnItIsDiscarded() async throws {
        let (container, _) = try Self.storeWithAClient()
        let drafter = FromScratchDrafter(modelContainer: container)
        let id = try await drafter.draft(for: nil, kind: .printSale, workDay: try Self.day("2026-11-10"),
                                         at: Self.rate, on: Self.madeOn)

        #expect(try await drafter.leave(id) == .discarded)
        #expect(try ModelContext(container).fetch(FetchDescriptor<Invoice>()).isEmpty)
        #expect(try await drafter.leave(id) == .alreadyGone)
    }

    /// What Dan can have put on a draft that has no client yet.
    enum TypedOnIt: CaseIterable { case aLine, aDiscount, aReferralCredit }

    /// Puts one thing on the draft and nothing else. THE CREDIT IS SET ON THE ROW,
    /// because its writer refuses an invoice with no client: a draft holds one with
    /// no client only if the client went after the credit was spent.
    private static func put(_ typed: TypedOnIt, on id: PersistentIdentifier,
                            in container: ModelContainer) async throws {
        switch typed {
        case .aLine:
            try await addLine(Money(dollars: 400), to: id, in: container)
        case .aDiscount:
            try await InvoiceDiscountWriter(modelContainer: container)
                .setDiscount(try #require(Discount(percentBasisPoints: 1_000)), on: id)
        case .aReferralCredit:
            let context = ModelContext(container)
            let draft = try #require(try context.fetch(FetchDescriptor<Invoice>())
                .first { $0.persistentModelID == id })
            draft.referralCredit = try #require(
                ReferralCredit(hours: Hours(hundredths: 100), at: Pricing.standardHourlyRate,
                               earnedFrom: nil))
            try context.save()
        }
    }

    @Test("R5: a draft left without a client is kept when it has a line, a discount or a referral credit on it, each alone",
          arguments: TypedOnIt.allCases)
    func r5adraftWithNoClientAndSomethingOnItIsKept(typed: TypedOnIt) async throws {
        let (container, _) = try Self.storeWithAClient()
        let drafter = FromScratchDrafter(modelContainer: container)
        let id = try await drafter.draft(for: nil, kind: nil, workDay: nil, at: Self.rate, on: Self.madeOn)
        try await Self.put(typed, on: id, in: container)

        #expect(try await drafter.leave(id) == .keptBecauseItIsNoLongerBlank)

        let kept = try #require(try Self.invoice(id, in: container), "what was typed went with the draft")
        switch typed {
        case .aLine: #expect(kept.lineItems.count == 1)
        case .aDiscount: #expect(kept.discount != nil)
        case .aReferralCredit: #expect(kept.referralCredit != nil)
        }
        // AND THE LAUNCH'S SWEEP AGREES, being the same rule.
        #expect(try await drafter.discardDraftsLeftBlank() == 0)
        #expect(try Self.invoice(id, in: container) != nil)
    }

    @Test("R5: a kept draft with no client is discarded once what was on it is taken off again")
    func r5adraftEmptiedAgainIsDiscarded() async throws {
        let (container, _) = try Self.storeWithAClient()
        let drafter = FromScratchDrafter(modelContainer: container)
        let id = try await drafter.draft(for: nil, kind: nil, workDay: nil, at: Self.rate, on: Self.madeOn)
        try await Self.put(.aDiscount, on: id, in: container)
        #expect(try await drafter.leave(id) == .keptBecauseItIsNoLongerBlank)

        try await InvoiceDiscountWriter(modelContainer: container).setDiscount(nil, on: id)

        #expect(try await drafter.leave(id) == .discarded)
    }

    @Test("R5: a draft with a client stays when it is left, as an ordinary draft")
    func r5adraftWithAClientStays() async throws {
        let (container, clientID) = try Self.storeWithAClient()
        let drafter = FromScratchDrafter(modelContainer: container)
        let id = try await drafter.draft(for: clientID, kind: nil, workDay: nil, at: Self.rate, on: Self.madeOn)

        #expect(try await drafter.leave(id) == .keptWithItsClient)
        #expect(try Self.invoice(id, in: container) != nil)
    }

    @Test("R5: a clientless invoice that holds a number is kept, because the number sequence cannot lose it")
    func r5anumberedClientlessInvoiceIsKept() async throws {
        let (container, _) = try Self.storeWithAClient()
        let drafter = FromScratchDrafter(modelContainer: container)
        let id = try await drafter.draft(for: nil, kind: nil, workDay: nil, at: Self.rate, on: Self.madeOn)
        try #require(try Self.invoice(id, in: container)).number = 913
        try container.mainContext.save()

        #expect(try await drafter.leave(id) == .keptBecauseItIsNoLongerBlank)
        #expect(try Self.invoice(id, in: container) != nil)
    }
}
