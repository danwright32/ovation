// ovation#45, PRD 5.10a. Reading the mailbox again for every invoice whose send is not
// settled, so a send settles itself or is flagged within a day.
//
// AT LAUNCH AND EVERY HOUR WHILE THE APP IS OPEN. An invoice sent from Spark is only
// ever found by reading Gmail, and a reading that could not answer may answer later.
//
// A LOST CORRECTION IS LOOKED FOR IN THE SAME PASS (ovation#1002, Dan's Q4 on
// ovation#952): one whose send Ovation began and never heard the answer to, from a
// crash, a quit or a Gmail that did not answer. Gmail drops the Message-ID Ovation
// sets, so only the correction's own search can find it, and one found is settled as
// found, by the correction sender. Not before the sent match probe has also measured
// that search on this Mac (`SentMatchProbePass.hasPassedForCorrections`), and not
// while the send may still be under way in this session (`sendUnderWayAtMost`).
//
// A REMINDER OR COPY GMAIL NEVER ANSWERED IS LOOKED FOR IN THE SAME PASS
// (ovation#1150), once the probe has passed and once its send cannot still be under
// way, and confirmed by `UnconfirmedResends`' rules, never removed by one.
//
// WHAT ONE PASS COSTS GMAIL, stated so it can be checked against the quota: at most
// `invoicesPerPass` numbers and as many lost corrections, each one search and at most
// `SentFolderMatch.candidatesRead` message reads, and as many unanswered resends, each
// one such search, one call at a time. A pass over more than that takes up
// the rest on the next.
//
// A PASS THAT CANNOT READ GMAIL WRITES NOTHING FROM GMAIL (Dan, ovation#45): no sign
// in for the read scope, or a Gmail that cannot be reached, says nothing about any
// invoice. The shared number rule is still written once the probe has passed (below),
// because it is decided from the store and never from Gmail.
//
// NOTHING IS RECORDED UNTIL THE SENT MATCH PROBE HAS PASSED ON THIS MAC (Dan,
// ovation#45). The match is unproven against a real mailbox until then, so a pass still
// reads Gmail but writes no status, the shared number rule included, and raises nothing
// alarming: an invoice stuck for over a day is named with a sentence saying Ovation is
// waiting for its Gmail check to be confirmed. `SentMatchProbePass` is read each pass,
// so the first pass after the probe records its pass records as below.
//
// A SIGN IN THAT CANNOT EVEN BE BUILT IS RAISED, not taken for no sign in: one is
// Dan's to renew at the next Send, the other leaves every pass reading nothing until
// somebody looks, so it is raised, updated quietly by each pass that still cannot
// build one, and clears itself when a pass can.
//
// A STORE THAT CANNOT BE READ IS RAISED THE SAME WAY, whether or not the probe has
// passed, since it is no claim about Gmail: such a pass settles nothing, keeps every
// notice it raised before, and the next pass that reads the invoices clears it.
//
// THE PROBLEM IT RAISES CLEARS ITSELF. An invoice could not determine for over a day
// is raised by number, and every pass resolves the problem for any invoice no
// longer stuck, because the pass re-checks the whole condition anyway (the problems
// list's convention, as `HeldMoneyPass`). An open problem is updated quietly, so a
// notice Dan has read stays read while its reason, time and count stay current.
import Foundation
import SwiftData

extension ProblemKind {
    /// An invoice whose send Ovation could not determine from Gmail for over a day.
    static let sendCouldNotBeDetermined = ProblemKind("invoice-sent.could-not-determine")
    /// Ovation's Gmail sign in could not even be built, so no pass reads Gmail.
    static let gmailCouldNotBeSetUp = ProblemKind("invoice-sent.gmail-could-not-be-set-up")
    /// An invoice stuck for over a day while the sent match probe has not yet passed on
    /// this Mac, so nothing is recorded from Gmail for it.
    static let sendWaitingOnGmailCheck = ProblemKind("invoice-sent.waiting-on-gmail-check")
    /// A pass could not read the invoices from the store, so it settled nothing and left
    /// what it raised before as it was.
    static let sendCheckCouldNotReadInvoices = ProblemKind("invoice-sent.could-not-read-invoices")
}

