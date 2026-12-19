// ovation#1003, PRD 11q. Raises in the problems list each correction whose send
// Ovation handed to Gmail over an hour ago and still cannot confirm, and takes it
// off again once the correction settles.
//
// AN HOUR, NOT AT ONCE (Dan, 2026-12-16): a normal send settles within seconds, and
// the hourly look in Gmail's Sent folder settles a lost one, so a notice sooner
// would mostly be about sends already on their way to settling.
//
// IT LISTENS RATHER THAN BEING CALLED, as `HeldMoneyPass` does: every save to the
// store looks again, so a correction settled by Dan's answer, by the hourly look
// or by a send leaves the list by itself, and no writer has to remember to say so.
// Between writes it looks again the moment the next unconfirmed send turns an
// hour old, the oldest not yet raised, and otherwise every hour.
//
// THE PROBLEM IT RAISES CLEARS ITSELF, the problems list's convention for a
// condition the pass re-checks whole each time. One already open is not raised
// again, so a notice Dan has read stays read.
import Foundation
import SwiftData

extension ProblemKind {
    /// A correction handed to Gmail over an hour ago whose send is still unconfirmed.
    static let correctionSendUnconfirmed = ProblemKind("corrections.send-unconfirmed")
    /// A look for unconfirmed corrections could not read the invoices, so it said
    /// nothing about any of them.
    static let correctionsUnchecked = ProblemKind("corrections.unchecked")
}

@MainActor
final class UnconfirmedCorrections {

    /// One correction whose send is unconfirmed, as the problems list names it.
    struct Unconfirmed: Equatable, Sendable {
        let number: Int64?
        let client: String?
        /// When it was handed to Gmail.
        let since: Date
    }

    typealias Read = @MainActor () throws -> [Unconfirmed]
    typealias Sleep = @MainActor (Duration) async throws -> Void

    /// How long a send may stay unconfirmed before it is raised.
    static let raisedAfter: TimeInterval = 3_600

    private let read: Read
    private let problems: ProblemsStore
    private let now: () -> Date
    private let sleep: Sleep
    private var notices: StoreWriteNotices?
    private var running: Task<Void, Never>?

    /// A pass over what `read` finds, which is how the suite makes one fail.
    init(read: @escaping Read, problems: ProblemsStore, now: @escaping () -> Date,
         sleep: @escaping Sleep = { try await Task.sleep(for: $0) }) {
        self.read = read
        self.problems = problems
        self.now = now
        self.sleep = sleep
    }

    /// Over a real store: a look now, after every write committed to it, and when a
    /// send turns an hour old, until `stop()`.
    convenience init(over container: ModelContainer, problems: ProblemsStore, now: @escaping () -> Date,
                     sleep: @escaping Sleep = { try await Task.sleep(for: $0) }) {
        self.init(read: Self.reading(container), problems: problems, now: now, sleep: sleep)
        notices = StoreWriteNotices(container: container) { [weak self] in
            self?.restart()
        }
        restart()
    }

    /// Every correction in `container` whose send is unconfirmed.
    static func reading(_ container: ModelContainer) -> Read {
        {
            try container.reading { context in
                try context.fetch(FetchDescriptor<InvoiceCorrection>()).compactMap { correction in
                    guard case .unconfirmed(let since) = correction.waiting else { return nil }
                    let invoice = correction.invoice
                    let client = invoice?.client
                    return Unconfirmed(number: invoice?.number, client: client?.name, since: since)
                }
            }
        }
    }

    func stop() {
        notices?.stop()
        notices = nil
        running?.cancel()
        running = nil
    }

    /// Looks now, and goes on looking from here.
    private func restart() {
        running?.cancel()
        running = Task { await self.run() }
    }

    private func run() async {
        while !Task.isCancelled {
            let next = await pass()
            let wait = next.map { max($0.timeIntervalSince(now()), 1) } ?? Self.raisedAfter
            do { try await sleep(.seconds(wait)) } catch { return }
        }
    }

    /// One look: raises each send unconfirmed for an hour, resolves each one that is
    /// no longer, and answers when the next send turns an hour old, if one will.
    ///
    /// A READ THAT FAILED IS NOT AN EMPTY LIST: it is raised under its own name and
    /// what was raised before stays, since nothing can be said to have settled.
    @discardableResult
    func pass() async -> Date? {
        let moment = now()
        let unchecked = Problem.identity(kind: .correctionsUnchecked, subject: nil)
        let waiting: [Unconfirmed]
        do {
            waiting = try read()
        } catch {
            if !problems.open.contains(where: { $0.id == unchecked }) {
                _ = problems.raise(kind: .correctionsUnchecked, subject: nil,
                                   sentence: Self.uncheckedSentence(reason: error.localizedDescription), now: moment)
            }
            return nil
        }
        if problems.open.contains(where: { $0.id == unchecked }) {
            _ = problems.resolve(unchecked, because: "a later look could read the invoices", now: moment)
        }

        let due = waiting.filter { moment.timeIntervalSince($0.since) >= Self.raisedAfter }
        let subjects = Set(due.map(Self.subject))
        for problem in problems.open where problem.kind == .correctionSendUnconfirmed {
            guard let subject = problem.subject, !subjects.contains(subject) else { continue }
            _ = problems.resolve(problem.id, because: "the correction to invoice \(subject) settled", now: moment)
        }
        for unconfirmed in due {
            let id = Problem.identity(kind: .correctionSendUnconfirmed, subject: Self.subject(unconfirmed))
            guard !problems.open.contains(where: { $0.id == id }) else { continue }
            _ = problems.raise(kind: .correctionSendUnconfirmed, subject: Self.subject(unconfirmed),
                               sentence: Self.sentence(unconfirmed), now: moment)
        }
        return Self.nextLook(after: moment, among: waiting)
    }

    /// When the next of `waiting` not yet raised turns an hour old, or nil where
    /// none will.
    static func nextLook(after now: Date, among waiting: [Unconfirmed]) -> Date? {
        waiting.map { $0.since.addingTimeInterval(raisedAfter) }.filter { $0 > now }.min()
    }

    private static func subject(_ unconfirmed: Unconfirmed) -> String {
        unconfirmed.number.map { String($0) } ?? "unnumbered"
    }

    /// What Read gives (PRD 11q): the invoice, the client and the one step that
    /// settles it.
    static func sentence(_ unconfirmed: Unconfirmed) -> String {
        let invoice = unconfirmed.number.map { "invoice \(String($0))" } ?? "an invoice"
        let named = [invoice, unconfirmed.client].compactMap { $0 }.joined(separator: ", ")
        return "Ovation handed the correction to \(named), to Gmail over an hour ago and cannot confirm it went "
            + "out. Open the invoice to say whether it did."
    }

    static func uncheckedSentence(reason: String) -> String {
        "Ovation could not read its invoices to look for a correction whose send it cannot confirm (\(reason)), "
            + "so the notices about those may be out of date. It looks again after the next change, and every hour."
    }
}
