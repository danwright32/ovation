// ovation#45, PRD 5.10a. Whether Gmail holds a message establishing that one invoice
// was sent, judged by Gmail's own committed state marker.
//
// THE JUDGMENT IS BACKSTAGE'S, never a copy: `GmailSentStatus.wasSentByUser`, SENT
// present and DRAFT absent, refusing when `labelIds` is missing. Gmail returns
// unsent drafts in the same collections as real mail, and every other attribute a
// match could use (the number, the attachment, the recipient) is carried identically
// by a draft started in Spark and abandoned (L181).
//
// A MESSAGE NOT ADDRESSED TO THE INVOICE'S CLIENT IS IGNORED (ovation#1017, PRD 1g).
// A test send carries the invoice's number in its subject and goes to an address of
// Dan's own, and it stays in Gmail Sent after the test invoice is deleted and its
// number is given to a real one. So a message Gmail really sent counts only where
// one of its recipients is the client's own address, judged by
// `ClientAddresses.areAmong`, the same question a test invoice is recognized by. A
// sent message whose recipients cannot be read is a refusal by name, never taken as
// addressed to the client and never as not.
//
// THE PROBE COMPILES THIS SAME FILE (scripts/measure-sent-match.sh, ovation#41), so
// what the probe measures against the real mailbox is what the app runs. That is
// why it imports nothing of Ovation's own but `ClientAddresses`, which the probe
// compiles beside it. THE PROBE READS NO STORE AND SO KNOWS NO CLIENT: it asks with
// `.notJudged`, and what it measures is the search, the draft judgment, and that
// Gmail returns a sent message's recipients, which are read whoever is asked about.
//
// NO SUBJECT, SNIPPET OR BODY EVER ARRIVES. Each message is asked for with Gmail's
// `fields` parameter restricted to its id, `labelIds`, `internalDate` and its To, Cc
// and Bcc headers. The recipients are compared with the client's addresses and
// dropped: a reading keeps only whether one matched, and has nowhere to hold an
// address (docs/PRIVACY-FLOOR.md). THE ONE EXCEPTION is `messageForAResend`
// (ovation#1150), which also asks for the Subject and Message-ID headers and the
// thread, because a reminder or copy Gmail never answered is confirmed only by its
// exact subject; `UnconfirmedResends` compares the subject and drops it the same
// way, and the probe never asks for it.
import BackstageGoogle
import Foundation

/// What reading the mailbox needs, so the judgment can be tested without Gmail.
protocol GmailMailboxReading: Sendable {
    /// Message ids matching a Gmail search, newest first, at most `maxResults`.
    func search(_ query: String, maxResults: Int) async throws -> SentFolderSearchPage
    /// One message as Gmail's JSON, holding only its id, `labelIds`, `internalDate`
    /// and its To, Cc and Bcc headers.
    func message(_ id: String) async throws -> Data
    /// The same and its `threadId` and its Subject and Message-ID headers, for
    /// matching a reminder or copy whose send Gmail never answered (ovation#1150).
    /// The subject is compared there and dropped, never kept.
    func messageForAResend(_ id: String) async throws -> Data
}

extension GmailMailboxReading {
    /// A mailbox that cannot read these fields cannot confirm a resend, so the
    /// reading fails and the row stays unconfirmed, its PDF kept.
    func messageForAResend(_ id: String) async throws -> Data {
        throw GmailReadFailure.unreadable
    }
}

/// Who a sent message must have been addressed to for it to count (PRD 1g).
enum SentFolderAddressee: Equatable, Sendable {
    /// The invoice's client, or for a correction the addresses its own send went to.
    /// A sent message none of whose recipients is theirs is ignored. What the app
    /// always asks with.
    case client(ClientAddresses)
    /// Nobody in particular. The sent match probe's only, which is given numbers
    /// and reads no store. A sent message still has to carry a recipient that can
    /// be read to count; which recipient is the one thing left unasked.
    case notJudged
}

/// Gmail's own ids of the messages Ovation has recorded (ovation#1165), and THE ONE
/// RULE every match of a Sent folder message to a send asks before any other: a
/// message a recorded row already holds is that row's, and is never taken for
/// another send. The first send's look, a correction's, a reminder's or a copy's,
/// and each settle under the write gate all ask `isRecorded`, so no message sent
/// since version 19 is matched to a row by timing alone. A row that holds no id is
/// one from before then, and only it is still told apart by the timing rules.
///
/// HERE, beside the match, because the sent match probe compiles this file and
/// asks with `.none`: it reads no store.
struct RecordedGmailIDs: Equatable, Sendable {
    let ids: Set<String>