/// What a pass has to read Gmail with.
enum SentFolderMailbox {
    case readable(any GmailMailboxReading)
    /// No sign in for every approved scope, or a build that may not reach Gmail. Not a
    /// failure: the next Send asks Dan to sign in.
    case notSignedIn
    /// The sign in could not be built at all, and why.
    case couldNotSetUp(reason: String)
}

@MainActor
final class SentFolderCheck {
    typealias Mailbox = @MainActor () -> SentFolderMailbox
    typealias Sleep = @Sendable (Duration) async throws -> Void

    static let interval: Duration = .seconds(3_600)
    /// How long a send begun in this session (a correction, a reminder or a copy) may
    /// still be waiting on Gmail; `UnconfirmedResends.window` is this value. It must stay longer than the longest a send can take, which ends with
    /// the timeouts of its Gmail calls (backstage's `GmailNetworking`): a send begun
    /// longer ago than this has then ended, and one left unsettled was lost. A send
    /// begun before the check started was lost with the session it began in.
    nonisolated static let sendUnderWayAtMost: TimeInterval = 600
    /// How long an invoice may stay could not determine before it is raised.
    static let stuckAfter: TimeInterval = 86_400
    static let invoicesPerPass = 50

    private let recorder: any SentFolderRecording
    private let mailbox: Mailbox
    private let problems: ProblemsStore
    private let now: () -> Date
    /// Whether the sent match probe has passed on this Mac, read at the start of each pass.
    private let mayRecord: @MainActor () -> Bool
    /// Whether it has also measured a correction's own search, read the same way.
    private let maySettleCorrections: @MainActor () -> Bool
    /// When the check started, which a correction's send begun earlier was lost before.
    private let launchedAt: Date
    private let perPass: Int
    private let sleep: Sleep
    /// Where the next pass starts in the list of numbers, so a list longer than one
    /// pass is read in turn rather than its head over and over.
    private var nextStart = 0
    /// The same, in the list of lost corrections.
    private var nextCorrectionStart = 0
    /// The same, in the list of reminders and copies waiting on Gmail.
    private var nextResendStart = 0
    private var running: Task<Void, Never>?

    /// - Parameter launchedAt: when the check started, by default the moment it is made.
    init(recorder: any SentFolderRecording, mailbox: @escaping Mailbox, problems: ProblemsStore,
         now: @escaping () -> Date, mayRecord: @escaping @MainActor () -> Bool,
         maySettleCorrections: @escaping @MainActor () -> Bool, launchedAt: Date? = nil,
         invoicesPerPass: Int = SentFolderCheck.invoicesPerPass,
         sleep: @escaping Sleep = { try await Task.sleep(for: $0) }) {
        self.recorder = recorder
        self.mailbox = mailbox
        self.problems = problems
        self.now = now
        self.mayRecord = mayRecord
        self.maySettleCorrections = maySettleCorrections
        self.launchedAt = launchedAt ?? now()
        self.perPass = max(1, invoicesPerPass)
        self.sleep = sleep
    }

    /// Over the real store and Ovation's own Gmail sign in, built afresh each pass and
    /// never connected, so no pass opens a browser.
    convenience init(over container: ModelContainer, problems: ProblemsStore, now: @escaping () -> Date,
                     probePass: SentMatchProbePass) {
        self.init(recorder: SentFolderRecorder(modelContainer: container),
                  mailbox: { OvationGmail.mailbox(connection: { try OvationGmail.authManager() }) },
                  problems: problems, now: now, mayRecord: { probePass.hasPassed },
                  maySettleCorrections: { probePass.hasPassedForCorrections })
    }

    /// Starts the loop, once: a pass now, then one every hour until `stop()`.
    func start() {
        guard running == nil else { return }
        running = Task { await self.run() }
    }

    func stop() {
        running?.cancel()
        running = nil
    }

