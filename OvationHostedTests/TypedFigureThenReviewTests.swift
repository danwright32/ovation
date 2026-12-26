import AppKit
import SwiftData
import SwiftUI
import Testing
import ViewInspector
@testable import Ovation

@MainActor
@Suite(.timeLimit(.minutes(1)), .leavesNoWindow)
struct TypedFigureThenReviewTests {

    private typealias Times = TypedTimeThenReviewTests
    private typealias World = TypedTimeThenReviewTests.World

    private static let tenPercentOffAndTax = Money(cents: 24_497)
    private static let withALineAndTax = Money(cents: 43_550)
    private static let oneHourAndTax = Money(cents: 27_219)
    private static let fifteenPercentOffAndTax = Money(cents: 23_136)

    private static let nothingOff = Discount(percentBasisPoints: 0)

    private static func fields(in window: NSWindow) -> [NSTextField] {
        func all(_ view: NSView) -> [NSTextField] {
            view.subviews.flatMap { sub -> [NSTextField] in
                if let field = sub as? NSTextField, field.isEditable { return [field] }
                return all(sub)
            }
        }
        return window.contentView.map(all) ?? []
    }

    private static func theField(in world: World) async throws -> NSTextField {
        #expect(try await RealKey.eventually { fields(in: world.window).count == 1 })
        return try #require(fields(in: world.window).first)
    }

    private static func type(_ text: String, in world: World) async throws {
        let field = try await theField(in: world)
        let frame = field.convert(field.bounds, to: nil)
        try RealClick.click(at: NSPoint(x: frame.midX, y: frame.midY), in: world.window)
        let editor = try #require(field.currentEditor() as? NSTextView, "a click left the keyboard elsewhere")
        editor.selectAll(nil)
        editor.insertText(text, replacementRange: editor.selectedRange())
        #expect(field.stringValue == text)
    }

