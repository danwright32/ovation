// ovation#1055. The built side of the past addresses design score, against
// docs/design/settled/client-past-addresses.html:
//
//     bash scripts/design-score.sh client-past-addresses
//
// THE DESIGN'S CHROME IS A CAPTURED PAGE, the Clients screen with Drayton open, and
// a SwiftUI snapshot can only draw a picture's chrome. So
// ClientPastAddresses/chrome-picture.mjs draws each frame of the settled file with
// the round's Used before fact hidden, and writes that picture and the slot it
// measured into ClientPastAddresses/built-<frame>.json, the specs this reads. A
// SPEC A FRAME, because the second frame's asking line is taller and moves the
// facts under it. ClientPastAddresses/settled.json is the round's own spec, kept
// beside them unchanged.
//
// WHAT IS DRAWN IN THE SLOT IS THE SCREEN'S OWN FACT, `ClientUsedBefore`, over a
// client stored with the fixture's past addresses and sends and read back through
// `ClientsPresenter`, so the words in the picture are the ones the app derives.
//
// TEXT DOES NOT MATCH ACROSS ENGINES (ovation#760 measured one line at 96.9%), so
// the picture half of a fact made of words cannot reach 100% however it is built.
import SwiftData
import SwiftUI
import Testing
import ViewInspector
@testable import Ovation

/// The round's committed data, the same file the settled design's builder draws.
struct ClientPastAddressesFixture: Decodable {
    struct Past: Decodable, Equatable {
        /// The address.
        let addr: String
        /// How many invoices went to it, as its line says it.
        let sent: String
        /// Why it looks like a mistake, where it does.
        let why: String?
        /// Whether Ovation found it from a send rather than had it entered.
        let found: Bool?

        /// What its line says after the address: why it looks like a mistake, the
        /// count, then that it was found from a send.
        var said: String {
            (why.map { $0 + ", " } ?? "") + sent + (found == true ? ", found from a send" : "")
        }
    }
    let past: [Past]
}

/// Drayton, whose invoices went to each past address of the fixture as many times
/// as its line says, and now go to its office. A past address the fixture marks
/// found was never entered: Ovation finds it from those sends, as it does once at
/// launch for a client from before version 17.
@MainActor
struct ClientPastAddressesWorld {
    private static let noon = Date(timeIntervalSince1970: 1_794_531_600)

    let container: ModelContainer
    let presenter: ClientsPresenter
    let client: UUID
    let lines: [ClientsPresenter.PastAddress]

    init(_ fixture: ClientPastAddressesFixture) throws {
        container = try OvationSchema.container(inMemory: true)
        let context = ModelContext(container)
        let client = Client(name: ClientHistoryWorld.clientName, taxStatus: .exempt)
        for past in fixture.past where past.found != true { client.setEmail(past.addr) }
        client.setEmail("office@draytonarts.example")
        context.insert(client)
        var number: Int64 = 1_100
        for past in fixture.past {
            guard let count = Int(past.sent.split(separator: " ").first ?? "") else {
                throw DesignScoreCaptureError.unreadable("the fixture's \"\(past.sent)\" is not a count of invoices")
            }
            for _ in 0..<count {
                number += 1
                let invoice = Invoice(client: client, kind: .photography, invoiceDate: .stamping(Self.noon),
                                      hourlyRate: Money(dollars: 250), taxRate: .newYorkCity, createdOn: nil)
                context.insert(invoice)
                invoice.number = number
                let message = SentMessage(kind: .invoice, recipients: [past.addr], copied: [], sentAt: Self.noon,
                                          subject: "Invoice", gmailThreadID: nil, messageID: nil, gmailMessageID: nil,
                                          document: nil, figures: nil)
                context.insert(message)
                message.invoice = invoice
                invoice.recordSendState(.sent(route: .ovationSentIt, at: Self.noon))
            }
        }
        // Dan's sending address is the one the fixture says is his own.
        let sending = fixture.past.first { $0.why == "Your own address" }?.addr
        _ = client.findPastAddressesFromSends(skipping: Set(sending.map { [ClientAddresses.normalized($0)] } ?? []))
        try context.save()
        presenter = ClientsPresenter(clients: try context.fetch(FetchDescriptor<Client>()),
                                     sendingAddress: sending)
        self.client = client.id
        lines = try #require(presenter.pages[client.id], "the client has no page").usedBefore
    }
}