    /// A pass, then a pass after every interval, until the sleep is cancelled.
    func run() async {
        while !Task.isCancelled {
            await pass()
            do { try await sleep(Self.interval) } catch { return }
        }
    }

    /// One reading of every unsettled invoice this pass reaches, then the problems.
    func pass() async {
        let recording = mayRecord()
        // A READ THAT FAILED IS NOT AN EMPTY LIST: it is raised, and the pass writes
        // nothing from it, so a store that cannot be read never looks like a healthy
        // pass with nothing to check.
        var unreadable: (any Error)?
        var numbers: [InvoiceToCheck] = []
        do { numbers = try await recorder.numbersToCheck() } catch { unreadable = error }
        // A SHARED NUMBER IS DECIDED FROM THE STORE, before and without Gmail, so it
        // costs no call and does not wait on a sign in. Every one is written each
        // pass; a write that failed is tried again on the next.
        if recording {
            for shared in numbers where shared.sharesItsNumber {
                _ = try? await recorder.recordSharedNumber(shared.number, now: now())
            }
        }
        let readable = numbers.filter { !$0.sharesItsNumber }
        let access = mailbox()
        if recording { sayWhetherGmailCanBeSetUp(access) }
        if case .readable(let mailbox) = access {
            var reachable = true
            for invoice in Self.turn(of: readable, from: &nextStart, taking: perPass) {
                // ONLY A MESSAGE ADDRESSED TO THE INVOICE'S CLIENT COUNTS (PRD 1g), so a
                // test email left in Gmail under this number settles nothing.
                let verdict = await SentFolderMatch.read(number: invoice.number,
                                                         addressedTo: .client(invoice.client),
                                                         recorded: invoice.recordedGmailIDs,
                                                         from: mailbox).verdict
                if verdict == .mailboxUnreachable {
                    reachable = false
                    break
                }
                guard recording else { continue }
                // A WRITE THAT FAILED IS READ AGAIN NEXT PASS, which rereads the
                // invoice from scratch, so the finding is not lost.
                _ = try? await recorder.record(verdict, number: invoice.number, now: now())
            }
            if reachable, recording, maySettleCorrections(),
               let error = await settleLostCorrections(from: mailbox) {
                unreadable = unreadable ?? error
            }
            if reachable, recording, let error = await settleUnconfirmedResends(from: mailbox) {
                unreadable = unreadable ?? error
            }
        }
        if let error = await sayWhatIsStuck(waitingOnTheProbe: !recording) { unreadable = unreadable ?? error }
        sayWhetherTheInvoicesCouldBeRead(unreadable)
    }

    private func sayWhetherTheInvoicesCouldBeRead(_ failure: (any Error)?) {
        let moment = now()
        let id = Problem.identity(kind: .sendCheckCouldNotReadInvoices, subject: nil)
        let open = problems.open.contains { $0.id == id }
        if let failure {
            _ = problems.raise(kind: .sendCheckCouldNotReadInvoices, subject: nil,
                               sentence: Self.couldNotReadSentence(reason: failure.localizedDescription),
                               now: moment, ifOpenAndRead: .updateQuietly)
        } else if open {
            _ = problems.resolve(id, because: "the hourly check could read the invoices again", now: moment)
        }
    }

    /// This pass's share of `items`, starting where the last pass stopped.
    private static func turn<Item>(of items: [Item], from next: inout Int, taking perPass: Int) -> [Item] {
        guard !items.isEmpty else { return [] }
        let start = next % items.count
        let count = min(perPass, items.count)
        next = start + count
        return (0..<count).map { items[(start + $0) % items.count] }
    }

