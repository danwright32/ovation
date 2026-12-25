import SwiftData
import SwiftUI
import Testing
import ViewInspector
@testable import Ovation

@MainActor
@Suite(.timeLimit(.minutes(1)), .leavesNoWindow)
struct TwoQuickPressesTests {

    private typealias World = TypedTimeThenReviewTests.World

    private static func settledCount(_ count: () -> Int) async throws -> Int {
        _ = try await RealKey.eventually { count() > 0 }
        for _ in 0..<30 { try await Task.sleep(nanoseconds: 10_000_000) }
        return count()
    }

    @Test("two quick presses of Record record one payment")
    func record() async throws {
        let world = try await World(sent: true)
        world.times.held = nil
        let payment = try #require(try await world.screen()?.payment)
        let entry = PaymentEntry(amount: Money(dollars: 100), method: .zelle,
                                 received: BusinessDate.stamping(Date(timeIntervalSince1970: 1_791_302_400)), press: UUID())
        payment.record(entry)
        payment.record(entry)

        #expect(try await Self.settledCount { world.times.asked } == 1)
    }

    @Test("two quick presses of Delete delete once")
    func delete() async throws {
        let world = try await World(sent: false)
        world.times.held = nil
        let deletion = try #require(try await world.screen()?.deletion)
        deletion.delete(nil)
        deletion.delete(nil)

        #expect(try await Self.settledCount { world.times.asked } == 1)
    }

    @Test("two quick presses of Review open one review")
    func review() async throws {
        let world = try await World(sent: false)
        var opened = 0
        world.times.asAReviewOpens = { opened += 1 }
        let press = try #require(try await world.screen()?.review)
        press()
        press()

        #expect(try await Self.settledCount { opened } == 1)
        #expect(try await world.reviewOpens() != nil)
    }
}
