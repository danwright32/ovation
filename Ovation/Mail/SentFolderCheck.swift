// ovation#45, PRD 5.10a. Reading the mailbox again for every invoice whose send is not
// settled, so a send settles itself or is flagged within a day.
//
// AT LAUNCH AND EVERY HOUR WHILE THE APP IS OPEN. An invoice sent from Spark is only
// ever found by reading Gmail, and a reading that could not answer may answer later.
//
// WHAT ONE PASS COSTS GMAIL, stated so it can be checked against the quota: at most
// `invoicesPerPass` numbers, each one search and at most `SentFolderMatch.candidatesRead`
// message reads, one call at a time. A pass over more numbers than that takes up the
// rest on the next.
//
// A PASS THAT CANNOT READ GMAIL WRITES NOTHING (Dan, ovation#45): no sign in for the
// read scope, or a Gmail that cannot be reached, says nothing about any invoice.
//
// THE PROBLEM IT RAISES CLEARS ITSELF. An invoice could not determine for over a day
// is raised once, by number, and every pass resolves the problem for any invoice no
// longer stuck, because the pass re-checks the whole condition anyway (the problems
// list's convention, as `HeldMoneyPass`). An open problem is not raised again, so a
// notice Dan has read stays read.
import Foundation
import SwiftData

extension ProblemKind {
    /// An invoice whose send Ovation could not determine from Gmail for over a day.
    static let sendCouldNotBeDetermined = ProblemKind("invoice-sent.could-not-determine")
}

@MainActor
final class SentFolderCheck {
    typealias Mailbox = @MainActor () -> (any GmailMailboxReading)?
    typealias Sleep = @Sendable (Duration) async throws -> Void

    static let interval: Duration = .seconds(3_600)
    /// How long an invoice may stay could not determine before it is raised.
    static let stuckAfter: TimeInterval = 86_400
    static let invoicesPerPass = 50

    private let recorder: SentFolderRecorder
    private let mailbox: Mailbox
    private let problems: ProblemsStore
    private let now: () -> Date
    private let perPass: Int
    private let sleep: Sleep
    /// Where the next pass starts in the list of numbers, so a list longer than one
    /// pass is read in turn rather than its head over and over.
    private var nextStart = 0
    private var running: Task<Void, Never>?

    init(recorder: SentFolderRecorder, mailbox: @escaping Mailbox, problems: ProblemsStore,
         now: @escaping () -> Date, invoicesPerPass: Int = SentFolderCheck.invoicesPerPass,
         sleep: @escaping Sleep = { try await Task.sleep(for: $0) }) {
        self.recorder = recorder
        self.mailbox = mailbox
        self.problems = problems
        self.now = now
        self.perPass = max(1, invoicesPerPass)
        self.sleep = sleep
    }

    /// Over the real store and Ovation's own Gmail sign in, which it never opens.
    convenience init(over container: ModelContainer, problems: ProblemsStore, now: @escaping () -> Date) {
        self.init(recorder: SentFolderRecorder(modelContainer: container),
                  mailbox: { OvationGmail.mailbox(connection: { try OvationGmail.authManager() }) },
                  problems: problems, now: now)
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
        let numbers = (try? await recorder.numbersToCheck()) ?? []
        // A SHARED NUMBER IS DECIDED FROM THE STORE, before and without Gmail, so it
        // costs no call and does not wait on a sign in. Every one is written each
        // pass; a write that failed is tried again on the next.
        for shared in numbers where shared.sharesItsNumber {
            _ = try? await recorder.recordSharedNumber(shared.number, now: now())
        }
        let readable = numbers.filter { !$0.sharesItsNumber }
        if let mailbox = mailbox(), !readable.isEmpty {
            for invoice in turn(of: readable) {
                let verdict = await SentFolderMatch.read(number: invoice.number, from: mailbox).verdict
                if verdict == .mailboxUnreachable { break }
                // A WRITE THAT FAILED IS READ AGAIN NEXT PASS, which rereads the
                // invoice from scratch, so the finding is not lost.
                _ = try? await recorder.record(verdict, number: invoice.number, now: now())
            }
        }
        await sayWhatIsStuck()
    }

    /// This pass's share of the numbers, starting where the last pass stopped.
    private func turn(of numbers: [InvoiceToCheck]) -> [InvoiceToCheck] {
        let start = nextStart % numbers.count
        let count = min(perPass, numbers.count)
        nextStart = start + count
        return (0..<count).map { numbers[(start + $0) % numbers.count] }
    }

    private func sayWhatIsStuck() async {
        guard let stuck = try? await recorder.stuck() else { return }
        let moment = now()
        let overADay = stuck.filter { moment.timeIntervalSince($0.since) > Self.stuckAfter }
        let subjects = Set(overADay.map { String($0.number) })
        for problem in problems.open where problem.kind == .sendCouldNotBeDetermined {
            guard let subject = problem.subject, !subjects.contains(subject) else { continue }
            _ = problems.resolve(problem.id, because: "invoice \(subject) is no longer waiting on Gmail",
                                 now: moment)
        }
        for invoice in overADay {
            let id = Problem.identity(kind: .sendCouldNotBeDetermined, subject: String(invoice.number))
            guard !problems.open.contains(where: { $0.id == id }) else { continue }
            _ = problems.raise(kind: .sendCouldNotBeDetermined, subject: String(invoice.number),
                               sentence: Self.sentence(number: invoice.number), now: moment)
        }
    }

    /// What Dan reads. It claims only what was measured: Gmail did not show either way.
    static func sentence(number: Int64) -> String {
        "For over a day, Ovation has not been able to tell from Gmail whether invoice \(String(number)) "
            + "went to the client. Until that is settled the invoice cannot be changed or sent again. "
            + "Ovation checks Gmail every hour and marks it sent once Gmail shows it went. "
            + "If it never went, mark it unsent."
    }
}
