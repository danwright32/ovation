import Foundation
import Testing

/// ovation#547, PRD 48a. Every sheet floats, centred, every corner rounded, and never
/// hangs from the title bar (Dan, 2026-09-25). A macOS system sheet always hangs, so
/// the app presents none: every sheet is drawn by `FloatingSheet`.
///
/// THE COMPONENT AND THE GUARD SHIP TOGETHER (L613). The payment sheet floated while
/// the review sheet and two panels beside it went on hanging, because nothing said a
/// fourth sheet written the easy way was wrong. This refuses the next `.sheet(`, or
/// any other form in `refusedForms`, in the app's code, and names the file and line.
///
/// AND EVERY FLOATING SHEET NAMES ITS ESCAPE (ovation#1011). `FloatingSheet` takes
/// Escape for the window only where it is given an `escape:`, so a sheet written
/// without one, or with a literal `nil`, would not close on Escape at all. One whose
/// escape is nil only for a while, as the review sheet's is during a send, passes.
///
/// NO EXEMPTIONS BY FILE. The system's own presentations are left out by form, in
/// `systemForms`, with the reason. One added later carries its reason, never only a
/// file name (L362).
struct EverySheetFloatsTests {

    private static func repositoryRoot(_ file: StaticString = #filePath) -> URL {
        URL(fileURLWithPath: "\(file)")
            .deletingLastPathComponent()   // OvationTests
            .deletingLastPathComponent()   // the repository
    }

    /// Every way of presenting a sheet or panel of the app's own other than
    /// `FloatingSheet`, which would hang from the title bar and take Escape only
    /// while something inside it held focus (ovation#1011).
    static let refusedForms = [
        #"\.sheet\s*\("#,
        #"\.fullScreenCover\s*\("#,
        #"\.inspector\s*\("#,
        #"\bbeginSheet\s*\("#,
        #"\bNSPanel\s*\("#,
    ]

    /// LEFT TO MACOS BY FORM, so not refused: each is drawn and closed by the system,
    /// Escape included, and holds no content of the app's own. A popover is a
    /// pointing list, `.confirmationDialog` and `.alert` a system question, and
    /// `NSOpenPanel` the system's folder chooser (Dan, 2026-12-17, ovation#1011).
    static let systemForms = [".popover(", ".confirmationDialog(", ".alert(", "NSOpenPanel("]

    /// The lines presenting a sheet or panel in a refused form, on a line that is
    /// not a comment.
    static func systemSheets(in text: String) -> [Int] {
        text.split(separator: "\n", omittingEmptySubsequences: false)
            .enumerated()
            .filter { _, line in
                let code = line.trimmingCharacters(in: .whitespaces)
                guard !code.hasPrefix("//") else { return false }
                let before = code.components(separatedBy: "//").first ?? code
                return refusedForms.contains {
                    before.range(of: $0, options: .regularExpression) != nil
                }
            }
            .map { $0.offset + 1 }
    }

    /// The text with each comment read as blank.
    private static func withoutComments(_ text: String) -> String {
        text.split(separator: "\n", omittingEmptySubsequences: false)
            .map { line -> String in
                let written = String(line)
                if written.trimmingCharacters(in: .whitespaces).hasPrefix("//") { return "" }
                return written.components(separatedBy: "//").first ?? written
            }
            .joined(separator: "\n")
    }

    /// Every `FloatingSheet(` call in comment free `code`, with or without a generic
    /// argument (`FloatingSheet<SomeView>(`, nested brackets and spaces included,
    /// ovation#1041): where its name starts and the index of its opening parenthesis.
    /// `FloatingSheet<V>.margin` is a reference to the type, not a call, so it is not met.
    private static func sheetCalls(in code: String) -> [(start: String.Index, open: String.Index)] {
        var calls: [(String.Index, String.Index)] = []
        var rest = code.startIndex..<code.endIndex
        while let name = code.range(of: #"\bFloatingSheet\b"#, options: .regularExpression, range: rest) {
            rest = name.upperBound..<code.endIndex
            var index = name.upperBound
            func skipSpaces() {
                while index < code.endIndex, code[index].isWhitespace { index = code.index(after: index) }
            }
            skipSpaces()
            if index < code.endIndex, code[index] == "<" {
                var depth = 0
                while index < code.endIndex {
                    // A `->` inside the argument is a function type, not a closing bracket.
                    let arrow = code[index] == ">" && index > code.startIndex
                        && code[code.index(before: index)] == "-"
                    if code[index] == "<" {
                        depth += 1
                    } else if code[index] == ">" && !arrow {
                        depth -= 1
                        if depth == 0 { break }
                    }
                    index = code.index(after: index)
                }
                guard index < code.endIndex else { continue }
                index = code.index(after: index)
                skipSpaces()
            }
            if index < code.endIndex, code[index] == "(" {
                calls.append((name.lowerBound, index))
                rest = code.index(after: index)..<code.endIndex
            }
        }
        return calls
    }

