// ovation#1119. Every file in the documents folder a saved record names, read through
// SwiftData so it answers for a store held in memory as well as one on disk.
//
// THE MODELS ARE LISTED HERE, so a model that starts naming documents must be added.
// `TakeBackNamedPDFTests` compares the tables this reads against every table the store
// itself carries a document's path and hash in, so one left out fails there.
import SwiftData

enum NamedDocuments {

    /// The tables whose rows `paths(in:)` reads, as SQLite names them.
    static let tables: Set<String> = ["ZSENTMESSAGE", "ZINVOICE", "ZINVOICECORRECTION", "ZEXPENSE",
                                      "ZUNSENTANSWER"]

    /// The relative path of every document a record committed to the store names.
    static func paths(in context: ModelContext) throws -> Set<String> {
        var named = Set<String>()
        for message in try SentMessages.everyRow(in: context) {
            if let document = message.document { named.insert(document.relativePath) }
        }
        for invoice in try context.fetch(FetchDescriptor<Invoice>()) {
            if case .attempting(let attempt) = invoice.sentStatus, let document = attempt.document {
                named.insert(document.relativePath)
            }
        }
        for correction in try context.fetch(FetchDescriptor<InvoiceCorrection>()) {
            if case .attempting(let attempt) = correction.sentStatus, let document = attempt.document {
                named.insert(document.relativePath)
            }
            if let document = correction.attemptBegun?.document { named.insert(document.relativePath) }
        }
        for expense in try context.fetch(FetchDescriptor<Expense>()) {
            if case .file(_, let relativePath) = expense.receipt { named.insert(relativePath) }
        }
        for answer in try context.fetch(FetchDescriptor<UnsentAnswer>()) {
            if let document = answer.document { named.insert(document.relativePath) }
        }
        return named
    }
}
