// Plan 1.13, ovation#59. The durable home for every failure the app has
// reported, and the thing the launch presenter reads.
//
// THE STORE NEVER COMPOSES A SENTENCE. Only whatever measured the condition
// knows what it measured, and a message may claim only that (L11). The store's
// job is identity, counting, ordering and durability.
//
// IT NEVER RETRACTS. A problem leaves the open list in exactly one way: somebody
// resolves it and says why. A later success is not a resolution.
import Foundation

@MainActor
@Observable
final class ProblemsStore {
    private let journal: ProblemsJournal
    private var problems: [String: Problem] = [:]
    private var order: [String] = []
    private var journalHasFailed = false
    /// When this session last wrote each problem to the journal. Empty after a load,
    /// so the first repeat of a launch is always written.
    private var lastWritten: [String: Date] = [:]

    /// A quiet repeat that leaves the sentence as it was changes only the count
    /// and the time, so it is written at most this often per problem. The journal
    /// is append only and checks repeat hourly, so writing every one grows it by
    /// a record an hour for as long as a condition lasts. On a reload the count
    /// and time can be behind by up to this much. The count is not shown, and the
    /// time places a problem in the list only for a record written before
    /// `lastSurfaced` existed.
    static let quietRewriteInterval: TimeInterval = 86_400

    init(journal: ProblemsJournal) {
        self.journal = journal
    }

    /// Every problem ever recorded, oldest first.
    var all: [Problem] { order.compactMap { problems[$0] } }

    /// Everything still open, oldest first.
    var open: [Problem] { all.filter(\.isOpen) }

    /// What the launch presenter has to show: open, and not yet seen.
    var needingPresentation: [Problem] { all.filter(\.needsPresenting) }

    /// Report a failure. The same kind about the same subject is ONE problem that
    /// has happened more than once, so a check running on every launch cannot
    /// fill the panel with copies of one condition.
    ///
    /// Raising a resolved condition REOPENS it: resolution is a statement about a
    /// moment, not a promise about the future.
    ///
    /// `ifOpenAndRead` has no default, so every raiser decides what a repeat of a
    /// problem Dan has already read does, and none keeps a stale sentence by
    /// skipping the raise to avoid showing it again.
    @discardableResult
    func raise(kind: ProblemKind, subject: String?, sentence: String, now: Date,
               ifOpenAndRead: RepeatOfRead) -> Problem {
        let id = Problem.identity(kind: kind, subject: subject)

        var problem: Problem
        var unwritten = false
        if var existing = problems[id] {
            let staysRead = existing.isOpen && ifOpenAndRead == .updateQuietly
            unwritten = staysRead && existing.sentence == sentence
                && lastWritten[id].map { now.timeIntervalSince($0) < Self.quietRewriteInterval } == true
            if staysRead {
                existing.lastSurfaced = existing.placedAt
            } else {
                existing.acknowledgedAt = nil
                existing.lastSurfaced = now
            }
            existing.occurrences += 1
            existing.lastRaised = now
            existing.sentence = sentence
            existing.resolvedAt = nil
            existing.resolutionReason = nil
            problem = existing
        } else {
            problem = Problem(id: id, kind: kind, subject: subject, sentence: sentence,
                              firstRaised: now, lastRaised: now, occurrences: 1, lastSurfaced: now,
                              acknowledgedAt: nil, resolvedAt: nil, resolutionReason: nil)
            order.append(id)
        }

        problems[id] = problem
        if !unwritten { record(.raised, problem, now: now) }
        return problem
    }

    /// What raising a problem that is still open and already read does to it.
    /// A problem that is closed, resolved or closed by being read, is reopened
    /// and shown either way.
    enum RepeatOfRead {
        /// Its sentence, time and count change, and it stays read.
        case updateQuietly
        /// It is shown again, as if new.
        case showAgain
    }

    /// Dan has seen it. It stops being presented and stays in the list.
    @discardableResult
    func acknowledge(_ id: Problem.ID, now: Date) -> Bool {
        guard var problem = problems[id] else { return false }
        problem.acknowledgedAt = now
        problems[id] = problem
        record(.acknowledged, problem, now: now)
        return true
    }

