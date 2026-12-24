import Foundation
import SwiftData

extension ProblemKind {
    static let gmailCouldNotBeSetUp = ProblemKind("invoice-sent.gmail-could-not-be-set-up")
    static let sendCheckCouldNotReadInvoices = ProblemKind("invoice-sent.could-not-read-invoices")
    static let sendCouldNotBeDetermined = ProblemKind("invoice-sent.could-not-determine")
    static let sendWaitingOnGmailCheck = ProblemKind("invoice-sent.waiting-on-gmail-check")

    static let noLongerRaisedByTheSentCheck: Set<ProblemKind> = [.sendCouldNotBeDetermined, .sendWaitingOnGmailCheck]
}

enum SentFolderMailbox {
    case readable(any GmailMailboxReading)
    case notSignedIn
    case couldNotSetUp(reason: String)
}

@MainActor
final class SentFolderCheck {
    typealias Mailbox = @MainActor () -> SentFolderMailbox
    typealias Sleep = @Sendable (Duration) async throws -> Void

    static let interval: Duration = .seconds(3_600)
    static let sendsPerPass = 50

    private let recorder: any SentFolderRecording
    private let mailbox: Mailbox
    private let problems: ProblemsStore
    private let now: () -> Date
    private let hasPassed: @MainActor (SentMatchKind) -> Bool
    private let launchedAt: Date
    private let perPass: Int
    private let sleep: Sleep
    private var nextFirstSend = 0
    private var nextCorrection = 0
    private var nextResend = 0
    private var running: Task<Void, Never>?

    init(recorder: any SentFolderRecording, mailbox: @escaping Mailbox, problems: ProblemsStore,
         now: @escaping () -> Date, hasPassed: @escaping @MainActor (SentMatchKind) -> Bool, launchedAt: Date? = nil,
         sendsPerPass: Int = SentFolderCheck.sendsPerPass,
         sleep: @escaping Sleep = { try await Task.sleep(for: $0) }) {
        self.recorder = recorder
        self.mailbox = mailbox
        self.problems = problems
        self.now = now
        self.hasPassed = hasPassed
        self.launchedAt = launchedAt ?? now()
        self.perPass = max(1, sendsPerPass)
        self.sleep = sleep
    }

    convenience init(over container: ModelContainer, problems: ProblemsStore, now: @escaping () -> Date,
                     probePass: SentMatchProbePass) {
        self.init(recorder: SentFolderRecorder(modelContainer: container),
                  mailbox: { OvationGmail.mailbox(connection: { try OvationGmail.authManager() }) },
                  problems: problems, now: now, hasPassed: { probePass.hasPassed($0) })
    }

    func start() {
        guard running == nil else { return }
        running = Task { await self.run() }
    }

    func stop() {
        running?.cancel()
        running = nil
    }

    func run() async {
        while !Task.isCancelled {
            await pass()
            do { try await sleep(Self.interval) } catch { return }
        }
    }

    func pass() async {
        resolveWhatIsNoLongerRaised()
        var failure: (any Error)?
        var firstSends: [LostSendToCheck] = []
        var corrections: [CorrectionToCheck] = []
        var resends: [ResendToCheck] = []
        do { firstSends = try await recorder.lostSendsToCheck() } catch { failure = failure ?? error }
        do { corrections = try await recorder.correctionsToCheck() } catch { failure = failure ?? error }
        do { resends = try await recorder.resendsToCheck() } catch { failure = failure ?? error }
        sayWhetherTheInvoicesCouldBeRead(failure)

        guard SentMatchKind.allCases.contains(where: hasPassed) else { return }
        let access = mailbox()
        sayWhetherGmailCanBeSetUp(access)
        guard case .readable(let mailbox) = access else { return }

        if hasPassed(.firstSend) {
            guard await settle(ended(firstSends, begunAt: \.send.startedAt), from: mailbox) else { return }
        }
        if hasPassed(.correction) {
            guard await settle(ended(corrections, begunAt: \.attempt.startedAt), from: mailbox) else { return }
        }
        await settle(ended(resends, begunAt: \.since).filter { hasPassed($0.kind) }, from: mailbox)
    }

    private func ended<Send>(_ sends: [Send], begunAt: KeyPath<Send, Date>) -> [Send] {
        let moment = now()
        return sends.filter { Self.hasEnded(begunAt: $0[keyPath: begunAt], now: moment, launchedAt: launchedAt) }
    }

    nonisolated static func hasEnded(begunAt begun: Date, now: Date, launchedAt: Date) -> Bool {
        begun < launchedAt || now.timeIntervalSince(begun) >= SentFolderMatch.sendUnderWayAtMost
    }

