// ovation#1150. Settling a reminder or a copy Gmail never answered, by looking for
// it in Gmail's Sent folder, in the hourly check's pass (`SentFolderCheck`).
//
// ITS ROW WAS WRITTEN BEFORE GMAIL WAS ASKED, unconfirmed and naming its PDF
// (`InvoiceSender.resend`), so the page is kept and no reader counts it while the
// send is unknown. A message that can only be this one confirms it, as found in the
// Sent folder, with Gmail's own id for it kept on the row. Anything else (no match,
// several, a search that failed) leaves it as it is, PDF kept, looked for again on
// the next pass.
//
// A MESSAGE A ROW ALREADY HOLDS IS NEVER LOOKED AT (ovation#1165): Gmail's id for
// it is recorded (`RecordedGmailIDs`), so it is that row's send and not this one.
// That is asked before anything else, here and again under the write gate.
//
// THIS ONE MEANS ALL OF: really sent (`GmailSentStatus`, a draft never counts), the
// exact subject the row went under, the same recipients, the invoice's PDF by its
// filename (in the search itself), Gmail's moment no earlier than the send began and
// no later than `window` after, the thread the reminder was sent into where it was
// sent into one, and a Message-ID no message of the invoice known to have gone
// carries. Never the subject alone. A message of the invoice known to have gone near
// that moment that holds neither Gmail's id nor a Message-ID leaves it as it is:
// the message could be that send.
//
// EVERY ROW READ IN ONE PASS IS DECIDED TOGETHER (ovation#1165), by Gmail's ids. A
// row is confirmed onto a message only where it is matched to that message in every
// largest pairing of the rows read with the messages each could be. One message
// either of two rows could be confirms neither, as before; two such messages a
// minute apart, one of which only the later row could be, confirm each onto its own.
//
// FINDING NOTHING NEVER REMOVES THE ROW. An empty answer could be a search Gmail
// reads differently from how it was written, and removing on it would take the PDF
// of a send that went. Only Gmail refusing the send removes a row, in
// `InvoiceSender`.
//
// NOTHING IS WRITTEN UNTIL THE PROBE HAS PASSED, as for every reading of Gmail in
// the pass, and nothing while the send may still be under way in this session.
//
// THE SUBJECT AND THE RECIPIENTS ARE COMPARED AND DROPPED: a candidate keeps only
// whether they matched (docs/PRIVACY-FLOOR.md).
import BackstageGoogle
import Foundation
import SwiftData

/// One reminder or copy still waiting on Gmail, as the hourly look needs it.
struct ResendToCheck: Equatable, Sendable {
    let row: UUID
    let number: Int64
    let recipients: [String]
    let subject: String
    /// When its send began, which its row holds as `unconfirmedSince`.
    let since: Date
    let threadAskedFor: String?
    /// The Message-ID of every message of the invoice known to have gone, none of
    /// which is this one.
    let recorded: Set<String>
    /// A message of the invoice known to have gone near `since` that holds no
    /// identity, so a candidate could be it.
    let unidentifiedNearby: Bool
    /// Gmail's id of every message a row in the store holds, none of which is this
    /// one.
    var recordedGmailIDs: RecordedGmailIDs = .none
}

enum ResendVerdict: Equatable, Sendable {
    /// The one message in the Sent folder this is, at Gmail's moment, decided
    /// against the rows `weighedAgainst` names: those the same pass read whose own
    /// look also found that message.
    case found(at: Date, gmailThreadID: String?, messageID: String?, gmailMessageID: String? = nil,
               weighedAgainst: Set<UUID> = [])
    /// Left as it is, and why.
    case cannotTell(String)
    /// Gmail could not be read at all.
    case mailboxUnreachable
}

/// What one look in the Sent folder found for a resend, before it is decided beside
/// the others the pass read.
enum ResendReading: Equatable, Sendable {
    /// Every message that could be it, none of them recorded.
    case matches([UnconfirmedResends.Match])
    /// The look settles nothing, and its verdict.
    case stopped(ResendVerdict)
}

enum UnconfirmedResends {

    /// How long after its send began a message can be this one: the longest a send
    /// can take (`SentFolderCheck.sendUnderWayAtMost`).
    static let window: TimeInterval = SentFolderCheck.sendUnderWayAtMost

    /// A message a resend could be, as the row keeps it once confirmed.
    struct Match: Equatable, Sendable {
        let gmailMessageID: String
        let at: Date
        let threadID: String?
        let messageID: String?
    }

    /// The precise search: Sent only, the exact subject as a phrase, the invoice's
    /// PDF by name, and a span either side of the window, judged exactly after.
    static func query(for resend: ResendToCheck) -> String {
        let subject = resend.subject.replacingOccurrences(of: "\"", with: " ")
        let after = Int64(resend.since.addingTimeInterval(-window).timeIntervalSince1970)
        let before = Int64(resend.since.addingTimeInterval(2 * window).timeIntervalSince1970)
        let filename = InvoiceMail.filename(number: resend.number)
        return #"in:sent subject:"\#(subject)" filename:"\#(filename)" after:\#(after) before:\#(before)"#
    }

