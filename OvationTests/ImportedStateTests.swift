import Foundation
import SwiftData
import Testing

/// ovation#70. The stamp an import records on each row it writes, which a revert
/// compares the row against to tell untouched from edited.
///
/// BOTH WAYS IT CAN BE WRONG FAIL TOWARDS REFUSING (review of 7c5bcda). A stamp
/// this build cannot recompute, and a recomputation that could not be made, are
/// each an answer nobody has, and an answer nobody has must never read as
/// "nothing changed", because that answer deletes the row (L42).
struct ImportedStateTests {

    private static func importedInvoice() throws -> Invoice {
        let client = Client(name: "Fictive Quartet", taxStatus: .exempt)
        let day = try #require(BusinessCalendar.day(forKey: "2026-01-19"))
        return Invoice.imported(number: 1_041,
                                key: QuickBooksImportKey(sources: [.init(fileSHA256: "f", row: 6, rawRowSHA256: "r")]),
                                batch: UUID(), client: client, invoiceDate: day, dueDate: day)
    }

    @Test("a row is compared under the version its stamp was written in")
    func astampIsReadUnderItsOwnVersion() throws {
        let invoice = try Self.importedInvoice()
        let stamp = try #require(ImportedState.fingerprint(of: invoice))
        #expect(stamp.hasPrefix("v1:"))
        #expect(ImportedState.matches(stamp, invoice))
        // The same digest claimed for a version this build has never written is not
        // something it can recompute, so it is never a match.
        let digest = stamp.dropFirst("v1:".count)
        #expect(!ImportedState.matches("v99:" + digest, invoice))
        #expect(!ImportedState.matches(String(digest), invoice), "a stamp with no version is not version 1")
    }

    @Test("a version this build knows is recomputed by that version's own rule, not the newest one")
    func eachVersionHasItsOwnRule() throws {
        let invoice = try Self.importedInvoice()
        #expect(ImportedState.fingerprint(of: invoice, version: 1) == ImportedState.fingerprint(of: invoice))
        #expect(ImportedState.fingerprint(of: invoice, version: 99) == nil)
    }

    @Test("a shoot changed on an imported invoice changes its stamp, its times and its name included")
    func ashootIsPartOfTheStamp() throws {
        // REVIEW OF 42fdc47: the stamp listed each shoot by its id alone, so a shoot
        // whose name, venue or times changed left the stamp matching, and a revert
        // would delete the change.
        let invoice = try Self.importedInvoice()
        let shoot = Shoot(name: "Imaginary gala", when: nil, venue: nil)
        invoice.shoots.append(shoot)
        let stamp = try #require(ImportedState.fingerprint(of: invoice))

        shoot.shotFrom = try #require(ClockTime(hour: 19, minute: 0))
        #expect(!ImportedState.matches(stamp, invoice), "a time typed on the shoot went unseen")
        shoot.shotFrom = nil
        #expect(ImportedState.matches(stamp, invoice))
        shoot.venue = "Fictive Hall"
        #expect(!ImportedState.matches(stamp, invoice), "a venue changed on the shoot went unseen")
    }

