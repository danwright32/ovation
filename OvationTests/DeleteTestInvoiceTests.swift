import Foundation
import SwiftData
import Testing

/// ovation#1017, PRD 1f. Delete test invoice as the screen meets it: the settled
/// panel's words (`docs/design/settled/delete-test-invoice.html`, D1 to D4), what
/// each word does, where the Edit menu draws the entry, and what a press finds.
@MainActor
struct DeleteTestInvoiceTests {

    private static let noon = Date(timeIntervalSince1970: 1_794_506_400)
    private static let today = BusinessDate.stamping(noon)
    private static let dansOwn = "dan.own@icloud.example"

    // MARK: the panel

    @Test("the panel asks Delete test invoice 1042?, says the one settled sentence, and offers Keep it then Delete it")
    func thePanelIsTheSettledOne() throws {
        let asking = try Self.asking(number: 1_042)

        #expect(asking.panel.title == "Delete test invoice 1042?")
        #expect(asking.panel.says == "It and its sent email record are removed for good.")
        #expect(asking.panel.actions.map(\.word) == ["Keep it", "Delete it"])
        #expect(asking.panel.actions.map(\.look) == [.quiet, .destructive])
    }

    @Test("Keep it closes the panel and asks for nothing to be written")
    func keepItWritesNothing() throws {
        var asking = try Self.asking(number: 1_042)

        #expect(asking.press(.keep) == .close)
        #expect(asking.step == .asking)
    }

    @Test("Delete it asks for the write once, and a second press while it works asks for nothing")
    func deleteItWritesOnce() throws {
        var asking = try Self.asking(number: 1_042)

        #expect(asking.press(.delete) == .write)
        #expect(asking.press(.delete) == .nothing)
        #expect(asking.press(.keep) == .nothing)
        #expect(!asking.escapes, "Escape must not close a panel whose answer is still coming")
    }

    @Test("Escape presses Keep it on the question and Close on a refusal")
    func escapeLeavesThingsAsTheyAre() throws {
        var asking = try Self.asking(number: 1_042)
        #expect(asking.escapes)
        #expect(asking.wayOut == .keep)

        _ = asking.press(.delete)
        _ = asking.finished(.refused("It could not be deleted."))

        #expect(asking.escapes)
        #expect(asking.wayOut == .close)
    }

    @Test("once it is deleted the screen leaves the invoice, carrying what the writer said")
    func adeletionLeavesTheInvoice() throws {
        var asking = try Self.asking(number: 1_042)
        _ = asking.press(.delete)

        #expect(asking.finished(.deleted("Test invoice 1042 deleted.")) == .leave(saying: "Test invoice 1042 deleted."))
    }

    @Test("a refusal is said in the panel, in the writer's sentence, with only Close")
    func arefusalIsSaidInThePanel() throws {
        var asking = try Self.asking(number: 1_042)
        _ = asking.press(.delete)

        #expect(asking.finished(.refused(TestInvoiceRefusal.carriesMoney.sentence)) == .stay)

        #expect(asking.panel.title == nil)
        #expect(asking.panel.says == TestInvoiceRefusal.carriesMoney.sentence)
        #expect(asking.panel.actions.map(\.word) == ["Close"])
        #expect(asking.press(.delete) == .nothing)
        #expect(asking.press(.close) == .close)
    }

    @Test("a panel opened on an invoice already known to be refused opens on the refusal, never the question")
    func itOpensOnAKnownRefusal() throws {
        let context = ModelContext(try OvationSchema.container(inMemory: true))
        let invoice = Self.invoice(in: context, number: 1_042, sentTo: [Self.dansOwn])
        let asking = DeleteTestInvoiceAsking(invoice: invoice.persistentModelID, number: 1_042,
                                             refusal: TestInvoiceRefusal.answersForABooking.sentence)

        #expect(asking.panel.says == TestInvoiceRefusal.answersForABooking.sentence)
        #expect(asking.panel.actions.map(\.word) == ["Close"])
    }

    // MARK: the Edit menu's entry

    @Test("the entry reads Delete test invoice")
    func theEntrysWords() {
        #expect(InvoiceEditCommand.deleteTestInvoiceTitle == "Delete test invoice")
    }

