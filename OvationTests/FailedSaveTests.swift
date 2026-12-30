import Foundation
import SwiftData
import Testing

/// A store whose saves fail as a full disk would, for the cases of every writer's
/// suite that prove a failed save leaves the store as it was.
enum FailingSaves {

    struct DiskFull: Error {}

    /// Runs `write` while every save on `container` fails, and expects it to throw
    /// that failure.
    static func failing(isolation: isolated (any Actor)? = #isolation,
                        _ container: ModelContainer, _ write: () async throws -> Void,
                        sourceLocation: SourceLocation = #_sourceLocation) async {
        SaveStandIns.set({ _ in throw DiskFull() }, for: container)
        defer { SaveStandIns.set(nil, for: container) }
        await #expect(throws: DiskFull.self, sourceLocation: sourceLocation) { try await write() }
    }

    /// A save of something unrelated on the same store, which would carry anything a
    /// failed write left behind.
    static func saveSomethingElse(in container: ModelContainer) throws {
        try container.saveUndoingOnFailure { context in
            context.insert(Client(name: "A later client", taxStatus: .notExempt))
            return {}
        }
    }
}

/// Every writer's failed save leaves the store as it was, a delete included.
///
/// EACH CASE MAKES ONE WRITE FAIL, THEN SAVES SOMETHING ELSE ON THE SAME STORE, and
/// only then reads the store back. A failed save whose changes were merely left
/// unsaved reads as correct until the next save stores them, so a case that read
/// straight after the failure would pass on exactly the defect it is here for.
///
/// THE FAILURE IS THE STORE'S OWN SAVE, stood in for through `SaveStandIns`, so the
/// path that runs is the writer's real one up to the moment the disk refuses it.
@MainActor
struct FailedSaveTests {

    private static let noon = Date(timeIntervalSince1970: 1_794_531_600)
    private static let rate = Money(dollars: 250)

    private static func day(_ key: String) throws -> BusinessDate {
        try #require(BusinessCalendar.day(forKey: key))
    }

    private static func failing(_ container: ModelContainer, _ write: () async throws -> Void,
                                sourceLocation: SourceLocation = #_sourceLocation) async {
        await FailingSaves.failing(container, write, sourceLocation: sourceLocation)
    }

    private static func saveSomethingElse(in container: ModelContainer) throws {
        try FailingSaves.saveSomethingElse(in: container)
    }

    /// What the store holds, as text a case compares before and after: every
    /// invoice, shoot, line, service type and client, the later client aside.
    private static func snapshot(of container: ModelContainer) throws -> [String] {
        let context = ModelContext(container)
        let invoices = try context.fetch(FetchDescriptor<Invoice>()).map { invoice in
            "invoice \(invoice.id) \(invoice.kind) dated \(invoice.invoiceDate?.dayKey ?? "none")"
                + " due \(invoice.dueDate?.dayKey ?? "none") discount \(String(describing: invoice.discount))"
                + " sent \(String(describing: invoice.sentStatus)) for \(invoice.client?.name ?? "nobody")"
                + " looked for \(String(describing: invoice.lastLookedForTheSendAt))"
        }
        let shoots = try context.fetch(FetchDescriptor<Shoot>()).map { shoot in
            "shoot \(shoot.id) on \(shoot.day?.dayKey ?? "none") from \(String(describing: shoot.shotFrom))"
                + " until \(String(describing: shoot.shotUntil))"
        }
        let lines = try context.fetch(FetchDescriptor<LineItem>()).map { line in
            "line \(String(describing: line.persistentModelID)) on \(line.invoice?.id.uuidString ?? "nothing")"
        }
        let types = try context.fetch(FetchDescriptor<ServiceType>()).map { "service type \($0.name)" }
        let clients = try context.fetch(FetchDescriptor<Client>())
            .filter { $0.name != "A later client" }
            .map { client in
                "client \(client.id) terms \(String(describing: client.paymentTermDays))"
                    + " shared \(String(describing: client.sharedAddressAcknowledgedFor)) tax \(client.taxStatus)"
            }
        return (invoices + shoots + lines + types + clients).sorted()
    }

    private static let attempt = SentStatus.attempting(SendAttempt(
        destination: ["office@cedarhill.example"], copied: [], wasRedirected: false,
        renderSHA256: "abc", startedAt: noon, document: nil))

