import Foundation
import SwiftData
import Testing

/// ovation#1074. Version 14 keeps, on a shoot drafted from a booking, the start and
/// end the booking was made for, apart from the times Dan bills. A real version 13
/// store, written through version 13's own frozen classes, opens under version 14
/// with every row it held and no booked times on any shoot: none was kept before
/// this version.
///
/// KEPT OUT OF `SchemaMigrationTests` for the reason `SchemaMigrationV11Tests` gives.
struct SchemaMigrationV14Tests {

    @Test("a real version 13 store opens under version 14 with its drafted shoot, and no booked times")
    func therealStoreMigratesFromVersionThirteen() async throws {
        let shootDay = try #require(BusinessCalendar.day(forKey: "2026-09-06"))
        let from = try #require(ClockTime("19:00"))
        try await ScratchStore.with("real-13") { url in
            try await EarlierVersionStore.write(OvationSchemaV13.self, at: url) { context in
                let client = OvationSchemaV13.Client()
                client.name = "Calder Street Theatre"
                let draft = OvationSchemaV13.Invoice()
                draft.client = client
                draft.hourlyRate = Money(dollars: 250)
                let shoot = OvationSchemaV13.Shoot()
                shoot.name = "Side by Side concert"
                shoot.when = .dayOnly(shootDay)
                shoot.bookingKey = "6F0C1D2E-0000-4000-8000-000000000001"
                shoot.shotFrom = from
                shoot.invoice = draft
                for model in [client, draft, shoot] as [any PersistentModel] {
                    context.insert(model)
                }
            }
            #expect(StoreCheckpoint.run(storeURL: url) == .checkpointed)

            let context = ModelContext(try OvationSchema.container(at: url))
            let shoot = try #require(try context.fetch(FetchDescriptor<Shoot>()).first,
                                     "the drafted shoot was lost on the way")
            #expect(shoot.name == "Side by Side concert")
            #expect(shoot.day?.dayKey == "2026-09-06")
            #expect(shoot.bookingKey == "6F0C1D2E-0000-4000-8000-000000000001")
            #expect(shoot.shotFrom == from, "the start Dan typed was lost or changed on the way")
            #expect(shoot.shotUntil == nil)
            #expect(shoot.bookedStartsAt == nil, "a shoot drafted before version 14 reads as carrying booked times")
            #expect(shoot.bookedEndsAt == nil)
            #expect(shoot.invoice?.hourlyRate == Money(dollars: 250))
        }
    }

    @Test("the booked start and end are read back off the disk, apart from the times Dan typed")
    func thebookedTimesSurviveASaveBesideTheShotTimes() async throws {
        let starts = Date(timeIntervalSince1970: 1_788_735_600)
        let ends = Date(timeIntervalSince1970: 1_788_742_800)
        let from = try #require(ClockTime("18:30"))
        try await ScratchStore.with("fourteen") { url in
            do {
                let context = ModelContext(try OvationSchema.container(at: url))
                let shoot = Shoot(name: "Side by Side concert",
                                  when: .dayOnly(BusinessDate.stamping(starts)), venue: nil)
                shoot.bookedStartsAt = starts
                shoot.bookedEndsAt = ends
                shoot.shotFrom = from
                context.insert(shoot)
                try context.save()
            }
            let context = ModelContext(try OvationSchema.container(at: url))
            let shoot = try #require(try context.fetch(FetchDescriptor<Shoot>()).first)
            #expect(shoot.bookedStartsAt == starts)
            #expect(shoot.bookedEndsAt == ends)
            #expect(shoot.shotFrom == from, "the booked start was read over the start Dan typed")
            #expect(shoot.shotUntil == nil, "the booked end was read as the end Dan bills")
        }
    }
}