    @Test("the entry is drawn on a test invoice, canceled or not, and on no other invoice")
    func theEntryIsDrawnOnlyOnATestInvoice() throws {
        let context = ModelContext(try OvationSchema.container(inMemory: true))
        let test = Self.invoice(in: context, number: 1_042, sentTo: [Self.dansOwn])
        let canceled = Self.invoice(in: context, number: 1_043, sentTo: [Self.dansOwn])
        canceled.closure = .cancelled(on: Self.today, reason: "a test")
        let real = Self.invoice(in: context, number: 1_044, sentTo: ["booker@client.example"])
        let both = Self.invoice(in: context, number: 1_045, sentTo: [Self.dansOwn, "Booker@Client.example"])
        let draft = Self.invoice(in: context, number: nil, sentTo: [])

        let onTest = Self.offers(test)
        let onCanceled = Self.offers(canceled)
        let onReal = Self.offers(real)
        let onBoth = Self.offers(both)
        let onDraft = Self.offers(draft)
        let onNothing = InvoiceEditCommand.offersToDeleteTheTestInvoice(nil)
        #expect(onTest == true)
        #expect(onCanceled == true)
        #expect(onReal == false)
        #expect(onBoth == false)
        #expect(onDraft == false)
        #expect(onNothing == false)
    }

    private static func offers(_ invoice: Invoice) -> Bool {
        InvoiceEditCommand.offersToDeleteTheTestInvoice(InvoiceEditCommand.Open(invoice))
    }

    @Test("the entry is greyed with its reason only where pressing it would do nothing")
    func theEntrySaysWhyNothingWouldRun() throws {
        let container = try OvationSchema.container(inMemory: true)
        let command = InvoiceEditCommand()
        command.open = .init(Self.invoice(in: ModelContext(container), number: 1_042, sentTo: [Self.dansOwn]))

        #expect(command.whyTheDeleteTestInvoiceEntryIsDisabled(container: nil) == NoStoreOpen.sentence)
        #expect(command.whyTheDeleteTestInvoiceEntryIsDisabled(container: container)
                == InvoiceEditCommand.nothingRegistered)

        command.deleteTestInvoice = { _ in }

