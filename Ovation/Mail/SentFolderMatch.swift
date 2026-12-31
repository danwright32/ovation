import BackstageGoogle
import Foundation

protocol GmailMailboxReading: Sendable {
    func search(_ query: String, maxResults: Int) async throws -> SentFolderSearchPage
    func message(_ id: String) async throws -> Data
}

struct RecordedGmailIDs: Equatable, Sendable {
    let ids: Set<String>

    init(_ held: [String?]) {
        ids = Set(held.compactMap { $0 }.filter { !$0.isEmpty })
    }

    static let none = RecordedGmailIDs([])

    func isRecorded(_ found: String?) -> Bool {
        guard let found else { return false }
        return ids.contains(found)
    }
}

struct SentFolderSearchPage: Equatable, Sendable {
    let messageIDs: [String]
    let hasMore: Bool
}

enum GmailReadFailure: Error, Equatable, Sendable {
    case unreachable
    case answered(status: Int)
    case unreadable
}

enum SentSubject {
    static func invoice(_ number: Int64, shoots: [String]) -> String {
        "Invoice \(number)" + naming(shoots)
    }

    static func corrected(_ number: Int64, shoots: [String]) -> String {
        "Corrected invoice \(number)" + naming(shoots)
    }

    static func reply(to subject: String) -> String { "Re: " + subject }
    static func reminder(_ invoiceSubject: String) -> String { "Reminder: " + invoiceSubject }
    static func copy(_ invoiceSubject: String) -> String { "Copy: " + invoiceSubject }

    static func isInvoice(_ number: Int64, shootsInAnyOrder shoots: [String], _ subject: String) -> Bool {
        guard let theirs = names(in: subject, invoice: number) else { return false }
        return theirs == names(in: invoice(number, shoots: shoots), invoice: number)
    }

    static func names(in subject: String, invoice number: Int64) -> [String]? {
        let plain = invoice(number, shoots: [])
        if subject == plain { return [] }
        guard subject.hasPrefix(plain + beforeTheShoots) else { return nil }
        return subject.dropFirst(plain.count + beforeTheShoots.count).components(separatedBy: betweenShoots).sorted()
    }

    private static let beforeTheShoots = ", "
    private static let betweenShoots = " and "

    private static func naming(_ shoots: [String]) -> String {
        let named = shoots.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        return named.isEmpty ? "" : beforeTheShoots + named.joined(separator: betweenShoots)
    }
}

struct SentMailToFind: Equatable, Sendable {
    enum Subject: Equatable, Sendable {
        case asSent(String)
        case naming(shootsKept: [String])
        case notKept(shootsNow: [String])

        func isIt(_ found: String?, invoice number: Int64) -> Bool {
            guard let found else { return false }
            switch self {
            case .asSent(let subject): return found == subject
            case .naming(let shoots), .notKept(let shoots):
                return SentSubject.isInvoice(number, shootsInAnyOrder: shoots, found)
            }
        }

        func couldBeIt(_ found: String?, invoice number: Int64) -> Bool {
            guard case .notKept = self, let found else { return isIt(found, invoice: number) }
            return SentSubject.names(in: found, invoice: number) != nil
        }
    }

    let kind: SentMatchKind
    let send: UUID
    let number: Int64
    let subject: Subject
    let recipients: Set<String>
    let begunAt: Date
    let threadAskedFor: String?
    let messageIDsRecorded: Set<String>
    let unidentifiedNearby: Bool
    let recordedGmailIDs: RecordedGmailIDs

    func isIt(_ found: SentMailFound) -> Bool {
        subject.isIt(found.subject, invoice: number) && fitsButForTheSubject(found)
    }

    func couldBeIt(_ found: SentMailFound) -> Bool {
        subject.couldBeIt(found.subject, invoice: number) && fitsButForTheSubject(found)
    }

    private func fitsButForTheSubject(_ found: SentMailFound) -> Bool {
        !recordedGmailIDs.isRecorded(found.gmailMessageID)
            && found.messageID.map(messageIDsRecorded.contains) != true
            && found.recipients == recipients
            && SentFolderMatch.window(from: begunAt).contains(found.at)
            && (threadAskedFor == nil || found.threadID == threadAskedFor)
    }
}

struct SentMailFound: Equatable, Sendable {
    let gmailMessageID: String
    let at: Date
    let threadID: String?
    let messageID: String?
    let subject: String?
    let recipients: Set<String>
}

