// Every context the app reads the store through is made here.
//
// Callers can rely on three things. The context is new, so the read sees what the
// store holds now, every other context's saved writes included. Its autosave is
// off, so a read can never write anything by itself. And it lives at least until
// the read handed it returns, awaits included, so a model fetched through it is
// never left holding a context that has gone.
//
// A model the read hands back keeps its own context alive after that, which
// `ReadingContextTests` measures, so a read may return what it fetched. A write is
// never made here: it goes through `saveUndoingOnFailure`, which makes its own.
import SwiftData

extension ModelContainer {

    /// Reads through a context made for this read alone.
    func reading<Answer>(_ read: (ModelContext) throws -> Answer) rethrows -> Answer {
        let context = makeReadingContext()
        defer { withExtendedLifetime(context) {} }
        return try read(context)
    }

    /// The same, for a read that awaits while it uses what it fetched. It runs on
    /// the caller's own actor, so the context never leaves it.
    func readingAcrossAwaits<Answer>(
        isolation: isolated (any Actor)? = #isolation,
        _ read: (ModelContext) async throws -> Answer
    ) async rethrows -> Answer {
        let context = makeReadingContext()
        defer { withExtendedLifetime(context) {} }
        return try await read(context)
    }

    private func makeReadingContext() -> ModelContext {
        let context = ModelContext(self)
        context.autosaveEnabled = false
        return context
    }
}
