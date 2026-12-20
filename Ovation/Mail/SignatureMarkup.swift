// ovation#1012. The signature Gmail holds, read into the lines, tables, words and
// pictures the review sheet draws.
//
// IT IS READ, NEVER RUN. The sheet draws this value with its own text and image
// views, so no web view or HTML engine ever sees the markup: a script in it is
// text nobody draws, and nothing in it can ask the network for anything. The only
// requests are the ones the load makes for the pictures this names, before the
// sheet draws them.
//
// WHAT IT KEEPS is what Gmail's signature editor writes: lines and blank lines,
// tables, bold, italic, underline, strike through, color, size, links and
// pictures. Anything else is read as plain words in the style around it.
import Foundation

struct SignatureMarkup: Equatable, Sendable {

    indirect enum Block: Equatable, Sendable {
        /// One line. No pieces is a blank line.
        case line([Piece])
        /// Rows of cells, each cell holding blocks of its own.
        case table([[[Block]]])
    }

    enum Piece: Equatable, Sendable {
        case words(String, Style)
        case picture(Picture)
    }

    struct Style: Equatable, Sendable {
        var bold = false
        var italic = false
        var underlined = false
        var struck = false
        var color: Shade?
        /// In points as Gmail would draw it, or nil for text nobody sized.
        var size: CGFloat?
        var isLink = false
    }

    /// A color as markup writes one: red, green and blue, a byte each, as 0xRRGGBB.
    struct Shade: Equatable, Sendable {
        var hex: UInt32
    }

    struct Picture: Equatable, Sendable {
        var source: String
        /// The size the markup asks for, in points, where it names one.
        var width: CGFloat?
        var height: CGFloat?
    }

    /// The size Gmail gives text nobody sized, which every other size is read against.
    static let unsizedText: CGFloat = 13

    var blocks: [Block]

    init(html: String) {
        var builder = Builder()
        for token in Tokens.read(Array(html)) { builder.take(token) }
        blocks = builder.finished()
    }

    /// Every picture named, once each, in the order they are drawn.
    var pictureSources: [String] {
        var seen: [String] = []
        func collect(_ blocks: [Block]) {
            for block in blocks {
                switch block {
                case .line(let pieces):
                    for case .picture(let picture) in pieces where !seen.contains(picture.source) {
                        seen.append(picture.source)
                    }
                case .table(let rows):
                    rows.forEach { $0.forEach(collect) }
                }
            }
        }
        collect(blocks)
        return seen
    }
}

// MARK: building

extension SignatureMarkup {

    private struct Builder {
        private struct Container {
            var blocks: [Block] = []
            var line: [Piece] = []
            var spaceOwed = false
        }
        private struct Table {
            var rows: [[[Block]]] = []
            var row: [[Block]]?
            var cellOpen = false
        }

        private var containers = [Container()]
        private var tables: [Table] = []
        private var style = Style()
        /// Each element still open, with the style to go back to when it closes.
        private var opened: [(name: String, before: Style)] = []

        private static let blocks: Set<String> = [
            "address", "article", "blockquote", "body", "caption", "center", "dd", "div", "dl", "dt",
            "figcaption", "figure", "footer", "h1", "h2", "h3", "h4", "h5", "h6", "header", "hr",
            "html", "li", "ol", "p", "pre", "section", "tbody", "tfoot", "thead", "ul",
        ]
        private static let neverClosed: Set<String> = ["br", "hr", "img", "input", "meta", "wbr"]
        private static let spacing: Set<Unicode.Scalar> = [" ", "\n", "\t", "\r"]

        mutating func take(_ token: Token) {
            switch token {
            case .text(let text): write(text)
            case .open(let name, let attributes): open(name, attributes)
            case .close(let name): close(name)
            }
        }

        mutating func finished() -> [Block] {
            while !tables.isEmpty { closeTable() }
            softBreak()
            return Self.trimmed(containers[0].blocks)
        }

