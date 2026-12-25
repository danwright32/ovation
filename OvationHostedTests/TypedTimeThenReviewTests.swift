import AppKit
import SwiftData
import SwiftUI
import Testing
import ViewInspector
@testable import Ovation

@MainActor
@Suite(.timeLimit(.minutes(1)), .leavesNoWindow)
struct TypedTimeThenReviewTests {

    private nonisolated static let noon = Date(timeIntervalSince1970: 1_791_302_400)
    private static let today = BusinessDate.stamping(noon)
    private static let size = CGSize(width: 1180, height: 820)

    @MainActor
    final class Times {
        var held: WritersReachTheScreenTests.HeldAnswers? = .init()
        private(set) var asked = 0
        var asAReviewOpens: (@MainActor () -> Void)?

        func answered(_ write: () async -> String?) async -> String? {
            asked += 1
            if let held, let refused = await held.hold() { return refused }
            return await write()
        }
    }

    @MainActor
    struct World {
        let container: ModelContainer
        let invoice: Invoice
        let times = Times()
        let edits = InvoiceEditCommand()
        let shell: ShellView
        let window: NSWindow
        var id: PersistentIdentifier { invoice.persistentModelID }

        init(sent: Bool, ended: Bool = true, discount: Discount? = nil) async throws {
            let container = try OvationSchema.container(inMemory: true)
            let context = ModelContext(container)
            let client = Client(name: "Cedar Hill Youth Orchestra", taxStatus: .notExempt)
            client.setEmail("office@cedarhillyo.example")
            context.insert(client)
            let invoice = Invoice(client: client, kind: .photography, invoiceDate: today,
                                  hourlyRate: Money(dollars: 250), taxRate: .newYorkCity, createdOn: nil)
            invoice.dueDate = .stamping(noon.addingTimeInterval(14 * 86_400))
            context.insert(invoice)
            let shoot = Shoot(name: "Autumn Evensong", when: .dayOnly(today), venue: "St Anne's")
            shoot.shotFrom = ClockTime("19:00")
            shoot.shotUntil = ended ? ClockTime("20:00") : nil
            invoice.add(shoot)
            let line = LineItem.hourly(hours: Hours(whole: 1), at: Money(dollars: 250),
                                       describedAs: "Photography", for: shoot)
            if !ended { line.hours = nil }
            invoice.add(line)
            invoice.discount = discount
            context.insert(ServiceType(name: "Rush turnaround", role: .ordinary,
                                       defaultUnitAmount: Money(dollars: 150)))
            if sent {
                invoice.number = 1_042
                invoice.recordSendState(.sent(route: .ovationSentIt, at: noon))
            }
            try context.save()
            self.container = container
            self.invoice = invoice

            let store = ProblemsStore(journal: InMemoryProblemsJournal())
            let blocking = Client(name: "Client 0", taxStatus: .neverRecorded)
            blocking.setEmail("c0@example.example")
            let times = times
            let root = RootView(
                presenter: LaunchPresenter(store: store), store: store, now: { noon },
                roster: RosterPresenter(clients: [blocking], write: { _, _ in }),
                shell: ShellPresenter(selected: .invoices, rosterHasWork: { true }),
                invoices: InvoiceListPresenter(invoices: [invoice], heldMoney: [:], today: today,
                                               sendsUnderWay: [], foundNotRecorded: []),
                openInvoice: { id in
                    let reader = ModelContext(container)
                    guard let invoice = try? reader.fetch(FetchDescriptor<Invoice>())
                        .first(where: { $0.persistentModelID == id }) else { return nil }
                    return InvoiceScreenPresenter(invoice: invoice, footer: .fixed, launch: .beforeAnyFixture,
                                                  today: today,
                                                  serviceTypes: (try? reader.fetch(FetchDescriptor<ServiceType>())) ?? [],
                                                  documentsRoot: nil)
                },
                writeTime: { shoot, edge, time in
                    await times.answered {
                        let writer = ShootTimesWriter(modelContainer: container)
                        do {
                            switch edge {
                            case .start: try await writer.setStart(time, on: shoot, on: today)
                            case .end: try await writer.setEnd(time, on: shoot, on: today)
                            }
                            return nil
                        } catch {
                            return "\(error)"
                        }
                    }
                },
                writeLine: { invoice, type, amount in
                    await times.answered {
                        do {
                            try await InvoiceLineWriter(modelContainer: container)
                                .addLine(ofType: type, amount: amount, to: invoice, on: today,
                                         foundNotRecorded: { _, _ in nil })
                            return nil
                        } catch {
                            return "\(error)"
                        }
                    }
                },
                writeDiscount: { invoice, discount in
                    await times.answered {
                        do {
                            try await InvoiceDiscountWriter(modelContainer: container)
                                .setDiscount(discount, on: invoice, on: today, foundNotRecorded: { _, _ in nil })
                            return nil
                        } catch {
                            return "\(error)"
                        }
                    }
                },
                writePayment: { _, _ in await times.answered { nil } },
                writeCleared: { _ in nil },
                writeDeletion: { _, _ in await times.answered { nil } },
                writeCorrection: { invoice, change in
                    switch change {
                    case .endTime, .addLine:
                        return await times.answered {
                            await CorrectInvoice.run(change, on: invoice, container: container, now: noon)
                        }
                    default:
                        return await CorrectInvoice.run(change, on: invoice, container: container, now: noon)
                    }
                },
                edits: edits,
                reviewer: InvoiceReviewer(container: container, footer: { .fixed }, launch: { .beforeAnyFixture },
                                          foundNotRecorded: { _, _ in nil }, sentMatch: .allPassed, settingsFile: nil,
                                          makeSender: { _, _ in .failure(SenderUnavailable(sentence: "no")) },
                                          loadSignature: HostedSignatures.loads,
                                          documentsRoot: nil, clock: { noon },
                                          whyItCannotGo: { invoice, context, day, found in
                                              times.asAReviewOpens?()
                                              return try await invoice.whyItCannotGo(in: context, readOn: day,
                                                                                     foundNotRecorded: found)
                                          }))
            shell = try root.inspect().find(ShellView.self).actualView()
            window = RealClick.host(shell, size: size)
            try await open(offering: sent ? 0 : ended ? 2 : 1)
        }

