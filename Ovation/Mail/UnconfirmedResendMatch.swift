import BackstageGoogle
import Foundation

struct ResendToCheck: Equatable, Sendable {
    let kind: SentMatchKind
    let row: UUID
    let number: Int64
    let client: String?
    let recipients: [String]
    let subject: String
    let since: Date
    let threadAskedFor: String?
    let recorded: Set<String>
    let unidentifiedNearby: Bool
    var recordedGmailIDs: RecordedGmailIDs
}

enum ResendVerdict: Equatable, Sendable {
    case found(at: Date, gmailThreadID: String?, messageID: String?, gmailMessageID: String?,
               weighedAgainst: Set<UUID> = [])
    case cannotTell(String)
    case gmailCouldNotBeRead(String)
    case mailboxUnreachable
}

enum ResendReading: Equatable, Sendable {
    case matches([UnconfirmedResends.Match])
    case stopped(ResendVerdict)
}

enum UnconfirmedResends {

    static let window: TimeInterval = SentFolderMatch.sendUnderWayAtMost

    struct Match: Equatable, Sendable {
        let gmailMessageID: String
        let at: Date
        let threadID: String?
        let messageID: String?
    }

    static func query(for resend: ResendToCheck) -> String {
        let subject = resend.subject.replacingOccurrences(of: "\"", with: " ")
        let after = Int64(resend.since.addingTimeInterval(-window).timeIntervalSince1970)
        let before = Int64(resend.since.addingTimeInterval(2 * window).timeIntervalSince1970)
        let filename = SentFolderMatch.attachmentName(for: resend.number)
        return #"in:sent subject:"\#(subject)" filename:"\#(filename)" after:\#(after) before:\#(before)"#
    }

    static func read(_ resend: ResendToCheck,
                     from mailbox: any GmailMailboxReading) async -> ResendReading {
        if resend.unidentifiedNearby {
            return .stopped(.cannotTell("a message of this invoice that went near then has no Message-ID to tell it apart"))
        }
        let precise: [Candidate]
        switch await candidates(query(for: resend), for: resend, from: mailbox) {
        case .stopped(let verdict): return .stopped(verdict)
        case .read(let read): precise = read
        }
        if precise.contains(where: { $0.sent && $0.at == nil }) {
            return .stopped(.cannotTell("a sent message carries no moment"))
        }
        return .matches(precise.filter { isThisOne($0, resend) }.compactMap { candidate in
            candidate.at.map { Match(gmailMessageID: candidate.gmailMessageID, at: $0,
                                     threadID: candidate.threadID, messageID: candidate.messageID) }
        })
    }

