import Foundation
import Testing

/// ovation#655, ovation#718, PRD 1d. Which bookings QuickBooks already billed,
/// decided by the shoot's day through one rule that the stopgap draft command and
/// ovation#32's drain both ask. The New York evening edge is covered where the
/// shoot day is read from a record, in `BookingDrafterTests`.
///
/// EVERY CASE USES A THROWAWAY DEFAULTS SUITE, because the setting WRITES and a
/// test that reached `.standard` would confirm a launch day on Dan's real Ovation.
@MainActor
struct LaunchCutoffTests {

    private static let launch = LaunchDay(dayKey: "2026-10-08")!

    // MARK: the rule

    private static func shootDay(_ key: String) throws -> BusinessDate {
        try #require(BusinessCalendar.day(forKey: key))
    }

    @Test("a shoot the day before launch was billed in QuickBooks")
    func ashootTheDayBeforeIsQuickBooks() throws {
        #expect(Self.launch.whoBills(shootOn: try Self.shootDay("2026-10-07"))
                == .quickBooks(shootOn: "2026-10-07"))
    }

    @Test("a shoot on launch day is Ovation's to draft")
    func ashootOnLaunchDayIsOvations() throws {
        #expect(Self.launch.whoBills(shootOn: try Self.shootDay("2026-10-08")) == .ovation)
    }

    @Test("a shoot months after launch is Ovation's to draft")
    func alaterShootIsOvations() throws {
        #expect(Self.launch.whoBills(shootOn: try Self.shootDay("2027-03-14")) == .ovation)
    }

    /// The rule compares days, so a shoot a year before launch on the same month
    /// and day is still before it.
    @Test("a shoot on the same month and day a year earlier is before launch")
    func thesameDateAYearEarlierIsBefore() throws {
        #expect(Self.launch.whoBills(shootOn: try Self.shootDay("2025-10-08"))
                == .quickBooks(shootOn: "2025-10-08"))
    }

    @Test("a day key that is not a calendar day is refused rather than made plausible")
    func amalformedDayIsRefused() {
        #expect(LaunchDay(dayKey: "2026-13-01") == nil)
        #expect(LaunchDay(dayKey: "") == nil)
        #expect(LaunchDay(dayKey: "8 Oct 2026") == nil)
    }

    // MARK: the stored setting

    /// PRD 1d: the cutoff is recorded as 12 September and that date is a
    /// placeholder, so nothing stored is NOT CONFIRMED, never confirmed as the
    /// placeholder.
    @Test("with nothing stored the cutoff is not confirmed, and drafting waits on it")
    func nothingStoredIsNotConfirmed() throws {
        let throwaway = try ThrowawayDefaults()
        let setting = LaunchCutoffSetting(defaults: throwaway.defaults)

        #expect(setting.cutoff == .notConfirmed)
        #expect(setting.cutoff.confirmed == nil)
        #expect(LaunchCutoff.placeholder.dayKey == "2026-09-12")
        let why = try #require(setting.cutoff.whyDraftingWaits)
        #expect(why.contains("launch day"), "it said \(why)")
        #expect(why.contains("Settings"), "it does not say where to confirm it: \(why)")
    }

    @Test("a confirmed launch day is stored, and a second reader sees it confirmed")
    func confirmingStoresTheDay() throws {
        let throwaway = try ThrowawayDefaults()
        let setting = LaunchCutoffSetting(defaults: throwaway.defaults)

        setting.confirm(Self.launch)

        #expect(setting.cutoff == .confirmed(Self.launch))
        #expect(setting.cutoff.whyDraftingWaits == nil)
        #expect(LaunchCutoffSetting(defaults: throwaway.defaults).cutoff == .confirmed(Self.launch))
    }

    @Test("confirming another day later replaces the first")
    func confirmingAgainCorrectsIt() throws {
        let throwaway = try ThrowawayDefaults()
        let setting = LaunchCutoffSetting(defaults: throwaway.defaults)
        setting.confirm(Self.launch)

        let corrected = try #require(LaunchDay(dayKey: "2026-10-12"))
        setting.confirm(corrected)

        #expect(LaunchCutoffSetting(defaults: throwaway.defaults).cutoff == .confirmed(corrected))
    }

    /// A stored value that is not a day is its own state, with its own sentence,
    /// and it is never read as confirmed: a damaged setting must not open the
    /// queue to drafting (L42, L11).
    @Test("a stored value that is not a day is refused by name and does not confirm")
    func adamagedValueDoesNotConfirm() throws {
        let throwaway = try ThrowawayDefaults()
        throwaway.defaults.set("not a day", forKey: LaunchCutoffSetting.key)

        let cutoff = LaunchCutoffSetting(defaults: throwaway.defaults).cutoff

        #expect(cutoff == .unreadable(stored: "not a day"))
        #expect(cutoff.confirmed == nil)
        let why = try #require(cutoff.whyDraftingWaits)
        #expect(why.contains("could not be read"), "it said \(why)")
        #expect(why != LaunchCutoff.notConfirmed.whyDraftingWaits)
    }

    @Test("what Settings says the launch day decides names the shoot, as the rule does")
    func settingsSaysTheShootDecides() {
        let said = LaunchCutoff.whatTheDayDecides
        #expect(said.hasPrefix("Shoots before this day"), "it said \(said)")
        #expect(!said.localizedCaseInsensitiveContains("committed"), "it said \(said)")
    }

    @Test("what Settings says the launch day decides names when email starts reaching clients")
    func settingsSaysWhenEmailReachesClients() {
        let said = LaunchCutoff.whatTheDayDecides
        #expect(said.hasSuffix("Email goes to your test address before this day, and to clients from it on."),
                "it said \(said)")
    }
}
