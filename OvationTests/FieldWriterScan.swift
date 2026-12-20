import Foundation
import Testing

/// Finds where the app's source writes a stored field directly, and checks those
/// writes against the writers a claim names (ovation#1121).
///
/// A DIRECT WRITE is an assignment (`a.field = x`, `a?.field = x`, or a bare
/// `field = x` inside the type), each field of a tuple assigned on one line
/// (`(a.field, b.other) = (x, y)`), a `field.toggle()`, or `&a.field` passed in out.
/// Writes through a key path (`a[keyPath: \.field] = x`) or by name
/// (`setValue(_:forKey:)`) are not read: `writes(of:in:file:)` is where a pattern
/// for them would go.
///
/// A WRITE IS ATTRIBUTED TO THE INNERMOST `func` OR `init` WHOSE BODY IT SITS IN,
/// found by following braces outside comments and string literals. A closure
/// inside that body counts as the function's. A write in no function body (an
/// accessor such as `set` or `didSet`, a property's initializer closure, code at
/// file level) is attributed to none, so no claim can name it and it fails. A
/// declaration whose `{` is not on the line its parameters close on is read as
/// having no body, which fails its writes rather than passing them.
enum FieldWriterScan {

    /// One direct write: where it is, the function it is in, and the field written.
    struct Write: Hashable, CustomStringConvertible {
        /// The path under `Ovation/`.
        let file: String
        let line: Int
        let function: String?
        let field: String

        var writer: Writer {
            Writer(file: URL(fileURLWithPath: file).deletingPathExtension().lastPathComponent,
                   function: function ?? "")
        }

        var description: String { "\(file):\(line) in \(function ?? "no function")" }
    }

    /// A writer as a claim names it: the file, without its extension, and the
    /// function, written `File.function`.
    struct Writer: Hashable, CustomStringConvertible {
        let file: String
        let function: String
        var description: String { "\(file).\(function)" }
    }

    /// A field a reason says only certain writers write, and those writers.
    struct Claim {
        let entity: String
        let field: String
        /// The field itself and, for a relationship, its inverse, since setting
        /// either end sets both.
        let names: Set<String>
        let writers: Set<Writer>
    }

    /// Every writer a reason names, written in backticks as `File.function`.
    static func writersNamed(in reason: String) -> Set<Writer> {
        let pattern = try! NSRegularExpression(pattern: "`([A-Za-z_][A-Za-z0-9_+]*)\\.([A-Za-z_][A-Za-z0-9_]*)`")
        let range = NSRange(reason.startIndex..., in: reason)
        return Set(pattern.matches(in: reason, range: range).compactMap { match in
            guard let file = Range(match.range(at: 1), in: reason),
                  let function = Range(match.range(at: 2), in: reason) else { return nil }
            return Writer(file: String(reason[file]), function: String(reason[function]))
        })
    }

