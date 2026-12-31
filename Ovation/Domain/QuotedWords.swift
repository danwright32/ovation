import Foundation

extension String {
    static let longestQuote = 300

    var cutToQuote: String {
        count > Self.longestQuote ? prefix(Self.longestQuote) + "\u{2026}" : self
    }

    var quotedWords: String {
        trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: "."))).cutToQuote
    }
}
