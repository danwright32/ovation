import Foundation
import SwiftData

protocol SentFolderRecording: Sendable {
    func everyEmailWaiting() async throws -> Set<WaitingEmail>
    func lostSendsToCheck() async throws -> [LostSendToCheck]
    func recordLooks(foundNothing: [LostSendToCheck], couldNotTell: [LostSendToCheck], at moment: Date) async throws
    func settleSend(_ lost: LostSendToCheck, as found: SentMailFound, weighedAgainst: Set<UUID>, now: Date) async throws
        -> InvoiceSender.FoundOutcome
    func correctionsToCheck() async throws -> [CorrectionToCheck]
    func settleCorrection(_ lost: CorrectionToCheck, as found: SentMailFound, weighedAgainst: Set<UUID>,
                          now: Date) async throws -> CorrectionSender.FoundOutcome
    func resendsToCheck() async throws -> [ResendToCheck]
    func settleResend(_ resend: ResendToCheck, as found: SentMailFound, weighedAgainst: Set<UUID>) async throws
        -> InvoiceSender.ResendSettled
}

@ModelActor
actor SentFolderRecorder: SentFolderRecording {

    func everyEmailWaiting() throws -> Set<WaitingEmail> {
        try modelContainer.reading { try SendsWaitingOnGmail.everyEmailWaiting(in: $0) }
    }

    func lostSendsToCheck() throws -> [LostSendToCheck] {
        try modelContainer.reading { try SendsWaitingOnGmail.firstSends(in: $0) }
    }

    func recordLooks(foundNothing: [LostSendToCheck], couldNotTell: [LostSendToCheck], at moment: Date) async throws {
        try await InvoiceSender(modelContainer: modelContainer)
            .recordLooks(foundNothing: foundNothing, couldNotTell: couldNotTell, at: moment)
    }

    func settleSend(_ lost: LostSendToCheck, as found: SentMailFound, weighedAgainst: Set<UUID>,
                    now: Date) async throws -> InvoiceSender.FoundOutcome {
        try await InvoiceSender(modelContainer: modelContainer)
            .settleFoundInTheMailbox(lost, as: found, weighedAgainst: weighedAgainst, now: now)
    }

    func correctionsToCheck() throws -> [CorrectionToCheck] {
        try modelContainer.reading { try SendsWaitingOnGmail.corrections(in: $0) }
    }

    func settleCorrection(_ lost: CorrectionToCheck, as found: SentMailFound, weighedAgainst: Set<UUID>,
                          now: Date) async throws -> CorrectionSender.FoundOutcome {
        try await CorrectionSender(modelContainer: modelContainer)
            .settleFoundInTheMailbox(lost, as: found, weighedAgainst: weighedAgainst, now: now)
    }

    func resendsToCheck() throws -> [ResendToCheck] {
        try modelContainer.reading { try SendsWaitingOnGmail.resends(in: $0) }
    }

    func settleResend(_ resend: ResendToCheck, as found: SentMailFound, weighedAgainst: Set<UUID>) async throws
        -> InvoiceSender.ResendSettled {
        try await InvoiceSender(modelContainer: modelContainer)
            .settleResend(resend, as: found, weighedAgainst: weighedAgainst)
    }
}
