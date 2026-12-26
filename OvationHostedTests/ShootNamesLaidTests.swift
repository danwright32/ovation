import AppKit
import SwiftData
import SwiftUI
import Testing
import ViewInspector
@testable import Ovation

@MainActor
@Suite(.timeLimit(.minutes(1)), .leavesNoWindow)
struct ShootNamesLaidTests {

    static let longName = "The Cedar Hill Youth Orchestra's Forty Second Annual Autumn Evensong and "
        + "Commemoration of the Founders, with the Combined Choirs of St Anne's and St Bartholomew's"
    static let smallestInvoice: CGFloat = 652
    private static let wideEnoughForOneLine: CGFloat = 2_600
    private static let noon = Date(timeIntervalSince1970: 1_794_531_600)
    private static let today = BusinessDate.stamping(noon)

    static func twoShoots(sent: Bool = false) throws -> InvoiceScreenPresenter {
        let context = ModelContext(try OvationSchema.container(inMemory: true))
        let client = Client(name: "Cedar Hill Youth Orchestra", taxStatus: .notExempt)
        client.setEmail("booker@example.com")
        context.insert(client)
        let invoice = Invoice(client: client, kind: .photography, invoiceDate: today,
                              hourlyRate: Money(dollars: 250), taxRate: .newYorkCity, createdOn: nil)
        invoice.dueDate = .stamping(noon.addingTimeInterval(14 * 86_400))
        context.insert(invoice)
        for (index, name) in [longName, "Autumn Evensong"].enumerated() {
            let day = BusinessDate.stamping(noon.addingTimeInterval(Double(index) * 86_400))
            let shoot = Shoot(name: name, when: .dayOnly(day), venue: "St Anne's")
            shoot.shotFrom = ClockTime("19:00")
            shoot.shotUntil = ClockTime("20:00")
            invoice.add(shoot)
            invoice.add(LineItem.hourly(hours: Hours(whole: 1), at: Money(dollars: 250),
                                        describedAs: "Photography", for: shoot))
        }
        if sent {
            invoice.number = 1_042
            invoice.recordSendState(.sent(route: .ovationSentIt, at: noon))
        }
        return InvoiceScreenPresenter(invoice: invoice, footer: .fixed, launch: .beforeAnyFixture, today: today,
                                      serviceTypes: [], documentsRoot: nil)
    }

    private static func laid(_ presenter: InvoiceScreenPresenter, width: CGFloat) async throws -> InvoiceScreenView.NamesLaid {
        final class Seen { var laid = InvoiceScreenView.NamesLaid() }
        let seen = Seen()
        let window = RealClick.host(InvoiceScreenView(presenter: presenter, close: {}, setTime: { _, _, _ in })
            .onPreferenceChange(InvoiceScreenView.NamesLaidKey.self) { laid in
                MainActor.assumeIsolated { seen.laid = laid }
            }, size: CGSize(width: width, height: 640))
        _ = await RealKey.eventually { seen.laid.lines.count == 2 && seen.laid.head != nil }
        withExtendedLifetime(window) {}
        return seen.laid
    }

    @Test("at the smallest window the line table shows a long shoot name whole, on as many lines as it needs, while the head keeps it to one line",
          arguments: [false, true])
    func aLongNameIsShownWhole(sent: Bool) async throws {
        let presenter = try Self.twoShoots(sent: sent)
        let wide = try await Self.laid(presenter, width: Self.wideEnoughForOneLine)
        let small = try await Self.laid(presenter, width: Self.smallestInvoice)
        try #require(wide.lines.count == 2 && small.lines.count == 2)
        let whole = try #require(wide.lines.max { $0.width < $1.width })
        let wrapped = try #require(small.lines.max { $0.height < $1.height })

        let linesNeeded = (whole.width / wrapped.width).rounded(.up)
        #expect(linesNeeded >= 2, "the name fits on one line, so this case proves nothing")
        #expect(wrapped.height >= whole.height * linesNeeded - 1,
                "the name needs \(linesNeeded) lines at \(wrapped.width) wide and is drawn \(wrapped.height) tall, where one line is \(whole.height)")

        let head = try #require(small.head)
        let oneLine = try #require(wide.head)
        #expect(head.height == oneLine.height, "the head's summary took a second line")
        #expect(head.maxX <= Self.smallestInvoice, "the head's summary runs past the screen")
    }

    @Test("with two shoots, each one's name over its times is in the ink the design writes it in")
    func theNamesAreInInk() throws {
        let presenter = try Self.twoShoots()
        let screen = InvoiceScreenView(presenter: presenter, close: {}, setTime: { _, _, _ in })
        let names = try screen.inspect().findAll(ViewType.Text.self)
            .filter { (try? $0.string()) == "Autumn Evensong" }
            .map { try $0.foregroundStyleShapeStyle(Color.self) }

        #expect(names.count == 2, "the name is written \(names.count) times, not over its times and in the table")
        #expect(names.allSatisfy { $0 == OvationPalette.ink }, "the names are drawn in \(names)")
    }
}