    /// Every direct write in `text` to any of `names`, the file's path under
    /// `Ovation/` given as `file`.
    static func writes(of names: Set<String>, in text: String, file: String) -> [Write] {
        let patterns = names.sorted().map { name in
            let field = NSRegularExpression.escapedPattern(for: name)
            return (name, [
                try! NSRegularExpression(pattern: "(?<![A-Za-z0-9_$])\(field)\\s*=(?!=)"),
                try! NSRegularExpression(pattern: "(?<![A-Za-z0-9_$])\(field)\\s*\\.toggle\\s*\\("),
                try! NSRegularExpression(pattern: "&[A-Za-z0-9_$.\\[\\]?!]*(?<![A-Za-z0-9_$])\(field)(?![A-Za-z0-9_$])"),
                try! NSRegularExpression(pattern: "(?<![A-Za-z0-9_$])\(field)\\s*(?:,[^=]*)?\\)\\s*=(?!=)"),
            ])
        }
        // One entry per open brace: the function whose body it opens, or nil for any
        // other brace (a type, an accessor, a closure, a statement's block).
        var braces: [String?] = []
        var pending: String?
        var parens = 0
        var found: [Write] = []
        for (index, line) in codeOnly(text).components(separatedBy: "\n").enumerated() {
            let range = NSRange(line.startIndex..., in: line)
            var declarations: [Int: String] = [:]
            for match in functionDeclaration.matches(in: line, range: range) {
                for group in [1, 2] {
                    if let name = Range(match.range(at: group), in: line) {
                        declarations[match.range.location] = String(line[name])
                    }
                }
            }
            var onLine: [(column: Int, field: String)] = []
            for (name, expressions) in patterns {
                for expression in expressions {
                    for match in expression.matches(in: line, range: range) {
                        guard let at = Range(match.range, in: line),
                              !declares(line[..<at.lowerBound]) else { continue }
                        onLine.append((match.range.location, name))
                    }
                }
            }
            onLine.sort { $0.column < $1.column }
            var next = onLine[...]
            // Columns are UTF-16 offsets, which is what the matches report.
            for (column, unit) in line.utf16.enumerated() {
                while let write = next.first, write.column <= column {
                    found.append(Write(file: file, line: index + 1, function: Self.enclosing(braces), field: write.field))
                    next.removeFirst()
                }
                if let name = declarations[column] { pending = name }
                switch unit {
                case 0x7B: braces.append(pending); pending = nil
                case 0x7D: _ = braces.popLast()
                case 0x28: parens += 1
                case 0x29: parens = max(0, parens - 1)
                default: break
                }
            }
            for write in next {
                found.append(Write(file: file, line: index + 1, function: Self.enclosing(braces), field: write.field))
            }
            // A declaration whose line ends outside its parameters with no body
            // opened (a protocol's requirement) names nothing that follows.
            if parens == 0 { pending = nil }
        }
        return found
    }

    /// The innermost function body among the open braces, or nil outside every one.
    private static func enclosing(_ braces: [String?]) -> String? {
        braces.last { $0 != nil } ?? nil
    }

    /// Whether the text before a match ends in the keyword that makes it a new
    /// name rather than a write to the field (`let`, `var`, `case`).
    private static func declares(_ before: Substring) -> Bool {
        let words = before.split(whereSeparator: { !($0.isLetter || $0.isNumber || $0 == "_") })
        guard let last = words.last, before.last?.isWhitespace == true else { return false }
        return ["let", "var", "case"].contains(String(last))
    }

    private static let functionDeclaration = try! NSRegularExpression(
        pattern: "(?<![A-Za-z0-9_$.])(?:func\\s+([A-Za-z_][A-Za-z0-9_]*)|(init)\\s*[?!]?\\s*[(<])")

    /// The text with every comment and the inside of every string literal blanked
    /// to spaces, the quotes and newlines kept so columns and line numbers hold. A
    /// single line string ends at its line; a `"""` string runs to the next `"""`.
    private static func codeOnly(_ text: String) -> String {
        var out = String.UnicodeScalarView()
        var inBlock = false
        var inString = false
        var inMultiline = false
        var inLineComment = false
        var characters = Array(text.unicodeScalars)[...]
        func opensThree(_ first: Unicode.Scalar) -> Bool {
            first == "\"" && characters.prefix(2).elementsEqual(["\"", "\""])
        }
        while let character = characters.popFirst() {
            let next = characters.first
            if inMultiline {
                if opensThree(character) {
                    inMultiline = false
                    characters.removeFirst(2)
                    out.append(contentsOf: "\"\"\"".unicodeScalars)
                } else if character == "\\", let escaped = next {
                    characters.removeFirst()
                    out.append(" ")
                    out.append(escaped == "\n" ? "\n" : " ")
                } else {
                    out.append(character == "\n" ? "\n" : " ")
                }
            } else if character == "\n" {
                inString = false
                inLineComment = false
                out.append(character)
            } else if inLineComment {
                out.append(" ")
            } else if inBlock {
                if character == "*", next == "/" {
                    inBlock = false
                    characters.removeFirst()
                    out.append(contentsOf: "  ".unicodeScalars)
                } else {
                    out.append(" ")
                }
            } else if inString {
                if character == "\\", let escaped = next, escaped != "\n" {
                    characters.removeFirst()
                    out.append(contentsOf: "  ".unicodeScalars)
                } else if character == "\"" {
                    inString = false
                    out.append(character)
                } else {
                    out.append(" ")
                }
            } else if opensThree(character) {
                inMultiline = true
                characters.removeFirst(2)
                out.append(contentsOf: "\"\"\"".unicodeScalars)
            } else if character == "/", next == "/" {
                inLineComment = true
                out.append(" ")
            } else if character == "/", next == "*" {
                inBlock = true
                characters.removeFirst()
                out.append(contentsOf: "  ".unicodeScalars)
            } else {
                if character == "\"" { inString = true }
                out.append(character)
            }
        }
        return String(out)
    }

