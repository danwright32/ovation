import Foundation
@testable import Ovation

extension LaunchCutoff {

    /// A confirmed launch day before every date any fixture's work is given, for a
    /// screen that is about something other than launch day. The pure suite keeps
    /// the same value in `OvationTests/LaunchCutoffFixture.swift`, because that
    /// target cannot import this one's app module.
    static let beforeAnyFixture = LaunchCutoff.confirmed(LaunchDay(dayKey: "2000-01-01")!)
}
