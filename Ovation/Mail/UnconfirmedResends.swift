// ovation#1150. Settling a reminder or a copy Gmail never answered, by looking for
// it in Gmail's Sent folder, in the hourly check's pass (`SentFolderCheck`).
//
// ITS ROW WAS WRITTEN BEFORE GMAIL WAS ASKED, unconfirmed and naming its PDF
// (`InvoiceSender.resend`), so the page is kept and no reader counts it while the
// send is unknown. Exactly one message that is this one confirms it, as found in the
// Sent folder. Anything else (no match, several, a search that failed) leaves it as it
// is, PDF kept, looked for again on the next pass.
//
// THIS ONE MEANS ALL OF: really sent (`GmailSentStatus`, a draft never counts), the
// exact subject the row went under, the same recipients, the invoice's PDF by its
// filename (in the search itself), Gmail's moment no earlier than the send began and
// no later than `window` after, the thread the reminder was sent into where it was
// sent into one, and a Message-ID no message of the invoice known to have gone
// carries. Never the subject alone. Two such messages, or a message of the invoice
// known to have gone near that moment whose Message-ID Gmail did not report, leave
// it as it is: either could be the other send.
//
// FINDING NOTHING NEVER REMOVES THE ROW (Dan, 2026-12-21). This search has not been
// run against a real mailbox, so an empty answer could be a search Gmail reads
// differently from how it was written, and removing on it would take the PDF of a
// send that went. Only Gmail refusing the send removes a row, in `InvoiceSender`.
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
    /// A message of the invoice known to have gone near `since` whose Message-ID
    /// Gmail did not report, so a candidate could be it.
    let unidentifiedNearby: Bool
}

enum ResendVerdict: Equatable, Sendable {
    /// Exactly one message in the Sent folder is this one, at Gmail's moment.
    case found(at: Date, gmailThreadID: String?, messageID: String?)
    /// Left as it is, and why.
    case cannotTell(String)
    /// Gmail could not be read at all.
    case mailboxUnreachable
}

enum UnconfirmedResends {

    /// How long after its send began a message can be this one: the longest a send
    /// can take (`SentFolderCheck.sendUnderWayAtMost`).
    static let window: TimeInterval = SentFolderCheck.sendUnderWayAtMost

    /// The precise search: Sent only, the exact subject as a phrase, the invoice's
    /// PDF by name, and a span either side of the window, judged exactly after.
    static func query(for resend: ResendToCheck) -> String {
        let subject = resend.subject.replacingOccurrences(of: "\"", with: " ")
        let after = Int64(resend.since.addingTimeInterval(-window).timeIntervalSince1970)
        let before = Int64(resend.since.addingTimeInterval(2 * window).timeIntervalSince1970)
        let filename = InvoiceMail.filename(number: resend.number)
        return #"in:sent subject:"\#(subject)" filename:"\#(filename)" after:\#(after) before:\#(before)"#
    }

    /// What Gmail's Sent folder says about `resend`.
    static func read(_ resend: ResendToCheck,
                     from mailbox: any GmailMailboxReading) async -> ResendVerdict {
        if resend.unidentifiedNearby {
            return .cannotTell("a message of this invoice that went near then has no Message-ID to tell it apart")
        }
        let precise: [Candidate]
        switch await candidates(query(for: resend), for: resend, from: mailbox) {
        case .stopped(let verdict): return verdict
        case .read(let read): precise = read
        }
        if precise.contains(where: { $0.sent && $0.at == nil }) {
            return .cannotTell("a sent message carries no moment")
        }
        let matches = precise.filter { isThisOne($0, resend) }
        if matches.count > 1 { return .cannotTell("more than one message could be it") }
        if let match = matches.first, let at = match.at {
            return .found(at: at, gmailThreadID: match.threadID, messageID: match.messageID)
        }
        return .cannotTell("no message in the Sent folder is this one")
    }

    /// One message a search returned, as far as the judgment needs it.
    struct Candidate: Equatable, Sendable {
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

    /// Whether `row` is a message known to have gone near `since` whose Message-ID
    /// Gmail did not report, so a message found for a send begun then could be it.
    static func unidentified(_ row: SentMessage, near since: Date) -> Bool {
        row.isConfirmed && row.messageID == nil && abs(row.sentAt.timeIntervalSince(since)) <= 2 * window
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
        for id in page.messageIDs {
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
                found.append(Candidate(sent: false, at: nil, sameRecipients: false,
                                       sameSubject: false, threadID: nil, messageID: nil))
                continue
            }
            guard let recipients = SentFolderMatch.recipients(of: message) else {
                return .stopped(.cannotTell("a sent message carries no recipient that can be read"))
            }
            let theirs = Set(recipients.map(ClientAddresses.normalized))
            found.append(Candidate(
                sent: true, at: SentFolderMatch.moment(of: message),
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
    /// THE INVOICE'S OTHER ROWS ARE READ AGAIN HERE, not taken from when the pass
    /// listed them, since an earlier settle in the same pass may have confirmed one.
    /// A message whose Message-ID another row already holds is that row's, and a
    /// message another unconfirmed row could equally be leaves both: one message is
    /// never counted as two sends.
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
            case .found(let at, let thread, let messageID):
                let others = (row.invoice?.everySentMessageRow ?? []).filter { $0.id != row.id }
                if let messageID, others.contains(where: { $0.messageID == messageID }) {
                    return { .nothingToSettle }
                }
                // `unidentifiedNearby`, read again: a row confirmed since the pass
                // listed this one, with no Message-ID, could hold this very message.
                if others.contains(where: { UnconfirmedResends.unidentified($0, near: resend.since) }) {
                    return { .nothingToSettle }
                }
                if others.contains(where: { UnconfirmedResends.couldAlsoBe($0, row, at: at, thread: thread) }) {
                    return { .nothingToSettle }
                }
                row.confirm(at: at, gmailThreadID: thread, messageID: messageID, by: .foundInTheMailbox)
                return { .confirmed }
            case .cannotTell, .mailboxUnreachable:
                return { .nothingToSettle }
            }
        }
    }
}