        #expect(command.whyTheDeleteTestInvoiceEntryIsDisabled(container: container) == nil)
    }

    // MARK: what a press finds on the screen

    @Test("the screen offers the delete on a test invoice with its number, and on no other invoice")
    func thescreenKnowsATestInvoice() throws {
        let context = ModelContext(try OvationSchema.container(inMemory: true))
        let test = Self.invoice(in: context, number: 1_042, sentTo: [Self.dansOwn])
        let real = Self.invoice(in: context, number: 1_044, sentTo: ["booker@client.example"])

        #expect(Self.screen(test).deletingTheTest == .init(number: 1_042, refusal: nil))
        #expect(Self.screen(real).deletingTheTest == nil)
    }

    @Test("a test invoice the writer would refuse opens on the writer's own sentence")
    func thescreenKnowsARefusal() throws {
        let context = ModelContext(try OvationSchema.container(inMemory: true))
        let test = Self.invoice(in: context, number: 1_042, sentTo: [Self.dansOwn])
        test.bookingKey = "booking-41"

        #expect(Self.screen(test).deletingTheTest
            == .init(number: 1_042, refusal: TestInvoiceRefusal.answersForABooking.sentence))
    }

    // MARK: the writer's answer, as the panel hears it

    @Test("running the delete answers with what was done, and a refusal answers with the writer's sentence")
    func runAnswersEitherWay() async throws {
        let container = try OvationSchema.container(inMemory: true)
        let context = ModelContext(container)
        let test = Self.invoice(in: context, number: 1_042, sentTo: [Self.dansOwn])
        let real = Self.invoice(in: context, number: 1_044, sentTo: ["booker@client.example"])
        try context.save()

        let refused = await DeleteTestInvoice.run(on: real.persistentModelID, container: container,
                                                  documentsRoot: nil)
        let deleted = await DeleteTestInvoice.run(on: test.persistentModelID, container: container,
                                                  documentsRoot: nil)

        #expect(refused == .refused(TestInvoiceRefusal.reachedTheClient.sentence))
        #expect(deleted == .deleted("Test invoice 1042 deleted."))
        #expect(try ModelContext(container).fetch(FetchDescriptor<Invoice>()).map(\.number) == [1_044])
    }

    private struct TheStoreWillNotRead: Error {}

    @Test("a read back that fails after the save is answered as a delete that was saved and not confirmed, never as nothing changed")
    func areadBackThatFailsIsNotARefusal() async throws {
        let container = try OvationSchema.container(inMemory: true)
        let context = ModelContext(container)
        let test = Self.invoice(in: context, number: 1_042, sentTo: [Self.dansOwn])
        try context.save()

        let answer = await DeleteTestInvoice.run(on: test.persistentModelID, container: container,
                                                 documentsRoot: nil,
                                                 readingBack: { _, _ in throw TheStoreWillNotRead() })

        #expect(answer == .deleted(
            "Ovation saved the delete of test invoice 1042, and then could not read the store again to "
            + "confirm it is gone (TheStoreWillNotRead())."))
        #expect(try ModelContext(container).fetch(FetchDescriptor<Invoice>()).isEmpty,
                "the save had landed before the read back failed, so nothing changed would be false")
    }

    @Test("a delete that fails for any other reason says why in parentheses, then that nothing changed, as two sentences")
    func afailedDeleteSaysWhyThenNothingChanged() {
        struct StoreFault: Error, CustomStringConvertible { var description: String { "the disk is full" } }

        #expect(DeleteTestInvoice.failed(StoreFault())
            == .refused("That invoice could not be deleted (the disk is full). Nothing has been changed."))
    }

    @Test("a delete the store does not bear out is said as that, in the writer's sentence")
    func adeleteTheStoreDoesNotBearOut() async throws {
        let container = try OvationSchema.container(inMemory: true)
        let context = ModelContext(container)
        let test = Self.invoice(in: context, number: 1_042, sentTo: [Self.dansOwn])
        try context.save()

        let answer = await DeleteTestInvoice.run(on: test.persistentModelID, container: container,
                                                 documentsRoot: nil, readingBack: { _, _ in true })

        #expect(answer == .refused(TestInvoiceRefusal.stillThere.sentence))
    }

    // MARK: fixtures

    private static func asking(number: Int64) throws -> DeleteTestInvoiceAsking {
        let context = ModelContext(try OvationSchema.container(inMemory: true))
        let invoice = invoice(in: context, number: number, sentTo: [dansOwn])
        return DeleteTestInvoiceAsking(invoice: invoice.persistentModelID, number: number, refusal: nil)
    }

    private static func screen(_ invoice: Invoice) -> InvoiceScreenPresenter {
        InvoiceScreenPresenter(invoice: invoice, footer: .fixed, launch: .beforeAnyFixture, today: today,
                               documentsRoot: nil)
    }

    /// One invoice with one send to `recipients`, or never sent where there are none.
    @discardableResult
    private static func invoice(in context: ModelContext, number: Int64?, sentTo recipients: [String]) -> Invoice {
        let client = Client(name: "Cedar Hill Youth Orchestra", taxStatus: .notExempt)
        client.setEmail("booker@client.example")
        context.insert(client)
        let invoice = Invoice(client: client, kind: .photography, invoiceDate: today,
                              hourlyRate: Money(dollars: 250), taxRate: .newYorkCity, createdOn: nil)
        context.insert(invoice)
        invoice.number = number
        invoice.add(LineItem.flat(Money(dollars: 100), describedAs: "Photography"))
        guard !recipients.isEmpty else { return invoice }
        let message = SentMessage(kind: .invoice, recipients: recipients, copied: [], sentAt: noon, subject: "Invoice",
                                  gmailThreadID: nil, messageID: nil, gmailMessageID: nil, document: nil, figures: nil)
        context.insert(message)
        message.invoice = invoice
        invoice.recordSendState(.sent(route: .ovationSentIt, at: noon))
        return invoice
    }
}
