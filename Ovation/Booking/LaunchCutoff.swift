// ovation#655, ovation#718, PRD 1d. WHICH BOOKINGS QUICKBOOKS ALREADY BILLED,
// decided by one rule.
//
// NOTHING JOINS A QUEUED BOOKING TO ITS QUICKBOOKS INVOICE (a draft carries no
// number, so the QuickBooks importer's refusal of a number already held never
// sees it), so this day is the only thing standing between a queued booking and
// a second invoice to a real client.
//
// THE SHOOT DECIDES, NEVER THE COMMIT. Dan invoices on the shoot day or the
// morning after, so every shoot before launch day was billed in QuickBooks, and
// every shoot on or after it is Ovation's, however early it was entered in
// Downbeat. Judged by when the booking was committed, a shoot booked in December
// for January would be left to QuickBooks and billed nowhere, and a rerun sent
// after launch for an earlier shoot would be billed twice.
//
// ONE RULE, ASKED BY EVERY CALLER. `LaunchDay.whoBills` is the predicate, and the
// stopgap draft command (ovation#461) reaches it through `BookingDrafter`, which
// is where ovation#32's drain must reach it too. A second spelling of "before the
// cutoff" in the drain is two rules that agree only until one of them is edited
// (L342, L370). `BookingDrafter.draft` takes a `LaunchDay` with no default, so
// nothing can draft without having one confirmed (L168).
//
// THE DAY IS NEW YORK'S. PRD 1d takes the cutoff "from the one business calendar
// rather than the machine's locale", so the shoot day is Downbeat's own day key,
// authored in New York, and never re-derived from the start instant: a shoot at
// 23:30 in New York the evening before launch is already launch day in UTC.
//
// THE PLACEHOLDER IS NOT A CONFIRMED DAY. PRD 1d records the cutoff as 2026-09-12
// AND says that date is a placeholder, and that the drain refuses until it has
// been confirmed as the launch day: a placeholder nothing forces anybody to move
// stays where it was put. So nothing stored means NOT CONFIRMED, never "confirmed
// as the 12th", and the only way to a `.confirmed` value is somebody pressing
// Confirm in Settings (Dan, 2026-10-08: a Settings field with a Confirm control).
//
// WHERE IT IS KEPT, and what that costs. In the app's preferences, like the
// invoice footer (ovation#319), because it is a setting Dan types rather than a
// record. It is therefore NOT in a backup. A Mac restored from one comes back
// with the launch day unconfirmed, which refuses drafting and says so, so the
// loss fails closed rather than open (L42).
import Foundation
import Observation

/// One business day on which Ovation took over billing from QuickBooks.
struct LaunchDay: Equatable, Hashable, Sendable {

    /// `yyyy-MM-dd` in the business calendar.
    let dayKey: String

    /// Nil for a key that is not a calendar day, so a malformed day is refused
    /// rather than made plausible (L50).
    init?(dayKey: String) {
        guard BusinessCalendar.day(forKey: dayKey) != nil else { return nil }
        self.dayKey = dayKey
    }

    /// The business day an instant fell on.
    init(containing instant: Date) {
        dayKey = BusinessCalendar.dayKey(for: instant)
    }

    var day: BusinessDate {
        BusinessCalendar.day(forKey: dayKey) ?? .stamping(Date(timeIntervalSince1970: 0))
    }

    /// "8 Oct 2026", the form the screens use.
    var written: String {
        BusinessCalendar.day(forKey: dayKey).flatMap(BusinessCalendar.shortDate) ?? dayKey
    }

    /// Who billed a shoot, decided by the day it was on.
    enum WhoBills: Equatable, Sendable {
        /// A shoot before launch, so QuickBooks invoiced it. Carries the shoot's
        /// day, which is what a report about it has to name.
        case quickBooks(shootOn: String)
        /// A shoot on launch day or after.
        case ovation
    }

    /// THE RULE. Day keys are ISO ordered, so comparing the strings compares the
    /// days (`BusinessCalendar.dayKeyFormat`).
    func whoBills(shootOn shootDay: BusinessDate) -> WhoBills {
        shootDay.dayKey < dayKey ? .quickBooks(shootOn: shootDay.dayKey) : .ovation
    }

    func hasArrived(at now: Date) -> Bool {
        BusinessCalendar.dayKey(for: now) >= dayKey
    }
}

/// Where the launch day stands.
enum LaunchCutoff: Equatable, Sendable {
    /// Nothing has been confirmed. The state every installation starts in.
    case notConfirmed
    case confirmed(LaunchDay)
    /// Something is stored and it is not a day. Its own state because the remedy
    /// is the same and the cause is not, and it must never read as confirmed.
    case unreadable(stored: String)