enum SentMailDoubt: String, Equatable, Sendable, CaseIterable {
    case unidentifiedNearby = "a message of this invoice that went near then has no Message-ID to tell it apart"
    case moreThanOneLookReads = "more messages matched than one look reads"
    case noLabels = "a message came back without its labels"
    case noMoment = "a sent message carries no moment"
    case noRecipient = "a sent message carries no recipient that can be read"
    case subjectNotKept = "a message names other shoots than the invoice does now, and what the send named was not kept"
    case severalCouldBeIt = "more than one message could be it"

    var cameFromReadingGmail: Bool { self != .unidentifiedNearby }
}

enum SentMailVerdict: Equatable, Sendable {
    case found(SentMailFound, weighedAgainst: Set<UUID>)
    case sharedWithAnotherSend(SentMailFound)
    case notInSent
    case cannotTell(SentMailDoubt)
    case gmailCouldNotBeRead(status: Int?)
    case mailboxUnreachable

    var showsAMessage: Bool {
        switch self {
        case .found, .sharedWithAnotherSend: return true
        case .notInSent, .cannotTell, .gmailCouldNotBeRead, .mailboxUnreachable: return false
        }
    }

    var weighedAgainst: Set<UUID> {
        guard case .found(_, let weighed) = self else { return [] }
        return weighed
    }
}

enum SentMailReading: Equatable, Sendable {
    case matches([SentMailFound])
    case stopped(SentMailVerdict)

    var gmailAnswered: Bool {
        switch self {
        case .matches: return true
        case .stopped(.mailboxUnreachable), .stopped(.gmailCouldNotBeRead): return false
        case .stopped(.cannotTell(let doubt)): return doubt.cameFromReadingGmail
        case .stopped: return true
        }
    }
}

enum SentFolderMatch {

    static let candidatesRead = 10
    static let sendUnderWayAtMost: TimeInterval = 600
    static let recipientHeaders = ["To", "Cc", "Bcc"]

    static func attachmentName(for number: Int64) -> String { "Invoice \(number).pdf" }

    static func window(from begun: Date) -> ClosedRange<Date> {
        let openingSecond = Date(timeIntervalSince1970: begun.timeIntervalSince1970.rounded(.down))
        return openingSecond...begun.addingTimeInterval(sendUnderWayAtMost)
    }

    static func query(for mail: SentMailToFind) -> String {
        let after = Int64(mail.begunAt.addingTimeInterval(-sendUnderWayAtMost).timeIntervalSince1970)
        let before = Int64(mail.begunAt.addingTimeInterval(2 * sendUnderWayAtMost).timeIntervalSince1970)
        return #"in:sent filename:"\#(attachmentName(for: mail.number))" after:\#(after) before:\#(before)"#
    }

    static func read(_ mail: SentMailToFind, from mailbox: any GmailMailboxReading) async -> SentMailReading {
        if mail.unidentifiedNearby { return .stopped(.cannotTell(.unidentifiedNearby)) }
        do {
            let page = try await mailbox.search(query(for: mail), maxResults: candidatesRead)
            if page.hasMore { return .stopped(.cannotTell(.moreThanOneLookReads)) }
            var matches: [SentMailFound] = []
            for id in page.messageIDs where !mail.recordedGmailIDs.isRecorded(id) {
                switch sent(id, in: try await mailbox.message(id)) {
                case .failure(let doubt): return .stopped(doubt.verdict)
                case .success(let found): if let found, mail.couldBeIt(found) { matches.append(found) }
                }
            }
            guard matches.allSatisfy(mail.isIt) else { return .stopped(.cannotTell(.subjectNotKept)) }
            return .matches(matches)
        } catch GmailReadFailure.unreachable {
            return .stopped(.mailboxUnreachable)
        } catch GmailReadFailure.answered(let status) {
            return .stopped(.gmailCouldNotBeRead(status: status))
        } catch {
            return .stopped(.gmailCouldNotBeRead(status: nil))
        }
    }

