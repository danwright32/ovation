// ovation#175. The one thing that serializes every writer of money against an
// invoice.
//
// WHAT WAS WRONG. `PaymentAllocator` is a `@ModelActor`, so read, decide and
// write happen with nothing else in between, and its header says that is the
// whole reason allocation does not live on the model as a method. Its release
// carried the same claim: "it runs on the same actor as `allocate`, so a release
// and an allocation cannot interleave." That was true of ITS release and false
// of the other one. `InvoiceCloser.cancel` releases the same rows from a
// DIFFERENT `@ModelActor` with its own context, and `releaseActiveAllocations`
// iterates only what that context can see.
//
// So an allocation written while a cancellation is in flight survives it: the
// cancelled invoice keeps a live allocation, the money is neither released nor
// refunded, and the export cannot see it, because the payment does have an
// active allocation (ovation#176 is the shape of what that then reports).
//
// THE DOCSTRING IS WHY THIS MATTERS MORE THAN THE WINDOW. A recorded guarantee
// is the whole record of an exclusion, so every later reader takes it as
// established and writes against it (L407, L263). Two same-named things on
// either side of a boundary are never compared.
//
// WHY A GATE RATHER THAN ONE ACTOR. The two writers cannot simply be merged:
// `InvoiceCloser.cancel` does the prior year refusal, the money question, the
// refund rows and the closure, and its own header requires all of that to be ONE
// context and ONE save so a crash cannot leave the allocations released and the
// invoice open (L33). Nor can they share an executor: `@ModelActor` derives its
// executor from its own context, and taking that over is what makes the context
// safe to touch. What they can share is exclusion.
//
// IT ALSO EXCLUDES EVERY WRITE TO A ROW A QUICKBOOKS IMPORT WROTE (ovation#70).
// The import revert holds it from its first read to its delete, so a write that
// could change an imported invoice takes it too: the money writers above, the
// discount, line and referral credit writers, and the record of a reminder or copy.
// `QuickBooksImportRevertTests` scans for any writer that neither takes it nor is
// named there with the reason it cannot reach an imported row.
//
// IT ALSO EXCLUDES A TAKE BACK OF A KEPT PDF FROM A SAVE OF A RECORD NAMING ONE
// (ovation#1119). Every removal of a kept file, `DocumentStore.takeBack` and
// `DocumentStore.remove`, asks for a `Held` this gate is held by, so a caller
// cannot remove a file without holding it.
//
// IT IS PER STORE, NOT GLOBAL. Two containers are two independent sets of money,
// and a process wide gate would serialize a suite's parallel tests against each
// other for no reason, which is a shared mutable object several tests touch
// (L205). The registry is keyed on the container and holds it weakly, so a
// container that goes away takes its gate with it.
//
// IT IS A CLASS AND NOT AN ACTOR, and that is the whole of the design. An actor
// with an `async` unlock cannot be released from a `defer`, so every caller
// would have to unlock on each exit path by hand, which is the shape where one
// path gets missed and the gate is held for the life of the process (L515). A
// lock and a wait queue give a SYNCHRONOUS unlock, so `defer` covers every path
// including a throw.
import Foundation
import os
import SwiftData

/// A first come, first served async lock.
///
/// THE STATE IS BEHIND AN `OSAllocatedUnfairLock` RATHER THAN AN `NSLock`, and
/// that is a requirement rather than a preference: `NSLock.lock()` is unavailable
/// from an async context, because holding an OS lock across a suspension blocks
/// a cooperative pool thread, which is the failure L241 is about. This lock is
/// only ever held for the few instructions that move the queue, never across an
/// `await`.
final class MoneyWriteGate: @unchecked Sendable {
    private struct Waiting {
        var busy = false
        /// Counts each taking of the gate, so a `Held` from an earlier turn is told
        /// from the one holding it now.
        var turn: UInt64 = 0
        var queue: [CheckedContinuation<UInt64, Never>] = []
    }

    /// What `lock()` hands back: which taking of this gate it was. A step that must
    /// run under the gate asks `isHeld(by:)` with it, and cannot make one itself.
    struct Held: Sendable {
        fileprivate let gate: MoneyWriteGate
        fileprivate let turn: UInt64
    }

    /// Whether `held` is the taking that holds this gate now: false once it has
    /// been let go, and false for another gate's.
    func isHeld(by held: Held) -> Bool {
        guard held.gate === self else { return false }
        return state.withLock { $0.busy && $0.turn == held.turn }
    }

    private let state = OSAllocatedUnfairLock(initialState: Waiting())

    /// How many callers are queued behind whoever holds it.
    ///
    /// OBSERVABILITY, NOT A TEST HOOK. An exclusion that nothing can observe can
    /// only be asserted by waiting a while and hoping, which measures the
    /// machine's load rather than the exclusion (L290, L224). A test proving a
    /// writer WAITS needs to know it is demonstrably queued before it asserts
    /// that nothing was written, or the absence it checks means only that the
    /// writer had not started yet (L159).
    var waiting: Int { state.withLock { $0.queue.count } }

    /// Waits until nothing else is writing money, then takes the gate.
    @discardableResult
    func lock() async -> Held {
        let mine = state.withLock { waiting -> UInt64? in
            if waiting.busy { return nil }
            waiting.busy = true
            waiting.turn += 1
            return waiting.turn
        }
        if let mine { return Held(gate: self, turn: mine) }
        let turn = await withCheckedContinuation { (continuation: CheckedContinuation<UInt64, Never>) in
            let handOver = state.withLock { waiting -> UInt64? in
                // TAKEN AGAIN INSIDE THE CONTINUATION, because the holder can
                // have finished between the two reads above and this one. Left
                // unchecked, a caller that arrived in that window would be
                // queued behind a gate nobody holds and would never be resumed.
                if !waiting.busy {
                    waiting.busy = true
                    waiting.turn += 1
                    return waiting.turn
                }
                waiting.queue.append(continuation)
                return nil
            }
            if let handOver { continuation.resume(returning: handOver) }
        }
        return Held(gate: self, turn: turn)
    }

    /// Hands the gate to whoever is next, or leaves it free.
    ///
    /// SYNCHRONOUS ON PURPOSE, so `defer { gate.unlock() }` covers a throw, an
    /// early return and a refusal without any caller having to remember.
    func unlock() {
        let next = state.withLock { waiting -> (CheckedContinuation<UInt64, Never>, UInt64)? in
            if waiting.queue.isEmpty {
                waiting.busy = false
                return nil
            }
            waiting.turn += 1
            return (waiting.queue.removeFirst(), waiting.turn)
        }
        if let (continuation, turn) = next { continuation.resume(returning: turn) }
    }
}

/// The gate belonging to one store.
///
/// WEAKLY HELD. A suite makes a container per test and a strong registry would
/// keep every one of them alive for the run, which is a leak that grows with the
/// suite rather than with the app.
enum MoneyWriteGates {
    /// The table and the lock around it are one value, so the table cannot be
    /// reached without the lock.
    private final class Registry: @unchecked Sendable {
        private let mutex = NSLock()
        private let gates = NSMapTable<ModelContainer, MoneyWriteGate>
            .weakToStrongObjects()

        func gate(for container: ModelContainer) -> MoneyWriteGate {
            mutex.lock()
            defer { mutex.unlock() }
            if let found = gates.object(forKey: container) { return found }
            let made = MoneyWriteGate()
            gates.setObject(made, forKey: container)
            return made
        }
    }

    private static let registry = Registry()

    static func gate(for container: ModelContainer) -> MoneyWriteGate {
        registry.gate(for: container)
    }
}