    /// What is wrong with each claim against these sources, one sentence each, or
    /// nothing. A claim whose field has no write at all is wrong too, because a
    /// scan that found nothing proves nothing.
    static func problems(with claims: [Claim], in sources: [(name: String, text: String)]) -> [String] {
        // One pass over each file for every name, and none over a file that never
        // spells one.
        let names = claims.reduce(into: Set<String>()) { $0.formUnion($1.names) }
        let everyWrite = sources
            .filter { source in names.contains { source.text.contains($0) } }
            .flatMap { writes(of: names, in: $0.text, file: $0.name) }
        var problems: [String] = []
        for claim in claims {
            let label = "\(claim.entity).\(claim.field)"
            let writes = everyWrite.filter { claim.names.contains($0.field) }
            guard !writes.isEmpty else {
                problems.append("\(label): no direct write to \(claim.names.sorted()) was found, so the scan "
                                + "cannot have read the writers its reason names")
                continue
            }
            for write in writes where !claim.writers.contains(write.writer) {
                problems.append("\(label): \(write.field) is written at \(write), a writer its reason does not name")
            }
            let seen = Set(writes.map(\.writer))
            for named in claim.writers.subtracting(seen).map(\.description).sorted() {
                problems.append("\(label): its reason names `\(named)`, which no longer writes it")
            }
        }
        return problems
    }

    /// Every Swift file the app is built from, by its path under `Ovation/`.
    static func appSources(_ file: StaticString = #filePath) throws -> [(name: String, text: String)] {
        let root = URL(fileURLWithPath: "\(file)").deletingLastPathComponent().deletingLastPathComponent()
            .appending(path: "Ovation")
        var found: [(String, String)] = []
        let walker = FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil)
        while let url = walker?.nextObject() as? URL {
            guard url.pathExtension == "swift" else { continue }
            found.append((String(url.path.dropFirst(root.path.count + 1)), try String(contentsOf: url, encoding: .utf8)))
        }
        return found
    }
}

struct FieldWriterScanTests {

    private static func lines(_ writes: [FieldWriterScan.Write]) -> [Int] { writes.map(\.line) }

    @Test("an assignment through a dot, an optional chain or a subscript is a write, named by its line")
    func amemberAssignmentIsAWrite() {
        let text = """
        func cancel() {
            invoice.replacedBy = draft
            copies[shoot.id]?.bookedStartsAt = shoot.bookedStartsAt
            self.replaces=nil
        }
        """
        let writes = FieldWriterScan.writes(of: ["replacedBy", "bookedStartsAt", "replaces"], in: text, file: "Domain/X.swift")
        #expect(Self.lines(writes) == [2, 3, 4])
        #expect(writes.map(\.field) == ["replacedBy", "bookedStartsAt", "replaces"])
        #expect(writes.allSatisfy { $0.function == "cancel" })
    }

    @Test("a bare assignment, a toggle and an in out pass are writes")
    func abareAssignmentIsAWrite() {
        let text = """
        init(flag: Bool) {
            notSentIsDansAnswer = flag
        }
        private func flip() {
            if notSentIsDansAnswer { notSentIsDansAnswer = false }
            notSentIsDansAnswer.toggle()
            change(&invoice.notSentIsDansAnswer)
        }
        """
        let writes = FieldWriterScan.writes(of: ["notSentIsDansAnswer"], in: text, file: "Domain/Invoice.swift")
        #expect(Self.lines(writes) == [2, 5, 6, 7])
        #expect(writes.map(\.function) == ["init", "flip", "flip", "flip"])
        #expect(writes.first?.writer == FieldWriterScan.Writer(file: "Invoice", function: "init"))
    }

