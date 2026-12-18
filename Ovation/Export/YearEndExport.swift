// ovation#158. The one entry point that actually runs a year end export, and the
// only thing in this folder that touches a disk.
//
// WHY IT EXISTS. ovation#61 built the two documents, ovation#63 the
// reconciliation and the manifest, ovation#64 the run record. Each was tested and
// none of them wrote a file, so `ExportRun.filesWritten` was a field nothing
// filled and the export was three parts nobody had joined up. Built is not wired,
// and wired is not proven (L3).
//
// IT REFUSES RATHER THAN WRITING A SHORT FILE. If the reconciliation has any
// finding, nothing is written at all. A CSV that is short looks exactly like an
// answer: it opens, it totals against its own parts, and the number on the return
// is wrong by however many rows are missing (L517). No file is a question
// somebody asks; a short file is one nobody thinks to ask.
//
// IT CARRIES EVERY KEPT PDF, and a missing one holds up nothing (ovation#953).
// A pdfs/ folder holds a verified copy of each PDF sent about an invoice that
// is a row, and the manifest lists every such message. A kept PDF that does not
// verify is left out, listed and handed back in the outcome; the CSVs are the
// same bytes they would be without it (Dan, 2026-12-13).
//
// EVERY EXIT PATH WRITES A RUN RECORD, in a `defer`, including the refusal above
// and any throw while writing (L514, L515). Without that, a crash and a month in
// which nobody ran anything are the same absence, and the staleness notice
// (ovation#64) cannot tell them apart.
//
// IT NEVER THROWS. Every way this can end is an outcome Dan has to be told about,
// and an `Error` at this boundary would arrive at the call site as one thing that
// has to be taken apart again to find out which of them it was.
//
// PRIVACY. The files necessarily hold real client names, because that is what an
// accountant needs. Nothing this ANSWERS may carry one: the outcome, the run
// record and the manifest hold counts, day keys and invoice numbers (L222,
// docs/PRIVACY-FLOOR.md).
import Foundation
import SwiftData

struct YearEndExport {

    /// What a run came to. Every case is durable in the run record as well.
    enum Outcome: Equatable, Sendable {
        /// The export folder is in place: both CSVs, the manifest and a copy of
        /// every kept PDF that verified, each read back and checked. `pdfsLeftOut` names each kept PDF that
        /// did not, which held up nothing else (ovation#953).
        case wrote(files: [String], pdfsLeftOut: [KeptPDFLeftOut] = [])
        /// The reconciliation found something, so nothing was written.
        case refused(findings: [TaxExportFinding])
        /// Something failed. Never a client name.
        case failed(String)
        /// The files ARE on disk and the run could not be recorded.
        ///
        /// ITS OWN CASE, because the consequence outlives the run: the staleness
        /// notice reads the record, so an export that ran and was not recorded
        /// leaves that notice standing for ever with nothing saying why, and
        /// running the export again does not clear it (L11, L98). Reporting it as
        /// a plain success would make the one thing Dan could act on invisible.
        case wroteButTheRunWasNotRecorded(files: [String], reason: String,
                                          pdfsLeftOut: [KeptPDFLeftOut] = [])

        var filesWritten: [String] {
            switch self {
            case .wrote(let files, _), .wroteButTheRunWasNotRecorded(let files, _, _): return files
            case .refused, .failed: return []
            }
        }

        /// The kept PDFs a written export could not include.
        var pdfsLeftOut: [KeptPDFLeftOut] {
            switch self {
            case .wrote(_, let leftOut), .wroteButTheRunWasNotRecorded(_, _, let leftOut): return leftOut
            case .refused, .failed: return []
            }
        }
    }

    static let incomeFilename = "income.csv"
    static let expensesFilename = "expenses.csv"
    static let manifestFilename = "manifest.json"

    /// Where a real launch writes the files, or nil when this launch may not
    /// touch anything real (plan 1.9, the isolation floor).
    ///
    /// NOT THE BACKUP FOLDER. That one is Dan's to choose and needs a panel and a
    /// security scoped bookmark (ovation#87). This is a folder beside the store,
    /// which needs neither, and keeping them apart means a test naming this one
    /// cannot reach the archives.
    static func liveExportDirectory(
        appSupport: URL = StoreLocation.appSupport,
        isDebugBuild: Bool = StoreLocation.isDebugBuild,
        isDisposableLaunch: Bool = AppEnvironment.isDisposableLaunch()
    ) -> URL? {
        guard !isDisposableLaunch else { return nil }
        return StoreLocation.dataDirectory(appSupport: appSupport, isDebugBuild: isDebugBuild)
            .appendingPathComponent("exports", isDirectory: true)
    }

    let directory: URL
    let log: ExportRunLog
    /// Where the kept PDFs are. No default, so a caller cannot forget it and
    /// export a year with every PDF missing.
    let documents: DocumentStore
    private let fileManager: FileManager