        private mutating func open(_ name: String, _ attributes: [String: String]) {
            switch name {
            case "br": hardBreak()
            case "img":
                if let source = attributes["src"], !source.isEmpty {
                    let declared = Self.declarations(attributes["style"])
                    addPiece(.picture(Picture(
                        source: source,
                        width: Self.points(attributes["width"]) ?? Self.points(declared["width"]),
                        height: Self.points(attributes["height"]) ?? Self.points(declared["height"]))))
                }
            case "table":
                softBreak()
                tables.append(Table())
            case "tr":
                closeCell()
                closeRow()
                if !tables.isEmpty { tables[tables.count - 1].row = [] }
            case "td", "th":
                closeCell()
                guard !tables.isEmpty else { break }
                if tables[tables.count - 1].row == nil { tables[tables.count - 1].row = [] }
                tables[tables.count - 1].cellOpen = true
                containers.append(Container())
            default:
                if Self.blocks.contains(name) { softBreak() }
            }
            guard !Self.neverClosed.contains(name) else { return }
            opened.append((name, style))
            style = Self.styled(name, attributes, from: style)
        }

        private mutating func close(_ name: String) {
            switch name {
            case "table": closeTable()
            case "tr":
                closeCell()
                closeRow()
            case "td", "th": closeCell()
            default:
                if Self.blocks.contains(name) { softBreak() }
            }
            guard let index = opened.lastIndex(where: { $0.name == name }) else { return }
            style = opened[index].before
            opened.removeSubrange(index...)
        }

        // MARK: lines

        private mutating func write(_ text: String) {
            for character in text {
                // Spacing in the source is one space however much of it there is, and none
                // at the start of a line. A non breaking space is a character like any other.
                // Read by scalar because a Windows line break is one Character equal to neither
                // of its halves.
                if character.unicodeScalars.allSatisfy(Self.spacing.contains) {
                    containers[containers.count - 1].spaceOwed = !containers[containers.count - 1].line.isEmpty
                    continue
                }
                if containers[containers.count - 1].spaceOwed {
                    containers[containers.count - 1].spaceOwed = false
                    addWords(" ")
                }
                addWords(String(character))
            }
        }

        private mutating func addWords(_ words: String) {
            let top = containers.count - 1
            if case .words(let earlier, let earlierStyle)? = containers[top].line.last, earlierStyle == style {
                containers[top].line[containers[top].line.count - 1] = .words(earlier + words, style)
            } else {
                containers[top].line.append(.words(words, style))
            }
        }

        private mutating func addPiece(_ piece: Piece) {
            let top = containers.count - 1
            if containers[top].spaceOwed {
                containers[top].spaceOwed = false
                addWords(" ")
            }
            containers[top].line.append(piece)
        }

        /// Ends the line, drawn or not: a break on an empty line is a blank line.
        private mutating func hardBreak() {
            let top = containers.count - 1
            containers[top].blocks.append(.line(containers[top].line))
            containers[top].line = []
            containers[top].spaceOwed = false
        }

        /// Ends the line only where it holds something: a block that holds nothing takes no line.
        private mutating func softBreak() {
            if containers[containers.count - 1].line.isEmpty {
                containers[containers.count - 1].spaceOwed = false
            } else {
                hardBreak()
            }
        }

        // MARK: tables

        private mutating func closeCell() {
            guard let table = tables.last, table.cellOpen, containers.count > 1 else { return }
            softBreak()
            let cell = containers.removeLast()
            tables[tables.count - 1].row?.append(Self.trimmed(cell.blocks))
            tables[tables.count - 1].cellOpen = false
        }

        private mutating func closeRow() {
            guard let row = tables.last?.row else { return }
            if !row.isEmpty { tables[tables.count - 1].rows.append(row) }
            tables[tables.count - 1].row = nil
        }

        private mutating func closeTable() {
            guard !tables.isEmpty else { return }
            closeCell()
            closeRow()
            let table = tables.removeLast()
            if !table.rows.isEmpty { containers[containers.count - 1].blocks.append(.table(table.rows)) }
        }

        /// Without the blank lines at either end, which are spacing around the signature
        /// and not part of it.
        private static func trimmed(_ blocks: [Block]) -> [Block] {
            var kept = blocks[...]
            while kept.first == .line([]) { kept = kept.dropFirst() }
            while kept.last == .line([]) { kept = kept.dropLast() }
            return Array(kept)
        }

