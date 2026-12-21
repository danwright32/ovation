// ovation#1119. At launch, names in the problems list every sent message whose kept
// PDF is no longer in the documents folder, by its invoice and which send it was.
//
// ONE PROBLEM FOR ALL OF THEM, which clears itself at the launch that finds none
// missing, the problems list's convention for a condition re-checked whole each time.
// One already read saying the same stays read when it is raised again; a different
// set of sends is shown again with the new list.
//
// A LOOK THAT FAILED IS NOT A FOLDER WITH NOTHING MISSING, nor one with everything
// missing: a documents folder that is not there or cannot be searched, or sent
// messages that could not be read, is raised under its own name, and what was raised
// before stays, since nothing can be said to have come back.
import Foundation
import SwiftData

extension ProblemKind {
    /// A message Ovation recorded as sent names a PDF the documents folder no longer holds.
    static let sentPDFsMissing = ProblemKind("sent-pdfs.missing")
    /// The look for those PDFs could not read the sent messages or look in the folder.
    static let sentPDFsUnchecked = ProblemKind("sent-pdfs.unchecked")
}

@MainActor
enum MissingSentPDFs {

    /// One sent message whose kept PDF is gone, as the problem names it.
    struct Missing: Equatable, Sendable {
        let number: Int64?
        let kind: SentMessageKind
        let sentOn: BusinessDate
    }

    /// Every sent message whose kept PDF is gone, oldest first, or throws where the
    /// look could not be made.
    typealias Read = @MainActor () throws -> [Missing]

    /// Over the store that has just opened and the documents folder beside it.
    static func check(over records: ModelContainer, documentsRoot: URL, problems: ProblemsStore,
                      now: Date) async {
        check(read: reading(records, documentsRoot: documentsRoot), problems: problems, now: now)
    }

    /// One look, with its reading supplied.
    static func check(read: Read, problems: ProblemsStore, now: Date) {
        let unchecked = Problem.identity(kind: .sentPDFsUnchecked, subject: nil)
        let missing: [Missing]
        do {
            missing = try read()
        } catch {
            // Each launch finds the same condition, so a read problem stays read
            // and its sentence says the reason this launch met.
            _ = problems.raise(kind: .sentPDFsUnchecked, subject: nil,
                               sentence: uncheckedSentence(reason: reason(error)), now: now,
                               ifOpenAndRead: .updateQuietly)
            return
        }
        if problems.open.contains(where: { $0.id == unchecked }) {
            _ = problems.resolve(unchecked, because: "a later launch could check the sent PDFs", now: now)
        }

        let id = Problem.identity(kind: .sentPDFsMissing, subject: nil)
        let open = problems.open.first { $0.id == id }
        guard !missing.isEmpty else {
            if open != nil {
                _ = problems.resolve(id, because: "a later launch found every sent PDF in the documents folder",
                                     now: now)
            }
            return
        }
        // The same missing PDFs stay read; a different set is shown again, since it
        // names a file Dan has not been told about.
        let said = sentence(missing)
        _ = problems.raise(kind: .sentPDFsMissing, subject: nil, sentence: said, now: now,
                           ifOpenAndRead: open?.sentence == said ? .updateQuietly : .showAgain)
    }

    /// Every sent message in `records` naming a PDF that is not in `documentsRoot`.
    static func reading(_ records: ModelContainer, documentsRoot: URL) -> Read {
        {
            let documents = DocumentStore(root: documentsRoot)
            let kept = try records.reading { context in
                try context.fetch(FetchDescriptor<SentMessage>()).compactMap { message in
                    message.document.map {
                        (document: $0, missing: Missing(number: message.invoice?.number, kind: message.kind,
                                                        sentOn: message.sentOn))
                    }
                }
            }
            return oldestFirst(try kept.filter { try !documents.isThere($0.document) }.map(\.missing))
        }
    }

    /// By the day each went, and within a day by how the sentence names it, so the
    /// sentence is the same for the same sends whatever order the store returns them
    /// in: a changed sentence shows a problem Dan has read again.
    static func oldestFirst(_ missing: [Missing]) -> [Missing] {
        missing.sorted { ($0.sentOn, named($0)) < ($1.sentOn, named($1)) }
    }

    static func sentence(_ missing: [Missing]) -> String {
        guard missing.count > 1 else {
            return "The PDF kept of \(missing.map(named).joined()), is missing from Ovation's documents folder."
        }
        return "The PDFs kept of \(missing.count) sends are missing from Ovation's documents folder: "
            + missing.map(named).joined(separator: "; ") + "."
    }

    static func uncheckedSentence(reason: String) -> String {
        "Ovation could not check the PDFs kept of sent invoices (\(reason)), "
            + "so it cannot say whether any is missing. It looks again at the next launch."
    }

    /// Which send it was, of which invoice, and the day it went.
    private static func named(_ missing: Missing) -> String {
        let invoice = missing.number.map { "invoice \(String($0))" } ?? "an invoice with no number"
        let send: String
        switch missing.kind {
        case .invoice: send = invoice
        case .reminder: send = "the reminder for \(invoice)"
        case .copy: send = "the copy of \(invoice)"
        case .correction: send = "the corrected \(invoice)"
        }
        return "\(send), sent \(BusinessCalendar.shortDate(missing.sentOn) ?? missing.sentOn.dayKey)"
    }

    private static func reason(_ error: any Error) -> String {
        switch error {
        case DocumentStoreError.rootUnavailable(let path): return "the folder at \(path) is not there"
        case DocumentStoreError.couldNotLook(_, let why): return why
        default: return error.localizedDescription
        }
    }
}
