import Foundation
import Testing

/// The hand-moved test clock, whose tick has to end with the task that took it.
@MainActor
struct SecondHandTests {

    @MainActor
    private final class Ending {
        var said: String?
    }

    @Test("a tick whose task is canceled while it waits throws, without the hand being moved or stopped")
    func acanceledTickThrows() async throws {
        let hand = SecondHand(from: Date(timeIntervalSince1970: 0))
        let ending = Ending()
        let ticking = Task {
            do {
                try await hand.tick()
                ending.said = "returned"
            } catch {
                ending.said = String(describing: type(of: error))
            }
        }
        await InvoiceSenderTests.hold(until: { hand.ticksWaiting == 1 }, waiting: "the tick to wait")

        ticking.cancel()
        await InvoiceSenderTests.hold(until: { ending.said != nil }, waiting: "the canceled tick to end")
        let saidBeforeStop = ending.said
        // Stopped only now, so a tick that ignored its cancellation is let go.
        hand.stop()
        await ticking.value

        #expect(saidBeforeStop == "CancellationError", "the canceled tick waited for the hand to be stopped")
        #expect(hand.ticksWaiting == 0)
    }
}
