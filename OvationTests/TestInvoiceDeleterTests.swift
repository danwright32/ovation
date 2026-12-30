import Foundation
import os
import SwiftData
import Testing

/// ovation#1017, PRD 1f. Which invoice is a test invoice, and what deleting one
/// removes, refuses and reports.
///
/// THE STORE IS ON DISK only where a test reads what the store file still points
/// at, because the app reads that from the store's own file. The cases that stub
/// that read use an in memory store.
@MainActor
struct TestInvoiceDeleterTests {

    private static let noon = Date(timeIntervalSince1970: 1_794_506_400)
    private static let dansOwn = "dan.own@icloud.example"
    private static let attempt = SendAttempt(destination: ["booker@client.example"], copied: [], wasRedirected: false,
                                             renderSHA256: "0f", startedAt: noon, document: nil)

    // MARK: which invoice is a test invoice

    @Test("an invoice whose only send went somewhere other than its client is a test invoice")
    func asendToSomebodyElseMakesATestInvoice() throws {
        let context = ModelContext(try OvationSchema.container(inMemory: true))
        let invoice = Self.invoice(in: context, number: 1_123, sentTo: [[Self.dansOwn]])

        #expect(invoice.whyItIsNotATestInvoice == nil)
        #expect(invoice.isATestInvoice)
        #expect(invoice.whyItIsNotDeletedAsATest == nil)
    }

    @Test("a send to the client's email or contract email makes it a real invoice, whatever the case or the space",
          arguments: ["booker@client.example", "ACCOUNTS@client.example", " Booker@Client.Example "])
    func asendToTheClientMakesItReal(recipient: String) throws {
        let context = ModelContext(try OvationSchema.container(inMemory: true))
        let invoice = Self.invoice(in: context, number: 1_123, sentTo: [[recipient]])

        #expect(invoice.whyItIsNotATestInvoice == .reachedTheClient)
        #expect(!invoice.isATestInvoice)
    }

