import Foundation
import Observation

enum SentMatchKind: String, CaseIterable, Codable, Sendable {
    case firstSend = "first-send"
    case correction
    case reminder
    case copy

    var requiredMarks: Set<SentMatchMark> {
        let marksOfEveryRun: Set<SentMatchMark> = [
            .found, .noFalsePositives, .draftsRefused, .draftsSeen, .labelsPresent, .recipientsPresent, .enoughCases,
            .replyDetailsPresent, .kindsToldApart,
        ]
        switch self {
        case .firstSend: return marksOfEveryRun
        case .correction: return marksOfEveryRun.union([.correctionFound])
        case .reminder: return marksOfEveryRun.union([.reminderFound])
        case .copy: return marksOfEveryRun.union([.copyFound])
        }
    }
}

enum SentMatchMark: String, CaseIterable, Codable, Sendable {
    case found = "found"
    case noFalsePositives = "no-false-positives"
    case draftsRefused = "drafts-refused"
    case draftsSeen = "drafts-seen"
    case labelsPresent = "labels-present"
    case recipientsPresent = "recipients-present"
    case enoughCases = "enough-cases"
    case replyDetailsPresent = "reply-details-present"
    case kindsToldApart = "kinds-told-apart"
    case correctionFound = "correction-found"
    case reminderFound = "reminder-found"
    case copyFound = "copy-found"
}

@MainActor
@Observable
final class SentMatchPasses {
    private(set) var passed: Set<SentMatchKind>
    private let read: @MainActor (SentMatchKind) -> Bool

    init(read: @escaping @MainActor (SentMatchKind) -> Bool) {
        self.read = read
        passed = Set(SentMatchKind.allCases.filter(read))
    }

    convenience init(_ probePass: SentMatchProbePass) {
        self.init(read: { probePass.hasPassed($0) })
    }

    func hasPassed(_ kind: SentMatchKind) -> Bool {
        let hasNow = read(kind)
        if hasNow != passed.contains(kind) { passed.formSymmetricDifference([kind]) }
        return hasNow
    }
}

struct SentMatchProbePass {
    static let shippingDomain = "com.danwright.ovation"

    static func key(for kind: SentMatchKind) -> String { "mail.sent-match-probe.own-sends." + kind.rawValue }

    private struct Recorded: Codable {
        let passedAt: String
        let marks: [String]
    }

    private let defaults: UserDefaults

    init(defaults: UserDefaults) {
        self.defaults = defaults
    }

    func hasPassed(_ kind: SentMatchKind) -> Bool { passedAt(kind) != nil }

    func passedAt(_ kind: SentMatchKind) -> Date? {
        guard let text = defaults.object(forKey: Self.key(for: kind)) as? String,
              let recorded = try? JSONDecoder().decode(Recorded.self, from: Data(text.utf8)),
              kind.requiredMarks.isSubset(of: Set(recorded.marks.compactMap(SentMatchMark.init(rawValue:))))
        else { return nil }
        return ISO8601DateFormatter().date(from: recorded.passedAt)
    }

    @discardableResult
    func record(_ kind: SentMatchKind, met marks: Set<SentMatchMark>, at moment: Date) -> Bool {
        guard kind.requiredMarks.isSubset(of: marks) else { return false }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let recorded = Recorded(passedAt: ISO8601DateFormatter().string(from: moment),
                                marks: kind.requiredMarks.map(\.rawValue).sorted())
        guard let data = try? encoder.encode(recorded) else { return false }
        defaults.set(String(decoding: data, as: UTF8.self), forKey: Self.key(for: kind))
        return true
    }
}
