import Foundation
import Testing

/// ovation#45, PRD 5.10a. Whether the sent match probe has passed on this Mac, which
/// the probe writes and the hourly check reads, over a throwaway defaults suite.
struct SentMatchProbePassTests {

    @Test("with nothing written, the probe has not passed")
    func nothingWrittenIsNotAPass() throws {
        let throwaway = try ThrowawayDefaults()

        #expect(!SentMatchProbePass(defaults: throwaway.defaults).hasPassed)
    }

    @Test("a pass recorded through one reader is seen by another over the same defaults")
    func arecordedPassIsSeen() throws {
        let throwaway = try ThrowawayDefaults()
        let moment = Date(timeIntervalSince1970: 1_794_531_600)

        SentMatchProbePass(defaults: throwaway.defaults).record(at: moment)

        let reader = SentMatchProbePass(defaults: throwaway.defaults)
        #expect(reader.hasPassed)
        #expect(reader.passedAt == moment)
    }

    /// A damaged value keeps the check from recording, which leaves every invoice as it
    /// was; reading it as a pass would let an unproven match write sent statuses.
    @Test("a value that is not a recorded time is not a pass", arguments: Damage.allCases)
    func damageIsNotAPass(stored: Damage) throws {
        let throwaway = try ThrowawayDefaults()
        throwaway.defaults.set(stored.value, forKey: SentMatchProbePass.key)

        #expect(!SentMatchProbePass(defaults: throwaway.defaults).hasPassed)
    }

    enum Damage: CaseIterable, Sendable {
        case word, number, flag, empty

        var value: Any {
            switch self {
            case .word: "yes"
            case .number: 1
            case .flag: true
            case .empty: ""
            }
        }
    }
}
