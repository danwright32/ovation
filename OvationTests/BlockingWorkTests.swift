import Foundation
import Testing

/// ovation#246. The one place blocking work is run from.
///
/// PORTED FROM DOWNBEAT rather than reinvented (L195), so these cases are about
/// what OVATION needs from it rather than a copy of the source's: the launch
/// copies and hashes everything Ovation holds onto a folder that may sync to a
/// NAS, which blocks, can be slow for entirely ordinary reasons, and must not
/// take the window down with it.
///
/// THE DEADLINE IS DRIVEN, NEVER WAITED FOR. `sleeping` is injected for exactly
/// this: a test that paid a real five second deadline would be the slowest in
/// the suite and would assert about how busy the machine is (L290, L524).
struct BlockingWorkTests {

    @Test("work that answers comes back with its answer")
    func answeredComesBack() async {
        let outcome = await BlockingWork.run { 41 + 1 }

        #expect(outcome == .answered(42))
    }

    /// A FAILURE IS ITS OWN OUTCOME, never an empty answer. A caller handed
    /// nothing cannot tell a refusal from a result, and in this app the caller is
    /// deciding whether a backup happened (L10, L11).
    @Test("work that throws comes back as failed, carrying what it said")
    func failedCarriesTheReason() async {
        let outcome = await BlockingWork.run { () -> Int in
            throw BackupError.couldNotWrite("/Volumes/Backups is not mounted")
        }

        guard case .failed(let detail) = outcome else {
            Issue.record("a throw did not come back as failed, got \(outcome)")
            return
        }
        #expect(detail.contains("not mounted"))
    }

    /// AND GIVING UP IS A THIRD THING, not a failure. The work may still be
    /// running: a blocking file copy reads no cancellation flag, so the deadline
    /// ABANDONS the wait rather than stopping the work, and saying "it failed"
    /// would claim something nobody measured (L11).
    @Test("work that outlasts its deadline comes back as gave up, not as failed")
    func gaveUpIsNotFailed() async {
        let started = Gate()
        let outcome = await BlockingWork.run(
            deadline: .seconds(5),
            // The deadline is driven rather than waited for: this returns at once,
            // so the timer wins the race deterministically.
            sleeping: { _ in },
            { () -> Bool in started.waitForever(); return true })

        guard case .gaveUp(let after) = outcome else {
            Issue.record("work that outlasted its deadline did not give up, got \(outcome)")
            started.release()
            return
        }
        #expect(after == .seconds(5))
        started.release()
    }

    /// FIRST ANSWER WINS, ONCE. The work and the deadline race, and resuming a
    /// continuation twice is a crash rather than a wasted call, so this is the
    /// difference between "usually right" and right.
    @Test("work that answers before the deadline is not overtaken by it")
    func theAnswerBeatsASleepingDeadline() async {
        let outcome = await BlockingWork.run(
            deadline: .seconds(5),
            // A deadline that never arrives, so the work must be what answers.
            sleeping: { _ in try await Task.sleep(for: .seconds(60)) },
            { "done" })

        #expect(outcome == .answered("done"))
    }

    /// NO TIMER OUTLIVES THE ANSWER (ovation#572). The deadline's sleeper is
    /// started on a task of its own, and when the work answered first `run` used
    /// to return with that task possibly not yet started, so the deadline it armed
    /// was handed to the sleeper AFTER the caller had moved on. A test reading back
    /// the deadline it was given then read a race, and failed a pre-push run on
    /// 2026-09-26. Seen to fail by delaying the timer task's start by 0.3s, which
    /// is the arrangement a busy machine produces by chance.
    @Test("when the work answers first, the deadline has already been armed by the time run returns")
    func theDeadlineIsArmedBeforeRunReturns() async {
        let armed = ArmedDeadlines()

        let outcome = await BlockingWork.run(
            deadline: .seconds(7),
            sleeping: { deadline in
                armed.record(deadline)
                try await Task.sleep(for: .seconds(3_600))
            },
            { "done" })

        #expect(outcome == .answered("done"))
        #expect(armed.deadlines == [.seconds(7)])
    }

    private final class ArmedDeadlines: @unchecked Sendable {
        private let lock = NSLock()
        private var recorded: [Duration] = []
        var deadlines: [Duration] { lock.withLock { recorded } }
        func record(_ deadline: Duration) { lock.withLock { recorded.append(deadline) } }
    }

