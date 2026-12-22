// ovation#1054, PRD 38f. The launch's one call into the pass that fills each
// client's past addresses, once, from the addresses its sends went to.
//
// AWAITED BEFORE ANY SCREEN HAS THE STORE, beside the other launch passes, so the
// client's page first draws with what the pass found.
//
// A SAVE THAT FAILS IS SAID IN THE PROBLEMS LIST, and nothing was written, so every
// client waits for the next launch, which asks again; the first launch whose pass
// reads or finds nothing to read resolves it. Sending settings that cannot say which
// addresses are Dan's are said by `YourAddressesReading`, which the Clients screen
// reads through too, so one broken file is one problem.
import Foundation
import SwiftData

extension ProblemKind {
    /// The launch could not save clients' past addresses found from their sends.
    static let pastAddressesNotSaved = ProblemKind("clients.past-addresses-not-saved")
}

@MainActor
enum PastAddressesFromSends {

    /// One pass with its work supplied, which is how the suite makes one fail.
    /// Answers whether the pass waited on the sending settings.
    @discardableResult
    static func find(reading: () async throws -> PastAddressesFromSendsOutcome,
                     problems: ProblemsStore, now: Date) async -> Bool {
        do {
            switch try await reading() {
            case .nothingToRead, .read:
                let id = Problem.identity(kind: .pastAddressesNotSaved, subject: nil)
                if problems.open.contains(where: { $0.id == id }) {
                    _ = problems.resolve(id, because: "a later launch filled clients' past addresses from their sends",
                                         now: now)
                }
                return false
            case .waitingForSettings:
                return true
            }
        } catch {
            // Read and unchanged, it stays read: each launch finds the same condition,
            // and the sentence says what is true now.
            _ = problems.raise(kind: .pastAddressesNotSaved, subject: nil,
                               sentence: "Ovation could not save the addresses clients used before, found from "
                                   + "invoices already sent: \(error.localizedDescription). "
                                   + "It will try again next launch.",
                               now: now, ifOpenAndRead: .updateQuietly)
            return false
        }
    }

    /// Over the store that has just opened, with the addresses the sending settings
    /// file says are Dan's, read through the reading the Clients screen is handed.
    /// A build with no sending settings file has nothing to tell Dan's addresses
    /// from a client's, so it runs no pass and has no reading.
    static func find(over container: ModelContainer, settingsFile: URL?,
                     problems: ProblemsStore, now: @escaping () -> Date) async -> YourAddressesReading? {
        guard let settingsFile else { return nil }
        let reading = YourAddressesReading(file: settingsFile, problems: problems, now: now)
        await reading.read(forLaunchPass: { settings in
            await find(reading: {
                try await ClientStandingWriter(modelContainer: container)
                    .findPastAddressesFromSends(notTheClients: { settings.map(\.all) })
            }, problems: problems, now: now())
        })
        return reading
    }
}