        private func open(offering count: Int) async throws {
            let id = id
            try await shell.inspection.inspect { view in
                let list = try view.find(InvoiceListView.self).actualView()
                let press = try #require(list.open, "the list was given no way to open a row")
                press(id)
            }
            #expect(try await fields(come: count))
        }

        func startCorrecting() async throws {
            let press = try #require(edits.editAndResend, "nothing runs Edit and resend")
            press(id)
            #expect(try await fields(come: 2), "the correction's times are not fields")
        }

        private func fields(come count: Int) async throws -> Bool {
            try await RealKey.eventually {
                let screen = Seen<InvoiceScreenView>()
                try await shell.inspection.inspect { view in
                    screen.value = try? view.find(InvoiceScreenView.self).actualView()
                }
                return screen.value != nil && TimeDigitsFieldTests.keyViews(in: window).count == count
            }
        }

        func giveTheEnd() async throws {
            let start = try #require(TimeDigitsFieldTests.keyViews(in: window).first)
            let frame = start.convert(start.bounds, to: nil)
            try RealClick.click(at: NSPoint(x: frame.maxX + 45, y: frame.midY), in: window)
            #expect(try await fields(come: 2), "Not given, clicked, offered no end time to type")
        }

        func typeAStart(of time: String) throws {
            try type(time, into: TimeDigitsFieldTests.keyViews(in: window).first)
        }

        func typeAnEnd(of time: String) throws {
            try type(time, into: TimeDigitsFieldTests.keyViews(in: window).last)
        }

        private func type(_ time: String, into field: NSView?) throws {
            let field = try #require(field)
            let frame = field.convert(field.bounds, to: nil)
            try RealClick.click(at: NSPoint(x: frame.minX + 14, y: frame.midY), in: window)
            #expect(window.firstResponder === field, "a click on the time's hour left the keyboard elsewhere")
            TimeDigitsFieldTests.type(time, in: window)
        }

        func clickTheFootsLastWord() throws {
            try RealClick.click(at: NSPoint(x: size.width - InvoiceScreenView.Column.sideMargin - 16, y: 26), in: window)
        }

        func reviewFromTheList() async throws {
            let id = id
            try await shell.inspection.inspect { view in
                let press = try #require(try view.find(InvoiceListView.self).actualView().review)
                press(id)
            }
        }

        func review() async throws -> InvoiceReview? {
            let seen = Seen<InvoiceReview>()
            try await shell.inspection.inspect { view in
                seen.value = try? view.find(ReviewSheet.self).actualView().review
            }
            return seen.value
        }

        func reviewOpens() async throws -> InvoiceReview? {
            var found: InvoiceReview?
            _ = try await RealKey.eventually {
                found = try await review()
                return found != nil
            }
            return found
        }

        func screen() async throws -> InvoiceScreenView? {
            let seen = Seen<InvoiceScreenView>()
            try await shell.inspection.inspect { view in
                seen.value = try? view.find(InvoiceScreenView.self).actualView()
            }
            return seen.value
        }
    }

    final class Seen<Value> { var value: Value? }

