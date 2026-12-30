import Foundation
import SwiftData
import Testing

/// ovation#158. The runner that joins the three parts of the export together and
/// is the only one of them that touches a disk.
///
/// TWO THINGS ARE ASSERTED HERE THAT NOTHING ELSE CAN BE. That a run which cannot
/// be reconciled writes NOTHING, because a short CSV looks exactly like an answer
/// and no file is a question somebody asks. And that a record is written on every
/// exit path, which is what lets the staleness notice tell a crash from a month
/// nobody ran anything (L514).
struct YearEndExportTests {

    private static let now = Date(timeIntervalSince1970: 1_800_000_000)

    // MARK: a good run

    @Test("a complete run writes both files and the manifest, and says which")
    func agoodRunWritesEverything() throws {
        let world = try World()
        let invoice = world.invoice(dayKey: "2026-03-01", sent: true, number: 1)
        let expense = world.expense(dayKey: "2026-04-01", amount: Money(dollars: 20))

        let outcome = world.export().run(range: .calendarYear(2026), now: Self.now) {
            YearEndExport.StoreContents(invoices: [invoice], expenses: [expense],
                                        payments: [], refunds: [])
        }

        #expect(outcome == .wrote(files: ["income.csv", "expenses.csv", "manifest.json"]))
        for name in ["income.csv", "expenses.csv", "manifest.json"] {
            #expect(FileManager.default.fileExists(atPath: world.file(name).path),
                    Comment(rawValue: "\(name) is not on disk"))
        }
    }

    @Test("what is on the disk is what the export built, read back rather than assumed")
    func thefilesHoldTheRows() throws {
        // A write that returned without error is not a file that holds the rows,
        // and this is the last moment anything could notice (L12).
        let world = try World()
        let invoice = world.invoice(dayKey: "2026-03-01", sent: true, number: 77)

        _ = world.export().run(range: .calendarYear(2026), now: Self.now) {
            YearEndExport.StoreContents(invoices: [invoice], expenses: [],
                                        payments: [], refunds: [])
        }

        let text = try String(contentsOf: world.file("income.csv"), encoding: .utf8)
        #expect(text.contains("Invoice number"))
        #expect(text.contains("77"))
        let manifest = try JSONDecoder().decode(
            TaxExportManifest.self, from: Data(contentsOf: world.file("manifest.json")))
        #expect(manifest.incomeRows == 1)
        #expect(manifest.dateRule == TaxExport.dateRuleInForce)
    }

    @Test("the run record says it finished, and names the files it actually wrote")
    func therecordNamesTheFiles() throws {
        let world = try World()
        let invoice = world.invoice(dayKey: "2026-03-01", sent: true, number: 1)

        _ = world.export().run(range: .calendarYear(2026), now: Self.now) {
            YearEndExport.StoreContents(invoices: [invoice], expenses: [],
                                        payments: [], refunds: [])
        }

        let (runs, _) = try world.log().load()
        #expect(runs.count == 2, "one when it started and one when it finished")
        #expect(runs.first?.outcome == .started)
        #expect(runs.last?.outcome == .finished)
        #expect(runs.last?.filesWritten == ["income.csv", "expenses.csv", "manifest.json"])
        #expect(runs.last?.manifest?.incomeRows == 1)
    }

    @Test("a finished run clears the staleness clock, which is what the record is for")
    func agoodRunClearsTheClock() throws {
        // The end to end statement: running an export makes the notice go away.
        // Without this, every part could be correct and the feature still do
        // nothing for the person it exists for (L3).
        let world = try World()
        let invoice = world.invoice(dayKey: "2026-03-01", sent: true, number: 1)

        _ = world.export().run(range: .calendarYear(2026), now: Self.now) {
            YearEndExport.StoreContents(invoices: [invoice], expenses: [],
                                        payments: [], refunds: [])
        }

        let (runs, _) = try world.log().load()
        #expect(ExportRunLog.notices(from: runs, now: Self.now,
                                     storeHasEverHeldSomethingToExport: true).isEmpty)
    }

    // MARK: a run that cannot be reconciled writes nothing

    @Test("a reconciliation finding REFUSES the run, and no file is written")
    func arefusedRunWritesNothing() throws {
        // The store holds an invoice the export was never given, so the file
        // would be short by one. It totals against its own parts perfectly, which
        // is exactly why a short file is worse than no file.
        let world = try World()
        let seen = world.invoice(dayKey: "2026-03-01", sent: true, number: 1)
        let unseen = world.invoice(dayKey: "2026-05-01", sent: true, number: 2)

        let outcome = world.export().run(range: .calendarYear(2026), now: Self.now) {
            // A reader that returns the whole store, while the DOCUMENTS below
            // are built from it: the finding comes from the invoice the export
            // itself cannot see, staged here as a short document.
            YearEndExport.StoreContents(invoices: [seen, unseen], expenses: [],
                                        payments: [], refunds: [],
                                        couldNotBeFullyRead: ["invoices": 1])
        }

        guard case .refused(let findings) = outcome else {
            Issue.record("a run that could not be reconciled returned \(outcome)")
            return
        }
        #expect(!findings.isEmpty)
        for name in ["income.csv", "expenses.csv", "manifest.json"] {
            #expect(!FileManager.default.fileExists(atPath: world.file(name).path),
                    Comment(rawValue: "\(name) was written by a refused run"))
        }
    }

    @Test("a refused run STILL writes its record, and does not clear the clock")
    func arefusedRunIsRecorded() throws {
        let world = try World()
        let invoice = world.invoice(dayKey: "2026-03-01", sent: true, number: 1)

        _ = world.export().run(range: .calendarYear(2026), now: Self.now) {
            YearEndExport.StoreContents(invoices: [invoice], expenses: [],
                                        payments: [], refunds: [],
                                        couldNotBeFullyRead: ["invoices": 3])
        }

        let (runs, _) = try world.log().load()
        #expect(runs.count == 2)
        #expect(runs.last?.outcome == .failed)
        #expect(runs.last?.failure?.contains("refused") == true)
        #expect(runs.last?.filesWritten.isEmpty == true)
        // There is no export anybody can read, so the clock stands.
        #expect(!ExportRunLog.notices(from: runs, now: Self.now,
                                      storeHasEverHeldSomethingToExport: true).isEmpty)
    }

    @Test("the refused run's record still carries the manifest, so the findings are dateable")
    func arefusedRunKeepsItsManifest() throws {
        let world = try World()
        let invoice = world.invoice(dayKey: "2026-03-01", sent: true, number: 1)

        _ = world.export().run(range: .calendarYear(2026), now: Self.now) {
            YearEndExport.StoreContents(invoices: [invoice], expenses: [],
                                        payments: [], refunds: [],
                                        couldNotBeFullyRead: ["invoices": 3])
        }

        let (runs, _) = try world.log().load()
        #expect(runs.last?.manifest?.findings == 1)
    }

    // MARK: a store that cannot be read

    @Test("a read that throws FAILS the run rather than exporting what it could reach")
    func afailedReadIsNotAPartialExport() throws {
        let world = try World()

        let outcome = world.export().run(range: .calendarYear(2026), now: Self.now) {
            throw ExportRunLogError.couldNotRead("the store is locked")
        }

        guard case .failed(let reason) = outcome else {
            Issue.record("a failed read returned \(outcome)")
            return
        }
        #expect(reason.contains("could not be read"))
        #expect(!FileManager.default.fileExists(atPath: world.file("income.csv").path))
    }

    @Test("a run that threw still leaves a closing record, which is what the defer is for")
    func afailedRunIsStillRecorded() throws {
        let world = try World()

        _ = world.export().run(range: .calendarYear(2026), now: Self.now) {
            throw ExportRunLogError.couldNotRead("the store is locked")
        }

        let (runs, _) = try world.log().load()
        #expect(runs.count == 2)
        #expect(runs.last?.outcome == .failed)
        #expect(runs.last?.finishedAt != nil)
    }

    @Test("a directory that cannot be written FAILS, and says so")
    func anunwritableDirectoryFails() throws {
        // The failure path the whole `defer` exists for, reached without damaging
        // anything: a path whose parent is a FILE cannot be made into a directory.
        let world = try World()
        let blocked = world.directory.appending(path: "a-file/exports")
        try Data("x".utf8).write(to: world.directory.appending(path: "a-file"))
        let export = YearEndExport(directory: blocked, log: world.log(), documents: world.documents)

        let outcome = export.run(range: .calendarYear(2026), now: Self.now) {
            YearEndExport.StoreContents(invoices: [], expenses: [], payments: [], refunds: [])
        }

        guard case .failed(let reason) = outcome else {
            Issue.record("an unwritable directory returned \(outcome)")
            return
        }
        #expect(reason.contains("could not be written"))
        let (runs, _) = try world.log().load()
        #expect(runs.last?.outcome == .failed)
    }

    @Test("files written and a record that could not be written is its OWN answer")
    func awriteThatCouldNotBeRecordedSaysSo() throws {
        // The staleness notice reads the record, so an export that ran and was
        // not recorded leaves that notice standing for ever with nothing saying
        // why, and running it again does not clear it. Reported as a plain
        // success it would be the one thing Dan could act on, invisible (L11).
        let world = try World()
        try Data("x".utf8).write(to: world.directory.appending(path: "blocked"))
        let export = YearEndExport(
            directory: world.exportDirectory,
            log: ExportRunLog(url: world.directory.appending(path: "blocked/runs.jsonl")),
            documents: world.documents)

        let outcome = export.run(range: .calendarYear(2026), now: Self.now) {
            YearEndExport.StoreContents(invoices: [], expenses: [], payments: [], refunds: [])
        }

        guard case .wroteButTheRunWasNotRecorded(let files, let reason, _) = outcome else {
            Issue.record("an unwritable run record returned \(outcome)")
            return
        }
        #expect(files == ["income.csv", "expenses.csv", "manifest.json"])
        #expect(reason.contains("run record"))
        // And the files really are there: this is not a failure dressed up.
        #expect(FileManager.default.fileExists(atPath: world.file("income.csv").path))
    }

    // MARK: an export with nothing in it is still an export

    @Test("an empty range writes both files, with their headers and no rows")
    func anemptyRangeStillWritesFiles() throws {
        // A zero row export is a legitimate answer and ovation#64 says so out
        // loud. What it must not do is produce nothing, because a missing file
        // and a failed write look the same on disk (L98).
        let world = try World()

        let outcome = world.export().run(range: .calendarYear(2026), now: Self.now) {
            YearEndExport.StoreContents(invoices: [], expenses: [], payments: [], refunds: [])
        }

        #expect(outcome == .wrote(files: ["income.csv", "expenses.csv", "manifest.json"]))
        let text = try String(contentsOf: world.file("income.csv"), encoding: .utf8)
        #expect(text.contains("Invoice number"))

        let (runs, _) = try world.log().load()
        #expect(ExportRunLog.notices(from: runs, now: Self.now,
                                     storeHasEverHeldSomethingToExport: true)
                == [.foundNothing(firstDayKey: "2026-01-01", lastDayKey: "2026-12-31")])
    }

    // MARK: every kept PDF (ovation#953)

    @Test("two same day reminders get two names, a damaged kept PDF is left out and named, and the folder reads back")
    func keptPDFsReadBack() throws {
        // R8: a PDF a client got from Ovation reopens exactly, so the copy in the
        // export is read back and must hash to what was recorded at the send.
        let world = try World()
        let invoice = world.invoice(dayKey: "2026-03-01", sent: true, number: 7)
        let first = try world.keep("first send")
        let morning = try world.keep("morning reminder")
        let afternoon = try world.keep("afternoon reminder")
        let damaged = try world.keep("copy")
        world.message(.invoice, on: invoice, at: "2026-03-01", hour: 9, minute: 15, document: first)
        world.message(.reminder, on: invoice, at: "2026-03-04", hour: 10, minute: 0, document: morning)
        world.message(.reminder, on: invoice, at: "2026-03-04", hour: 15, minute: 30, document: afternoon)
        world.message(.copy, on: invoice, at: "2026-03-05", hour: 11, minute: 5, document: damaged)
        try world.damage(damaged)

        let outcome = world.export().run(range: .calendarYear(2026), now: Self.now) {
            YearEndExport.StoreContents(invoices: [invoice], expenses: [], payments: [], refunds: [])
        }

        let names = [
            "Invoice 7 2026-03-01 09.15 invoice.pdf",
            "Invoice 7 2026-03-04 10.00 reminder.pdf",
            "Invoice 7 2026-03-04 15.30 reminder.pdf",
        ]
        let leftOut = KeptPDFLeftOut(invoiceNumber: 7, kind: .copy,
                                     sentAt: world.instant("2026-03-05", hour: 11, minute: 5),
                                     verdict: .mismatch)
        #expect(outcome == .wrote(files: ["income.csv", "expenses.csv"]
                                    + names.map { "pdfs/\($0)" } + ["manifest.json"],
                                  pdfsLeftOut: [leftOut]))

        let onDisk = try FileManager.default.contentsOfDirectory(atPath: world.file("pdfs").path).sorted()
        #expect(onDisk == names)
        for (name, kept) in zip(names, [first, morning, afternoon]) {
            let bytes = try Data(contentsOf: world.file("pdfs/\(name)"))
            #expect(DocumentStore.hash(of: bytes) == kept.sha256, Comment(rawValue: name))
        }

        let manifest = try world.manifest()
        let listed = try #require(manifest.pdfs)
        #expect(listed.count == 4)
        #expect(listed.map(\.file) == names.map { "pdfs/\($0)" } + [nil])
        #expect(listed.map(\.sha256) == [first, morning, afternoon, damaged].map(\.sha256))
        #expect(listed.map(\.invoiceNumber) == [7, 7, 7, 7])
        #expect(listed.map(\.kind) == ["invoice", "reminder", "reminder", "copy"])
        #expect(listed.prefix(3).allSatisfy { $0.note == nil })
        #expect(listed.last?.note == InvoiceHistory.refusal(for: .mismatch))
    }

    @Test("two messages in the same minute still get two names")
    func sameMinuteNamesAreDistinct() throws {
        let world = try World()
        let invoice = world.invoice(dayKey: "2026-03-01", sent: true, number: 8)
        let one = try world.keep("one")
        let two = try world.keep("two")
        world.message(.reminder, on: invoice, at: "2026-03-04", hour: 10, minute: 0, document: one)
        world.message(.reminder, on: invoice, at: "2026-03-04", hour: 10, minute: 0, second: 40, document: two)

        _ = world.export().run(range: .calendarYear(2026), now: Self.now) {
            YearEndExport.StoreContents(invoices: [invoice], expenses: [], payments: [], refunds: [])
        }

        let onDisk = try FileManager.default.contentsOfDirectory(atPath: world.file("pdfs").path).sorted()
        #expect(onDisk == ["Invoice 8 2026-03-04 10.00 reminder 2.pdf",
                           "Invoice 8 2026-03-04 10.00 reminder.pdf"])
    }

    @Test("a missing kept PDF holds up nothing: both CSVs are written exactly as before and the manifest names it")
    func amissingPDFHoldsUpNothing() throws {
        // Dan, 2026-12-13: a missing or damaged kept PDF never holds up income.csv.
        let world = try World()
        let invoice = world.invoice(dayKey: "2026-03-01", sent: true, number: 9)
        let expense = world.expense(dayKey: "2026-04-01", amount: Money(dollars: 20))
        let gone = try world.keep("first send")
        world.message(.invoice, on: invoice, at: "2026-03-01", hour: 9, minute: 0, document: gone)
        try FileManager.default.removeItem(at: try #require(world.documents.url(for: gone)))

        let outcome = world.export().run(range: .calendarYear(2026), now: Self.now) {
            YearEndExport.StoreContents(invoices: [invoice], expenses: [expense],
                                        payments: [], refunds: [])
        }

        #expect(outcome == .wrote(
            files: ["income.csv", "expenses.csv", "manifest.json"],
            pdfsLeftOut: [KeptPDFLeftOut(invoiceNumber: 9, kind: .invoice,
                                         sentAt: world.instant("2026-03-01", hour: 9, minute: 0),
                                         verdict: .absent)]))
        // THE TWO CSVS ARE THE PRIMARY SUCCESS MEASURE, so they are byte for byte
        // the documents TaxExport builds, PDFs or no PDFs.
        let range = TaxExportRange.calendarYear(2026)
        #expect(try Data(contentsOf: world.file("income.csv"))
                == TaxExport.income(from: [invoice], in: range).document.data)
        #expect(try Data(contentsOf: world.file("expenses.csv"))
                == TaxExport.expenses(from: [expense], in: range).document.data)
        let listed = try #require(try world.manifest().pdfs)
        #expect(listed.count == 1)
        #expect(listed.first?.file == nil)
        #expect(listed.first?.sha256 == gone.sha256)
        #expect(listed.first?.note == InvoiceHistory.refusal(for: .absent))
        let (runs, _) = try world.log().load()
        #expect(runs.last?.outcome == .finished)
    }

    @Test("a message sent before version 11 is listed as keeping no PDF, and is not a fault")
    func amessageFromBeforeVersion11() throws {
        let world = try World()
        let invoice = world.invoice(dayKey: "2026-03-01", sent: true, number: 10)
        world.message(.invoice, on: invoice, at: "2026-03-01", hour: 9, minute: 0, document: nil)

        let outcome = world.export().run(range: .calendarYear(2026), now: Self.now) {
            YearEndExport.StoreContents(invoices: [invoice], expenses: [], payments: [], refunds: [])
        }

        #expect(outcome == .wrote(files: ["income.csv", "expenses.csv", "manifest.json"]))
        let listed = try #require(try world.manifest().pdfs)
        #expect(listed.count == 1)
        #expect(listed.first?.file == nil)
        #expect(listed.first?.sha256 == nil)
        #expect(listed.first?.note == "No PDF kept, sent before this version")
        #expect(try FileManager.default.contentsOfDirectory(atPath: world.file("pdfs").path).isEmpty)
    }

    @Test("an invoice outside the range brings none of its PDFs")
    func onlyInvoicesInRange() throws {
        let world = try World()
        let inside = world.invoice(dayKey: "2026-03-01", sent: true, number: 11)
        let outside = world.invoice(dayKey: "2025-12-01", sent: true, number: 12)
        world.message(.invoice, on: inside, at: "2026-03-01", hour: 9, minute: 0, document: try world.keep("in"))
        world.message(.invoice, on: outside, at: "2025-12-01", hour: 9, minute: 0, document: try world.keep("out"))

        _ = world.export().run(range: .calendarYear(2026), now: Self.now) {
            YearEndExport.StoreContents(invoices: [inside, outside], expenses: [],
                                        payments: [], refunds: [])
        }

        #expect(try FileManager.default.contentsOfDirectory(atPath: world.file("pdfs").path)
                == ["Invoice 11 2026-03-01 09.00 invoice.pdf"])
    }

    @Test("the new folder replaces the old one only after it verified, and a failed check leaves the old one whole")
    func theSwapWaitsForVerification() throws {
        let world = try World()
        try FileManager.default.createDirectory(at: world.file("pdfs"), withIntermediateDirectories: true)
        try Data("last year's income".utf8).write(to: world.file("income.csv"))
        try Data("stale".utf8).write(to: world.file("pdfs/Invoice 1 2025-01-01 09.00 invoice.pdf"))
        let invoice = world.invoice(dayKey: "2026-03-01", sent: true, number: 13)
        world.message(.invoice, on: invoice, at: "2026-03-01", hour: 9, minute: 0, document: try world.keep("p"))

        // A read back that does not match what was written fails the run.
        let corrupting = YearEndExport(directory: world.exportDirectory, log: world.log(),
                                       documents: world.documents,
                                       fileManager: CorruptingReadBack(corrupting: "income.csv"))
        let failed = corrupting.run(range: .calendarYear(2026), now: Self.now) {
            YearEndExport.StoreContents(invoices: [invoice], expenses: [], payments: [], refunds: [])
        }

        guard case .failed(let reason) = failed else {
            Issue.record("a read back that did not match returned \(failed)")
            return
        }
        #expect(reason.contains("income.csv"))
        #expect(try String(contentsOf: world.file("income.csv"), encoding: .utf8) == "last year's income")
        #expect(FileManager.default.fileExists(atPath: world.file("pdfs/Invoice 1 2025-01-01 09.00 invoice.pdf").path))
        #expect(try world.siblingsOfTheExportFolder() == ["exports"], "the folder being written was left behind")
        // The record of a write that failed claims no PDF copy, since none landed.
        let (runs, _) = try world.log().load()
        #expect(runs.last?.outcome == .failed)
        #expect(runs.last?.manifest?.pdfs == nil)

        // A run that verifies replaces the whole folder, so nothing stale survives
        // beside a manifest that does not list it.
        _ = world.export().run(range: .calendarYear(2026), now: Self.now) {
            YearEndExport.StoreContents(invoices: [invoice], expenses: [], payments: [], refunds: [])
        }
        #expect(try FileManager.default.contentsOfDirectory(atPath: world.file("pdfs").path)
                == ["Invoice 13 2026-03-01 09.00 invoice.pdf"])
        #expect(try String(contentsOf: world.file("income.csv"), encoding: .utf8).contains("13"))
        #expect(try world.siblingsOfTheExportFolder() == ["exports"])
    }

    @Test("a finished run's record lists the PDFs it wrote")
    func theRecordListsThePDFs() throws {
        let world = try World()
        let invoice = world.invoice(dayKey: "2026-03-01", sent: true, number: 14)
        world.message(.invoice, on: invoice, at: "2026-03-01", hour: 9, minute: 0, document: try world.keep("r"))

        _ = world.export().run(range: .calendarYear(2026), now: Self.now) {
            YearEndExport.StoreContents(invoices: [invoice], expenses: [], payments: [], refunds: [])
        }

        let (runs, _) = try world.log().load()
        #expect(runs.last?.manifest?.pdfs?.map(\.file) == ["pdfs/Invoice 14 2026-03-01 09.00 invoice.pdf"])
    }

    @Test("a folder an interrupted run left behind is removed once it is an hour old, and a newer one is left alone")
    func aLeftoverFolderIsRemoved() throws {
        let world = try World()
        let old = world.directory.appending(path: ".exports being written OLD", directoryHint: .isDirectory)
        let recent = world.directory.appending(path: ".exports being written RECENT", directoryHint: .isDirectory)
        for folder in [old, recent] {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try Data("partial".utf8).write(to: folder.appending(path: "income.csv"))
        }
        try FileManager.default.setAttributes([.modificationDate: Self.now.addingTimeInterval(-3_601)],
                                              ofItemAtPath: old.path)
        try FileManager.default.setAttributes([.modificationDate: Self.now.addingTimeInterval(-60)],
                                              ofItemAtPath: recent.path)

        _ = world.export().run(range: .calendarYear(2026), now: Self.now) {
            YearEndExport.StoreContents(invoices: [], expenses: [], payments: [], refunds: [])
        }

        #expect(try world.siblingsOfTheExportFolder() == [".exports being written RECENT", "exports"])
    }

    // MARK: privacy

    @Test("the outcome and the record carry no client name, though the file does")
    func nothingButTheFileCarriesAName() throws {
        // docs/PRIVACY-FLOOR.md. The CSV necessarily holds names; the outcome and
        // the run record are what reach a log, a terminal or a transcript (L222).
        let world = try World()
        let invoice = world.invoice(dayKey: "2026-03-01", sent: true, number: 1,
                                    clientNamed: "Ashgrove Chamber Players")

        let outcome = world.export().run(range: .calendarYear(2026), now: Self.now) {
            YearEndExport.StoreContents(invoices: [invoice], expenses: [],
                                        payments: [], refunds: [])
        }

        #expect(!"\(outcome)".contains("Ashgrove"))
        let recordText = try String(contentsOf: world.logURL, encoding: .utf8)
        #expect(!recordText.contains("Ashgrove"))
        let csv = try String(contentsOf: world.file("income.csv"), encoding: .utf8)
        #expect(csv.contains("Ashgrove"), "and the file itself DOES, which is the point")
    }

    // MARK: the isolation floor

    @Test("a disposable launch is refused the live export folder")
    func adisposableLaunchIsRefused() {
        #expect(YearEndExport.liveExportDirectory(appSupport: URL(fileURLWithPath: "/tmp"),
                                                  isDebugBuild: true,
                                                  isDisposableLaunch: true) == nil)
    }

    @Test("and a real launch is given one beside the store, not the backup folder")
    func areal_launchGetsAFolder() throws {
        let url = try #require(YearEndExport.liveExportDirectory(
            appSupport: URL(fileURLWithPath: "/tmp"), isDebugBuild: true,
            isDisposableLaunch: false))
        #expect(url.lastPathComponent == "exports")
        #expect(url.path.contains("Ovation-Debug"))
    }

    @Test("the floor names the export folder as BUILT now")
    func thefloorHasBeenExtended() {
        let entry = LiveDataFloor.entries.first { $0.name == "liveExportDirectory" }
        #expect(entry?.resolve != nil)
        #expect(entry?.issue == nil)
    }

    // MARK: reading the store

    @Test("a read of the store returns what another context saved, and none of what it has not")
    func areadSeesSavedRowsOnly() throws {
        let world = try World()
        world.invoice(dayKey: "2026-03-01", sent: true, number: 1)
        world.expense(dayKey: "2026-04-01", amount: Money(dollars: 20))
        try world.context.save()
        world.expense(dayKey: "2026-04-02", amount: Money(dollars: 35))

        let read = try YearEndExport.StoreContents.read(world.context.container)

        #expect(read.invoices.map(\.number) == [1])
        #expect(read.expenses.map(\.amount) == [Money(dollars: 20)])
        #expect(read.payments.isEmpty)
        #expect(read.refunds.isEmpty)
    }

    // MARK: fixtures

    private final class World {
        let directory: URL
        let context: ModelContext

        init() throws {
            directory = URL.temporaryDirectory
                .appending(path: "ovation-runner-\(UUID().uuidString)", directoryHint: .isDirectory)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            context = ModelContext(try OvationSchema.container(inMemory: true))
        }

        var exportDirectory: URL { directory.appending(path: "exports", directoryHint: .isDirectory) }
        var logURL: URL { directory.appending(path: ExportRunLog.filename) }

        func file(_ name: String) -> URL { exportDirectory.appendingPathComponent(name) }
        func log() -> ExportRunLog { ExportRunLog(url: logURL) }
        func export() -> YearEndExport {
            YearEndExport(directory: exportDirectory, log: log(), documents: documents)
        }

        @discardableResult
        func invoice(dayKey: String, sent: Bool, number: Int64,
                     clientNamed name: String = "A fictional ensemble") -> Invoice {
            let instant = BusinessCalendar.startOfDay(forDayKey: dayKey)!
            let client = Client(name: name, taxStatus: .notExempt)
            context.insert(client)
            let invoice = Invoice(client: client, kind: .photography,
                                  invoiceDate: .stamping(instant),
                                  hourlyRate: Money(dollars: 100), taxRate: .newYorkCity, createdOn: nil)
            context.insert(invoice)
            invoice.number = number
            invoice.add(LineItem.flat(Money(dollars: 100), describedAs: "Photography"))
            if sent {
                invoice.recordSendState(.sent(route: .ovationSentIt,
                                           at: Date(timeIntervalSince1970: 1_780_000_000)))
            }
            return invoice
        }

        @discardableResult
        func expense(dayKey: String, amount: Money) -> Expense {
            let instant = BusinessCalendar.startOfDay(forDayKey: dayKey)!
            let expense = Expense(amount: amount, incurredOn: .stamping(instant),
                                  receipt: .noneRecorded)
            expense.category = .gear
            context.insert(expense)
            return expense
        }

        // MARK: kept PDFs

        var documents: DocumentStore {
            DocumentStore(root: directory.appending(path: "documents", directoryHint: .isDirectory))
        }

        /// Keeps a PDF the way a send does, and hands back its reference.
        func keep(_ text: String) throws -> DocumentReference {
            try documents.store(Data("%PDF-1.4 \(text)".utf8), extension: "pdf")
        }

        /// Changes a kept PDF's bytes under its recorded hash.
        func damage(_ reference: DocumentReference) throws {
            let url = try #require(documents.url(for: reference))
            try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: url.path)
            try Data("%PDF-1.4 something else".utf8).write(to: url)
        }

        func instant(_ dayKey: String, hour: Int, minute: Int, second: Int = 0) -> Date {
            BusinessCalendar.startOfDay(forDayKey: dayKey)!
                .addingTimeInterval(TimeInterval(hour * 3600 + minute * 60 + second))
        }

        /// A message Gmail accepted, recorded against the invoice as the sender does.
        func message(_ kind: SentMessageKind, on invoice: Invoice, at dayKey: String,
                     hour: Int, minute: Int, second: Int = 0, document: DocumentReference?) {
            let message = SentMessage(kind: kind, recipients: ["booker@example.com"], copied: [],
                                      sentAt: instant(dayKey, hour: hour, minute: minute, second: second),
                                      subject: "Invoice", gmailThreadID: nil, messageID: nil, gmailMessageID: nil,
                                      document: document, figures: nil)
            context.insert(message)
            message.invoice = invoice
        }

        func manifest() throws -> TaxExportManifest {
            try JSONDecoder().decode(TaxExportManifest.self,
                                     from: Data(contentsOf: file(YearEndExport.manifestFilename)))
        }

        /// What sits beside the export folder, hidden entries included, so a
        /// folder left half written is seen.
        func siblingsOfTheExportFolder() throws -> [String] {
            try FileManager.default.contentsOfDirectory(atPath: directory.path)
                .filter { $0 != "documents" && $0 != ExportRunLog.filename }
                .sorted()
        }
    }

    /// Hands back different bytes when one named file is read back, as a disk
    /// that lost the write would.
    private final class CorruptingReadBack: FileManager, @unchecked Sendable {
        let name: String
        init(corrupting name: String) {
            self.name = name
            super.init()
        }
        override func contents(atPath path: String) -> Data? {
            guard (path as NSString).lastPathComponent == name else { return super.contents(atPath: path) }
            return Data("not what was written".utf8)
        }
    }
}
