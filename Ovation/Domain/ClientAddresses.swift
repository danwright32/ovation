// ovation#1017, PRD 1f and 1g. Which addresses are a client's own, and whether a
// message was addressed to them.
//
// ONE QUESTION, ASKED FROM TWO SIDES. "Was this send addressed to the client?" is
// asked of a message Ovation recorded sending, to tell a test invoice from a real
// one (`Invoice.whyItIsNotATestInvoice`), and of a message found in Gmail's Sent
// folder, to keep a test email from settling a real invoice (`SentFolderMatch`).
// Both ask `areAmong`, so the two cannot come to mean different things by it.
//
// THE CLIENT'S OWN ADDRESSES ARE THE EMAIL AND THE CONTRACT EMAIL, every address in
// either field, whichever of the two invoices currently go to, AND EVERY ADDRESS
// EITHER USED TO HOLD (PRD 1h). An invoice sent to the booker before an override
// was recorded, or to an address the client has since left, still went to the
// client. `Client.ownAddresses` is what gathers them.
//
// IT IMPORTS NOTHING OF OVATION'S OWN, because the sent match probe compiles this
// file beside `SentFolderMatch.swift` (scripts/measure-sent-match).
import Foundation

struct ClientAddresses: Equatable, Sendable {

    /// Every address that is the client's own, trimmed and in lower case.
    let own: Set<String>

    /// From the fields a client's record keeps addresses in. A field can hold
    /// several, and a missing or empty one holds none.
    init(fields: [String?]) {
        own = Set(fields.compactMap { $0 }.flatMap(Self.parts).map(Self.normalized)
            .filter { !$0.isEmpty })
    }

    /// The addresses written in one field, as written: separated by a comma or a
    /// semicolon, with the space around each dropped.
    static func parts(of value: String) -> [String] {
        value.split(whereSeparator: { $0 == "," || $0 == ";" })
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
    }

    /// One address as it is compared: trimmed, in lower case, and without the name
    /// a mail header writes in front of it ("Name <address>").
    static func normalized(_ address: String) -> String {
        var bare = address
        if let open = bare.lastIndex(of: "<"), let close = bare.lastIndex(of: ">"), open < close {
            bare = String(bare[bare.index(after: open)..<close])
        }
        return bare.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    /// Whether a message that went to `recipients` was addressed to the client: at
    /// least one of them is an address of the client's own. A message to the client
    /// and somebody else was addressed to the client.
    func areAmong(_ recipients: [String]) -> Bool {
        recipients.contains { own.contains(Self.normalized($0)) }
    }
}