    @Test("each field a tuple assignment writes is a write, and a tuple compared is not")
    func atupleAssignmentWritesEachField() {
        let text = """
        func swap() {
            (invoice.replacedBy, draft.replaces) = (draft, invoice)
            if (invoice.replacedBy, draft.replaces) == (nil, nil) { return }
            use(invoice.replacedBy, draft.replaces)
        }
        """
        let writes = FieldWriterScan.writes(of: ["replaces", "replacedBy"], in: text, file: "Domain/X.swift")
        #expect(writes.map(\.field) == ["replacedBy", "replaces"])
        #expect(Self.lines(writes) == [2, 2])
    }

    @Test("a read, a comparison, a declaration, a label, a local of the same name and a comment are not writes")
    func aReadIsNotAWrite() {
        let text = """
        func look() {
            if let replaced = invoice.replaces { use(replaced) }
            let replaces = replacing.map { "It replaces \\($0)" }
            var replacedBy: Invoice? = nil
            guard invoice.replacedBy == nil, a.replaces != b else { return }
            make(replacedBy: replacement[id])
            // invoice.replacedBy = draft
            /* invoice.replaces = draft */
            let flag = invoice.notSentIsDansAnswer
        }
        """
        let names: Set<String> = ["replaces", "replacedBy", "notSentIsDansAnswer"]
        #expect(FieldWriterScan.writes(of: names, in: text, file: "Domain/X.swift").isEmpty)
    }

    @Test("a write is put in the function whose body it sits in, never one named in a comment, and in none outside every body")
    func awriteIsPutInItsFunction() {
        let text = """
        let early = { invoice.replacedBy = nil }
        func first() {}
        /// Unlike func second(), this one writes.
        func third() {
            // func fourth() is not here
            invoice.replacedBy = draft
        }
        """
        let writes = FieldWriterScan.writes(of: ["replacedBy"], in: text, file: "Domain/X.swift")
        #expect(writes.map(\.function) == [nil, "third"])
    }

    @Test("a write in a computed property's setter after a function is in no function")
    func asetterIsInNoFunction() {
        let text = """
        struct Holder {
            func first() {
                count = 1
            }
            var thing: Invoice? {
                get { nil }
                set { invoice.replacedBy = newValue }
            }
        }
        """
        #expect(FieldWriterScan.writes(of: ["replacedBy"], in: text, file: "Domain/X.swift").map(\.function) == [nil])
    }

    @Test("a write in a didSet after a function is in no function")
    func adidSetIsInNoFunction() {
        let text = """
        final class Holder {
            func first() {}
            var flag = false {
                didSet { invoice.replacedBy = nil }
            }
        }
        """
        #expect(FieldWriterScan.writes(of: ["replacedBy"], in: text, file: "Domain/X.swift").map(\.function) == [nil])
    }

    @Test("a write in a property's initializer closure after an init is in no function")
    func aninitializerClosureIsInNoFunction() {
        let text = """
        final class Holder {
            init() {}
            lazy var made: Invoice = {
                let draft = Invoice()
                draft.replaces = original
                return draft
            }()
        }
        """
        #expect(FieldWriterScan.writes(of: ["replaces"], in: text, file: "Domain/X.swift").map(\.function) == [nil])
    }

