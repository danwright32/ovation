import SwiftData
import SwiftUI
import Testing
import ViewInspector
@testable import Ovation

/// ovation#1055, PRD 38d and 38e. A client's past addresses on its page, listed at
/// rest under Invoices go to as Used before, and Remove asking first in its line
/// (docs/design/settled/client-past-addresses.html). What the words say is
/// `ClientsPresenterTests`; this is what is drawn and pressed.
@MainActor
@Suite(.timeLimit(.minutes(1)), .leavesNoWindow)
struct ClientPastAddressesViewTests {

    private static let noon = Date(timeIntervalSince1970: 1_794_531_600)
    private static let dans = "dan@danwrightphoto.example"
    private static let treasurer = "treasurer@draytonarts.example"

    /// Drayton, whose first invoice went to Dan's own address by mistake, the next
    /// two to its treasurer, and whose invoices now go to its office.
    private static func drayton() throws -> (ClientsPresenter, UUID) {
        let context = ModelContext(try OvationSchema.container(inMemory: true))
        let client = Client(name: "Drayton Wind Ensemble", taxStatus: .exempt)
        client.setEmail(dans)
        client.setEmail(treasurer)
        client.setEmail("office@draytonarts.example")
        context.insert(client)
        for (number, to) in [(Int64(1_101), dans), (1_102, treasurer), (1_103, treasurer)] {
            let invoice = Invoice(client: client, kind: .photography, invoiceDate: .stamping(noon),
                                  hourlyRate: Money(dollars: 250), taxRate: .newYorkCity, createdOn: nil)
            context.insert(invoice)
            invoice.number = number
            let message = SentMessage(kind: .invoice, recipients: [to], sentAt: noon, subject: "Invoice",
                                      gmailThreadID: nil, messageID: nil, gmailMessageID: nil, document: nil, figures: nil)
            context.insert(message)
            message.invoice = invoice
            invoice.recordSendState(.sent(route: .ovationSentIt, at: noon))
        }
        try context.save()
        return (ClientsPresenter(clients: try context.fetch(FetchDescriptor<Client>()), sendingAddress: dans),
                client.id)
    }

    private static func text(in view: some View) throws -> [String] {
        try view.inspect().findAll(ViewType.Text.self).compactMap { try? $0.string() }
    }

    private static func buttons(in view: some View) throws -> [String] {
        try view.inspect().findAll(ViewType.Button.self).compactMap { try? $0.accessibilityLabel().string() }
    }