    @Test("a send that copied the client makes it a real invoice, and so does one Dan marked unsent that did")
    func copyingTheClientMakesItReal() throws {
        let context = ModelContext(try OvationSchema.container(inMemory: true))
        let copied = Self.invoice(in: context, number: 1_123, sentTo: [[Self.dansOwn]])
        copied.everySentMessageRow.first?.copied = ["Booker@client.example"]
        let unsent = Self.invoice(in: context, number: 1_124, sentTo: [[Self.dansOwn]])
        UnsentAnswer.record(.invoice, clearing: SendAttempt(
            destination: [Self.dansOwn], copied: ["booker@client.example"], wasRedirected: false, renderSHA256: "0f",
            startedAt: Self.noon, document: nil), on: unsent, in: context)
        let elsewhere = Self.invoice(in: context, number: 1_125, sentTo: [[Self.dansOwn]])
        elsewhere.everySentMessageRow.first?.copied = ["bookkeeper@elsewhere.example"]

        #expect(copied.whyItIsNotATestInvoice == .reachedTheClient)
        #expect(unsent.whyItIsNotATestInvoice == .unsentSendWasToTheClient)
        #expect(elsewhere.isATestInvoice)
        #expect(elsewhere.client?.addressesItsSendsWentToElsewhere(skipping: [Self.dansOwn]) == [],
                "somebody copied was learned as one of the client's own addresses")
    }

    @Test("one send that included the client, among recipients and sends that did not, makes it real")
    func mixedRecipientsMakeItReal() throws {
        let context = ModelContext(try OvationSchema.container(inMemory: true))
        let together = Self.invoice(in: context, number: 1_123,
                                    sentTo: [[Self.dansOwn, "booker@client.example"]])
        let later = Self.invoice(in: context, number: 1_124,
                                 sentTo: [[Self.dansOwn], ["accounts@client.example"], [Self.dansOwn]])

        #expect(together.whyItIsNotATestInvoice == .reachedTheClient)
        #expect(later.whyItIsNotATestInvoice == .reachedTheClient)
    }

    @Test("an invoice sent to an address its client has since left is still a real invoice",
          arguments: ["email", "contract email"])
    func asendToAnAddressTheClientLeftStaysReal(changed: String) throws {
        let context = ModelContext(try OvationSchema.container(inMemory: true))
        let toTheBooker = Self.invoice(in: context, number: 1_123, sentTo: [["booker@client.example"]])
        let toAccounts = Self.invoice(in: context, number: 1_124, sentTo: [["accounts@client.example"]])
        let toDan = Self.invoice(in: context, number: 1_125, sentTo: [[Self.dansOwn]])

        for invoice in [toTheBooker, toAccounts, toDan] {
            let client = try #require(invoice.client)
            if changed == "email" {
                client.setEmail("new.booker@client.example")
            } else {
                client.setContractEmail(nil)
            }
        }

        let sentToTheOneThatChanged = changed == "email" ? toTheBooker : toAccounts
        #expect(sentToTheOneThatChanged.whyItIsNotATestInvoice == .reachedTheClient,
                "changing the client's \(changed) made a real invoice read as a test invoice")
        #expect(!sentToTheOneThatChanged.isATestInvoice)
        #expect(toDan.isATestInvoice, "a send to somebody else became the client's when the client moved")
    }

    @Test("once an address the client used before is removed, an invoice sent only there is a test invoice, and one that also reached the client is not (ovation#1055)")
    func removingAnAddressUsedBeforeMakesItsSendsTests() throws {
        let context = ModelContext(try OvationSchema.container(inMemory: true))
        let mistaken = Self.invoice(in: context, number: 1_123, sentTo: [[Self.dansOwn]])
        let together = Self.invoice(in: context, number: 1_124, sentTo: [[Self.dansOwn, "accounts@client.example"]])
        for invoice in [mistaken, together] {
            let client = try #require(invoice.client)
            client.setEmail(Self.dansOwn)
            client.setEmail("booker@client.example")
        }
        #expect(mistaken.whyItIsNotATestInvoice == .reachedTheClient,
                "the address the client used before did not count as the client's")

        for invoice in [mistaken, together] {
            #expect(try #require(invoice.client).forgetPastAddress(Self.dansOwn))
        }

        #expect(mistaken.isATestInvoice)
        #expect(together.whyItIsNotATestInvoice == .reachedTheClient)
        // The Sent folder match asks the same addresses (`SentFolderRecorder`).
        #expect(!(try #require(mistaken.client)).ownAddresses.areAmong([Self.dansOwn]))
    }

    @Test("an invoice never sent is not a test invoice")
    func neverSentIsNotOne() throws {
        let context = ModelContext(try OvationSchema.container(inMemory: true))
        let draft = Self.invoice(in: context, number: nil, sentTo: [])

        #expect(draft.whyItIsNotATestInvoice == .neverSent)
        #expect(!draft.isATestInvoice)
    }

    @Test("a send that names nobody is not evidence it missed the client, so the invoice is not a test invoice")
    func asendNamingNobodyIsNotOne() throws {
        let context = ModelContext(try OvationSchema.container(inMemory: true))
        let invoice = Self.invoice(in: context, number: 1_123, sentTo: [[Self.dansOwn], []])

        #expect(invoice.whyItIsNotATestInvoice == .sendNamesNoRecipient)
    }

    @Test("a test invoice that was canceled is still a test invoice")
    func acanceledOneStillQualifies() throws {
        let context = ModelContext(try OvationSchema.container(inMemory: true))
        let invoice = Self.invoice(in: context, number: 1_123, sentTo: [[Self.dansOwn]])
        invoice.closure = .cancelled(on: .stamping(Self.noon), reason: "a test")

        #expect(invoice.isATestInvoice)
        #expect(invoice.whyItIsNotDeletedAsATest == nil)
    }

    @Test("a client that never had an address cannot have been sent to, so a send to anybody makes a test invoice")
    func aclientThatNeverHadAnAddress() throws {
        let context = ModelContext(try OvationSchema.container(inMemory: true))
        let invoice = Self.invoice(in: context, number: 1_123, sentTo: [[Self.dansOwn]],
                                   clientHasAddresses: false)

        #expect(invoice.client?.ownAddresses.own.isEmpty == true)
        #expect(invoice.isATestInvoice)
    }

    @Test("a client whose addresses were cleared keeps them as its own, so only a send to none of them makes a test invoice")
    func aclientWhoseAddressesWereCleared() throws {
        let context = ModelContext(try OvationSchema.container(inMemory: true))
        let toDan = Self.invoice(in: context, number: 1_123, sentTo: [[Self.dansOwn]])
        let toTheBooker = Self.invoice(in: context, number: 1_124, sentTo: [["booker@client.example"]])
        for client in [toDan.client, toTheBooker.client] {
            client?.setEmail("")
            client?.setContractEmail(nil)
        }

        #expect(toDan.isATestInvoice)
        #expect(!toTheBooker.isATestInvoice)
    }

    @Test("a correction whose own send may have gone stops the invoice counting as a test")
    func acorrectionThatMayHaveGone() throws {
        let context = ModelContext(try OvationSchema.container(inMemory: true))
        let invoice = Self.invoice(in: context, number: 1_123, sentTo: [[Self.dansOwn]])
        let correction = Self.correct(invoice, in: context)
        #expect(invoice.isATestInvoice, "a correction not yet sent changes nothing")

        correction.recordSendState(.couldNotDetermine(checkedAt: Self.noon))

        #expect(invoice.whyItIsNotATestInvoice == .correctionMayHaveGone)
    }

    /// ovation#955. Dan can be wrong that a send did not go, so one he cleared counts
    /// as a send on record would: to the client, or to nobody, it is not a test.
    @Test("a send Dan said did not go, to the client or naming nobody, stops the invoice counting as a test, each by name")
    func asendSaidNotToHaveGoneCounts() throws {
        let context = ModelContext(try OvationSchema.container(inMemory: true))
        let toDan = Self.invoice(in: context, number: 1_123, sentTo: [[Self.dansOwn]])
        Self.answer(on: toDan, to: [Self.dansOwn], in: context)
        let toTheClient = Self.invoice(in: context, number: 1_124, sentTo: [[Self.dansOwn]])
        Self.answer(on: toTheClient, to: ["Accounts@Client.example"], in: context)
        let toNobody = Self.invoice(in: context, number: 1_125, sentTo: [[Self.dansOwn]])
        Self.answer(on: toNobody, to: [], in: context)

        #expect(toDan.whyItIsNotATestInvoice == nil, "a cleared send to Dan's own address is still a test")
        #expect(toTheClient.whyItIsNotATestInvoice == .unsentSendWasToTheClient)
        #expect(toNobody.whyItIsNotATestInvoice == .unsentSendNamesNoRecipient)
    }

    @Test("a lost send found in Gmail is judged by who it went to, as any send is")
    func aFoundSendIsJudgedByWhoItWentTo() throws {
        let context = ModelContext(try OvationSchema.container(inMemory: true))
        let toDan = Self.invoice(in: context, number: 1_123, sentTo: [[Self.dansOwn]])
        let toTheClient = Self.invoice(in: context, number: 1_124, sentTo: [["booker@client.example"]])
        for invoice in [toDan, toTheClient] {
            invoice.issuingMessage?.establishedBy = .foundInTheMailbox
            invoice.recordSendState(.sent(route: .foundInTheMailbox, at: Self.noon))
        }

        #expect(toDan.whyItIsNotATestInvoice == nil)
        #expect(toTheClient.whyItIsNotATestInvoice == .reachedTheClient)
    }

    @Test("the refusal of a found send with no record of who it went to does not say it was sent from outside Ovation")
    func aFoundSendWithNoRecordIsRefusedPlainly() {
        #expect(TestInvoiceRefusal.sentOutsideOvation(.foundInTheMailbox).sentence
            == "This invoice itself was found in Gmail's Sent folder, and Ovation holds no record of who that went to, "
                + "so it is not deleted. Cancel it instead. Nothing has been changed.")
    }

    @Test("an invoice whose own send is under way, could not be determined, was found in Gmail, or was billed in QuickBooks is not a test invoice, each by name")
    func itsOwnSendMayHaveReachedTheClient() throws {
        let states: [(SentStatus, TestInvoiceRefusal)] = [
            (.attempting(Self.attempt), .ownSendUnderWay),
            (.couldNotDetermine(checkedAt: Self.noon), .ownSendUndetermined),
            (.sent(route: .foundInTheMailbox, at: Self.noon), .sentOutsideOvation(.foundInTheMailbox)),
            (.sent(route: .billedInQuickBooks, at: Self.noon), .sentOutsideOvation(.billedInQuickBooks)),
        ]
        for (state, refusal) in states {
            let context = ModelContext(try OvationSchema.container(inMemory: true))
            let invoice = Self.invoice(in: context, number: 1_123, sentTo: [[Self.dansOwn]])
            #expect(invoice.isATestInvoice, "sent by Ovation, to an address that is not the client's")

            invoice.recordSendState(state)

            #expect(invoice.whyItIsNotATestInvoice == refusal)
            #expect(invoice.whyItIsNotDeletedAsATest == refusal)
        }
    }

    @Test("a send to the client is said before the invoice's own unsettled send, and a draft with a test send on record is still a test invoice")
    func whatItsOwnSendStateDoesNotChange() throws {
        let context = ModelContext(try OvationSchema.container(inMemory: true))
        let real = Self.invoice(in: context, number: 1_123, sentTo: [["booker@client.example"]])
        real.recordSendState(.couldNotDetermine(checkedAt: Self.noon))
        let draftAgain = Self.invoice(in: context, number: 1_124, sentTo: [[Self.dansOwn]])
        draftAgain.recordSendState(.notSent)

        #expect(real.whyItIsNotATestInvoice == .reachedTheClient)
        #expect(draftAgain.isATestInvoice)
    }

    // MARK: what the delete removes

    @Test("deleting a test invoice removes it, its lines, its shoots, its sent records, its correction and its kept PDFs, and nothing of anybody else's")
    func everythingOfItsOwnGoes() async throws {
        try await ScratchStore.with("delete-test-invoice") { url in
            let container = try OvationSchema.container(at: url)
            let documents = Self.documents(beside: url)
            let context = ModelContext(container)
            let first = try documents.store(Data("the test invoice".utf8), extension: "pdf")
            let second = try documents.store(Data("its reminder".utf8), extension: "pdf")
            let theirs = try documents.store(Data("a real invoice".utf8), extension: "pdf")
            let test = Self.invoice(in: context, number: 1_124, sentTo: [[Self.dansOwn], [Self.dansOwn]],
                                    keeping: [first, second])
            test.closure = .cancelled(on: .stamping(Self.noon), reason: "a test")
            Self.correct(test, in: context)
            let real = Self.invoice(in: context, number: 1_123, sentTo: [["booker@client.example"]],
                                    keeping: [theirs])
            try context.save()
            let before = try Self.rows(in: container)
            #expect(before == Rows(invoices: 2, lines: 2, shoots: 2, sent: 3, corrections: 1,
                                   correctionLines: 1, correctionShoots: 1, clients: 2))

            let done = try await Self.delete(test, in: container, documents: documents)

            #expect(done == TestInvoiceDeletion(number: 1_124, filesRemoved: 2, filesLeft: [:]))
            #expect(done.sentence == "Test invoice 1124 deleted.")
            #expect(try Self.rows(in: container)
                == Rows(invoices: 1, lines: 1, shoots: 1, sent: 1, corrections: 0,
                        correctionLines: 0, correctionShoots: 0, clients: 2),
                    "the client is kept: a test invoice is deleted, never who it was made out to")
            #expect(try ModelContext(container).fetch(FetchDescriptor<Invoice>()).map(\.number) == [1_123])
            #expect(try documents.allFiles() == [theirs.relativePath])
            #expect(documents.verify(theirs) == .verified)
            _ = real
        }
    }

    /// ovation#955. A cleared send to Dan's own address goes with the test invoice, by
    /// name, and the PDF it kept is removed with the delete's own checks rather than
    /// left for the launch tidy.
    @Test("deleting a test invoice removes the answers on it by name, and the PDFs they kept")
    func itsAnswersAndTheirPDFsGo() async throws {
        try await ScratchStore.with("delete-test-invoice-answer") { url in
            let container = try OvationSchema.container(at: url)
            let documents = Self.documents(beside: url)
            let context = ModelContext(container)
            let sent = try documents.store(Data("the test invoice".utf8), extension: "pdf")
            let cleared = try documents.store(Data("the send said not to have gone".utf8), extension: "pdf")
            let test = Self.invoice(in: context, number: 1_124, sentTo: [[Self.dansOwn]], keeping: [sent])
            Self.answer(on: test, to: [Self.dansOwn], keeping: cleared, in: context)
            try context.save()

            let done = try await Self.delete(test, in: container, documents: documents)

            #expect(done == TestInvoiceDeletion(number: 1_124, filesRemoved: 2, filesLeft: [:]))
            #expect(try ModelContext(container).fetchCount(FetchDescriptor<UnsentAnswer>()) == 0)
            #expect(try documents.allFiles().isEmpty, "the PDF the answer kept was left for the launch tidy")
        }
    }

    @Test("a kept PDF another record still points at is left where it is, and is not reported as left behind")
    func afileSomebodyElsePointsAtStays() async throws {
        try await ScratchStore.with("delete-test-shared-file") { url in
            let container = try OvationSchema.container(at: url)
            let documents = Self.documents(beside: url)
            let context = ModelContext(container)
            // One content, so one path, kept for two invoices.
            let shared = try documents.store(Data("the same bytes".utf8), extension: "pdf")
            let test = Self.invoice(in: context, number: 1_124, sentTo: [[Self.dansOwn]], keeping: [shared])
            Self.invoice(in: context, number: 1_123, sentTo: [["booker@client.example"]], keeping: [shared])
            try context.save()

            let done = try await Self.delete(test, in: container, documents: documents)

            #expect(done == TestInvoiceDeletion(number: 1_124, filesRemoved: 0, filesLeft: [:]))
            #expect(documents.verify(shared) == .verified)
        }
    }

    /// ovation#1119. The store file is read before the removals, outside the gate, so
    /// a record naming the file can be saved after that read; the answer standing in
    /// here is one read before it was.
    @Test("a kept PDF a record saved after the store was read points at is left where it is")
    func afileNamedAfterTheReadStays() async throws {
        let container = try OvationSchema.container(inMemory: true)
        try await ScratchStore.with("delete-test-named-after-read") { url in
            let documents = Self.documents(beside: url)
            let context = ModelContext(container)
            let shared = try documents.store(Data("the same bytes".utf8), extension: "pdf")
            let test = Self.invoice(in: context, number: 1_124, sentTo: [[Self.dansOwn]], keeping: [shared])
            Self.invoice(in: context, number: 1_123, sentTo: [["booker@client.example"]], keeping: [shared])
            try context.save()

            let done = try await TestInvoiceDeleter(modelContainer: container).delete(
                test.persistentModelID, documentsRoot: documents.root, stillReferenced: { [] })

            #expect(done == TestInvoiceDeletion(number: 1_124, filesRemoved: 0, filesLeft: [:]))
            #expect(documents.verify(shared) == .verified)
        }
    }

    @Test("a kept PDF that cannot be removed is said in what the delete came to, after the invoice is gone")
    func afileThatWillNotGoIsReported() async throws {
        try await ScratchStore.with("delete-test-stuck-file") { url in
            let container = try OvationSchema.container(at: url)
            let documents = Self.documents(beside: url)
            let context = ModelContext(container)
            let kept = try documents.store(Data("the test invoice".utf8), extension: "pdf")
            let test = Self.invoice(in: context, number: 1_123, sentTo: [[Self.dansOwn]], keeping: [kept])
            try context.save()
            // A folder that cannot be written to refuses the removal of what is in it.
            let folder = try #require(documents.url(for: kept)).deletingLastPathComponent()
            try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: folder.path)
            defer {
                try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: folder.path)
            }

            let done = try await Self.delete(test, in: container, documents: documents)

            #expect(done.number == 1_123)
            #expect(done.filesRemoved == 0)
            guard case .couldNotRemove(let said) = done.filesLeft[kept.relativePath] else {
                Issue.record("the file left behind was not reported: \(done.filesLeft)")
                return
            }
            #expect(!said.isEmpty)
            #expect(done.sentence == "Test invoice 1123 deleted. 1 kept PDF is still in Ovation's documents "
                + "folder, attached to nothing: it could not be removed (\(said)).")
            #expect(try Self.rows(in: container).invoices == 0, "the delete itself still happened")
            #expect(documents.verify(kept) == .verified, "and the file really is still there")
        }
    }

    @Test("with no documents folder, or a store that cannot say what it still points at, no file is removed and each is reported")
    func nothingIsRemovedOnAGuess() async throws {
        try await ScratchStore.with("delete-test-no-check") { url in
            let container = try OvationSchema.container(inMemory: true)
            let documents = Self.documents(beside: url)
            let context = ModelContext(container)
            let one = try documents.store(Data("one".utf8), extension: "pdf")
            let two = try documents.store(Data("two".utf8), extension: "pdf")
            let noFolder = Self.invoice(in: context, number: 1_123, sentTo: [[Self.dansOwn]], keeping: [one])
            let noCheck = Self.invoice(in: context, number: 1_124, sentTo: [[Self.dansOwn]], keeping: [two])
            try context.save()
            let deleter = TestInvoiceDeleter(modelContainer: container)

            let first = try await deleter.delete(
                noFolder.persistentModelID, documentsRoot: nil,
                stillReferenced: { Issue.record("nothing to check with no folder"); return [] })
            let second = try await deleter.delete(
                noCheck.persistentModelID, documentsRoot: documents.root,
                stillReferenced: { throw BackupError.couldNotRead("the store file") })

            #expect(first == TestInvoiceDeletion(number: 1_123, filesRemoved: 0,
                                                 filesLeft: [one.relativePath: .noDocumentsFolder]))
            #expect(second == TestInvoiceDeletion(number: 1_124, filesRemoved: 0,
                                                  filesLeft: [two.relativePath: .couldNotCheck("the store file")]))
            #expect(second.sentence == "Test invoice 1124 deleted. 1 kept PDF is still in Ovation's documents "
                + "folder, attached to nothing: Ovation could not read what the store still points at "
                + "(the store file), so it removed no file.")
            #expect(try documents.allFiles().sorted() == [one.relativePath, two.relativePath].sorted())
            #expect(try Self.rows(in: container).invoices == 0)
        }
    }

    @Test("a store held only in memory has no file to read, and says so rather than answering that nothing is pointed at")
    func astoreInMemoryCannotBeChecked() throws {
        let container = try OvationSchema.container(inMemory: true)

        #expect(throws: BackupError.self) { try TestInvoiceDeleter.storeReferences(of: container) }
    }

    // MARK: what it refuses

    @Test("an invoice that is not a test invoice is refused by name, and nothing is removed")
    func arealInvoiceIsRefused() async throws {
        let container = try OvationSchema.container(inMemory: true)
        let context = ModelContext(container)
        let real = Self.invoice(in: context, number: 1_123, sentTo: [["booker@client.example"]])
        let draft = Self.invoice(in: context, number: nil, sentTo: [])
        try context.save()
        let before = try Self.rows(in: container)

        await #expect(throws: TestInvoiceRefusal.reachedTheClient) {
            try await Self.delete(real, in: container, documents: nil)
        }
        await #expect(throws: TestInvoiceRefusal.neverSent) {
            try await Self.delete(draft, in: container, documents: nil)
        }
        #expect(try Self.rows(in: container) == before)
    }

    @Test("a test send beside the invoice's own send that may have gone is refused by name, and nothing is removed")
    func anInvoiceWhoseOwnSendMayHaveGoneIsRefused() async throws {
        try await ScratchStore.with("delete-test-own-send") { url in
            let documents = Self.documents(beside: url)
            let container = try OvationSchema.container(inMemory: true)
            let context = ModelContext(container)
            let kept = try documents.store(Data("a test of it".utf8), extension: "pdf")
            let underWay = Self.invoice(in: context, number: 1_123, sentTo: [[Self.dansOwn]], keeping: [kept])
            underWay.recordSendState(.attempting(Self.attempt))
            let unsure = Self.invoice(in: context, number: 1_124, sentTo: [[Self.dansOwn]])
            unsure.recordSendState(.couldNotDetermine(checkedAt: Self.noon))
            let found = Self.invoice(in: context, number: 1_125, sentTo: [[Self.dansOwn]])
            found.recordSendState(.sent(route: .foundInTheMailbox, at: Self.noon))
            try context.save()
            let before = try Self.rows(in: container)

            await #expect(throws: TestInvoiceRefusal.ownSendUnderWay) {
                try await Self.delete(underWay, in: container, documents: documents)
            }
            await #expect(throws: TestInvoiceRefusal.ownSendUndetermined) {
                try await Self.delete(unsure, in: container, documents: documents)
            }
            await #expect(throws: TestInvoiceRefusal.sentOutsideOvation(.foundInTheMailbox)) {
                try await Self.delete(found, in: container, documents: documents)
            }

            #expect(try Self.rows(in: container) == before)
            #expect(documents.verify(kept) == .verified)
        }
    }

    @Test("a test invoice with a payment put against it is refused, and the payment and the invoice both stand")
    func moneyIsRefused() async throws {
        let container = try OvationSchema.container(inMemory: true)
        let context = ModelContext(container)
        let test = Self.invoice(in: context, number: 1_123, sentTo: [[Self.dansOwn]])
        let payment = Payment(client: test.client, amount: Money(dollars: 100),
                              method: .zelle, receivedOn: .stamping(Self.noon))
        context.insert(payment)
        let allocation = PaymentAllocation(payment: payment, invoice: test, amount: Money(dollars: 100),
                                           allocatedOn: .stamping(Self.noon), source: .recordedWithThePayment)
        context.insert(allocation)
        payment.allocations.append(allocation)
        test.allocations.append(allocation)
        try context.save()
        let before = try Self.rows(in: container)

        await #expect(throws: TestInvoiceRefusal.carriesMoney) {
            try await Self.delete(test, in: container, documents: nil)
        }

        #expect(try Self.rows(in: container) == before)
        #expect(try ModelContext(container).fetchCount(FetchDescriptor<PaymentAllocation>()) == 1)
        #expect(TestInvoiceRefusal.carriesMoney.sentence.contains("payment"))
    }

    @Test("a test invoice that answers for a booking, itself or through a shoot, is refused",
          arguments: ["the invoice", "a shoot"])
    func abookingIsRefused(carrier: String) async throws {
        let container = try OvationSchema.container(inMemory: true)
        let context = ModelContext(container)
        let test = Self.invoice(in: context, number: 1_123, sentTo: [[Self.dansOwn]])
        if carrier == "the invoice" {
            test.bookingKey = "booking-41"
        } else {
            test.shoots[0].bookingKey = "booking-41"
        }
        try context.save()
        let before = try Self.rows(in: container)

        await #expect(throws: TestInvoiceRefusal.answersForABooking) {
            try await Self.delete(test, in: container, documents: nil)
        }

        #expect(try Self.rows(in: container) == before)
        #expect(TestInvoiceRefusal.answersForABooking.sentence.contains("booking"))
    }

    @Test("a test invoice a referral credit was spent on is refused, so the hours are not lost with it")
    func areferralCreditIsRefused() async throws {
        let container = try OvationSchema.container(inMemory: true)
        let context = ModelContext(container)
        let test = Self.invoice(in: context, number: 1_123, sentTo: [[Self.dansOwn]])
        context.insert(ReferralLedgerEntry(
            client: try #require(test.client), hours: Hours(hundredths: -100), occurredOn: .stamping(Self.noon),
            earnedFromBookingKey: nil, spentOnInvoiceID: test.id, note: nil))
        try context.save()

        await #expect(throws: TestInvoiceRefusal.spentAReferralCredit) {
            try await Self.delete(test, in: container, documents: nil)
        }

        #expect(try Self.rows(in: container).invoices == 1)
    }

    @Test("an invoice no longer in the store is refused as that, and every refusal has its own sentence")
    func anInvoiceAlreadyGone() async throws {
        let container = try OvationSchema.container(inMemory: true)
        let context = ModelContext(container)
        let test = Self.invoice(in: context, number: 1_123, sentTo: [[Self.dansOwn]])
        try context.save()
        try await Self.delete(test, in: container, documents: nil)

        await #expect(throws: TestInvoiceRefusal.noSuchInvoice) {
            try await Self.delete(test, in: container, documents: nil)
        }

        let all: [TestInvoiceRefusal] = [.neverSent, .sendNamesNoRecipient, .reachedTheClient,
                                         .ownSendUnderWay, .ownSendUndetermined,
                                         .correctionMayHaveGone, .unsentSendWasToTheClient,
                                         .unsentSendNamesNoRecipient, .carriesMoney, .answersForABooking,
                                         .spentAReferralCredit, .noSuchInvoice, .stillThere]
            + SentRoute.allCases.map(TestInvoiceRefusal.sentOutsideOvation)
        #expect(Set(all.map(\.sentence)).count == all.count)
        // What a refusal made before the save says of the store has to be true of
        // every one of them, and of neither made once the invoice is gone or kept.
        let writesNothing = all.filter { $0 != .noSuchInvoice && $0 != .stillThere }
        #expect(writesNothing.allSatisfy { $0.sentence.hasSuffix("Nothing has been changed.") })
    }

    // MARK: a save that fails

    private struct TheDiskIsFull: Error {}

    /// THE STORE IS IN MEMORY, and only the documents folder is on disk. SwiftData
    /// does not let go of a context dropped with deletes in it, so a store file
    /// would still be held open when the case ended, and nothing here reads the
    /// store's file: a save that failed reaches no PDF.
    @Test("a save that fails with the deletes in it removes nothing, then or at any later save, and no file is touched")
    func afailedSaveLeavesEverything() async throws {
        try await ScratchStore.with("delete-test-failed-save") { url in
            let documents = Self.documents(beside: url)
            let container = try OvationSchema.container(inMemory: true)
            let context = ModelContext(container)
            let kept = try documents.store(Data("the test invoice".utf8), extension: "pdf")
            let unlucky = Self.invoice(in: context, number: 1_123, sentTo: [[Self.dansOwn]], keeping: [kept])
            Self.correct(unlucky, in: context)
            let other = Self.invoice(in: context, number: 1_124, sentTo: [[Self.dansOwn]])
            try context.save()
            let before = try Self.rows(in: container)
            let deleter = TestInvoiceDeleter(modelContainer: container)

            await #expect(throws: TheDiskIsFull.self) {
                try await deleter.delete(
                    unlucky.persistentModelID, documentsRoot: documents.root,
                    stillReferenced: { Issue.record("a failed save must not reach the files"); return [] },
                    saving: { context in
                        #expect(context.deletedModelsArray.count >= 5,
                                "the save failed before the deletes were in it, so this proves nothing")
                        #expect(!context.autosaveEnabled,
                                "a context dropped after a failed save could still save its deletes by itself")
                        throw TheDiskIsFull()
                    })
            }

            #expect(try Self.rows(in: container) == before)
            #expect(documents.verify(kept) == .verified)

            // The same writer saves again, for another invoice, and so does a context
            // of somebody else's. Deletes left where either could carry them out would
            // go with one of these saves.
            _ = try await deleter.delete(other.persistentModelID, documentsRoot: documents.root,
                                         stillReferenced: { [] })
            let elsewhere = ModelContext(container)
            elsewhere.insert(Client(name: "Somebody new", taxStatus: .notExempt))
            try elsewhere.save()

            #expect(try ModelContext(container).fetch(FetchDescriptor<Invoice>()).map(\.number) == [1_123])
            #expect(try Self.rows(in: container)
                == Rows(invoices: 1, lines: 1, shoots: 1, sent: 1, corrections: 1,
                        correctionLines: 1, correctionShoots: 1, clients: 3))
            #expect(documents.verify(kept) == .verified)
        }
    }

    // MARK: a read back that fails, or finds it

    private struct TheStoreWillNotRead: Error {}

    @Test("a read back that fails after the save answers that the delete was saved and not confirmed, and removes no file")
    func areadBackThatFails() async throws {
        try await ScratchStore.with("delete-test-read-back") { url in
            let documents = Self.documents(beside: url)
            let container = try OvationSchema.container(inMemory: true)
            let context = ModelContext(container)
            let kept = try documents.store(Data("the test invoice".utf8), extension: "pdf")
            let test = Self.invoice(in: context, number: 1_123, sentTo: [[Self.dansOwn]], keeping: [kept])
            try context.save()

            let done = try await TestInvoiceDeleter(modelContainer: container).delete(
                test.persistentModelID, documentsRoot: documents.root,
                stillReferenced: { Issue.record("a delete nothing confirmed must not reach the files"); return [] },
                readingBack: { _, _ in throw TheStoreWillNotRead() })

            #expect(done == TestInvoiceDeletion(
                number: 1_123, filesRemoved: 0,
                filesLeft: [kept.relativePath: .couldNotCheck("TheStoreWillNotRead()")],
                notConfirmed: "TheStoreWillNotRead()"))
            #expect(done.sentence
                == "Ovation saved the delete of test invoice 1123, and then could not read the store again "
                + "to confirm it is gone (TheStoreWillNotRead()). Its kept PDF is still in Ovation's "
                + "documents folder.")
            #expect(try ModelContext(container).fetch(FetchDescriptor<Invoice>()).isEmpty,
                    "the save had landed before the read back failed")
            #expect(documents.verify(kept) == .verified)
        }
    }

    @Test("a delete that saved while the store still holds the invoice is refused as that, and no file is touched")
    func theStoreStillHoldsIt() async throws {
        try await ScratchStore.with("delete-test-still-there") { url in
            let documents = Self.documents(beside: url)
            let container = try OvationSchema.container(inMemory: true)
            let context = ModelContext(container)
            let kept = try documents.store(Data("the test invoice".utf8), extension: "pdf")
            let test = Self.invoice(in: context, number: 1_123, sentTo: [[Self.dansOwn]], keeping: [kept])
            try context.save()
            let itsID = test.id
            let itsRow = test.persistentModelID

            await #expect(throws: TestInvoiceRefusal.stillThere) {
                try await TestInvoiceDeleter(modelContainer: container).delete(
                    itsRow, documentsRoot: documents.root,
                    stillReferenced: { Issue.record("an invoice still in the store keeps its files"); return [] },
                    readingBack: { _, id in
                        #expect(id == itsID, "the read back was asked about another invoice")
                        return true
                    })
            }

            #expect(documents.verify(kept) == .verified)
        }
    }

    @Test("a money write queued behind a delete takes the gate once the delete's save lands, not after its file cleanup")
    func amoneyWriteIsNotKeptWaitingOnFiles() async throws {
        try await ScratchStore.with("delete-test-gate-released") { url in
            let documents = Self.documents(beside: url)
            let container = try OvationSchema.container(inMemory: true)
            let context = ModelContext(container)
            let kept = try documents.store(Data("the test invoice".utf8), extension: "pdf")
            let test = Self.invoice(in: context, number: 1_123, sentTo: [[Self.dansOwn]], keeping: [kept])
            try context.save()
            let itsRow = test.persistentModelID

            // The gate is held here first, so the delete and then the writer are
            // queued in that order, and the unlock below hands it to the delete.
            let gate = MoneyWriteGates.gate(for: container)
            await gate.lock()
            let queuedDuringCleanup = OSAllocatedUnfairLock(initialState: [Int]())
            let deleting = Task {
                try await TestInvoiceDeleter(modelContainer: container).delete(
                    itsRow, documentsRoot: documents.root,
                    stillReferenced: {
                        queuedDuringCleanup.withLock { $0.append(gate.waiting) }
                        return []
                    })
            }
            await InvoiceSenderTests.hold(until: { gate.waiting == 1 }, waiting: "the delete to queue")
            let writer = Task { await gate.lock(); gate.unlock() }
            await InvoiceSenderTests.hold(until: { gate.waiting == 2 }, waiting: "the writer to queue")
            gate.unlock()

            let done = try await deleting.value
            await writer.value

            #expect(done == TestInvoiceDeletion(number: 1_123, filesRemoved: 1, filesLeft: [:]))
            #expect(queuedDuringCleanup.withLock { $0 } == [0],
                    "the writer was still queued while the delete cleaned up its files")
        }
    }

    // MARK: the number comes back

    @Test("after the newest invoice is deleted as a test, the next number issued is the one it carried",
          arguments: [[Int64](), [1_123, 1_124]])
    func thenumberIsFreeAgain(realOnes: [Int64]) async throws {
        let container = try OvationSchema.container(inMemory: true)
        let context = ModelContext(container)
        for number in realOnes {
            Self.invoice(in: context, number: number, sentTo: [["booker@client.example"]])
        }
        let newest = (realOnes.max() ?? InvoiceNumberAllocator.sequenceStartsAt - 1) + 1
        let test = Self.invoice(in: context, number: newest, sentTo: [[Self.dansOwn]])
        let draft = Self.invoice(in: context, number: nil, sentTo: [])
        try context.save()
        // An allocator that read the store while the test invoice was in it.
        let allocator = InvoiceNumberAllocator(modelContainer: container)
        await #expect(throws: InvoiceNumberRefusal.alreadyNumbered(existing: newest)) {
            try await allocator.allocate(to: test.persistentModelID)
        }

        try await Self.delete(test, in: container, documents: nil)

        #expect(try await allocator.allocate(to: draft.persistentModelID) == newest)
    }

    // MARK: what Dan is told

    @Test("what the delete came to is one sentence: the number, then any kept PDF left behind with why")
    func thesentence() {
        #expect(TestInvoiceDeletion(number: 1_123, filesRemoved: 2, filesLeft: [:]).sentence
            == "Test invoice 1123 deleted.")
        #expect(TestInvoiceDeletion(number: nil, filesRemoved: 0, filesLeft: [:]).sentence
            == "Test invoice deleted.")
        #expect(TestInvoiceDeletion(number: nil, filesRemoved: 0, filesLeft: [:],
                                    notConfirmed: "the disk went away").sentence
            == "Ovation saved the delete of the test invoice, and then could not read the store again to "
            + "confirm it is gone (the disk went away).")
        #expect(TestInvoiceDeletion(number: 1_123, filesRemoved: 0,
                                    filesLeft: ["aa/one.pdf": .couldNotCheck("the disk went away"),
                                                "bb/two.pdf": .couldNotCheck("the disk went away")],
                                    notConfirmed: "the disk went away").sentence
            == "Ovation saved the delete of test invoice 1123, and then could not read the store again to "
            + "confirm it is gone (the disk went away). Its 2 kept PDFs are still in Ovation's "
            + "documents folder.")
        #expect(TestInvoiceDeletion(number: 1_123, filesRemoved: 0,
                                    filesLeft: ["aa/one.pdf": .noDocumentsFolder,
                                                "bb/two.pdf": .noDocumentsFolder]).sentence
            == "Test invoice 1123 deleted. 2 kept PDFs are still in Ovation's documents folder, attached "
            + "to nothing: this launch has no documents folder to remove it from.")
    }

    @Test("a kept PDF left because the saved records could not be asked about it says so, not that the store could not be read")
    func recordsUnreadableIsItsOwnReason() {
        #expect(TestInvoiceDeletion(number: 1_123, filesRemoved: 0,
                                    filesLeft: ["aa/one.pdf": .couldNotAskRecords("the disk went away")]).sentence
            == "Test invoice 1123 deleted. 1 kept PDF is still in Ovation's documents folder, attached to "
            + "nothing: Ovation could not read the saved records to check that none names it (the disk went "
            + "away), so it was not removed.")
    }

    // MARK: fixtures

    private struct Rows: Equatable {
        var invoices: Int
        var lines: Int
        var shoots: Int
        var sent: Int
        var corrections: Int
        var correctionLines: Int
        var correctionShoots: Int
        var clients: Int
    }

    /// Counted through a context that never held the delete.
    private static func rows(in container: ModelContainer) throws -> Rows {
        let context = ModelContext(container)
        return Rows(invoices: try context.fetchCount(FetchDescriptor<Invoice>()),
                    lines: try context.fetchCount(FetchDescriptor<LineItem>()),
                    shoots: try context.fetchCount(FetchDescriptor<Shoot>()),
                    sent: try context.fetchCount(FetchDescriptor<SentMessage>()),
                    corrections: try context.fetchCount(FetchDescriptor<InvoiceCorrection>()),
                    correctionLines: try context.fetchCount(FetchDescriptor<CorrectionLine>()),
                    correctionShoots: try context.fetchCount(FetchDescriptor<CorrectionShoot>()),
                    clients: try context.fetchCount(FetchDescriptor<Client>()))
    }

    private static func documents(beside store: URL) -> DocumentStore {
        DocumentStore(root: store.deletingLastPathComponent()
            .appending(path: "documents", directoryHint: .isDirectory))
    }

    /// An invoice with one line and one shoot, a client of its own, and one sent
    /// record for each list of recipients, the first as the invoice and the rest as
    /// reminders, each keeping the PDF at its place in `keeping` where there is one.
    @discardableResult
    private static func invoice(in context: ModelContext, number: Int64?, sentTo sends: [[String]],
                                keeping documents: [DocumentReference] = [],
                                clientHasAddresses: Bool = true) -> Invoice {
        let client = Client(name: "Cedar Hill Youth Orchestra", taxStatus: .notExempt)
        if clientHasAddresses {
            client.setEmail("booker@client.example")
            client.setContractEmail("accounts@client.example")
        }
        context.insert(client)
        let invoice = Invoice(client: client, kind: .photography, invoiceDate: .stamping(noon),
                              hourlyRate: Money(dollars: 250), taxRate: .newYorkCity, createdOn: nil)
        context.insert(invoice)
        invoice.number = number
        let shoot = Shoot(name: "Spring gala", when: .dayOnly(.stamping(noon)), venue: nil)
        invoice.add(shoot)
        invoice.add(LineItem.flat(Money(dollars: 100), describedAs: "Photography"))
        for (index, recipients) in sends.enumerated() {
            let message = SentMessage(kind: index == 0 ? .invoice : .reminder, recipients: recipients, copied: [],
                                      sentAt: noon.addingTimeInterval(TimeInterval(index) * 60),
                                      subject: "Invoice", gmailThreadID: nil, messageID: nil, gmailMessageID: nil,
                                      document: index < documents.count ? documents[index] : nil,
                                      figures: nil)
            context.insert(message)
            message.invoice = invoice
        }
        if !sends.isEmpty { invoice.recordSendState(.sent(route: .ovationSentIt, at: noon)) }
        return invoice
    }

    /// Dan's answer that a send of the invoice addressed to `destination` did not go.
    private static func answer(on invoice: Invoice, to destination: [String],
                               keeping document: DocumentReference? = nil, in context: ModelContext) {
        UnsentAnswer.record(.correction, clearing: SendAttempt(destination: destination, copied: [], wasRedirected: false,
                                                               renderSHA256: document?.sha256 ?? "0f",
                                                               startedAt: noon, document: document),
                            on: invoice, in: context)
    }

    /// A correction waiting on the invoice, with a line and a shoot of its own.
    @discardableResult
    private static func correct(_ invoice: Invoice, in context: ModelContext) -> InvoiceCorrection {
        let correction = InvoiceCorrection(openedOn: .stamping(noon))
        context.insert(correction)
        correction.invoice = invoice
        let line = CorrectionLine(id: UUID())
        context.insert(line)
        line.correction = correction
        let shoot = CorrectionShoot(id: UUID())
        context.insert(shoot)
        shoot.correction = correction
        return correction
    }

    @discardableResult
    private static func delete(_ invoice: Invoice, in container: ModelContainer,
                               documents: DocumentStore?) async throws -> TestInvoiceDeletion {
        try await TestInvoiceDeleter(modelContainer: container).delete(
            invoice.persistentModelID, documentsRoot: documents?.root,
            stillReferenced: { try TestInvoiceDeleter.storeReferences(of: container) })
    }
}