    @Test("a write after a function's closing brace is not in that function")
    func awriteAfterAFunctionIsNotInIt() {
        let text = """
        func redraft() {
            invoice.replacedBy = draft
        }
        let after: Void = { invoice.replacedBy = nil }()
        """
        #expect(FieldWriterScan.writes(of: ["replacedBy"], in: text, file: "Domain/X.swift").map(\.function)
                == ["redraft", nil])
    }

    @Test("a write in a closure nested in a function is in that function")
    func anestedClosureIsInItsFunction() {
        let text = """
        func redraft() {
            copies.forEach { copy in
                context.perform {
                    copy.bookedStartsAt = start
                }
            }
            let later = { invoice.replacedBy = draft }
        }
        """
        #expect(FieldWriterScan.writes(of: ["bookedStartsAt", "replacedBy"], in: text, file: "Domain/X.swift")
                .map(\.function) == ["redraft", "redraft"])
    }

    @Test("a brace in a string or a comment does not end a function, and a signature may span lines")
    func abraceInAStringDoesNotEndAFunction() {
        let text = """
        func redraft(of invoice: Invoice,
                     on day: BusinessDate) -> Invoice {
            let note = "closing } inside a string"
            // a } in a comment
            let page = \"\"\"
            }
            \"\"\"
            invoice.replacedBy = draft
        }
        """
        #expect(FieldWriterScan.writes(of: ["replacedBy"], in: text, file: "Domain/X.swift").map(\.function)
                == ["redraft"])
    }

    @Test("a function declared with no body, as a protocol does, names nothing after it")
    func abodilessDeclarationNamesNothing() {
        let text = """
        protocol Writes {
            func write()
        }
        let later: Void = { invoice.replacedBy = draft }()
        """
        #expect(FieldWriterScan.writes(of: ["replacedBy"], in: text, file: "Domain/X.swift").map(\.function) == [nil])
    }

    @Test("the writers a reason names are read from its backticks, and a bare field name is not one")
    func areasonNamesItsWriters() {
        let reason = "set by `InvoiceCloser.redraft` or `BookingDrafter.draft`, never through `replacedBy`"
        #expect(FieldWriterScan.writersNamed(in: reason)
                == [.init(file: "InvoiceCloser", function: "redraft"), .init(file: "BookingDrafter", function: "draft")])
    }

    private static let claim = FieldWriterScan.Claim(
        entity: "Invoice", field: "replaces", names: ["replaces", "replacedBy"],
        writers: [.init(file: "InvoiceCloser", function: "redraft")])

    @Test("a write by a writer the claim does not name is a problem naming its file and line")
    func anunnamedWriterIsAProblem() {
        let sources = [(name: "Domain/InvoiceCloser.swift", text: "func redraft() {\n    invoice.replacedBy = draft\n}"),
                       (name: "Import/Planted.swift", text: "func plant() {\n\n    draft.replaces = invoice\n}")]
        let problems = FieldWriterScan.problems(with: [Self.claim], in: sources)
        #expect(problems.count == 1)
        #expect(problems.first?.contains("Import/Planted.swift:3") == true, "\(problems)")
    }

    @Test("a claim whose field nothing writes is a problem, so a scan that read nothing cannot pass")
    func nowriteAtAllIsAProblem() {
        let problems = FieldWriterScan.problems(with: [Self.claim], in: [(name: "Domain/Other.swift", text: "func f() {}")])
        #expect(problems.count >= 1)
        #expect(FieldWriterScan.problems(with: [Self.claim], in: []).count >= 1)
    }

    @Test("a writer a claim names that no longer writes the field is a problem")
    func anamedWriterThatStoppedIsAProblem() {
        let claim = FieldWriterScan.Claim(
            entity: "Invoice", field: "replaces", names: ["replaces", "replacedBy"],
            writers: [.init(file: "InvoiceCloser", function: "redraft"), .init(file: "InvoiceCloser", function: "gone")])
        let sources = [(name: "Domain/InvoiceCloser.swift", text: "func redraft() {\n    invoice.replacedBy = draft\n}")]
        let problems = FieldWriterScan.problems(with: [claim], in: sources)
        #expect(problems.count == 1)
        #expect(problems.first?.contains("InvoiceCloser.gone") == true, "\(problems)")
    }

    @Test("the scan reads the app's sources")
    func theScanReadsTheSources() throws {
        let sources = try FieldWriterScan.appSources()
        #expect(sources.count > 50)
        #expect(sources.contains { $0.name == "Domain/Invoice.swift" })
    }
}