@MainActor
@Suite(.timeLimit(.minutes(1)), .leavesNoWindow)
struct ClientPastAddressesDesignScoreTests {

    static let folder = "OvationHostedTests/DesignScore/ClientPastAddresses"
    static let frames = ["f1", "f2"]

    private static func spec(_ frame: String) throws -> DesignScoreSpec {
        try DesignScoreSpec("\(folder)/built-\(frame).json")
    }

    static func fixture() throws -> ClientPastAddressesFixture {
        try spec("f1").fixture(ClientPastAddressesFixture.self)
    }

    /// The fact as a frame draws it: at rest, or with the first address asking, as
    /// the round's builder presses the first.
    private static func fact(_ world: ClientPastAddressesWorld, _ frame: String) -> ClientUsedBefore {
        ClientUsedBefore(lines: world.lines, removing: frame == "f2" ? world.lines.first?.address : nil,
                         pressRemove: { _ in }, confirm: {}, keep: {})
    }

    /// What the fact and the page around it say, read off the views.
    @MainActor
    private struct Drawn {
        let texts: [String]
        let removes: Int
        let keeps: Int
        /// The page's facts in order, from the Clients screen itself.
        let page: [String]

        init(_ world: ClientPastAddressesWorld, _ frame: String) throws {
            let fact = try ClientPastAddressesDesignScoreTests.fact(world, frame).inspect()
            // The asking line is offered on one line and on two and only one is
            // drawn, so its words are read here as present, never counted exactly.
            texts = fact.findAll(ViewType.Text.self).compactMap { try? $0.string() }
            let buttons = fact.findAll(ViewType.Button.self).compactMap { try? $0.labelView().text().string() }
            removes = buttons.filter { $0 == "Remove" }.count
            keeps = buttons.filter { $0 == "Keep" }.count
            var state = ClientPageInteraction()
            if frame == "f2", let first = world.lines.first { state.pressRemove(first.address) }
            let screen = ClientsView(presenter: world.presenter, selected: .constant(world.client),
                                     removePastAddress: { _, _ in nil }, interaction: state)
            page = try screen.inspect().findAll(ViewType.Text.self).compactMap { try? $0.string() }
        }
    }

    /// The design's decisions, each as its check words it, read off what a frame draws.
    private static func checks(_ frame: String, _ drawn: Drawn,
                               _ fixture: ClientPastAddressesFixture) -> [DesignScoreCheck] {
        let addresses = fixture.past.map(\.addr)
        let after = drawn.page.firstIndex(of: "office@draytonarts.example").map { drawn.page[($0 + 1)...] }
        let listed = after?.first == "Used before" && addresses.allSatisfy { drawn.texts.contains($0) }
        let d1 = DesignScoreCheck("D1", ok: listed,
                                  detail: "after Invoices go to the page reads \(after.map { Array($0.prefix(3)) } ?? []), and the fact lists \(addresses.filter { drawn.texts.contains($0) })")
        switch frame {
        case "f1":
            let said = fixture.past.map(\.said)
            let own = drawn.texts.filter { $0.contains("Your own address") }
            let foundSaid = drawn.texts.filter { $0.contains("found from a send") }
            let found = fixture.past.first { $0.found == true }
            return [
                d1,
                DesignScoreCheck("D2", ok: said.allSatisfy { drawn.texts.contains($0) } && drawn.removes == addresses.count,
                                 detail: "the lines say \(drawn.texts) with \(drawn.removes) Remove"),
                DesignScoreCheck("D4", ok: own == ["Your own address, 1 invoice"]
                                     && drawn.texts.firstIndex(of: own.first ?? "") == drawn.texts.firstIndex(of: addresses[0]).map { $0 + 1 },
                                 detail: "Your own address is said on \(own)"),
                DesignScoreCheck("D7", ok: foundSaid == ["2 invoices, found from a send"]
                                     && drawn.texts.firstIndex(of: foundSaid.first ?? "")
                                         == found.flatMap { drawn.texts.firstIndex(of: $0.addr) }.map { $0 + 1 },
                                 detail: "found from a send is said on \(foundSaid), after \(found?.addr ?? "no address the fixture marks found")"),
            ]
        default:
            let asked = "Remove it? Its 1 invoice will count as a test send."
            return [
                d1,
                DesignScoreCheck("D3", ok: drawn.texts.contains(asked) && drawn.keeps >= 1 && drawn.removes >= 2
                                     && drawn.texts.contains(addresses[0]) && !drawn.texts.contains("Your own address, 1 invoice"),
                                 detail: "the first line reads \(drawn.texts.prefix(4)) with \(drawn.keeps) Keep"),
            ]
        }
    }

