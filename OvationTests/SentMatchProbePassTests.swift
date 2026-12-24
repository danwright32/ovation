import Foundation
import Testing

struct SentMatchProbePassTests {

    private static let moment = Date(timeIntervalSince1970: 1_794_531_600)

    @Test("with nothing written, no kind of send has passed", arguments: SentMatchKind.allCases)
    func nothingWrittenIsNotAPass(kind: SentMatchKind) throws {
        #expect(!SentMatchProbePass(defaults: try ThrowawayDefaults().defaults).hasPassed(kind))
    }

    @Test("a pass is seen by another reader, for its own kind of send and no other", arguments: SentMatchKind.allCases)
    func aRecordedPassIsSeenForItsOwnKind(kind: SentMatchKind) throws {
        let throwaway = try ThrowawayDefaults()

        #expect(SentMatchProbePass(defaults: throwaway.defaults).record(kind, met: kind.requiredMarks, at: Self.moment))

        let reader = SentMatchProbePass(defaults: throwaway.defaults)
        #expect(reader.passedAt(kind) == Self.moment)
        #expect(SentMatchKind.allCases.filter(reader.hasPassed) == [kind])
    }

    @Test("a pass names the marks it was judged against", arguments: SentMatchKind.allCases)
    func aPassNamesItsMarks(kind: SentMatchKind) throws {
        let throwaway = try ThrowawayDefaults()
        SentMatchProbePass(defaults: throwaway.defaults)
            .record(kind, met: Set(SentMatchMark.allCases), at: Self.moment)

        let stored = try #require(throwaway.defaults.string(forKey: SentMatchProbePass.key(for: kind)))
        #expect(kind.requiredMarks.allSatisfy { stored.contains("\"\($0.rawValue)\"") })
    }

    @Test("a pass that lacks a mark required today counts as no pass, whichever mark it lacks",
          arguments: SentMatchKind.allCases)
    func aPassLackingACurrentMarkIsNoPass(kind: SentMatchKind) throws {
        for lacking in kind.requiredMarks {
            let throwaway = try ThrowawayDefaults()
            let marks = kind.requiredMarks.subtracting([lacking]).map { "\"\($0.rawValue)\"" }.joined(separator: ",")
            throwaway.defaults.set(#"{"marks":[\#(marks)],"passedAt":"2026-11-12T17:00:00Z"}"#,
                                   forKey: SentMatchProbePass.key(for: kind))

            #expect(!SentMatchProbePass(defaults: throwaway.defaults).hasPassed(kind), "\(lacking) was not asked for")
        }
    }

    @Test("a pass recorded for the rule each kind was matched by before is no pass", arguments: SentMatchKind.allCases)
    func aPassForTheOlderRuleIsNoPass(kind: SentMatchKind) throws {
        let throwaway = try ThrowawayDefaults()
        let marks = ["found", "no-false-positives", "drafts-refused", "drafts-seen", "labels-present", "recipients-present",
                     "enough-cases", "correction-found", "correction-told-apart", "reminder-found", "copy-found"]
            .map { "\"\($0)\"" }.joined(separator: ",")
        throwaway.defaults.set(#"{"marks":[\#(marks)],"passedAt":"2026-12-20T17:00:00Z"}"#,
                               forKey: SentMatchProbePass.key(for: kind))

        #expect(!SentMatchProbePass(defaults: throwaway.defaults).hasPassed(kind))
    }

    @Test("a run that did not meet every mark records nothing", arguments: SentMatchKind.allCases)
    func aRunShortOfAMarkRecordsNothing(kind: SentMatchKind) throws {
        for lacking in kind.requiredMarks {
            let throwaway = try ThrowawayDefaults()

            #expect(!SentMatchProbePass(defaults: throwaway.defaults)
                .record(kind, met: kind.requiredMarks.subtracting([lacking]), at: Self.moment))
            #expect(throwaway.defaults.object(forKey: SentMatchProbePass.key(for: kind)) == nil)
        }
    }

    @Test("a pass from before passes named their marks is honored for nothing",
          arguments: ["mail.sent-match-probe.passed-at", "mail.sent-match-probe.corrections-passed-at"])
    func anUnnamedPassIsNoPass(key: String) throws {
        let throwaway = try ThrowawayDefaults()
        throwaway.defaults.set("2026-11-12T17:00:00Z", forKey: key)

        let reader = SentMatchProbePass(defaults: throwaway.defaults)
        #expect(SentMatchKind.allCases.filter(reader.hasPassed).isEmpty)
    }

    enum Damage: CaseIterable, Sendable {
        case word, number, flag, empty, marksAlone, unreadableMoment

        var value: Any {
            let marks = SentMatchMark.allCases.map { "\"\($0.rawValue)\"" }.joined(separator: ",")
            switch self {
            case .word: return "yes"
            case .number: return 1
            case .flag: return true
            case .empty: return ""
            case .marksAlone: return #"{"marks":[\#(marks)]}"#
            case .unreadableMoment: return #"{"marks":[\#(marks)],"passedAt":"yesterday"}"#
            }
        }
    }

    @Test("a value that is not a recorded pass is not a pass", arguments: Damage.allCases)
    func damageIsNotAPass(stored: Damage) throws {
        let throwaway = try ThrowawayDefaults()
        throwaway.defaults.set(stored.value, forKey: SentMatchProbePass.key(for: .firstSend))

        #expect(!SentMatchProbePass(defaults: throwaway.defaults).hasPassed(.firstSend))
    }
}
