// ovation#60. Who is invoiced.
//
// TAX STATUS LIVES HERE AND NOT ON THE INVOICE, which is one of the facts PRD
// 5.83 says must have a single declared home. It is a property of the client
// rather than of a job, which is why ovation#40's roster pass is per client, and
// why an invoice reads it rather than copying it.
//
// TWO ADDRESSES, AND THE SECOND IS AN OVERRIDE. Corrected 2026-09-07 by Dan, who
// read the roster round and said plainly that not having a contract email is the
// DEFAULT: the person who booked him is usually the person he emails the invoice
// to, and only a handful of clients want it sent elsewhere, a treasurer for the
// invoice and a director for the photographs. The model here had one field named
// `contractEmail` and treated its absence as a gap, which is backwards.
//
// DOWNBEAT ALREADY EXPORTS BOTH, `email` and `contractEmail`
// (`mac/Overture/Domain/DownbeatExport.swift:11-12`), so this is inherited rather
// than invented, and the earlier model had simply dropped one of them.
//
// MEASURED against the custody export of 2026-09-05, counts only, no addresses:
// 31 clients, EVERY ONE has a main email, 1 has an empty override, and the other
// 30 carry an override that is an exact copy of the main address. NOT ONE CLIENT
// HAS A GENUINE OVERRIDE TODAY. So a screen that shows a contract email on every
// client is showing the same fact twice on 30 of 31 (L605), and a roster pass
// that lists an empty override as a gap is listing the ordinary case.
//
// MONEY HELD ON A CLIENT IS DERIVED, NEVER STORED. See `Payment` (ovation#60
// step 3b): it is what was received minus what is allocated, computed from one
// predicate so a count and the rows it promises can never disagree (L16).
import Foundation
import SwiftData

extension OvationSchemaV21 {
    @Model
    final class Client {
        var id: UUID = UUID()

        var name: String = ""

        /// PRD 5. Three answers, because a missing one is not a no.
        var taxStatus: TaxStatus = TaxStatus.neverRecorded

        /// The address of whoever booked the work. This is where an invoice goes
        /// unless the client asked for somewhere else.
        ///
        /// WRITTEN ONLY THROUGH `setEmail`, so no change to it can lose the address
        /// it replaces (ovation#1017).
        private(set) var email: String = ""

        /// WHERE INVOICES GO INSTEAD, for the handful of clients who want them sent
        /// somewhere other than to the person who booked. ABSENT IS THE ORDINARY
        /// CASE and is never a gap.
        ///
        /// Empty and whitespace are treated as absent, not as a value, because the
        /// export's own field is a non-optional String and the one client without an
        /// override carries an empty string rather than a missing key (L257).
        ///
        /// WRITTEN ONLY THROUGH `setContractEmail`, for the reason `email` is.
        private(set) var contractEmail: String?

        /// Every address this client used to be reached at and no longer is, as
        /// addresses are compared: trimmed and in lower case (schema version 14).
        ///
        /// KEPT SO A SEND STAYS THE CLIENT'S AFTER THE CLIENT MOVES. Whether an
        /// invoice went to its client is asked long after it was sent, of the
        /// addresses on record at the time of asking. Without these, changing a
        /// client's address would make every invoice sent to the old one read as
        /// sent to a stranger: a test invoice, deletable, and a message in Gmail's
        /// Sent folder that no longer counts.
        ///
        /// NIL SAYS NONE ARE KNOWN, which is every client from before version 14
        /// and every client whose addresses never changed. Nothing here is taken
        /// out on its own: an address the client once had stays one a past send
        /// may have gone to. Only Dan removes one, an address entered by mistake,
        /// through `forgetPastAddress` (PRD 38d).
        private(set) var pastAddresses: [String]?

        /// The past addresses Ovation found from this client's sends rather than
        /// had entered, normalized as `pastAddresses` holds them (schema version 17).
        ///
        /// KEPT SO A WRONG ONE CAN BE TRACED. Found from sends made before past
        /// addresses were kept, each is a guess that the send went to the client,
        /// and its line on the client's page says so (PRD 38f) so Dan can remove
        /// one that was not. An address is taken off when it is removed and when a
        /// field is set to it, since it is then entered.
        private(set) var pastAddressesFoundFromSends: [String]?

