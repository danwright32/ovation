// ovation#760. What a design score snapshot reads from the settled design's own
// spec, so the built side draws exactly what the design side drew around it.
//
// ONE SOURCE FOR BOTH SIDES. make-settled.py writes the settled file from the
// round's settled.json: the chrome picture, the slot the round draws into, and the
// committed fixture. This reads the same settled.json, so the slot and the data the
// SwiftUI view is drawn with cannot drift from the ones the design was drawn with.
// Copying the slot's numbers into the test would be the second copy that drifts
// (L370).
//
// THE CHROME IS DRAWN FROM THE SAME PICTURE. Ovation is a native app, so its
// chrome is a screenshot of its real window and the design draws its frames on
// that picture. The built side draws the same picture and puts the real view in
// the slot, so the score compares what the round decided rather than the window
// around it. An HTML chrome is refused: a SwiftUI snapshot has no way to draw it.
//
// vendor/design-score/DesignScoreCapture.swift is claude-config's file verbatim,
// compiled into this target from outside it, and scripts/design-score.sh refuses
// to run when it differs, so anything Ovation needs on top of it lives here and
// never in that copy.
import CoreGraphics
import Foundation
import ImageIO
import SwiftUI
@testable import Ovation

@MainActor
struct DesignScoreSpec {
    /// The capture folder the runner hands the snapshot, or nil when the test was
    /// not started by scripts/design-score.sh. xcodebuild hands the test
    /// `TEST_RUNNER_DESIGN_SCORE_CAPTURE` as `DESIGN_SCORE_CAPTURE`.
    static var captureFolder: URL? {
        let environment = ProcessInfo.processInfo.environment
        let named = environment["DESIGN_SCORE_CAPTURE"] ?? environment["TEST_RUNNER_DESIGN_SCORE_CAPTURE"] ?? ""
        return named.isEmpty ? nil : URL(fileURLWithPath: named)
    }

    let chromeURL: URL
    let chromeSize: CGSize
    let slot: CGRect
    /// The app's window in the chrome picture, where the spec names one, else the
    /// slot. The view drawn in the slot may reach out over the rest of the window,
    /// as a panel floated over the whole window does, and the window's space is
    /// named here as `ShellView` names it in the app.
    let window: CGRect
    let windowRadius: CGFloat
    let fixtureURL: URL
    private let chrome: CGImage

    /// The spec at a path relative to the repository this file is in.
    init(_ repositoryPath: String, file: StaticString = #filePath) throws {
        let root = URL(fileURLWithPath: "\(file)")
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        try self.init(url: root.appending(path: repositoryPath))
    }