    /// Looks for each lost correction with its own search, and hands the correction
    /// sender each one found. A read of the corrections that failed is handed back.
    ///
    /// ONLY A MESSAGE THE CORRECTION'S OWN SEND COULD BE COUNTS: really sent, to one
    /// of the addresses that send went to, at or after the moment it began. Nothing
    /// else writes anything, so a search that matched nothing, or matched another
    /// message, leaves the correction waiting.
    private func settleLostCorrections(from mailbox: any GmailMailboxReading) async -> (any Error)? {
        let listed: [CorrectionToCheck]
        do { listed = try await recorder.correctionsToCheck() } catch { return error }
        let moment = now()
        let lost = listed.filter { Self.mayBeLost($0.attempt, now: moment, launchedAt: launchedAt) }
        for correction in Self.turn(of: lost, from: &nextCorrectionStart, taking: perPass) {
            let verdict = await SentFolderMatch.readCorrection(
                number: correction.number,
                addressedTo: .client(ClientAddresses(fields: correction.attempt.destination)),
                sentSince: correction.attempt.startedAt, recorded: correction.recordedGmailIDs,
                from: mailbox).verdict
            if verdict == .mailboxUnreachable { break }
            guard case .sentByUser(let gmailMessageID, let at) = verdict else { continue }
            // A SAVE THAT THREW IS LOOKED FOR AGAIN NEXT PASS, and found again, so
            // the finding is not lost; the correction stays waiting, and is raised
            // in the problems list, until then. One found but not applied is already
            // recorded as sent, and the launch's pass or opening the invoice puts its
            // charges on, so no outcome needs anything more here.
            _ = try? await recorder.settleCorrection(correction, foundAt: at, gmailMessageID: gmailMessageID,
                                                     now: now())
        }
        return nil
    }

    /// Looks for each reminder or copy Gmail never answered and hands the invoice
    /// sender what was found (ovation#1150, `UnconfirmedResends`). A read of them
    /// that failed is handed back. One begun in this session too recently to have
    /// ended is not looked for.
    ///
    /// EVERY ONE IS READ BEFORE ANY IS SETTLED (ovation#1165), so the rows read are
    /// decided together by Gmail's ids, and two sends close in time are each
    /// settled onto their own message rather than both left for being close.
    private func settleUnconfirmedResends(from mailbox: any GmailMailboxReading) async -> (any Error)? {
        let listed: [ResendToCheck]
        do { listed = try await recorder.resendsToCheck() } catch { return error }
        let moment = now()
        let ended = listed.filter { Self.hasEnded(begunAt: $0.since, now: moment, launchedAt: launchedAt) }
        var readings: [(ResendToCheck, ResendReading)] = []
        for resend in Self.turn(of: ended, from: &nextResendStart, taking: perPass) {
            let reading = await UnconfirmedResends.read(resend, from: mailbox)
            if reading == .stopped(.mailboxUnreachable) { break }
            readings.append((resend, reading))
        }
        for (resend, verdict) in zip(readings.map(\.0), UnconfirmedResends.verdicts(for: readings)) {
            // A SAVE THAT THREW IS LOOKED FOR AGAIN NEXT PASS, the row unchanged.
            _ = try? await recorder.settleResend(resend, as: verdict)
        }
        return nil
    }

    /// Whether a send begun at `attempt.startedAt` has ended unsettled, rather than
    /// still waiting on Gmail in this session.
    static func mayBeLost(_ attempt: SendAttempt, now: Date, launchedAt: Date) -> Bool {
        hasEnded(begunAt: attempt.startedAt, now: now, launchedAt: launchedAt)
    }

    /// Whether a send begun at `begun` can no longer be waiting on Gmail: it began
    /// before this launch, or longer ago than `sendUnderWayAtMost`. The one rule for
    /// a correction's send and a reminder's or a copy's.
    nonisolated static func hasEnded(begunAt begun: Date, now: Date, launchedAt: Date) -> Bool {
        begun < launchedAt || now.timeIntervalSince(begun) >= sendUnderWayAtMost
    }

    private func sayWhetherGmailCanBeSetUp(_ access: SentFolderMailbox) {
        let moment = now()
        let id = Problem.identity(kind: .gmailCouldNotBeSetUp, subject: nil)
        let open = problems.open.contains { $0.id == id }
        switch access {
        case .couldNotSetUp(let reason):
            _ = problems.raise(kind: .gmailCouldNotBeSetUp, subject: nil,
                               sentence: Self.couldNotSetUpSentence(reason: reason), now: moment,
                               ifOpenAndRead: .updateQuietly)
        case .readable, .notSignedIn:
            guard open else { return }
            _ = problems.resolve(id, because: "the Gmail sign in could be set up again", now: moment)
        }
    }