        // MARK: style

        private static func styled(_ name: String, _ attributes: [String: String], from before: Style) -> Style {
            var style = before
            switch name {
            case "b", "strong", "h1", "h2", "h3", "h4", "h5", "h6", "th": style.bold = true
            case "i", "em": style.italic = true
            case "u": style.underlined = true
            case "s", "strike", "del": style.struck = true
            case "a":
                if let address = attributes["href"], !address.isEmpty {
                    style.isLink = true
                    style.underlined = true
                }
            case "font":
                if let shade = Shade(attributes["color"]) { style.color = shade }
                if let size = fontSizes[attributes["size"] ?? ""] { style.size = size }
            default: break
            }
            let declared = declarations(attributes["style"])
            if let shade = Shade(declared["color"]) { style.color = shade }
            if let weight = declared["font-weight"] {
                if let number = Int(weight) {
                    style.bold = number >= 600
                } else if weight == "bold" || weight == "bolder" {
                    style.bold = true
                } else if weight == "normal" || weight == "lighter" {
                    style.bold = false
                }
            }
            if let slant = declared["font-style"] { style.italic = slant == "italic" || slant == "oblique" }
            if let lines = declared["text-decoration"] ?? declared["text-decoration-line"] {
                if lines.contains("none") {
                    style.underlined = false
                    style.struck = false
                }
                if lines.contains("underline") { style.underlined = true }
                if lines.contains("line-through") { style.struck = true }
            }
            if let sized = textSize(declared["font-size"], around: before.size ?? unsizedText) { style.size = sized }
            return style
        }

        /// The sizes of `<font size>`, which Gmail's editor writes for its four size choices.
        private static let fontSizes: [String: CGFloat] = [
            "1": 10, "2": 13, "3": 16, "4": 18, "5": 24, "6": 32, "7": 48,
        ]
        private static let namedSizes: [String: CGFloat] = [
            "xx-small": 9, "x-small": 10, "small": 13, "medium": 16, "large": 18, "x-large": 24,
            "xx-large": 32,
        ]

        private static func textSize(_ written: String?, around: CGFloat) -> CGFloat? {
            guard let written else { return nil }
            if let named = namedSizes[written] { return named }
            if written.hasSuffix("px") { return positive(written.dropLast(2)) }
            if written.hasSuffix("pt") { return positive(written.dropLast(2)).map { $0 * 4 / 3 } }
            if written.hasSuffix("em") { return positive(written.dropLast(2)).map { $0 * around } }
            if written.hasSuffix("%") { return positive(written.dropLast(1)).map { $0 / 100 * around } }
            return nil
        }

        private static func points(_ written: String?) -> CGFloat? {
            guard let written = written?.trimmingCharacters(in: .whitespaces).lowercased() else { return nil }
            return positive(written.hasSuffix("px") ? written.dropLast(2) : written[...])
        }

        /// A length as markup writes one, such as 12 or 12.5, and nil for anything
        /// else, a sign or an exponent included. Its digits are read whole and
        /// then placed, so a length is never more than the digits written.
        private static func positive(_ written: Substring) -> CGFloat? {
            let parts = written.trimmingCharacters(in: .whitespaces)
                .split(separator: ".", omittingEmptySubsequences: false)
            guard parts.count <= 2,
                  parts.allSatisfy({ $0.allSatisfy { $0.isASCII && $0.isNumber } }),
                  parts.contains(where: { !$0.isEmpty }),
                  let whole = Int(parts[0].isEmpty ? "0" : parts[0]) else { return nil }
            var length = CGFloat(whole)
            if parts.count == 2, !parts[1].isEmpty {
                let places = parts[1].prefix(6)
                guard let part = Int(places) else { return nil }
                length += CGFloat(part) / pow(10, CGFloat(places.count))
            }
            return length > 0 ? length : nil
        }

