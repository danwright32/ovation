import Foundation

actor StandInGmail: GmailMailboxReading {

    struct Message: Sendable {
        var id: String
        var thread: String? = "thread-own"
        var labels: [String]? = ["SENT"]
        var at: Date?
        var to: [String]?
        var subject: String?
        var messageID: String?
        var pdf: String?
        var text = ""

        fileprivate var json: Data {
            var fields: [String: Any] = ["id": id]
            fields["threadId"] = thread
            fields["labelIds"] = labels
            fields["internalDate"] = at.map { String(Int64(($0.timeIntervalSince1970 * 1_000).rounded())) }
            let headers = [("To", to?.joined(separator: ", ")), ("Subject", subject), ("Message-ID", messageID)]
                .compactMap { name, value in value.map { ["name": name, "value": $0] } }
            if !headers.isEmpty { fields["payload"] = ["headers": headers] }
            return (try? JSONSerialization.data(withJSONObject: fields, options: .sortedKeys)) ?? Data()
        }

        fileprivate func isReturned(by query: Query) -> Bool {
            let folders = Set((labels ?? ["SENT"]).map { $0.lowercased() })
            return !folders.isDisjoint(with: query.folders)
                && query.pdf.map { wanted in pdf.map { Query.words(of: $0).contains(wanted) } ?? false } != false
                && query.after.map { after in at.map { $0 >= after } ?? true } != false
                && query.before.map { before in at.map { $0 < before } ?? true } != false
                && query.phrase.map { phrase in
                    [subject, pdf, text].compactMap { $0 }.contains { Query.words(of: $0).contains(phrase) }
                } != false
        }
    }

    fileprivate struct Query {
        var folders: Set<String> = []
        var pdf: [String]?
        var phrase: [String]?
        var after: Date?
        var before: Date?

        init(_ written: String) {
            func first(_ pattern: String) -> String? {
                written.range(of: pattern, options: .regularExpression).map { String(written[$0]) }
            }
            func moment(_ name: String) -> Date? {
                first(#"\b\#(name):[0-9]+"#).flatMap { TimeInterval($0.dropFirst(name.count + 1)) }
                    .map(Date.init(timeIntervalSince1970:))
            }
            for (term, label) in [("in:sent", "sent"), ("in:drafts", "draft")] where written.contains(term) {
                folders.insert(label)
            }
            pdf = first(#"filename:"[^"]*""#).map { Self.words(of: String($0.dropFirst("filename:".count))) }
            phrase = first(#"(^| )"[^"]*""#).map(Self.words(of:))
            after = moment("after")
            before = moment("before")
        }

        static func words(of text: String) -> [String] {
            text.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init)
        }
    }

    enum Trouble: Sendable {
        case searching(for: String, GmailReadFailure)
        case reading(String, GmailReadFailure)
        case returning(String, whenSearchedFor: String)
        case hiding(String, whenSearchedFor: String)
    }

    private let messages: [Message]
    private let troubles: [Trouble]
    private(set) var queries: [String] = []
    private(set) var messagesRead: [String] = []

    init(_ messages: [Message], troubles: [Trouble] = []) {
        self.messages = messages
        self.troubles = troubles
    }

    func search(_ query: String, maxResults: Int) async throws -> SentFolderSearchPage {
        queries.append(query)
        let read = Query(query)
        var added: Set<String> = []
        var hidden: Set<String> = []
        for trouble in troubles {
            switch trouble {
            case .searching(let part, let failure) where query.contains(part): throw failure
            case .returning(let id, let part) where query.contains(part): added.insert(id)
            case .hiding(let id, let part) where query.contains(part): hidden.insert(id)
            default: break
            }
        }
        let found = messages.filter { (added.contains($0.id) || $0.isReturned(by: read)) && !hidden.contains($0.id) }
            .sorted { ($0.at ?? .distantFuture, $0.id) > ($1.at ?? .distantFuture, $1.id) }
            .map(\.id)
        return SentFolderSearchPage(messageIDs: Array(found.prefix(maxResults)), hasMore: found.count > maxResults)
    }

    func message(_ id: String) async throws -> Data {
        messagesRead.append(id)
        for case .reading(id, let failure) in troubles { throw failure }
        guard let message = messages.first(where: { $0.id == id }) else { throw GmailReadFailure.answered(status: 404) }
        return message.json
    }
}

private extension [String] {
    func contains(_ phrase: [String]) -> Bool {
        guard !phrase.isEmpty, phrase.count <= count else { return false }
        return (0...(count - phrase.count)).contains { Array(self[$0..<($0 + phrase.count)]) == phrase }
    }
}