    static func opensLate(_ world: World, _ press: () async throws -> Void) async throws -> InvoiceReview {
        try await press()
        let held = try #require(world.times.held)
        #expect(try await RealKey.eventually {
            if world.times.asked > 0 { return true }
            return try await world.review() != nil
        },
                "the press saved nothing and opened nothing. \(RealClick.said)")
        if let early = try await world.review() {
            Issue.record("the review opened on \(try total(of: early)) before what was typed was saved")
            return early
        }
        try #require(world.times.asked > 0)
        await held.arrived()
        var opened = false
        for _ in 0..<30 where !opened {
            opened = try await world.review() != nil
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        #expect(!opened, "the review opened while what was typed was still being saved")
        held.answer()
        let review = try await world.reviewOpens()
        let refusal = try await world.screen()?.presenter.refusal ?? "none"
        return try #require(review, "no review opened once what was typed was saved; refused: \(refusal). \(RealClick.said)")
    }

    static func total(of review: InvoiceReview) throws -> Money {
        try review.presenter.rendered().figures.total
    }

    private static let twoHoursAndTax = Money(cents: 54_438)
    private static let oneHourAndTax = Money(cents: 27_219)

    @Test("Review clicked straight after typing a time waits for that time to be saved, and opens on it")
    func reviewOpensOnTheTimeJustTyped() async throws {
        let world = try await World(sent: false)
        try world.typeAnEnd(of: "9:00pm")

        let review = try await Self.opensLate(world) { try world.clickTheFootsLastWord() }

        #expect(try Self.total(of: review) == Self.twoHoursAndTax)
    }

    @Test("one click on a greyed Review, straight after typing the end time it waits on, opens the review on that time")
    func aGreyedReviewOpensOnTheTimeItWaitedFor() async throws {
        let world = try await World(sent: false, ended: false)
        try #require(try await world.screen()?.presenter.mayReview == false)
        try await world.giveTheEnd()
        try world.typeAnEnd(of: "9:00pm")

        let review = try await Self.opensLate(world) { try world.clickTheFootsLastWord() }

        #expect(try Self.total(of: review) == Self.twoHoursAndTax)
    }

    @Test("a greyed Review opens nothing with no time typed, or where the time typed is not the one it waits on")
    func aGreyedReviewStillWaits() async throws {
        let world = try await World(sent: false, ended: false)
        world.times.held = nil
        try world.clickTheFootsLastWord()
        try world.typeAStart(of: "5:00pm")
        try world.clickTheFootsLastWord()

        #expect(try await RealKey.eventually { try await world.screen()?.presenter.shoots.first?.start == ClockTime("17:00") })
        for _ in 0..<30 { try await Task.sleep(nanoseconds: 10_000_000) }

        #expect(try await world.review() == nil, "a review opened on a draft with no end time")
        #expect(try await world.screen()?.presenter.mayReview == false)
    }

    @Test("a correction's Review clicked straight after typing a time waits for that time, and opens on it")
    func aCorrectionsReviewOpensOnTheTimeJustTyped() async throws {
        let world = try await World(sent: true)
        try await world.startCorrecting()
        try world.typeAnEnd(of: "9:00pm")

        let review = try await Self.opensLate(world) { try world.clickTheFootsLastWord() }

        #expect(try Self.total(of: review) == Self.twoHoursAndTax)
    }

    @Test("Review pressed without a click, as a screen reader presses it, takes the time still in the field with it")
    func aPressWithNoClickTakesTheTime() async throws {
        let world = try await World(sent: false)
        try world.typeAnEnd(of: "9:00pm")

        let review = try await Self.opensLate(world) {
            let press = try await world.screen()?.review
            #expect(press != nil, "the screen was given no Review")
            press?()
        }

        #expect(try Self.total(of: review) == Self.twoHoursAndTax)
    }

    @Test("Remind and Send a copy wait for a time still being saved as Review does", arguments: [InvoiceMailKind.reminder, .copy])
    func theOtherWordsWait(_ kind: InvoiceMailKind) async throws {
        let world = try await World(sent: true)
        try await world.startCorrecting()
        try world.typeAnEnd(of: "9:00pm")

        let review = try await Self.opensLate(world) {
            let press = try await world.screen()?.resend
            #expect(press != nil, "the screen was given no Remind")
            press?(kind)
        }

        #expect(review.kind == kind)
        #expect(try Self.total(of: review) == Self.oneHourAndTax, "what the client holds was changed by the correction")
    }

    @Test("a time refused while Review waits on it opens no review, and the head says why")
    func aRefusedTimeOpensNoReview() async throws {
        let world = try await World(sent: false)
        try world.typeAnEnd(of: "9:00pm")
        try world.clickTheFootsLastWord()
        let held = try #require(world.times.held)
        await held.arrived()

        held.answer("That time was not saved.")

        #expect(try await RealKey.eventually { try await world.screen()?.refused == "That time was not saved." })
        #expect(try await world.review() == nil, "a review opened on the time before the one refused")

        world.times.held = nil
        try world.clickTheFootsLastWord()
        let review = try #require(try await world.reviewOpens(), "Review was still held back by a time refused earlier. \(RealClick.said)")
        #expect(try Self.total(of: review) == Self.oneHourAndTax)
    }

    @Test("a refused time followed by one that saves still opens no review, and the head says the refusal")
    func anEarlierRefusalIsNotForgotten() async throws {
        let world = try await World(sent: false)
        try world.typeAStart(of: "5:00pm")
        try world.typeAnEnd(of: "9:00pm")
        try world.clickTheFootsLastWord()
        let held = try #require(world.times.held)

        await held.arrived()
        held.answer("That start was not saved.")
        await held.arrived()
        held.answer()

        #expect(try await RealKey.eventually { try await world.screen()?.presenter.shoots.first?.end == ClockTime("21:00") })
        #expect(try await RealKey.eventually { try await world.screen()?.refused == "That start was not saved." },
                "Review opened nothing and said nothing")
        #expect(try await world.review() == nil, "a review opened on a start time that was refused")
    }
}
