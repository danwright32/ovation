import SwiftUI
import Testing
import ViewInspector
@testable import Ovation

/// ovation#450. The product's one word that is a control, drawn.
///
/// WHAT A RULE DECIDES AND WHAT A PERSON SEES ARE TWO TESTABLE SURFACES (L442),
/// and this is the second: `Action.destination` can be perfectly right while the
/// row still draws every word as a control. The whole defect was in the drawing.
@MainActor
@Suite(.timeLimit(.minutes(1)), .leavesNoWindow)
struct ActionWordTests {

    private static func buttons(in view: some View) throws -> [String] {
        try view.inspect().findAll(ViewType.Button.self)
            .compactMap { try? $0.labelView().text().string() }
    }

    private static func text(in view: some View) throws -> [String] {
        try view.inspect().findAll(ViewType.Text.self).compactMap { try? $0.string() }
    }

    @Test("a word with somewhere to go is a control, and pressing it does that thing")
    func alivewordIsAControl() throws {
        var pressed = 0
        let view = ActionWord(word: "Add hours", style: .detail, press: { pressed += 1 })

        #expect(try Self.buttons(in: view) == ["Add hours"])

        try view.inspect().find(ViewType.Button.self).tap()
        #expect(pressed == 1)
    }

    /// THE POSITIVE CONTROL'S OPPOSITE, and the case the issue is actually about:
    /// a word with nowhere to go is not a button at all, so it cannot be pressed
    /// and it does not read as pressable.
    @Test("a word with nowhere to go is not a control, and still says the word")
    func aquietWordIsNotAControl() throws {
        let view = ActionWord(word: "Mark cleared", style: .detail)

        #expect(try Self.buttons(in: view).isEmpty, "a word with nowhere to go was a button")
        #expect(try Self.text(in: view) == ["Mark cleared"],
                "the word itself changed, which would move a count on the sidebar card")
    }

    /// AND A SCREEN READER IS TOLD WHY, because a refusal only sighted readers
    /// can infer from a colour is not a refusal (PRD 47, L111, L577).
    @Test("the quiet word tells a screen reader it is not yet, and why")
    func thequietWordSaysWhyToAScreenReader() throws {
        let view = ActionWord(word: "Review", style: .item, notYet: "Waiting on the shoot's times.")

        let spoken = try view.inspect().find(ViewType.Text.self).accessibilityLabel().string()

        #expect(spoken == "Review, not yet: Waiting on the shoot's times.")
    }

    /// AND WITH NO REASON TO GIVE IT SAYS THE WORD, rather than an empty label or
    /// the phrase "not yet" trailing off into nothing (L440).
    @Test("a quiet word with no reason recorded is spoken as itself")
    func aquietWordWithNoReasonIsSpokenAsItself() throws {
        let view = ActionWord(word: "Remind", style: .detail)

        let spoken = try view.inspect().find(ViewType.Text.self).accessibilityLabel().string()

        #expect(spoken == "Remind")
    }

    // MARK: the held back treatment (ovation#949)

    /// The settled design for correcting a sent invoice draws its small controls,
    /// Open PDF among them, in the regular weight and the accent, so a control
    /// beside an entry does not outweigh the entry.
    @Test("a held back word is the regular weight in the accent, where an action word is semibold in its ground's ink")
    func aheldBackWordIsLighter() {
        let held = ActionWord(word: "Open PDF", style: .detail, press: {}, treatment: .heldBack)
        let action = ActionWord(word: "Open PDF", style: .detail, press: {})
        let onTheRail = ActionWord(word: "Read", style: .small, press: {}, ground: .rail)

        #expect(held.drawn == .detail)
        #expect(held.drawn.weight == 400)
        #expect(held.ink == OvationPalette.accent)
        #expect(action.drawn == .action)
        #expect(action.drawn.weight == 600)
        #expect(action.ink == OvationPalette.ink)
        #expect(onTheRail.ink == OvationPalette.railRead)
    }

    /// The settled design for the review sheet's signature draws Try again, the way
    /// out of the refusal it stands beside, semibold in the accent (ovation#1012).
    @Test("a remedy word is semibold in the accent, and a control like any other")
    func aRemedyWordIsSemiboldInTheAccent() throws {
        var pressed = 0
        let remedy = ActionWord(word: "Try again", style: .body, press: { pressed += 1 }, treatment: .remedy)

        #expect(remedy.drawn == .bodyStrong)
        #expect(remedy.ink == OvationPalette.accent)
        #expect(try Self.buttons(in: remedy) == ["Try again"])
        try remedy.inspect().find(ViewType.Button.self).tap()
        #expect(pressed == 1)
    }

    @Test("a second word is the regular weight in the quiet ink, and a control like any other")
    func aSecondWordIsQuiet() throws {
        var pressed = 0
        let second = ActionWord(word: "I have read this", style: .body, press: { pressed += 1 }, treatment: .second)

        #expect(second.drawn == .body)
        #expect(second.drawn.weight == 400)
        #expect(second.ink == OvationPalette.quiet)
        #expect(try Self.buttons(in: second) == ["I have read this"])
        try second.inspect().find(ViewType.Button.self).tap()
        #expect(pressed == 1)
    }

    @Test("a held back word is still a control, and with nowhere to go it is quiet like any other")
    func aheldBackWordIsStillAControl() throws {
        var pressed = 0
        let live = ActionWord(word: "Open PDF", style: .note, press: { pressed += 1 }, treatment: .heldBack)
        #expect(try Self.buttons(in: live) == ["Open PDF"])
        try live.inspect().find(ViewType.Button.self).tap()
        #expect(pressed == 1)

        let quiet = ActionWord(word: "Open PDF", style: .note, treatment: .heldBack)
        #expect(try Self.buttons(in: quiet).isEmpty)
        #expect(try Self.text(in: quiet) == ["Open PDF"])
    }

    /// WHAT IS DRAWN, not only what was decided: the two treatments must come out as
    /// different pictures, and the held back one the same picture in dark, because
    /// the palette has no dark half and a color taken from the system would differ.
    @Test("a held back word draws differently from an action word, and draws the same in dark")
    func theheldBackWordIsDrawn() throws {
        let folder = URL.temporaryDirectory
            .appending(path: "ovation-action-word-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let size = CGSize(width: 120, height: 40)
        func picture(_ treatment: ActionWord.Treatment, _ scheme: ColorScheme, _ name: String) throws -> URL {
            let file = folder.appending(path: name)
            try OffscreenShot.capture(
                ZStack {
                    OvationPalette.chrome
                    ActionWord(word: "Open PDF", style: .detail, press: {}, treatment: treatment)
                }
                .frame(width: size.width, height: size.height),
                size: size, scheme: scheme, to: file)
            return file
        }

        let held = try picture(.heldBack, .light, "held.png")
        let heldInDark = try picture(.heldBack, .dark, "held-dark.png")
        let action = try picture(.action, .light, "action.png")

        #expect(try Data(contentsOf: held) != Data(contentsOf: action),
                "the held back word is drawn exactly as an action word is")
        try LightAndDark.expectSame(held, heldInDark, called: "the held back word")
    }
}