    /// What Dan reads while the probe has not passed: nothing is wrong that he must fix,
    /// and nothing from Gmail will settle the invoice until the check is confirmed.
    static func waitingSentence(number: Int64) -> String {
        "Ovation cannot yet tell whether invoice \(String(number)) went to the client: it is "
            + "waiting for its Gmail check to be confirmed on this Mac before it settles sends from Gmail. "
            + "Until then the invoice cannot be changed or sent again."
    }

    static func couldNotReadSentence(reason: String) -> String {
        "Ovation could not read its invoices for the hourly Gmail check (\(reason)), so the check "
            + "settled nothing and the notices about unsent invoices may be out of date. It tries again every hour."
    }

    static func couldNotSetUpSentence(reason: String) -> String {
        "Ovation could not set up its Gmail sign in (\(reason)), so it cannot check Gmail for "
            + "invoices sent from outside Ovation. It tries again every hour."
    }

    /// Names every invoice stuck for over a day under the kind that fits whether the
    /// probe has passed, and resolves the other kind, so the notice changes the pass the
    /// probe's pass is first read. A read that fails changes nothing and is handed back.
    private func sayWhatIsStuck(waitingOnTheProbe: Bool) async -> (any Error)? {
        let stuck: [StuckInvoice]
        do { stuck = try await recorder.stuck() } catch { return error }
        let moment = now()
        let kind: ProblemKind = waitingOnTheProbe ? .sendWaitingOnGmailCheck : .sendCouldNotBeDetermined
        let overADay = stuck.filter { moment.timeIntervalSince($0.since) > Self.stuckAfter }
        let subjects = Set(overADay.map { String($0.number) })
        for problem in problems.open
        where problem.kind == .sendCouldNotBeDetermined || problem.kind == .sendWaitingOnGmailCheck {
            if problem.kind != kind {
                _ = problems.resolve(problem.id, because: waitingOnTheProbe
                                        ? "Ovation is waiting for its Gmail check to be confirmed"
                                        : "Ovation's Gmail check is confirmed on this Mac", now: moment)
                continue
            }
            guard let subject = problem.subject, !subjects.contains(subject) else { continue }
            _ = problems.resolve(problem.id, because: "invoice \(subject) is no longer waiting on Gmail",
                                 now: moment)
        }
        for invoice in overADay {
            let sentence = waitingOnTheProbe
                ? Self.waitingSentence(number: invoice.number)
                : Self.sentence(number: invoice.number, sharesItsNumber: invoice.sharesItsNumber)
            _ = problems.raise(kind: kind, subject: String(invoice.number), sentence: sentence, now: moment,
                               ifOpenAndRead: .updateQuietly)
        }
        return nil
    }

    /// What Dan reads. It claims only what was measured: Gmail did not show either way.
    /// A shared number is never read from Gmail. Canceling the invoice that was not
    /// sent frees the number (Dan, ovation#45); cancel refuses a send Ovation has not
    /// settled, which the shared number rule writes, so Mark unsent comes first. The
    /// check leaves Dan's Mark unsent standing (`SentFolderRecorder`), so a pass
    /// between his two steps does not undo the first.
    static func sentence(number: Int64, sharesItsNumber: Bool) -> String {
        if sharesItsNumber {
            return "Invoice \(String(number))'s number is also on another invoice, so Ovation cannot "
                + "tell from Gmail which of them went to the client, and does not check Gmail for it. "
                + "Of the invoices numbered \(String(number)), Mark unsent on the one that was not sent, "
                + "then cancel it; the next check then reads Gmail for the other. "
                + "Until then neither can be changed or sent again."
        }
        return "For over a day, Ovation has not been able to tell from Gmail whether invoice \(String(number)) "
            + "went to the client. Until that is settled the invoice cannot be changed or sent again. "
            + "Ovation checks Gmail every hour and marks it sent once Gmail shows it went. "
            + "If it never went, mark it unsent."
    }
}
