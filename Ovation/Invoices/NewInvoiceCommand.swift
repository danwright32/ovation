// ovation#914, PRD 2. File > New invoice: a draft made from scratch, opened on the
// invoice screen.
//
// WHY A MENU NEEDS AN OBJECT. The menu is declared on the app, outside every view,
// and the invoice on screen is the shell's state, so the two cannot see each
// other. The menu presses here, this makes the draft through `FromScratchDrafter`,
// and the shell, which watches `asked`, opens it. It is `InvoiceEditCommand`'s
// arrangement with the direction reversed.
//
// THE DRAFT EXISTS BEFORE THE SCREEN OPENS IT, because the invoice screen reads an
// invoice out of the store and has nothing to draw until one is there. A draft
// nobody gives a client is removed when it is left, and at the next launch where a
// quit left it.
//
// IT IS NEVER HIDDEN, only disabled with the reason said out loud, which is this
// menu's rule for every entry.
import Foundation
import Observation
import SwiftData

extension ProblemKind {
    /// New invoice was pressed and no draft could be made.
    static let newInvoiceNotMade = ProblemKind("invoices.new-invoice-not-made")
}

@MainActor
@Observable
final class NewInvoiceCommand {

    /// The words on the control, in one place.
    nonisolated static let title = "New invoice"

    /// The draft the last press made, which the shell opens. Every press makes a
    /// new invoice, so every press changes this.
    private(set) var asked: PersistentIdentifier?

    /// Why the screen cannot take a new invoice at this moment, or nil. Published
    /// by the shell, which is the only thing that knows a sheet or a panel is open
    /// over it.
    var whyTheScreenIsBusy: String?

    /// Why a press would do nothing, or nil when it would run.
    func whyItCannotRun(container: ModelContainer?) -> String? {
        if container == nil { return NoStoreOpen.sentence }
        return whyTheScreenIsBusy
    }

    /// One press. Makes a blank draft from scratch and asks the shell to open it,
    /// or says why not in the problems list. Answers the work it started, so a test
    /// can wait for it.
    @discardableResult
    func press(now: Date, container: ModelContainer?, problems: ProblemsStore) -> Task<Void, Never>? {
        guard let container, whyItCannotRun(container: container) == nil else {
            let why = whyItCannotRun(container: container)
                ?? "Ovation could not start a new invoice and cannot say why, which is a "
                 + "fault in Ovation."
            _ = problems.raise(kind: .newInvoiceNotMade, subject: nil, sentence: why, now: now,
                               ifOpenAndRead: .showAgain)
            return nil
        }
        return Task { @MainActor in
            do {
                // NO CLIENT, KIND OR DATE YET: each is chosen on the screen the
                // draft opens on, and the send refuses by name until it is.
                asked = try await FromScratchDrafter(modelContainer: container)
                    .draft(for: nil, kind: nil, workDay: nil,
                           at: Pricing.standardHourlyRate, on: .stamping(now))
            } catch {
                _ = problems.raise(kind: .newInvoiceNotMade, subject: nil,
                                   sentence: "A new invoice could not be made: \(error)",
                                   now: now, ifOpenAndRead: .showAgain)
            }
        }
    }
}
