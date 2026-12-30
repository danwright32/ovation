import Foundation
import SwiftData
import Testing

/// ovation#951, PRD 11a to 11e. The invoice screen while a correction waits: it
/// draws what the correction would charge, in place, and says of every figure that
/// it is not sent. The invoice it corrects is read for what the client has and for
/// the money on it, and is never changed.
///
/// THE FIGURES ARE THE SETTLED DESIGN'S OWN (`docs/design/settled/edit-and-resend.html`):
/// invoice 1042, sent on 12 Sep for 555.26 and paid in full, whose correction ends
/// the shoot half an hour later, at 9:00 PM, taking it to 691.36.
@MainActor
struct CorrectionScreenPresenterTests {

    private static func day(_ key: String) throws -> BusinessDate {
        try #require(BusinessCalendar.day(forKey: key))
    }

    /// Invoice 1042 in a store of its own, with the writer that corrects it.
    @MainActor
    private final class World {
        let container: ModelContainer
        let context: ModelContext
        let invoice: Invoice
        let today: BusinessDate
        var id: PersistentIdentifier { invoice.persistentModelID }

        /// - Parameter year: the year the invoice is dated, sent and paid in.
        /// - Parameter paid: whether the check for the whole of it was recorded.
        /// - Parameter matinee: whether the invoice also covers the next day's
        ///   matinee, 2:00 to 4:00 PM, as the design's two shoot frames draw.
        init(year: Int = 2026, paid: Bool = true, today: String = "2026-10-06",
             matinee: Bool = false) throws {
            container = try OvationSchema.container(inMemory: true)
            context = ModelContext(container)
            self.today = try CorrectionScreenPresenterTests.day(today)
            let client = Client(name: "Cedar Hill Youth Orchestra", taxStatus: .notExempt)
            client.setEmail("office@cedarhillyo.example")
            context.insert(client)
            let shot = try CorrectionScreenPresenterTests.day("\(year)-08-29")
            let made = Invoice(client: client, kind: .photography, invoiceDate: shot,
                               hourlyRate: Money(dollars: 250), taxRate: .newYorkCity, createdOn: nil)
            made.dueDate = try CorrectionScreenPresenterTests.day("\(year)-09-12")
            made.number = 1_042
            context.insert(made)
            let shoot = Shoot(name: "Side by Side concert", when: .dayOnly(shot),
                              venue: "Cedar Hill Arts Center")
            shoot.shotFrom = ClockTime("19:00")
            shoot.shotUntil = ClockTime("20:30")
            made.add(shoot)
            made.add(LineItem.hourly(hours: Hours(whole: 1), at: Money(dollars: 250),
                                     describedAs: "Concert photography", for: shoot))
            if matinee {
                let next = Shoot(name: "Side by Side matinee",
                                 when: .dayOnly(try CorrectionScreenPresenterTests.day("\(year)-08-30")),
                                 venue: "Cedar Hill Arts Center")
                next.shotFrom = ClockTime("14:00")
                next.shotUntil = ClockTime("16:00")
                made.add(next)
                made.add(LineItem.hourly(hours: Hours(whole: 2), at: Money(dollars: 250),
                                         describedAs: "Matinee photography", for: next))
            }
            made.add(LineItem.flat(Money(dollars: 60), describedAs: "Gallery prints"))
            made.add(LineItem.flat(Money(dollars: 75), describedAs: "Album design"))
            let sent = try CorrectionScreenPresenterTests.day("\(year)-09-12")
            made.recordSendState(.sent(route: .ovationSentIt, at: sent.instant))
            if paid {
                let received = try CorrectionScreenPresenterTests.day("\(year)-09-26")
                let payment = Payment(client: client, amount: try #require(made.total.price), method: .check,
                                      receivedOn: received)
                _ = payment.markCleared(on: try CorrectionScreenPresenterTests.day("\(year)-10-02"))
                context.insert(payment)
                let allocation = PaymentAllocation(payment: payment, invoice: made, amount: try #require(made.total.price),
                                                   allocatedOn: received, source: .recordedWithThePayment)
                context.insert(allocation)
                payment.allocations.append(allocation)
                made.allocations.append(allocation)
            }
            invoice = made
            try context.save()
        }