    /// What the stamp deliberately leaves out of each entity, each with its reason.
    /// EVERYTHING ELSE THE MODEL STORES MUST BE IN IT, and the list of what the model
    /// stores is read from the schema, never written here (review of 42fdc47, L41):
    /// a field added to a model later fails the case below until it is stamped or
    /// named here.
    private static let leftOut: [String: [String: String]] = [
        "Invoice": [
            "id": "its identity, which nothing edits",
            "importKey": "provenance, written once by the import",
            "importBatchID": "provenance, written once by the import",
            "importedFingerprint": "the stamp itself",
            "allocations": "a record of its own, which the revert names as a dependent",
            "refunds": "a record of its own, which the revert names as a dependent",
            "sentMessages": "a record of its own, which the revert names as a dependent",
            "correction": "a record of its own, which the revert names as a reason to leave the invoice",
            "unsentAnswers": "a record of its own, which the revert names as a reason to leave the invoice",
            "replacedBy": "set only on an invoice already closed, by a cancellation (`InvoiceCloser.redraft`) or by Draft again on a deleted draft (`DraftAgain.draftAgain`), which the stamped closure already shows",
            "replaces": "set only on a draft Ovation made, through its inverse (`InvoiceCloser.redraft`, `DraftAgain.draftAgain`), which no import stamps",
            "notSentIsDansAnswer": "false as imported, true only while sentStatus is the not sent Mark unsent wrote (`Invoice.recordDansAnswerNotSent`), which no stamped sentStatus is, and ended by any later send state (`Invoice.recordSendState`), so the stamp no longer matches while the answer stands, whichever writer moved it (the second case below)",
            "chargesOfTheSend": "a record of its own, kept only while Ovation sends the invoice for the first time, which moves the stamped sentStatus and which an imported invoice, already sent, never does",
            "lastLookedForTheSendAt": "nil as imported, dated only by the hourly look for a first send that is lost (`Invoice.recordLookForTheSend`), which no imported invoice is, and cleared by any later send state (`Invoice.recordSendState`)",
            "lastLookCouldNotTell": "false as imported, written only with the time above, by the same look (`Invoice.recordLookForTheSend`), and cleared by any later send state (`Invoice.recordSendState`)",
            "itWas": "nil as imported, written only as a first send begins (`InvoiceSender.sendOnce`), which moves the stamped sentStatus and which an imported invoice, already sent, never does",
        ],
        "LineItem": ["invoice": "the invoice that owns it, which is the row being stamped"],
        "Shoot": [
            "invoice": "the invoice that owns it, which is the row being stamped",
            "bookedStartsAt": "written only on a shoot Ovation makes, by the booking drafter (`BookingDrafter.addBooked`) or a redraft copying one (`InvoiceCloser.redraft`), so never on a shoot an import stamps",
            "bookedEndsAt": "written only on a shoot Ovation makes, by the booking drafter (`BookingDrafter.addBooked`) or a redraft copying one (`InvoiceCloser.redraft`), so never on a shoot an import stamps",
        ],
        "Payment": [
            "id": "its identity, which nothing edits",
            "importKey": "provenance, written once by the import",
            "importBatchID": "provenance, written once by the import",
            "importedFingerprint": "the stamp itself",
            "allocations": "the batch's own are written with it; any other is named as a dependent",
            "refunds": "a record of its own, which the revert names as a dependent",
        ],
    ]

