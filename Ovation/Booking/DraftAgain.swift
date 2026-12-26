import Foundation
import SwiftData

extension Invoice {
    enum DeletedBooking: Equatable, Sendable {
        case mayBeDraftedAgain
        case draftedAgain
    }

    static func openBookingKeys(in invoices: [Invoice]) -> Set<String> {
        Set(invoices.filter { $0.closure == nil }.flatMap(\.shoots).compactMap(\.bookingKey))
    }

    func bookedShootsToDraftAgain(openBookings: Set<String>) -> [Shoot] {
        guard case .deleted = closure, replacedBy == nil else { return [] }
        return orderedShoots.filter { shoot in
            shoot.bookingKey.map { !openBookings.contains($0) } ?? false
        }
    }

    func deletedBooking(openBookings: Set<String>) -> DeletedBooking? {
        guard case .deleted = closure, shoots.contains(where: { $0.bookingKey != nil }) else { return nil }
        return bookedShootsToDraftAgain(openBookings: openBookings).isEmpty ? .draftedAgain : .mayBeDraftedAgain
    }

    func dayOnItsClientsPage(openBookings: Set<String>) -> BusinessDate? {
        guard deletedBooking(openBookings: openBookings) != nil else { return invoiceDate }
        let waiting = bookedShootsToDraftAgain(openBookings: openBookings)
        let booked = waiting.isEmpty ? shoots.filter { $0.bookingKey != nil } : waiting
        return booked.firstDayBooked ?? invoiceDate
    }
}

extension [Shoot] {
    var firstDayBooked: BusinessDate? {
        compactMap(\.dayItWasBookedFor).min { $0.dayKey < $1.dayKey }
    }
}

extension Shoot {
    var dayItWasBookedFor: BusinessDate? {
        let key = bookedStartsAt.map(BusinessCalendar.dayKey(for:)) ?? day?.dayKey
        return key.flatMap(BusinessCalendar.day(forKey:))
    }
}

enum DraftAgainRefusal: Error, Equatable, Sendable {
    case noSuchInvoice
    case notADeletedBooking
    case alreadyDraftedAgain
    case noShootDay
    case launchDayWaits(String)
    case billedInQuickBooks(shootOn: String)

    var sentence: String {
        switch self {
        case .noSuchInvoice:
            return "That deleted draft is no longer there, so its booking was not drafted again."
        case .notADeletedBooking:
            return "That invoice is not a deleted draft of a booking, so nothing was drafted."
        case .alreadyDraftedAgain:
            return "This booking was already drafted again, so nothing more was drafted."
        case .noShootDay:
            return "This booking has no shoot day Ovation can read, so it was not drafted again."
        case .launchDayWaits(let why):
            return why
        case .billedInQuickBooks(let shootOn):
            let day = BusinessCalendar.day(forKey: shootOn).flatMap(BusinessCalendar.shortDate) ?? shootOn
            return "The shoot on \(day) is before launch day, so QuickBooks invoiced it and it was not drafted again."
        }
    }
}

extension BookingDrafter {
    func draftAgain(_ deletedID: PersistentIdentifier, at rate: Money, on day: BusinessDate,
                    launch: LaunchCutoff) async throws -> PersistentIdentifier {
        let gate = MoneyWriteGates.gate(for: modelContainer)
        await gate.lock()
        defer { gate.unlock() }

        return try modelContainer.saveUndoingOnFailure { context in
            let invoices = try context.fetch(FetchDescriptor<Invoice>())
            guard let deleted = invoices.first(where: { $0.persistentModelID == deletedID }) else {
                throw DraftAgainRefusal.noSuchInvoice
            }
            let openBookings = Invoice.openBookingKeys(in: invoices)
            guard let standing = deleted.deletedBooking(openBookings: openBookings) else {
                throw DraftAgainRefusal.notADeletedBooking
            }
            if standing == .draftedAgain {
                guard let draft = deleted.replacedBy, draft.closure == nil else {
                    throw DraftAgainRefusal.alreadyDraftedAgain
                }
                return { draft.persistentModelID }
            }
            guard let launchDay = launch.confirmed else {
                throw DraftAgainRefusal.launchDayWaits(launch.whyDraftingWaits ?? "")
            }
            let booked = deleted.bookedShootsToDraftAgain(openBookings: openBookings)
            let days = booked.compactMap(\.dayItWasBookedFor)
            guard days.count == booked.count, let first = booked.firstDayBooked else {
                throw DraftAgainRefusal.noShootDay
            }
            if case .quickBooks(let shootOn) = launchDay.whoBills(shootOn: first) {
                throw DraftAgainRefusal.billedInQuickBooks(shootOn: shootOn)
            }

            let draft = Invoice.draft(for: deleted.client, kind: .fromABooking, workDay: first,
                                      at: rate, createdOn: day)
            context.insert(draft)
            for (shoot, shootDay) in zip(booked, days) {
                Self.addBooked(BookedShoot(name: shoot.name, day: shootDay, venue: shoot.venue,
                                           bookingKey: shoot.bookingKey, startsAt: shoot.bookedStartsAt,
                                           endsAt: shoot.bookedEndsAt),
                               at: rate, to: draft)
            }
            deleted.replacedBy = draft
            return { draft.persistentModelID }
        }
    }
}

enum DraftAgain {
    static func run(on deletedID: PersistentIdentifier, container: ModelContainer,
                    launch: LaunchCutoff, now: Date) async -> String? {
        do {
            _ = try await BookingDrafter(modelContainer: container)
                .draftAgain(deletedID, at: Pricing.standardHourlyRate, on: .stamping(now), launch: launch)
            return nil
        } catch let refusal as DraftAgainRefusal {
            return refusal.sentence
        } catch {
            return "That booking could not be drafted again: \(error)"
        }
    }
}