    static func verdicts(for readings: [(SentMailToFind, SentMailReading)]) -> [SentMailVerdict] {
        var choices: [[SentMailFound]] = []
        var whose: [Int] = []
        for (index, (_, reading)) in readings.enumerated() {
            guard case .matches(let matches) = reading else { continue }
            var seen = Set<String>()
            choices.append(matches.filter { seen.insert($0.gmailMessageID).inserted })
            whose.append(index)
        }
        let ids = choices.map { $0.map(\.gmailMessageID) }
        let largest = largestPairing(ids)
        var decided: [Int: SentMailVerdict] = [:]
        for (place, matches) in choices.enumerated() {
            let forced = matches.first { match in
                var without = ids
                without[place].removeAll { $0 == match.gmailMessageID }
                return largestPairing(without) < largest
            }
            if let forced {
                let weighed = ids.indices.filter { ids[$0].contains(forced.gmailMessageID) }
                    .map { readings[whose[$0]].0.send }
                decided[whose[place]] = .found(forced, weighedAgainst: Set(weighed))
            } else if matches.isEmpty {
                decided[whose[place]] = .notInSent
            } else if let shared = matches.filter({ match in
                ids.indices.contains { $0 != place && ids[$0].contains(match.gmailMessageID) }
            }).min(by: { ($0.at, $0.gmailMessageID) < ($1.at, $1.gmailMessageID) }) {
                decided[whose[place]] = .sharedWithAnotherSend(shared)
            } else {
                decided[whose[place]] = .cannotTell(.severalCouldBeIt)
            }
        }
        return readings.enumerated().map { index, pair in
            if case .stopped(let verdict) = pair.1 { return verdict }
            return decided[index] ?? .notInSent
        }
    }

    static func largestPairing(_ choices: [[String]]) -> Int {
        var holder: [String: Int] = [:]
        func pair(_ row: Int, _ tried: inout Set<String>) -> Bool {
            for message in choices[row] where tried.insert(message).inserted {
                guard let other = holder[message] else {
                    holder[message] = row
                    return true
                }
                if pair(other, &tried) {
                    holder[message] = row
                    return true
                }
            }
            return false
        }
        var size = 0
        for row in choices.indices {
            var tried = Set<String>()
            if pair(row, &tried) { size += 1 }
        }
        return size
    }

    enum CannotBeRead: Error {
        case unreadable
        case doubt(SentMailDoubt)

        var verdict: SentMailVerdict {
            switch self {
            case .unreadable: return .gmailCouldNotBeRead(status: nil)
            case .doubt(let doubt): return .cannotTell(doubt)
            }
        }
    }

    static func sent(_ id: String, in answer: Data) -> Result<SentMailFound?, CannotBeRead> {
        guard let message = (try? JSONSerialization.jsonObject(with: answer)) as? [String: Any] else {
            return .failure(.unreadable)
        }
        guard GmailSentStatus.labelIds(of: message) != nil else { return .failure(.doubt(.noLabels)) }
        guard GmailSentStatus.wasSentByUser(message) else { return .success(nil) }
        guard let at = moment(of: message) else { return .failure(.doubt(.noMoment)) }
        guard let recipients = recipients(of: message) else { return .failure(.doubt(.noRecipient)) }
        return .success(SentMailFound(
            gmailMessageID: id, at: at, threadID: nonEmpty(message["threadId"] as? String),
            messageID: nonEmpty(header("Message-ID", of: message)), subject: header("Subject", of: message),
            recipients: ClientAddresses(fields: recipients).own))
    }

    static func identity(in answer: Data) throws -> SentMailIdentity {
        guard let message = (try? JSONSerialization.jsonObject(with: answer)) as? [String: Any] else {
            throw GmailReadFailure.unreadable
        }
        return SentMailIdentity(threadID: nonEmpty(message["threadId"] as? String),
                                messageID: nonEmpty(header("Message-ID", of: message)))
    }

    static func recipients(of message: [String: Any]) -> [String]? {
        let wanted = Set(recipientHeaders.map { $0.lowercased() })
        let found = headers(of: message).filter { wanted.contains($0.name.lowercased()) }
            .flatMap { addresses(inHeader: $0.value) }
        return found.isEmpty ? nil : found
    }

    static func addresses(inHeader value: String) -> [String] {
        let part = #"[^\s<>,;:"()\[\]]+"#
        guard let pattern = try? NSRegularExpression(pattern: part + "@" + part) else { return [] }
        let whole = NSRange(value.startIndex..., in: value)
        return pattern.matches(in: value, range: whole)
            .compactMap { Range($0.range, in: value).map { String(value[$0]) } }
    }

