import AppKit
import SwiftUI

struct DigitsField<Part: DigitsPart>: View {
    let spoken: String
    let mark: String
    let stepsAtFirst: Part
    var keepsChangesUntilLeft = false
    let shows: (Part) -> String
    let key: (Character) -> DigitsKey?
    let press: (DigitsKey, Part) -> DigitsMove<Part>?
    let moved: (Part?) -> Void

    @State private var keyboard: Part?
    @State private var keys = DigitsKeys.Holder()
    @State private var entering = Entering()
    @State private var lastSteppable: Part?

    @MainActor
    private final class Entering {
        var part: Part?
    }

    static func partID(_ part: Part) -> String { "digits-field-\(part)" }
    static var stepUpID: String { "digits-field-step-up" }
    static var stepDownID: String { "digits-field-step-down" }

    struct PartsKey: PreferenceKey {
        static var defaultValue: [Part: CGRect] { [:] }
        static func reduce(value: inout [Part: CGRect], nextValue: () -> [Part: CGRect]) {
            value.merge(nextValue()) { _, new in new }
        }
    }

    var body: some View {
        HStack(spacing: 0) {
            HStack(spacing: 0) {
                ForEach(Part.allCases, id: \.self) { part in
                    before(part)
                    self.part(part)
                }
            }
            .typeFace(.figureRow)
            .padding(.horizontal, 8)
            Rectangle().fill(OvationPalette.rule).frame(width: 1)
            VStack(spacing: 0) {
                step(.up)
                Rectangle().fill(OvationPalette.rule).frame(height: 1)
                step(.down)
            }
            .frame(width: 14)
        }
        .frame(height: 27)
        .padding(1)
        .background {
            DigitsKeys(holder: keys, key: key, took: took, lost: { move(to: nil) }, press: pressed,
                       handOver: keepsChangesUntilLeft ? { handOver() } : nil)
        }
        .background(OvationPalette.sunk, in: RoundedRectangle(cornerRadius: 4))
        .overlay { RoundedRectangle(cornerRadius: 4).strokeBorder(OvationPalette.rule, lineWidth: 1) }
        .overlay {
            if keyboard != nil {
                RoundedRectangle(cornerRadius: 4).stroke(OvationPalette.accent, lineWidth: 2)
            }
        }
        .fixedSize()
        .accessibilityElement(children: .contain)
        .accessibilityLabel(spoken)
        .onDisappear { moved(nil) }
    }

    private static func room(for characters: Int) -> CGFloat {
        CGFloat(characters) * OvationType.figureRow.spaceWidth
    }

    @ViewBuilder
    private func before(_ part: Part) -> some View {
        if part.fill == .byName {
            Color.clear.frame(width: 5, height: 1)
        } else if part.previous != nil {
            Text(mark)
                .fixedSize()
                .frame(width: Self.room(for: mark.count))
                .foregroundStyle(OvationPalette.faint)
                .padding(.horizontal, 1)
                .accessibilityHidden(true)
        }
    }

    private func part(_ part: Part) -> some View {
        let shown = shows(part)
        let hasKeyboard = keyboard == part
        return Button { choose(part) } label: {
            Text(String(repeating: " ", count: max(0, part.width - shown.count)) + shown)
                .fixedSize()
                .frame(width: Self.room(for: max(part.width, shown.count)))
                .foregroundStyle(hasKeyboard ? OvationPalette.onInk : OvationPalette.ink)
                .padding(.horizontal, 1)
                .background(hasKeyboard ? OvationPalette.accent : Color.clear, in: RoundedRectangle(cornerRadius: 2))
        }
        .buttonStyle(WholeTarget())
        .focusable(false)
        .background {
            GeometryReader { proxy in
                Color.clear.preference(key: PartsKey.self, value: [part: proxy.frame(in: .global)])
            }
        }
        .accessibilityElement()
        .accessibilityLabel(part.spoken)
        .accessibilityValue(shown)
        .accessibilityAction { choose(part) }
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: adjust(part, .up)
            case .decrement: adjust(part, .down)
            @unknown default: break
            }
        }
        .accessibilityIdentifier(Self.partID(part))
    }

    private func step(_ key: DigitsKey) -> some View {
        Button { step(by: key) } label: {
            StepArrow(pointsUp: key == .up)
                .fill(OvationPalette.soft)
                .frame(width: 6, height: 4)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .buttonStyle(WholeTarget())
        .accessibilityHidden(true)
        .accessibilityIdentifier(key == .up ? Self.stepUpID : Self.stepDownID)
    }

    private func step(by key: DigitsKey) {
        let part = keyboard ?? lastSteppable ?? stepsAtFirst
        if keepsChangesUntilLeft { choose(part) }
        _ = press(key, part)
    }

    func adjust(_ part: Part, _ key: DigitsKey) {
        _ = press(key, part)
        if keepsChangesUntilLeft { handOver() }
    }

    private func handOver() {
        let part = keyboard
        moved(nil)
        if let part { moved(part) }
    }

    private func move(to part: Part?) {
        keyboard = part
        if let part { lastSteppable = part }
        moved(part)
    }

    private func choose(_ part: Part) {
        move(to: part)
        entering.part = part
        keys.take()
    }

    private func took(_ direction: NSWindow.SelectionDirection) {
        switch direction {
        case .selectingNext: move(to: Part.allCases.first)
        case .selectingPrevious: move(to: Part.allCases.last)
        default: move(to: entering.part ?? keyboard ?? Part.allCases.first)
        }
        entering.part = nil
    }

    private func pressed(_ key: DigitsKey) -> Bool {
        guard let part = keyboard else { return false }
        switch press(key, part) {
        case .to(let next): move(to: next)
        case .out: return false
        case nil: break
        }
        return true
    }
}

