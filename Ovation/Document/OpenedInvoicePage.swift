import AppKit
import SwiftUI

struct ReviewOverWindow: View {
    let presenter: ReviewSheetPresenter
    var review: InvoiceReview?
    var page = InvoicePage()
    let close: () -> Void
    var announce: (String) -> Void = { AccessibilityNotification.Announcement($0).post() }

    private var isPageOpen: Bool { presenter.openedPage != nil }

    private var escape: (() -> Void)? {
        if isPageOpen { return presenter.closePage }
        return review?.state.holdsTheSheetOpen == true ? nil : close
    }

    var body: some View {
        FloatingSheet(below: ShellView.titleBarHeight, dim: .deep, reach: .container, place: .centered,
                      lift: .sheet, escape: escape) {
            ReviewSheet(presenter: presenter, review: review, page: page, close: close)
        }
        .accessibilityHidden(isPageOpen)
        .overlay { RestOfTheClosingClick(isPageOpen: isPageOpen) }
        .overlay {
            if let bytes = presenter.openedPage {
                OpenedInvoicePage(bytes: bytes, below: ShellView.titleBarHeight,
                                  close: presenter.closePage, announce: announce)
            }
        }
        .ignoresSafeArea(.container, edges: .top)
    }
}

struct OpenedInvoicePage: View {
    static let isOpen = "The invoice page is open"
    static let edge: CGFloat = 18
    static let aboveClose: CGFloat = 14
    static let veil = OvationPalette.ink.opacity(0.55)

    let bytes: Data
    let below: CGFloat
    let close: () -> Void
    let announce: (String) -> Void

    var body: some View {
        ZStack(alignment: .top) {
            Self.veil
                .overlay { ClosesWherePressed(close: close) }
            VStack(spacing: Self.aboveClose) {
                ScrollView {
                    InvoicePaper(bytes: bytes, scale: .opened)
                        .padding(.top, Self.edge)
                        .frame(maxWidth: .infinity)
                        .background { ClosesWherePressed(close: close) }
                        .background { KeepsTheKeyboard() }
                }
                .fadesWhereItRunsOn()
                .frame(maxHeight: Self.edge + InvoicePageScale.opened.height)
                Button("Close", action: close)
                    .buttonStyle(VeilButton())
            }
            .padding(.bottom, Self.edge)
        }
        .padding(.top, below)
        .ovationAppearance()
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isModal)
        .onAppear { announce(Self.isOpen) }
    }
}

private struct ClosesWherePressed: View {
    let close: () -> Void

    var body: some View {
        Button {
            if !RestOfTheClosingClick.isALaterClick(NSApp.currentEvent) { close() }
        } label: {
            Color.clear
        }
        .buttonStyle(WholeTarget())
        .accessibilityHidden(true)
    }
}

private struct VeilButton: ButtonStyle {
    static let shape = RoundedRectangle(cornerRadius: 6)

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .typeStyle(.row)
            .foregroundStyle(OvationPalette.onInk)
            .padding(.horizontal, 17)
            .frame(height: 30)
            .background(Self.shape.fill(.black.opacity(0.4)))
            .overlay(Self.shape.strokeBorder(.white.opacity(0.3)))
            .contentShape(Self.shape)
            .opacity(configuration.isPressed ? 0.7 : 1)
    }
}

private struct RestOfTheClosingClick: NSViewRepresentable {
    let isPageOpen: Bool

    static func isALaterClick(_ event: NSEvent?) -> Bool {
        guard let event, [.leftMouseDown, .leftMouseUp].contains(event.type) else { return false }
        return event.clickCount > 1
    }

    func makeNSView(context: Context) -> Shield { Shield() }

    func updateNSView(_ view: Shield, context: Context) {
        if view.isPageOpen && !isPageOpen { view.isUp = true }
        view.isPageOpen = isPageOpen
    }

    final class Shield: NSView {
        var isPageOpen = false
        var isUp = false

        override func hitTest(_ point: NSPoint) -> NSView? {
            guard isUp, let event = NSApp.currentEvent, event.type == .leftMouseDown else { return nil }
            guard RestOfTheClosingClick.isALaterClick(event) else {
                isUp = false
                return nil
            }
            return super.hitTest(point)
        }

        override func mouseDown(with event: NSEvent) {}
    }
}

private struct KeepsTheKeyboard: NSViewRepresentable {
    func makeNSView(context: Context) -> Keeper { Keeper() }

    func updateNSView(_ view: Keeper, context: Context) {}

    static func dismantleNSView(_ view: Keeper, coordinator: ()) { view.giveBack() }

    final class Keeper: NSView {
        private enum Key {
            static let space: UInt16 = 49, home: UInt16 = 115, pageUp: UInt16 = 116, end: UInt16 = 119,
                       pageDown: UInt16 = 121, down: UInt16 = 125, up: UInt16 = 126
        }

        private static let line: CGFloat = 40

        private weak var held: NSWindow?
        private weak var before: NSView?
        private var selected: NSRange?

        override var acceptsFirstResponder: Bool { true }
        override var undoManager: UndoManager? { nil }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard window != nil else { return }
            Task { @MainActor [weak self] in self?.take() }
        }

        private func take() {
            guard let window, window.firstResponder !== self else { return }
            held = window
            if let editor = window.firstResponder as? NSTextView, editor.isFieldEditor {
                before = editor.delegate as? NSView
                selected = editor.selectedRange()
            } else {
                before = window.firstResponder as? NSView
            }
            window.makeFirstResponder(self)
        }

        func giveBack() {
            guard let held, let before else { return }
            let selected = selected
            Task { @MainActor in
                guard before.window === held, held.firstResponder === held || held.firstResponder is Keeper else { return }
                held.makeFirstResponder(before)
                if let selected { (before as? NSTextField)?.currentEditor()?.selectedRange = selected }
            }
        }

        override func keyDown(with event: NSEvent) {
            guard let scroll = enclosingScrollView, let page = scroll.documentView else { return }
            let shown = scroll.contentView.bounds
            let screenful = shown.height - Self.line
            var top = shown.minY
            switch event.keyCode {
            case Key.down: top += Self.line
            case Key.up: top -= Self.line
            case Key.space: top += event.modifierFlags.contains(.shift) ? -screenful : screenful
            case Key.pageDown: top += screenful
            case Key.pageUp: top -= screenful
            case Key.home: top = 0
            case Key.end: top = page.frame.height
            default: return
            }
            scroll.contentView.scroll(to: NSPoint(x: shown.minX, y: min(max(0, top), page.frame.height - shown.height)))
            scroll.reflectScrolledClipView(scroll.contentView)
        }
    }
}