    @Test("each frame's built spec names the picture of that frame, the slot of the Used before fact, and the round's fixture and width")
    func readsTheSpecs() throws {
        let spec = try Self.spec("f1")
        let repository = spec.fixtureURL.deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let settled = try #require(try JSONSerialization.jsonObject(
            with: Data(contentsOf: repository.appending(path: "\(Self.folder)/settled.json"))) as? [String: Any])
        let frames = try #require(settled["frames"] as? [[String: Any]])
        #expect(frames.map { $0["id"] as? String } == Self.frames)
        let slots: [String: CGRect] = [
            "f1": CGRect(x: 524, y: 253, width: 568, height: 46),
            "f2": CGRect(x: 524, y: 253, width: 568, height: 68),
        ]
        for frame in frames {
            let id = try #require(frame["id"] as? String)
            let built = try Self.spec(id)
            #expect(built.slot == slots[id], "\(id)")
            #expect(frame["width"] as? Int == Int(built.chromeSize.width), "\(id)")
            #expect(settled["fixture"] as? String == built.fixtureURL.lastPathComponent, "\(id)")
        }
        #expect(try Self.fixture().past.count == 2)
    }

    @Test("each frame draws its state: two addresses at rest with Dan's own named, then the first asking with Remove and Keep")
    func drawsTheSettledStates() throws {
        let fixture = try Self.fixture()
        let world = try ClientPastAddressesWorld(fixture)
        #expect(world.lines.map(\.said) == fixture.past.map(\.said))
        #expect(world.lines.map(\.found) == fixture.past.map { $0.found == true })

        var failed: [String] = []
        var drawn: [String: Drawn] = [:]
        for frame in Self.frames {
            drawn[frame] = try Drawn(world, frame)
            failed += Self.checks(frame, try #require(drawn[frame]), fixture).filter { !$0.ok }
                .map { "\($0.id) in \(frame): \($0.detail)" }
        }
        #expect(failed.isEmpty)
        // A check that passes on every frame decides nothing, so each frame's own
        // checks are held to fail on the other frame. D7 is the exception, like D1:
        // the line not asking keeps its words while the first asks, so it is held
        // to fail on a client with no address found from a send instead.
        let rest = try #require(drawn["f1"])
        let asking = try #require(drawn["f2"])
        #expect(Self.checks("f2", rest, fixture).filter { $0.id == "D3" }.allSatisfy { !$0.ok })
        #expect(Self.checks("f1", asking, fixture).filter { $0.id != "D1" && $0.id != "D7" }.allSatisfy { !$0.ok })
        let entered = ClientPastAddressesFixture(past: fixture.past.map {
            .init(addr: $0.addr, sent: $0.sent, why: $0.why, found: nil)
        })
        let unmarked = try Drawn(try ClientPastAddressesWorld(entered), "f1")
        #expect(Self.checks("f1", unmarked, fixture).filter { $0.id == "D7" }.allSatisfy { !$0.ok })
    }

    @Test("the Used before fact as built, at rest and asking, drawn for the design score")
    func matchesTheSettledDesign() throws {
        guard let folder = DesignScoreSpec.captureFolder else {
            print("DESIGN SCORE: no TEST_RUNNER_DESIGN_SCORE_CAPTURE, so the past addresses were not drawn. scripts/design-score.sh draws them.")
            return
        }
        let fixture = try Self.fixture()
        let world = try ClientPastAddressesWorld(fixture)
        var unread: [String] = []
        try DesignScoreCapture.capture(
            folder: folder,
            build: "ClientUsedBefore",
            view: { frame in
                do {
                    return try Self.spec(frame).framed(Self.fact(world, frame))
                } catch {
                    unread.append("\(frame): \(error)")
                    return AnyView(EmptyView())
                }
            },
            checks: { frame in
                do {
                    return Self.checks(frame, try Drawn(world, frame), fixture)
                } catch {
                    unread.append("\(frame): \(error)")
                    return []
                }
            })
        #expect(unread.isEmpty, "a frame's fact could not be drawn or read")
    }
}
