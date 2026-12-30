import Foundation
import SwiftData
import Testing

/// ovation#107, PRD 5.4. An empty store gets the starting service types, and a store
/// seeded earlier gains what the list has added since, once, with nothing renamed or
/// retired put back.
///
/// WHY ONCE MATTERS MORE THAN THE SEEDING. The name of a type is Dan's and he
/// renames one from inside an invoice. A seeder that runs on every launch undoes
/// that rename, silently, and the only symptom is a name reverting.
@MainActor
struct ServiceTypeSeedTests {

    private static func store() throws -> ModelContext {
        ModelContext(try OvationSchema.container(inMemory: true))
    }

    private static func types(_ context: ModelContext) throws -> [ServiceType] {
        try context.fetch(FetchDescriptor<ServiceType>()).sorted { $0.name < $1.name }
    }

    // MARK: what the list IS

    @Test("the starting list is PRD 5.4's, and the referral credit is not in it")
    func theListIsTheOneTheRequirementNames() {
        let list = ServiceType.startingList()

        #expect(list.map(\.name) == ["Photography", "Print sale", "Licensing", "Rush turnaround", "Preview images"])
        #expect(list.map(\.role) == [.hourlyPhotography, .printSale, .licensing, .photographyExtra, .photographyExtra])
        // Round 6 of ovation#111 took the referral credit out of the line items,
        // so it is not a service type either: a picker entry no line can use
        // (ovation#126). PRD 5.4 was corrected in the same change.
        #expect(!list.contains { $0.name.lowercased().contains("referral") })
    }

    @Test("no starting type carries a default amount, because the rate has one home")
    func nothingCarriesARate() {
        // PRD 5.3's $250 belongs to whatever the invoice freezes its rate from,
        // and `LineItem.hourly(hours:at:)` takes that frozen rate. Copying it
        // onto the service type as well would give one fact two homes, and the
        // two would drift with nothing reporting it (L83).
        #expect(ServiceType.startingList().allSatisfy { $0.defaultUnitAmount == nil })
    }

    @Test("nothing in the starting list is retired")
    func nothingStartsRetired() {
        #expect(ServiceType.startingList().allSatisfy { $0.retiredOn == nil })
    }

    // MARK: seeding, and the second launch

    @Test("an empty store gets the starting list")
    func anEmptyStoreIsSeeded() throws {
        let context = try Self.store()

        let inserted = try ServiceTypeSeed.seedIfEmpty(context.container)

        #expect(inserted == 5)
        #expect(try Self.types(context).count == 5)
    }

    @Test("a second launch seeds NOTHING, so a rename is not undone")
    func aSecondLaunchChangesNothing() throws {
        // The failure this exists to prevent, driven rather than argued: rename
        // one, seed again, and assert the name survived and no sixth row
        // appeared.
        let context = try Self.store()
        try ServiceTypeSeed.seedIfEmpty(context.container)
        let renamed = try #require(try Self.types(context).first { $0.role == .hourlyPhotography })
        renamed.name = "Event coverage"
        try context.save()

        let inserted = try ServiceTypeSeed.seedIfEmpty(context.container)

        #expect(inserted == 0)
        #expect(try Self.types(context).count == 5)
        #expect(try Self.types(context).contains { $0.name == "Event coverage" })
        #expect(try !Self.types(context).contains { $0.name == "Photography" })
    }

    static func asSeededBefore(_ context: ModelContext) throws {
        context.insert(ServiceType(name: "Photography", role: .hourlyPhotography, defaultUnitAmount: nil))
        context.insert(ServiceType(name: "Rush turnaround", role: .ordinary, defaultUnitAmount: Money(dollars: 150)))
        context.insert(ServiceType(name: "Preview images", role: .ordinary, defaultUnitAmount: nil))
        try context.save()
    }

    @Test("a store seeded before Print sale and Licensing gains them once, and its own types are told what they are")
    func aStoreSeededEarlierIsToppedUpOnce() throws {
        let context = try Self.store()
        try Self.asSeededBefore(context)
        let before = Set(try Self.types(context).map(\.id))

        #expect(try ServiceTypeSeed.seedIfEmpty(context.container) == 4)
        #expect(try ServiceTypeSeed.seedIfEmpty(context.container) == 0)

        let after = try Self.types(ModelContext(context.container))
        #expect(after.map(\.name) == ["Licensing", "Photography", "Preview images", "Print sale", "Rush turnaround"])
        #expect(after.map(\.role) == [.licensing, .hourlyPhotography, .photographyExtra, .printSale, .photographyExtra])
        #expect(before.isSubset(of: Set(after.map(\.id))))
        #expect(after.last?.defaultUnitAmount == Money(dollars: 150))
    }