    init(directory: URL, log: ExportRunLog, documents: DocumentStore,
         fileManager: FileManager = .default) {
        self.directory = directory
        self.log = log
        self.documents = documents
        self.fileManager = fileManager
    }

    /// Runs one export.
    ///
    /// - Parameter fetch: reads the WHOLE store. It is injected because the
    ///   reconciliation's independence depends on this being a different read
    ///   from anything the documents were built from (L70), and because a test
    ///   must be able to make it fail without damaging anything (L196).
    @discardableResult
    func run(range: TaxExportRange, now: Date,
             fetch: () throws -> StoreContents) -> Outcome {
        let started = ExportRun(id: UUID(), startedAt: now, finishedAt: nil,
                                outcome: .started, manifest: nil, failure: nil,
                                filesWritten: [])
        // A failure to write the OPENING record is not a reason to skip the
        // export. The closing one is what the staleness notice reads, and a
        // failure to write THAT is reported below rather than swallowed.
        try? log.append(started)

        var manifest: TaxExportManifest?
        let outcome = perform(range: range, now: now, fetch: fetch, manifest: &manifest)

        // THE CLOSING RECORD IS WRITTEN ON EVERY PATH, and there is exactly one
        // place it is written from, because `perform` returns rather than throws
        // (L514, L515). It is here rather than in a `defer` so that a failure to
        // write it can change what this answers: a `defer` runs after the return
        // value is settled and could only swallow it.
        do {
            try log.append(closing(after: started, outcome: outcome,
                                   manifest: manifest, now: now))
        } catch {
            if case .wrote(let files, let leftOut) = outcome {
                return .wroteButTheRunWasNotRecorded(
                    files: files,
                    reason: "the run record could not be written: "
                        + "\(error.localizedDescription)",
                    pdfsLeftOut: leftOut)
            }
        }
        return outcome
    }

    /// The export itself. Returns on every path and never throws, which is what
    /// makes the single closing write above cover all of them.
    private func perform(range: TaxExportRange, now: Date,
                         fetch: () throws -> StoreContents,
                         manifest: inout TaxExportManifest?) -> Outcome {
        let contents: StoreContents
        do {
            contents = try fetch()
        } catch {
            // A source that could not be read at all. Exporting what could be
            // reached would produce a file that is short for a reason nothing
            // records, and it would total against itself perfectly.
            return .failed("the store could not be read: \(error.localizedDescription)")
        }

        let income = TaxExport.income(from: contents.invoices, in: range)
        let expenses = TaxExport.expenses(from: contents.expenses, in: range)
        let reconciliation = TaxExportReconciliation.check(
            income: income, expenses: expenses,
            everyInvoice: contents.invoices, everyExpense: contents.expenses,
            everyPayment: contents.payments, everyRefund: contents.refunds,
            couldNotBeFullyRead: contents.couldNotBeFullyRead)
        manifest = reconciliation.manifest

        guard reconciliation.isComplete else {
            return .refused(findings: reconciliation.findings)
        }

        // THE SAME SELECTION income.csv is built from, so the PDFs are those of
        // exactly the invoices that are rows.
        let pdfs = KeptPDFExport.gather(from: TaxExport.included(from: contents.invoices, in: range),
                                        documents: documents)
        var written = reconciliation.manifest
        written.pdfs = pdfs.listed

        do {
            let files = try write(income: income, expenses: expenses, manifest: written,
                                  copies: pdfs.copies, now: now)
            // The record names the PDF copies only once they are in place.
            manifest = written
            return .wrote(files: files, pdfsLeftOut: pdfs.leftOut)
        } catch ExportRunLogError.couldNotWrite(let why) {
            return .failed("the files could not be written: \(why)")
        } catch {
            return .failed("the files could not be written: \(error.localizedDescription)")
        }
    }

    private func closing(after started: ExportRun, outcome: Outcome,
                         manifest: TaxExportManifest?, now: Date) -> ExportRun {
        let finished: ExportRun.Outcome
        let failure: String?
        switch outcome {
        case .wrote, .wroteButTheRunWasNotRecorded:
            finished = .finished
            failure = nil
        case .refused(let findings):
            finished = .failed
            failure = "refused: \(findings.count) finding(s)"
        case .failed(let reason):
            finished = .failed
            failure = reason
        }
        return ExportRun(id: started.id, startedAt: started.startedAt, finishedAt: now,
                         outcome: finished, manifest: manifest, failure: failure,
                         filesWritten: outcome.filesWritten)
    }

    /// Everything the export and its reconciliation read, from ONE read of the
    /// store, so the documents and the check cannot be built from two reads that
    /// caught it in different states.
    ///
    /// NOT `Sendable`, deliberately: it holds model objects, which belong to the
    /// context that fetched them, and claiming otherwise would be a promise the
    /// compiler is right to refuse.
    struct StoreContents {
        let invoices: [Invoice]
        let expenses: [Expense]
        let payments: [Payment]
        let refunds: [Refund]
        /// How many rows each source could not consult, when the reader knows.
        /// A reader that could not read a source AT ALL throws instead.
        let couldNotBeFullyRead: [String: Int]

