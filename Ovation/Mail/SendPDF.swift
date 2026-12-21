// ovation#1075. The life of the PDF one send keeps, for every kind of send: the
// first send, a correction, a reminder and a copy. Each of them keeps its PDF
// through this, so all of them follow one rule.
//
// THE PDF IS KEPT BEFORE GMAIL IS CALLED (ovation#949), so the page the client gets
// is one Ovation holds. How the send ends decides what becomes of it:
//
//   accepted              kept: the message recorded names it
//   no answer at all      kept: the attempt names it, and the client may hold it
//   refused, anywhere     taken back: nothing went, so nothing will name it
//   refused as underway   kept: the send already under way kept the same page,
//                         so its attempt can name this file
//
// TAKEN BACK ONLY ONCE NOTHING NAMES IT. A send that saved an attempt naming the PDF
// saves its not sent state first, and the file goes only once that save is through.
// Where that save fails the attempt still names the PDF, so the file stays with it.
//
// ONLY A FILE THIS SEND WROTE IS EVER REMOVED, AND ONLY ONE NO RECORD NAMES
// (`DocumentStore.takeBack`, ovation#1119). The path is the content's hash, so another
// send of the same page in flight at once finds this send's file and can name it.
//
// UNDER THE STORE'S WRITE GATE, BOTH SIDES. A take back asks the records and removes
// under the gate, and a send whose PDF was kept outside the gate keeps it again under
// the gate before saving the record naming it, so whichever answers first, the
// record that is saved names a file that is there.
//
// A FILE THAT COULD NOT BE TAKEN BACK IS SAID in the refusal's own sentence, never
// left silently.
import Foundation
import SwiftData

struct SendPDF {

    /// Why the PDF could not be kept, as the sentence refusing the send.
    struct NotKept: Error {
        let sentence: String
    }

    /// Said after a refusal whose PDF could not be taken back.
    static let leftBehind = " The copy of its PDF is left in Ovation's documents folder."

    private let documents: DocumentStore
    private var kept: DocumentStore.Kept
    private let bytes: Data
    private let records: ModelContainer

    /// What a record of this send names.
    var reference: DocumentReference { kept.reference }

    /// Keeps the page in the documents folder at `root`, or says why the send is
    /// refused. Nothing has gone when this refuses, and nothing was kept. `records`
    /// is the store whose records name what is kept there.
    static func keep(_ bytes: Data, in root: URL, namedIn records: ModelContainer) -> Result<SendPDF, NotKept> {
        let documents = DocumentStore(root: root)
        do {
            return .success(SendPDF(documents: documents,
                                    kept: try documents.storeNoting(bytes, extension: "pdf"),
                                    bytes: bytes, records: records))
        } catch {
            return .failure(NotKept(sentence: InvoiceMail.notKept(error)))
        }
    }

    /// Keeps the page again, under the gate `held` holds, for a send that kept it
    /// before taking the gate: a refused send of the same page can have taken the
    /// file back since. A file still there is left as it is. Throws a `NotKept`.
    ///
    /// A FILE WRITTEN AGAIN IS THIS SEND'S FROM THEN ON, so a refusal after it takes
    /// the file back, where before it would have left one it found already there.
    mutating func keepAgain(holding held: MoneyWriteGate.Held) throws {
        guard MoneyWriteGates.gate(for: records).isHeld(by: held) else {
            throw NotKept(sentence: InvoiceMail.notKept(DocumentStoreError.gateNotHeld(reference.relativePath)))
        }
        do {
            let again = try documents.storeNoting(bytes, extension: "pdf")
            kept = DocumentStore.Kept(reference: kept.reference,
                                      wasAlreadyThere: kept.wasAlreadyThere && again.wasAlreadyThere)
        } catch {
            throw NotKept(sentence: InvoiceMail.notKept(error))
        }
    }

    /// A refusal where no saved record of this send names this PDF, said by a
    /// caller holding the store's write gate. The PDF is taken back unless another
    /// record names it, and the sentence comes back as it was, or saying where the
    /// file is left where it could not be removed.
    func refused(_ sentence: String, holding held: MoneyWriteGate.Held) -> String {
        do {
            try documents.takeBack(kept, unlessNamedIn: records, holding: held)
            return sentence
        } catch {
            return sentence + Self.leftBehind
        }
    }

    /// `refused(_:holding:)` for a caller not holding the gate, which is taken for it.
    func refused(_ sentence: String) async -> String {
        let gate = MoneyWriteGates.gate(for: records)
        let held = await gate.lock()
        defer { gate.unlock() }
        return refused(sentence, holding: held)
    }

    /// A refusal of a send whose saved attempt names this PDF, by a caller holding
    /// the gate. `notSent` saves the state that no longer holds the attempt, and the
    /// PDF is taken back only once it has. Where it throws, the attempt still names
    /// the PDF, so the file is kept and the error comes back for the caller to say.
    func refused(_ sentence: String, holding held: MoneyWriteGate.Held,
                 onceSaved notSent: () throws -> Void) -> Result<String, any Error> {
        do {
            try notSent()
        } catch {
            return .failure(error)
        }
        return .success(refused(sentence, holding: held))
    }
}