        /// A style attribute as its declarations, names and values in lower case.
        private static func declarations(_ style: String?) -> [String: String] {
            var declared: [String: String] = [:]
            for declaration in (style ?? "").split(separator: ";") {
                let parts = declaration.split(separator: ":", maxSplits: 1)
                guard parts.count == 2 else { continue }
                declared[parts[0].trimmingCharacters(in: .whitespaces).lowercased()] =
                    parts[1].trimmingCharacters(in: .whitespaces).lowercased()
            }
            return declared
        }
    }
}

extension SignatureMarkup.Shade {

    /// A color as markup writes one: `#rgb`, `#rrggbb`, `rgb(r, g, b)` or one of the
    /// sixteen names HTML began with. Nil for anything else, which is then drawn in
    /// the color around it.
    init?(_ written: String?) {
        guard let written = written?.trimmingCharacters(in: .whitespaces).lowercased(), !written.isEmpty else {
            return nil
        }
        if let named = Self.named[written] {
            self.init("#" + named)
            return
        }
        if written.hasPrefix("#") {
            var digits = String(written.dropFirst())
            if digits.count == 3 { digits = digits.map { "\($0)\($0)" }.joined() }
            guard digits.count == 6, let value = UInt32(digits, radix: 16) else { return nil }
            self.init(hex: value)
            return
        }
        guard written.hasPrefix("rgb("), written.hasSuffix(")") else { return nil }
        let parts = written.dropFirst(4).dropLast()
            .split(whereSeparator: { $0 == "," || $0 == " " })
            .map { UInt32($0) }
        guard parts.count == 3, let red = parts[0], let green = parts[1], let blue = parts[2],
              red <= 255, green <= 255, blue <= 255 else { return nil }
        self.init(hex: red << 16 | green << 8 | blue)
    }

    private static let named: [String: String] = [
        "black": "000000", "silver": "c0c0c0", "gray": "808080", "grey": "808080", "white": "ffffff",
        "maroon": "800000", "red": "ff0000", "purple": "800080", "fuchsia": "ff00ff",
        "green": "008000", "lime": "00ff00", "olive": "808000", "yellow": "ffff00",
        "navy": "000080", "blue": "0000ff", "teal": "008080", "aqua": "00ffff",
    ]
}

// MARK: reading the markup

extension SignatureMarkup {

    fileprivate enum Token: Equatable {
        /// Words between tags, with every character reference already the character it names.
        case text(String)
        case open(String, [String: String])
        case close(String)
    }

    /// One pass over the markup. Comments, declarations and the content of elements
    /// nothing draws are dropped here, so the builder never sees them.
    fileprivate enum Tokens {
        private static let undrawn: Set<String> = ["head", "script", "style", "title"]

        private static let named: [String: Character] = [
            "amp": "&", "lt": "<", "gt": ">", "quot": "\"", "apos": "'", "nbsp": "\u{00A0}",
            "middot": "\u{00B7}", "bull": "\u{2022}", "ndash": "\u{2013}", "mdash": "\u{2014}",
            "hellip": "\u{2026}", "copy": "\u{00A9}", "reg": "\u{00AE}", "trade": "\u{2122}",
            "lsquo": "\u{2018}", "rsquo": "\u{2019}", "ldquo": "\u{201C}", "rdquo": "\u{201D}",
        ]

        static func read(_ source: [Character]) -> [Token] {
            var tokens: [Token] = []
            var text = ""
            func flush() {
                if !text.isEmpty { tokens.append(.text(text)) }
                text = ""
            }
            var at = 0
            while at < source.count {
                switch source[at] {
                case "<":
                    if let end = endOfComment(source, at) ?? endOfDeclaration(source, at) {
                        at = end
                    } else if let tag = Tag(source, at) {
                        flush()
                        // Cut off before its closing bracket: nothing after it is content.
                        guard tag.closed else { return tokens }
                        if undrawn.contains(tag.name) {
                            at = tag.closing ? tag.end : endOfElement(tag.name, in: source, from: tag.end)
                        } else {
                            tokens.append(tag.closing ? .close(tag.name) : .open(tag.name, tag.attributes))
                            at = tag.end
                        }
                    } else {
                        text.append("<")
                        at += 1
                    }
                case "&":
                    if let (character, end) = entity(source, at) {
                        text.append(character)
                        at = end
                    } else {
                        text.append("&")
                        at += 1
                    }
                default:
                    text.append(source[at])
                    at += 1
                }
            }
            flush()
            return tokens
        }

        private static func endOfComment(_ source: [Character], _ at: Int) -> Int? {
            guard source[at...].starts(with: "<!--") else { return nil }
            var index = at + 4
            while index < source.count {
                if source[index...].starts(with: "-->") { return index + 3 }
                index += 1
            }
            return source.count
        }

        private static func endOfDeclaration(_ source: [Character], _ at: Int) -> Int? {
            guard at + 1 < source.count, source[at + 1] == "!" || source[at + 1] == "?" else { return nil }
            return source[at...].firstIndex(of: ">").map { $0 + 1 } ?? source.count
        }

        /// Past the closing tag of an element nothing draws, or the end when it never closes.
        private static func endOfElement(_ name: String, in source: [Character], from start: Int) -> Int {
            var index = start
            while index < source.count {
                if source[index] == "<", let tag = Tag(source, index), tag.closing, tag.name == name {
                    return tag.end
                }
                index += 1
            }
            return source.count
        }

        fileprivate static func entity(_ source: [Character], _ at: Int) -> (Character, Int)? {
            guard let semicolon = source[at...].prefix(12).firstIndex(of: ";") else { return nil }
            let name = String(source[(at + 1)..<semicolon])
            if let character = named[name] { return (character, semicolon + 1) }
            guard name.hasPrefix("#") else { return nil }
            let digits = name.dropFirst()
            let code = digits.lowercased().hasPrefix("x") ? UInt32(digits.dropFirst(), radix: 16) : UInt32(digits)
            guard let code, let scalar = Unicode.Scalar(code) else { return nil }
            return (Character(scalar), semicolon + 1)
        }
    }

