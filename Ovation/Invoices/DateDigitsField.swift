// PRD 51u. A date panel's field: a month, a day and a year of digits.
//
// It draws the date it is handed and holds none of its own. The field takes the
// keyboard as one control and keeps which part the keyboard is in, so Tab and
// the arrows move between a month, a day and a year without the window's own
// keyboard order being asked, and a screen reader finds each part by name.
// Every key goes through `DateDigits`, which answers with a calendar day or
// with no change. The typing in progress is the caller's to hold, because the
// caller's Save has to know whether what is on screen is the date yet.
import AppKit
import SwiftUI

struct DateDigitsField: View {
    /// What the field is called aloud, "Shoot date".
    let spoken: String
    /// Read as it stands at each key, since keys can arrive faster than the
    /// field is drawn again. Written only through `change`.
    @Binding var date: BusinessDate
    @Binding var digits: DateDigits
    let change: (BusinessDate) -> Void

    /// The part the keyboard is in, nil while the field does not have it.
    @State private var keyboard: DateDigits.Part?
    @State private var keys = DateDigitsKeys.Holder()
    /// The part the stepper moves while the keyboard is in none: the last part it
    /// was in, and the day before it has been in any.
    @State private var stepped: DateDigits.Part = .day

    /// What a hosted test finds a part by.
    static func partID(_ part: DateDigits.Part) -> String { "date-field-\(part)" }
    static let stepUpID = "date-field-step-up"
    static let stepDownID = "date-field-step-down"

    /// Where each part was laid in the window, so a test can click one.
    struct PartsKey: PreferenceKey {
        static let defaultValue: [DateDigits.Part: CGRect] = [:]
        static func reduce(value: inout [DateDigits.Part: CGRect], nextValue: () -> [DateDigits.Part: CGRect]) {
            value.merge(nextValue()) { _, new in new }
        }
    }

    var body: some View {
        HStack(spacing: 0) {
            HStack(spacing: 0) {
                part(.month)
                slash
                part(.day)
                slash
                part(.year)
            }
            .font(.system(size: 13.5, design: .monospaced))
            .padding(.horizontal, 8)
            .background { DateDigitsKeys(holder: keys, took: took, lost: { keyboard = nil }, press: press) }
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
        .onChange(of: keyboard) { _, now in
            digits.keyboardMoved(to: now)
            if let now { stepped = now }
        }
    }

    private var slash: some View {
        Text("/")
            .foregroundStyle(OvationPalette.faint)
            .padding(.horizontal, 1)
            .accessibilityHidden(true)
    }

    private func part(_ part: DateDigits.Part) -> some View {
        let shown = digits.shows(part, of: date)
        let hasKeyboard = keyboard == part
        // A button, so the click that puts the keyboard here is taken as a click
        // on a control is. It stays out of the keyboard order itself, where the
        // field is one stop.
        return Button { choose(part) } label: {
            // Padded to the part's full width, so the field does not move while a
            // part is half typed.
            Text(String(repeating: " ", count: max(0, part.width - shown.count)) + shown)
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
            case .increment: step(part, .up)
            case .decrement: step(part, .down)
            @unknown default: break
            }
        }
        .accessibilityIdentifier(Self.partID(part))
    }

    /// One arrow of the stepper. A screen reader steps a part itself, so the
    /// arrows are not read out a second time.
    private func step(_ key: DateDigits.Key) -> some View {
        Button { step(keyboard ?? stepped, key) } label: {
            StepArrow(pointsUp: key == .up)
                .fill(OvationPalette.soft)
                .frame(width: 6, height: 4)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .buttonStyle(WholeTarget())
        .accessibilityHidden(true)
        .accessibilityIdentifier(key == .up ? Self.stepUpID : Self.stepDownID)
    }

    private func step(_ part: DateDigits.Part, _ key: DateDigits.Key) {
        let outcome = digits.press(key, in: part, holding: date)
        if outcome.date != date { change(outcome.date) }
    }

    /// Puts the keyboard in `part`, as a click on it does.
    private func choose(_ part: DateDigits.Part) {
        keyboard = part
        keys.entering = part
        keys.take()
    }

    /// The field has just been given the keyboard. Tab comes in at the month and
    /// Shift Tab at the year; a click comes in at the part clicked.
    private func took(_ direction: NSWindow.SelectionDirection) {
        switch direction {
        case .selectingNext: keyboard = .month
        case .selectingPrevious: keyboard = .year
        default: keyboard = keys.entering ?? keyboard ?? .month
        }
        keys.entering = nil
    }

    /// Whether the field took the key. One it leaves is the window's: a letter,
    /// and Tab past either end, which moves the keyboard on.
    private func press(_ key: DateDigits.Key) -> Bool {
        guard let part = keyboard else { return false }
        let outcome = digits.press(key, in: part, holding: date)
        if outcome.date != date { change(outcome.date) }
        switch outcome.moves {
        case .to(let next): keyboard = next
        case .out: return false
        case nil: break
        }
        return true
    }
}

/// The field's place in the window's keyboard order: one AppKit view that takes
/// the keyboard and hands each key to the field. It draws nothing and takes no
/// click.
struct DateDigitsKeys: NSViewRepresentable {
    /// How the field reaches the view that holds the keyboard.
    @MainActor
    final class Holder {
        fileprivate weak var view: KeyView?
        /// The part a click is about to put the keyboard in.
        var entering: DateDigits.Part?

        func take() {
            guard let view else { return }
            view.window?.makeFirstResponder(view)
        }
    }

    let holder: Holder
    let took: (NSWindow.SelectionDirection) -> Void
    let lost: () -> Void
    let press: (DateDigits.Key) -> Bool

    func makeNSView(context: Context) -> KeyView {
        let view = KeyView()
        view.setAccessibilityElement(false)
        return view
    }

    func updateNSView(_ view: KeyView, context: Context) {
        holder.view = view
        view.took = took
        view.lost = lost
        view.press = press
    }

    /// The field's key for a press, or nil where the press is not the field's: a
    /// letter, or anything held with Command, Control or Option.
    static func key(for event: NSEvent) -> DateDigits.Key? {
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
        if "/.-".contains(character) { return .separator }
        return nil
    }

    final class KeyView: NSView {
        var took: ((NSWindow.SelectionDirection) -> Void)?
        var lost: (() -> Void)?
        var press: ((DateDigits.Key) -> Bool)?

        override var acceptsFirstResponder: Bool { true }

        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func becomeFirstResponder() -> Bool {
            took?(window?.keyViewSelectionDirection ?? .directSelection)
            return true
        }

        override func resignFirstResponder() -> Bool {
            lost?()
            return true
        }

        override func keyDown(with event: NSEvent) {
            if let key = DateDigitsKeys.key(for: event), press?(key) == true { return }
            super.keyDown(with: event)
        }
    }
}

/// A stepper's arrow: a small filled triangle.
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