    static func header(_ name: String, of message: [String: Any]) -> String? {
        headers(of: message).first { $0.name.lowercased() == name.lowercased() }?.value
    }

    static func moment(of message: [String: Any]) -> Date? {
        let millis: Int64?
        switch message["internalDate"] {
        case let text as String: millis = Int64(text)
        case let number as NSNumber: millis = number.int64Value
        default: millis = nil
        }
        guard let millis, millis > 0 else { return nil }
        return Date(timeIntervalSince1970: TimeInterval(millis) / 1000)
    }

    private static func headers(of message: [String: Any]) -> [(name: String, value: String)] {
        guard let payload = message["payload"] as? [String: Any],
              let headers = payload["headers"] as? [[String: Any]] else { return [] }
        return headers.compactMap { header in
            guard let name = header["name"] as? String, let value = header["value"] as? String else { return nil }
            return (name, value)
        }
    }

    private static func nonEmpty(_ value: String?) -> String? {
        let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines)
        return (trimmed ?? "").isEmpty ? nil : trimmed
    }
}

struct SentMailIdentity: Equatable, Sendable {
    let threadID: String?
    let messageID: String?
}

enum BoundedReads {
    static let wholeRequestLimit: TimeInterval = 30
    static let session = session(wholeRequestLimit: wholeRequestLimit)

    static func session(wholeRequestLimit limit: TimeInterval) -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = limit
        configuration.timeoutIntervalForResource = limit
        configuration.urlCache = nil
        configuration.httpCookieStorage = nil
        return URLSession(configuration: configuration)
    }
}

struct GmailRESTMailbox: GmailMailboxReading {
    typealias Fetch = @Sendable (URLRequest) async throws -> (Data, URLResponse)

    private let token: @Sendable () async throws -> String
    private let fetch: Fetch
    private static let messages = URL(string: "https://gmail.googleapis.com/gmail/v1/users/me/messages")!
    private static let nothingMatched = 204

    init(token: @escaping @Sendable () async throws -> String,
         fetch: @escaping Fetch = { try await BoundedReads.session.data(for: $0) }) {
        self.token = token
        self.fetch = fetch
    }

    func search(_ query: String, maxResults: Int) async throws -> SentFolderSearchPage {
        let data: Data
        do {
            data = try await get(Self.messages, [
                URLQueryItem(name: "q", value: query),
                URLQueryItem(name: "maxResults", value: String(maxResults)),
                URLQueryItem(name: "fields", value: "messages/id,nextPageToken"),
            ])
        } catch GmailReadFailure.answered(status: Self.nothingMatched) {
            return SentFolderSearchPage(messageIDs: [], hasMore: false)
        }
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw GmailReadFailure.unreadable
        }
        let listed = (object["messages"] as? [[String: Any]]) ?? []
        let ids = listed.compactMap { $0["id"] as? String }
        guard ids.count == listed.count else { throw GmailReadFailure.unreadable }
        return SentFolderSearchPage(messageIDs: ids, hasMore: object["nextPageToken"] is String)
    }

    func message(_ id: String) async throws -> Data {
        let headers = (SentFolderMatch.recipientHeaders + ["Subject", "Message-ID"])
            .map { URLQueryItem(name: "metadataHeaders", value: $0) }
        return try await get(Self.messages.appendingPathComponent(id),
                             [URLQueryItem(name: "format", value: "metadata")] + headers + [
                                 URLQueryItem(name: "fields",
                                              value: "id,threadId,labelIds,internalDate,payload/headers"),
                             ])
    }

    private func get(_ url: URL, _ items: [URLQueryItem]) async throws -> Data {
        let bearer: String
        do { bearer = try await token() } catch { throw GmailReadFailure.unreachable }
        var components = URLComponents(url: url, resolvingAgainstBaseURL: false)!
        components.queryItems = items
        var request = URLRequest(url: components.url!)
        request.setValue("Bearer \(bearer)", forHTTPHeaderField: "Authorization")
        let data: Data
        let response: URLResponse
        do { (data, response) = try await fetch(request) } catch { throw GmailReadFailure.unreachable }
        guard let status = (response as? HTTPURLResponse)?.statusCode else { throw GmailReadFailure.unreadable }
        switch status {
        case 200: return data
        case 401, 403: throw GmailReadFailure.unreachable
        default: throw GmailReadFailure.answered(status: status)
        }
    }
}