        init(invoices: [Invoice], expenses: [Expense], payments: [Payment],
             refunds: [Refund], couldNotBeFullyRead: [String: Int] = [:]) {
            self.invoices = invoices
            self.expenses = expenses
            self.payments = payments
            self.refunds = refunds
            self.couldNotBeFullyRead = couldNotBeFullyRead
        }

        /// One read of a real store.
        static func read(_ container: ModelContainer) throws -> StoreContents {
            try container.reading { context in
                StoreContents(
                    invoices: try context.fetch(FetchDescriptor<Invoice>()),
                    expenses: try context.fetch(FetchDescriptor<Expense>()),
                    payments: try context.fetch(FetchDescriptor<Payment>()),
                    refunds: try context.fetch(FetchDescriptor<Refund>()))
            }
        }
    }

    /// Writes the export into a NEW folder beside the old one, READS BACK what
    /// landed, and only then swaps the new folder in, so what is reported is what
    /// is on the disk rather than what was handed to the write (L12).
    ///
    /// THE WHOLE FOLDER IS REPLACED, never written into (ovation#953). A run
    /// writing into the old folder would leave last run's PDFs beside a manifest
    /// that no longer lists them, among them a good copy of a PDF this run found
    /// damaged. And a run that fails part way leaves the previous export whole
    /// rather than half overwritten (L5). The new folder is removed on every path
    /// that does not swap it in.
    private func write(income: IncomeExport, expenses: ExpenseExport,
                       manifest: TaxExportManifest,
                       copies: [KeptPDFExport.Copy], now: Date) throws -> [String] {
        let parent = directory.deletingLastPathComponent()
        try fileManager.createDirectory(at: parent, withIntermediateDirectories: true)
        removeAbandonedFolders(in: parent, now: now)
        let staging = parent.appending(path: stagingPrefix + UUID().uuidString,
                                       directoryHint: .isDirectory)
        var swapped = false
        defer {
            if !swapped { try? fileManager.removeItem(at: staging) }
        }
        try fileManager.createDirectory(
            at: staging.appending(path: KeptPDFExport.folder, directoryHint: .isDirectory),
            withIntermediateDirectories: true)

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]

        var written: [String] = []
        for (name, data) in [(Self.incomeFilename, income.document.data),
                             (Self.expensesFilename, expenses.document.data)] {
            try writeAndReadBack(data, named: name, in: staging)
            written.append(name)
        }

        // Each copy is checked against the hash recorded when it was sent, by
        // the same verification the invoice history opens a PDF with.
        let copied = DocumentStore(root: staging, fileManager: fileManager)
        for copy in copies {
            try copy.bytes.write(to: staging.appending(path: copy.path), options: .atomic)
            let landed = DocumentReference(relativePath: copy.path, sha256: copy.reference.sha256,
                                           byteCount: copy.reference.byteCount)
            guard copied.verify(landed) == .verified else {
                throw ExportRunLogError.couldNotWrite(
                    "\(copy.path) does not hold the PDF that was sent")
            }
            written.append(copy.path)
        }

        try writeAndReadBack(try encoder.encode(manifest), named: Self.manifestFilename, in: staging)
        written.append(Self.manifestFilename)

        if fileManager.fileExists(atPath: directory.path) {
            _ = try fileManager.replaceItemAt(directory, withItemAt: staging)
        } else {
            try fileManager.moveItem(at: staging, to: directory)
        }
        swapped = true
        return written
    }

    /// What every folder a run writes into before the swap is called, beside the
    /// export folder.
    private var stagingPrefix: String { ".\(directory.lastPathComponent) being written " }

    /// How long a folder being written may go untouched before it is taken to be
    /// left by a run that ended without finishing. A run writes for seconds, so an
    /// hour is far past any live one, including one in a second running copy.
    static let abandonedAfter: TimeInterval = 3_600

    /// Removes folders interrupted runs left behind. Never the export folder
    /// itself, and never one changed within the last hour. A folder that cannot
    /// be removed is left; it holds up nothing.
    private func removeAbandonedFolders(in parent: URL, now: Date) {
        guard let names = try? fileManager.contentsOfDirectory(atPath: parent.path) else { return }
        for name in names where name.hasPrefix(stagingPrefix) {
            let url = parent.appending(path: name, directoryHint: .isDirectory)
            guard let changed = (try? fileManager.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date,
                  now.timeIntervalSince(changed) > Self.abandonedAfter else { continue }
            try? fileManager.removeItem(at: url)
        }
    }

    private func writeAndReadBack(_ data: Data, named name: String, in folder: URL) throws {
        let url = folder.appendingPathComponent(name)
        try data.write(to: url, options: .atomic)
        guard let readBack = fileManager.contents(atPath: url.path),
              DocumentStore.hash(of: readBack) == DocumentStore.hash(of: data) else {
            throw ExportRunLogError.couldNotWrite("\(name) does not hold what was written to it")
        }
    }
}