    private static func turn<Item>(of items: [Item], from next: inout Int, taking perPass: Int) -> [Item] {
        guard !items.isEmpty else { return [] }
        let start = next % items.count
        let count = min(perPass, items.count)
        next = start + count
        return (0..<count).map { items[(start + $0) % items.count] }
    }

    private func settle(_ firstSends: [LostSendToCheck], from mailbox: any GmailMailboxReading) async -> Bool {
        for lost in Self.turn(of: firstSends, from: &nextFirstSend, taking: perPass) {
            let verdict = await SentFolderMatch.read(
                number: lost.number,
                addressedTo: .whoTheSendWentTo(ClientAddresses(fields: lost.send.destination)),
                within: SentFolderMatch.window(from: lost.send.startedAt), recorded: lost.recordedGmailIDs,
                from: mailbox).verdict
            if verdict == .mailboxUnreachable { return false }
            guard case .sentByUser(let gmailMessageID, let at) = verdict else { continue }
            _ = try? await recorder.settleSend(lost, foundAt: at, gmailMessageID: gmailMessageID, now: now())
        }
        return true
    }

    private func settle(_ corrections: [CorrectionToCheck], from mailbox: any GmailMailboxReading) async -> Bool {
        for lost in Self.turn(of: corrections, from: &nextCorrection, taking: perPass) {
            let verdict = await SentFolderMatch.readCorrection(
                number: lost.number,
                addressedTo: .whoTheSendWentTo(ClientAddresses(fields: lost.attempt.destination)),
                within: SentFolderMatch.window(from: lost.attempt.startedAt), recorded: lost.recordedGmailIDs,
                from: mailbox).verdict
            if verdict == .mailboxUnreachable { return false }
            guard case .sentByUser(let gmailMessageID, let at) = verdict else { continue }
            _ = try? await recorder.settleCorrection(lost, foundAt: at, gmailMessageID: gmailMessageID, now: now())
        }
        return true
    }

    private func settle(_ resends: [ResendToCheck], from mailbox: any GmailMailboxReading) async {
        var readings: [(ResendToCheck, ResendReading)] = []
        for resend in Self.turn(of: resends, from: &nextResend, taking: perPass) {
            let reading = await UnconfirmedResends.read(resend, from: mailbox)
            if reading == .stopped(.mailboxUnreachable) { break }
            readings.append((resend, reading))
        }
        for (resend, verdict) in zip(readings.map(\.0), UnconfirmedResends.verdicts(for: readings)) {
            _ = try? await recorder.settleResend(resend, as: verdict)
        }
    }

    private func resolveWhatIsNoLongerRaised() {
        for problem in problems.open where ProblemKind.noLongerRaisedByTheSentCheck.contains(problem.kind) {
            _ = problems.resolve(problem.id, because: "Ovation no longer checks Gmail for invoices it did not send",
                                 now: now())
        }
    }

    private func sayWhetherTheInvoicesCouldBeRead(_ failure: (any Error)?) {
        say(.sendCheckCouldNotReadInvoices,
            failure.map { Self.couldNotReadSentence(reason: $0.localizedDescription) },
            resolvedBecause: "the hourly check could read the invoices again")
    }

    private func sayWhetherGmailCanBeSetUp(_ access: SentFolderMailbox) {
        var sentence: String?
        if case .couldNotSetUp(let reason) = access { sentence = Self.couldNotSetUpSentence(reason: reason) }
        say(.gmailCouldNotBeSetUp, sentence, resolvedBecause: "the Gmail sign in could be set up again")
    }

    private func say(_ kind: ProblemKind, _ sentence: String?, resolvedBecause reason: String) {
        let id = Problem.identity(kind: kind, subject: nil)
        if let sentence {
            _ = problems.raise(kind: kind, subject: nil, sentence: sentence, now: now(),
                               ifOpenAndRead: .updateQuietly)
        } else if problems.open.contains(where: { $0.id == id }) {
            _ = problems.resolve(id, because: reason, now: now())
        }
    }

    static func couldNotReadSentence(reason: String) -> String {
        "Ovation could not read its invoices for the hourly Gmail check (\(reason)), so the check "
            + "settled nothing. It tries again every hour."
    }

    static func couldNotSetUpSentence(reason: String) -> String {
        "Ovation could not set up its Gmail sign in (\(reason)), so it cannot look in Gmail for a send "
            + "it lost touch with. It tries again every hour."
    }
}
