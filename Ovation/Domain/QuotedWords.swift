import Foundation

extension String {
    static let longestQuote = 300

    var quotedWords: String {
        let words = trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: ".")))
        return words.count > Self.longestQuote ? words.prefix(Self.longestQuote) + "\u{2026}" : words
    }
}