    /// From the ids rows hold, a missing or empty one holding none.
    init(_ held: [String?]) {
        ids = Set(held.compactMap { $0 }.filter { !$0.isEmpty })
    }

    /// No message is recorded: the probe's, which reads no store.
    static let none = RecordedGmailIDs([])

    /// Whether the message Gmail calls `found` is one a row already holds.
    func isRecorded(_ found: String?) -> Bool {
        guard let found else { return false }
        return ids.contains(found)
    }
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
    /// Whether its To, Cc and Bcc headers carried an address that could be read.
    /// Nil where the message is not one the mailbox sent, which is never asked.
    let recipientsRead: Bool?
    /// Whether one of its recipients is the client's own address. Nil where that was
    /// not judged: the message is not one the mailbox sent, the reading asked about
    /// nobody, or its recipients could not be read.
    let addressedToTheClient: Bool?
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
    /// A message the mailbox sent carried no recipient that could be read, so
    /// whether it went to the client is not known.
    case recipientsMissing(messageID: String)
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

    /// How a correction's own subject names it (`InvoiceMail.correctedSubject`),
    /// Sent and Drafts both, as `query(for:)`. The first send's subject is "Invoice"
    /// and the number, which this phrase does not match, so the version the client
    /// held before cannot answer for its correction.
    static func correctionQuery(for number: Int64) -> String {
        #"{in:sent in:drafts} "Corrected invoice \#(number)""#
    }

    /// Reads Gmail for one invoice number. A message counts as the invoice's send
    /// only where the mailbox really sent it, it carries a recipient that can be
    /// read and, for `.client`, one of them is that client.
    ///
    /// A MESSAGE A RECORDED ROW HOLDS IS NOT READ AT ALL (`RecordedGmailIDs`): it is
    /// that row's send, never this one. `recorded` is `.none` only for the probe,
    /// which reads no store, and for a case that records nothing.
    static func read(number: Int64, addressedTo addressee: SentFolderAddressee,
                     recorded: RecordedGmailIDs = .none,
                     from mailbox: any GmailMailboxReading) async -> SentFolderReading {
        await read(query(for: number), number: number, sentSince: nil, addressedTo: addressee,
                   recorded: recorded, from: mailbox)
    }

    /// Reads Gmail for the correction to one invoice whose send began at
    /// `sentSince` (ovation#1002), judged as `read` judges an invoice's send.
    ///
    /// A MESSAGE SENT BEFORE THE SEND BEGAN IS NOT THIS CORRECTION: it is an
    /// earlier correction to the same invoice, under the same subject. Gmail's
    /// moment is compared with the Mac's, so a Mac clock running ahead of Gmail's by
    /// more than the send took leaves the correction unfound and waiting for Dan's
    /// answer, the harmless side.
    static func readCorrection(number: Int64, addressedTo addressee: SentFolderAddressee, sentSince: Date,
                               recorded: RecordedGmailIDs = .none,
                               from mailbox: any GmailMailboxReading) async -> SentFolderReading {
        await read(correctionQuery(for: number), number: number, sentSince: sentSince, addressedTo: addressee,
                   recorded: recorded, from: mailbox)
    }

