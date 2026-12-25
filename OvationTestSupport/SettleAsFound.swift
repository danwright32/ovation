import Foundation
#if HOSTED_TESTS
@testable import Ovation
#endif

extension SentMailToFind {
    func asGmailHoldsIt(_ id: String = "m1", at moment: Date, thread: String? = nil,
                        messageID: String? = nil) -> SentMailFound {
        let said: String
        switch subject {
        case .asSent(let subject): said = subject
        case .naming(let shoots), .notKept(let shoots): said = SentSubject.invoice(number, shoots: shoots)
        }
        return SentMailFound(gmailMessageID: id, at: moment, threadID: thread, messageID: messageID, subject: said,
                             recipients: recipients)
    }
}

extension SentFolderRecorder {
    func settleSend(_ lost: LostSendToCheck, foundAt: Date, gmailMessageID: String,
                    now: Date) async throws -> InvoiceSender.FoundOutcome {
        try await settleSend(lost, as: lost.mail.asGmailHoldsIt(gmailMessageID, at: foundAt), weighedAgainst: [], now: now)
    }

    func settleCorrection(_ lost: CorrectionToCheck, foundAt: Date, gmailMessageID: String,
                          now: Date) async throws -> CorrectionSender.FoundOutcome {
        try await settleCorrection(lost, as: lost.mail.asGmailHoldsIt(gmailMessageID, at: foundAt), weighedAgainst: [],
                                   now: now)
    }
}

extension CorrectionSender {
    func settleFoundInTheMailbox(_ lost: CorrectionToCheck, foundAt: Date, gmailMessageID: String = "c1", now: Date,
                                 save: SettleSave? = nil) async throws -> FoundOutcome {
        try await settleFoundInTheMailbox(lost, as: lost.mail.asGmailHoldsIt(gmailMessageID, at: foundAt),
                                          weighedAgainst: [], now: now, save: save)
    }
}
