import Foundation
import SwiftData
import Testing

/// ovation#1123. A write that fails, by throwing in its work or by its save being
/// refused, must not leave the store on disk held once its container is gone.
///
/// THE HOLD IS READ BY `ScratchStore`, which records an issue when anything still
/// holds a file in the case's folder after the body returns. Each case's container
/// lives only inside the body, so whatever is still open afterwards was kept by
/// the failed write.
///
/// EVERY ROUTINE, FAILURE AND KIND OF WRITE IS A CASE OF ITS OWN. The deletes are
/// the two that stopped the process when a failed save was undone by `rollback()`:
/// an invoice carrying a correction, and a correction on its own. A refused save
/// first processes the write's changes, as the store's own save does before it
/// fails, so its cascades and nullified inverses are pending when it is let go.
/// The `none` failure is the control: the same write saved, which must release the
/// store too, so a hold read in a failing case belongs to the failure. A delete
/// that saves is not a control here, because it holds the store in about one run
/// in five on its own, which is not what this suite measures.
///
/// A FAILED WRITE MUST ALSO LEAVE THE STORE AS IT WAS, after a later save on the
/// same store, since letting go of it must not leave anything for that save.
@MainActor
struct FailedWriteReleasesStoreTests {

    enum Routine: String, CaseIterable, Sendable {
        case plain
        case acrossAwaits = "across awaits"
    }

    enum Failure: String, CaseIterable, Sendable {
        case none = "nothing fails"
        case workThrows = "the work throws"
        case saveFails = "the save fails"
    }

    enum Change: String, CaseIterable, Sendable {
        case insert = "inserts an invoice with its client, shoots and lines"
        case edit = "edits an invoice"
        case deleteInvoice = "deletes an invoice, which cascades to its shoots, lines and correction"
        case deleteCorrection = "deletes a correction, which cascades to its own shoots and lines"
        case deleteAndInsert = "deletes a correction and inserts an invoice"

        var deletes: Bool { self != .insert && self != .edit }
    }

    struct Case: CustomTestStringConvertible, Sendable {
        let routine: Routine
        let failure: Failure
        let change: Change
        var testDescription: String { "\(routine.rawValue), \(failure.rawValue), \(change.rawValue)" }

        static let all: [Case] = Routine.allCases.flatMap { routine in
            Failure.allCases.flatMap { failure in
                Change.allCases.filter { failure != .none || !$0.deletes }
                    .map { Case(routine: routine, failure: failure, change: $0) }
            }
        }
    }

    struct Refused: Error {}

    @Test("a write that fails in any way leaves the store free to close", arguments: Case.all)
    func afailedWriteLetsTheStoreGo(_ asked: Case) async throws {
        try await ScratchStore.with("failed-write-release") { url in
            try await Self.attempt(asked, at: url)
        }
    }

    /// Opens the store, gives it an invoice, makes the write asked for and drops
    /// the container, all inside one call so nothing of it outlives the call.
    private static func attempt(_ asked: Case, at url: URL) async throws {
        let container = try OvationSchema.container(at: url)
        let id = try container.saveUndoingOnFailure { context -> () -> PersistentIdentifier in
            let invoice = try InvoiceFixtures.invoice("Ordinary", in: context)
            invoice.recordSendState(.sent(route: .ovationSentIt, at: sentAt))
            return { invoice.persistentModelID }
        }
        _ = try await InvoiceCorrector(modelContainer: container).open(id, on: .stamping(sentAt))

        let save: ((ModelContext) throws -> Void)? = asked.failure == .saveFails ? { context in
            context.processPendingChanges()
            throw Refused()
        } : nil
        let work: (ModelContext) throws -> () -> Void = { context in
            try change(asked.change, invoice: id, in: context)
            if asked.failure == .workThrows { throw Refused() }
            return {}
        }

        do {
            switch asked.routine {
            case .plain:
                try container.saveUndoingOnFailure(using: save, work)
            case .acrossAwaits:
                try await container.saveUndoingOnFailureAcrossAwaits(using: save) { context in
                    await Task.yield()
                    return try work(context)
                }
            }
            #expect(asked.failure == .none, "the write was meant to fail")
        } catch is Refused {
            #expect(asked.failure != .none, "the write was meant to go through")
        }

        try FailingSaves.saveSomethingElse(in: container)

        let reader = ModelContext(container)
        let invoices = try reader.fetchCount(FetchDescriptor<Invoice>())
        let corrections = try reader.fetchCount(FetchDescriptor<InvoiceCorrection>())
        let saved = asked.failure == .none
        #expect(invoices == (saved && asked.change == .insert ? 2 : 1),
                "the store holds \(invoices) invoices after the write")
        #expect(corrections == 1, "the store holds \(corrections) corrections after the write")
        let numbers = try reader.fetch(FetchDescriptor<Invoice>()).compactMap(\.number)
        #expect(numbers.contains(4_242) == (asked.failure == .none && asked.change == .edit),
                "the edit is stored exactly when its write went through")
    }

    private static let sentAt = Date(timeIntervalSince1970: 1_780_000_000)

    private static func change(_ change: Change, invoice id: PersistentIdentifier, in context: ModelContext) throws {
        switch change {
        case .insert:
            _ = try InvoiceFixtures.invoice("Ordinary", in: context)
        case .edit, .deleteInvoice, .deleteCorrection, .deleteAndInsert:
            let invoice = try #require(try context.fetch(FetchDescriptor<Invoice>())
                .first { $0.persistentModelID == id })
            let correction = try #require(invoice.correction, "the invoice carries no correction")
            #expect(!invoice.shoots.isEmpty && !invoice.lineItems.isEmpty && !correction.lines.isEmpty,
                    "the invoice has nothing for a delete to cascade to")
            switch change {
            case .edit: invoice.number = 4_242
            case .deleteInvoice: context.delete(invoice)
            case .deleteCorrection: context.delete(correction)
            case .insert, .deleteAndInsert:
                context.delete(correction)
                _ = try InvoiceFixtures.invoice("Ordinary", in: context)
            }
        }
    }
}
