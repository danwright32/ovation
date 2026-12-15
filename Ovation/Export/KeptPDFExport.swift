// ovation#953. Which kept PDFs a year end export carries, what each copy is
// named, and what the manifest says about every message that has one or not.
//
// EVERY MESSAGE OVATION SENT ABOUT AN INVOICE IN THE RANGE IS LISTED: the send
// that issued it, each reminder, each copy and each correction. A kept PDF is
// copied only once `DocumentStore` verifies it against the hash recorded at the
// send, so a copy in the export is the page the client got.
//
// A PDF THAT DOES NOT VERIFY HOLDS UP NOTHING (Dan, 2026-12-13). It is left out,
// listed in the manifest with its recorded hash and the reason, and handed back
// so the run can name it; income.csv and expenses.csv are written regardless.
//
// A MESSAGE WITH NO REFERENCE was sent before schema version 11, which kept no
// PDF. It is listed as that and is not a fault: nothing can be done about it.
//
// PRIVACY. Names, notes and sentences here carry invoice numbers, kinds, days
// and hashes, never a client name (docs/PRIVACY-FLOOR.md).
import Foundation

/// One message's PDF as manifest.json lists it.
struct ExportedPDF: Codable, Equatable, Sendable {
    let invoiceNumber: Int64?
    /// The message's kind, as `SentMessageKind` stores it.
    let kind: String
    /// The business day and clock time Gmail accepted it.
    let sentOn: String
    let sentAt: String
    /// The copy, relative to the export folder, or nil where none was written.
    let file: String?
    /// What was recorded when it was sent, or nil for a message that kept no PDF.
    let sha256: String?
    let byteCount: Int?
    /// Why there is no copy, or nil where there is one.
    let note: String?
}

/// A kept PDF that did not verify, so the export holds no copy of it.
struct KeptPDFLeftOut: Equatable, Sendable {
    let invoiceNumber: Int64?
    let kind: SentMessageKind
    let sentAt: Date
    let verdict: DocumentVerdict

    /// Which message it was and why it is not in the export, in one sentence.
    var sentence: String {
        let number = invoiceNumber.map(String.init) ?? "with no number"
        let why = InvoiceHistory.refusal(for: verdict)
            ?? "The PDF kept for this message could not be checked."
        return "For invoice \(number)'s \(KeptPDFExport.phrase(for: kind)) sent "
            + "\(BusinessCalendar.dayKey(for: sentAt)) at \(BusinessCalendar.clockTime(for: sentAt)): \(why)"
    }
}

enum KeptPDFExport {

    /// The folder inside the export that holds the copies.
    static let folder = "pdfs"

    /// One copy to write: its path inside the export, the verified bytes, and the
    /// reference they were verified against.
    struct Copy {
        let path: String
        let bytes: Data
        let reference: DocumentReference
    }

    struct Gathered {
        /// Every message, in the order the manifest lists them.
        let listed: [ExportedPDF]
        let copies: [Copy]
        let leftOut: [KeptPDFLeftOut]
    }

    /// Reads and verifies every kept PDF for these invoices, in their order and
    /// each invoice's messages in the order they were sent.
    static func gather(from invoices: [Invoice], documents: DocumentStore) -> Gathered {
        var listed: [ExportedPDF] = []
        var copies: [Copy] = []
        var leftOut: [KeptPDFLeftOut] = []
        var taken: Set<String> = []

        for invoice in invoices {
            for message in invoice.orderedSentMessages {
                let dayKey = BusinessCalendar.dayKey(for: message.sentAt)
                let time = BusinessCalendar.clockTime(for: message.sentAt)
                guard let reference = message.document else {
                    listed.append(ExportedPDF(invoiceNumber: invoice.number, kind: message.kind.rawValue,
                                              sentOn: dayKey, sentAt: time, file: nil, sha256: nil,
                                              byteCount: nil, note: InvoiceHistory.noPDFKept))
                    continue
                }
                let found = documents.verifiedBytes(reference)
                guard found.verdict == .verified, let bytes = found.bytes else {
                    leftOut.append(KeptPDFLeftOut(invoiceNumber: invoice.number, kind: message.kind,
                                                  sentAt: message.sentAt, verdict: found.verdict))
                    listed.append(ExportedPDF(invoiceNumber: invoice.number, kind: message.kind.rawValue,
                                              sentOn: dayKey, sentAt: time, file: nil,
                                              sha256: reference.sha256, byteCount: reference.byteCount,
                                              note: InvoiceHistory.refusal(for: found.verdict)))
                    continue
                }
                let name = filename(number: invoice.number, dayKey: dayKey, time: time,
                                    kind: message.kind, taken: taken)
                taken.insert(name)
                let path = "\(folder)/\(name)"
                copies.append(Copy(path: path, bytes: bytes, reference: reference))
                listed.append(ExportedPDF(invoiceNumber: invoice.number, kind: message.kind.rawValue,
                                          sentOn: dayKey, sentAt: time, file: path,
                                          sha256: reference.sha256, byteCount: reference.byteCount,
                                          note: nil))
            }
        }
        return Gathered(listed: listed, copies: copies, leftOut: leftOut)
    }

    /// "Invoice 1123 2026-03-04 10.00 reminder.pdf", with a count added where two
    /// messages of one kind went in the same minute.
    static func filename(number: Int64?, dayKey: String, time: String,
                         kind: SentMessageKind, taken: Set<String>) -> String {
        let stem = "Invoice \(number.map(String.init) ?? "with no number") \(dayKey) \(time) \(kind.rawValue)"
        var name = "\(stem).pdf"
        var count = 2
        while taken.contains(name) {
            name = "\(stem) \(count).pdf"
            count += 1
        }
        return name
    }

    /// What a message of this kind is called in a sentence. Every kind named with
    /// no default, so a new kind has to be given its words.
    static func phrase(for kind: SentMessageKind) -> String {
        switch kind {
        case .invoice: return "first send"
        case .reminder: return "reminder"
        case .copy: return "copy"
        case .correction: return "correction"
        }
    }
}