    /// IT RUNS OFF THE CALLING THREAD, which is the whole reason it exists: the
    /// launch runs on the main actor and the copying must not.
    @Test("the work does not run on the main thread")
    @MainActor
    func theWorkLeavesTheMainThread() async {
        let outcome = await BlockingWork.run { Thread.isMainThread }

        #expect(outcome == .answered(false))
    }

    /// STUCK WORK COSTS ITS OWN THREAD AND NOBODY ELSE'S (ovation#972). The pool
    /// behind dispatch's global queues stops adding threads at a ceiling, 64 on
    /// the Mac this was measured on, so that many calls stuck there leave every
    /// other block on a global queue waiting for one of them to return, and a
    /// share that has hung returns none. The pool behind `await` is smaller
    /// still. So the work runs on threads `BlockingWork` starts itself, and this
    /// holds more of them stuck than the pool could run, each already given up
    /// on, and asks both shared pools to run something.
    ///
    /// HOW MANY IS READ FROM THIS MACHINE, never written down. Fewer stuck calls
    /// than the ceiling leave the pool room, and the case would then pass
    /// against work sent to a global queue too. Where the kernel does not say
    /// what the ceiling is the case is skipped with that reason, which is not a
    /// pass.
    ///
    /// The waiting is done on a thread of the test's own, which also lets the
    /// stuck work go: a pool that this case has starved could not run the code
    /// that would free it, and the case would hang where it should fail.
    @Test("more calls than the dispatch pool holds, stuck past their deadline, leave both shared pools free to run other work",
          .enabled(if: DispatchPool.ceiling() != nil, DispatchPool.unmeasured))
    func stuckCallsDoNotStarveOtherWork() async throws {
        let held = try #require(DispatchPool.ceiling()) + DispatchPool.spare
        let stuck = StuckWork()
        for _ in 0..<held {
            Task {
                let outcome = await BlockingWork.run(
                    deadline: .seconds(5),
                    // Driven, never waited for: the deadline arrives at once.
                    sleeping: { _ in },
                    { stuck.holdUntilReleased() })
                if case .gaveUp = outcome { stuck.countGaveUp() }
            }
        }

        let reading = await Self.poolsWhile(stuck, holds: held, givenUpOn: held)

        #expect(reading.gaveUp == held, "every stuck call is given up on at its deadline")
        #expect(reading.started == held, "every stuck call is running at once, each on a thread")
        #expect(reading.dispatchPoolRan,
                "a block on a dispatch global queue still runs while \(held) calls are stuck")
        #expect(reading.cooperativePoolRan,
                "a task still runs while \(held) calls are stuck")
    }

    /// AND THE SAME FOR WORK WAITED ON WITH NO DEADLINE, which is how the year
    /// end export runs. Nothing gives up on these, so only the pools are read.
    @Test("more calls than the dispatch pool holds, stuck with no deadline, leave both shared pools free to run other work",
          .enabled(if: DispatchPool.ceiling() != nil, DispatchPool.unmeasured))
    func stuckCallsWithNoDeadlineDoNotStarveOtherWork() async throws {
        let held = try #require(DispatchPool.ceiling()) + DispatchPool.spare
        let stuck = StuckWork()
        for _ in 0..<held {
            Task { await BlockingWork.untilItAnswers { stuck.holdUntilReleased() } }
        }

        let reading = await Self.poolsWhile(stuck, holds: held, givenUpOn: 0)

        #expect(reading.started == held, "every stuck call is running at once, each on a thread")
        #expect(reading.dispatchPoolRan,
                "a block on a dispatch global queue still runs while \(held) calls are stuck")
        #expect(reading.cooperativePoolRan,
                "a task still runs while \(held) calls are stuck")
    }

    @Test("a ceiling the kernel does not name is not guessed at")
    func anUnnamedCeilingIsNotGuessed() {
        #expect(DispatchPool.ceiling(named: "kern.ovation_no_such_ceiling") == nil)
    }

    @Test("work waited on with no deadline comes back with its answer, off the main thread")
    @MainActor
    func untilItAnswersComesBack() async {
        let answer = await BlockingWork.untilItAnswers { Thread.isMainThread ? "main" : "off main" }

        #expect(answer == "off main")
    }

    /// What this machine says about the pool behind dispatch's global queues.
    private enum DispatchPool {
        /// Held beyond the ceiling, so the pool would be full with calls waiting.
        static let spare = 8

        static let unmeasured: Comment =
            "UNMEASURED: this machine does not say how many threads its dispatch pool holds (kern.wq_max_constrained_threads), so no number of stuck calls is known to fill it"

        /// The most threads the pool runs at once, or nil where the kernel does
        /// not say.
        static func ceiling(named name: String = "kern.wq_max_constrained_threads") -> Int? {
            var value: Int32 = 0
            var size = MemoryLayout<Int32>.size
            guard sysctlbyname(name, &value, &size, nil, 0) == 0, value > 0 else { return nil }
            return Int(value)
        }
    }

    /// Waits for the stuck work to be running, asks each shared pool to run one
    /// thing, and lets the stuck work go whatever the pools answered.
    private static func poolsWhile(_ stuck: StuckWork, holds held: Int,
                                   givenUpOn expected: Int) async -> PoolReading {
        let patience = Date.now.addingTimeInterval(15)
        return await onAThreadOfTheTestsOwn { () -> PoolReading in
            let started = stuck.waitForStarted(held, until: patience)
            let gaveUp = stuck.waitForGaveUp(expected, until: patience)

            let dispatchPool = Signal()
            DispatchQueue.global(qos: .userInitiated).async { dispatchPool.raise() }
            let cooperativePool = Signal()
            Task { cooperativePool.raise() }

            let limit = Date.now.addingTimeInterval(15)
            let reading = PoolReading(
                started: started, gaveUp: gaveUp,
                dispatchPoolRan: dispatchPool.wait(until: limit),
                cooperativePoolRan: cooperativePool.wait(until: limit))
            stuck.release()
            return reading
        }
    }

    private struct PoolReading: Sendable {
        let started: Int
        let gaveUp: Int
        let dispatchPoolRan: Bool
        let cooperativePoolRan: Bool
    }

    private static func onAThreadOfTheTestsOwn<Value: Sendable>(
        _ body: @escaping @Sendable () -> Value
    ) async -> Value {
        await withCheckedContinuation { continuation in
            Thread.detachNewThread { continuation.resume(returning: body()) }
        }
    }

    /// Work that stays stuck until the case lets it go, and counts how much of it
    /// is running and how much has been given up on.
    private final class StuckWork: @unchecked Sendable {
        private let condition = NSCondition()
        private var started = 0
        private var gaveUp = 0
        private var released = false

        func holdUntilReleased() {
            condition.lock()
            started += 1
            condition.broadcast()
            while !released { condition.wait() }
            condition.unlock()
        }

        func countGaveUp() {
            condition.lock()
            gaveUp += 1
            condition.broadcast()
            condition.unlock()
        }

        func release() {
            condition.lock()
            released = true
            condition.broadcast()
            condition.unlock()
        }

        /// How many were running by `limit`, returning as soon as `wanted` are.
        func waitForStarted(_ wanted: Int, until limit: Date) -> Int {
            condition.lock()
            defer { condition.unlock() }
            while started < wanted, condition.wait(until: limit) {}
            return started
        }

        func waitForGaveUp(_ wanted: Int, until limit: Date) -> Int {
            condition.lock()
            defer { condition.unlock() }
            while gaveUp < wanted, condition.wait(until: limit) {}
            return gaveUp
        }
    }

    /// Raised once by whatever a pool was asked to run.
    private final class Signal: @unchecked Sendable {
        private let condition = NSCondition()
        private var raised = false

        func raise() {
            condition.lock()
            raised = true
            condition.broadcast()
            condition.unlock()
        }

        /// Whether it was raised by `limit`, returning as soon as it is.
        func wait(until limit: Date) -> Bool {
            condition.lock()
            defer { condition.unlock() }
            while !raised, condition.wait(until: limit) {}
            return raised
        }
    }

    /// A gate a test can hold open and then release, so a case about the deadline
    /// does not leave a thread parked for the rest of the run.
    private final class Gate: @unchecked Sendable {
        private let semaphore = DispatchSemaphore(value: 0)
        func waitForever() { semaphore.wait() }
        func release() { semaphore.signal() }
    }
}
