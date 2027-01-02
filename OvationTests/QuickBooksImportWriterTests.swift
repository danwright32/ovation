import Foundation
import SwiftData
import Testing

/// ovation#68, ovation#69 and ovation#71. The QuickBooks import's store write: each
/// invoice the three exports agree about is written under the number QuickBooks
/// issued, with its lines and the payments QuickBooks recorded against it, keyed
/// on the rows it came from and stamped with the run that wrote it.
///
/// EVERY CASE RUNS IN AN IN MEMORY STORE (`QuickBooksImportFixture.store`), so no
/// case can reach Dan's own (L2).
struct QuickBooksImportWriterTests {

    private typealias Fixture = QuickBooksImportFixture
    private typealias Spec = QuickBooksImportFixture.Spec
    private typealias Line = QuickBooksImportFixture.Line

    private static func day(_ key: String) throws -> BusinessDate {
        try #require(BusinessCalendar.day(forKey: key))
    }

    // MARK: what is written

    @Test("an invoice the exports agree about is written under the number QuickBooks issued, with its lines")
    func anAgreedInvoiceIsWritten() async throws {
        let container = try Fixture.store()
        let run = Fixture.run([Spec(number: "1041", lines: [
            Line(description: "Imaginary gala", quantity: "2.50", price: "250.00", cents: 62_500),
            Line(description: "Rush delivery", cents: 15_000),
        ])])

        let write = try await Fixture.write(run, into: container)

        #expect(write.written == [6])
        let invoice = try #require(try Fixture.invoices(in: container).first)
        #expect(invoice.number == 1_041)
        #expect(invoice.client?.name == "Fictive Quartet")
        #expect(invoice.kind == .notRecorded, "PRD 2b: an import never asserts what the money was for")
        #expect(invoice.invoiceDate == (try Self.day("2026-01-19")))
        #expect(invoice.dueDate == (try Self.day("2026-02-18")))
        #expect(invoice.createdOn == nil, "QuickBooks never said when it was created (L192)")
        #expect(invoice.orderedLineItems.map(\.summary) == ["Imaginary gala", "Rush delivery"])
        #expect(invoice.orderedLineItems.map(\.hours) == [Hours(hundredths: 250), nil])
        #expect(invoice.orderedLineItems.map(\.amount) == [Money(cents: 62_500), Money(cents: 15_000)])
        #expect(invoice.total == .priced(Money(cents: 77_500)), "Ovation's own arithmetic arrives at QuickBooks' total")
    }

    @Test("an imported invoice was billed in QuickBooks on its own date, and Ovation says so")
    func animportedInvoiceIsBilledInQuickBooks() async throws {
        let container = try Fixture.store()
        try await Fixture.write(Fixture.run([Spec(number: "1041")]), into: container)

        let invoice = try #require(try Fixture.invoices(in: container).first)
        let day = try Self.day("2026-01-19")
        #expect(invoice.sentStatus == .sent(route: .billedInQuickBooks, at: day.instant))
        #expect(invoice.taxStatusWhenSent == .exempt, "it went out under the status it was charged under")
        let history = InvoiceHistory(invoice, readOn: .inTheFixturesYear)
        #expect(history.entries.first { $0.id == "sent" }?.more == "billed in QuickBooks")
    }

    @Test("the payments QuickBooks recorded come with the invoice, recorded with no method")
    func paymentsComeWithTheInvoice() async throws {
        let container = try Fixture.store()
        try await Fixture.write(Fixture.run([
            Spec(number: "1041", lines: [Line(cents: 40_000)], paidCents: 15_000),
            Spec(number: "1042", client: "Fictive Quartet", lines: [Line(cents: 20_000)], paidCents: 0),
        ]), into: container)

        let invoices = try Fixture.invoices(in: container)
        #expect(invoices.map(\.amountPaid) == [Money(cents: 15_000), .zero])
        #expect(invoices.map(\.paymentState) == [.partlyPaid, .unpaid])
        let payment = try #require(try Fixture.payments(in: container).first)
        #expect(try Fixture.payments(in: container).count == 1)
        #expect(payment.method == .notRecorded, "QuickBooks exports the account, never the method")
        #expect(payment.receivedOn == (try Self.day("2026-01-25")))
        #expect(!payment.isWaitingToClear, "an imported payment must never wait on Dan to confirm it")
        #expect(payment.allocations.first?.source == .recordedWithThePayment)
        let paid = try #require(invoices.first)
        #expect(InvoiceHistory(paid, readOn: .inTheFixturesYear).entries.first(where: \.isPayment)?.more == "$150.00 by a method not recorded")
    }

