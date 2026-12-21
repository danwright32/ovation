// PRD 51v. A shoot a client has booked, as a date panel's calendar marks it.
//
// Read from the shoots the store already holds, the ones a booking made, so the
// panel fetches nothing and has nothing to wait for.
import Foundation

struct ClientBooking: Equatable, Identifiable, Sendable {
    /// The booking's own key, so one booking reached through two invoices is
    /// marked once.
    let id: String
    /// The day the invoice screen writes for the shoot.
    let day: BusinessDate
    let name: String
    /// "7:00 to 9:00 PM", from the booked start and end the drafter keeps
    /// (ovation#1074), or nil where the store holds the booking's day and no
    /// times: every shoot drafted before schema version 15, and one moved off the
    /// day it was booked for.
    let times: String?

    /// What is written under the calendar on this booking's day.
    var said: String { times.map { "\(name), booked \($0)" } ?? name }

    /// Every shoot this client has booked, earliest first.
    ///
    /// A booking is read through the invoices still open and the drafts Dan
    /// deleted, since deleting a draft does not call the shoot off. One whose only
    /// invoice was canceled marks no day. Where one booking is on an open invoice
    /// and a deleted draft, the open one's day and times are marked.
    static func of(_ client: Client?) -> [ClientBooking] {
        guard let client else { return [] }
        var seen = Set<String>()
        return client.invoices
            .compactMap { invoice -> (shoots: [Shoot], open: Bool)? in
                switch invoice.closure {
                case nil: return (invoice.shoots, true)
                case .deleted: return (invoice.shoots, false)
                case .cancelled: return nil
                }
            }
            .flatMap { invoice in invoice.shoots.map { (shoot: $0, open: invoice.open) } }
            .compactMap { found -> (booking: ClientBooking, starts: Date, open: Bool)? in
                let shoot = found.shoot
                guard let key = shoot.bookingKey, let when = shoot.when else { return nil }
                var times: String?
                var starts = when.day.instant
                // Only on the day they were booked for: a shoot Dan moved to another
                // day would otherwise be written up with times that day never had.
                if let booked = shoot.bookedStartsAt, let until = shoot.bookedEndsAt,
                   BusinessCalendar.dayKey(for: booked) == when.day.dayKey {
                    times = BusinessCalendar.clockSpan(from: booked, to: until)
                    starts = booked
                } else if case .timed(let startsAt, let endsAt) = when {
                    times = BusinessCalendar.clockSpan(from: startsAt.instant, to: endsAt)
                    starts = startsAt.instant
                }
                return (ClientBooking(id: key, day: when.day, name: shoot.name, times: times),
                        starts, found.open)
            }
            // Open first, so the de-duplication keeps an open invoice's shoot over a
            // deleted draft's, whichever day comes first; then earliest first.
            .sorted { ($0.open ? 0 : 1, $0.booking.day.dayKey, $0.starts, $0.booking.id)
                < ($1.open ? 0 : 1, $1.booking.day.dayKey, $1.starts, $1.booking.id) }
            .filter { seen.insert($0.booking.id).inserted }
            .sorted {
                ($0.booking.day.dayKey, $0.starts, $0.booking.id)
                    < ($1.booking.day.dayKey, $1.starts, $1.booking.id)
            }
            .map(\.booking)
    }
}