    /// PRD 1d's placeholder, recorded so it is written down once. It confirms
    /// nothing.
    static let placeholder = LaunchDay(dayKey: "2026-09-12")!

    var confirmed: LaunchDay? {
        if case .confirmed(let day) = self { return day }
        return nil
    }

    /// What the day decides, said under the launch day in Settings. It sits beside
    /// the rule so the two name the same thing.
    static let whatTheDayDecides = "Shoots before this day were invoiced in QuickBooks, "
        + "so Ovation leaves them there and drafts only the ones from this day on. "
        + "Email goes to your test address before this day, and to clients from it on."

    /// Why the booking queue may not be drafted from, naming where that is fixed,
    /// or nil once a day is confirmed (L111, L399).
    var whyDraftingWaits: String? {
        switch self {
        case .confirmed:
            return nil
        case .notConfirmed:
            return "Confirm Ovation's launch day in Settings, under Bookings, first. "
                + "Shoots before that day were invoiced in QuickBooks, and drafting "
                + "them here would bill those clients twice."
        case .unreadable:
            return "The launch day saved in Settings could not be read, so Ovation "
                + "cannot tell which bookings QuickBooks already invoiced. Confirm it "
                + "again in Settings, under Bookings."
        }
    }
}

extension LaunchCutoff {

    /// Why the launch day stops this invoice going out (PRD 1d, ovation#914 R4).
    ///
    /// ASKED ONLY OF AN INVOICE NOT YET SENT, because the send is the moment it is
    /// billed. A reminder about an invoice already out bills nothing, and every
    /// imported QuickBooks invoice is dated before launch day and may still be
    /// chased from here.
    ///
    /// THE RULE IS `LaunchDay.whoBills`, the one booked shoots are drafted by, never
    /// a second comparison of days written here (L342, L370).
    ///
    /// NOT A PROPERTY OF THE INVOICE, for the reason the footer's are not: the day
    /// is a setting, so `Invoice.refusals` cannot see it. An invoice with no date, or
    /// one whose stored day is not a day, is refused by those rules instead, so
    /// nothing here guesses a day.
    ///
    /// ASKED THROUGH `ReviewGate`, which is handed the launch day the way it is
    /// handed the footer, so the invoice screen, Review and the send all refuse what
    /// this refuses.
    func refusals(for invoice: Invoice) -> Set<InvoiceRefusal> {
        guard case .notSent = invoice.sentStatus,
              let stored = invoice.invoiceDate,
              let workDay = BusinessCalendar.day(forKey: stored.dayKey) else { return [] }
        switch self {
        case .notConfirmed: return [.launchDayNotConfirmed]
        case .unreadable: return [.launchDayUnreadable]
        case .confirmed(let launchDay):
            switch launchDay.whoBills(shootOn: workDay) {
            case .quickBooks: return [.workBeforeLaunchDay]
            case .ovation: return []
            }
        }
    }
}

/// The launch day as stored, shared by the Settings pane that confirms it and the
/// menu command that waits on it.
///
/// OBSERVABLE, AND ONE OBJECT FOR BOTH, so confirming in Settings re-enables the
/// menu entry at once rather than at the next launch (L14). A preference read
/// inside a menu's body is not something SwiftUI watches.
///
/// INJECTED WITH NO DEFAULT RESOLVING TO `.standard`, the same as
/// `InvoiceFooterSetting`: this WRITES, so a test reaching the real domain would
/// confirm a launch day on Dan's Ovation (L201).
@Observable
@MainActor
final class LaunchCutoffSetting {

    static let key = "bookings.launch-day.confirmed"

    @ObservationIgnored private let defaults: UserDefaults
    private(set) var cutoff: LaunchCutoff

    init(defaults: UserDefaults) {
        self.defaults = defaults
        cutoff = Self.read(defaults)
    }

    /// Records `day` as the confirmed launch day, replacing any before it.
    func confirm(_ day: LaunchDay) {
        defaults.set(day.dayKey, forKey: Self.key)
        cutoff = .confirmed(day)
    }

    private static func read(_ defaults: UserDefaults) -> LaunchCutoff {
        // `object(forKey:)` rather than `string(forKey:)`, because the latter
        // answers nil for a stored number, which would read damage as absence.
        guard let stored = defaults.object(forKey: key) else { return .notConfirmed }
        guard let text = stored as? String else { return .unreadable(stored: "\(stored)") }
        guard let day = LaunchDay(dayKey: text) else { return .unreadable(stored: text) }
        return .confirmed(day)
    }
}
