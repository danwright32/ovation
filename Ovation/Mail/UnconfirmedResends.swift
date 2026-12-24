import Foundation
import SwiftData

extension UnconfirmedResends {
    static func unidentified(_ row: SentMessage, near since: Date) -> Bool {
        row.isConfirmed && row.holdsNoIdentity && abs(row.sentAt.timeIntervalSince(since)) <= 2 * window
    }

    static func couldAlsoBe(_ other: SentMessage, _ row: SentMessage, at: Date, thread: String?) -> Bool {
        guard !other.isConfirmed, let since = other.unconfirmedSince, other.subject == row.subject,
              Set(other.recipients.map(ClientAddresses.normalized)) == Set(row.recipients.map(ClientAddresses.normalized)),
              SentFolderMatch.window(from: since).contains(at) else { return false }
        if let asked = other.threadAskedFor, thread != asked { return false }
        return true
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
        case .cannotTell, .gmailCouldNotBeRead, .mailboxUnreachable: return .nothingToSettle
        }
        let gate = MoneyWriteGates.gate(for: modelContainer)
        await gate.lock()
        defer { gate.unlock() }
        return try modelContainer.saveUndoingOnFailure { context in
            guard let row = try SentMessages.row(resend.row, in: context),
                  row.unconfirmedSince == resend.since,
                  !(try context.fetch(FetchDescriptor<Invoice>()).numbersSharedByOpenInvoices.contains(resend.number))
            else { return { .nothingToSettle } }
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
            case .cannotTell, .gmailCouldNotBeRead, .mailboxUnreachable:
                return { .nothingToSettle }
            }
        }
    }
}
