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
// ONLY A FILE THIS SEND WROTE IS EVER REMOVED (`DocumentStore.takeBack`). The path is
// the content's hash, so a file already standing there may be another record's
// document.
//
// A FILE THAT COULD NOT BE TAKEN BACK IS SAID in the refusal's own sentence, never
// left silently.
import Foundation

struct SendPDF {

    /// Why the PDF could not be kept, as the sentence refusing the send.
    struct NotKept: Error {
        let sentence: String
    }

    /// Said after a refusal whose PDF could not be taken back.
    static let leftBehind = " The copy of its PDF is left in Ovation's documents folder."

    private let documents: DocumentStore
    private let kept: DocumentStore.Kept

    /// What a record of this send names.
    var reference: DocumentReference { kept.reference }

    /// Keeps the page in the documents folder at `root`, or says why the send is
    /// refused. Nothing has gone when this refuses, and nothing was kept.
    static func keep(_ bytes: Data, in root: URL) -> Result<SendPDF, NotKept> {
        let documents = DocumentStore(root: root)
        do {
            return .success(SendPDF(documents: documents,
                                    kept: try documents.storeNoting(bytes, extension: "pdf")))
        } catch {
            return .failure(NotKept(sentence: InvoiceMail.notKept(error)))
        }
    }

    /// A refusal where no saved record names this PDF: no attempt naming it was
    /// ever saved. The PDF is taken back, and the sentence comes back as it was, or
    /// saying where the file is left where it could not be removed.
    func refused(_ sentence: String) -> String {
        do {
            try documents.takeBack(kept)
            return sentence
        } catch {
            return sentence + Self.leftBehind
        }
    }

    /// A refusal of a send whose saved attempt names this PDF. `notSent` saves the
    /// state that no longer holds the attempt, and the PDF is taken back only once it
    /// has. Where it throws, the attempt still names the PDF, so the file is kept and
    /// the error comes back for the caller to say.
    func refused(_ sentence: String, onceSaved notSent: () throws -> Void) -> Result<String, any Error> {
        do {
            try notSent()
        } catch {
            return .failure(error)
        }
        return .success(refused(sentence))
    }
}
