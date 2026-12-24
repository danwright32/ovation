import AppKit
import SwiftUI

struct FootWaitingWord: View {
    let word: String
    let waitsOn: String
    var pressed: (() -> Void)?

    @State private var isUnderThePointer = false
    @State private var hasTheKeyboard = false

    private var isShown: Bool { isUnderThePointer || hasTheKeyboard }

    var body: some View {
        ActionWord(word: word, style: .item, press: nil, notYet: waitsOn)
            .frame(height: InvoiceScreenView.FootBand.line)
            .overlay { MouseDown(pressed: pressed) }
            .contentShape(Rectangle())
            .onHover { isUnderThePointer = $0 }
            .background { TabStop(reached: { hasTheKeyboard = $0 }) }
            .overlay {
                if hasTheKeyboard {
                    RoundedRectangle(cornerRadius: 3).stroke(OvationPalette.accent, lineWidth: 2).padding(-3)
                }
            }
            .overlay(alignment: .topTrailing) {
                ZStack {
                    if isShown {
                        FootTip(says: waitsOn)
                            .reportsFootPlace(.tip)
                    }
                }
                .ovationMotion(.fade, value: isShown)
                .alignmentGuide(.top) { $0[.bottom] + FootTip.above }
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            }
    }
}

struct MouseDown: NSViewRepresentable {
    let pressed: (() -> Void)?

    func makeNSView(context: Context) -> PressView {
        let view = PressView()
        view.setAccessibilityElement(false)
        return view
    }

    func updateNSView(_ view: PressView, context: Context) {
        view.pressed = pressed
    }

    final class PressView: NSView {
        var pressed: (() -> Void)?

        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

        override func mouseDown(with event: NSEvent) { pressed?() }
    }
}

struct TabStop: NSViewRepresentable {
    let reached: (Bool) -> Void

    func makeNSView(context: Context) -> StopView {
        let view = StopView()
        view.setAccessibilityElement(false)
        return view
    }

    func updateNSView(_ view: StopView, context: Context) {
        view.reached = reached
    }

    final class StopView: NSView {
        var reached: ((Bool) -> Void)?

        override var acceptsFirstResponder: Bool { true }

        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func becomeFirstResponder() -> Bool {
            reached?(window.map { $0.keyViewSelectionDirection != .directSelection } ?? false)
            return true
        }

        override func resignFirstResponder() -> Bool {
            reached?(false)
            return true
        }
    }
}

struct FootTip: View {
    static let width: CGFloat = 244
    static let above: CGFloat = 8
    static let line: CGFloat = 12 * 1.45

    let says: String

    var body: some View {
        let apart = Self.line - OvationType.small.systemLine
        Text(says)
            .typeFace(.small, linesApart: apart)
            .foregroundStyle(OvationPalette.onTip)
            .multilineTextAlignment(.leading)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 10)
            .padding(.vertical, 7 + apart / 2)
            .frame(width: Self.width)
            .background {
                RoundedRectangle(cornerRadius: 6)
                    .fill(OvationPalette.tip)
                    .shadow(color: .black.opacity(0.28), radius: 9, y: 6)
            }
            .overlay(alignment: .bottomTrailing) {
                TipArrow()
                    .fill(OvationPalette.tip)
                    .frame(width: 10, height: 5)
                    .padding(.trailing, 14)
                    .offset(y: 5)
            }
    }
}

private struct TipArrow: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.minX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.midX, y: rect.maxY))
        path.closeSubpath()
        return path
    }
}
