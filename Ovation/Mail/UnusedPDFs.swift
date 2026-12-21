// ovation#1124. At launch, every PDF Ovation kept that nothing in its records uses
// goes to the Trash, and the problems list says how many. The mirror of
// `MissingSentPDFs`, which names records whose PDF is gone; this finds PDFs whose
// record is gone, or never came: a send refused or crashed before its record was
// saved, from whatever path left it.
//
// WHAT COUNTS AS USED is `NamedDocuments`, the one list of tables naming a document,
// read under the store's write gate (`DocumentStore.trashUnnamedPDFs`).
//
// A LAUNCH THAT MOVED NOTHING RAISES NOTHING. The report of PDFs moved closes once
// Dan has read it, since nothing is left for him to do; a later launch that moves
// more raises it again. A look that could not be made, or PDFs the Trash refused, is
// a problem of its own, which a later launch that moves everything it finds clears.
//
// NO FILE IS NAMED in any of these: the names are hashes, and only a count helps.
import Foundation
import SwiftData

extension ProblemKind {
    /// PDFs nothing in Ovation used were moved to the Trash.
    static let unusedPDFsTrashed = ProblemKind("unused-pdfs.trashed")
    /// The look for unused PDFs could not be made, or some could not be moved.
    static let unusedPDFsLeft = ProblemKind("unused-pdfs.left")
}

@MainActor
enum UnusedPDFs {

    /// How recently a PDF can have been written and still stay. A send keeps its PDF
    /// before it takes the write gate to save the record naming it, and another running
    /// copy of Ovation holds a gate of its own, so its file can be in that gap while
    /// this sweep runs. Ten minutes is far longer than the gap, which waits only on the
    /// gate and one save.
    static let recentWindow: TimeInterval = 10 * 60

    /// One sweep, answering what it came to or throwing where it could not look.
    typealias Run = @MainActor () async throws -> DocumentStore.Sweep

    /// Over the store that has just opened and the documents folder beside it.
    static func sweep(over records: ModelContainer, documentsRoot: URL, problems: ProblemsStore, now: Date,
                      trash: @escaping (URL) throws -> Void = DocumentStore.moveToTrash) async {
        await sweep(run: {
            let gate = MoneyWriteGates.gate(for: records)
            let held = await gate.lock()
            defer { gate.unlock() }
            return try DocumentStore(root: documentsRoot).trashUnnamedPDFs(
                namedIn: records, holding: held, writtenBefore: now.addingTimeInterval(-recentWindow), trash: trash)
        }, problems: problems, now: now)
    }

    /// One sweep, with its running supplied.
    static func sweep(run: Run, problems: ProblemsStore, now: Date) async {
        let swept: DocumentStore.Sweep
        do {
            swept = try await run()
        } catch {
            raiseLeft(uncheckedSentence(error), problems: problems, now: now)
            return
        }
        if swept.moved > 0 {
            _ = problems.raise(kind: .unusedPDFsTrashed, subject: nil, sentence: trashedSentence(swept.moved),
                               now: now, ifOpenAndRead: .showAgain)
        }
        if swept.notMoved > 0 {
            raiseLeft(notMovedSentence(swept.notMoved), problems: problems, now: now)
        } else {
            let left = Problem.identity(kind: .unusedPDFsLeft, subject: nil)
            if problems.open.contains(where: { $0.id == left }) {
                _ = problems.resolve(left, because: "a later launch moved every unused PDF it found to the Trash",
                                     now: now)
            }
        }
    }

    /// The same sentence stays read; a different one is shown again, since it says
    /// something Dan has not been told.
    private static func raiseLeft(_ said: String, problems: ProblemsStore, now: Date) {
        let id = Problem.identity(kind: .unusedPDFsLeft, subject: nil)
        let open = problems.open.first { $0.id == id }
        _ = problems.raise(kind: .unusedPDFsLeft, subject: nil, sentence: said, now: now,
                           ifOpenAndRead: open?.sentence == said ? .updateQuietly : .showAgain)
    }

    static func trashedSentence(_ moved: Int) -> String {
        moved == 1
            ? "Ovation moved 1 PDF that nothing in Ovation uses from its documents folder to the Trash. "
                + "It stays there until the Trash is emptied."
            : "Ovation moved \(moved) PDFs that nothing in Ovation uses from its documents folder to the Trash. "
                + "They stay there until the Trash is emptied."
    }

    static func notMovedSentence(_ count: Int) -> String {
        count == 1
            ? "Ovation could not move 1 PDF that nothing in Ovation uses to the Trash, so it is still in its "
                + "documents folder. It tries again at the next launch."
            : "Ovation could not move \(count) PDFs that nothing in Ovation uses to the Trash, so they are still "
                + "in its documents folder. It tries again at the next launch."
    }

    static func uncheckedSentence(_ error: any Error) -> String {
        if case DocumentStoreError.recordsNameNoDocument(let found) = error {
            let held = found == 1 ? "1 PDF" : "\(found) PDFs"
            let belong = found == 1 ? "the one that PDF belongs to" : "the ones those PDFs belong to"
            return "Nothing in Ovation uses any PDF, yet its documents folder holds \(held), so Ovation moved "
                + "none to the Trash in case its records are not \(belong). "
                + "It looks again at the next launch."
        }
        return "Ovation could not look for PDFs that nothing in Ovation uses (\(reason(error))), "
            + "so it moved none to the Trash. It looks again at the next launch."
    }

    private static func reason(_ error: any Error) -> String {
        switch error {
        case DocumentStoreError.rootUnavailable: return "its documents folder is not there"
        case DocumentStoreError.couldNotLook: return "part of its documents folder could not be read"
        case DocumentStoreError.recordsUnreadable: return "its records could not be read"
        default: return "its documents folder or records could not be read"
        }
    }
}
