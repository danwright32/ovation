// ovation#1054, PRD 38f. The launch's one call into the pass that fills each
// client's past addresses, once, from the addresses its sends went to.
//
// AWAITED BEFORE ANY SCREEN HAS THE STORE, beside the other launch passes, so the
// client's page first draws with what the pass found.
//
// A PASS THAT CANNOT RUN IS SAID IN THE PROBLEMS LIST, whether the sending settings
// that say which addresses are Dan's could not be read or the save failed. Either
// way nothing was written and every client waits for the next launch, which asks
// again; the first launch whose pass reads or finds nothing to read resolves it.
import Foundation
import SwiftData

extension ProblemKind {
    /// The launch could not fill clients' past addresses from their sends.
    static let pastAddressesNotFoundFromSends = ProblemKind("clients.past-addresses-not-found-from-sends")
}

@MainActor
enum PastAddressesFromSends {

    /// One pass with its work supplied, which is how the suite makes one fail.
    static func find(reading: () async throws -> PastAddressesFromSendsOutcome,
                     problems: ProblemsStore, now: Date) async {
        let sentence: String
        do {
            switch try await reading() {
            case .nothingToRead, .read:
                let id = Problem.identity(kind: .pastAddressesNotFoundFromSends, subject: nil)
                if problems.open.contains(where: { $0.id == id }) {
                    _ = problems.resolve(id, because: "a later launch filled clients' past addresses from their sends",
                                         now: now)
                }
                return
            case .waitingForSettings(let refusal):
                sentence = "Ovation has not yet filled in the addresses clients used before from invoices "
                    + "already sent, because the sending settings, which say which addresses are yours, "
                    + "\(reason(refusal)). "
                    + "It will try again next launch."
            }
        } catch {
            sentence = "Ovation could not save the addresses clients used before, found from invoices "
                + "already sent: \(error.localizedDescription). It will try again next launch."
        }
        // Read and unchanged, it stays read: each launch finds the same condition,
        // and the sentence says what is true now.
        _ = problems.raise(kind: .pastAddressesNotFoundFromSends, subject: nil, sentence: sentence,
                           now: now, ifOpenAndRead: .updateQuietly)
    }

    /// Over the store that has just opened, with the addresses the sending settings
    /// file says are Dan's.
    static func find(over container: ModelContainer,
                     notTheClients: @escaping @Sendable () -> Result<Set<String>, SendingSettingsRefusal>,
                     problems: ProblemsStore, now: Date) async {
        await find(reading: {
            try await ClientStandingWriter(modelContainer: container)
                .findPastAddressesFromSends(notTheClients: notTheClients)
        }, problems: problems, now: now)
    }

    /// What about the sending settings stops the pass, naming fields and never
    /// their values.
    private static func reason(_ refusal: SendingSettingsRefusal) -> String {
        switch refusal {
        case .noFile(let path): return "are not at \(path)"
        case .unreadable(let detail): return "could not be read (\(detail))"
        case .missing(let field): return "have no \(field)"
        case .notAnAddress(let field): return "have a \(field) that is not an email address"
        case .unknownDestination: return "name a destination that is neither test nor clients"
        }
    }
}
