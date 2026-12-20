// ovation#45, PRD 5.10a. WHETHER THE SENT MATCH PROBE HAS PASSED ON THIS MAC.
//
// The hourly sent folder check records nothing from Gmail until this says yes (Dan's
// decision on ovation#45). Only scripts/measure-sent-match.sh writes it, and only when
// every pass mark in docs/SENT-MATCH-PROBE.md is met. The probe's package links this
// same file, so the writer and the reader cannot disagree about the key or what counts
// as a pass.
//
// A LOST CORRECTION WAITS ON A PASS OF ITS OWN (ovation#1002). The probe measures
// a correction's own search only when it is given invoices Ovation sent a
// correction for, and only a run that also met every mark about that search
// records `correctionsKey`. Until then the hourly check never looks for a lost
// correction, which stays waiting for Dan's answer, as before the search existed.
//
// A PER MAC SETTING, kept in UserDefaults like `LaunchCutoffSetting`. The app reads
// `.standard`, which for the installed app is the `shippingDomain` below; the app is
// not sandboxed, so another process writing that domain writes what the app reads.
import Foundation

struct SentMatchProbePass {
    static let key = "mail.sent-match-probe.passed-at"
    /// Where a pass that also measured a correction's own search is recorded.
    static let correctionsKey = "mail.sent-match-probe.corrections-passed-at"
    /// The installed app's own defaults domain, where the probe writes. A Debug build
    /// reads its own domain, so a pass recorded for the installed app never opens it.
    static let shippingDomain = "com.danwright.ovation"

    private let defaults: UserDefaults

    init(defaults: UserDefaults) {
        self.defaults = defaults
    }

    /// Read afresh on every call, because the probe writes from another process while
    /// the app is open.
    var hasPassed: Bool { passedAt != nil }

    /// When the probe recorded its pass. Anything stored that is not such a time is no
    /// pass, so damage keeps the check from recording rather than letting it.
    var passedAt: Date? { moment(at: Self.key) }

    /// Whether a pass has also measured a correction's own search, read afresh on
    /// every call as `hasPassed` is.
    var hasPassedForCorrections: Bool { moment(at: Self.correctionsKey) != nil }

    func record(at moment: Date) {
        defaults.set(ISO8601DateFormatter().string(from: moment), forKey: Self.key)
    }

    func recordForCorrections(at moment: Date) {
        defaults.set(ISO8601DateFormatter().string(from: moment), forKey: Self.correctionsKey)
    }

    private func moment(at key: String) -> Date? {
        guard let text = defaults.object(forKey: key) as? String else { return nil }
        return ISO8601DateFormatter().date(from: text)
    }
}