    @Test("the stamp covers every field the schema stores on an invoice, its lines, its shoots and a payment")
    func theStampCoversTheModel() throws {
        let invoice = try Self.importedInvoice()
        invoice.add(LineItem.flat(Money(dollars: 100), describedAs: "Imaginary gala"))
        invoice.shoots.append(Shoot(name: "Imaginary gala", when: nil, venue: nil))
        let payment = Payment.imported(key: QuickBooksImportKey(sources: [.init(fileSHA256: "f", row: 7, rawRowSHA256: "p")]),
                                       batch: UUID(), client: try #require(invoice.client),
                                       amount: Money(dollars: 100), receivedOn: try #require(invoice.invoiceDate))
        let covered = ImportedState.coverage(of: invoice, and: payment)
        let schema = Schema(OvationSchema.models)
        for name in ["Invoice", "LineItem", "Shoot", "Payment"] {
            let entity = try #require(schema.entities.first { $0.name == name }, "no \(name) in the schema")
            let stored = Set(entity.properties.map(\.name))
            #expect(stored.count > 3, "\(name): the schema listed \(stored.count) properties, so it is not being read")
            let excused = Set((Self.leftOut[name] ?? [:]).keys)
            let missing = stored.subtracting(covered[name] ?? []).subtracting(excused)
            #expect(missing.isEmpty, "\(name) stores fields the stamp does not cover: \(missing.sorted())")
            let stale = excused.subtracting(stored)
            #expect(stale.isEmpty, "\(name): left out but no longer stored: \(stale.sorted())")
        }
    }

    // MARK: who writes the fields left out (ovation#1121)

    /// The fields whose reason rests on who writes them. Each names its writers in
    /// backticks, `File.function`, and the scan reads them from there, so the
    /// reason and what the scan allows are one text.
    private static let writtenOnlyByTheirWriters: Set<String> = [
        "Invoice.replacedBy", "Invoice.replaces", "Invoice.notSentIsDansAnswer", "Invoice.lastLookedForTheSendAt",
        "Invoice.lastLookCouldNotTell", "Invoice.itWas", "Shoot.bookedStartsAt", "Shoot.bookedEndsAt",
    ]

    /// Each reason that names writers, as a claim. A relationship's claim covers
    /// its inverse too, read from the schema, since setting either end sets both.
    private static func writerClaims() throws -> [FieldWriterScan.Claim] {
        let entities = Schema(OvationSchema.models).entities
        var claims: [FieldWriterScan.Claim] = []
        for (entity, reasons) in Self.leftOut {
            for (field, reason) in reasons {
                let writers = FieldWriterScan.writersNamed(in: reason)
                guard !writers.isEmpty else { continue }
                var names: Set<String> = [field]
                let own = try #require(entities.first { $0.name == entity }, "no \(entity) in the schema")
                if let inverse = own.relationships.first(where: { $0.name == field })?.inverseName {
                    names.insert(inverse)
                }
                for other in entities {
                    for relationship in other.relationships
                    where relationship.destination == entity && relationship.inverseName == field {
                        names.insert(relationship.name)
                    }
                }
                claims.append(.init(entity: entity, field: field, names: names, writers: writers))
            }
        }
        return claims.sorted { ($0.entity, $0.field) < ($1.entity, $1.field) }
    }

    @Test("each field left out because of who writes it names its writers, and nothing else in the app writes it")
    func onlyTheNamedWritersWriteTheFieldsLeftOut() throws {
        let claims = try Self.writerClaims()
        #expect(Set(claims.map { "\($0.entity).\($0.field)" }) == Self.writtenOnlyByTheirWriters)
        let replaces = claims.first { $0.field == "replaces" }
        #expect(replaces?.names == ["replaces", "replacedBy"], "the inverse was not read from the schema")
        let problems = FieldWriterScan.problems(with: claims, in: try FieldWriterScan.appSources())
        #expect(problems.isEmpty, "\(problems.joined(separator: "\n"))")
    }

    @Test("a writer planted outside the named ones fails the scan for each field, naming its file and line")
    func aplantedWriterFailsTheScan() throws {
        let planted = """
        func plant(invoice: Invoice, draft: Invoice, shoot: Shoot) {
            invoice.replacedBy = draft
            draft.replaces = invoice
            shoot.bookedStartsAt = .now
            shoot.bookedEndsAt = .now
        }
        extension Invoice {
            func plantAnswer() { notSentIsDansAnswer = true }
            func plantLook() { lastLookedForTheSendAt = .now }
            func plantDoubt() { lastLookCouldNotTell = true }
            func plantItWas() { itWas = "a fantastic concert" }
        }
        """
        let sources = try FieldWriterScan.appSources() + [(name: "Import/PlantedWriter.swift", text: planted)]
        let problems = FieldWriterScan.problems(with: try Self.writerClaims(), in: sources)
        // `replacedBy` and `replaces` are one relationship, so each planted end
        // fails both claims.
        let expected = ["Invoice.notSentIsDansAnswer": [8], "Invoice.lastLookedForTheSendAt": [9],
                        "Invoice.lastLookCouldNotTell": [10], "Invoice.itWas": [11],
                        "Invoice.replacedBy": [2, 3], "Invoice.replaces": [2, 3],
                        "Shoot.bookedEndsAt": [5], "Shoot.bookedStartsAt": [4]]
        for (claim, lines) in expected {
            let named = problems.filter { $0.hasPrefix(claim + ":") }
            #expect(named.count == lines.count, "\(claim): \(named)")
            for line in lines {
                #expect(named.contains { $0.contains("Import/PlantedWriter.swift:\(line) ") }, "\(claim): \(named)")
            }
        }
        #expect(problems.count == 10, "\(problems.joined(separator: "\n"))")
    }

    @Test("a scan that finds no writer for a field fails rather than passing")
    func ascanFindingNoWriterFails() throws {
        let writers: Set<String> = ["Domain/InvoiceCloser.swift", "Booking/BookingDrafter.swift",
                                    "Booking/DraftAgain.swift", "Domain/Invoice.swift", "Mail/InvoiceSender.swift"]
        let sources = try FieldWriterScan.appSources().filter { !writers.contains($0.name) }
        let problems = FieldWriterScan.problems(with: try Self.writerClaims(), in: sources)
        for claim in Self.writtenOnlyByTheirWriters {
            #expect(problems.contains { $0.hasPrefix(claim + ": no direct write") }, "\(claim): \(problems)")
        }
    }

    @Test("an answer that could not be computed never agrees with anything, not even another one")
    func amissingAnswerNeverAgrees() {
        #expect(!ImportedState.agree(stored: nil, computed: nil))
        #expect(!ImportedState.agree(stored: "v1:abc", computed: nil))
        #expect(!ImportedState.agree(stored: nil, computed: "v1:abc"))
        #expect(ImportedState.agree(stored: "v1:abc", computed: "v1:abc"))
        #expect(!ImportedState.agree(stored: "v1:abc", computed: "v1:abd"))
    }

    // MARK: Dan's Mark unsent answer, which the stamp leaves out (ovation#1112)

    private static let noon = Date(timeIntervalSince1970: 1_794_531_600)

    private static func importedAlone() async throws -> (ModelContainer, UUID) {
        let container = try QuickBooksImportFixture.store()
        let batch = UUID()
        try await QuickBooksImportFixture.write(QuickBooksImportFixture.run([.init(number: "1041")]),
                                                into: container, batch: batch)
        return (container, batch)
    }

    private static func theInvoice(in container: ModelContainer) throws -> Invoice {
        try #require(try QuickBooksImportFixture.invoices(in: container).first)
    }

    @Test("Mark unsent and the Sent folder check leave an imported invoice as stamped, and a revert and reimport carry no answer")
    func markUnsentNeverReachesAnImportedInvoice() async throws {
        let (container, batch) = try await Self.importedAlone()
        let imported = try Self.theInvoice(in: container)
        let id = imported.persistentModelID
        let stamped = imported.sentStatus
        guard case .sent(route: .billedInQuickBooks, _) = stamped else {
            Issue.record("the import stamped \(stamped), not billed in QuickBooks, so these cases test another shape")
            return
        }

        await #expect(throws: SendSettleRefusal.invoiceWasSent) {
            try await SendSettler(modelContainer: container).markNotSent(id)
        }
        let recorder = SentFolderRecorder(modelContainer: container)
        #expect(try await recorder.lostSendsToCheck().isEmpty, "the hourly Gmail check reads an imported invoice")

        let after = try Self.theInvoice(in: container)
        #expect(after.sentStatus == stamped)
        #expect(!after.notSentIsDansAnswer)
        #expect(after.chargesOfTheSend == nil)
        #expect(after.lastLookedForTheSendAt == nil)
        #expect(!after.lastLookCouldNotTell)
        #expect(after.itWas == nil)
        #expect(ImportedState.matches(after.importedFingerprint, after))

        let outcome = try await InvoiceNumberAllocator(modelContainer: container)
            .revertImport(batch, takeVerifiedBackup: { URL(fileURLWithPath: "/nonexistent/backup-1112") })
        guard case .reverted(let invoices, _, _) = outcome else {
            Issue.record("expected the untouched batch to revert, got \(outcome)")
            return
        }
        #expect(invoices == 1)
        try await QuickBooksImportFixture.write(QuickBooksImportFixture.run([.init(number: "1041")]), into: container)
        let again = try Self.theInvoice(in: container)
        #expect(!again.notSentIsDansAnswer, "an invoice imported again came back carrying an answer it was never given")
        #expect(ImportedState.matches(again.importedFingerprint, again))
    }

