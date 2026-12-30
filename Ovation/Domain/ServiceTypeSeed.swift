// ovation#107, PRD 5.4. The service types a fresh installation starts with.
//
// WHY THIS IS NOT IN LineItem.swift BESIDE THE MODEL. A `startingList()` was
// written there during ovation#60 and removed in the same change, because
// nothing seeded a store yet and a seeder nobody calls is dead code that its own
// docstring turns into a decision nobody revisits (L29, L346). It comes back
// here, with the launch sequence that calls it, and not before.
//
// THE WHOLE LIST GOES INTO AN EMPTY STORE AND NEVER AGAIN, and that is the part
// worth getting right rather than the list. The NAME of a type is Dan's, and PRD 5.4
// lets him rename one from inside an invoice. A seeder that put the list back on
// every launch would undo that rename with no symptom except the name reverting.
//
// A STORE HE HAS ALREADY SHAPED GETS ONLY WHAT THE LIST GAINED LATER, Print sale and
// Licensing (ovation#1266), once each: a type already under that name, his own or a
// RETIRED one, is kept and told what it is, and one he renamed or retired is found
// by its role, so nothing is put back or doubled. A store holding types but no hourly
// Photography, which is never deleted, never got the list, so it gains the whole of it.
//
// IT IS ONE SAVE. Saving per type and failing halfway would leave rows in the
// store, so the next launch would find the store non empty and never seed the
// rest: the missing one would be missing forever, and nothing would report it
// (L368).
import Foundation
import SwiftData

extension ServiceType {

    /// PRD 5.4's proposed starting list.
    ///
    /// NO DEFAULT AMOUNT ON ANY OF THEM, and that is a decision rather than an
    /// omission. PRD 5.3's $250 per hour belongs to whatever the invoice freezes
    /// its rate from, and `LineItem.hourly(hours:at:)` takes that frozen rate, so
    /// copying it onto the service type as well would give one fact two homes and
    /// let the two drift with nothing reporting it (L83). Rush turnaround and
    /// preview images have no amount recorded anywhere, so nil here is the truth
    /// rather than a placeholder standing in for one (L548).
    ///
    /// THE REFERRAL CREDIT IS NOT HERE. It was in PRD 5.4's list until round 6 of
    /// ovation#111 took the credit out of the line items (ovation#126). With no
    /// credit line there is nothing a credit service type could be chosen for, so
    /// it would be a picker entry that no line can legitimately use (L611).
    static func startingList() -> [ServiceType] {
        [
            ServiceType(name: "Photography", role: .hourlyPhotography, defaultUnitAmount: nil),
            ServiceType(name: "Print sale", role: .printSale, defaultUnitAmount: nil),
            ServiceType(name: "Licensing", role: .licensing, defaultUnitAmount: nil),
            ServiceType(name: "Rush turnaround", role: .photographyExtra, defaultUnitAmount: nil),
            ServiceType(name: "Preview images", role: .photographyExtra, defaultUnitAmount: nil),
        ]
    }

    private static let startingNames = startingList().map(\.name)

    static func inPickerOrder(_ types: [ServiceType]) -> [ServiceType] {
        func place(_ type: ServiceType) -> Int {
            startingNames.firstIndex { $0.caseInsensitiveCompare(type.name) == .orderedSame } ?? startingNames.count
        }
        return types.sorted {
            let (first, second) = (place($0), place($1))
            guard first == second else { return first < second }
            return $0.name.localizedStandardCompare($1.name) == .orderedAscending
        }
    }
}

enum ServiceTypeSeed {

    /// Puts the starting list into a store that holds no service type at all, and
    /// into any other only what the list gained since that store was seeded.
    ///
    /// Returns how many were written, which is 0 once a store has them. The count is
    /// returned rather than a Bool so a caller can say what happened: "seeded 5" and
    /// "already had some" are different facts, and a seeder that reports nothing is
    /// one nobody can tell ran (L98).
    ///
    /// The write is made in a context of its own, so a seed whose save fails
    /// leaves nothing for a later save to store.
    @discardableResult
    static func seedIfEmpty(_ container: ModelContainer) throws -> Int {
        try container.saveUndoingOnFailure { written in
            let held = try written.fetch(FetchDescriptor<ServiceType>())
            guard !held.isEmpty else {
                let list = ServiceType.startingList()
                for type in list { written.insert(type) }
                return { list.count }
            }
            let changed = topUp(held, in: written)
            return { changed }
        }
    }

    static func count(in container: ModelContainer) throws -> Int {
        try container.reading { try $0.fetchCount(FetchDescriptor<ServiceType>()) }
    }

    private static let addedSince: Set<ServiceRole> = [.printSale, .licensing]

    private static func topUp(_ held: [ServiceType], in context: ModelContext) -> Int {
        var changed = 0
        let listWasWritten = held.contains { $0.role.isByTheHour }
        for starting in ServiceType.startingList() where !(listWasWritten && starting.role.isByTheHour) {
            let named = held.first { $0.name.caseInsensitiveCompare(starting.name) == .orderedSame }
            if let named {
                guard named.role == .ordinary else { continue }
                named.role = starting.role
                if starting.role.isByTheHour { named.defaultUnitAmount = nil }
            } else {
                guard !listWasWritten || (addedSince.contains(starting.role)
                                          && !held.contains { $0.role == starting.role }) else { continue }
                context.insert(starting)
            }
            changed += 1
        }
        return changed
    }
}