    /// A store holding something for every write here to change.
    struct World {
        let container: ModelContainer
        let client: PersistentIdentifier
        /// A draft due on 26 November, with one shoot on the 12th, an hourly line for
        /// it and a flat line for prints.
        let draft: PersistentIdentifier
        let shoot: PersistentIdentifier
        /// The flat line, which may be removed.
        let line: PersistentIdentifier
        let serviceType: PersistentIdentifier
        /// An invoice numbered 1126 whose send is unsettled.
        let unsettled: PersistentIdentifier
        /// A draft made from scratch with no client and nothing on it.
        let blank: PersistentIdentifier
    }

    private static func world() async throws -> World {
        let container = try OvationSchema.container(inMemory: true)
        let context = ModelContext(container)
        let client = Client(name: "Cedar Hill Youth Orchestra", taxStatus: .neverRecorded)
        client.setEmail("office@cedarhill.example")
        context.insert(client)
        func invoice() throws -> Invoice {
            let invoice = Invoice(client: client, kind: .photography, invoiceDate: try day("2026-11-12"),
                                  hourlyRate: rate, taxRate: .newYorkCity, createdOn: nil)
            invoice.dueDate = try day("2026-11-26")
            context.insert(invoice)
            return invoice
        }
        let draft = try invoice()
        let shoot = Shoot(name: "Autumn Evensong", when: .dayOnly(try day("2026-11-12")), venue: "St Anne's")
        draft.add(shoot)
        draft.add(LineItem.hourly(hours: Hours(whole: 2), at: rate, describedAs: "Photography", for: shoot))
        let line = LineItem.flat(Money(dollars: 100), describedAs: "Prints")
        draft.add(line)
        let unsettled = try invoice()
        unsettled.number = 1_126
        unsettled.recordSendState(attempt)
        let type = ServiceType(name: "Rush turnaround", role: .ordinary, defaultUnitAmount: Money(dollars: 150))
        context.insert(type)
        try context.save()
        let blank = try await FromScratchDrafter(modelContainer: container)
            .draft(for: nil, workDay: try day("2026-11-10"), at: rate, on: .stamping(noon))
        return World(container: container, client: client.persistentModelID, draft: draft.persistentModelID,
                     shoot: shoot.persistentModelID, line: line.persistentModelID,
                     serviceType: type.persistentModelID, unsettled: unsettled.persistentModelID, blank: blank)
    }

    /// One write, made the way the screen or the background job behind it makes it.
    enum Write: String, CaseIterable, Sendable, CustomTestStringConvertible {
        case dueDate, discount, addLine, removeLine, shootStart, shootEnd, shootDay
        case paymentTerm, sharedAddress, taxStatus, newServiceType
        case settleSend, lostSendFound, recordLook
        case draftFromScratch, draftChange, leaveBlankDraft, discardBlankDrafts

        var testDescription: String { rawValue }