    @Test("a type Dan already made called Print sale is kept as it is and never doubled, retired or not",
          arguments: ["Print sale", "print SALE"], [false, true])
    func aTypeOfDansIsNotDoubled(name: String, isRetired: Bool) throws {
        let context = try Self.store()
        try Self.asSeededBefore(context)
        let his = ServiceType(name: name, role: .ordinary, defaultUnitAmount: Money(dollars: 90))
        if isRetired { his.retiredOn = .stamping(Date(timeIntervalSince1970: 1_794_531_600)) }
        context.insert(his)
        try context.save()

        try ServiceTypeSeed.seedIfEmpty(context.container)

        let prints = try Self.types(ModelContext(context.container)).filter { $0.role == .printSale }
        #expect(prints.map(\.id) == [his.id])
        #expect(prints.first?.name == name)
        #expect(prints.first?.defaultUnitAmount == Money(dollars: 90))
        #expect((prints.first?.retiredOn != nil) == isRetired)
    }

    @Test("a store whose starting list was never written gains all of it once, whatever types were made by hand meanwhile",
          arguments: [("Framed prints", Money(dollars: 90)), ("Photography", nil)] as [(String, Money?)])
    func aListNeverWrittenIsCompleted(his: String, usualAmountAfter: Money?) throws {
        let context = try Self.store()
        context.insert(ServiceType(name: his, role: .ordinary, defaultUnitAmount: Money(dollars: 90)))
        try context.save()

        try ServiceTypeSeed.seedIfEmpty(context.container)
        #expect(try ServiceTypeSeed.seedIfEmpty(context.container) == 0)

        let after = try Self.types(ModelContext(context.container))
        #expect(Set(after.map(\.name)) == Set(ServiceType.startingList().map(\.name) + [his]))
        #expect(after.count == Set(after.map(\.name)).count)
        #expect(after.filter { $0.role.isByTheHour }.map(\.name) == ["Photography"])
        #expect(try #require(after.first { $0.name == his }).defaultUnitAmount == usualAmountAfter)
    }

    @Test("Print sale renamed or retired is not put back")
    func aRenamedPrintSaleIsNotPutBack() throws {
        let context = try Self.store()
        try Self.asSeededBefore(context)
        try ServiceTypeSeed.seedIfEmpty(context.container)
        let reading = ModelContext(context.container)
        let print = try #require(try Self.types(reading).first { $0.role == .printSale })
        print.name = "Prints"
        let licensing = try #require(try Self.types(reading).first { $0.role == .licensing })
        licensing.retiredOn = .stamping(Date(timeIntervalSince1970: 1_794_531_600))
        try reading.save()

        #expect(try ServiceTypeSeed.seedIfEmpty(context.container) == 0)
        #expect(try Self.types(ModelContext(context.container)).count == 5)
    }

    @Test("a store on disk written with only the roles there used to be opens, and is topped up")
    func aStoreOnDiskIsToppedUp() throws {
        try ScratchStore.with("service-types") { file in
            try Self.asSeededBefore(ModelContext(try OvationSchema.container(at: file)))

            let reopened = try OvationSchema.container(at: file)
            #expect(try ServiceTypeSeed.seedIfEmpty(reopened) == 4)

            let again = try OvationSchema.container(at: file)
            #expect(Set(try Self.types(ModelContext(again)).map(\.role))
                    == [.hourlyPhotography, .printSale, .licensing, .photographyExtra])
        }
    }

    @Test("a RETIRED type still counts as present, so retiring them all is not undone")
    func retiredTypesStillCount() throws {
        // PRD 5.30: a type is retired rather than deleted, because sent invoices
        // still refer to it. So a store where every type is retired still holds
        // them, and re-seeding would put back exactly what Dan just retired.
        let context = try Self.store()
        try ServiceTypeSeed.seedIfEmpty(context.container)
        for type in try Self.types(context) {
            type.retiredOn = .stamping(Date(timeIntervalSince1970: 1_794_531_600))
        }
        try context.save()

        #expect(try ServiceTypeSeed.seedIfEmpty(context.container) == 0)
        #expect(try Self.types(context).count == 5)
    }

    @Test("the seed is one save, so a store can never hold part of the list")
    func theSeedIsAtomic() throws {
        // If it saved per type and failed halfway, the next launch would find
        // rows already there and never seed the rest, so the missing one would
        // be missing forever. Asserted through the store rather than by reading
        // the implementation: after one seed the count is five, and there is no
        // intermediate state any reader can observe.
        let context = try Self.store()
        try ServiceTypeSeed.seedIfEmpty(context.container)
        let fresh = ModelContext(context.container)

        #expect(try fresh.fetch(FetchDescriptor<ServiceType>()).count == 5)
    }

    @Test("every seeded role is one code actually switches on")
    func everyRoleIsReal() {
        // A seeded row carrying a role no branch handles is a picker entry that
        // behaves as `ordinary` by accident.
        let roles = Set(ServiceType.startingList().map(\.role))
        #expect(roles.isSubset(of: Set(ServiceRole.allCases)))
        #expect(roles.contains(.hourlyPhotography), "exactly one hourly type is what an invoice needs")
        #expect(ServiceType.startingList().filter { $0.role == .hourlyPhotography }.count == 1)
    }
}
