import Foundation
import SwiftData

extension ProblemKind {
    static let correctionSendUnconfirmed = ProblemKind("corrections.send-unconfirmed")
    static let firstSendUnconfirmed = ProblemKind("invoice-sent.first-send-unconfirmed")
    static let unconfirmedSendsUnchecked = ProblemKind("corrections.unchecked")
}

@MainActor
final class UnconfirmedSends {

    enum Unconfirmed: Equatable, Sendable {
        case correction(number: Int64?, client: String?, since: Date)
        case firstSend(LostFirstSend)

        var since: Date? {
            switch self {
            case .correction(_, _, let since): return since
            case .firstSend(let lost): return lost.startedAt
            }
        }

        var kind: ProblemKind {
            switch self {
            case .correction: return .correctionSendUnconfirmed
            case .firstSend: return .firstSendUnconfirmed
            }
        }

        var subject: String {
            switch self {
            case .correction(let number, _, _): return number.map(String.init) ?? "unnumbered"
            case .firstSend(let lost): return lost.invoice.uuidString
            }
        }

        func sentence(at now: Date) -> String {
            switch self {
            case .correction(let number, let client, _):
                let invoice = number.map { "invoice \($0)" } ?? "an invoice"
                let named = [invoice, client].compactMap { $0 }.joined(separator: ", ")
                return "Ovation handed the correction to \(named), to Gmail over an hour ago and cannot confirm it "
                    + "went out. Open the invoice to say whether it did."
            case .firstSend(let lost):
                return lost.read(at: now)
            }
        }

        func isDue(at now: Date) -> Bool {
            guard let since else { return true }
            return now.timeIntervalSince(since) >= UnconfirmedSends.raisedAfter
        }

        func nextChange(after now: Date) -> Date? {
            if !isDue(at: now) { return since?.addingTimeInterval(UnconfirmedSends.raisedAfter) }
            guard case .firstSend(let lost) = self else { return nil }
            return lost.nextChangeOfWords(after: now)
        }
    }

    typealias Read = @MainActor () throws -> [Unconfirmed]
    typealias Sleep = @MainActor (Duration) async throws -> Void

    nonisolated static let raisedAfter: TimeInterval = 3_600

    private let read: Read
    private let problems: ProblemsStore
    private let now: () -> Date
    private let sleep: Sleep
    private var notices: StoreWriteNotices?
    private var running: Task<Void, Never>?

    init(read: @escaping Read, problems: ProblemsStore, now: @escaping () -> Date,
         sleep: @escaping Sleep = { try await Task.sleep(for: $0) }) {
        self.read = read
        self.problems = problems
        self.now = now
        self.sleep = sleep
    }

    convenience init(over container: ModelContainer, problems: ProblemsStore, now: @escaping () -> Date,
                     sleep: @escaping Sleep = { try await Task.sleep(for: $0) }) {
        self.init(read: Self.reading(container), problems: problems, now: now, sleep: sleep)
        notices = StoreWriteNotices(container: container) { [weak self] in
            self?.restart()
        }
        restart()
    }

    static func reading(_ container: ModelContainer) -> Read {
        {
            let underWay = SendsUnderWay.shared.invoices
            return try container.reading { context in
                let corrections = try context.fetch(FetchDescriptor<InvoiceCorrection>())
                    .compactMap { correction -> Unconfirmed? in
                        guard case .unconfirmed(let since) = correction.waiting else { return nil }
                        let invoice = correction.invoice
                        let client = invoice?.client
                        return .correction(number: invoice?.number, client: client?.name, since: since)
                    }
                let invoices = try context.fetch(FetchDescriptor<Invoice>())
                let shared = invoices.numbersSharedByOpenInvoices
                return corrections + invoices.compactMap {
                    LostFirstSend($0, numbersShared: shared, underWay: underWay).map(Unconfirmed.firstSend)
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

    @discardableResult
    func pass() async -> Date? {
        let moment = now()
        let unchecked = Problem.identity(kind: .unconfirmedSendsUnchecked, subject: nil)
        let waiting: [Unconfirmed]
        do {
            waiting = try read()
        } catch {
            _ = problems.raise(kind: .unconfirmedSendsUnchecked, subject: nil,
                               sentence: Self.uncheckedSentence(reason: error.localizedDescription), now: moment,
                               ifOpenAndRead: .updateQuietly)
            return nil
        }
        if problems.open.contains(where: { $0.id == unchecked }) {
            _ = problems.resolve(unchecked, because: "a later look could read the invoices", now: moment)
        }

        let due = waiting.filter { unconfirmed in
            guard unconfirmed.isDue(at: moment) else { return false }
            guard case .firstSend(let lost) = unconfirmed else { return true }
            return problems.open.firstSendFoundNotRecorded(for: lost.invoice) == nil
        }
        let standing = Set(due.map { Problem.identity(kind: $0.kind, subject: $0.subject) })
        for problem in problems.open where [.correctionSendUnconfirmed, .firstSendUnconfirmed].contains(problem.kind) {
            guard !standing.contains(problem.id) else { continue }
            _ = problems.resolve(problem.id, because: "the send settled", now: moment)
        }
        for unconfirmed in due {
            _ = problems.raise(kind: unconfirmed.kind, subject: unconfirmed.subject,
                               sentence: unconfirmed.sentence(at: moment), now: moment, ifOpenAndRead: .updateQuietly)
        }
        return Self.nextLook(after: moment, among: waiting)
    }

    static func nextLook(after now: Date, among waiting: [Unconfirmed]) -> Date? {
        waiting.compactMap { $0.nextChange(after: now) }.min()
    }

    static func uncheckedSentence(reason: String) -> String {
        "Ovation could not read its invoices to look for a send it cannot confirm (\(reason)), "
            + "so the notices about those may be out of date. It looks again after the next change, and every hour."
    }
}
