// A clock and a once a second tick that a test moves by hand, so a test about
// something counted in seconds never waits a real one. Compiled into both test
// targets, as ThrowawayDefaults is, so the two cannot come to count differently.
import Foundation
import os

@MainActor
final class SecondHand {
    /// Nothing took a tick, so there is nothing for the hand to move.
    struct NothingIsCounting: Error {}

    private let time: OSAllocatedUnfairLock<Date>
    private var waiting: [(id: Int, continuation: CheckedContinuation<Void, Never>)] = []
    private var arrivals = 0
    private var stopped = false

    init(from start: Date) {
        time = OSAllocatedUnfairLock(initialState: start)
    }

    /// How many ticks are waiting on the hand, so a test can act once one is.
    var ticksWaiting: Int { waiting.count }

    /// The clock, which may be read from anywhere.
    nonisolated var now: @Sendable () -> Date {
        { [time] in time.withLock { $0 } }
    }

    /// One tick: returns when `pass` next moves the hand, and throws once the hand
    /// is stopped or its own task is.
    func tick() async throws {
        if stopped { throw CancellationError() }
        arrivals += 1
        let id = arrivals
        // The handler runs off the main actor, so it hops back to let this one tick
        // go; the continuation is in `waiting` by then, as appending it is the work
        // the main actor is busy with when a cancellation arrives first.
        await withTaskCancellationHandler {
            await withCheckedContinuation { waiting.append((id, $0)) }
        } onCancel: {
            Task { @MainActor in self.letGo(id) }
        }
        if stopped || Task.isCancelled { throw CancellationError() }
    }

    /// Lets one waiting tick return, where `pass` or `stop` has not already.
    private func letGo(_ id: Int) {
        guard let at = waiting.firstIndex(where: { $0.id == id }) else { return }
        waiting.remove(at: at).continuation.resume()
    }

    /// Moves the clock on and lets every waiting tick return, then returns once
    /// one of them is waiting on the next, so what it did is done. A tick whose
    /// task was stopped meanwhile does not come back, so one that is still
    /// counting has to be among them, and where none is this throws.
    func pass(seconds: Int) async throws {
        try await arrivals(reach: max(arrivals, 1))
        time.withLock { $0 = $0.addingTimeInterval(TimeInterval(seconds)) }
        let next = arrivals + 1
        let taken = waiting
        waiting = []
        taken.forEach { $0.continuation.resume() }
        try await arrivals(reach: next)
    }

    /// Ends every tick still waiting. Each test that makes a hand stops it.
    func stop() {
        stopped = true
        waiting.forEach { $0.continuation.resume() }
        waiting = []
    }

    /// Gives way to whatever else is ready until that many ticks have been taken.
    /// Bounded by turns given and never by time, so a test about a counter that
    /// was never started fails here and does not hang.
    private func arrivals(reach count: Int) async throws {
        var turns = 0
        while arrivals < count, turns < 10_000 {
            await Task.yield()
            turns += 1
        }
        if arrivals < count { throw NothingIsCounting() }
    }
}