    /// The condition is gone, and here is why. The reason is required: a problem
    /// that vanished without one is indistinguishable from one that was tidied
    /// away to clear the panel.
    @discardableResult
    func resolve(_ id: Problem.ID, because reason: String, now: Date) -> Bool {
        guard var problem = problems[id] else { return false }
        problem.resolvedAt = now
        problem.resolutionReason = reason
        problems[id] = problem
        record(.resolved, problem, now: now)
        return true
    }

    /// Rebuild from the journal. Replays in order, so the last record about a
    /// problem is the state it is in.
    ///
    /// IT TAKES `now` FOR THE SAME REASON EVERY OTHER PATH DOES (ovation#89).
    /// Anything this raises is a problem found AT THIS LOAD, and the two it can
    /// raise are about the journal itself. Reading the clock here, or stamping a
    /// placeholder, both put a current failure at a time it did not happen: the
    /// placeholder dated them 1 January 2001, which reads as a corrupt record
    /// rather than as today's problem, and any later ordering or staleness
    /// question about the list then gets a wrong answer from it.
    func load(now: Date) {
        let records: [ProblemJournalRecord]
        do {
            records = try journal.load()
        } catch {
            // An empty store and a store that could not be read are different
            // facts (L215), and this is the second one. It gets its OWN kind and
            // its own sentence: a read that failed is not a write that failed,
            // and a message may claim only what its check measured (L11).
            let id = Problem.identity(kind: .problemsJournalUnreadable, subject: nil)
            problems[id] = Problem(
                id: id, kind: .problemsJournalUnreadable, subject: nil,
                sentence: "Ovation could not read its record of problems, so anything reported "
                    + "before now is not in the list below. Nothing has been lost from the file.",
                firstRaised: now, lastRaised: now, occurrences: 1,
                acknowledgedAt: nil, resolvedAt: nil, resolutionReason: nil)
            if !order.contains(id) { order.append(id) }
            return
        }

        problems = [:]
        order = []
        lastWritten = [:]
        for record in records {
            if problems[record.problem.id] == nil { order.append(record.problem.id) }
            problems[record.problem.id] = record.problem
        }

        // A journal that returned FEWER records than it holds has the same shape
        // as one that returned none, so the loss is said out loud rather than
        // being a number nobody reads (L46, L215). The count is the whole of what
        // can honestly be claimed: what those records said is gone.
        let skipped = journal.skippedOnLastLoad
        if skipped > 0 {
            let id = Problem.identity(kind: .problemsJournalDamaged, subject: nil)
            let sentence = "\(skipped) record(s) in Ovation's problem history could not be read "
                + "and have been left out. Everything else in the list loaded normally."
            // STAMPED WHEN THE DAMAGE WAS FOUND, which is now, not with the last
            // surviving record's time. The survivors are older by construction,
            // so borrowing one would date the discovery to before it happened and
            // sort it among history rather than at the moment it was made.
            problems[id] = Problem(id: id, kind: .problemsJournalDamaged, subject: nil,
                                   sentence: sentence, firstRaised: now, lastRaised: now,
                                   occurrences: 1, acknowledgedAt: nil,
                                   resolvedAt: nil, resolutionReason: nil)
            order.append(id)
        }
    }

    private func record(_ action: ProblemJournalAction, _ problem: Problem, now: Date) {
        do {
            try journal.append(ProblemJournalRecord(action: action, problem: problem))
            lastWritten[problem.id] = now
        } catch {
            noteJournalFailure(now: now)
        }
    }

    /// The journal's own failure is a problem, raised ONCE rather than once per
    /// write, or a broken journal buries every real condition under copies of
    /// itself.
    private func noteJournalFailure(now: Date) {
        guard !journalHasFailed else { return }
        journalHasFailed = true

        let id = Problem.identity(kind: .problemsJournalUnwritable, subject: nil)
        guard problems[id] == nil else { return }
        problems[id] = Problem(
            id: id,
            kind: .problemsJournalUnwritable,
            subject: nil,
            sentence: "Ovation could not write its record of problems, so anything reported "
                + "in this session will be gone when it next opens. Everything below is still "
                + "true right now.",
            firstRaised: now, lastRaised: now, occurrences: 1,
            acknowledgedAt: nil, resolvedAt: nil, resolutionReason: nil)
        order.append(id)
    }
}
