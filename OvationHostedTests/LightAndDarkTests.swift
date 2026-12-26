import AppKit
import os
import Testing
@testable import Ovation

@MainActor
@Suite(.timeLimit(.minutes(1)), .leavesNoWindow)
struct LightAndDarkTests {

    private static func inAFolder(_ work: (URL) throws -> Void) throws {
        let folder = URL.temporaryDirectory
            .appending(path: "ovation-light-and-dark-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        try work(folder)
    }

    private static func picture(at url: URL, wide: Int = 40, high: Int = 30, marked: [(x: Int, y: Int)] = []) throws {
        let bitmap = try #require(NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: wide, pixelsHigh: high, bitsPerSample: 8, samplesPerPixel: 4,
            hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
        for x in 0..<wide {
            for y in 0..<high {
                let isMarked = marked.contains { $0.x == x && $0.y == y }
                let shade: CGFloat = isMarked ? 0 : 1
                bitmap.setColor(NSColor(deviceRed: shade, green: shade, blue: shade, alpha: 1), atX: x, y: y)
            }
        }
        try #require(bitmap.representation(using: .png, properties: [:])).write(to: url)
    }

    private static func said(_ folder: URL, light: [(x: Int, y: Int)], dark: [(x: Int, y: Int)],
                             darkIsWide: Int = 40) throws -> [String] {
        let (one, two) = (folder.appending(path: "one.png"), folder.appending(path: "two.png"))
        try picture(at: one, marked: light)
        try picture(at: two, wide: darkIsWide, marked: dark)
        let said = OSAllocatedUnfairLock(initialState: [String]())
        try withKnownIssue(isIntermittent: true) {
            try LightAndDark.expectSame(one, two, called: "the planted screen", keptIn: [folder.appending(path: "kept")])
        } matching: { issue in
            let words = issue.comments.map(\.rawValue).joined(separator: " ")
            said.withLock { $0.append(words) }
            return true
        }
        return said.withLock { $0 }
    }

    @Test("two pictures that differ are both kept, and the failure says how many pixels differ, where, and where the pictures are")
    func aDifferenceIsKeptAndSaid() throws {
        try Self.inAFolder { folder in
            let said = try Self.said(folder, light: [], dark: [(12, 7), (12, 8), (15, 21)])
            let kept = folder.appending(path: "kept")
            let light = kept.appending(path: "the-planted-screen-light.png")
            let dark = kept.appending(path: "the-planted-screen-dark.png")
            let one = try Data(contentsOf: folder.appending(path: "one.png"))
            let two = try Data(contentsOf: folder.appending(path: "two.png"))

            #expect(said.count == 1)
            let words = said.first ?? ""
            #expect(words.contains("the planted screen draws differently in dark"))
            #expect(words.contains("3 of 1200 pixels differ, all within 4 wide and 15 tall at x 12, y 7"))
            #expect(words.contains(light.path) && words.contains(dark.path))
            #expect((try? Data(contentsOf: light)) == one)
            #expect((try? Data(contentsOf: dark)) == two)
        }
    }

    @Test("two pictures of different sizes are kept too, and the failure gives both sizes")
    func aDifferentSizeIsKeptAndSaid() throws {
        try Self.inAFolder { folder in
            let said = try Self.said(folder, light: [], dark: [], darkIsWide: 44)
            #expect(said.count == 1)
            #expect(said.first?.contains("One is 40 by 30 pixels and the other 44 by 30") == true)
            let kept = try? FileManager.default.contentsOfDirectory(atPath: folder.appending(path: "kept").path)
            #expect(kept?.count == 2)
        }
    }

    @Test("two pictures that match say nothing and keep nothing")
    func aMatchKeepsNothing() throws {
        try Self.inAFolder { folder in
            let said = try Self.said(folder, light: [(3, 4)], dark: [(3, 4)])
            #expect(said.isEmpty)
            #expect(!FileManager.default.fileExists(atPath: folder.appending(path: "kept").path))
        }
    }

    @Test("what differs is counted once a pixel, and its place is read from the top left")
    func theDifferenceIsMeasured() throws {
        try Self.inAFolder { folder in
            let (one, two) = (folder.appending(path: "one.png"), folder.appending(path: "two.png"))
            try Self.picture(at: one, marked: [(0, 0)])
            try Self.picture(at: two, marked: [(39, 29), (39, 28)])
            let differs = try LightAndDark.difference(one, two)
            let same = try LightAndDark.difference(one, one)
            #expect(differs == .init(pixels: 3, of: 1_200, within: CGRect(x: 0, y: 0, width: 40, height: 30)))
            #expect(same == nil)
        }
    }

    @Test("the pictures are kept where the run does not clear them, and beside the run's own pictures where it names a folder")
    func whereTheyAreKept() {
        let here = URL.temporaryDirectory.appending(path: "differs-in-dark").path
        #expect(LightAndDark.folders([:]).map(\.path) == [here])
        #expect(LightAndDark.folders(["OVATION_SHOT_DIR": "/shots"]).map(\.path) == [here, "/shots/differs-in-dark"])
        #expect(LightAndDark.folders(["TEST_RUNNER_OVATION_SHOT_DIR": "/shots"]).map(\.path)
                == [here, "/shots/differs-in-dark"])
    }

    @Test("the camera's window is never the key one, so a focused field draws no caret into one picture and not the other")
    func theCameraIsNeverKey() {
        let window = OffscreenShot.window(CGSize(width: 40, height: 30))
        HostedWindows.offscreen(window)
        defer { window.close() }
        #expect(!window.canBecomeKey)
        #expect(!window.canBecomeMain)
    }

    @Test("both pictures are kept in every folder named")
    func keptInEveryFolder() throws {
        try Self.inAFolder { folder in
            let (one, two) = (folder.appending(path: "one.png"), folder.appending(path: "two.png"))
            try Self.picture(at: one)
            try Self.picture(at: two, marked: [(1, 1)])
            let places = [folder.appending(path: "here"), folder.appending(path: "there")]
            withKnownIssue { try LightAndDark.expectSame(one, two, called: "a screen", keptIn: places) }
            for place in places {
                let kept = (try? FileManager.default.contentsOfDirectory(atPath: place.path)) ?? []
                #expect(kept.sorted() == ["a-screen-dark.png", "a-screen-light.png"])
            }
        }
    }
}