    /// How many floating sheet calls `text` holds, in either spelling.
    static func sheetCount(in text: String) -> Int {
        sheetCalls(in: withoutComments(text)).count
    }

    /// The lines where a `FloatingSheet(` or `FloatingSheet<...>(` call is written
    /// without an `escape:` argument, or with `escape: nil`. Comments are read as
    /// blank, and a call's arguments run to the parenthesis that closes it, across lines.
    static func sheetsWithoutEscape(in text: String) -> [Int] {
        let code = withoutComments(text)
        var refused: [Int] = []
        for call in sheetCalls(in: code) {
            var depth = 0
            var close = code.endIndex
            var index = call.open
            while index < code.endIndex {
                if code[index] == "(" {
                    depth += 1
                } else if code[index] == ")" {
                    depth -= 1
                    if depth == 0 { close = index; break }
                }
                index = code.index(after: index)
            }
            let arguments = String(code[code.index(after: call.open)..<close])
            let named = arguments.range(of: #"\bescape\s*:"#, options: .regularExpression) != nil
            let none = arguments.range(of: #"\bescape\s*:\s*nil\b"#, options: .regularExpression) != nil
            if !named || none {
                refused.append(code[..<call.start].filter { $0 == "\n" }.count + 1)
            }
        }
        return refused
    }

    /// Every Swift file the app is built from, with its text.
    private static func appSources() throws -> [(name: String, text: String)] {
        let root = repositoryRoot().appending(path: "Ovation")
        var found: [(String, String)] = []
        let walker = FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil)
        while let url = walker?.nextObject() as? URL {
            guard url.pathExtension == "swift" else { continue }
            let name = String(url.path.dropFirst(root.path.count + 1))
            found.append((name, try String(contentsOf: url, encoding: .utf8)))
        }
        return found
    }

    @Test("the scan reads the app's sources, so an empty answer cannot pass")
    func theScanReadsTheSources() throws {
        // The control (L98): a scan that read nothing would pass the test below.
        let sources = try Self.appSources()
        #expect(sources.count > 50)
        #expect(sources.contains { $0.name == "Roster/FloatingSheet.swift" })
    }

    @Test("the scan finds a system sheet written either way, and not one in a comment")
    func theScanFindsASheet() {
        // Seen to fail (L1): each spelling the guard exists to refuse, and the
        // comment it must not.
        #expect(Self.systemSheets(in: "a\n  .sheet(isPresented: $open) { panel }") == [2])
        #expect(Self.systemSheets(in: ".sheet (item: $x) { _ in }") == [1])
        #expect(Self.systemSheets(in: "    // a .sheet(isPresented:) hangs") == [])
        #expect(Self.systemSheets(in: "view // not a .sheet( call") == [])
        #expect(Self.systemSheets(in: "FloatingSheet(below: 0) { card }") == [])
    }

    @Test("the scan refuses every other form a sheet or panel of the app's own can be presented in, and passes the system's")
    func theScanFindsEveryRefusedForm() {
        // Seen to fail (L1): one planted line for each refused form.
        let planted = [".fullScreenCover(isPresented: $open) { panel }",
                       ".inspector(isPresented: $open) { panel }",
                       "window.beginSheet(other) { _ in }",
                       "let panel = NSPanel(contentRect: .zero, styleMask: [], backing: .buffered, defer: false)",
                       ".sheet(item: $x) { _ in }"]
        #expect(planted.count == Self.refusedForms.count, "a refused form has no planted line")
        for line in planted {
            #expect(Self.systemSheets(in: "a\n" + line) == [2], "\(line) was not refused")
        }
        // The forms left to macOS pass, so the exemption is by form and visible.
        for form in Self.systemForms {
            #expect(Self.systemSheets(in: "x\(form)isPresented: $open) { list }") == [], "\(form) was refused")
        }
    }

    @Test("the scan finds a floating sheet with no escape, written any way, and passes one with")
    func theScanFindsASheetWithoutEscape() {
        // Seen to fail (L1): each way of writing a sheet with no Escape, and the
        // sheets with one it must pass.
        #expect(Self.sheetsWithoutEscape(in: "a\nFloatingSheet(below: 0) { card }") == [2])
        #expect(Self.sheetsWithoutEscape(in: "FloatingSheet(below: 0,\n  dim: .deep)\n{ Text(\"escape: no\") }") == [1])
        #expect(Self.sheetsWithoutEscape(in: "FloatingSheet(below: 0, escape: nil) { card }") == [1])
        #expect(Self.sheetsWithoutEscape(in: "FloatingSheet(below: 0, // escape: close\n) { card }") == [1])
        #expect(Self.sheetsWithoutEscape(in: "FloatingSheet(below: 0,\n  escape: close) { card }") == [])
        #expect(Self.sheetsWithoutEscape(in: "FloatingSheet(below: f(1), escape: busy ? nil : { close() }) { x }") == [])
        #expect(Self.sheetsWithoutEscape(in: "// FloatingSheet(below: 0) { card }") == [])
        #expect(Self.sheetsWithoutEscape(in: "FloatingSheet<EmptyView>.margin") == [])
    }

    @Test("the scan finds a floating sheet written with a generic argument, nested or spaced, and passes one with an escape")
    func theScanFindsAGenericSheetWithoutEscape() {
        // Seen to fail (L1) before the matcher read `<...>` (ovation#1041): the
        // generic spelling was never found, so it could leave out `escape:`.
        #expect(Self.sheetsWithoutEscape(in: "a\nFloatingSheet<SomeView>(below: 0) { card }") == [2])
        #expect(Self.sheetsWithoutEscape(in: "FloatingSheet<Group<Text>>(below: 0) { card }") == [1])
        #expect(Self.sheetsWithoutEscape(in: "FloatingSheet <Group<Pair<A, B>>> (below: 0) { card }") == [1])
        #expect(Self.sheetsWithoutEscape(in: "FloatingSheet<SomeView>(below: 0, escape: nil) { card }") == [1])
        #expect(Self.sheetsWithoutEscape(in: "FloatingSheet<SomeView>(below: 0,\n  escape: close) { card }") == [])
        #expect(Self.sheetsWithoutEscape(in: "FloatingSheet<Group<Text>>(below: 0, escape: close) { card }") == [])
        #expect(Self.sheetsWithoutEscape(in: "// FloatingSheet<SomeView>(below: 0) { card }") == [])
        #expect(Self.sheetsWithoutEscape(in: "FloatingSheet<SomeView>.margin") == [])
        #expect(Self.sheetCount(in: "FloatingSheet(a) FloatingSheet<V>(b) FloatingSheet<V>.margin // FloatingSheet(c)") == 2)
    }

    @Test("every floating sheet in the app names what Escape does")
    func everySheetHasAnEscape() throws {
        var refused: [String] = []
        var sheets = 0
        for source in try Self.appSources() where source.name != "Roster/FloatingSheet.swift" {
            sheets += Self.sheetCount(in: source.text)
            refused += Self.sheetsWithoutEscape(in: source.text).map { "\(source.name):\($0)" }
        }
        // The control (L98): the scan met the app's sheets, so an empty list of
        // refusals is a reading and not a scan that matched nothing.
        #expect(sheets >= 8, "the scan met \(sheets) floating sheets")
        #expect(refused.isEmpty,
                "a floating sheet with no escape does not close on Escape; give it one, as its Close does: \(refused)")
    }

    @Test("no sheet in the app is a system sheet hanging from the title bar")
    func noSystemSheets() throws {
        var hanging: [String] = []
        for source in try Self.appSources() {
            hanging += Self.systemSheets(in: source.text).map { "\(source.name):\($0)" }
        }
        #expect(hanging.isEmpty,
                "a sheet or panel presented this way hangs from the title bar (PRD 48a) and closes on Escape only while something in it has focus (ovation#1011); draw it with FloatingSheet: \(hanging)")
    }
}
