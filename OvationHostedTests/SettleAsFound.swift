import Foundation
@testable import Ovation

extension SentFolderRecorder {
    func settleSend(_ lost: LostSendToCheck, foundAt: Date, gmailMessageID: String,
                    now: Date) async throws -> InvoiceSender.FoundOutcome {
        let subject: String
        switch lost.mail.subject {
        case .asSent(let sent): subject = sent
        case .naming(let shoots), .notKept(let shoots):
            subject = SentSubject.invoice(lost.mail.number, shoots: shoots)
        }
        return try await settleSend(lost, as: SentMailFound(
            gmailMessageID: gmailMessageID, at: foundAt, threadID: "thread-found",
            messageID: "<\(gmailMessageID)@messages.example>", subject: subject, recipients: lost.mail.recipients),
            weighedAgainst: [], now: now)
    }
}