        /// Whether this client's sends are still to be read for addresses it used
        /// before (schema version 17).
        ///
        /// DECLARED TRUE SO THE MIGRATION SETS IT on every client a version 16 store
        /// held, in the same write that makes the store version 17. A client made
        /// since starts false in `init`: every address its fields leave is kept as
        /// it leaves, so its sends have nothing to teach, and reading them could
        /// put back an address Dan removed. Read once, and set false, by
        /// `findPastAddressesFromSends`.
        private(set) var sendsStillToReadForPastAddresses: Bool = true

        /// The past addresses Dan removed while this client's sends were still to
        /// be read, normalized as `pastAddresses` holds them (schema version 17).
        ///
        /// KEPT SO THE READ CANNOT PUT ONE BACK. The read waits while the sending
        /// settings cannot be read, and Remove stays pressable meanwhile; a send to
        /// a removed address would otherwise teach it again. The read skips each,
        /// and clears this in the write that records the client read. Nil
        /// whenever the sends have been read.
        private(set) var pastAddressesRemovedWhileSendsUnread: [String]?

        /// That a shared address was looked at and found correct, recorded against
        /// the ADDRESS it was given for.
        ///
        /// Dan, 2026-09-07: "it should give me a warning but I should be allowed to
        /// dismiss it as correct." So it is an acknowledgement rather than a
        /// suppression: keyed to the address, so changing the address asks again,
        /// and consulted by EVERY rule that raises the question rather than only by
        /// the one whose control recorded it (L330).
        var sharedAddressAcknowledgedFor: String?
        var sharedAddressAcknowledgedOn: BusinessDate?

        /// Downbeat's own identifier for this client, for LOOKUP only (ovation#34).
        ///
        /// AN EXTERNAL IDENTIFIER IS NEVER THE IDENTITY, which is the rule the
        /// invoice header states and which applies here for the same reason: it is
        /// stored so a queued booking can FIND an existing client through Ovation's
        /// own lookup, never so it can land on one by construction. A lookup needing
        /// exactly one row refuses on more than one rather than taking the first
        /// (L521).
        ///
        /// It is the STABLE thing to match on. A queued record freezes its values at
        /// commit time by Dan's decision (2026-08-27), so a client renamed since then
        /// will not match by name, and this will.
        var downbeatClientID: UUID?

        /// PRD 5.7's per client override of the fourteen day default. Nil means the
        /// default, and it is a real absence rather than a zero.
        var paymentTermDays: Int?

        @Relationship(deleteRule: .nullify, inverse: \Invoice.client)
        var invoices: [Invoice] = []

        @Relationship(deleteRule: .nullify, inverse: \Payment.client)
        var payments: [Payment] = []

        @Relationship(deleteRule: .nullify, inverse: \ReferralLedgerEntry.client)
        var referralEntries: [ReferralLedgerEntry] = []

        init(name: String, taxStatus: TaxStatus) {
            self.name = name
            self.taxStatus = taxStatus
            self.sendsStillToReadForPastAddresses = false
        }

        /// Money Ovation is holding on this client's behalf: what arrived, less what
        /// is spoken for. PRD 5.14a says this is a real state rather than an error,
        /// and it is where a deposit taken before the shoot sits.
        ///
        /// DERIVED, NEVER STORED, and computed from the same predicate every payment
        /// uses, so this number and the payments a screen lists cannot disagree (L16).
        ///
        /// IT IS NOT REFERRAL CREDIT. See the header on `Payment`.
        var moneyHeld: Money { Money.sum(of: payments.map(\.unallocated)) }

        /// Referral credit standing to this client, in hours. PRD 5.8.
        ///
        /// A SUM OVER THE LEDGER, never a stored field, so nothing has to remember to
        /// keep a total in step and no edit can leave the two disagreeing.
        ///
        /// IT IS NOT MONEY HELD, and the two never add up (PRD 5.14c). Credit was
        /// earned against a ledger and is spent inside an invoice's subtotal;
        /// held money actually arrived and is owed back if it is never used. They
        /// will look alike on the Clients screen, which is why they are two accessors
        /// of two different types rather than one number.
        ///
        /// AN ENTRY KEYED TO A CLOSED INVOICE DOES NOT COUNT, the spend and anything
        /// returning it alike (ovation#923, PRD 5.8). A cancelled or deleted invoice
        /// bills nothing, so the hours it spent are the client's again however it
        /// closed. Deciding that here, where the balance is read, rather than in each
        /// closing writer, means no way of closing can forget to give them back, and
        /// a later change to the rule reaches every invoice already closed. Cancel and
        /// redraft carries a credit by spending it again on the draft.
        ///
        /// An entry naming an invoice this client does not hold still counts: nothing
        /// shows that invoice closed, and dropping it would invent hours.
        var referralBalance: Hours {
            let closed = Set(invoices.filter { $0.closure != nil }.map(\.id))
            return referralEntries
                .filter { entry in entry.spentOnInvoiceID.map { !closed.contains($0) } ?? true }
                .reduce(Hours.zero) { $0 + $1.hours }
        }