    /// The second half of the reason the stamp leaves the answer out: were a later
    /// writer to take an imported invoice off sent, the answer still could not differ
    /// while the stamp matches.
    @Test("Dan's answer stands only while the stamped sent status has moved, and whatever moves it back ends the answer")
    func dansAnswerNeverStandsBehindAMatchingStamp() async throws {
        let (container, _) = try await Self.importedAlone()
        let context = ModelContext(container)
        let invoice = try #require(try context.fetch(FetchDescriptor<Invoice>()).first)
        let id = invoice.persistentModelID
        let stamped = invoice.sentStatus
        // Moves the invoice off sent as any writer might, so the stamp is seen to
        // catch the answer whichever writer made it possible.
        invoice.recordSendState(.couldNotDetermine(checkedAt: Self.noon))
        try context.save()
        try await SendSettler(modelContainer: container).markNotSent(id)

        let answered = try Self.theInvoice(in: container)
        #expect(answered.notSentIsDansAnswer)
        #expect(!ImportedState.matches(answered.importedFingerprint, answered),
                "Dan's answer stands while the stamp still matches, so a revert would delete it")

        let restoring = ModelContext(container)
        let back = try #require(try restoring.fetch(FetchDescriptor<Invoice>()).first)
        back.recordSendState(stamped)
        try restoring.save()

