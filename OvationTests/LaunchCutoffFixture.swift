import Foundation

extension LaunchCutoff {

    /// A confirmed launch day before every date any fixture's work is given, for a
    /// case that is about something other than launch day. A case about launch day
    /// names its own.
    static let beforeAnyFixture = LaunchCutoff.confirmed(LaunchDay(dayKey: "2000-01-01")!)
}