    init(url: URL) throws {
        func refuse(_ why: String) -> DesignScoreCaptureError {
            .unreadable("\(url.path): \(why)")
        }
        guard let data = try? Data(contentsOf: url),
              let spec = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw refuse("not a settled design spec")
        }
        guard let chromeSpec = spec["chrome"] as? [String: Any],
              let captured = chromeSpec["captured"] as? String else {
            throw refuse("it names no captured chrome")
        }
        guard captured.lowercased().hasSuffix(".png") else {
            throw refuse("its chrome \(captured) is not a picture, and a SwiftUI snapshot can only draw a picture's chrome")
        }
        guard let numbers = chromeSpec["slot"] as? [Int], numbers.count == 4 else {
            throw refuse("its chrome has no slot of [x, y, width, height]")
        }
        guard let fixture = spec["fixture"] as? String else {
            throw refuse("it names no fixture, the data both sides draw")
        }
        let base = url.deletingLastPathComponent()
        chromeURL = base.appending(path: captured)
        fixtureURL = base.appending(path: fixture)
        let size = try DesignScoreCapture.pictureSize(chromeURL)
        chromeSize = CGSize(width: size.width, height: size.height)
        slot = CGRect(x: numbers[0], y: numbers[1], width: numbers[2], height: numbers[3])
        guard slot.minX >= 0, slot.minY >= 0, slot.width > 0, slot.height > 0,
              slot.maxX <= chromeSize.width, slot.maxY <= chromeSize.height else {
            throw refuse("the slot \(numbers) reaches outside its \(size.width) by \(size.height) chrome")
        }
        if let named = chromeSpec["window"] {
            guard let edges = named as? [Int], edges.count == 4 else {
                throw refuse("its chrome's window is not [x, y, width, height]")
            }
            window = CGRect(x: edges[0], y: edges[1], width: edges[2], height: edges[3])
            guard window.contains(slot), window.minX >= 0, window.minY >= 0,
                  window.maxX <= chromeSize.width, window.maxY <= chromeSize.height else {
                throw refuse("the window \(edges) does not hold the slot inside the chrome")
            }
        } else {
            window = slot
        }
        if chromeSpec["window"] == nil {
            guard chromeSpec["windowRadius"] == nil else {
                throw refuse("its chrome names a corner radius and no window to hold it")
            }
            windowRadius = 0
        } else {
            guard let named = chromeSpec["windowRadius"] as? NSNumber, CFGetTypeID(named) != CFBooleanGetTypeID(),
                  let corner = named as? Int, corner >= 0 else {
                throw refuse("its chrome's window has no corner radius in whole pixels, so its corners were never "
                    + "measured. Draw the picture again with the screen's chrome-picture.mjs (ovation#1192)")
            }
            windowRadius = CGFloat(corner)
        }
        guard let source = CGImageSourceCreateWithURL(chromeURL as CFURL, nil),
              let picture = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
            throw refuse("the chrome picture \(chromeURL.path) could not be read")
        }
        guard let stray = Self.strayPixels(in: picture, slot: slot, window: window, radius: windowRadius) else {
            throw refuse("the chrome picture \(chromeURL.path) could not be read inside its slot")
        }
        if stray.count > 0 {
            throw refuse("its chrome picture holds \(stray.count) pixels unlike the rest of its slot, the first at "
                + "(\(stray.firstX), \(stray.firstY)), so the build would be drawn over a saved picture of the screen "
                + "it is scored against. Empty that area in the chrome picture and draw the live screen there (ovation#1193)")
        }
        chrome = picture
    }

    private static func strayPixels(in picture: CGImage, slot: CGRect, window: CGRect, radius: CGFloat)
        -> (count: Int, firstX: Int, firstY: Int)? {
        let (left, top, wide, high) = (Int(slot.minX), Int(slot.minY), Int(slot.width), Int(slot.height))
        guard let srgb = CGColorSpace(name: CGColorSpace.sRGB),
              let cropped = picture.cropping(to: CGRect(x: left, y: top, width: wide, height: high)),
              cropped.width == wide, cropped.height == high else { return nil }
        var pixels = [UInt32](repeating: 0, count: wide * high)
        let drawn = pixels.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(data: buffer.baseAddress, width: wide, height: high, bitsPerComponent: 8,
                                          bytesPerRow: wide * 4, space: srgb,
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            context.draw(cropped, in: CGRect(x: 0, y: 0, width: wide, height: high))
            return true
        }
        guard drawn else { return nil }
        let corner = Int(radius.rounded(.up))
        func inACorner(_ x: Int, _ y: Int) -> Bool {
            (x < Int(window.minX) + corner || x >= Int(window.maxX) - corner)
                && (y < Int(window.minY) + corner || y >= Int(window.maxY) - corner)
        }
        var blank: UInt32?
        var count = 0
        var first = (x: 0, y: 0)
        pixels.withUnsafeBufferPointer { row in
            for y in 0..<high {
                for x in 0..<wide where !inACorner(left + x, top + y) {
                    let pixel = row[y * wide + x]
                    guard let wanted = blank else {
                        blank = pixel
                        continue
                    }
                    if pixel != wanted {
                        if count == 0 { first = (left + x, top + y) }
                        count += 1
                    }
                }
            }
        }
        return (count, first.x, first.y)
    }

    /// The committed fixture, decoded as the screen's own data.
    func fixture<T: Decodable>(_ type: T.Type) throws -> T {
        try JSONDecoder().decode(type, from: Data(contentsOf: fixtureURL))
    }

    /// The chrome picture, with `view` drawn in its slot, at the picture's size.
    /// What it draws outside the slot is kept within the window and its corners.
    func framed(_ view: some View) -> AnyView {
        AnyView(
            ZStack(alignment: .topLeading) {
                // Where the Mac draws two pixels a point, a smoothed chrome blends each pixel into
                // its neighbours, and the capture's mean of each point's pixels no longer gives it back.
                Image(decorative: chrome, scale: 1)
                    .interpolation(.none)
                view
                    .frame(width: slot.width, height: slot.height, alignment: .topLeading)
                    .padding(.leading, slot.minX - window.minX)
                    .padding(.top, slot.minY - window.minY)
                    .frame(width: window.width, height: window.height, alignment: .topLeading)
                    .ovationWindowSpace()
                    .clipShape(RoundedRectangle(cornerRadius: windowRadius))
                    .offset(x: window.minX, y: window.minY)
            }
            .frame(width: chromeSize.width, height: chromeSize.height, alignment: .topLeading)
        )
    }
}

extension String {
    var wordsAsTheDesignWritesThem: String { replacing(BusinessCalendar.spaceThatNeverWraps, with: " ") }
}