        func make(_ change: CorrectionChange) async throws {
            try await InvoiceCorrector(modelContainer: container).make(change, on: id, day: today)
        }

        /// The screen as the app reads it: from the store, through a context of its
        /// own, on `today`.
        func screen(serviceTypes: [ServiceType] = []) throws -> InvoiceScreenPresenter {
            let wanted = id
            let read = try #require(try ModelContext(container).fetch(FetchDescriptor<Invoice>())
                .first { $0.persistentModelID == wanted })
            return InvoiceScreenPresenter(invoice: read, footer: .fixed, launch: .beforeAnyFixture,
                                          today: today, serviceTypes: serviceTypes, documentsRoot: nil)
        }

        /// The correction the design draws: the shoot ends at 9:00 PM.
        func openAndEndAtNine() async throws {
            try await make(.open)
            let shoot = try #require(try screen().shoots.first)
            try await make(.endTime(shoot: shoot.charged, try #require(ClockTime("21:00"))))
        }
    }

    // MARK: D1, D3 and D5: what is drawn while a correction waits

    @Test("with no correction the screen is the sent invoice's own, and says nothing of one")
    func noCorrectionDrawsTheInvoice() throws {
        let world = try World()

        let screen = try world.screen()

        #expect(screen.correction == nil)
        #expect(screen.footAction == .paidInFull)
        #expect(screen.footSecond == .copy)
        #expect(screen.mayEdit == false)
        #expect(screen.lines.allSatisfy { $0.changes == nil })
        #expect(screen.money.map(\.label) == ["Subtotal", "Sales tax, 8.875%", "Total"])
        #expect(screen.money.last?.value == "555.26")
    }

    @Test("a waiting correction draws its own times, lines and totals in place, under a band saying it is not sent")
    func aWaitingCorrectionIsDrawnInPlace() async throws {
        let world = try World()
        try await world.openAndEndAtNine()

        let screen = try world.screen()

        let correcting = try #require(screen.correction, "the screen does not know a correction waits")
        #expect(correcting.band
                    == "Correction to invoice 1042, not sent. The client has the version sent 12 Sep, for 555.26.")
        #expect(screen.client == "Cedar Hill Youth Orchestra")
        #expect(screen.shoot == "Side by Side concert, 29 Aug 2026")
        #expect(screen.state == "Invoice 1042")
        #expect(screen.shoots.map(\.end) == [ClockTime("21:00")])
        // The hours figure is the draft screen's own, which writes two hours as 2.0.
        #expect(screen.shoots.first?.derived == "2h, billed as 2.0 hours, rounded to the nearest quarter")
        #expect(screen.lines.map(\.amount) == ["500.00", "60.00", "75.00"])
        #expect(screen.lines.map(\.describes) == ["Side by Side concert", "Gallery prints", "Album design"])
        #expect(screen.money.map(\.label)
                    == ["Subtotal", "Sales tax, 8.875%", "Total", "Paid 26 Sep by check", "Owed once sent"])
        #expect(screen.money.map(\.value) == ["635.00", "56.36", "691.36", "-555.26", "136.10"])
        #expect(screen.money.map(\.isTotal) == [false, false, false, false, true],
                "what will be owed carries the weight, as Outstanding does")
        #expect(screen.issued == "29 Aug 2026")
        #expect(screen.due == "12 Sep 2026")
    }

    /// R2. The row is what WILL be owed, and the invoice the list, the export and
    /// the balances read still comes to what the client was told.
    @Test("nothing on a waiting correction reads as a balance: its last money row is Owed once sent, and the invoice still totals what was sent")
    func aWaitingCorrectionIsOnlyEverNotYetSent() async throws {
        let world = try World()
        try await world.openAndEndAtNine()

        let screen = try world.screen()

        #expect(!screen.money.contains { $0.label == "Outstanding" })
        #expect(screen.money.last?.label == "Owed once sent")
        #expect(screen.footAction == .correction)
        #expect(screen.paymentStarts == nil)
        let stored = try #require(try ModelContext(world.container).fetch(FetchDescriptor<Invoice>()).first)
        #expect(PDFText.amount(try #require(stored.total.price)) == "555.26")
        #expect(stored.amountDue == .priced(.zero))
        #expect(stored.isPaidInFull)
    }

    @Test("a correction that comes to less than was paid is owed nothing once sent, never a negative figure")
    func alowerCorrectionOwesNothing() async throws {
        let world = try World()
        try await world.make(.open)
        let prints = try #require(try world.screen().lines.first { $0.describes == "Gallery prints" }?.changes)
        try await world.make(.removeLine(prints.line))

        let screen = try world.screen()

        #expect(screen.money.last?.label == "Owed once sent")
        #expect(screen.money.last?.value == "0.00")
    }

    // MARK: D3: the band's action sends the version the client has

    @Test("the band offers Send a copy of it on a paid invoice and Remind on one still owed", arguments: [
        true, false,
    ])
    func theBandSendsTheVersionTheClientHas(paid: Bool) async throws {
        let world = try World(paid: paid)
        try await world.make(.open)

        let correcting = try #require(try world.screen().correction)

        #expect(correcting.bandSends == (paid ? .copy : .reminder))
        #expect(correcting.bandWord == (paid ? "Send a copy of it" : "Remind"))
    }

    // MARK: D4, D6 and D8: what can be changed

    @Test("each flat written line carries Change with what its panel starts from, and the shoot's own line carries none")
    func writtenLinesCarryChange() async throws {
        let world = try World()
        try await world.openAndEndAtNine()

        let screen = try world.screen()

        #expect(screen.lines.map { $0.changes?.name } == [nil, "Gallery prints", "Album design"])
        #expect(screen.lines.map { $0.changes?.amount } == [nil, "60.00", "75.00"])
        #expect(screen.mayEdit, "the times and the due date are changed where they are drawn")
        let correcting = try #require(screen.correction)
        #expect(correcting.mayChange)
        #expect(correcting.shootDays.map(\.day) == ["29 Aug 2026"])
        #expect(correcting.shootDays.map(\.shoot) == screen.shoots.map(\.charged))
    }

    @Test("a line charged by hours of its own carries Change, starting from its hours, its rate and the amount they make")
    func alineByItsOwnHoursCarriesChange() async throws {
        let world = try World()
        world.invoice.add(LineItem.hourly(hours: Hours(whole: 2), at: Money(dollars: 75),
                                          describedAs: "Editing", for: nil))
        world.invoice.add(LineItem.hourly(hours: Hours(quarters: 5), at: Money(dollars: 80),
                                          describedAs: "Retouching", for: nil))
        try world.context.save()
        try await world.make(.open)

        let lines = try world.screen().lines
        let editing = try #require(lines.first { $0.describes == "Editing" }?.changes)
        let retouching = try #require(lines.first { $0.describes == "Retouching" }?.changes)

        #expect(editing.name == "Editing")
        #expect(editing.amount == "150.00")
        #expect(editing.hourly == .init(hours: "2", rate: "75.00"))
        #expect(retouching.hourly == .init(hours: "1.25", rate: "80.00"))
        #expect(retouching.amount == "100.00")
        #expect(lines.first { $0.describes == "Gallery prints" }?.changes?.hourly == nil,
                "a flat line was given hours to change")
    }

    @Test("Change offers a line only the types it can be charged as, and always the one it has")
    func changeOffersOnlyTheTypesTheLineCanTake() async throws {
        let world = try World()
        let types = [ServiceType(name: "Photography", role: .hourlyPhotography, defaultUnitAmount: nil),
                     ServiceType(name: "Print sale", role: .printSale, defaultUnitAmount: nil),
                     ServiceType(name: "Rush turnaround", role: .photographyExtra, defaultUnitAmount: nil),
                     ServiceType(name: "Album design", role: .ordinary, defaultUnitAmount: nil)]
        for type in types { world.context.insert(type) }
        func add(_ line: LineItem, as type: ServiceType?) {
            line.serviceType = type
            world.invoice.add(line)
        }
        let (two, rate) = (Hours(whole: 2), Money(dollars: 75))
        add(.hourly(hours: two, at: rate, describedAs: "Editing"), as: nil)
        add(.hourly(hours: two, at: rate, describedAs: "Prints by the hour"), as: types[1])
        add(.flat(rate, describedAs: "Rush"), as: types[2])
        add(.flat(rate, describedAs: "Shoot at a flat amount"), as: types[0])
        try world.context.save()
        try await world.make(.open)

        let screen = try world.screen(serviceTypes: types)
        func offered(_ line: String) throws -> [String] {
            try #require(screen.lines.first { $0.describes == line }?.changes).types.map(\.name)
        }
        #expect(try offered("Editing") == ["Photography", "Album design"])
        #expect(try offered("Prints by the hour") == ["Photography", "Print sale", "Album design"])
        #expect(try offered("Rush") == ["Print sale", "Rush turnaround", "Album design"])
        #expect(try offered("Shoot at a flat amount")
                == ["Photography", "Print sale", "Rush turnaround", "Album design"])
    }

    @Test("the hourly panel works its amount out from the hours and the rate typed, and from nothing it cannot read",
          arguments: [("2", "75.00", "150.00"), ("1.5", "80", "120.00"), ("1.25", "$80.00", "100.00"),
                      ("0", "75.00", nil), ("-2", "75.00", nil), ("", "75.00", nil), ("2", "", nil),
                      ("two", "75.00", nil)] as [(String, String, String?)])
    func theAmountIsWorkedOut(hours: String, rate: String, amount: String?) {
        #expect(InvoiceScreenPresenter.LineChange.Hourly.workedOut(hours: hours, rate: rate)
                    .map(PDFText.amount) == amount)
    }

    // MARK: D23 to D26: an invoice with several shoots

    @Test("with several shoots the head names the first shoot and its date, then how many more")
    func theHeadCountsTheOtherShoots() async throws {
        let world = try World(matinee: true)
        try await world.openAndEndAtNine()

        #expect(try world.screen().shoot == "Side by Side concert, 29 Aug 2026 and 1 more")
    }

    @Test("each shoot of a correction with several asks before it comes off, naming its date, its line and the total it becomes")
    func eachShootAsksBeforeItComesOff() async throws {
        let world = try World(matinee: true)
        try await world.openAndEndAtNine()

        let days = try #require(try world.screen().correction).shootDays
        #expect(days.map(\.name) == ["Side by Side concert", "Side by Side matinee"])
        #expect(days.last?.removal == .init(
            question: "Remove Side by Side matinee, 30 Aug 2026?",
            consequence: "Its line, 2 hours for 500.00, comes off the correction, and the total becomes 691.36."))
        #expect(days.first?.removal?.question == "Remove Side by Side concert, 29 Aug 2026?")
    }

    @Test("the question names every line a shoot prices, from what the correction holds now")
    func theQuestionNamesEveryLine() async throws {
        let world = try World(matinee: true)
        let matinee = try #require(world.invoice.shoots.first { $0.name == "Side by Side matinee" })
        world.invoice.add(LineItem.hourly(hours: Hours(whole: 1), at: Money(dollars: 100),
                                          describedAs: "Matinee travel", for: matinee))
        try world.context.save()
        try await world.openAndEndAtNine()
        let shoot = try #require(try world.screen().shoots.last)
        try await world.make(.endTime(shoot: shoot.charged, try #require(ClockTime("17:00"))))

        let removal = try #require(try world.screen().correction?.shootDays.last?.removal)
        #expect(removal.consequence == "Its lines, 3 hours for 750.00 and 3 hours for 300.00, come off the "
                    + "correction, and the total becomes 691.36.")
    }

    @Test("a correction with one shoot offers no way to remove it, since the last shoot stays")
    func theOnlyShootOffersNoRemove() async throws {
        let world = try World()
        try await world.openAndEndAtNine()

        let days = try #require(try world.screen().correction).shootDays
        #expect(days.count == 1)
        #expect(days.first?.removal == nil)
        #expect(try world.screen().shoot == "Side by Side concert, 29 Aug 2026")
    }

    @Test("a correction whose send may have gone out is drawn with nothing to change, and Discard is answered before it is asked")
    func asendThatMayHaveGoneChangesNothing() async throws {
        let world = try World()
        try await world.openAndEndAtNine()
        let correction = try #require(try world.context.fetch(FetchDescriptor<InvoiceCorrection>()).first)
        correction.recordSendState(.couldNotDetermine(checkedAt: world.today.instant))
        try world.context.save()

        let screen = try world.screen()

        let correcting = try #require(screen.correction)
        #expect(!correcting.mayChange)
        #expect(!screen.mayEdit)
        #expect(screen.lines.allSatisfy { $0.changes == nil })
        #expect(correcting.shootDays.isEmpty)
        #expect(correcting.whyNotDiscarded == CorrectionRefusal.sendMayHaveGone.sentence)
        #expect(screen.lines.map(\.amount) == ["500.00", "60.00", "75.00"], "it is still the correction that is drawn")
    }

    // MARK: D9 and D10: what the asking panel is told

    @Test("Discard asks about the invoice by number and says what stays, for the total the client has")
    func discardNamesItsConsequence() async throws {
        let world = try World()
        try await world.openAndEndAtNine()

        let correcting = try #require(try world.screen().correction)

        #expect(correcting.discardQuestion == "Discard the correction to invoice 1042?")
        #expect(correcting.discardConsequence == "Invoice 1042 stays as the client has it, for 555.26.")
        #expect(correcting.whyNotDiscarded == nil)
    }

    @Test("Cancel this invoice is refused under its own question while a correction waits")
    func cancelIsRefusedUnderItsQuestion() async throws {
        let world = try World(paid: false)
        #expect(try world.screen().cancelling?.refusal == nil)
        try await world.make(.open)

        let cancelling = try #require(try world.screen().cancelling)

        #expect(cancelling.refusal == CancellationRefusal.correctionIsWaiting.sentence)
        #expect(cancelling.refusalKeepsTheQuestion)
    }

    /// The correction opened and its send begun, then, where `accepted`, Gmail's
    /// acceptance recorded with its charges not yet on the invoice.
    private static func sendBegun(_ world: World, accepted: Bool) async throws {
        try await world.make(.open)
        let context = ModelContext(world.container)
        let correction = try #require(try context.fetch(FetchDescriptor<InvoiceCorrection>()).first)
        let invoice = try #require(correction.invoice)
        correction.recordSendBegan(
            SendAttempt(destination: ["office@cedarhillyo.example"], copied: [], wasRedirected: false, renderSHA256: "",
                        startedAt: world.today.instant, document: nil),
            carrying: try #require(CorrectionSettlement(of: invoice)?.figures))
        if accepted { correction.recordSendState(.sent(route: .ovationSentIt, at: world.today.instant)) }
        try context.save()
    }

    /// What Cancel this invoice opens on, as `ShellView` builds it from the screen.
    private static func cancelPanel(_ world: World) throws -> AskingPanelContent {
        let cancelling = try #require(try world.screen().cancelling)
        return CancelInvoiceAsking(invoice: world.id, number: cancelling.number, refusal: cancelling.refusal,
                                   refusalKeepsTheQuestion: cancelling.refusalKeepsTheQuestion).panel
    }

    @Test("Cancel on a correction whose send may have gone out is refused under its own question, asking whether it went, with only Close")
    func cancelIsRefusedUnderItsQuestionWhileTheSendMayHaveGone() async throws {
        let world = try World(paid: false)
        try await Self.sendBegun(world, accepted: false)

        #expect(try Self.cancelPanel(world) == AskingPanelContent(
            title: "Cancel invoice 1042?",
            says: "A correction to this invoice may have gone out, so it is not canceled. Say on the invoice "
                + "whether it went out first. Nothing has been changed.",
            actions: [.init(id: "close", word: "Close", look: .accent)]))
    }

    @Test("Cancel on a correction that went out with its charges not on is refused under its own question until they are, with only Close")
    func cancelIsRefusedUnderItsQuestionWhileTheChargesAreNotOn() async throws {
        let world = try World(paid: false)
        try await Self.sendBegun(world, accepted: true)

        #expect(try Self.cancelPanel(world) == AskingPanelContent(
            title: "Cancel invoice 1042?",
            says: "A correction to this invoice went out and its charges are not on it yet, so it is not "
                + "canceled until they are. Nothing has been changed.",
            actions: [.init(id: "close", word: "Close", look: .accent)]))
    }

    // MARK: the foot's dates

    @Test("the due date control offers the terms counted from the correction's own invoice date")
    func theTermsFollowTheCorrection() async throws {
        let world = try World()
        try await world.make(.open)
        let shoot = try #require(try world.screen().shoots.first)
        try await world.make(.shootDay(shoot: shoot.charged, try Self.day("2026-09-05")))

        let screen = try world.screen()

        #expect(screen.issued == "5 Sep 2026")
        #expect(screen.due == "19 Sep 2026", "the fourteen days the client was given move with the shoot")
        #expect(screen.shoot == "Side by Side concert, 5 Sep 2026")
        #expect(screen.dueChoices.first { $0.isCurrent }?.lands == "19 Sep 2026")
        let stored = try #require(try ModelContext(world.container).fetch(FetchDescriptor<Invoice>()).first)
        #expect(stored.invoiceDate?.dayKey == "2026-08-29", "the sent invoice was redated")
    }

    // MARK: no price (ovation#924)

    /// Takes the shoot's times and its line's hours off the sent invoice, so it has no
    /// price. No writer does this to a sent invoice; the screen must still not draw a
    /// figure for one that has none.
    private static func unprice(_ invoice: Invoice, in context: ModelContext) throws {
        for shoot in invoice.shoots {
            shoot.shotFrom = nil
            shoot.shotUntil = nil
        }
        for line in invoice.lineItems where line.shoot != nil { line.hours = nil }
        try context.save()
        try #require(invoice.total == .notPricedYet)
    }

    @Test("a correction with no price draws its Total blank and no Owed once sent beneath it")
    func anUnpricedCorrectionOwesNoFigure() async throws {
        let world = try World()
        try await world.make(.open)
        let context = ModelContext(world.container)
        let correction = try #require(try context.fetch(FetchDescriptor<InvoiceCorrection>()).first)
        for shoot in correction.shoots {
            shoot.shotFrom = nil
            shoot.shotUntil = nil
        }
        for line in correction.lines where line.shootID != nil { line.hours = nil }
        try context.save()
        try #require(correction.charges.pricing.total == .notPricedYet)

        let money = try world.screen().money
        #expect(money.first { $0.label == "Total" }?.value == "")
        #expect(!money.contains { $0.label == "Owed once sent" })
    }

    @Test("the band names no figure for a sent invoice with no price")
    func theBandNamesNoFigureWithNoPrice() async throws {
        let world = try World(paid: false)
        try await world.make(.open)
        try Self.unprice(world.invoice, in: world.context)

        let band = try #require(try world.screen().correction?.band)
        #expect(!band.contains(" for "), "the band said \(band)")
        #expect(band.hasSuffix("."))
    }

    @Test("the discard consequence names no figure for a sent invoice with no price")
    func theDiscardConsequenceNamesNoFigureWithNoPrice() async throws {
        let world = try World(paid: false)
        try await world.make(.open)
        try Self.unprice(world.invoice, in: world.context)

        #expect(try world.screen().correction?.discardConsequence
                == "Invoice 1042 stays as the client has it.")
    }
}
