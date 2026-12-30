// The camera both shot suites use. ovation#318 B7, ovation#319.
//
// ONE IMPLEMENTATION, because there are now two suites that photograph a surface
// and a third would have been a third copy. Copying the code that APPLIES a rule
// while sharing nothing is how two suites come to disagree about what a picture
// is (L370, L263), and the bug below is exactly that: it was fixed in one copy and
// would have lived on in the other.
//
// NEVER ORDERED FRONT. A capture that stole the front window would interrupt
// whatever Dan is doing, and these run inside an ordinary test run.
//
// THE THEME IS THE WINDOW'S, not only the SwiftUI environment's. Materials and the
// standard control colours come from the window's appearance, so asking for light
// while the Mac is dark produced dark chrome under light text (measured
// 2026-09-16).
import AppKit
import SwiftUI
import Testing
@testable import Ovation

/// ON THE MAIN ACTOR, because it drives AppKit. It used to inherit that from the
/// `@MainActor` suite it was written inside, and lifting it out lost it: the
/// isolation was never stated, only borrowed from where the code happened to sit
/// (L437).
@MainActor
enum OffscreenShot {

    enum Failure: Error {
        case nothingToDraw
        case couldNotEncode
        case couldNotRead
    }

    /// One region of a written picture, as bytes, so the same region of two
    /// pictures can be compared. `region` is in the points the view was drawn in,
    /// from the top left, and `width` is the width the picture was drawn at.
    static func bytes(of region: CGRect, in file: URL, drawnAt width: CGFloat) throws -> [UInt8] {
        guard let picture = NSBitmapImageRep(data: try Data(contentsOf: file)) else { throw Failure.couldNotRead }
        let scale = CGFloat(picture.pixelsWide) / width
        let scaled = CGRect(x: region.minX * scale, y: region.minY * scale,
                            width: region.width * scale, height: region.height * scale)
        guard let image = picture.cgImage?.cropping(to: scaled) else { throw Failure.couldNotRead }
        var bytes = [UInt8](repeating: 0, count: image.width * image.height * 4)
        let drew = bytes.withUnsafeMutableBytes { buffer in
            guard let context = CGContext(data: buffer.baseAddress, width: image.width,
                                          height: image.height, bitsPerComponent: 8,
                                          bytesPerRow: image.width * 4,
                                          space: CGColorSpaceCreateDeviceRGB(),
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
            else { return false }
            context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
            return true
        }
        guard drew else { throw Failure.couldNotRead }
        return bytes
    }

    private final class NeverKey: HostedWindow {
        override var canBecomeKey: Bool { false }
        override var canBecomeMain: Bool { false }
    }

    static func window(_ size: CGSize) -> HostedWindow {
        NeverKey(contentRect: NSRect(origin: .zero, size: size), styleMask: [.titled, .closable],
                 backing: .buffered, defer: false)
    }

    static func capture(_ view: some View, size: CGSize, scheme: ColorScheme,
                        pixelsToAPoint: CGFloat? = nil, scrollBars: NSScroller.Style? = nil,
                        to url: URL) throws {
        let framed = ZStack {
            Color(nsColor: .windowBackgroundColor)
            view
        }
        .frame(width: size.width, height: size.height)

        let window = window(size)
        window.pixelsToAPoint = pixelsToAPoint
        window.appearance = NSAppearance(named: scheme == .dark ? .darkAqua : .aqua)
        window.contentView = NSHostingView(rootView: framed)
        HostedWindows.offscreen(window)
        window.layoutIfNeeded()
        defer { window.close() }
        if let scrollBars { try window.show(scrollBars) }
        window.displayIfNeeded()
        RunLoop.current.run(until: Date().addingTimeInterval(0.2))

        guard let content = window.contentView,
              let bitmap = bitmap(for: content, pixelsToAPoint: pixelsToAPoint) else {
            throw Failure.nothingToDraw
        }
        content.cacheDisplay(in: content.bounds, to: bitmap)
        guard let data = bitmap.representation(using: .png, properties: [:]) else {
            throw Failure.couldNotEncode
        }
        try data.write(to: url)
    }

    static let measuring: CGFloat = 2

    private static func bitmap(for content: NSView, pixelsToAPoint: CGFloat?) -> NSBitmapImageRep? {
        guard let pixelsToAPoint else { return content.bitmapImageRepForCachingDisplay(in: content.bounds) }
        let bitmap = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: Int((content.bounds.width * pixelsToAPoint).rounded()),
            pixelsHigh: Int((content.bounds.height * pixelsToAPoint).rounded()), bitsPerSample: 8, samplesPerPixel: 4,
            hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)
        bitmap?.size = content.bounds.size
        return bitmap
    }
}

extension NSScroller.Style {
    @MainActor var room: CGFloat { self == .legacy ? NSScroller.scrollerWidth(for: .regular, scrollerStyle: self) : 0 }
}

extension NSWindow {
    func show(_ scrollBars: NSScroller.Style) throws {
        func scrollViews(in view: NSView) -> [NSScrollView] {
            ((view as? NSScrollView).map { [$0] } ?? []) + view.subviews.flatMap(scrollViews)
        }
        let found = contentView.map(scrollViews) ?? []
        try #require(!found.isEmpty, "nothing here scrolls, so no scroll bar was set")
        for scroll in found { scroll.scrollerStyle = scrollBars }
        layoutIfNeeded()
        #expect(found.allSatisfy { $0.scrollerStyle == scrollBars }, "a scroll view did not keep the scroll bar it was given")
    }
}
