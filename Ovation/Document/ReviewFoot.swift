import AppKit
import SwiftUI

struct ReviewFoot: View {
    static let inset: CGFloat = 24

    let review: InvoiceReview?
    let cancel: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            Button("Cancel", action: cancel)
                .buttonStyle(QuietButton())
                .padding(.leading, Self.inset - QuietButton.side)
            Spacer(minLength: 0)
            if let review {
                Button("Send") {
                    guard !Self.isAKeyHeldDown(NSApp.currentEvent) else { return }
                    Task { await review.send() }
                }
                    .buttonStyle(FilledButton())
                    .keyboardShortcut(review.copyTo.typed == nil ? KeyboardShortcut.defaultAction : nil)
                    .disabled(review.whySendIsWaiting != nil)
                    .help(review.whySendIsWaiting ?? "")
                    .padding(.trailing, Self.inset)
            }
        }
        .padding(.vertical, 12)
        .background(OvationPalette.chrome)
    }

    private static func isAKeyHeldDown(_ event: NSEvent?) -> Bool {
        guard let event, event.type == .keyDown else { return false }
        return event.isARepeat
    }
}

struct FilledButton: ButtonStyle {
    static let shape = RoundedRectangle(cornerRadius: 6)
    static let off: CGFloat = 0.45

    func makeBody(configuration: Configuration) -> some View {
        Drawn(configuration: configuration)
    }

    private struct Drawn: View {
        let configuration: ButtonStyleConfiguration
        @Environment(\.isEnabled) private var isOn

        var body: some View {
            configuration.label
                .typeStyle(.rowStrong)
                .foregroundStyle(OvationPalette.onInk)
                .padding(.horizontal, 18)
                .padding(.vertical, 5)
                .background(FilledButton.shape.fill(OvationPalette.accent))
                .contentShape(FilledButton.shape)
                .opacity(!isOn ? FilledButton.off : configuration.isPressed ? 0.7 : 1)
        }
    }
}

struct QuietButton: ButtonStyle {
    static let side: CGFloat = 4

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .typeStyle(.row)
            .foregroundStyle(OvationPalette.soft)
            .padding(.horizontal, Self.side)
            .padding(.vertical, 5)
            .contentShape(Rectangle())
            .opacity(configuration.isPressed ? 0.7 : 1)
    }
}