    /// One tag, from its opening bracket.
    fileprivate struct Tag {
        var name = ""
        var closing = false
        var attributes: [String: String] = [:]
        /// The index after the tag, and whether its closing bracket was there to find.
        var end: Int
        var closed = false

        init?(_ source: [Character], _ start: Int) {
            var at = start + 1
            if at < source.count, source[at] == "/" {
                closing = true
                at += 1
            }
            guard at < source.count, source[at].isLetter, source[at].isASCII else { return nil }
            while at < source.count, source[at].isLetter || source[at].isNumber {
                name.append(contentsOf: source[at].lowercased())
                at += 1
            }
            end = source.count
            while at < source.count {
                let character = source[at]
                if character == ">" {
                    end = at + 1
                    closed = true
                    return
                }
                if character.isWhitespace || character == "/" {
                    at += 1
                    continue
                }
                at = readAttribute(source, at)
            }
        }

        /// Reads one attribute and answers where reading resumes.
        private mutating func readAttribute(_ source: [Character], _ start: Int) -> Int {
            var at = start
            var key = ""
            while at < source.count, !source[at].isWhitespace, !"=>/".contains(source[at]) {
                key.append(contentsOf: source[at].lowercased())
                at += 1
            }
            while at < source.count, source[at].isWhitespace { at += 1 }
            guard at < source.count, source[at] == "=" else {
                // Always past where it started, so the loop reading attributes ends.
                return max(at, start + 1)
            }
            at += 1
            while at < source.count, source[at].isWhitespace { at += 1 }
            var value: [Character] = []
            if at < source.count, source[at] == "\"" || source[at] == "'" {
                let quote = source[at]
                at += 1
                while at < source.count, source[at] != quote {
                    value.append(source[at])
                    at += 1
                }
                at += 1
            } else {
                while at < source.count, !source[at].isWhitespace, source[at] != ">" {
                    value.append(source[at])
                    at += 1
                }
            }
            if !key.isEmpty, attributes[key] == nil { attributes[key] = Tag.decoded(value) }
            return at
        }

        private static func decoded(_ value: [Character]) -> String {
            var out = ""
            var at = 0
            while at < value.count {
                if value[at] == "&", let (character, end) = Tokens.entity(value, at) {
                    out.append(character)
                    at = end
                } else {
                    out.append(value[at])
                    at += 1
                }
            }
            return out
        }
    }
}