    private static func read(_ query: String, number: Int64, sentSince: Date?,
                             addressedTo addressee: SentFolderAddressee, recorded: RecordedGmailIDs,
                             from mailbox: any GmailMailboxReading) async -> SentFolderReading {
        func ending(_ candidates: [SentFolderCandidate], _ verdict: SentFolderVerdict) -> SentFolderReading {
            SentFolderReading(number: number, candidates: candidates, verdict: verdict)
        }
        let page: SentFolderSearchPage
        do {
            page = try await mailbox.search(query, maxResults: candidatesRead)
        } catch {
            return ending([], verdict(for: error))
        }

        var candidates: [SentFolderCandidate] = []
        var sent: [(id: String, at: Date?)] = []
        var firstUnlabelled: String?
        var firstWithoutRecipients: String?
        for id in page.messageIDs.prefix(candidatesRead) where !recorded.isRecorded(id) {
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
            // ASKED ONLY OF A MESSAGE THE MAILBOX SENT. A draft is refused already,
            // and one abandoned before anybody was typed in has no recipient to read.
            //
            // READ WHOEVER IS ASKED ABOUT, so the probe's reading, which judges
            // nobody, still finds out whether Gmail hands the recipients back.
            var recipientsRead: Bool?
            var addressed: Bool?
            var counts = accepted
            if accepted {
                if let recipients = recipients(of: message) {
                    recipientsRead = true
                    if case .client(let client) = addressee {
                        addressed = client.areAmong(recipients)
                        counts = addressed == true
                    }
                } else {
                    recipientsRead = false
                    counts = false
                    if firstWithoutRecipients == nil { firstWithoutRecipients = id }
                }
            }
            candidates.append(SentFolderCandidate(messageID: id, hasLabelIds: labels != nil,
                                                  carriesSent: labels?.contains("SENT") ?? false,
                                                  carriesDraft: labels?.contains("DRAFT") ?? false,
                                                  acceptedAsSent: accepted,
                                                  recipientsRead: recipientsRead,
                                                  addressedToTheClient: addressed))
            if counts { sent.append((id, moment(of: message))) }
            if labels == nil, firstUnlabelled == nil { firstUnlabelled = id }
        }

        // UNREAD MATCHES DECIDE FIRST: the earliest send may be among them, and its
        // moment is the one the invoice records.
        if page.hasMore { return ending(candidates, .couldNotDetermine(.moreCandidatesThanRead)) }
        if let undated = sent.first(where: { $0.at == nil }) {
            return ending(candidates, .couldNotDetermine(.sentMomentMissing(messageID: undated.id)))
        }
        let dated = sent.compactMap { found in found.at.map { (id: found.id, at: $0) } }
            .filter { found in sentSince.map { found.at >= $0 } ?? true }
        if let earliest = dated.min(by: { $0.at < $1.at }) {
            return ending(candidates, .sentByUser(messageID: earliest.id, at: earliest.at))
        }
        if let firstWithoutRecipients {
            return ending(candidates,
                          .couldNotDetermine(.recipientsMissing(messageID: firstWithoutRecipients)))
        }
        if let firstUnlabelled {
            return ending(candidates, .couldNotDetermine(.labelIdsMissing(messageID: firstUnlabelled)))
        }
        return ending(candidates, .noSentMessage)
    }

    /// The headers a message's recipients are written in.
    static let recipientHeaders = ["To", "Cc", "Bcc"]

    /// Every address in the message's To, Cc and Bcc headers, or nil where it
    /// carries none that can be read, which a message the mailbox sent never does.
    static func recipients(of message: [String: Any]) -> [String]? {
        guard let payload = message["payload"] as? [String: Any],
              let headers = payload["headers"] as? [[String: Any]] else { return nil }
        let wanted = Set(recipientHeaders.map { $0.lowercased() })
        let found = headers
            .filter { ($0["name"] as? String).map { wanted.contains($0.lowercased()) } ?? false }
            .compactMap { $0["value"] as? String }
            .flatMap(addresses(inHeader:))
        return found.isEmpty ? nil : found
    }

    /// The addresses in one recipient header, which writes each as an address or as
    /// a name with the address after it, separated by commas. Read by what an
    /// address looks like rather than by splitting, because a name can hold a comma.
    static func addresses(inHeader value: String) -> [String] {
        let part = #"[^\s<>,;:"()\[\]]+"#
        guard let pattern = try? NSRegularExpression(pattern: part + "@" + part) else { return [] }
        let whole = NSRange(value.startIndex..., in: value)
        return pattern.matches(in: value, range: whole)
            .compactMap { Range($0.range, in: value).map { String(value[$0]) } }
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
        // THE METADATA FORMAT, NAMING THE THREE RECIPIENT HEADERS, is the one that
        // returns a header without the body. `fields` then keeps Gmail's snippet and
        // everything else that format adds out of the answer.
        let headers = SentFolderMatch.recipientHeaders
            .map { URLQueryItem(name: "metadataHeaders", value: $0) }
        return try await get(Self.messages.appendingPathComponent(id),
                             [URLQueryItem(name: "format", value: "metadata")] + headers + [
                                 URLQueryItem(name: "fields",
                                              value: "id,labelIds,internalDate,payload/headers"),
                             ])
    }

    func messageForAResend(_ id: String) async throws -> Data {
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
        // A grant Gmail will not honor means nothing can be read, which is not an
        // answer about any one invoice.
        case 401, 403: throw GmailReadFailure.unreachable
        default: throw GmailReadFailure.answered(status: status)
        }
    }
}