    private static func startALine(in world: World, ofAType: Bool = true) async throws {
        try await world.shell.screenInspection.inspect { view in
            let screen = try view.actualView()
            var line = LineBeingAdded()
            if ofAType { line.choose(try #require(screen.presenter.serviceTypes.first)) }
            screen.lineBeingAdded = line
        }
        _ = try await theField(in: world)
    }

    private static func whatIsWritten(in world: World) async throws -> [String] {
        let seen = Times.Seen<[String]>()
        try await world.shell.screenInspection.inspect { view in
            seen.value = view.findAll(ViewType.Text.self).compactMap { try? $0.string() }
        }
        return seen.value ?? []
    }

    private static func isWritten(_ words: String, in world: World) async throws -> Bool {
        try await RealKey.eventually { try await whatIsWritten(in: world).contains(words) }
    }

    private static func opensNothing(_ world: World) async throws {
        for _ in 0..<30 { try await Task.sleep(nanoseconds: 10_000_000) }
        if let review = try await world.review() {
            Issue.record("a review opened, on \(try Times.total(of: review))")
        }
    }

    enum Press: CaseIterable {
        case click, withNoClick
    }

    private static func review(_ press: Press, in world: World) async throws {
        switch press {
        case .click:
            try world.clickTheFootsLastWord()
        case .withNoClick:
            try await world.shell.screenInspection.inspect { view in
                try view.find(button: "Review").tap()
            }
        }
    }

    @Test("Review pressed straight after typing a discount waits for it to be saved, and opens on it", arguments: Press.allCases)
    func reviewTakesTheDiscount(_ press: Press) async throws {
        let world = try await World(sent: false, discount: Self.nothingOff)
        try await Self.type("10", in: world)

        let review = try await Times.opensLate(world) { try await Self.review(press, in: world) }

        #expect(try Times.total(of: review) == Self.tenPercentOffAndTax)
        #expect(world.times.asked == 1, "the discount was saved \(world.times.asked) times")
    }

    @Test("Review pressed straight after typing a new line's amount waits for the line to be saved, and opens on it", arguments: Press.allCases)
    func reviewTakesTheLine(_ press: Press) async throws {
        let world = try await World(sent: false)
        try await Self.startALine(in: world)
        try await Self.type("150", in: world)

        let review = try await Times.opensLate(world) { try await Self.review(press, in: world) }

        #expect(try Times.total(of: review) == Self.withALineAndTax)
        #expect(world.times.asked == 1, "the line was saved \(world.times.asked) times")
    }

    @Test("a correction's Review clicked straight after typing a new line's amount opens on it")
    func aCorrectionsReviewTakesTheLine() async throws {
        let world = try await World(sent: true)
        try await world.startCorrecting()
        try await Self.startALine(in: world)
        try await Self.type("150", in: world)

        let review = try await Times.opensLate(world) { try world.clickTheFootsLastWord() }

        #expect(try Times.total(of: review) == Self.withALineAndTax)
    }

    @Test("a click on a greyed Review saves the line typed and opens nothing while the invoice still waits on its end time")
    func aGreyedReviewSavesTheLine() async throws {
        let world = try await World(sent: false, ended: false)
        world.times.held = nil
        try await Self.startALine(in: world)
        try await Self.type("150", in: world)
        try world.clickTheFootsLastWord()

        #expect(try await RealKey.eventually { world.times.asked == 1 }, "the line typed was not saved")
        try await Self.opensNothing(world)
    }

    @Test("a discount set from the Edit menu holds Review until it is saved")
    func theMenusDiscountHoldsReview() async throws {
        let world = try await World(sent: false)
        let add = try #require(world.edits.addDiscount)
        let tenPercent = try #require(Discount(percentBasisPoints: 1_000))

        let review = try await Times.opensLate(world) {
            add(world.id, tenPercent)
            try world.clickTheFootsLastWord()
        }

        #expect(try Times.total(of: review) == Self.tenPercentOffAndTax)
    }

    @Test("Mark cleared holds Review until the check is cleared")
    func markClearedHoldsReview() async throws {
        let world = try await World(sent: false)
        let payment = try #require(try await world.screen()?.payment)

        let review = try await Times.opensLate(world) {
            payment.markCleared(world.id)
            try world.clickTheFootsLastWord()
        }

        #expect(try Times.total(of: review) == Self.oneHourAndTax)
    }

    @Test("a discount changed while the review is opening is on the review that opens")
    func aChangeAsTheReviewOpens() async throws {
        let world = try await World(sent: false)
        let add = try #require(world.edits.addDiscount)
        let tenPercent = try #require(Discount(percentBasisPoints: 1_000))
        world.times.asAReviewOpens = {
            world.times.asAReviewOpens = nil
            add(world.id, tenPercent)
        }
        try world.clickTheFootsLastWord()
        let held = try #require(world.times.held)
        await held.arrived()
        try await Self.opensNothing(world)
        held.answer()

        let review = try #require(try await world.reviewOpens())
        #expect(try Times.total(of: review) == Self.tenPercentOffAndTax)
    }

    @Test("an invoice that changes every time its review opens gets no review, a sentence saying so, and its number back")
    func anInvoiceThatKeepsChanging() async throws {
        let world = try await World(sent: false)
        world.times.held = nil
        let add = try #require(world.edits.addDiscount)
        let onePercent = try #require(Discount(percentBasisPoints: 100))
        var opened = 0
        world.times.asAReviewOpens = {
            opened += 1
            add(world.id, onePercent)
        }
        try world.clickTheFootsLastWord()

        #expect(try await Self.isWritten("The invoice kept changing while the review was opening, so the review did not open. Press Review again.", in: world))
        try await Self.opensNothing(world)
        #expect(opened == ShellView.mostOpenings)
        let stored = try ModelContext(world.container).fetch(FetchDescriptor<Invoice>())
            .first { $0.persistentModelID == world.id }
        #expect(try #require(stored).number == nil, "a review that never opened kept its number")
    }

    @Test("a discount typed while the one before it is still being saved is not replaced when that one lands, and Review opens on it")
    func typingDuringASave() async throws {
        let world = try await World(sent: false, discount: Self.nothingOff)
        try await Self.type("10", in: world)
        RealKey.press(keyCode: 36, characters: "\r", in: world.window)
        let held = try #require(world.times.held)
        try #require(try await RealKey.eventually { world.times.asked == 1 }, "the first discount was not saved")
        await held.arrived()
        try await Self.type("15", in: world)

        held.answer()
        #expect(try await RealKey.eventually {
            try await world.screen()?.presenter.discountBeingEdited?.typed == "10"
        }, "the first discount never landed")
        for _ in 0..<30 { try await Task.sleep(nanoseconds: 10_000_000) }
        #expect(try await Self.theField(in: world).stringValue == "15")

        world.times.held = nil
        try world.clickTheFootsLastWord()
        let review = try #require(try await world.reviewOpens())
        #expect(try Times.total(of: review) == Self.fifteenPercentOffAndTax)
    }

