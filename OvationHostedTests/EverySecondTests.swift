import SwiftUI
import Testing
@testable import Ovation

@MainActor
@Suite(.timeLimit(.minutes(1)), .leavesNoWindow)
struct EverySecondTests {

    @MainActor
    final class Draws {
        private(set) var count = 0
        func next() -> String {
            count += 1
            return "drawn \(count)"
        }
    }

    @Test("the tick draws its content again on its own, with no clock read in the view")
    func theTickRedrawsItsContent() async throws {
        let draws = Draws()
        _ = RealClick.host(EverySecond { Text(draws.next()) }, size: CGSize(width: 200, height: 60))
        let deadline = ContinuousClock.now + .seconds(5)

        while draws.count < 3, ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(50))
        }

        #expect(draws.count >= 3, "the content was drawn \(draws.count) time(s) in five seconds")
    }
}