        // MARK: where an invoice actually goes

        /// One normalisation, used by every comparison here, so two spellings of one
        /// address cannot be treated as two (L185).
        private static func normalised(_ value: String?) -> String? {
            let trimmed = (value ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? nil : trimmed.lowercased()
        }

        private var mainAddress: String? {
            let trimmed = email.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? nil : trimmed
        }

        private var overrideAddress: String? {
            let trimmed = (contractEmail ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? nil : trimmed
        }

        /// Whether this client really sends invoices somewhere else.
        ///
        /// AN OVERRIDE THAT COPIES THE MAIN ADDRESS IS NOT ONE, which is 30 of the 31
        /// real clients. Counting those as overrides would put a second address on
        /// every screen and produce thirty findings about nothing.
        var hasInvoiceOverride: Bool {
            guard let over = Client.normalised(overrideAddress) else { return false }
            return over != Client.normalised(mainAddress)
        }

        /// The value an invoice is sent to, as written, or nil where there is none at
        /// all. Never an empty string: an empty address is an absence and must not
        /// reach a send path as a value (L67).
        var emailForInvoices: String? { hasInvoiceOverride ? overrideAddress : mainAddress }

        /// Who an invoice would have gone to and does not, and nil whenever that
        /// sentence cannot be both true and complete.
        ///
        /// THE REVIEW SHEET SAYS WHY ONLY WHEN IT IS SURPRISING (PRD 52c). Going to
        /// whoever booked the shoot is the default, so naming them says nothing, and
        /// 30 of the 31 real clients carry an override that copies the main address,
        /// which is not one. It is nil with no main address too: the line reads
        /// "not <address>, who booked it", and a sentence with a hole in it is worse
        /// than no sentence (L67).
        ///
        /// IT LIVES HERE, beside the rule that decides where an invoice goes, so the
        /// screen and the send cannot come to disagree about what an override is
        /// (L613, L70).
        var passedOverForInvoices: String? {
            guard hasInvoiceOverride else { return nil }
            return mainAddress
        }

        /// EVERY recipient an invoice goes to, which is usually one and is sometimes
        /// several. Empty where the value cannot be sent to at all, so a caller
        /// cannot send to a subset of a broken value by accident.
        ///
        /// This is what the review screen renders, because what a person approves
        /// must include who it goes to (L64).
        var recipientsForInvoices: [String] {
            guard let value = emailForInvoices, Client.problem(with: value) == nil else { return [] }
            return Client.addresses(in: value)
        }

        // MARK: what is genuinely wrong with the contact details

        /// One address the send path can consume: exactly one `@` and no whitespace.
        /// Validated against what the sender can take, never against a list of things
        /// it must not be (L150, L257).
        private static func isOneAddress(_ value: String) -> Bool {
            value.filter { $0 == "@" }.count == 1 && !value.contains(where: { $0.isWhitespace })
        }

        /// SEVERAL ADDRESSES IN ONE FIELD IS A VALUE, NOT A FAULT (Dan, 2026-09-07,
        /// overruling PRD 38 as first written): "there's nothing stopping me from
        /// invoicing 2 emails at the same company at the same time for the same
        /// event." Measured: 1 of the 31 real clients has one.
        ///
        /// What 38a was actually protecting, that a recipient nobody chose must not
        /// reach an invoice already approved, is the review screen's job: it shows
        /// every recipient (PRD 5.10, L64). It is not this function's job, and doing
        /// it here refused a value Dan writes on purpose.
        private static func addresses(in value: String) -> [String] {
            ClientAddresses.parts(of: value)
        }

        /// Every address that is this client's own: whoever booked, where their
        /// invoices go instead where that differs, and every address either of those
        /// used to be. What a send is compared with to say whether it was addressed
        /// to the client (ovation#1017).
        var ownAddresses: ClientAddresses {
            ClientAddresses(fields: [email, contractEmail] + (pastAddresses ?? []))
        }

        /// The addresses this client used to be reached at and is not now, in the
        /// order it left them: `pastAddresses` less any the email or contract email
        /// holds again. What the client's page lists as Used before (PRD 38d).
        var addressesUsedBefore: [String] {
            let now = ClientAddresses(fields: [email, contractEmail]).own
            return (pastAddresses ?? []).filter { !now.contains($0) }
        }

        /// Takes an address entered by mistake off the ones this client used
        /// before, so a send that went only there no longer counts as reaching the
        /// client. False, and nothing changed, where it is not one of
        /// `addressesUsedBefore`: removing one the client holds now would change
        /// nothing a send is judged by, and the page's question would be untrue.
        func forgetPastAddress(_ address: String) -> Bool {
            let forgotten = ClientAddresses.normalized(address)
            guard addressesUsedBefore.contains(forgotten) else { return false }
            let kept = (pastAddresses ?? []).filter { $0 != forgotten }
            pastAddresses = kept.isEmpty ? nil : kept
            unmarkFound([forgotten])
            if sendsStillToReadForPastAddresses {
                let removed = pastAddressesRemovedWhileSendsUnread ?? []
                if !removed.contains(forgotten) { pastAddressesRemovedWhileSendsUnread = removed + [forgotten] }
            }
            return true
        }

        /// Whether `address`, one of `addressesUsedBefore`, was found from a send
        /// rather than entered.
        func pastAddressWasFoundFromASend(_ address: String) -> Bool {
            (pastAddressesFoundFromSends ?? []).contains(ClientAddresses.normalized(address))
        }

        /// The invoices that are this client's: every one but a deleted draft.
        var invoicesKept: [Invoice] {
            invoices.filter {
                if case .deleted = $0.closure { return false }
                return true
            }
        }

        /// The addresses this client's kept invoices were sent to that it does not
        /// hold and `notTheClients` does not name, normalized, once each, in the
        /// order they were first sent to. Messages sent at the same moment are taken
        /// in the order of their ids, since the store keeps a relationship in no
        /// order and the list must come out the same on every launch.
        func addressesItsSendsWentToElsewhere(skipping notTheClients: Set<String>) -> [String] {
            let held = ownAddresses.own
            var found: [String] = []
            let messages = invoicesKept.flatMap(\.orderedSentMessages).sorted {
                ($0.sentAt, $0.id.uuidString) < ($1.sentAt, $1.id.uuidString)
            }
            for address in messages.flatMap(\.recipients).map(ClientAddresses.normalized)
            where !address.isEmpty && !held.contains(address) && !notTheClients.contains(address)
                && !found.contains(address) {
                found.append(address)
            }
            return found
        }

        /// Adds to the addresses this client used before each address its sends went
        /// to that it does not hold, leaving out every address `notTheClients` names
        /// (Dan's own and his test addresses, normalized) and every address Dan
        /// removed while the sends waited, marks each as found from a send, and
        /// records that its sends have been read. Returns the addresses added.
        ///
        /// SAFE TO RUN AGAIN: an address it added is held from then on, so a second
        /// run adds nothing and, once read, writes nothing.
        func findPastAddressesFromSends(skipping notTheClients: Set<String>) -> [String] {
            let removed = Set(pastAddressesRemovedWhileSendsUnread ?? [])
            let learned = addressesItsSendsWentToElsewhere(skipping: notTheClients.union(removed))
            if !learned.isEmpty {
                pastAddresses = (pastAddresses ?? []) + learned
                pastAddressesFoundFromSends = (pastAddressesFoundFromSends ?? []) + learned
            }
            if pastAddressesRemovedWhileSendsUnread != nil { pastAddressesRemovedWhileSendsUnread = nil }
            if sendsStillToReadForPastAddresses { sendsStillToReadForPastAddresses = false }
            return learned
        }

        /// Takes the found from a send mark off each of `addresses`, normalized,
        /// writing only where one carried it.
        private func unmarkFound(_ addresses: Set<String>) {
            guard let marked = pastAddressesFoundFromSends,
                  marked.contains(where: addresses.contains) else { return }
            let kept = marked.filter { !addresses.contains($0) }
            pastAddressesFoundFromSends = kept.isEmpty ? nil : kept
        }

        // MARK: changing where the client is reached

        /// Records a new address for whoever booked, keeping the one it replaces.
        func setEmail(_ value: String) {
            keep(whatIsLeftOf: email, by: value)
            unmarkFound(ClientAddresses(fields: [value]).own)
            email = value
        }

        /// Records where invoices go instead, or nil for nowhere else, keeping the
        /// address it replaces.
        func setContractEmail(_ value: String?) {
            keep(whatIsLeftOf: contractEmail, by: value)
            unmarkFound(ClientAddresses(fields: [value]).own)
            contractEmail = value
        }

        /// Adds to `pastAddresses` each address the old value of a field held and
        /// the new one does not, once, in the order they were left.
        ///
        /// COMPARED AS ADDRESSES ARE COMPARED, so writing the same address again in
        /// another case leaves nothing. An address the other field still holds is
        /// kept all the same: it is true that this field left it, and that field
        /// may leave it next.
        private func keep(whatIsLeftOf old: String?, by new: String?) {
            let stillHeld = ClientAddresses(fields: [new]).own
            var kept = pastAddresses ?? []
            for address in ClientAddresses.parts(of: old ?? "").map(ClientAddresses.normalized)
            where !address.isEmpty && !stillHeld.contains(address) && !kept.contains(address) {
                kept.append(address)
            }
            if kept != (pastAddresses ?? []) { pastAddresses = kept }
        }

        /// Nil where the value is fine, otherwise what is wrong with it.
        ///
        /// ONE BAD PART SPOILS THE WHOLE VALUE. Sending to the parts that happen to
        /// parse would deliver an invoice to a subset nobody chose, which is worse
        /// than refusing, and it is the failure 38a named.
        private static func problem(with value: String) -> ClientContactProblem? {
            let parts = addresses(in: value)
            guard !parts.isEmpty else { return .addressIsNotAnAddress }
            return parts.allSatisfy(isOneAddress) ? nil : .addressIsNotAnAddress
        }

        /// The distinct things wrong here, each named for WHAT it is rather than for
        /// needing attention, because they need different work and a single flag
        /// collapses them into one pile (ovation#40, L11).
        ///
        /// A SHARED ADDRESS IS NOT IN HERE. Dan settled that it warns rather than
        /// faults, so it is asked separately and can be answered.
        var contactProblems: Set<ClientContactProblem> {
            var found: Set<ClientContactProblem> = []
            if mainAddress == nil && overrideAddress == nil { found.insert(.noAddressAtAll) }
            if let main = mainAddress, let p = Client.problem(with: main) { found.insert(p) }
            if let over = overrideAddress, let p = Client.problem(with: over) { found.insert(p) }
            return found
        }

        // MARK: a shared address, warned about once and settleable

        /// Whether the address invoices go to also belongs to somebody else.
        func sharesItsAddress(with others: [String]) -> Bool {
            !sharers(among: others, address: { $0 }).isEmpty
        }

        /// Whether the share is still an open question. False once it has been
        /// acknowledged FOR THIS ADDRESS, and true again the moment the address
        /// changes, because that is a different question.
        func shareNeedsAnswering(against others: [String]) -> Bool {
            !sharersStillAsking(among: others, address: { $0 }).isEmpty
        }

        /// WHICH of `others` share the address, while the share is still an open
        /// question, and none once it has been answered for this address.
        ///
        /// ONE LOOKUP FOR WHETHER THE NOTICE SHOWS AND WHOM IT NAMES (ovation#616,
        /// L16): the question is open exactly when this is not empty, so a notice
        /// naming nobody, or a name with no notice, has no state to come from.
        func sharersStillAsking<Other>(among others: [Other],
                                       address: (Other) -> String?) -> [Other] {
            if let answered = Client.normalised(sharedAddressAcknowledgedFor),
               answered == Client.normalised(emailForInvoices) {
                return []
            }
            return sharers(among: others, address: address)
        }

        /// Every one of `others` whose invoices go to this client's address, in
        /// the order given: never only the first (L131).
        private func sharers<Other>(among others: [Other],
                                    address: (Other) -> String?) -> [Other] {
            guard let mine = Client.normalised(emailForInvoices) else { return [] }
            return others.filter { Client.normalised(address($0)) == mine }
        }

        /// Records that the share was looked at and is correct.
        func acknowledgeSharedAddress(on day: BusinessDate) {
            sharedAddressAcknowledgedFor = emailForInvoices
            sharedAddressAcknowledgedOn = day
        }
    }
}

// THE NAME THE REST OF THE APP USES (ovation#134). The type belongs to a
// schema VERSION, because a version has to be able to describe a shape that
// is no longer current. Everything outside the store speaks about the shape
// in force, so it says the bare name and this is what points that name at the
// version in force. When a newer version exists, this line moves to it and
// every call site is already correct.
typealias Client = OvationSchemaV21.Client