    /// What Gmail's Sent folder holds that `resend` could be.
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

    /// The verdict for each reading, in the same order, the rows that were read
    /// decided together: a row is found as a message only where it is paired with
    /// that message in every largest pairing of the rows with what each could be.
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

    /// How many rows can each be paired with a different message, at most, where
    /// `choices[row]` is every message that row could be.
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

    /// One message a search returned, as far as the judgment needs it.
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
              at >= resend.since, at <= resend.since.addingTimeInterval(window) else { return false }
        if let id = candidate.messageID, resend.recorded.contains(id) { return false }
        if let asked = resend.threadAskedFor, candidate.threadID != asked { return false }
        return true
    }

    /// Whether `row` is a message known to have gone near `since` that holds no
    /// identity, so a message found for a send begun then could be it. A row holding
    /// Gmail's id or a Message-ID is told apart by it instead.
    static func unidentified(_ row: SentMessage, near since: Date) -> Bool {
        row.isConfirmed && row.holdsNoIdentity && abs(row.sentAt.timeIntervalSince(since)) <= 2 * window
    }

    /// Whether `other`, still unconfirmed, could be the message found for `row` at
    /// `at` in `thread`: the same subject and recipients, and a moment inside its own
    /// window, by the same test `isThisOne` puts to a candidate.
    static func couldAlsoBe(_ other: SentMessage, _ row: SentMessage, at: Date, thread: String?) -> Bool {
        guard !other.isConfirmed, let since = other.unconfirmedSince, other.subject == row.subject,
              Set(other.recipients.map(ClientAddresses.normalized)) == Set(row.recipients.map(ClientAddresses.normalized)),
              at >= since, at <= since.addingTimeInterval(window) else { return false }
        if let asked = other.threadAskedFor, thread != asked { return false }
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
                return .stopped(.cannotTell("Gmail's answer about a message could not be read"))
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
        return .cannotTell("Gmail could not be read for it")
    }

    private static func header(_ name: String, of message: [String: Any]) -> String? {
        guard let payload = message["payload"] as? [String: Any],
              let headers = payload["headers"] as? [[String: Any]] else { return nil }
        return headers.first { ($0["name"] as? String)?.lowercased() == name.lowercased() }?["value"] as? String
    }

    private static func nonEmpty(_ value: String?) -> String? {
        let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines)
        return (trimmed ?? "").isEmpty ? nil : trimmed
    }
}

extension InvoiceSender {

    enum ResendSettled: Equatable, Sendable {
        case confirmed
        /// Nothing was written: the row is gone, settled since, or the verdict
        /// settles nothing.
        case nothingToSettle
    }

    /// Writes what the hourly look found for the row `resend` names, under the
    /// write gate, onto the row only where it is still the same unconfirmed send.
    ///
    /// THE STORE IS READ AGAIN HERE, not taken from when the pass listed the rows,
    /// since an earlier settle in the same pass may have confirmed one. A message
    /// whose Gmail id any row holds, or whose Message-ID another row of the invoice
    /// holds, is that row's. A confirmed row that holds no identity near the
    /// send leaves it, as does another unconfirmed row that could equally
    /// be the message unless the pass weighed it against this one, its own look
    /// having found the same message: one message is never counted as two sends.
    func settleResend(_ resend: ResendToCheck, as verdict: ResendVerdict) async throws -> ResendSettled {
        switch verdict {
        case .found: break
        case .cannotTell, .mailboxUnreachable: return .nothingToSettle
        }
        let gate = MoneyWriteGates.gate(for: modelContainer)
        await gate.lock()
        defer { gate.unlock() }
        return try modelContainer.saveUndoingOnFailure { context in
            guard let row = try SentMessages.row(resend.row, in: context),
                  row.unconfirmedSince == resend.since else { return { .nothingToSettle } }
            switch verdict {
            case .found(let at, let thread, let messageID, let gmailMessageID, let weighedAgainst):
                if try SentMessages.recordedGmailIDs(in: context).isRecorded(gmailMessageID) {
                    return { .nothingToSettle }
                }
                let others = (row.invoice?.everySentMessageRow ?? []).filter { $0.id != row.id }
                if let messageID, others.contains(where: { $0.messageID == messageID }) {
                    return { .nothingToSettle }
                }
                // `unidentifiedNearby`, read again: a row confirmed since the pass
                // listed this one, holding no identity, could hold this very message.
                if others.contains(where: { UnconfirmedResends.unidentified($0, near: resend.since) }) {
                    return { .nothingToSettle }
                }
                if others.contains(where: {
                    !weighedAgainst.contains($0.id) && UnconfirmedResends.couldAlsoBe($0, row, at: at, thread: thread)
                }) {
                    return { .nothingToSettle }
                }
                row.confirm(at: at, gmailThreadID: thread, messageID: messageID, gmailMessageID: gmailMessageID,
                            by: .foundInTheMailbox)
                return { .confirmed }
            case .cannotTell, .mailboxUnreachable:
                return { .nothingToSettle }
            }
        }
    }
}
