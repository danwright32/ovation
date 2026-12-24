import AppKit
import SwiftData
import SwiftUI
import Testing
@testable import Ovation

@MainActor
@Suite(.timeLimit(.minutes(1)), .leavesNoWindow)
struct DepositShotTests {

    private static var outputDirectory: URL? {
        let environment = ProcessInfo.processInfo.environment
        let named = environment["OVATION_SHOT_DIR"] ?? environment["TEST_RUNNER_OVATION_SHOT_DIR"] ?? ""
        return named.isEmpty ? nil : URL(fileURLWithPath: named)
    }

    private static func draft(paid: Money) throws -> Invoice {
        let context = ModelContext(try OvationSchema.container(inMemory: true))
        let client = Client(name: "Gallowmere Brass Band", taxStatus: .notExempt)
        client.setEmail("band@gallowmere.example")
        context.insert(client)
        let day = ClientPageMoneyTests.today
        let invoice = Invoice.draft(for: client, kind: .photography, workDay: day, at: Money(dollars: 250),
                                    createdOn: day)
        context.insert(invoice)
        let shoot = Shoot(name: "Autumn brass weekend", when: .dayOnly(day), venue: "Mill Hall")
        shoot.shotFrom = ClockTime("17:00")
        shoot.shotUntil = ClockTime("21:00")
        invoice.add(shoot)
        let line = LineItem.hourly(hours: Hours(whole: 4), at: Money(dollars: 250),
                                   describedAs: "Photography", for: shoot)
        invoice.add(line)
        let payment = Payment(client: client, amount: paid, method: .zelle, receivedOn: day)
        context.insert(payment)
        context.insert(PaymentAllocation(payment: payment, invoice: invoice, amount: paid, allocatedOn: day,
                                         source: .recordedWithThePayment))
        try context.save()
        return invoice
    }

    private static func draftHolding(_ amount: Money) throws -> Invoice {
        let invoice = try draft(paid: amount)
        for allocation in invoice.allocations { invoice.modelContext?.delete(allocation) }
        invoice.allocations = []
        invoice.shoots.first?.shotFrom = nil
        invoice.shoots.first?.shotUntil = nil
        invoice.lineItems.first?.hours = nil
        try invoice.modelContext?.save()
        return invoice
    }

    private static func screen(_ invoice: Invoice, sheetOpen: Bool = false) -> InvoiceScreenView {
        InvoiceScreenView(
            presenter: InvoiceScreenPresenter(invoice: invoice, footer: .fixed, launch: .beforeAnyFixture,
                                              today: ClientPageMoneyTests.today, documentsRoot: nil),
            close: {}, setDueDate: { _ in },
            payment: .init(isOpen: sheetOpen, open: {}, record: { _ in }, close: {}, markCleared: { _ in }),
            review: {})
    }

    private static func page(_ name: String, in world: ClientPageMoneyTests.World) throws -> ClientsView {
        ClientsView(presenter: try world.presenter(), selected: .constant(world.names[name]),
                    writeTax: { _, _ in nil }, writeTerm: { _, _ in nil }, acknowledgeShared: { _ in nil },
                    open: { _ in }, recordPayment: { _ in }, draftAgain: { _ in nil })
    }

    @Test("the draft holding a deposit and the client's page are pictured at the ordinary window and at 868, and dark draws the same")
    func capture() async throws {
        guard let directory = Self.outputDirectory else {
            print("DEPOSIT SHOTS: no TEST_RUNNER_OVATION_SHOT_DIR, so nothing was captured.")
            return
        }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let world = try ClientPageMoneyTests.world()
        let again = try ClientPageMoneyTests.world()
        let launch = try #require(LaunchDay(dayKey: "2026-09-01"))
        #expect(await DraftAgain.run(on: again.deleted, container: again.container,
                                     launch: .confirmed(launch), now: ClientPageMoneyTests.noon) == nil)
        let part = try Self.draft(paid: Money(dollars: 300))
        let gallowmere = try world.page()
        let deposit = ClientDeposit(for: gallowmere, today: ClientPageMoneyTests.today)
        let views: [(String, AnyView)] = [
            ("deposit-draft-part", AnyView(Self.screen(part))),
            ("deposit-draft-covered", AnyView(Self.screen(try Self.draft(paid: Money(cents: 108_875))))),
            ("deposit-draft-held", AnyView(Self.screen(try Self.draftHolding(Money(dollars: 300))))),
            ("deposit-draft-sheet", AnyView(Self.screen(part, sheetOpen: true))),
            ("deposit-client-deleted-booking", AnyView(try Self.page(gallowmere.name, in: world))),
            ("deposit-client-drafted-again", AnyView(try Self.page(gallowmere.name, in: again))),
            ("deposit-client-holding", AnyView(try Self.page("Kestrel Lane Quartet", in: world))),
            ("deposit-client-sheet", AnyView(try Self.page(gallowmere.name, in: world)
                .modifier(ClientDepositSheet(deposit: .constant(deposit), write: nil) { _, _ in }))),
        ]
        for (name, view) in views {
            for width in [CGFloat(1_064), 868] {
                let size = CGSize(width: width - OvationWindow.railWidth, height: 620)
                let light = directory.appending(path: "\(name)-\(Int(width))-light.png")
                let dark = directory.appending(path: "\(name)-\(Int(width))-dark.png")
                try OffscreenShot.capture(view, size: size, scheme: .light, to: light)
                try OffscreenShot.capture(view, size: size, scheme: .dark, to: dark)
                #expect(try Data(contentsOf: light) == Data(contentsOf: dark), "\(name) takes a color from the system")
            }
        }
        print("DEPOSIT SHOTS: wrote \(views.count * 4) pictures into \(directory.path)")
    }
}
