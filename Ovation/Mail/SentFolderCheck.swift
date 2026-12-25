import Foundation
import SwiftData

extension ProblemKind {
    static let gmailCouldNotBeSetUp = ProblemKind("invoice-sent.gmail-could-not-be-set-up")
    static let gmailCouldNotBeRead = ProblemKind("invoice-sent.gmail-could-not-be-read")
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
    private var looks = Looks(nothingToLookFor: false)
    private var running: Task<Void, Never>?
    private var notices: StoreWriteNotices?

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
                     sentMatch: SentMatchPasses) {
        self.init(recorder: SentFolderRecorder(modelContainer: container),
                  mailbox: { OvationGmail.mailbox(connection: { try OvationGmail.authManager() }) },
                  problems: problems, now: now, hasPassed: { sentMatch.hasPassed($0) })
        notices = StoreWriteNotices(container: container) { [weak self] in
            Task { await self?.takeOffWhatIsSettled() }
        }
    }

    func start() {
        guard running == nil else { return }
        running = Task { await self.run() }
    }

    func stop() {
        running?.cancel()
        running = nil
        notices?.stop()
    }

    func run() async {
        while !Task.isCancelled {
            await pass()
            do { try await sleep(Self.interval) } catch { return }
        }
    }

    func pass() async {
        resolveWhatIsNoLongerRaised()
        var unread: [(emails: String, error: any Error)] = []
        var firstSends: [LostSendToCheck] = []
        var corrections: [CorrectionToCheck] = []
        var resends: [ResendToCheck] = []
        do {
            keepOnly(try await recorder.everySendWaiting())
            firstSends = try await recorder.lostSendsToCheck()
            if !firstSends.contains(where: \.wasNeverAnswered) {
                say(.lookNotRecorded, nil, resolvedBecause: "no lost send is left to look for")
            }
        } catch { unread.append(("invoices", error)) }
        do { corrections = try await recorder.correctionsToCheck() } catch { unread.append(("corrections", error)) }
        do { resends = try await recorder.resendsToCheck() } catch { unread.append(("reminders and copies", error)) }
        say(.sendCheckCouldNotReadInvoices,
            unread.first.map { Self.couldNotReadSentence(unread.map(\.emails), reason: $0.error.localizedDescription) },
            resolvedBecause: "the hourly check could read the invoices again")

        guard SentMatchKind.allCases.contains(where: hasPassed) else { return }
        let access = mailbox()
        sayWhetherGmailCanBeSetUp(access)
        guard case .readable(let mailbox) = access else { return }

        let nothingToLookFor = unread.isEmpty && !(hasPassed(.firstSend) && !firstSends.isEmpty)
            && !(hasPassed(.correction) && !corrections.isEmpty) && !resends.contains { hasPassed($0.mail.kind) }
        looks = Looks(nothingToLookFor: nothingToLookFor)
        defer { sayWhetherGmailCouldBeRead() }
        if hasPassed(.firstSend) {
            let looked = await look(for: firstSends, from: \.nextFirstSend, in: mailbox) { [recorder, now] in
                try await recorder.settleSend($0, as: $1, weighedAgainst: $2, now: now()) != .nothingToSettle
            }
            await recordLooks(foundNothing: looked.foundNothing, couldNotTell: looked.couldNotTell)
            guard looked.reachedGmail else { return }
        }
        if hasPassed(.correction) {
            let looked = await look(for: corrections, from: \.nextCorrection, in: mailbox) { [recorder, now] in
                try await recorder.settleCorrection($0, as: $1, weighedAgainst: $2, now: now()) != .nothingToSettle
            }
            guard looked.reachedGmail else { return }
        }
        _ = await look(for: resends.filter { hasPassed($0.mail.kind) }, from: \.nextResend, in: mailbox) { [recorder] in
            try await recorder.settleResend($0, as: $1, weighedAgainst: $2) != .nothingToSettle
        }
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

    private func look<Send: SendLookedFor>(
        for sends: [Send], from next: ReferenceWritableKeyPath<SentFolderCheck, Int>, in mailbox: any GmailMailboxReading,
        settling settle: (Send, SentMailFound, Set<UUID>) async throws -> Bool
    ) async -> (reachedGmail: Bool, foundNothing: [Send], couldNotTell: [Send]) {
        let moment = now()
        let ended = sends.filter { Self.hasEnded(begunAt: $0.mail.begunAt, now: moment, launchedAt: launchedAt) }
        var reachedGmail = true
        var looked: [Send] = []
        var readings: [(SentMailToFind, SentMailReading)] = []
        for send in Self.turn(of: ended, from: &self[keyPath: next], taking: perPass) {
            let reading = await SentFolderMatch.read(send.mail, from: mailbox)
            guard reading != .stopped(.mailboxUnreachable) else {
                reachedGmail = false
                looks.reachedGmail = false
                break
            }
            if reading.gmailAnswered { looks.gmailAnswered = true }
            looked.append(send)
            readings.append((send.mail, reading))
        }
        var foundNothing: [Send] = []
        var couldNotTell: [Send] = []
        let judged = Array(zip(looked, SentFolderMatch.verdicts(for: readings)))
        let shown = Set(judged.filter { $1.showsAMessage }.map(\.0.namedInProblemsAs))
        for (send, verdict) in judged {
            let (email, id) = (send.namedInProblemsAs.email, send.namedInProblemsAs.id)
            switch verdict {
            case .found(let mail, _), .sharedWithAnotherSend(let mail):
                await record(FoundNotRecorded(email: email, id: id, number: send.mail.number, client: send.client,
                                              foundAt: mail.at)) {
                    guard try await settle(send, mail, verdict.weighedAgainst) else {
                        couldNotTell.append(send)
                        return false
                    }
                    return true
                }
            case .notInSent:
                foundNothing.append(send)
                if !shown.contains(send.namedInProblemsAs) {
                    clear(email, id, foundBetween: SentFolderMatch.window(from: send.mail.begunAt))
                }
            case .cannotTell(let doubt):
                if doubt.cameFromReadingGmail { couldNotTell.append(send) }
            case .gmailCouldNotBeRead(let status):
                looks.unread = looks.unread ?? Self.couldNotBeReadSentence(status: status)
            case .mailboxUnreachable:
                break
            }
        }
        return (reachedGmail, foundNothing, couldNotTell)
    }

    private func recordLooks(foundNothing: [LostSendToCheck], couldNotTell: [LostSendToCheck]) async {
        guard (foundNothing + couldNotTell).contains(where: \.wasNeverAnswered) else { return }
        do {
            try await recorder.recordLooks(foundNothing: foundNothing, couldNotTell: couldNotTell, at: now())
            say(.lookNotRecorded, nil, resolvedBecause: "a later look could be saved")
        } catch {
            say(.lookNotRecorded, Self.lookNotSavedSentence(reason: error.localizedDescription), resolvedBecause: "")
        }
    }

    private func record(_ found: FoundNotRecorded, saving: () async throws -> Bool) async {
        do {
            if try await saving() { clear(found.email, found.id) }
        } catch {
            let moment = now()
            _ = problems.raise(kind: .foundSendNotRecorded, subject: found.subject,
                               sentence: found.sentence(because: error, readOn: .stamping(moment)),
                               now: moment, ifOpenAndRead: .updateQuietly)
            await takeOffWhatIsSettled()
            guard let subject = found.unconfirmedSubject else { return }
            let unconfirmed = Problem.identity(kind: .sendUnconfirmed, subject: subject)
            if problems.open.contains(where: { $0.id == unconfirmed }) {
                _ = problems.resolve(unconfirmed, because: "Gmail shows the send went out", now: now())
            }
        }
    }

    private func clear(_ email: FoundNotRecorded.Email, _ id: UUID, foundBetween window: ClosedRange<Date>? = nil) {
        clearFound(because: "the email is recorded, or Gmail no longer shows it") {
            $0.email == email && $0.id == id && window?.contains($0.foundAt) != false
        }
    }

    private func takeOffWhatIsSettled() async {
        guard !problems.open.foundNotRecorded.isEmpty,
              let waiting = try? await recorder.everySendWaiting() else { return }
        keepOnly(waiting)
    }

    private func keepOnly(_ waiting: Set<WaitingSend>) {
        clearFound(because: "Ovation no longer waits for the email") { found in
            !waiting.contains { $0.isTheOne(in: found) }
        }
    }

    private func clearFound(because reason: String, where settled: (FoundNotRecorded.Named) -> Bool) {
        for problem in problems.open where problem.kind == .foundSendNotRecorded {
            guard let named = FoundNotRecorded.named(by: problem.subject), settled(named) else { continue }
            _ = problems.resolve(problem.id, because: reason, now: now())
        }
    }

    private func resolveWhatIsNoLongerRaised() {
        for problem in problems.open where ProblemKind.noLongerRaisedByTheSentCheck.contains(problem.kind) {
            _ = problems.resolve(problem.id, because: "Ovation no longer checks Gmail for invoices it did not send",
                                 now: now())
        }
    }

    private func sayWhetherGmailCanBeSetUp(_ access: SentFolderMailbox) {
        var sentence: String?
        if case .couldNotSetUp(let reason) = access { sentence = Self.couldNotSetUpSentence(reason: reason) }
        say(.gmailCouldNotBeSetUp, sentence, resolvedBecause: "the Gmail sign in could be set up again")
    }

    private struct Looks {
        let nothingToLookFor: Bool
        var gmailAnswered = false
        var reachedGmail = true
        var unread: String?
    }

    private func sayWhetherGmailCouldBeRead() {
        guard looks.unread != nil || (looks.reachedGmail && (looks.gmailAnswered || looks.nothingToLookFor))
        else { return }
        say(.gmailCouldNotBeRead, looks.unread, resolvedBecause: "Gmail could be read, or no email is left to look for")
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

    static func couldNotReadSentence(_ emails: [String], reason: String) -> String {
        "Ovation could not read which \(emails.joined(separator: ", or which ")) it lost touch with Gmail while "
            + "sending (\(reason)), so the hourly check did not look for those. It tries again every hour."
    }

    static func couldNotBeReadSentence(status: Int?) -> String {
        (status.map { "Gmail answered Ovation's look in its Sent folder with an error (\($0))" }
            ?? "Ovation could not read Gmail's answer to its look in the Sent folder")
            + ", so an email it lost touch with may have gone out without Ovation knowing. It tries again every hour."
    }

    static func lookNotSavedSentence(reason: String) -> String {
        "Ovation looked in Gmail's Sent folder and could not save when it looked (\(reason)), so an invoice may say "
            + "it has not looked when it has. It tries again every hour."
    }

    static func couldNotSetUpSentence(reason: String) -> String {
        "Ovation could not set up its Gmail sign in (\(reason)), so it cannot look in Gmail for a send "
            + "it lost touch with. It tries again every hour."
    }
}
