// ovation#45, PRD 5.10a. Whether Gmail holds a message establishing that one invoice
// was sent, judged by Gmail's own committed state marker.
//
// THE JUDGMENT IS BACKSTAGE'S, never a copy: `GmailSentStatus.wasSentByUser`, SENT
// present and DRAFT absent, refusing when `labelIds` is missing. Gmail returns
// unsent drafts in the same collections as real mail, and every other attribute a
// match could use (the number, the attachment, the recipient) is carried identically
// by a draft started in Spark and abandoned (L181).
//
// THE PROBE COMPILES THIS SAME FILE (scripts/measure-sent-match.sh, ovation#41), so
// what the probe measures against the real mailbox is what the app runs. That is
// why it imports nothing of Ovation's own.
//
// NO CONTENT EVER ARRIVES. Each message is asked for with Gmail's `fields` parameter
// restricted to its id, `labelIds` and `internalDate`, so no subject, address,
// snippet or body reaches Ovation, and a reading has nowhere to hold one
// (docs/PRIVACY-FLOOR.md).
import BackstageGoogle
import Foundation

/// What reading the mailbox needs, so the judgment can be tested without Gmail.
protocol GmailMailboxReading: Sendable {
    /// Message ids matching a Gmail search, newest first, at most `maxResults`.
    func search(_ query: String, maxResults: Int) async throws -> SentFolderSearchPage
    /// One message as Gmail's JSON, holding only its id, `labelIds` and `internalDate`.
    func message(_ id: String) async throws -> Data
}

struct SentFolderSearchPage: Equatable, Sendable {
    let messageIDs: [String]
    /// Gmail has more matches than were returned.
    let hasMore: Bool
}

/// How reading Gmail failed, by what it means for the invoice (L35).
enum GmailReadFailure: Error, Equatable, Sendable {
    /// Gmail could not be reached at all, or would not let Ovation read: no network,
    /// no access token, or a grant it refused. Nothing was learned about any invoice.
    case unreachable
    /// Gmail answered the request with an error, partway through the reading.
    case answered(status: Int)
    /// Gmail answered and the answer could not be read.
    case unreadable
}

/// One message the search returned, as far as the judgment needs it.
struct SentFolderCandidate: Equatable, Sendable {
    let messageID: String
    /// The response carried a `labelIds` field at all.
    let hasLabelIds: Bool
    let carriesSent: Bool
    let carriesDraft: Bool
    /// `GmailSentStatus.wasSentByUser`, the shared predicate.
    let acceptedAsSent: Bool
}

/// Why a reading could not answer. Each is its own case so the probe can count them
/// apart and a refusal names what it measured (L11).
enum SentFolderRefusal: Equatable, Sendable {
    /// Gmail answered a request with this error status.
    case gmailFailed(status: Int)
    /// Gmail answered and its answer to the search was not its own shape.
    case gmailAnswerUnreadable
    /// The reading failed in a way that is not one of Gmail's classed failures.
    case readingFailed
    case labelIdsMissing(messageID: String)
    case sentMomentMissing(messageID: String)
    case unreadableMessage(messageID: String)
    case moreCandidatesThanRead
}

enum SentFolderVerdict: Equatable, Sendable {
    /// A message the mailbox really sent, the earliest one, at Gmail's own moment.
    case sentByUser(messageID: String, at: Date)
    /// Every candidate was read and none was sent: none at all, or only drafts.
    case noSentMessage
    case couldNotDetermine(SentFolderRefusal)
    /// Gmail could not be read at all, so this says nothing about the invoice.
    case mailboxUnreachable
}

struct SentFolderReading: Equatable, Sendable {
    let number: Int64
    let candidates: [SentFolderCandidate]
    let verdict: SentFolderVerdict
}

enum SentFolderMatch {

    /// The most messages read for one number in one pass: one search and at most
    /// this many message reads. A number with more matches than this could not be
    /// determined rather than judged on part of them.
    static let candidatesRead = 10

    /// Sent and Drafts both, on purpose: a draft must come back so the judgment is
    /// seen to refuse it. The phrase is how Ovation's own subject and attachment name
    /// the invoice (`InvoiceMail`).
    static func query(for number: Int64) -> String {
        #"{in:sent in:drafts} "Invoice \#(number)""#
    }