    @Test("an amount that cannot be read opens no review, stays as typed and is named in the head, until it is corrected")
    func anUnreadableAmount() async throws {
        let world = try await World(sent: false)
        try await Self.startALine(in: world)
        try await Self.type("15o", in: world)
        try world.clickTheFootsLastWord()

        #expect(try await Self.isWritten("\"15o\" is not an amount, so the review did not open.", in: world))
        try await Self.opensNothing(world)
        #expect(try await Self.theField(in: world).stringValue == "15o")
        #expect(world.times.asked == 0)

        try await Self.type("150", in: world)
        #expect(try await RealKey.eventually {
            try await !Self.whatIsWritten(in: world).contains { $0.contains("the review did not open") }
        }, "the head still names the amount that was corrected")
        let review = try await Times.opensLate(world) { try world.clickTheFootsLastWord() }
        #expect(try Times.total(of: review) == Self.withALineAndTax)
    }

    @Test("an amount typed before its type is chosen opens no review and says what it needs")
    func anAmountWithNoType() async throws {
        let world = try await World(sent: false)
        try await Self.startALine(in: world, ofAType: false)
        try await Self.type("150", in: world)
        try world.clickTheFootsLastWord()

        #expect(try await Self.isWritten("The line being added has no type yet, so the review did not open.", in: world))
        try await Self.opensNothing(world)
        #expect(try await Self.theField(in: world).stringValue == "150")
    }

    @Test("a line started with nothing typed holds nothing back")
    func anEmptyLine() async throws {
        let world = try await World(sent: false)
        try await Self.startALine(in: world, ofAType: false)
        try world.clickTheFootsLastWord()

        let review = try #require(try await world.reviewOpens())
        #expect(try Times.total(of: review) == Self.oneHourAndTax)
    }

    @Test("a discount that cannot be read or used opens no review, stays as typed and is named in the head", arguments: ["1o", "150"])
    func anUnusableDiscount(_ typed: String) async throws {
        let world = try await World(sent: false, discount: Self.nothingOff)
        try await Self.type(typed, in: world)
        try world.clickTheFootsLastWord()

        #expect(try await Self.isWritten("\"\(typed)\" is not a discount this invoice can take, so the review did not open.", in: world))
        try await Self.opensNothing(world)
        #expect(try await Self.theField(in: world).stringValue == typed)
        #expect(world.times.asked == 0)
    }

    @Test("a line refused while Review waits on it opens no review, and the head says why, once")
    func aRefusedLine() async throws {
        let world = try await World(sent: false)
        try await Self.startALine(in: world)
        try await Self.type("150", in: world)
        try world.clickTheFootsLastWord()
        #expect(try await RealKey.eventually { world.times.asked == 1 }, "the line typed was not saved")
        try #require(world.times.asked == 1)
        let held = try #require(world.times.held)
        await held.arrived()

        held.answer("That line was not saved.")

        #expect(try await RealKey.eventually { try await world.screen()?.refused == "That line was not saved." })
        try await Self.opensNothing(world)
        let said = try await Self.whatIsWritten(in: world).filter { $0 == "That line was not saved." }
        #expect(said.count == 1, "the refusal is written \(said.count) times")
    }

    @Test("two discounts typed one after the other are saved in that order, and Review opens on the second")
    func twoDiscountsInOrder() async throws {
        let world = try await World(sent: false, discount: Self.nothingOff)
        try await Self.type("50", in: world)
        RealKey.press(keyCode: 36, characters: "\r", in: world.window)
        try await Self.type("10", in: world)
        try world.clickTheFootsLastWord()
        let held = try #require(world.times.held)

        await held.arrived()
        #expect(world.times.asked == 1, "the second discount did not wait for the first")
        held.answer()
        #expect(try await RealKey.eventually { world.times.asked == 2 }, "the second discount was not saved")
        try #require(world.times.asked == 2)
        await held.arrived()
        held.answer()

        let review = try #require(try await world.reviewOpens())
        #expect(try Times.total(of: review) == Self.tenPercentOffAndTax)
    }

    @Test("a figure still in its field as the invoice is left is on the review opened from the list", arguments: [true, false])
    func leavingTheInvoiceTakesTheFigure(_ isTheDiscount: Bool) async throws {
        let world = try await World(sent: false, discount: isTheDiscount ? Self.nothingOff : nil)
        if !isTheDiscount { try await Self.startALine(in: world) }
        try await Self.type(isTheDiscount ? "10" : "150", in: world)

        let review = try await Times.opensLate(world) {
            try #require(try await world.screen()).close()
            try await world.reviewFromTheList()
        }

        #expect(try Times.total(of: review) == (isTheDiscount ? Self.tenPercentOffAndTax : Self.withALineAndTax))
    }

    private static let tenPercent = Discount(percentBasisPoints: 1_000)

    @Test("leaving the invoice saves a discount only where Review would take it, and an empty one as nothing off",
          arguments: [("1o", 1_000), ("150", 1_000), ("", 0), ("15", 1_500)], [true, false])
    func leavingSavesWhatReviewWouldTake(_ typed: (text: String, stored: Int64), _ byTheWord: Bool) async throws {
        let world = try await World(sent: false, discount: Self.tenPercent)
        world.times.held = nil
        try await Self.type(typed.text, in: world)

        if byTheWord {
            try await world.shell.screenInspection.inspect { view in
                try view.find(button: "Back to the list").tap()
            }
        } else {
            try await world.goBackToTheList()
        }

        let saves = typed.stored == 1_000 ? 0 : 1
        #expect(try await RealKey.eventually { try await world.screen() == nil })
        for _ in 0..<30 { try await Task.sleep(nanoseconds: 10_000_000) }
        #expect(world.times.asked == saves, "leaving with \"\(typed.text)\" typed saved the discount \(world.times.asked) times")
        #expect(try world.storedInvoice().discount == Discount(percentBasisPoints: typed.stored))
    }

    @Test("a figure refused once its invoice has been left is said on the list", arguments: [true, false])
    func aFigureRefusedOnceLeft(_ isTheDiscount: Bool) async throws {
        let world = try await World(sent: false, discount: isTheDiscount ? Self.nothingOff : nil)
        if !isTheDiscount { try await Self.startALine(in: world) }
        try await Self.type(isTheDiscount ? "10" : "150", in: world)

        try await world.goBackToTheList()
        let held = try #require(world.times.held)
        #expect(try await RealKey.eventually { world.times.asked == 1 }, "leaving did not save the figure")
        try #require(world.times.asked == 1)
        await held.arrived()
        held.answer("That was not saved.")

        #expect(try await RealKey.eventually { try await world.said(at: ShellView.listFootID) == "That was not saved." },
                "the figure typed was lost and nothing said so")
    }

    @Test("deleting a draft with a figure still in its field saves nothing onto it",
          arguments: [true, false])
    func deletingOverATypedFigure(_ isTheDiscount: Bool) async throws {
        let world = try await World(sent: false, discount: isTheDiscount ? Self.nothingOff : nil)
        world.times.held = nil
        if !isTheDiscount { try await Self.startALine(in: world) }
        try await Self.type(isTheDiscount ? "10" : "150", in: world)

        try #require(try await world.screen()?.deletion).delete(nil)

        #expect(try await RealKey.eventually { try await world.screen() == nil })
        for _ in 0..<30 { try await Task.sleep(nanoseconds: 10_000_000) }
        #expect(world.times.asked == 1, "the figure was saved onto a draft already deleted")
    }

    @Test("a review asked for on an invoice left before its figure is saved never opens over what is showing then")
    func aReviewOnceLeft() async throws {
        let world = try await World(sent: false, discount: Self.nothingOff)
        try await Self.type("10", in: world)
        try world.clickTheFootsLastWord()
        let held = try #require(world.times.held)
        await held.arrived()

        try await world.goBackToTheList()
        #expect(try await RealKey.eventually { try await world.screen() == nil })
        held.answer()
        world.times.held = nil

        try await Self.opensNothing(world)
        try await world.reviewFromTheList()
        let review = try #require(try await world.reviewOpens(), "the invoice's review could not be opened from the list after")
        #expect(try Times.total(of: review) == Self.tenPercentOffAndTax)
    }

    @Test("quitting with a figure still in its field saves it first, then quits", arguments: [true, false])
    func quittingSavesTheFigure(_ isTheDiscount: Bool) async throws {
        let world = try await World(sent: false, discount: isTheDiscount ? Self.nothingOff : nil)
        if !isTheDiscount { try await Self.startALine(in: world) }
        try await Self.type(isTheDiscount ? "10" : "150", in: world)
        var goes: Bool?

        let reply = world.quitting.asked { goes = $0 }

        #expect(reply == .terminateLater, "Ovation quit on a figure still being typed")
        try #require(reply == .terminateLater)
        let held = try #require(world.times.held)
        await held.arrived()
        held.answer()
        #expect(try await RealKey.eventually { goes != nil })
        #expect(goes == true)
        let stored = try world.storedInvoice()
        if isTheDiscount {
            #expect(stored.discount == Self.tenPercent)
        } else {
            #expect(stored.orderedLineItems.count == 2)
        }
    }

    @Test("quitting with a discount that cannot be read leaves the one stored, and quits")
    func quittingOnAnUnreadableDiscount() async throws {
        let world = try await World(sent: false, discount: Self.tenPercent)
        world.times.held = nil
        try await Self.type("1o", in: world)

        #expect(world.quitting.asked { _ in } == .terminateNow)

        for _ in 0..<30 { try await Task.sleep(nanoseconds: 10_000_000) }
        #expect(world.times.asked == 0)
        #expect(try world.storedInvoice().discount == Self.tenPercent)
    }
}