    static func verdicts(for readings: [(ResendToCheck, ResendReading)]) -> [ResendVerdict] {
        var choices: [[Match]] = []
        var whose: [Int] = []
        for (index, (_, reading)) in readings.enumerated() {
            guard case .matches(let matches) = reading else { continue }
            var seen = Set<String>()
            choices.append(matches.filter { seen.insert($0.gmailMessageID).inserted })
            whose.append(index)
        }
        let ids = choices.map { $0.map(\.gmailMessageID) }
        func weighedAgainst(_ message: String) -> Set<UUID> {
            Set(ids.indices.filter { ids[$0].contains(message) }.map { readings[whose[$0]].0.row })
        }
        let largest = largestPairing(ids)
        var decided: [Int: ResendVerdict] = [:]
        for (place, matches) in choices.enumerated() {
            let forced = matches.first { match in
                var without = ids
                without[place].removeAll { $0 == match.gmailMessageID }
                return largestPairing(without) < largest
            }
            if let forced {
                decided[whose[place]] = .found(at: forced.at, gmailThreadID: forced.threadID,
                                               messageID: forced.messageID, gmailMessageID: forced.gmailMessageID,
                                               weighedAgainst: weighedAgainst(forced.gmailMessageID))
            } else if matches.isEmpty {
                decided[whose[place]] = .cannotTell("no message in the Sent folder is this one")
            } else if matches.count > 1 {
                decided[whose[place]] = .cannotTell("more than one message could be it")
            } else {
                decided[whose[place]] = .cannotTell("another send waiting on Gmail could be the same message")
            }
        }
        return readings.enumerated().map { index, pair in
            if case .stopped(let verdict) = pair.1 { return verdict }
            return decided[index] ?? .cannotTell("no message in the Sent folder is this one")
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

    struct Candidate: Equatable, Sendable {
        let gmailMessageID: String
        let sent: Bool
        let at: Date?
        let sameRecipients: Bool
        let sameSubject: Bool
        let threadID: String?
        let messageID: String?
    }

    private enum Reading {
        case read([Candidate])
        case stopped(ResendVerdict)
    }

    static func isThisOne(_ candidate: Candidate, _ resend: ResendToCheck) -> Bool {
        guard candidate.sent, let at = candidate.at, candidate.sameSubject, candidate.sameRecipients,
              SentFolderMatch.window(from: resend.since).contains(at) else { return false }
        if let id = candidate.messageID, resend.recorded.contains(id) { return false }
        if let asked = resend.threadAskedFor, candidate.threadID != asked { return false }
        return true
    }

    private static func candidates(_ query: String, for resend: ResendToCheck,
                                   from mailbox: any GmailMailboxReading) async -> Reading {
        let page: SentFolderSearchPage
        do {
            page = try await mailbox.search(query, maxResults: SentFolderMatch.candidatesRead)
        } catch {
            return .stopped(stopped(by: error))
        }
        if page.hasMore { return .stopped(.cannotTell("more messages matched than one look reads")) }
        let ours = Set(resend.recipients.map(ClientAddresses.normalized))
        var found: [Candidate] = []
        for id in page.messageIDs where !resend.recordedGmailIDs.isRecorded(id) {
            let data: Data
            do {
                data = try await mailbox.messageForAResend(id)
            } catch {
                return .stopped(stopped(by: error))
            }
            guard let object = try? JSONSerialization.jsonObject(with: data),
                  let message = object as? [String: Any] else {
                return .stopped(.gmailCouldNotBeRead("Gmail's answer about a message could not be read"))
            }
            guard GmailSentStatus.labelIds(of: message) != nil else {
                return .stopped(.cannotTell("a message came back without its labels"))
            }
            guard GmailSentStatus.wasSentByUser(message) else {
                found.append(Candidate(gmailMessageID: id, sent: false, at: nil, sameRecipients: false,
                                       sameSubject: false, threadID: nil, messageID: nil))
                continue
            }
            guard let recipients = SentFolderMatch.recipients(of: message) else {
                return .stopped(.cannotTell("a sent message carries no recipient that can be read"))
            }
            let theirs = Set(recipients.map(ClientAddresses.normalized))
            found.append(Candidate(
                gmailMessageID: id, sent: true, at: SentFolderMatch.moment(of: message),
                sameRecipients: theirs == ours,
                sameSubject: header("Subject", of: message) == resend.subject,
                threadID: nonEmpty(message["threadId"] as? String),
                messageID: nonEmpty(header("Message-ID", of: message))))
        }
        return .read(found)
    }

    private static func stopped(by error: any Error) -> ResendVerdict {
        if case .unreachable = error as? GmailReadFailure { return .mailboxUnreachable }
        return .gmailCouldNotBeRead("Gmail could not be read for it")
    }

    static func header(_ name: String, of message: [String: Any]) -> String? {
        guard let payload = message["payload"] as? [String: Any],
              let headers = payload["headers"] as? [[String: Any]] else { return nil }
        return headers.first { ($0["name"] as? String)?.lowercased() == name.lowercased() }?["value"] as? String
    }

    private static func nonEmpty(_ value: String?) -> String? {
        let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines)
        return (trimmed ?? "").isEmpty ? nil : trimmed
    }
}
