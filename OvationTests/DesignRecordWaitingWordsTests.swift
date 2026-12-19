// The invoice list's design record draws every word the list can show in its
// action column, read from the same list the app reads (ovation#934). A word
// added to `InvoiceListPresenter.Action.all` fails here until a row in
// `docs/design/invoice-list.html` draws it.
import Foundation
import Testing

@Suite("The invoice list design record draws every waiting word")
struct DesignRecordWaitingWordsTests {

    /// Located from this file, never from the working directory.
    private static func record(_ file: StaticString = #filePath) throws -> String {
        let url = URL(fileURLWithPath: "\(file)")
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appending(path: "docs/design/invoice-list.html")
        return try String(contentsOf: url, encoding: .utf8)
    }

    /// The words the record's rows carry, as `act: "<word>"` in its fixture.
    /// A record with none is a refusal, never an empty set that every word misses
    /// for the wrong reason.
    private static func drawnWords() throws -> Set<String> {
        let text = try record()
        let pattern = try NSRegularExpression(pattern: #"\bact: "([^"]+)""#)
        let words = pattern.matches(in: text, range: NSRange(text.startIndex..., in: text)).compactMap {
            Range($0.range(at: 1), in: text).map { String(text[$0]) }
        }
        try #require(!words.isEmpty, "invoice-list.html no longer carries rows written as act: \"<word>\"")
        return Set(words)
    }

    @Test("every word the action column can show is drawn on a row of the record")
    func everyWordIsDrawn() throws {
        let drawn = try Self.drawnWords()
        let missing = InvoiceListPresenter.Action.all.filter { !drawn.contains($0) }
        #expect(missing.isEmpty, "Drawn nowhere in docs/design/invoice-list.html: \(missing)")
    }

    @Test("the record draws no action word the app does not have")
    func noWordIsInvented() throws {
        let invented = try Self.drawnWords().subtracting(InvoiceListPresenter.Action.all)
        #expect(invented.isEmpty, "Not one of the app's words: \(invented.sorted())")
    }
}