    static func read(number: Int64, from mailbox: any GmailMailboxReading) async -> SentFolderReading {
        func ending(_ candidates: [SentFolderCandidate], _ verdict: SentFolderVerdict) -> SentFolderReading {
            SentFolderReading(number: number, candidates: candidates, verdict: verdict)
        }
        let page: SentFolderSearchPage
        do {
            page = try await mailbox.search(query(for: number), maxResults: candidatesRead)
        } catch {
            return ending([], verdict(for: error))
        }

        var candidates: [SentFolderCandidate] = []
        var sent: [(id: String, at: Date?)] = []
        var firstUnlabelled: String?
        for id in page.messageIDs.prefix(candidatesRead) {
            let data: Data
            do {
                data = try await mailbox.message(id)
            } catch {
                return ending(candidates, verdict(for: error))
            }
            guard let object = try? JSONSerialization.jsonObject(with: data),
                  let message = object as? [String: Any] else {
                return ending(candidates, .couldNotDetermine(.unreadableMessage(messageID: id)))
            }
            let labels = GmailSentStatus.labelIds(of: message)
            let accepted = GmailSentStatus.wasSentByUser(message)
            candidates.append(SentFolderCandidate(messageID: id, hasLabelIds: labels != nil,
                                                  carriesSent: labels?.contains("SENT") ?? false,
                                                  carriesDraft: labels?.contains("DRAFT") ?? false,
                                                  acceptedAsSent: accepted))
            if accepted { sent.append((id, moment(of: message))) }
            if labels == nil, firstUnlabelled == nil { firstUnlabelled = id }
        }

        // UNREAD MATCHES DECIDE FIRST: the earliest send may be among them, and its
        // moment is the one the invoice records.
        if page.hasMore { return ending(candidates, .couldNotDetermine(.moreCandidatesThanRead)) }
        if let undated = sent.first(where: { $0.at == nil }) {
            return ending(candidates, .couldNotDetermine(.sentMomentMissing(messageID: undated.id)))
        }
        let dated = sent.compactMap { found in found.at.map { (id: found.id, at: $0) } }
        if let earliest = dated.min(by: { $0.at < $1.at }) {
            return ending(candidates, .sentByUser(messageID: earliest.id, at: earliest.at))
        }
        if let firstUnlabelled {
            return ending(candidates, .couldNotDetermine(.labelIdsMissing(messageID: firstUnlabelled)))
        }
        return ending(candidates, .noSentMessage)
    }

    private static func verdict(for error: any Error) -> SentFolderVerdict {
        switch error as? GmailReadFailure {
        case .unreachable: return .mailboxUnreachable
        case .answered(let status): return .couldNotDetermine(.gmailFailed(status: status))
        case .unreadable: return .couldNotDetermine(.gmailAnswerUnreadable)
        case nil: return .couldNotDetermine(.readingFailed)
        }
    }

    /// Gmail's `internalDate`, milliseconds since 1970, which it writes as a string.
    private static func moment(of message: [String: Any]) -> Date? {
        let millis: Int64?
        switch message["internalDate"] {
        case let text as String: millis = Int64(text)
        case let number as NSNumber: millis = number.int64Value
        default: millis = nil
        }
        guard let millis, millis > 0 else { return nil }
        return Date(timeIntervalSince1970: TimeInterval(millis) / 1000)
    }
}

/// Gmail's REST API, read with an access token, for the two requests the match makes.
///
/// IT NEVER SIGNS IN. The token comes from a grant already stored; a missing or
/// refused one is `unreachable`, so a background check can never open a browser.
struct GmailRESTMailbox: GmailMailboxReading {
    typealias Fetch = @Sendable (URLRequest) async throws -> (Data, URLResponse)

    private let token: @Sendable () async throws -> String
    private let fetch: Fetch
    private static let messages = URL(string: "https://gmail.googleapis.com/gmail/v1/users/me/messages")!

    init(token: @escaping @Sendable () async throws -> String,
         fetch: @escaping Fetch = { try await URLSession.shared.data(for: $0) }) {
        self.token = token
        self.fetch = fetch
    }

    func search(_ query: String, maxResults: Int) async throws -> SentFolderSearchPage {
        let data = try await get(Self.messages, [
            URLQueryItem(name: "q", value: query),
            URLQueryItem(name: "maxResults", value: String(maxResults)),
            URLQueryItem(name: "fields", value: "messages/id,nextPageToken"),
        ])
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw GmailReadFailure.unreadable
        }
        let listed = (object["messages"] as? [[String: Any]]) ?? []
        let ids = listed.compactMap { $0["id"] as? String }
        guard ids.count == listed.count else { throw GmailReadFailure.unreadable }
        return SentFolderSearchPage(messageIDs: ids, hasMore: object["nextPageToken"] is String)
    }

    func message(_ id: String) async throws -> Data {
        try await get(Self.messages.appendingPathComponent(id), [
            URLQueryItem(name: "format", value: "minimal"),
            URLQueryItem(name: "fields", value: "id,labelIds,internalDate"),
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
        // A grant Gmail will not honor means nothing can be read, which is not an
        // answer about any one invoice.
        case 401, 403: throw GmailReadFailure.unreachable
        default: throw GmailReadFailure.answered(status: status)
        }
    }
}
