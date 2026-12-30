import AppKit
import SwiftData
import SwiftUI
import Testing
import ViewInspector
@testable import Ovation

@MainActor
@Suite(.timeLimit(.minutes(1)), .leavesNoWindow)
struct HoursAndRateTypedTests {

    private typealias World = TypedTimeThenReviewTests.World
    private typealias Times = TypedTimeThenReviewTests

    private static let twoHoursAndTax = Money(cents: 54_438)
    private static let returnKey: (UInt16, String) = (36, "\r")
    private static let tabKey: (UInt16, String) = (48, "\t")

    private static func world() async throws -> World {
        let world = try await World(sent: false, byHand: true)
        world.times.held = nil
        try #require(try await RealKey.eventually { fields(in: world).count == 2 },
                     "the invoice did not open on a line asking for its hours and its rate")
        return world
    }

    private static func fields(in world: World) -> [NSTextField] {
        func all(_ view: NSView) -> [NSTextField] {
            view.subviews.flatMap { sub -> [NSTextField] in
                if let field = sub as? NSTextField, field.isEditable { return [field] }
                return all(sub)
            }
        }
        return (world.window.contentView.map(all) ?? [])
            .sorted { $0.convert($0.bounds, to: nil).minX < $1.convert($1.bounds, to: nil).minX }
    }

    private static func holdsTheKeyboard(_ place: Int, in world: World) -> Bool {
        let fields = fields(in: world)
        return fields.indices.contains(place) && fields[place].currentEditor() != nil
            && world.window.firstResponder === fields[place].currentEditor()
    }

    private static func type(_ text: String, into place: Int, in world: World) async throws {
        let field = try #require(fields(in: world).dropFirst(place).first)
        let frame = field.convert(field.bounds, to: nil)
        try RealClick.click(at: NSPoint(x: frame.midX, y: frame.midY), in: world.window)
        let editor = try #require(field.currentEditor() as? NSTextView, "a click left the keyboard elsewhere")
        editor.selectAll(nil)
        editor.insertText(text, replacementRange: editor.selectedRange())
        #expect(field.stringValue == text)
    }

    private static func press(_ key: (UInt16, String), in world: World) {
        #expect(RealKey.press(keyCode: key.0, characters: key.1, in: world.window) != .notSent)
    }

    private static func words(in world: World) async throws -> [String] {
        let seen = Times.Seen<[String]>()
        try await world.shell.screenInspection.inspect { view in
            seen.value = view.findAll(ViewType.Text.self).compactMap { try? $0.string() }
        }
        return seen.value ?? []
    }

    private static func waitALittle() async throws {
        for _ in 0..<30 { try await Task.sleep(nanoseconds: 10_000_000) }
    }

    private static func lines(in world: World) throws -> [LineItem] {
        try world.storedInvoice().orderedLineItems
    }

    private static func choose(_ name: String, in world: World) async throws {
        try await world.shell.screenInspection.inspect { view in
            let row = try view.find(AddingLineRow.self).actualView()
            row.choose(try #require(row.types.first { $0.says == name }))
        }
    }

    @Test("the keyboard is in the hours as the invoice opens, and the foot waits on them")
    func itOpensReadyForTheHours() async throws {
        let world = try await Self.world()

        #expect(try await RealKey.eventually { Self.holdsTheKeyboard(0, in: world) })
        #expect(Self.fields(in: world).map(\.stringValue) == ["", "$250.00"])
        #expect(try await Self.words(in: world).contains("Waiting on the hours."))
    }

    @Test("Return in the hours writes the line at its hours times its rate, once, and the row is gone")
    func returnInTheHoursWrites() async throws {
        let world = try await Self.world()
        try await Self.type("2", into: 0, in: world)
        #expect(try await RealKey.eventually { try await Self.words(in: world).contains("$500.00") },
                "the amount did not work itself out as the hours were typed")
        Self.press(Self.returnKey, in: world)

        #expect(try await RealKey.eventually { try Self.lines(in: world).count == 1 }, "Return wrote no line")
        #expect(try await RealKey.eventually { Self.fields(in: world).isEmpty })
        try await Self.waitALittle()
        let line = try #require(try Self.lines(in: world).first)
        #expect(line.billedHours == Hours(whole: 2))
        #expect(line.unitAmount == Money(dollars: 250))
        #expect(line.amount == Money(dollars: 500))
        #expect(world.times.asked == 1, "the line was written \(world.times.asked) times")
        #expect(try await !Self.words(in: world).contains("Waiting on the hours."))
    }

    @Test("Tab goes from the hours to the rate and writes nothing, and Return in the rate writes the line at both")
    func tabGoesToTheRate() async throws {
        let world = try await Self.world()
        try await Self.type("2", into: 0, in: world)
        Self.press(Self.tabKey, in: world)

        #expect(try await RealKey.eventually { Self.holdsTheKeyboard(1, in: world) }, "Tab did not reach the rate")
        try await Self.waitALittle()
        #expect(world.times.asked == 0, "going to the rate wrote the line")
        #expect(Self.fields(in: world).count == 2)

        try await Self.type("300", into: 1, in: world)
        Self.press(Self.returnKey, in: world)
        #expect(try await RealKey.eventually { try Self.lines(in: world).first?.amount == Money(dollars: 600) })
    }

    @Test("leaving the row with hours that can be read writes the line")
    func leavingWrites() async throws {
        let world = try await Self.world()
        try await Self.type("2", into: 0, in: world)
        world.window.makeFirstResponder(nil)

        #expect(try await RealKey.eventually { try Self.lines(in: world).count == 1 })
        try await Self.waitALittle()
        #expect(world.times.asked == 1)
    }

    @Test("hours that are no number, nothing, below zero or more than a shoot's are never charged by Return or by leaving, and stay as typed",
          arguments: ["two", "0", "-2", "12.5", ""])
    func badHoursAreNeverCharged(_ typed: String) async throws {
        let world = try await Self.world()
        try await Self.type(typed, into: 0, in: world)
        Self.press(Self.returnKey, in: world)
        try await Self.waitALittle()
        world.window.makeFirstResponder(nil)
        try await Self.waitALittle()

        #expect(world.times.asked == 0)
        #expect(try Self.lines(in: world).isEmpty)
        #expect(Self.fields(in: world).first?.stringValue == typed)
    }

    @Test("a rate that cannot be read or is below zero is never charged", arguments: ["lots", "-250", ""])
    func aBadRateIsNeverCharged(_ typed: String) async throws {
        let world = try await Self.world()
        try await Self.type("2", into: 0, in: world)
        try await Self.type(typed, into: 1, in: world)
        Self.press(Self.returnKey, in: world)
        world.window.makeFirstResponder(nil)
        try await Self.waitALittle()

        #expect(world.times.asked == 0)
        #expect(try Self.lines(in: world).isEmpty)
    }

    @Test("a real Escape takes the line away with its hours typed, and writes nothing")
    func escapeCancels() async throws {
        let world = try await Self.world()
        try await Self.type("2", into: 0, in: world)
        #expect(RealKey.escape(in: world.window) != .notSent)

        #expect(try await RealKey.eventually { Self.fields(in: world).isEmpty }, "Escape left the line")
        try await Self.waitALittle()
        #expect(world.times.asked == 0)
        #expect(try await Self.words(in: world).contains("Add a line"))
    }

    @Test("Cancel takes the line away with its hours typed, and writes nothing")
    func cancelWritesNothing() async throws {
        let world = try await Self.world()
        try await Self.type("2", into: 0, in: world)
        try await world.shell.screenInspection.inspect { view in try view.find(button: "Cancel").tap() }

        #expect(try await RealKey.eventually { Self.fields(in: world).isEmpty })
        try await Self.waitALittle()
        #expect(world.times.asked == 0)
        #expect(try Self.lines(in: world).isEmpty)
    }

    @Test("another type picked on the same line takes an amount in place of the hours and the rate, and is not written by the change")
    func anotherTypeOnTheSameLine() async throws {
        let world = try await Self.world()
        try await Self.type("2", into: 0, in: world)
        try await Self.choose("Rush turnaround", in: world)

        #expect(try await RealKey.eventually { Self.fields(in: world).map(\.stringValue) == ["150.00"] },
                "the fields are \(Self.fields(in: world).map(\.stringValue))")
        #expect(try await RealKey.eventually { Self.holdsTheKeyboard(0, in: world) }, "the keyboard is not in the amount")
        try await Self.waitALittle()
        #expect(world.times.asked == 0, "changing the type wrote a line")
        Self.press(Self.returnKey, in: world)
        #expect(try await RealKey.eventually { try Self.lines(in: world).first?.amount == Money(dollars: 150) })
        #expect(try Self.lines(in: world).first?.hours == nil)
    }

    @Test("Review clicked straight after typing the hours saves the line and opens on it")
    func reviewTakesTheHours() async throws {
        let world = try await World(sent: false, byHand: true)
        try #require(try await RealKey.eventually { Self.fields(in: world).count == 2 })
        try await Self.type("2", into: 0, in: world)

        let review = try await Times.opensLate(world) { try world.clickTheFootsLastWord() }

        #expect(try Times.total(of: review) == Self.twoHoursAndTax)
        #expect(world.times.asked == 1)
    }

    @Test("Review clicked on hours that cannot be read opens nothing and names them")
    func reviewNamesBadHours() async throws {
        let world = try await Self.world()
        try await Self.type("two", into: 0, in: world)
        try world.clickTheFootsLastWord()

        #expect(try await RealKey.eventually {
            try await Self.words(in: world).contains("\"two\" is not a number of hours, so the review did not open.")
        })
        #expect(try await world.review() == nil)
        #expect(world.times.asked == 0)
    }

    @Test("Review clicked with a rate changed on a second line and no hours opens nothing and says the hours are missing")
    func reviewAsksForTheHoursOfAChangedRate() async throws {
        let world = try await Self.world()
        try await Self.type("2", into: 0, in: world)
        Self.press(Self.returnKey, in: world)
        try #require(try await RealKey.eventually { try Self.lines(in: world).count == 1 && Self.fields(in: world).isEmpty })
        try await world.shell.screenInspection.inspect { view in
            let screen = try view.actualView()
            let photography = try #require(screen.presenter.serviceTypes.first { $0.isByTheHour })
            screen.lineBeingAdded = LineBeingAdded(chargedAs: photography)
        }
        try #require(try await RealKey.eventually { Self.fields(in: world).count == 2 })
        try await Self.type("300", into: 1, in: world)
        try world.clickTheFootsLastWord()

        let says = "The line being added has no hours yet, so the review did not open."
        #expect(try await RealKey.eventually { try await Self.words(in: world).contains(says) })
        #expect(try await world.review() == nil)
        #expect(try Self.lines(in: world).count == 1)
    }

    @Test("quitting saves hours that can be read first, and hours left empty hold nothing back", arguments: ["2", "", "two"])
    func quitting(_ typed: String) async throws {
        let world = try await Self.world()
        try await Self.type(typed, into: 0, in: world)
        var goes: Bool?

        let reply = world.quitting.asked { goes = $0 }

        guard typed == "2" else {
            #expect(reply == .terminateNow)
            #expect(world.times.asked == 0)
            return
        }
        #expect(reply == .terminateLater)
        #expect(try await RealKey.eventually { goes == true })
        #expect(try Self.lines(in: world).map(\.amount) == [Money(dollars: 500)])
    }

    @Test("hours still in their field as the invoice is left for the list are saved")
    func leavingTheInvoiceSavesTheHours() async throws {
        let world = try await Self.world()
        try await Self.type("2", into: 0, in: world)
        try await world.goBackToTheList()

        #expect(try await RealKey.eventually { try Self.lines(in: world).map(\.amount) == [Money(dollars: 500)] })
        #expect(world.times.asked == 1)
    }
}
