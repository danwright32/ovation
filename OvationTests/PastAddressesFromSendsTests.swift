import Foundation
import SwiftData
import Testing

/// ovation#1054. Each client's past addresses filled, once, from the addresses its
/// sends went to, leaving out Dan's own sending address and his test addresses, and
/// each one filled marked as found from a send so a wrong one can be removed.
@MainActor
struct PastAddressesFromSendsTests {

    private static let noon = Date(timeIntervalSince1970: 1_794_531_600)
    nonisolated private static let mine: Set<String> = ["dan@studio.example", "second@elsewhere.example"]

    private static func store() throws -> ModelContext {
        ModelContext(try OvationSchema.container(inMemory: true))
    }

    /// An invoice for `client` sent once to each list of recipients, in order, an
    /// hour apart, the first at `start`.
    @discardableResult
    private static func invoice(for client: Client, sentTo sends: [[String]], from start: Date = noon,
                                in context: ModelContext) -> Invoice {
        let invoice = Invoice(client: client, kind: .photography, invoiceDate: .stamping(noon),
                              hourlyRate: Money(dollars: 250), taxRate: .newYorkCity, createdOn: nil)
        context.insert(invoice)
        for (hour, recipients) in sends.enumerated() {
            let at = start.addingTimeInterval(Double(hour) * 3_600)
            let message = SentMessage(kind: .invoice, recipients: recipients, copied: [], sentAt: at, subject: "Invoice",
                                      gmailThreadID: nil, messageID: nil, gmailMessageID: nil, document: nil, figures: nil)
            context.insert(message)
            message.invoice = invoice
        }
        if !sends.isEmpty { invoice.recordSendState(.sent(route: .ovationSentIt, at: noon)) }
        return invoice
    }

    private static func client(_ email: String, in context: ModelContext) -> Client {
        let client = Client(name: "Drayton Wind Ensemble", taxStatus: .exempt)
        client.setEmail(email)
        context.insert(client)
        return client
    }

    // MARK: one client's sends

    @Test("a client learns each address its sends went to that it does not hold, in the order they were sent, each marked found from a send")
    func learnsWhereItsSendsWent() throws {
        let context = try Self.store()
        let client = Self.client("office@draytonarts.example", in: context)
        Self.invoice(for: client, sentTo: [[" Treasurer@DraytonArts.example"]], in: context)
        Self.invoice(for: client, sentTo: [["director@draytonarts.example", "treasurer@draytonarts.example"]],
                     from: Self.noon.addingTimeInterval(86_400), in: context)

        let learned = client.findPastAddressesFromSends(skipping: Self.mine)

        #expect(learned == ["treasurer@draytonarts.example", "director@draytonarts.example"])
        #expect(client.addressesUsedBefore == learned)
        #expect(learned.allSatisfy(client.pastAddressWasFoundFromASend))
        #expect(!client.sendsStillToReadForPastAddresses)
    }

