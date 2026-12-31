import Foundation
import SwiftData
import Testing

@MainActor
struct WhatAnInvoiceIsForTests {

    private static let noon = Date(timeIntervalSince1970: 1_794_531_600)
    private static let today = BusinessDate.stamping(noon)

    private let context: ModelContext

    init() throws {
        context = ModelContext(try OvationSchema.container(inMemory: true))
    }

    enum Charged: String, CaseIterable {
        case photography = "Photography", print = "Print sale", license = "Licensing",
             rush = "Rush turnaround", preview = "Preview images", travel = "Travel", untyped = "Discontinued"
    }

    private func line(_ charged: Charged) -> LineItem {
        guard charged != .untyped else { return .flat(Money(dollars: 40), describedAs: charged.rawValue) }
        let type = ServiceType.startingList().first { $0.name == charged.rawValue }
            ?? ServiceType(name: charged.rawValue, role: .ordinary, defaultUnitAmount: nil)
        context.insert(type)
        let line = type.role.isByTheHour
            ? LineItem.hourly(hours: Hours(whole: 2), at: Money(dollars: 250), describedAs: type.name)
            : LineItem.flat(Money(dollars: 40), describedAs: type.name)
        line.serviceType = type
        return line
    }

    private func draft(_ lines: [Charged]) -> Invoice {
        let invoice = Invoice.draft(for: nil, kind: .fromScratchBeforeItHasALine, workDay: Self.today,
                                    at: Money(dollars: 250), createdOn: Self.today)
        context.insert(invoice)
        for charged in lines { invoice.add(line(charged)) }
        return invoice
    }

    @Test("what an invoice made by hand is for is worked out from its lines", arguments: [
        ([], .notRecorded),
        ([.photography], .photography),
        ([.photography, .print], .photography),
        ([.print], .printSale),
        ([.print, .rush], .printSale),
        ([.print, .license], .printSale),
        ([.license], .licensing),
        ([.license, .travel], .licensing),
        ([.rush], .photography),
        ([.preview, .rush], .photography),
        ([.rush, .travel], .other),
        ([.travel], .other),
        ([.untyped], .other),
    ] as [([Charged], InvoiceKind)])
    func theKindIsWorkedOut(lines: [Charged], kind: InvoiceKind) {
        let invoice = draft(lines)

        #expect(invoice.kindCharged == kind)
        #expect(invoice.charges.kind == kind)
    }

    @Test("a booked shoot is photography whatever else is charged")
    func aBookedShootIsPhotography() {
        let invoice = draft([.print])
        invoice.add(Shoot(name: "Autumn Evensong", when: .dayOnly(Self.today), venue: "St Anne's"))

        #expect(invoice.kindCharged == .photography)
    }

    @Test("it stays right as a line is added, changed to another type and removed, and a kind stored on a draft is not read")
    func itStaysRightAsTheLinesChange() throws {
        let invoice = draft([.print])
        invoice.kind = .licensing
        #expect(invoice.kindCharged == .printSale)

        invoice.add(line(.photography))
        #expect(invoice.kindCharged == .photography)

        let photography = try #require(invoice.lineItems.first { $0.summary == Charged.photography.rawValue })
        invoice.lineItems.removeAll { $0.id == photography.id }
        #expect(invoice.kindCharged == .printSale)

        let license = line(.license).serviceType
        invoice.lineItems.first?.serviceType = license
        #expect(invoice.kindCharged == .licensing)
    }

    @Test("sending it stores what it was for, and a type changed afterwards does not move it")
    func sendingFreezesIt() {
        let invoice = draft([.print])
        invoice.number = 1_042
        invoice.recordSendState(.sent(route: .billedInQuickBooks, at: Self.noon))
        #expect(invoice.kind == .printSale)

        invoice.lineItems.first?.serviceType?.role = .licensing

        #expect(invoice.kindCharged == .printSale)
        #expect(invoice.charges.kind == .printSale)
    }
}

@MainActor
struct TheLineANewInvoiceOpensWithTests {

    private static let noon = Date(timeIntervalSince1970: 1_794_531_600)
    private static let today = BusinessDate.stamping(noon)

    private let context: ModelContext
    private let types: [ServiceType]

    init() throws {
        context = ModelContext(try OvationSchema.container(inMemory: true))
        types = ServiceType.startingList()
        for type in types { context.insert(type) }
    }