        let restored = try Self.theInvoice(in: container)
        #expect(ImportedState.matches(restored.importedFingerprint, restored))
        #expect(!restored.notSentIsDansAnswer,
                "the stamp matches again while Dan's answer still stands, so a revert would delete it")
    }

    // MARK: the writers of the other fields left out, driven (ovation#1121)

    /// Two imported invoices, 1041 paid in full and 1042 unpaid, after Cancel and
    /// redraft was pressed on each: the first is refused for its money, the second
    /// is canceled. Answers with the store and the draft the second press made.
    private static func cancelAndRedraftBothImported() async throws -> (ModelContainer, PersistentIdentifier) {
        let container = try QuickBooksImportFixture.store()
        try await QuickBooksImportFixture.write(
            QuickBooksImportFixture.run([.init(number: "1041"), .init(number: "1042", paidCents: 0)]), into: container)
        let imported = try QuickBooksImportFixture.invoices(in: container)
        let paid = try #require(imported.first { $0.number == 1_041 })
        let unpaid = try #require(imported.first { $0.number == 1_042 })
        #expect(ImportedState.matches(paid.importedFingerprint, paid))
        #expect(ImportedState.matches(unpaid.importedFingerprint, unpaid))

        let closer = InvoiceCloser(modelContainer: container)
        let day = BusinessDate.stamping(Self.noon)
        await #expect(throws: CancellationRefusal.self) {
            _ = try await closer.cancelAndRedraft(paid.persistentModelID, reason: "Imagined mistake", on: day, now: Self.noon)
        }
        let draft = try await closer.cancelAndRedraft(unpaid.persistentModelID, reason: "Imagined mistake",
                                                      on: day, now: Self.noon)
        return (container, draft)
    }

    @Test("a cancellation sets replacedBy on an imported invoice only as it cancels it, so the stamp no longer matches")
    func replacedByIsSetOnlyAsTheStampedClosureMoves() async throws {
        let (container, draftID) = try await Self.cancelAndRedraftBothImported()
        let invoices = try QuickBooksImportFixture.invoices(in: container)

        let refused = try #require(invoices.first { $0.number == 1_041 })
        #expect(refused.replacedBy == nil, "a refused cancellation linked a draft")
        #expect(ImportedState.matches(refused.importedFingerprint, refused))

        let canceled = try #require(invoices.first { $0.number == 1_042 })
        #expect(canceled.replacedBy?.persistentModelID == draftID)
        guard case .cancelled = canceled.closure else {
            Issue.record("the redraft left the imported invoice \(String(describing: canceled.closure)), not canceled")
            return
        }
        #expect(!ImportedState.matches(canceled.importedFingerprint, canceled),
                "replacedBy was set while the stamp still matches, so a revert would delete the redraft's link")
    }

    @Test("replaces is set only on the draft a redraft makes, which no import stamps, never on an imported invoice")
    func replacesIsSetOnlyOnADraftOvationMade() async throws {
        let (container, draftID) = try await Self.cancelAndRedraftBothImported()
        let invoices = try QuickBooksImportFixture.invoices(in: container)
        #expect(invoices.count == 3)

        for imported in invoices where imported.importKey != nil {
            #expect(imported.replaces == nil, "invoice \(String(describing: imported.number)) replaces another")
        }
        let draft = try #require(invoices.first { $0.persistentModelID == draftID })
        #expect(draft.replaces?.number == 1_042)
        #expect(draft.importKey == nil)
        #expect(draft.importedFingerprint == nil, "the draft carries an import stamp")
    }

    /// Downbeat's measured handoff record, the one `BookingDrafterTests` drafts from.
    private static func handoffFixture(_ file: StaticString = #filePath) -> URL {
        URL(fileURLWithPath: "\(file)").deletingLastPathComponent()
            .appending(path: "Fixtures/handoff-record-v3-2026-09-06.json")
    }

    @Test("the booking drafter and a redraft write booked times only on shoots they make, never on an imported invoice's")
    func bookedTimesAreWrittenOnlyOnShootsOvationMakes() async throws {
        let container = try QuickBooksImportFixture.store()
        try await QuickBooksImportFixture.write(
            QuickBooksImportFixture.run([.init(number: "1041", paidCents: 0)]), into: container)
        let imported = try Self.theInvoice(in: container)
        let importedID = imported.persistentModelID
        #expect(imported.shoots.isEmpty, "the import made a shoot, so these cases test another shape")

        guard case .read(let record) = HandoffRecord.read(try Data(contentsOf: Self.handoffFixture())) else {
            Issue.record("the handoff fixture did not read")
            return
        }
        let outcome = try await BookingDrafter(modelContainer: container)
            .draft(from: record, at: Pricing.standardHourlyRate,
                   on: BusinessDate.stamping(Self.noon), launchDay: try #require(LaunchDay(dayKey: "2026-09-01")))
        guard case .drafted(let draftedID) = outcome else {
            Issue.record("the booking was not drafted: \(outcome)")
            return
        }
        let redraftID = try await InvoiceCloser(modelContainer: container)
            .cancelAndRedraft(importedID, reason: "Imagined mistake", on: BusinessDate.stamping(Self.noon), now: Self.noon)

        let invoices = try QuickBooksImportFixture.invoices(in: container)
        let after = try #require(invoices.first { $0.persistentModelID == importedID })
        #expect(after.shoots.allSatisfy { $0.bookedStartsAt == nil && $0.bookedEndsAt == nil })

        let drafted = try #require(invoices.first { $0.persistentModelID == draftedID })
        #expect(drafted.shoots.contains { $0.bookedStartsAt != nil && $0.bookedEndsAt != nil },
                "the drafter wrote no booked times, so this case shows nothing")
        for made in [drafted, try #require(invoices.first { $0.persistentModelID == redraftID })] {
            #expect(made.importKey == nil)
            #expect(made.importedFingerprint == nil, "a shoot carrying booked times sits on a stamped invoice")
        }
    }
}