    @Test("messages sent at the same moment are read in the order of their ids, not the order the store hands them back")
    func sameMomentSendsReadInIdOrder() throws {
        let context = try Self.store()
        let client = Self.client("office@draytonarts.example", in: context)
        let first = Self.invoice(for: client, sentTo: [["treasurer@draytonarts.example"]], in: context)
        let second = Self.invoice(for: client, sentTo: [["director@draytonarts.example"]], in: context)
        first.sentMessages.first?.id = UUID(uuidString: "00000000-0000-0000-0000-000000000002")!
        second.sentMessages.first?.id = UUID(uuidString: "00000000-0000-0000-0000-000000000001")!

        #expect(client.findPastAddressesFromSends(skipping: Self.mine)
                == ["director@draytonarts.example", "treasurer@draytonarts.example"])
    }

    @Test("Dan's own sending address and his test addresses are never learned, however they are written")
    func dansOwnAddressesAreLeftOut() throws {
        let context = try Self.store()
        let client = Self.client("office@draytonarts.example", in: context)
        Self.invoice(for: client, sentTo: [["Dan <DAN@studio.example>"], ["second@elsewhere.example "]], in: context)
        Self.invoice(for: client, sentTo: [["second@elsewhere.example", "treasurer@draytonarts.example"]],
                     in: context)

        #expect(client.findPastAddressesFromSends(skipping: Self.mine) == ["treasurer@draytonarts.example"])
        #expect(client.addressesUsedBefore == ["treasurer@draytonarts.example"])
    }

    @Test("an address the client already holds, now, as its contract email or as one used before, is neither added again nor marked found")
    func addressesAlreadyHeldStayAsTheyAre() throws {
        let context = try Self.store()
        let client = Self.client("booker@draytonarts.example", in: context)
        client.setEmail("office@draytonarts.example")
        client.setContractEmail("treasurer@draytonarts.example")
        Self.invoice(for: client, sentTo: [["booker@draytonarts.example"], ["Office@draytonarts.example"],
                                          ["treasurer@draytonarts.example"]], in: context)

        #expect(client.findPastAddressesFromSends(skipping: Self.mine).isEmpty)
        #expect(client.addressesUsedBefore == ["booker@draytonarts.example"])
        #expect(!client.pastAddressWasFoundFromASend("booker@draytonarts.example"))
    }

    @Test("reading the sends a second time learns nothing and changes nothing")
    func asecondReadLearnsNothing() throws {
        let context = try Self.store()
        let client = Self.client("office@draytonarts.example", in: context)
        Self.invoice(for: client, sentTo: [["treasurer@draytonarts.example"]], in: context)
        _ = client.findPastAddressesFromSends(skipping: Self.mine)
        try context.save()

        #expect(client.findPastAddressesFromSends(skipping: Self.mine).isEmpty)
        #expect(!context.hasChanges, "a read that learned nothing still wrote")
        #expect(client.addressesUsedBefore == ["treasurer@draytonarts.example"])
    }

    @Test("a deleted draft's sends teach nothing, as it is not one of the client's invoices")
    func adeletedInvoiceTeachesNothing() throws {
        let context = try Self.store()
        let client = Self.client("office@draytonarts.example", in: context)
        let deleted = Self.invoice(for: client, sentTo: [["treasurer@draytonarts.example"]], in: context)
        deleted.closure = .deleted(on: .stamping(Self.noon), reason: "a test")

        #expect(client.findPastAddressesFromSends(skipping: Self.mine).isEmpty)
    }

    @Test("removing an address found from a send takes its mark with it")
    func removingTakesTheMark() throws {
        let context = try Self.store()
        let client = Self.client("office@draytonarts.example", in: context)
        Self.invoice(for: client, sentTo: [["treasurer@draytonarts.example"]], in: context)
        _ = client.findPastAddressesFromSends(skipping: Self.mine)

        #expect(client.forgetPastAddress("treasurer@draytonarts.example"))
        #expect(client.pastAddressesFoundFromSends == nil)
    }

    @Test("an address found from a send that a field is then set to counts as entered from then on")
    func settingAFieldToItMakesItEntered() throws {
        let context = try Self.store()
        let client = Self.client("office@draytonarts.example", in: context)
        Self.invoice(for: client, sentTo: [["treasurer@draytonarts.example"]], in: context)
        _ = client.findPastAddressesFromSends(skipping: Self.mine)

        client.setEmail("Treasurer@draytonarts.example")
        client.setEmail("office@draytonarts.example")

        #expect(client.addressesUsedBefore == ["treasurer@draytonarts.example"])
        #expect(!client.pastAddressWasFoundFromASend("treasurer@draytonarts.example"))
    }

    @Test("a client made now has no sends still to read")
    func anewClientHasNothingToRead() throws {
        let context = try Self.store()
        let client = Self.client("office@draytonarts.example", in: context)
        #expect(!client.sendsStillToReadForPastAddresses)
    }

    // MARK: the pass over a store from before version 17

    /// A version 16 store holding Drayton, which now goes to its office and whose
    /// one invoice went to Dan, to a test address and to its treasurer; then opened
    /// as the app opens it.
    private static func versionSixteenStore(at url: URL, usedBefore: [String]? = nil) throws -> ModelContainer {
        try EarlierVersionStore.write(OvationSchemaV16.self, at: url) { context in
            let client = OvationSchemaV16.Client()
            client.name = "Drayton Wind Ensemble"
            client.email = "office@draytonarts.example"
            client.pastAddresses = usedBefore
            let invoice = OvationSchemaV16.Invoice()
            invoice.number = 1_101
            invoice.client = client
            invoice.sentStatus = .sent(route: .ovationSentIt, at: noon)
            context.insert(client)
            context.insert(invoice)
            for recipients in [["dan@studio.example"], ["second@elsewhere.example"],
                               ["treasurer@draytonarts.example"]] {
                let message = OvationSchemaV16.SentMessage()
                message.recipients = recipients
                message.sentAt = noon
                message.invoice = invoice
                context.insert(message)
            }
        }
        #expect(StoreCheckpoint.run(storeURL: url) == .checkpointed)
        return try OvationSchema.container(at: url)
    }

    private static func drayton(_ container: ModelContainer) throws -> Client {
        try #require(try ModelContext(container).fetch(FetchDescriptor<Client>()).first)
    }

    @Test("a store from before version 17 is read once: its clients learn where their sends went, and an address removed since is never put back")
    func thepassRunsOnce() async throws {
        try await ScratchStore.with("past-from-sends") { url in
            let container = try Self.versionSixteenStore(at: url)
            let writer = ClientStandingWriter(modelContainer: container)

            let first = try await writer.findPastAddressesFromSends(notTheClients: { .success(Self.mine) })
            #expect(first == .read(clients: 1, learned: 1))
            let read = try Self.drayton(container)
            #expect(read.addressesUsedBefore == ["treasurer@draytonarts.example"])
            #expect(read.pastAddressWasFoundFromASend("treasurer@draytonarts.example"))
            #expect(!read.sendsStillToReadForPastAddresses)

            try await writer.removePastAddress("treasurer@draytonarts.example", from: read.persistentModelID)
            let second = try await writer.findPastAddressesFromSends(notTheClients: { .success(Self.mine) })
            #expect(second == .nothingToRead)
            #expect(try Self.drayton(container).addressesUsedBefore.isEmpty, "a removed address came back")
        }
    }

    @Test("where the sending settings cannot be read, nothing is read or written and the client waits for a later launch")
    func unreadableSettingsWait() async throws {
        try await ScratchStore.with("past-from-sends-waiting") { url in
            let container = try Self.versionSixteenStore(at: url)
            let writer = ClientStandingWriter(modelContainer: container)
            let refusal = SendingSettingsRefusal.noFile(path: "/nowhere/sending.json")

            let waiting = try await writer.findPastAddressesFromSends(notTheClients: { .failure(refusal) })
            #expect(waiting == .waitingForSettings(refusal))
            #expect(try Self.drayton(container).sendsStillToReadForPastAddresses)
            #expect(try Self.drayton(container).addressesUsedBefore.isEmpty)

            let later = try await writer.findPastAddressesFromSends(notTheClients: { .success(Self.mine) })
            #expect(later == .read(clients: 1, learned: 1))
        }
    }

    @Test("an address Dan removes while the client's sends wait to be read is not put back when they are read, and nothing of the removal is kept after")
    func removedWhileWaitingStaysRemoved() async throws {
        try await ScratchStore.with("past-from-sends-removed-waiting") { url in
            let container = try Self.versionSixteenStore(at: url, usedBefore: ["treasurer@draytonarts.example"])
            let writer = ClientStandingWriter(modelContainer: container)
            let refusal = SendingSettingsRefusal.noFile(path: "/nowhere/sending.json")

            let waiting = try await writer.findPastAddressesFromSends(notTheClients: { .failure(refusal) })
            #expect(waiting == .waitingForSettings(refusal))
            let client = try Self.drayton(container)
            #expect(client.addressesUsedBefore == ["treasurer@draytonarts.example"])
            try await writer.removePastAddress(" Treasurer@DraytonArts.example", from: client.persistentModelID)
            #expect(try Self.drayton(container).pastAddressesRemovedWhileSendsUnread
                    == ["treasurer@draytonarts.example"])

            let later = try await writer.findPastAddressesFromSends(notTheClients: { .success(Self.mine) })
            #expect(later == .read(clients: 1, learned: 0))
            let read = try Self.drayton(container)
            #expect(read.addressesUsedBefore.isEmpty, "a removed address came back")
            #expect(read.pastAddressesFoundFromSends == nil)
            #expect(read.pastAddressesRemovedWhileSendsUnread == nil)
            #expect(!read.sendsStillToReadForPastAddresses)
        }
    }

    @Test("an address Dan removes once the client's sends are read is not recorded as removed while they waited")
    func removedAfterReadingIsNotRecorded() throws {
        let context = try Self.store()
        let client = Self.client("office@draytonarts.example", in: context)
        Self.invoice(for: client, sentTo: [["treasurer@draytonarts.example"]], in: context)
        _ = client.findPastAddressesFromSends(skipping: Self.mine)

        #expect(client.forgetPastAddress("treasurer@draytonarts.example"))
        #expect(client.pastAddressesRemovedWhileSendsUnread == nil)
    }

    @Test("a client whose sends all went to addresses it holds is read without asking for the sending settings")
    func nothingToLearnNeedsNoSettings() async throws {
        try await ScratchStore.with("past-from-sends-none") { url in
            try EarlierVersionStore.write(OvationSchemaV16.self, at: url) { context in
                let client = OvationSchemaV16.Client()
                client.email = "office@draytonarts.example"
                let invoice = OvationSchemaV16.Invoice()
                invoice.client = client
                let message = OvationSchemaV16.SentMessage()
                message.recipients = ["office@draytonarts.example"]
                message.invoice = invoice
                for model in [client, invoice, message] as [any PersistentModel] { context.insert(model) }
            }
            #expect(StoreCheckpoint.run(storeURL: url) == .checkpointed)
            let container = try OvationSchema.container(at: url)
            let refusal = SendingSettingsRefusal.noFile(path: "/nowhere/sending.json")

            let outcome = try await ClientStandingWriter(modelContainer: container)
                .findPastAddressesFromSends(notTheClients: { .failure(refusal) })
            #expect(outcome == .read(clients: 1, learned: 0))
            #expect(try !Self.drayton(container).sendsStillToReadForPastAddresses)
        }
    }

    // MARK: what the launch says

    private static func problems() -> ProblemsStore {
        ProblemsStore(journal: InMemoryProblemsJournal())
    }

    @Test("a pass waiting on the sending settings raises nothing of its own, since the reading of them says it")
    func waitingRaisesNothingOfItsOwn() async throws {
        let problems = Self.problems()
        let waited = await PastAddressesFromSends.find(
            reading: { .waitingForSettings(.missing(field: "fromEmail")) }, problems: problems, now: Self.noon)
        #expect(waited)
        #expect(problems.open.isEmpty)
    }

    @Test("a pass whose save fails says so, a pass with nothing to read says nothing, and a later pass that reads clears it")
    func afailedSaveIsSaid() async throws {
        struct Refused: Error {}
        let problems = Self.problems()
        await PastAddressesFromSends.find(reading: { .nothingToRead }, problems: problems, now: Self.noon)
        #expect(problems.open.isEmpty)

        let waited = await PastAddressesFromSends.find(reading: { throw Refused() }, problems: problems, now: Self.noon)
        #expect(!waited)
        let said = try #require(problems.open.first { $0.kind == .pastAddressesNotSaved })
        #expect(said.sentence.hasPrefix("Ovation could not save the addresses clients used before, found from "
                                        + "invoices already sent:"))
        #expect(said.sentence.hasSuffix("It will try again next launch."))

        await PastAddressesFromSends.find(reading: { .read(clients: 3, learned: 2) }, problems: problems,
                                          now: Self.noon.addingTimeInterval(86_400))
        #expect(problems.open.isEmpty)
    }

    // MARK: one reading of the sending settings for the pass and the Clients screen

    /// A sending settings file holding `json`, in a folder of its own.
    private static func settingsFile(_ json: String) throws -> URL {
        let folder = URL.temporaryDirectory
            .appending(path: "ovation-sending-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appending(path: "sending.json")
        try Data(json.utf8).write(to: url)
        return url
    }

    private static let readable = #"{"fromName":"Dan Wright","fromEmail":"Dan@Studio.example","destination":"test","testAddress":"second@elsewhere.example"}"#
    private static let noFromEmail = #"{"fromName":"Dan Wright","destination":"clients"}"#
    private static let cannotMark = "The sending settings, which say which addresses are yours, have no fromEmail, "
        + "so no address a client used before can be marked as your own"

    @Test("a launch whose sending settings cannot be read raises one problem naming the field, for the Clients screen and the waiting sends alike, and the Clients screen's readings keep it to one")
    func unreadableSettingsAreOneProblem() async throws {
        try await ScratchStore.with("past-from-sends-one-problem") { url in
            let container = try Self.versionSixteenStore(at: url)
            let file = try Self.settingsFile(Self.noFromEmail)
            let problems = Self.problems()

            let reading = try #require(await PastAddressesFromSends.find(
                over: container, settingsFile: file, problems: problems, now: { Self.noon }))
            #expect(try Self.drayton(container).sendsStillToReadForPastAddresses)

            let said = try #require(problems.open.first)
            #expect(problems.open.count == 1)
            #expect(said.sentence == Self.cannotMark + ", and the addresses clients used before have not been "
                    + "filled in from invoices already sent. Ovation will try again next launch.")

            #expect(reading.sendingAddress() == nil)
            #expect(reading.sendingAddress() == nil)
            #expect(problems.open.count == 1, "the Clients screen raised a problem beside the pass's")
            #expect(problems.open.first?.sentence == said.sentence)
        }
    }

    @Test("once the sending settings read, the one problem clears itself and the Clients screen gets the sending address")
    func readingAgainClears() async throws {
        try await ScratchStore.with("past-from-sends-clears") { url in
            let container = try Self.versionSixteenStore(at: url)
            let file = try Self.settingsFile(Self.noFromEmail)
            let problems = Self.problems()
            let reading = try #require(await PastAddressesFromSends.find(
                over: container, settingsFile: file, problems: problems, now: { Self.noon }))
            #expect(problems.open.count == 1)

            try Data(Self.readable.utf8).write(to: file)

            #expect(reading.sendingAddress() == "dan@studio.example")
            #expect(problems.open.isEmpty)
        }
    }

    @Test("a launch with no sends left to read still says the sending settings cannot be read, since no address can be marked as your own without them")
    func nothingToReadStillSaysIt() async throws {
        let container = try OvationSchema.container(inMemory: true)
        let file = try Self.settingsFile(Self.noFromEmail)
        let problems = Self.problems()

        let reading = try #require(await PastAddressesFromSends.find(
            over: container, settingsFile: file, problems: problems, now: { Self.noon }))

        #expect(problems.open.map(\.sentence) == [Self.cannotMark + "."])
        #expect(reading.sendingAddress() == nil)
        #expect(problems.open.map(\.sentence) == [Self.cannotMark + "."])
    }

    @Test("a launch whose sending settings read fills past addresses from the same reading the Clients screen gets its sending address from, and raises nothing")
    func readableSettingsFeedBoth() async throws {
        try await ScratchStore.with("past-from-sends-readable") { url in
            let container = try Self.versionSixteenStore(at: url)
            let file = try Self.settingsFile(Self.readable)
            let problems = Self.problems()

            let reading = try #require(await PastAddressesFromSends.find(
                over: container, settingsFile: file, problems: problems, now: { Self.noon }))

            #expect(try Self.drayton(container).addressesUsedBefore == ["treasurer@draytonarts.example"])
            #expect(reading.sendingAddress() == "dan@studio.example")
            #expect(problems.open.isEmpty)
        }
    }

    @Test("a build with no sending settings file runs no pass, has no reading and raises nothing")
    func noSettingsFileNoPass() async throws {
        try await ScratchStore.with("past-from-sends-no-file") { url in
            let container = try Self.versionSixteenStore(at: url)
            let problems = Self.problems()

            let reading = await PastAddressesFromSends.find(
                over: container, settingsFile: nil, problems: problems, now: { Self.noon })

            #expect(reading == nil)
            #expect(try Self.drayton(container).sendsStillToReadForPastAddresses)
            #expect(problems.open.isEmpty)
        }
    }

    @Test("the problem an earlier launch left open about the sending settings is the one the reading clears")
    func anEarlierProblemIsTheSameOne() async throws {
        let problems = Self.problems()
        problems.raise(kind: ProblemKind("clients.past-addresses-not-found-from-sends"), subject: nil,
                       sentence: "said by an earlier launch", now: Self.noon, ifOpenAndRead: .updateQuietly)
        let file = try Self.settingsFile(Self.readable)

        _ = await PastAddressesFromSends.find(over: try OvationSchema.container(inMemory: true),
                                              settingsFile: file, problems: problems, now: { Self.noon })

        #expect(problems.open.isEmpty)
    }
}
