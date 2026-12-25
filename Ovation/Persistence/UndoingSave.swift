// The one way anything in the app saves the store (ovation#962, ovation#1013).
//
// Every write is made in a context of its own and saved there, and its context is
// let go of after every write, saved or failed, so no context kept alive by rows
// it touched holds the store file open (`FailedWriteReleasesStoreTests`). A write
// that throws, or whose save fails, is let go of before it is dropped, so nothing
// of it, a delete included, is stored by any later save.
//
// Letting go of a failed write is `rollback()` only for a write that deleted
// nothing. After a delete that cascades, `rollback()` stops the process (measured
// in `InvoiceCorrectorTests`), and even with the rows read first it leaves the
// context alive. So a failed write that deleted anything has the rows it touched
// cut loose from its context instead.
//
// A saved write lets go of the rows it deleted the same way. A row deleted and
// saved, an invoice with what cascades from it, can stay alive after the save
// holding its context, and the context the store, though the context no longer
// lists it as anything (ovation#1144). The rows it saved stay attached, since a
// caller may keep one it inserted.
//
// The screens still see every write: `StoreWriteNotices` listens for any
// context's save on the store, and these contexts belong to the same container.
//
// `scripts/check-forbidden-constructs.sh` refuses a save written anywhere else.
import Foundation
import SwiftData

extension ModelContainer {
    /// Makes one write in a context of its own and saves it, then answers with
    /// what `work` hands back, read after the save because a row inserted by the
    /// write has only a temporary identifier until then.
    ///
    /// A WRITE THAT THROWS OR FAILS TO SAVE LEAVES NOTHING BEHIND, deletes
    /// included: its context is let go of and dropped, so no later save can store
    /// any of it and the store is not held open by it. A write that saved is let go
    /// of too: a row it deleted is attached to nothing once `work`'s answer has been
    /// read, so neither `work` nor its answer may hand one back.
    /// Every row `work` touches must be fetched through the context it is handed,
    /// since a row read through another context cannot be saved through this one.
    /// A refusal that decides the write is asked in `work` too: one asked before
    /// it can have been overtaken by another write while the caller awaited.
    /// A write that changed nothing saves nothing.
    ///
    /// `save`, where given, stands in for the store's own save, for a caller whose
    /// suite needs a save to fail.
    func saveUndoingOnFailure<Answer>(
        using save: ((ModelContext) throws -> Void)? = nil,
        _ work: (ModelContext) throws -> () -> Answer
    ) throws -> Answer {
        let context = ModelContext(self)
        context.autosaveEnabled = false
        do {
            let answer = try work(context)
            let deleted = try commit(context, using: save)
            return letGo(deleted, answering: answer)
        } catch {
            release(context)
            throw error
        }
    }

    /// The same, for a write whose work awaits between reading and writing. The
    /// work runs on the caller's own actor, so the context never leaves it, and a
    /// caller holding the money gate keeps every other money write out across
    /// those awaits.
    func saveUndoingOnFailureAcrossAwaits<Answer>(
        isolation: isolated (any Actor)? = #isolation,
        using save: ((ModelContext) throws -> Void)? = nil,
        _ work: (ModelContext) async throws -> () -> Answer
    ) async throws -> Answer {
        let context = ModelContext(self)
        context.autosaveEnabled = false
        do {
            let answer = try await work(context)
            let deleted = try commit(context, using: save)
            return letGo(deleted, answering: answer)
        } catch {
            release(context)
            throw error
        }
    }

    /// Lets go of a write that failed. A context dropped with a failed write's
    /// rows still in it stays alive with them and keeps the store file open
    /// (ovation#1123).
    ///
    /// `rollback()` undoes a write that inserted or changed rows, and the rows it
    /// inserted are then cut loose too: one put on a stored row, as a send's kept
    /// charges are on their invoice, can outlive the rollback holding the store. After a
    /// delete that cascades it stops the process when the rows reached were never
    /// read, and leaves the context alive when they were. So a write that deleted
    /// anything has every row it touched given a backing of its own, which cuts
    /// the row loose from the context and lets the context go. No caller may keep a
    /// row from a write that failed, since afterwards it is attached to nothing.
    private func release(_ context: ModelContext) {
        let deleted = context.deletedModelsArray
        guard !deleted.isEmpty else {
            let inserted = context.insertedModelsArray
            context.rollback()
            for model in inserted { detach(model) }
            return
        }
        for model in deleted + context.insertedModelsArray + context.changedModelsArray {
            detach(model)
        }
    }

    /// Lets go of a write that saved, once its answer is read: every row it
    /// deleted, cascades included, is cut loose from the context as a failed
    /// delete's rows are.
    private func letGo<Answer>(_ deleted: [any PersistentModel], answering answer: () -> Answer) -> Answer {
        let answered = answer()
        for model in deleted {
            detach(model)
        }
        return answered
    }

    private func detach<Model: PersistentModel>(_ model: Model) {
        model.persistentBackingData = Model.createBackingData()
    }

    /// A write that changed nothing is not saved, so a writer that runs after every
    /// save, as the held money pass does, is not set off again by its own.
    ///
    /// Answers with the rows the save deleted. The changes are processed first, as
    /// the save itself would, so the rows a delete cascades to are among them: once
    /// saved, the context no longer lists any of them.
    private func commit(_ context: ModelContext,
                        using save: ((ModelContext) throws -> Void)?) throws -> [any PersistentModel] {
        guard context.hasChanges else { return [] }
        context.processPendingChanges()
        let deleted = context.deletedModelsArray
        if let save {
            try save(context)
        } else if let standIn = SaveStandIns.standIn(for: self) {
            try standIn(context)
        } else {
            try context.save()
        }
        return deleted
    }
}

/// A save a suite puts in place of the store's own, for one container, so that a
/// save failing can be produced in any writer on purpose rather than waited for.
/// Nothing in the app sets one.
///
/// WEAKLY HELD, as `MoneyWriteGates` holds its gates: a suite makes a container
/// per test, and a strong table would keep each one alive for the run.
enum SaveStandIns {
    typealias Save = @Sendable (ModelContext) throws -> Void

    private final class Box: @unchecked Sendable {
        let save: Save
        init(_ save: @escaping Save) { self.save = save }
    }

    /// The table and the lock around it are one value, so the table cannot be
    /// reached without the lock.
    private final class Registry: @unchecked Sendable {
        private let mutex = NSLock()
        private let saves = NSMapTable<ModelContainer, Box>.weakToStrongObjects()

        func set(_ save: Save?, for container: ModelContainer) {
            mutex.lock()
            defer { mutex.unlock() }
            if let save {
                saves.setObject(Box(save), forKey: container)
            } else {
                saves.removeObject(forKey: container)
            }
        }

        func save(for container: ModelContainer) -> Save? {
            mutex.lock()
            defer { mutex.unlock() }
            return saves.object(forKey: container)?.save
        }
    }

    private static let registry = Registry()

    /// Puts `save` in place of the store's own for every write to `container`, or
    /// takes it away again when given nil.
    static func set(_ save: Save?, for container: ModelContainer) {
        registry.set(save, for: container)
    }

    static func standIn(for container: ModelContainer) -> Save? {
        registry.save(for: container)
    }
}