struct DigitsKeys: NSViewRepresentable {
    @MainActor
    final class Holder {
        fileprivate weak var view: KeyView?

        func take() {
            guard let view else { return }
            view.window?.makeFirstResponder(view)
        }
    }

    let holder: Holder
    let key: (Character) -> DigitsKey?
    let took: (NSWindow.SelectionDirection) -> Void
    let lost: () -> Void
    let press: (DigitsKey) -> Bool
    let handOver: (() -> Void)?

    static func leaveTheFieldBeingTypedIn() {
        guard let view = KeyView.beingTypedIn, view.window?.firstResponder === view else { return }
        view.window?.makeFirstResponder(nil)
    }

    func makeNSView(context: Context) -> KeyView {
        let view = KeyView()
        view.setAccessibilityElement(false)
        return view
    }

    func updateNSView(_ view: KeyView, context: Context) {
        holder.view = view
        view.key = key
        view.took = took
        view.lost = lost
        view.press = press
        view.handOver = handOver
    }

    static func key(for event: NSEvent, named key: (Character) -> DigitsKey?) -> DigitsKey? {
        guard event.modifierFlags.intersection([.command, .control, .option]).isEmpty else { return nil }
        switch event.specialKey {
        case .tab: return event.modifierFlags.contains(.shift) ? .previous : .next
        case .backTab: return .previous
        case .upArrow: return .up
        case .downArrow: return .down
        case .leftArrow: return .left
        case .rightArrow: return .right
        case .delete, .backspace: return .delete
        default: break
        }
        guard let characters = event.characters, characters.count == 1,
              let character = characters.first else { return nil }
        if character.isASCII, let digit = character.wholeNumberValue { return .digit(digit) }
        return key(character)
    }

    final class KeyView: NSView {
        var key: ((Character) -> DigitsKey?)?
        var took: ((NSWindow.SelectionDirection) -> Void)?
        var lost: (() -> Void)?
        var press: ((DigitsKey) -> Bool)?
        var handOver: (() -> Void)?

        fileprivate static weak var beingTypedIn: KeyView?

        private var clicks: Any?

        override var acceptsFirstResponder: Bool { true }

        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func becomeFirstResponder() -> Bool {
            took?(window?.keyViewSelectionDirection ?? .directSelection)
            if handOver != nil { Self.beingTypedIn = self }
            if handOver != nil, clicks == nil {
                clicks = NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown) { [weak self] event in
                    self?.leaveOnAClickElsewhere(event)
                    return event
                }
            }
            return true
        }

        override func resignFirstResponder() -> Bool {
            stopWatchingClicks()
            lost?()
            return true
        }

        override func viewWillMove(toWindow newWindow: NSWindow?) {
            super.viewWillMove(toWindow: newWindow)
            if newWindow == nil { stopWatchingClicks() }
        }

        override func keyDown(with event: NSEvent) {
            if let handOver, [.carriageReturn, .enter, .newline].contains(event.specialKey) {
                handOver()
                return
            }
            if let key, let pressed = DigitsKeys.key(for: event, named: key), press?(pressed) == true { return }
            super.keyDown(with: event)
        }

        func leaveOnAClickElsewhere(_ event: NSEvent) {
            if event.window === window, bounds.contains(convert(event.locationInWindow, from: nil)) { return }
            window?.makeFirstResponder(nil)
        }

        private func stopWatchingClicks() {
            if let clicks { NSEvent.removeMonitor(clicks) }
            clicks = nil
        }
    }
}

private struct StepArrow: Shape {
    let pointsUp: Bool

    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.midX, y: pointsUp ? rect.minY : rect.maxY))
        path.addLine(to: CGPoint(x: rect.maxX, y: pointsUp ? rect.maxY : rect.minY))
        path.addLine(to: CGPoint(x: rect.minX, y: pointsUp ? rect.maxY : rect.minY))
        path.closeSubpath()
        return path
    }
}
