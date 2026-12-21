// ovation#568, PRD 51j, 38c and 38d. The facts about a client that its page on
// the Clients screen records, apart from the tax status (`ClientTaxStatusWriter`).
//
// A SCREEN NEVER WRITES, AN ACTOR DOES (PRD 51l, ovation#440), the shape every
// other writer takes: a screen holding a model object from before an actor wrote
// to it puts its stale snapshot back on its next save, so the screen holds values
// and hands each change here.
//
// THE STANDING PAYMENT TERMS (PRD 51j, Dan 2026-09-10, round D of ovation#98). A
// client's standing terms are set on the Clients screen and never on an invoice
// (PRD 51h). They are one of the four terms the invoice's due date control offers,
// and this refuses anything else rather than trusting the screen to offer only
// those, because a screen gating a write is not the write being guarded (L196).
// `BookingDrafter` reads them when it dates a draft, which is what gives the
// stored field a reader (L46).
//
// A SHARED ADDRESS SAID TO BE CORRECT (PRD 38c, Dan 2026-09-07: "it should give me
// a warning but I should be allowed to dismiss it as correct"). Recorded against
// the ADDRESS it was given for, by `Client.acknowledgeSharedAddress(on:)`, so a
// changed address asks again.
//
// AN ADDRESS USED BEFORE, REMOVED (PRD 38d, ovation#1055). Only Dan removes one, on
// the second Remove of the client's page; the write refuses an address the client
// no longer lists as used before, so a stale page or a second press changes
// nothing and says so.
//
// ADDRESSES FOUND FROM SENDS (PRD 38f, ovation#1054). Once, at the first launch of
// version 17 whose pass reads the sending settings and saves, each client from
// before it learns the addresses its sends went to, each marked found from a send,
// so a wrong one can be removed like any other. A launch that cannot read the
// settings, or whose save fails, writes nothing and leaves every client to the next.
import Foundation
import SwiftData

@ModelActor
actor ClientStandingWriter {

    /// Records this client's standing payment terms.
    func setPaymentTerm(_ term: PaymentTerm, on clientID: PersistentIdentifier) throws {
        guard PaymentTerms.all.contains(term) else { throw ClientStandingRefusal.notATerm }
        try modelContainer.saveUndoingOnFailure { context in
            let client = try Self.find(clientID, in: context)
            client.paymentTermDays = term.days
            return {}
        }
    }

    /// Records that this client's address being shared with another is correct.
    func acknowledgeSharedAddress(on clientID: PersistentIdentifier, day: BusinessDate) throws {
        try modelContainer.saveUndoingOnFailure { context in
            let client = try Self.find(clientID, in: context)
            client.acknowledgeSharedAddress(on: day)
            return {}
        }
    }

    /// Takes an address this client used before off its list, so a send that went
    /// only there counts as a test send.
    func removePastAddress(_ address: String, from clientID: PersistentIdentifier) throws {
        try modelContainer.saveUndoingOnFailure { context in
            let client = try Self.find(clientID, in: context)
            guard client.forgetPastAddress(address) else {
                throw ClientStandingRefusal.notAnAddressUsedBefore
            }
            return {}
        }
    }

    /// Reads, once, the sends of every client still to be read for past addresses
    /// (ovation#1054), learning where they went less the addresses `notTheClients`
    /// names as Dan's.
    ///
    /// ONE SAVE FOR EVERY CLIENT, the addresses and the record that each was read
    /// together, so a run stopped part way leaves every client still to be read
    /// and the next launch reads them as if for the first time. A client once read
    /// is never read again, and the read skips every address Dan removed while it
    /// waited, so an address Dan removes is never put back.
    ///
    /// THE SETTINGS ARE ASKED FOR ONLY WHERE A SEND WENT SOMEWHERE THE CLIENT DOES
    /// NOT HOLD. Where they cannot be read nothing is written, since without them
    /// Dan's own address and his test addresses cannot be told from a client's.
    func findPastAddressesFromSends(
        notTheClients: @Sendable () -> Result<Set<String>, SendingSettingsRefusal>
    ) throws -> PastAddressesFromSendsOutcome {
        try modelContainer.saveUndoingOnFailure { context in
            let waiting = try context.fetch(FetchDescriptor<Client>())
                .filter(\.sendsStillToReadForPastAddresses)
            guard !waiting.isEmpty else { return { .nothingToRead } }
            var mine: Set<String> = []
            if waiting.contains(where: { !$0.addressesItsSendsWentToElsewhere(skipping: []).isEmpty }) {
                switch notTheClients() {
                case .success(let addresses): mine = addresses
                case .failure(let refusal): return { .waitingForSettings(refusal) }
                }
            }
            let learned = waiting.reduce(0) { $0 + $1.findPastAddressesFromSends(skipping: mine).count }
            let read = waiting.count
            return { .read(clients: read, learned: learned) }
        }
    }

    /// FETCHED AND MATCHED, NEVER SUBSCRIPTED: the row may be gone since the screen
    /// read it, and the subscript traps on that.
    private static func find(_ id: PersistentIdentifier, in context: ModelContext) throws -> Client {
        guard let client = try context.fetch(FetchDescriptor<Client>())
            .first(where: { $0.persistentModelID == id })
        else { throw ClientStandingRefusal.noSuchClient }
        return client
    }
}

/// What reading clients' sends for past addresses came to (ovation#1054).
enum PastAddressesFromSendsOutcome: Equatable, Sendable {
    /// No client's sends were still to be read.
    case nothingToRead
    /// Every client still to be read was read; `learned` addresses were added.
    case read(clients: Int, learned: Int)
    /// Nothing was read or written, because the sending settings, which say which
    /// addresses are Dan's, could not be read.
    case waitingForSettings(SendingSettingsRefusal)
}

/// Why a client's standing fact was not written. Each says what happened (L109).
enum ClientStandingRefusal: Error, Equatable, CaseIterable {
    case noSuchClient
    case notATerm
    case notAnAddressUsedBefore

    var sentence: String {
        switch self {
        case .noSuchClient: return "That client is no longer there, so nothing was saved."
        case .notATerm: return "That is not one of the four terms, so nothing was saved."
        case .notAnAddressUsedBefore:
            return "That address is no longer one this client used before, so nothing was removed."
        }
    }
}