    // MARK: the key and the batch (ovation#68, ovation#69)

    @Test("every row an import writes carries its key and the run that wrote it")
    func everyRowCarriesItsKeyAndBatch() async throws {
        let container = try Fixture.store()
        let run = Fixture.run([Spec(number: "1041", paidCents: 4_000)])
        let batch = UUID()
        try await Fixture.write(run, into: container, batch: batch)

        let candidate = try #require(run.candidates().first)
        let invoice = try #require(try Fixture.invoices(in: container).first)
        #expect(invoice.importKey == candidate.key.value)
        #expect(invoice.importBatchID == batch)
        let payment = try #require(try Fixture.payments(in: container).first)
        #expect(payment.importKey == candidate.payments.first?.key.value)
        #expect(payment.importBatchID == batch)
        #expect(payment.allocations.map(\.importBatchID) == [batch])
        // THE STATE A REVERT COMPARES AGAINST is recorded in the same save.
        #expect(ImportedState.matches(invoice.importedFingerprint, invoice))
        #expect(ImportedState.matches(payment.importedFingerprint, payment))
    }

    @Test("an invoice's key covers every row it came from, in every file")
    func theKeyCoversEveryContributingRow() throws {
        let run = Fixture.run([Spec(number: "1041", paidCents: 4_000)])
        let candidate = try #require(run.candidates().first)
        let sources = [
            QuickBooksImportKey.Source(fileSHA256: run.invoiceList.fileSHA256, row: candidate.invoice.row,
                                       rawRowSHA256: candidate.invoice.rawRowSHA256),
        ] + candidate.lines.map {
            QuickBooksImportKey.Source(fileSHA256: run.salesLines.fileSHA256, row: $0.row, rawRowSHA256: $0.rawRowSHA256)
        } + candidate.payments.map {
            QuickBooksImportKey.Source(fileSHA256: run.invoicesAndPayments.fileSHA256, row: $0.row.row,
                                       rawRowSHA256: $0.row.rawRowSHA256)
        }
        #expect(candidate.key == QuickBooksImportKey(sources: sources))
        #expect(candidate.payments.first?.key == QuickBooksImportKey(sources: [sources[2]]))
    }

    @Test("two payments written alike under two clients are two payments, and the second still comes in later")
    func identicalPaymentRowsAreTwoPayments() async throws {
        // REVIEW OF 1e824ef (L186): the same date and amount under two clients is the
        // same text twice. The second client is missing on the first run, added, and
        // the second run must write its invoice and its payment, not refuse the
        // payment as one an earlier batch already wrote.
        let container = try Fixture.store()
        let run = Fixture.run([Spec(number: "1041"), Spec(number: "1042", client: "Twin Ensemble")])
        let candidates = run.candidates()
        #expect(Set(candidates.flatMap(\.payments).map(\.key)).count == 2, "two payments, one key")

        let first = try await Fixture.write(run, into: container)
        #expect(first.refused == [.init(invoiceRow: 7, reason: .clientNotInOvation)])
        let context = ModelContext(container)
        context.insert(Client(name: "Twin Ensemble", taxStatus: .exempt))
        try context.save()

        let second = try await Fixture.write(run, into: container)

        #expect(second.written == [7])
        #expect(second.alreadyImported == [6])
        #expect(try Fixture.payments(in: container).count == 2)
    }

    @Test("the same import run twice writes nothing the second time, and says each was already imported")
    func aSecondRunWritesNothing() async throws {
        // Assume it runs twice (L33): an interrupted import started again must not
        // double every invoice.
        let container = try Fixture.store()
        let run = Fixture.run([Spec(number: "1041", paidCents: 4_000), Spec(number: "1042")])
        try await Fixture.write(run, into: container)

        let again = try await Fixture.write(run, into: container)

        #expect(again.written.isEmpty)
        #expect(again.alreadyImported == [6, 7])
        #expect(again.refused.isEmpty, "already imported is its own outcome, never a refusal")
        #expect(try Fixture.invoices(in: container).count == 2)
        #expect(try Fixture.payments(in: container).count == 2)
    }