        func make(in world: World) async throws {
            let container = world.container
            switch self {
            case .dueDate:
                try await InvoiceDueDateWriter(modelContainer: container)
                    .setDueDate(try FailedSaveTests.day("2026-12-12"), on: world.draft)
            case .discount:
                try await InvoiceDiscountWriter(modelContainer: container)
                    .setDiscount(try #require(Discount(percentBasisPoints: 1_000)), on: world.draft)
            case .addLine:
                try await InvoiceLineWriter(modelContainer: container)
                    .addLine(ofType: world.serviceType, amount: Money(dollars: 150), to: world.draft, on: .stamping(FailedSaveTests.noon))
            case .removeLine:
                try await InvoiceLineWriter(modelContainer: container).removeLine(world.line, on: .stamping(FailedSaveTests.noon))
            case .shootStart:
                try await ShootTimesWriter(modelContainer: container).setStart(ClockTime("19:00"), on: world.shoot, on: .stamping(FailedSaveTests.noon))
            case .shootEnd:
                try await ShootTimesWriter(modelContainer: container).setEnd(ClockTime("21:00"), on: world.shoot, on: .stamping(FailedSaveTests.noon))
            case .shootDay:
                try await ShootTimesWriter(modelContainer: container)
                    .moveShoot(world.shoot, to: try FailedSaveTests.day("2026-11-19"), on: .stamping(FailedSaveTests.noon))
            case .paymentTerm:
                try await ClientStandingWriter(modelContainer: container)
                    .setPaymentTerm(try #require(PaymentTerms.all.first), on: world.client)
            case .sharedAddress:
                try await ClientStandingWriter(modelContainer: container)
                    .acknowledgeSharedAddress(on: world.client, day: .stamping(FailedSaveTests.noon))
            case .taxStatus:
                try await ClientTaxStatusWriter(modelContainer: container).setTaxStatus(.exempt, on: world.client)
            case .newServiceType:
                _ = try await ServiceTypeWriter(modelContainer: container).create(named: "Album design", usualAmount: nil)
            case .settleSend:
                try await SendSettler(modelContainer: container).markNotSent(world.unsettled)
            case .lostSendFound:
                let recorder = SentFolderRecorder(modelContainer: container)
                let lost = try #require(try await recorder.lostSendsToCheck().first)
                _ = try await recorder.settleSend(lost, foundAt: FailedSaveTests.noon, gmailMessageID: "m1", now: FailedSaveTests.noon)
            case .recordLook:
                let recorder = SentFolderRecorder(modelContainer: container)
                let lost = try await recorder.lostSendsToCheck()
                try #require(!lost.isEmpty)
                try await recorder.recordLooks(foundNothing: lost, couldNotTell: [], at: FailedSaveTests.noon)
            case .draftFromScratch:
                _ = try await FromScratchDrafter(modelContainer: container)
                    .draft(for: world.client, workDay: nil, at: FailedSaveTests.rate,
                           on: .stamping(FailedSaveTests.noon))
            case .draftChange:
                try await FromScratchDrafter(modelContainer: container).apply(.workDay(.stamping(FailedSaveTests.noon)), to: world.blank)
            case .leaveBlankDraft:
                _ = try await FromScratchDrafter(modelContainer: container).leave(world.blank)
            case .discardBlankDrafts:
                _ = try await FromScratchDrafter(modelContainer: container).discardDraftsLeftBlank()
            }
        }
    }

    // MARK: every write

    @Test("a write whose save failed leaves the store as it was, after the next save too",
          arguments: Write.allCases)
    func afailedWriteIsNotLeftBehind(_ write: Write) async throws {
        let world = try await Self.world()
        let before = try Self.snapshot(of: world.container)

        await Self.failing(world.container) { try await write.make(in: world) }
        try Self.saveSomethingElse(in: world.container)

        #expect(try Self.snapshot(of: world.container) == before)
    }

    /// EACH CASE ABOVE IS ONLY A PROOF IF THE SAME WRITE CHANGES THE STORE when its save
    /// goes through: a write that changed nothing would leave it as it was either way.
    @Test("each of those writes changes the store when its save goes through", arguments: Write.allCases)
    func eachWriteChangesTheStore(_ write: Write) async throws {
        let world = try await Self.world()
        let before = try Self.snapshot(of: world.container)

        try await write.make(in: world)

        #expect(try Self.snapshot(of: world.container) != before)
    }

    @Test("the default service types seeded by a failed save are not stored by the next save")
    func afailedSeedIsNotLeftBehind() async throws {
        let container = try OvationSchema.container(inMemory: true)

        await Self.failing(container) {
            _ = try ServiceTypeSeed.seedIfEmpty(container)
        }
        try Self.saveSomethingElse(in: container)

        #expect(try ModelContext(container).fetch(FetchDescriptor<ServiceType>()).isEmpty)
        #expect(try ServiceTypeSeed.seedIfEmpty(container) > 0, "a seed that writes nothing proves nothing here")
    }

    @Test("a store seeded earlier keeps its service types as they were when topping them up could not be saved")
    func afailedTopUpIsNotLeftBehind() async throws {
        let container = try OvationSchema.container(inMemory: true)
        try ServiceTypeSeedTests.asSeededBefore(container.mainContext)
        func types() throws -> [String] {
            try ModelContext(container).fetch(FetchDescriptor<ServiceType>()).map { "\($0.name), \($0.role)" }.sorted()
        }
        let before = try types()

        await Self.failing(container) {
            _ = try ServiceTypeSeed.seedIfEmpty(container)
        }
        try Self.saveSomethingElse(in: container)

        #expect(try types() == before)
        #expect(try ServiceTypeSeed.seedIfEmpty(container) == 4, "a top up that writes nothing proves nothing here")
    }
}
