import Foundation
import SwiftData
import Testing

/// What `ModelContainer.reading` promises its callers, and the platform fact its
/// header rests on.
struct ReadingContextTests {

    private final class Watched: @unchecked Sendable { weak var context: ModelContext? }

    private static func store() throws -> ModelContainer {
        let container = try OvationSchema.container(inMemory: true)
        try container.saveUndoingOnFailure { context in
            let client = Client(name: "Cedar Hill Youth Orchestra", taxStatus: .notExempt)
            context.insert(client)
            context.insert(Invoice(client: client, kind: .photography,
                                   invoiceDate: try #require(BusinessCalendar.day(forKey: "2026-11-12")),
                                   hourlyRate: Money(dollars: 250), taxRate: .newYorkCity, createdOn: nil))
            return {}
        }
        return container
    }

    @Test("a read's context cannot save by itself, awaiting or not")
    func areadNeverSavesByItself() async throws {
        let container = try Self.store()
        #expect(container.reading { $0.autosaveEnabled } == false)
        let awaited = await container.readingAcrossAwaits { context in
            await Task.yield()
            return context.autosaveEnabled
        }
        #expect(awaited == false)
    }

    @Test("each read sees what was saved since the last one")
    func eachReadSeesTheStoreAsItIsNow() throws {
        let container = try Self.store()
        let before = try container.reading { try $0.fetch(FetchDescriptor<Client>()).map(\.name) }
        try container.saveUndoingOnFailure { context in
            try #require(try context.fetch(FetchDescriptor<Client>()).first).name = "Cedar Hill Choir"
            return {}
        }

        let after = try container.reading { try $0.fetch(FetchDescriptor<Client>()).map(\.name) }

        #expect(before == ["Cedar Hill Youth Orchestra"])
        #expect(after == ["Cedar Hill Choir"])
    }

    @Test("a model read across awaits still reads its values and its relations after them")
    func amodelOutlastsTheAwaitsInItsRead() async throws {
        let container = try Self.store()

        let named = try await container.readingAcrossAwaits { context -> String? in
            let invoice = try #require(try context.fetch(FetchDescriptor<Invoice>()).first)
            await Task.yield()
            try await Task.sleep(for: .milliseconds(1))
            #expect(invoice.hourlyRate == Money(dollars: 250))
            return invoice.client?.name
        }

        #expect(named == "Cedar Hill Youth Orchestra")
    }

    /// THE PLATFORM FACT THE HEADER RESTS ON. A context made in a function and
    /// last used there is still alive while a model it fetched is held, and goes
    /// when that model does. The context that fetched nothing is the control: it
    /// shows the weak reference does see a context go.
    @Test("a fetched model keeps its context alive, and a context that fetched nothing is let go")
    func amodelKeepsItsContextAlive() throws {
        let container = try Self.store()
        let watched = Watched()
        func readOnce() throws -> Invoice? {
            let context = ModelContext(container)
            watched.context = context
            return try context.fetch(FetchDescriptor<Invoice>()).first
        }

        var held = try readOnce()
        #expect(watched.context != nil, "the model's context went while the model was held")
        #expect(held?.client?.name == "Cedar Hill Youth Orchestra")
        held = nil
        #expect(watched.context == nil, "the context outlived the model it fetched")

        let control = Watched()
        do {
            let context = ModelContext(container)
            control.context = context
            _ = try context.fetchCount(FetchDescriptor<Invoice>())
        }
        #expect(control.context == nil, "a context nothing holds was not let go, so this measures nothing")
    }

    /// The same fact for a model INSERTED and saved through the undoing save and
    /// handed out after it, as the review sheet's sample world hands its client and
    /// invoice to the sheet.
    @Test("a model inserted and saved through the undoing save keeps that write's context alive")
    func aninsertedModelKeepsItsContextAlive() throws {
        let container = try OvationSchema.container(inMemory: true)
        let watched = Watched()

        var held: Invoice? = try container.saveUndoingOnFailure { context -> () -> Invoice in
            watched.context = context
            let client = Client(name: "Cedar Hill Youth Orchestra", taxStatus: .notExempt)
            context.insert(client)
            let invoice = Invoice(client: client, kind: .photography,
                                  invoiceDate: try #require(BusinessCalendar.day(forKey: "2026-11-12")),
                                  hourlyRate: Money(dollars: 250), taxRate: .newYorkCity, createdOn: nil)
            context.insert(invoice)
            return { invoice }
        }

        #expect(watched.context != nil, "the write's context went while the model it saved was held")
        #expect(held?.modelContext != nil)
        #expect(held?.client?.name == "Cedar Hill Youth Orchestra")
        #expect(held?.hourlyRate == Money(dollars: 250))
        held = nil
        #expect(watched.context == nil, "the write's context outlived the model it saved")
    }
}