    @Test("a corrected importer is a new key, and still cannot put a second invoice on a number")
    func aCorrectedImporterCannotDoubleAnInvoice() async throws {
        let container = try Fixture.store()
        let run = Fixture.run([Spec(number: "1041")])
        try await Fixture.write(run, into: container, version: 1)

        let corrected = try await Fixture.write(run, into: container, version: 2)

        #expect(corrected.alreadyImported.isEmpty, "a corrected importer is a different key (L121)")
        #expect(corrected.refused == [.init(invoiceRow: 6, reason: .numberAlreadyHeld(number: 1_041))])
        #expect(try Fixture.invoices(in: container).count == 1)
    }

    @Test("an invoice carrying payments imported before names the earliest ledger row, whatever order they are listed in")
    func arepeatedPaymentNamesTheEarliestRow() async throws {
        let container = try Fixture.store()
        let candidates = Fixture.run([Spec(number: "1041"), Spec(number: "1042"), Spec(number: "1043")]).candidates()
        let earlier = try #require(candidates.first { $0.invoice.number == 1_041 }?.payments.first)
        let later = try #require(candidates.first { $0.invoice.number == 1_042 }?.payments.first)
        let third = try #require(candidates.first { $0.invoice.number == 1_043 })
        #expect(earlier.row.row < later.row.row)
        let allocator = InvoiceNumberAllocator(modelContainer: container)
        let first = try await allocator.importInvoices(candidates.filter { $0.invoice.number != 1_043 }, batch: UUID())
        #expect(first.written.count == 2)
        let carrying = QuickBooksImportCandidate(key: third.key, invoice: third.invoice, lines: third.lines,
                                                 taxStatusBilled: third.taxStatusBilled, payments: [later, earlier])

        let write = try await allocator.importInvoices([carrying], batch: UUID())

        #expect(write.refused == [.init(invoiceRow: third.invoice.row,
                                        reason: .paymentAlreadyImported(ledgerRow: earlier.row.row))])
    }

    // MARK: a number already held (ovation#71)

    @Test("an import refuses a number Ovation already issued, and writes nothing for that invoice")
    func animportCannotTakeAnAllocatedNumber() async throws {
        // Plan 1.10's seen to fail: allocate 1130, then import a row carrying 1130.
        let container = try Fixture.store()
        let allocator = InvoiceNumberAllocator(modelContainer: container)
        var allocated: Int64 = 0
        while allocated < 1_130 { allocated = try await allocator.allocate(to: try Self.newDraft(in: container)) }

        let write = try await Fixture.write(Fixture.run([Spec(number: "1130", paidCents: 4_000), Spec(number: "1131")]),
                                            into: container)

        #expect(write.refused == [.init(invoiceRow: 6, reason: .numberAlreadyHeld(number: 1_130))])
        #expect(write.written == [7], "the other invoice is not held up by its neighbour's refusal")
        let numbers = try Fixture.invoices(in: container).compactMap(\.number)
        #expect(numbers.filter { $0 == 1_130 }.count == 1, "no two invoices share a number")
        let payments = try Fixture.payments(in: container)
        #expect(payments.flatMap(\.allocations).compactMap(\.invoice?.number) == [1_131],
                "the refused invoice's payment came in anyway")
    }

    @Test("and the allocator never takes a number an import brought in")
    func theallocatorSkipsAnImportedNumber() async throws {
        let container = try Fixture.store()
        try await Fixture.write(Fixture.run([Spec(number: "1123")]), into: container)

        let allocated = try await InvoiceNumberAllocator(modelContainer: container)
            .allocate(to: try Self.newDraft(in: container))

        #expect(allocated == 1_124, "it went above the imported one rather than onto it")
    }

    @Test("a number at or below zero is refused, because no invoice carries one")
    func anumberMustBeReal() async throws {
        let container = try Fixture.store()
        let write = try await Fixture.write(Fixture.run([Spec(number: "0")]), into: container)
        #expect(write.refused == [.init(invoiceRow: 6, reason: .numberIsNotPositive)])
        #expect(try Fixture.invoices(in: container).isEmpty)
    }

    // MARK: what else refuses an invoice

    @Test("a client Ovation does not hold, or holds twice under one name, refuses the invoice by name")
    func theclientMustResolveToOne() async throws {
        let container = try Fixture.store(clients: [("Fictive Quartet", .exempt),
                                                    ("Twin Ensemble", .exempt), ("Twin Ensemble", .exempt)])
        let write = try await Fixture.write(Fixture.run([
            Spec(number: "1041", client: "Imaginary Opera"),
            Spec(number: "1042", client: "Twin Ensemble"),
            Spec(number: "1043"),
        ]), into: container)

        #expect(write.refused == [.init(invoiceRow: 6, reason: .clientNotInOvation),
                                  .init(invoiceRow: 7, reason: .clientNameHeldBySeveral(count: 2))])
        #expect(write.written == [8])
    }

    @Test("an invoice Ovation would total differently is refused, and leaves nothing behind")
    func aDifferentTotalIsRefused() async throws {
        let container = try Fixture.store()
        let read = try #require(Fixture.run([Spec(number: "1041", paidCents: 4_000)]).candidates().first)
        let misread = QuickBooksImportCandidate(key: read.key, invoice: read.invoice, lines: read.lines,
                                                taxStatusBilled: .notExempt, payments: read.payments)
        let write = try await InvoiceNumberAllocator(modelContainer: container)
            .importInvoices([misread], batch: UUID())
        #expect(write.taxedUnlikeTheClient.isEmpty, "an invoice that was refused keeps no tax to name")

        guard case .totalDiffers(let ovation, let quickBooks)? = write.refused.first?.reason else {
            Issue.record("expected a total refusal, got \(write.refused)")
            return
        }
        #expect(quickBooks == Money(cents: 10_000))
        #expect(try #require(ovation.price) > quickBooks)
        #expect(try Fixture.invoices(in: container).isEmpty)
        #expect(try ModelContext(container).fetch(FetchDescriptor<LineItem>()).isEmpty, "its lines were left behind")
        #expect(try Fixture.payments(in: container).isEmpty)
    }

    @Test("a taxed invoice comes in at the QuickBooks total, with the tax Ovation works out")
    func aTaxedInvoiceIsWritten() async throws {
        let container = try Fixture.store(clients: [("Fictive Quartet", .notExempt)])

        let write = try await Fixture.write(Fixture.run([
            Spec(number: "1041", lines: [Line(cents: 6_000), Line(cents: 4_000)], taxCents: 888),
        ]), into: container)

        #expect(write.written == [6])
        #expect(write.taxedUnlikeTheClient.isEmpty)
        let invoice = try #require(try Fixture.invoices(in: container).first)
        #expect(invoice.tax == .priced(Money(cents: 888)))
        #expect(invoice.total == .priced(Money(cents: 10_888)))
        #expect(invoice.taxStatusWhenSent == .notExempt)
        #expect(invoice.paymentState == .paid)
    }

    @Test("each invoice keeps the tax it was billed with, whatever its client is marked now, and each mismatch is named")
    func theInvoiceKeepsTheTaxItWasBilledWith() async throws {
        let container = try Fixture.store(clients: [
            ("Fictive Quartet", .notExempt), ("Imaginary Opera", .exempt),
            ("Twin Ensemble", .neverRecorded), ("Invented Choir", .exempt),
        ])
        let write = try await Fixture.write(Fixture.run([
            Spec(number: "1041"),
            Spec(number: "1042", client: "Imaginary Opera", taxCents: 888),
            Spec(number: "1043", client: "Twin Ensemble"),
            Spec(number: "1044", client: "Invented Choir"),
        ]), into: container)

        #expect(write.written == [6, 7, 8, 9])
        #expect(write.refused.isEmpty)
        #expect(write.taxedUnlikeTheClient == [
            .init(invoiceRow: 6, billedUnder: .exempt, clientNow: .notExempt),
            .init(invoiceRow: 7, billedUnder: .notExempt, clientNow: .exempt),
            .init(invoiceRow: 8, billedUnder: .exempt, clientNow: .neverRecorded),
        ])
        let billed: [InvoiceAmount] = [10_000, 10_888, 10_000, 10_000].map { .priced(Money(cents: $0)) }
        #expect(try Fixture.invoices(in: container).map(\.total) == billed)

        let context = ModelContext(container)
        for client in try context.fetch(FetchDescriptor<Client>()) {
            client.taxStatus = client.taxStatus == .exempt ? .notExempt : .exempt
        }
        try context.save()
        #expect(try Fixture.invoices(in: container).map(\.total) == billed, "a later correction re-drew what was billed")
    }

    @Test("an invoice whose figures say nothing about tax takes its client's status, and is not named as a mismatch")
    func aZeroInvoiceTakesItsClientsStatus() async throws {
        let container = try Fixture.store(clients: [("Fictive Quartet", .notExempt)])
        let write = try await Fixture.write(Fixture.run([Spec(number: "1041", lines: [Line(cents: 0)])]),
                                            into: container)

        #expect(write.written == [6])
        #expect(write.taxedUnlikeTheClient.isEmpty)
        #expect(try Fixture.invoices(in: container).map(\.taxStatusWhenSent) == [.notExempt])
    }

    @Test("a second run over invoices whose tax and client disagree writes nothing twice")
    func aSecondRunOverTaxedInvoicesWritesNothing() async throws {
        let container = try Fixture.store()
        let run = Fixture.run([Spec(number: "1041", taxCents: 888), Spec(number: "1042")])
        #expect(try await Fixture.write(run, into: container).written == [6, 7])

        let again = try await Fixture.write(run, into: container)

        #expect(again.written.isEmpty)
        #expect(again.alreadyImported == [6, 7])
        #expect(again.taxedUnlikeTheClient.isEmpty)
        #expect(try Fixture.invoices(in: container).count == 2)
        #expect(try Fixture.payments(in: container).count == 2)
    }

    @Test("an invoice due before its own date comes in as the file gives it, and Edit and resend can give it a new due date")
    func anInvoiceDueBeforeItsDateComesIn() async throws {
        let container = try Fixture.store()
        let write = try await Fixture.write(Fixture.run([Spec(number: "1041", date: "1/19/2026", due: "1/18/2026")]),
                                            into: container)
        #expect(write.written == [6])
        let invoice = try #require(try Fixture.invoices(in: container).first)
        #expect(invoice.invoiceDate == (try Self.day("2026-01-19")))
        #expect(invoice.dueDate == (try Self.day("2026-01-18")))

        let corrector = InvoiceCorrector(modelContainer: container)
        let today = try Self.day("2026-03-02")
        let due = try Self.day("2026-02-18")
        try await corrector.make(.open, on: invoice.persistentModelID, day: today)
        try await corrector.make(.dueDate(due), on: invoice.persistentModelID, day: today)
        #expect(try Fixture.invoices(in: container).first?.correction?.charges.dueDate == due)
    }

    @Test("what was written is read back from the store, not from what the writer held")
    func theWriteIsReadBack() async throws {
        let container = try Fixture.store()
        let batch = UUID()
        let write = try await Fixture.write(Fixture.run([Spec(number: "1041"), Spec(number: "1042")]),
                                            into: container, batch: batch)
        let stored = try ModelContext(container).fetch(FetchDescriptor<Invoice>())
            .filter { $0.importBatchID == batch }
        #expect(stored.count == write.written.count)
        #expect(write.batch == batch)
    }

    @Test("a write the store does not read back in full says which batch it was, so it can be found and reverted")
    func aShortReadBackNamesItsBatch() async throws {
        // REVIEW OF 3e4df93: the save has already committed when the read back
        // disagrees, so a failure that did not say which batch wrote the rows left
        // them in the store with nothing to find them by but a re-run that would
        // call them already imported (L12).
        let container = try Fixture.store()
        let allocator = InvoiceNumberAllocator(modelContainer: container)
        let batch = UUID()
        await allocator.setAfterImportSave {
            // Something removes one written invoice between the save and the read
            // back, which is what a store that did not keep the whole save looks like.
            let context = ModelContext(container)
            if let one = try? context.fetch(FetchDescriptor<Invoice>()).first(where: { $0.number == 1_042 }) {
                context.delete(one)
                try? context.save()
            }
        }

        await #expect(throws: QuickBooksImportWriteFailure.readBackDisagreed(batch: batch, wrote: 2, found: 1)) {
            _ = try await allocator.importInvoices(Fixture.run([Spec(number: "1041"), Spec(number: "1042")]).candidates(),
                                                   batch: batch)
        }
        #expect(try Fixture.invoices(in: container).allSatisfy { $0.importBatchID == batch },
                "what did land carries the batch the failure names")
    }

    // MARK: helpers

    private static func newDraft(in container: ModelContainer) throws -> PersistentIdentifier {
        let context = ModelContext(container)
        let draft = Invoice(client: nil, kind: .fromABooking, invoiceDate: try day("2026-03-02"),
                            hourlyRate: Money(dollars: 250), taxRate: .newYorkCity, createdOn: nil)
        context.insert(draft)
        try context.save()
        return draft.persistentModelID
    }
}
