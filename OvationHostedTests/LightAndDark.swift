import AppKit
import Testing
@testable import Ovation

@MainActor
enum LightAndDark {
    struct Difference: Equatable, CustomStringConvertible {
        let pixels: Int
        let of: Int
        let within: CGRect

        var description: String {
            "\(pixels) of \(of) pixels differ, all within \(Int(within.width)) wide and \(Int(within.height)) tall "
                + "at x \(Int(within.minX)), y \(Int(within.minY)), counted in the picture's own pixels from its top left"
        }
    }

    static let folderName = "differs-in-dark"

    static func folders(_ environment: [String: String] = ProcessInfo.processInfo.environment) -> [URL] {
        let named = environment["OVATION_SHOT_DIR"] ?? environment["TEST_RUNNER_OVATION_SHOT_DIR"] ?? ""
        return ([URL.temporaryDirectory] + (named.isEmpty ? [] : [URL(fileURLWithPath: named)]))
            .map { $0.appending(path: folderName, directoryHint: .isDirectory) }
    }

    static func expectSame(_ light: URL, _ dark: URL, called name: String, keptIn folders: [URL] = folders(),
                           at location: SourceLocation = #_sourceLocation) throws {
        guard try Data(contentsOf: light) != Data(contentsOf: dark) else { return }
        let kept = try folders.flatMap { try keep(light, dark, called: name, in: $0) }
        Issue.record("""
            \(name) draws differently in dark. \(try howTheyDiffer(light, dark)). Both pictures are kept: \
            \(kept.map(\.path).joined(separator: ", ")). Either something on it takes a color from the system and \
            not from OvationPalette, which has no dark half, or something on it was still changing when one was taken.
            """, sourceLocation: location)
    }

    static func difference(_ light: URL, _ dark: URL) throws -> Difference? {
        let (one, two) = (try size(of: light), try size(of: dark))
        guard one == two else { return nil }
        let whole = CGRect(origin: .zero, size: one)
        let first = try OffscreenShot.bytes(of: whole, in: light, drawnAt: one.width)
        let second = try OffscreenShot.bytes(of: whole, in: dark, drawnAt: two.width)
        let wide = Int(one.width)
        var pixels = 0
        var (left, right, top, bottom) = (Int.max, Int.min, Int.max, Int.min)
        for at in 0..<(first.count / 4)
        where first[(at * 4)..<(at * 4 + 4)] != second[(at * 4)..<(at * 4 + 4)] {
            pixels += 1
            (left, right) = (min(left, at % wide), max(right, at % wide))
            (top, bottom) = (min(top, at / wide), max(bottom, at / wide))
        }
        guard pixels > 0 else { return nil }
        return Difference(pixels: pixels, of: first.count / 4,
                          within: CGRect(x: left, y: top, width: right - left + 1, height: bottom - top + 1))
    }

    private static func howTheyDiffer(_ light: URL, _ dark: URL) throws -> String {
        let (one, two) = (try size(of: light), try size(of: dark))
        guard one == two else {
            return "One is \(Int(one.width)) by \(Int(one.height)) pixels and the other \(Int(two.width)) by \(Int(two.height))"
        }
        return try difference(light, dark)?.description ?? "The files differ and no pixel in them does"
    }

    private static func size(of picture: URL) throws -> CGSize {
        guard let read = NSBitmapImageRep(data: try Data(contentsOf: picture)) else {
            throw OffscreenShot.Failure.couldNotRead
        }
        return CGSize(width: read.pixelsWide, height: read.pixelsHigh)
    }

    private static func keep(_ light: URL, _ dark: URL, called name: String, in folder: URL) throws -> [URL] {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = name.replacingOccurrences(of: " ", with: "-")
        return try [(light, "light"), (dark, "dark")].map { picture, scheme in
            let kept = folder.appending(path: "\(file)-\(scheme).png")
            try Data(contentsOf: picture).write(to: kept)
            return kept
        }
    }
}