    private func draft(dated: Bool = true) -> Invoice {
        let client = Client(name: "Cedar Hill Youth Orchestra", taxStatus: .notExempt)
        context.insert(client)
        let invoice = Invoice.draft(for: client, kind: .fromScratchBeforeItHasALine, workDay: dated ? Self.today : nil,
                                    at: Money(dollars: 250), createdOn: Self.today)
        context.insert(invoice)
        return invoice
    }

    private func screen(_ invoice: Invoice, types: [ServiceType]? = nil,
                        launch: LaunchCutoff = .beforeAnyFixture) -> InvoiceScreenPresenter {
        InvoiceScreenPresenter(invoice: invoice, footer: .fixed, launch: launch, today: Self.today,
                               serviceTypes: types ?? self.types, documentsRoot: nil)
    }

    @Test("a new invoice made by hand opens with a Photography line at the rate and no hours")
    func itOpensWithPhotography() throws {
        let line = try #require(screen(draft()).lineItOpensWith)

        #expect(line.chosen?.name == "Photography")
        #expect(line.rate == "$250.00")
        #expect(line.hours == "")
        #expect(!line.listIsOpen)
    }

    @Test("no line is opened on a draft that already charges something, a booked one, a sent one, or with no Photography to charge")
    func whereItDoesNot() {
        let charging = draft()
        charging.add(LineItem.flat(Money(dollars: 40), describedAs: "Travel"))
        #expect(screen(charging).lineItOpensWith == nil)

        let booked = draft()
        booked.add(Shoot(name: "Autumn Evensong", when: .dayOnly(Self.today), venue: "St Anne's"))
        #expect(screen(booked).lineItOpensWith == nil)

        let sent = draft()
        sent.number = 1_042
        sent.recordSendState(.sent(route: .billedInQuickBooks, at: Self.noon))
        #expect(screen(sent).lineItOpensWith == nil)

        #expect(screen(draft(), types: types.filter { !$0.role.isByTheHour }).lineItOpensWith == nil)
        types.first?.retiredOn = Self.today
        #expect(screen(draft()).lineItOpensWith == nil)
    }

    @Test("the totals appear once a line is written, and until then only where the invoice holds something else to say")
    func theTotalsAppearWithALine() {
        #expect(screen(draft()).money.isEmpty)
        let discounted = draft()
        discounted.discount = InvoiceEditCommand.whatItAdds
        #expect(!screen(discounted).money.isEmpty)
        let charging = draft()
        charging.add(LineItem.hourly(hours: Hours(whole: 2), at: Money(dollars: 250), describedAs: "Photography"))
        #expect(screen(charging).money.map(\.value) == ["500.00", "44.38", "544.38"])
        let booked = draft()
        booked.add(Shoot(name: "Autumn Evensong", when: .dayOnly(Self.today), venue: "St Anne's"))
        #expect(!screen(booked).money.isEmpty)
    }

    @Test("the foot waits on the date of the work, then on the hours, and says each in its own few words")
    func theFootSaysWhatIsLeft() throws {
        let undated = screen(draft(dated: false))
        let dated = screen(draft())
        let line = try #require(dated.lineItOpensWith)

        #expect(undated.refused(while: line).atTheFoot == "Waiting on the date of the work.")
        #expect(dated.refused(while: line).atTheFoot == "Waiting on the hours.")
        #expect(dated.refused(while: line).refusal == "Waiting on the hours.")
        #expect(dated.refused(while: nil).atTheFoot == ReviewGate.sentence(for: .nothingIsBeingCharged))
    }

    @Test("hours left empty hold nothing back once something else is charged")
    func anUnfinishedLineHoldsNothingElseBack() throws {
        let line = try #require(screen(draft()).lineItOpensWith)
        let charging = draft()
        charging.add(LineItem.flat(Money(dollars: 40), describedAs: "Travel"))

        #expect(screen(charging).refused(while: line).refusal == nil)
        #expect(screen(charging).refused(while: line).atTheFoot == nil)
    }

    @Test("a booked shoot with no date is waited on in as few words")
    func theShootsDate() {
        #expect(ReviewGate.sentence(forCannotBeDrawn: .noInvoiceDate) == "Waiting on the shoot's date.")
    }
}