    @Test("each address used before is listed right after Invoices go to, with its invoices, Your own address on Dan's, and a Remove")
    func usedBeforeIsListedAtRest() throws {
        let (presenter, id) = try Self.drayton()
        let view = ClientsView(presenter: presenter, selected: .constant(id), removePastAddress: { _, _ in nil })

        let drawn = try Self.text(in: view)
        let goesTo = try #require(drawn.firstIndex(of: "office@draytonarts.example"))
        #expect(drawn[goesTo + 1] == "Used before", "Used before is not the fact after Invoices go to: \(drawn)")
        #expect(Array(drawn[(goesTo + 2)...].prefix(6))
                == [Self.dans, "Your own address, 1 invoice", "Remove", Self.treasurer, "2 invoices", "Remove"])
        #expect(drawn.filter { $0.contains("Your own address") }.count == 1)
        let named = try Self.buttons(in: view)
        #expect(named.contains("Remove \(Self.dans)"))
        #expect(named.contains("Remove \(Self.treasurer)"))
    }

    /// Where each part of the lines at rest was drawn, with the fact hosted `width`
    /// wide: 140 of it is the label and its gap, the rest the value column.
    private static func placed(_ lines: [ClientsPresenter.PastAddress],
                               width: CGFloat) -> [PastAddressPart: CGRect] {
        let placed = WholeRowTests.Box<[PastAddressPart: CGRect]>([:])
        _ = RealClick.host(ClientUsedBefore(lines: lines, pressRemove: { _ in }, placed: { placed.value[$0] = $1 }),
                           size: CGSize(width: width, height: 120))
        return placed.value
    }

    /// The system face draws the found line wider than the settled design's 428
    /// point value column holds (443 points), so something on it must give way.
    @Test("a line too long for its column shortens the address and keeps its count line and Remove whole",
          arguments: [428, 300] as [CGFloat])
    func theAddressGivesWay(column: CGFloat) throws {
        let world = try ClientPastAddressesWorld(try ClientPastAddressesDesignScoreTests.fixture())
        let found = try #require(world.lines.first { $0.found }, "the fixture has no address found from a send")
        let whole = Self.placed(world.lines, width: 2000)
        let drawn = Self.placed(world.lines, width: 140 + column)

        let address = try #require(whole[.address(found.address)])
        let said = try #require(whole[.said(found.address)])
        let remove = try #require(whole[.remove(found.address)])
        #expect(address.width + said.width + remove.width + 24 > column,
                "the line fits in \(column), so nothing here had to give way")
        let shortened = try #require(drawn[.address(found.address)])
        let saidDrawn = try #require(drawn[.said(found.address)])
        let removeDrawn = try #require(drawn[.remove(found.address)])
        #expect(saidDrawn.width >= said.width - 0.5,
                "\"\(found.said)\" was cut to \(saidDrawn.width) of \(said.width)")
        #expect(removeDrawn.width >= remove.width - 0.5, "Remove was cut to \(removeDrawn.width) of \(remove.width)")
        #expect(shortened.width < address.width, "the address was drawn whole, so it gave no way")
        #expect(removeDrawn.maxX <= 140 + column + 0.5, "Remove ran past the column, to \(removeDrawn.maxX)")
    }

    @Test("a client that never moved draws no Used before")
    func nothingUsedBeforeDrawsNothing() throws {
        let context = ModelContext(try OvationSchema.container(inMemory: true))
        let client = Client(name: "Calder Street Theatre", taxStatus: .exempt)
        client.setEmail("box@calder.example")
        context.insert(client)
        let view = ClientsView(presenter: ClientsPresenter(clients: [client]), selected: .constant(client.id),
                               removePastAddress: { _, _ in nil })

        #expect(!(try Self.text(in: view)).contains("Used before"))
    }

    @Test("Remove pressed asks in that address's line, with Remove and Keep, and the address is still listed")
    func removeAsksInItsLine() throws {
        let (presenter, id) = try Self.drayton()
        var state = ClientPageInteraction()
        state.pressRemove(Self.dans)
        let view = ClientsView(presenter: presenter, selected: .constant(id),
                               removePastAddress: { _, _ in nil }, interaction: state)

        let drawn = try Self.text(in: view)
        let at = try #require(drawn.firstIndex(of: Self.dans))
        #expect(Array(drawn[at...].prefix(4))
                == [Self.dans, "Remove it? Its 1 invoice will count as a test send.", "Remove", "Keep"])
        #expect(!drawn.contains("Your own address, 1 invoice"))
        #expect(drawn.contains("2 invoices"), "the other address's line still stands")
    }

    @Test("with nothing that can write, Remove is drawn and cannot be pressed")
    func withoutAWriterRemoveIsQuiet() throws {
        let (presenter, id) = try Self.drayton()
        let view = ClientsView(presenter: presenter, selected: .constant(id))

        #expect((try Self.text(in: view)).contains("Remove"))
        #expect(!(try Self.buttons(in: view)).contains("Remove \(Self.dans)"))
    }

    /// Hosted, because only a view on screen runs what a press does to its own state.
    @Test("Keep removes nothing; the second Remove hands the write that address once, says Saving, and says a refusal")
    func pressingThrough() async throws {
        @MainActor final class Seen { var writes: [String] = []; var said: [String] = [] }
        let seen = Seen()
        let (presenter, id) = try Self.drayton()
        let view = ClientsView(presenter: presenter, selected: .constant(id),
                               removePastAddress: { _, address in
                                   seen.writes.append(address)
                                   return "That address is no longer one this client used before, so nothing was removed."
                               },
                               announce: { seen.said.append($0) })
        ViewHosting.host(view: view)
        defer { ViewHosting.expel() }

        try await view.inspection.inspect { shown in
            try shown.find(ViewType.Button.self) {
                (try? $0.accessibilityLabel().string()) == "Remove \(Self.dans)"
            }.tap()
        }
        for _ in 0..<200 where seen.said.isEmpty { try await Task.sleep(nanoseconds: 10_000_000) }
        #expect(seen.said.first == "Remove it? Its 1 invoice will count as a test send.")
        try await view.inspection.inspect { shown in
            try shown.find(button: "Keep").tap()
        }
        try await view.inspection.inspect { shown in
            #expect(throws: (any Error).self) { try shown.find(button: "Keep") }
        }
        #expect(seen.writes.isEmpty, "Keep removed something")

        try await view.inspection.inspect { shown in
            try shown.find(ViewType.Button.self) {
                (try? $0.accessibilityLabel().string()) == "Remove \(Self.dans)"
            }.tap()
        }
        try await view.inspection.inspect { shown in
            try shown.find(ViewType.Button.self) {
                (try? $0.accessibilityLabel().string()) == "Remove \(Self.dans)"
            }.tap()
        }
        for _ in 0..<200 where seen.said.count < 4 { try await Task.sleep(nanoseconds: 10_000_000) }
        #expect(seen.writes == [Self.dans])
        #expect(seen.said.contains("Saving"))
        #expect(seen.said.last == "That address is no longer one this client used before, so nothing was removed.")
    }
}
