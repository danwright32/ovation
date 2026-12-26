import Foundation
import SwiftData
import Testing

/// ovation#914, PRD 2 and 2a. File > New invoice, and what the invoice screen offers
/// on the draft it makes: an existing client, a kind and the date of the work, each
/// refused by the send gate's own sentence until it is set.
@MainActor
struct NewInvoiceTests {

    /// Noon in New York on 2026-11-12.
    private static let noon = Date(timeIntervalSince1970: 1_794_502_800)
    private static let today = BusinessDate.stamping(noon)

    private static func day(_ key: String) throws -> BusinessDate {
        try #require(BusinessCalendar.day(forKey: key))
    }

    private static func problems() -> ProblemsStore {
        ProblemsStore(journal: InMemoryProblemsJournal())
    }

    /// A store holding these clients, each with an address and an answered tax
    /// status, so nothing about a client stands between a finished draft and Review.
    private static func store(clients names: [String] = ["Gallery Nine"]) throws
        -> (ModelContainer, [PersistentIdentifier]) {
        let container = try OvationSchema.container(inMemory: true)
        let context = container.mainContext
        var made: [Client] = []
        for name in names {
            let client = Client(name: name, taxStatus: .notExempt)
            client.setEmail("accounts@\(name.lowercased().filter(\.isLetter)).example")
            context.insert(client)
            made.append(client)
        }
        try context.save()
        return (container, made.map(\.persistentModelID))
    }

    private static func invoice(_ id: PersistentIdentifier,
                                in container: ModelContainer) throws -> Invoice? {
        try ModelContext(container).fetch(FetchDescriptor<Invoice>())
            .first { $0.persistentModelID == id }
    }

    /// The screen as the app builds it: through the list source, over the store.
    private static func screen(_ id: PersistentIdentifier, in container: ModelContainer,
                               launch: LaunchCutoff = .beforeAnyFixture) throws
        -> InvoiceScreenPresenter {
        let source = InvoiceListSource(over: container, problems: problems(), now: { noon })
        defer { source.stop() }
        return try #require(source.screen(for: id, footer: .fixed, launch: launch, documentsRoot: nil))
    }

    /// A press of the menu command, waited for, and the draft it asked the shell to open.
    private static func press(_ command: NewInvoiceCommand, in container: ModelContainer,
                              problems: ProblemsStore) async throws -> PersistentIdentifier {
        await command.press(now: noon, container: container, problems: problems)?.value
        return try #require(command.asked, "the press asked the shell to open nothing")
    }

    private static func addLine(_ amount: Money, to id: PersistentIdentifier,
                                in container: ModelContainer) async throws {
        let context = container.mainContext
        let type = ServiceType(name: "Print, 16 by 20", role: .ordinary, defaultUnitAmount: amount)
        context.insert(type)
        try context.save()
        try await InvoiceLineWriter(modelContainer: container)
            .addLine(ofType: type.persistentModelID, amount: amount, to: id, on: .stamping(Self.noon))
    }

    // MARK: the command

    @Test("New invoice makes a blank draft from scratch and asks the shell to open it")
    func newInvoiceMakesADraftAndAsksForItToBeOpened() async throws {
        let (container, _) = try Self.store()
        let command = NewInvoiceCommand()
        let problems = Self.problems()

        let id = try await Self.press(command, in: container, problems: problems)

        let made = try #require(try Self.invoice(id, in: container))
        #expect(made.wasMadeFromScratch)
        #expect(made.client == nil)
        #expect(made.kind == .fromScratchBeforeItIsChosen)
        #expect(made.invoiceDate == nil)
        #expect(made.createdOn == Self.today)
        #expect(made.hourlyRate == Pricing.standardHourlyRate)
        #expect(problems.open.isEmpty)
        #expect(try ModelContext(container).fetch(FetchDescriptor<Client>()).count == 1,
                "New invoice made a client")
    }

    @Test("each press makes its own draft, so a second press asks for a different one")
    func eachPressMakesItsOwnDraft() async throws {
        let (container, _) = try Self.store()
        let command = NewInvoiceCommand()

        let first = try await Self.press(command, in: container, problems: Self.problems())
        let second = try await Self.press(command, in: container, problems: Self.problems())

        #expect(first != second)
        #expect(try ModelContext(container).fetch(FetchDescriptor<Invoice>()).count == 2)
    }

    @Test("with no store open New invoice says why, makes nothing and asks for nothing")
    func withNoStoreNewInvoiceSaysWhy() async throws {
        let command = NewInvoiceCommand()
        let problems = Self.problems()

        #expect(command.whyItCannotRun(container: nil) == NoStoreOpen.sentence)
        let started = command.press(now: Self.noon, container: nil, problems: problems)

        #expect(started == nil)
        #expect(command.asked == nil)
        let said = try #require(problems.open.first { $0.kind == .newInvoiceNotMade })
        #expect(said.sentence == NoStoreOpen.sentence)
    }

    @Test("while a sheet is open over the invoice New invoice is refused with the shell's reason and makes nothing")
    func whileTheScreenIsBusyNewInvoiceIsRefused() async throws {
        let (container, _) = try Self.store()
        let command = NewInvoiceCommand()
        let problems = Self.problems()
        command.whyTheScreenIsBusy = "A review is open. Close it before starting a new invoice."

        #expect(command.whyItCannotRun(container: container) == command.whyTheScreenIsBusy)
        #expect(command.press(now: Self.noon, container: container, problems: problems) == nil)
        #expect(try ModelContext(container).fetch(FetchDescriptor<Invoice>()).isEmpty)

        command.whyTheScreenIsBusy = nil
        #expect(command.whyItCannotRun(container: container) == nil)
    }

    // MARK: the head of the draft

    @Test("the client picker lists every client the store holds and no other, by name")
    func theClientPickerListsOnlyTheClientsHeld() async throws {
        let (container, clients) = try Self.store(clients: ["Larkspur Strings", "Gallery Nine", "atelier Brun"])
        let (elsewhere, _) = try Self.store(clients: ["Somebody Else"])
        _ = elsewhere
        let id = try await Self.press(NewInvoiceCommand(), in: container, problems: Self.problems())

        let head = try #require(try Self.screen(id, in: container).fromScratch)

        let listed = try #require(head.clients)
        #expect(listed.map(\.name) == ["atelier Brun", "Gallery Nine", "Larkspur Strings"])
        #expect(Set(listed.map(\.id)) == Set(clients))
        #expect(!head.clientIsChosen)
        #expect(listed.allSatisfy { !$0.isCurrent })
    }

    // MARK: clients that could not be read

    /// A source over this store whose read of a screen's clients fails, which a
    /// real store cannot be asked to do.
    private static func sourceThatCannotReadClients(over container: ModelContainer,
                                                    problems: ProblemsStore) -> InvoiceListSource {
        InvoiceListSource(
            read: {
                let reader = ModelContext(container)
                return (invoices: try reader.fetch(FetchDescriptor<Invoice>()),
                        clients: try reader.fetch(FetchDescriptor<Client>()))
            },
            problems: problems, sendsUnderWay: SendsUnderWay(), sentMatch: .allPassed, now: { noon },
            readingFrom: container,
            readClients: { _ in throw CocoaError(.fileReadUnknown) })
    }

    @Test("a draft whose clients could not be read opens with no client list, never an empty one, and the failure is reported")
    func clientsThatCouldNotBeReadAreNotAnEmptyList() async throws {
        let (container, _) = try Self.store(clients: ["Gallery Nine", "Larkspur Strings"])
        let id = try await Self.press(NewInvoiceCommand(), in: container, problems: Self.problems())
        let problems = Self.problems()
        let source = Self.sourceThatCannotReadClients(over: container, problems: problems)
        defer { source.stop() }
        #expect(problems.open.isEmpty, "something was wrong before the screen was read")

        let screen = try #require(source.screen(for: id, footer: .fixed, launch: .beforeAnyFixture, documentsRoot: nil),
                                  "the draft did not open at all")

        let head = try #require(screen.fromScratch)
        #expect(head.clients == nil, "clients that were never read were handed over as a list")
        #expect(problems.open.map(\.kind) == [ProblemKind.invoicesUnreadable], "the failure was not reported")
        #expect(problems.open.first?.sentence.contains("could not read the clients") == true)
    }

    @Test("a clients read that works again takes back the notice that they could not be read")
    func aClientsReadThatWorksAgainSettlesItsNotice() async throws {
        let (container, _) = try Self.store(clients: ["Gallery Nine"])
        let id = try await Self.press(NewInvoiceCommand(), in: container, problems: Self.problems())
        let problems = Self.problems()
        var clientsFail = true
        let source = InvoiceListSource(
            read: {
                let reader = ModelContext(container)
                return (invoices: try reader.fetch(FetchDescriptor<Invoice>()),
                        clients: try reader.fetch(FetchDescriptor<Client>()))
            },
            problems: problems, sendsUnderWay: SendsUnderWay(), sentMatch: .allPassed, now: { Self.noon },
            readingFrom: container,
            readClients: { reader in
                if clientsFail { throw CocoaError(.fileReadUnknown) }
                return try reader.fetch(FetchDescriptor<Client>())
            })
        defer { source.stop() }

        _ = source.screen(for: id, footer: .fixed, launch: .beforeAnyFixture, documentsRoot: nil)
        #expect(problems.open.count == 1, "the failed read was not reported")
        clientsFail = false
        _ = source.screen(for: id, footer: .fixed, launch: .beforeAnyFixture, documentsRoot: nil)

        #expect(problems.open.isEmpty, "the clients were read and the notice that they could not be still stands")
    }

    /// TWO FAILURES ARE TWO PROBLEMS. `ProblemsStore.raise` keys on kind plus
    /// subject and overwrites the sentence, so a clients read raised under the
    /// list read's own key would leave only whichever spoke last.
    @Test("a failed clients read and a failed list read each keep their own sentence")
    func aFailedClientsReadDoesNotReplaceAFailedListRead() async throws {
        let (container, _) = try Self.store(clients: ["Gallery Nine"])
        let id = try await Self.press(NewInvoiceCommand(), in: container, problems: Self.problems())
        let problems = Self.problems()
        var listFails = false
        let source = InvoiceListSource(
            read: {
                if listFails { throw CocoaError(.fileReadUnknown) }
                let reader = ModelContext(container)
                return (invoices: try reader.fetch(FetchDescriptor<Invoice>()),
                        clients: try reader.fetch(FetchDescriptor<Client>()))
            },
            problems: problems, sendsUnderWay: SendsUnderWay(), sentMatch: .allPassed, now: { Self.noon },
            readingFrom: container,
            readClients: { _ in throw CocoaError(.fileReadUnknown) })
        defer { source.stop() }

        _ = source.screen(for: id, footer: .fixed, launch: .beforeAnyFixture, documentsRoot: nil)
        listFails = true
        source.reread()

        let sentences = problems.open.map(\.sentence)
        #expect(sentences.count == 2, "one failed read's sentence took the place of the other's")
        #expect(sentences.contains { $0.contains("could not read the clients") })
    }

    /// THE CONTROL. A store holding no client is read, and holds none: an empty
    /// list and no report, which the case above must not be mistaken for.
    @Test("a store with no client at all gives an empty list and reports nothing")
    func astoreWithNoClientIsAnEmptyListAndNoReport() async throws {
        let (container, _) = try Self.store(clients: [])
        let id = try await Self.press(NewInvoiceCommand(), in: container, problems: Self.problems())
        let problems = Self.problems()
        let source = InvoiceListSource(over: container, problems: problems, now: { Self.noon })
        defer { source.stop() }

        let head = try #require(source.screen(for: id, footer: .fixed,
                                              launch: .beforeAnyFixture, documentsRoot: nil)?.fromScratch)

        #expect(head.clients == [])
        #expect(problems.open.isEmpty)
    }

    @Test("a draft that has a client is still read as having one when the clients could not be read, so leaving it is not leaving a blank draft")
    func achosenClientIsKnownWithoutTheList() async throws {
        let (container, clients) = try Self.store(clients: ["Gallery Nine", "Larkspur Strings"])
        let id = try await Self.press(NewInvoiceCommand(), in: container, problems: Self.problems())
        try await FromScratchDrafter(modelContainer: container).apply(.client(clients[1]), to: id)
        let source = Self.sourceThatCannotReadClients(over: container, problems: Self.problems())
        defer { source.stop() }

        let screen = try #require(source.screen(for: id, footer: .fixed, launch: .beforeAnyFixture, documentsRoot: nil))

        #expect(screen.client == "Larkspur Strings")
        let head = try #require(screen.fromScratch)
        #expect(head.clients == nil)
        #expect(head.clientIsChosen)
    }

    @Test("an invoice that is not a draft from scratch reads no clients, so their read failing reports nothing")
    func aninvoiceThatChoosesNoClientNeverReadsThem() async throws {
        let (container, clients) = try Self.store(clients: ["Gallery Nine"])
        let id = try await Self.press(NewInvoiceCommand(), in: container, problems: Self.problems())
        try await FromScratchDrafter(modelContainer: container).apply(.client(clients[0]), to: id)
        let context = ModelContext(container)
        let invoice = try #require(try context.fetch(FetchDescriptor<Invoice>()).first)
        invoice.number = 1042
        invoice.recordSendState(.sent(route: .billedInQuickBooks, at: Self.noon))
        try context.save()
        let problems = Self.problems()
        let source = Self.sourceThatCannotReadClients(over: container, problems: problems)
        defer { source.stop() }

        let screen = try #require(source.screen(for: id, footer: .fixed, launch: .beforeAnyFixture, documentsRoot: nil))

        #expect(screen.fromScratch == nil)
        #expect(problems.open.isEmpty)
    }

    @Test("the kind picker offers exactly the kinds an invoice can be given, and none is chosen on a new draft")
    func theKindPickerOffersTheVocabulary() async throws {
        let (container, _) = try Self.store()
        let id = try await Self.press(NewInvoiceCommand(), in: container, problems: Self.problems())

        let head = try #require(try Self.screen(id, in: container).fromScratch)

        #expect(head.kinds.map(\.kind) == [.photography, .printSale, .licensing, .other])
        #expect(head.kinds.map(\.kind) == InvoiceKind.offered)
        #expect(head.kinds.map(\.says) == ["Photography", "Print sale", "Licensing", "Other"])
        #expect(head.kind == nil)
        #expect(head.workDay == nil)
    }

    @Test("a new draft says under its heading that no kind is chosen and no date is given")
    func anewDraftSaysWhatItLacks() async throws {
        let (container, _) = try Self.store()
        let id = try await Self.press(NewInvoiceCommand(), in: container, problems: Self.problems())

        let screen = try Self.screen(id, in: container)

        #expect(screen.client == "No client")
        #expect(screen.shoot == "No kind chosen, no date given")
        #expect(screen.shoots.isEmpty, "a draft from scratch offered shoot times")
    }

    @Test("a booked draft, and an invoice already sent, are offered no client, kind or date to choose")
    func onlyAnUnsentDraftFromScratchIsOfferedTheHead() async throws {
        let (container, clients) = try Self.store()
        let context = container.mainContext
        let client = try #require(try context.fetch(FetchDescriptor<Client>()).first)
        let booked = Invoice.draft(for: client, kind: .fromABooking, workDay: Self.today,
                                   at: Money(dollars: 250), createdOn: Self.today)
        context.insert(booked)
        booked.add(Shoot(name: "Autumn Evensong", when: .dayOnly(Self.today), venue: "St Anne's"))
        let sent = Invoice.draft(for: client, kind: .printSale, workDay: Self.today,
                                 at: Money(dollars: 250), createdOn: Self.today)
        context.insert(sent)
        sent.number = 1042
        sent.recordSendState(.sent(route: .billedInQuickBooks, at: Self.noon))
        try context.save()
        _ = clients

        #expect(try Self.screen(booked.persistentModelID, in: container).fromScratch == nil)
        let sentScreen = try Self.screen(sent.persistentModelID, in: container)
        #expect(sentScreen.fromScratch == nil)
        #expect(sentScreen.shoot == "Print sale, 12 Nov 2026",
                "a sent invoice from scratch no longer says what it was for and when")
    }

    // MARK: choosing

    @Test("choosing a kind clears the kind's refusal and marks the kind chosen")
    func choosingAKindClearsItsRefusal() async throws {
        let (container, _) = try Self.store()
        let id = try await Self.press(NewInvoiceCommand(), in: container, problems: Self.problems())
        #expect(try #require(try Self.invoice(id, in: container)).refusals.contains(.kindNotChosen))

        try await FromScratchDrafter(modelContainer: container).apply(.kind(.licensing), to: id)

        #expect(try #require(try Self.invoice(id, in: container)).kind == .licensing)
        #expect(!(try #require(try Self.invoice(id, in: container)).refusals.contains(.kindNotChosen)))
        let head = try #require(try Self.screen(id, in: container).fromScratch)
        #expect(head.kind == "Licensing")
        #expect(head.kinds.filter(\.isCurrent).map(\.kind) == [.licensing])
    }

    @Test("giving the date of the work clears the date's refusal and dates the invoice")
    func givingTheDateClearsItsRefusal() async throws {
        let (container, _) = try Self.store()
        let id = try await Self.press(NewInvoiceCommand(), in: container, problems: Self.problems())
        #expect(try #require(try Self.invoice(id, in: container)).refusals.contains(.workDateNotGiven))
        let workDay = try Self.day("2026-11-10")

        try await FromScratchDrafter(modelContainer: container).apply(.workDay(workDay), to: id)

        let dated = try #require(try Self.invoice(id, in: container))
        #expect(dated.invoiceDate == workDay)
        #expect(!dated.refusals.contains(.workDateNotGiven))
        #expect(try #require(try Self.screen(id, in: container).fromScratch).workDay == "10 Nov 2026")
    }

    @Test("choosing a client puts the client on the draft and marks it chosen in the picker")
    func choosingAClientPutsItOnTheDraft() async throws {
        let (container, clients) = try Self.store(clients: ["Gallery Nine", "Larkspur Strings"])
        let id = try await Self.press(NewInvoiceCommand(), in: container, problems: Self.problems())

        try await FromScratchDrafter(modelContainer: container).apply(.client(clients[1]), to: id)

        let screen = try Self.screen(id, in: container)
        #expect(screen.client == "Larkspur Strings")
        let head = try #require(screen.fromScratch)
        #expect(head.clientIsChosen)
        #expect(head.clients?.filter(\.isCurrent).map(\.name) == ["Larkspur Strings"])
    }

    @Test("Review is refused in the gate's own sentence until the date, the kind and the client are all set")
    func reviewIsRefusedUntilAllThreeAreSet() async throws {
        let (container, clients) = try Self.store()
        let id = try await Self.press(NewInvoiceCommand(), in: container, problems: Self.problems())
        try await Self.addLine(Money(dollars: 400), to: id, in: container)
        let drafter = FromScratchDrafter(modelContainer: container)

        var screen = try Self.screen(id, in: container)
        #expect(!screen.mayReview)
        #expect(screen.refusal == ReviewGate.sentence(for: .workDateNotGiven))

        try await drafter.apply(.workDay(try Self.day("2026-11-10")), to: id)
        screen = try Self.screen(id, in: container)
        #expect(!screen.mayReview)
        #expect(screen.refusal == ReviewGate.sentence(for: .kindNotChosen))

        try await drafter.apply(.kind(.printSale), to: id)
        screen = try Self.screen(id, in: container)
        #expect(!screen.mayReview)
        #expect(screen.refusal == ReviewGate.sentence(forCannotBeDrawn: .noClient))

        try await drafter.apply(.client(clients[0]), to: id)
        screen = try Self.screen(id, in: container)
        #expect(screen.refusal == nil)
        #expect(screen.mayReview)
    }

    @Test("a draft dated before launch day is refused in the launch rule's sentence, and one dated on it is not")
    func adraftDatedBeforeLaunchDayIsRefused() async throws {
        let (container, clients) = try Self.store()
        let id = try await Self.press(NewInvoiceCommand(), in: container, problems: Self.problems())
        try await Self.addLine(Money(dollars: 400), to: id, in: container)
        let drafter = FromScratchDrafter(modelContainer: container)
        try await drafter.apply(.client(clients[0]), to: id)
        try await drafter.apply(.kind(.printSale), to: id)
        let launch = LaunchCutoff.confirmed(try #require(LaunchDay(dayKey: "2026-11-01")))

        try await drafter.apply(.workDay(try Self.day("2026-10-31")), to: id)
        let before = try Self.screen(id, in: container, launch: launch)
        #expect(!before.mayReview)
        #expect(before.refusal == ReviewGate.sentence(for: .workBeforeLaunchDay))

        try await drafter.apply(.workDay(try Self.day("2026-11-01")), to: id)
        #expect(try Self.screen(id, in: container, launch: launch).mayReview)
    }

    @Test("the due date follows the client's standing terms and the date of the work, and a due date set by hand stays")
    func theDueDateFollowsTheStandingTerms() async throws {
        let (container, clients) = try Self.store(clients: ["Gallery Nine", "Larkspur Strings"])
        let context = container.mainContext
        let thirty = try #require(try context.fetch(FetchDescriptor<Client>())
            .first { $0.persistentModelID == clients[1] })
        thirty.paymentTermDays = 30
        try context.save()
        let id = try await Self.press(NewInvoiceCommand(), in: container, problems: Self.problems())
        let drafter = FromScratchDrafter(modelContainer: container)
        let workDay = try Self.day("2026-11-10")

        try await drafter.apply(.workDay(workDay), to: id)
        #expect(try #require(try Self.invoice(id, in: container)).dueDate == nil,
                "a due date was counted with no client to take terms from")
        try await drafter.apply(.client(clients[0]), to: id)
        #expect(try #require(try Self.invoice(id, in: container)).dueDate
                == BusinessCalendar.day(14, after: workDay))
        try await drafter.apply(.client(clients[1]), to: id)
        #expect(try #require(try Self.invoice(id, in: container)).dueDate
                == BusinessCalendar.day(30, after: workDay))

        let byHand = try Self.day("2026-12-25")
        try await InvoiceDueDateWriter(modelContainer: container).setDueDate(byHand, on: id)
        try await drafter.apply(.workDay(try Self.day("2026-11-11")), to: id)
        #expect(try #require(try Self.invoice(id, in: container)).dueDate == byHand)
    }

    // MARK: what the writer refuses

    @Test("a kind that cannot be offered is refused and the draft keeps the kind it had")
    func akindNotOfferedIsRefused() async throws {
        let (container, _) = try Self.store()
        let id = try await Self.press(NewInvoiceCommand(), in: container, problems: Self.problems())
        let drafter = FromScratchDrafter(modelContainer: container)
        try await drafter.apply(.kind(.other), to: id)

        await #expect(throws: FromScratchChangeRefusal.kindNotOffered) {
            try await drafter.apply(.kind(.notRecorded), to: id)
        }
        #expect(try #require(try Self.invoice(id, in: container)).kind == .other)
    }

    @Test("a client the store does not hold is refused and the draft keeps no client")
    func aclientNotHeldIsRefused() async throws {
        let (container, _) = try Self.store()
        let (elsewhere, foreign) = try Self.store(clients: ["Somebody Else"])
        _ = elsewhere
        let id = try await Self.press(NewInvoiceCommand(), in: container, problems: Self.problems())

        await #expect(throws: FromScratchChangeRefusal.clientNotHeld) {
            try await FromScratchDrafter(modelContainer: container).apply(.client(foreign[0]), to: id)
        }
        #expect(try #require(try Self.invoice(id, in: container)).client == nil)
    }

    @Test("a booked draft and a sent invoice refuse a change of client, kind or date and keep what they had")
    func abookedDraftAndASentInvoiceRefuseTheHeadsChanges() async throws {
        let (container, clients) = try Self.store(clients: ["Gallery Nine", "Larkspur Strings"])
        let context = container.mainContext
        let client = try #require(try context.fetch(FetchDescriptor<Client>())
            .first { $0.persistentModelID == clients[0] })
        let booked = Invoice.draft(for: client, kind: .fromABooking, workDay: Self.today,
                                   at: Money(dollars: 250), createdOn: Self.today)
        context.insert(booked)
        booked.add(Shoot(name: "Autumn Evensong", when: .dayOnly(Self.today), venue: "St Anne's"))
        let sent = Invoice.draft(for: client, kind: .printSale, workDay: Self.today,
                                 at: Money(dollars: 250), createdOn: Self.today)
        context.insert(sent)
        sent.number = 1042
        sent.recordSendState(.sent(route: .billedInQuickBooks, at: Self.noon))
        try context.save()
        let drafter = FromScratchDrafter(modelContainer: container)
        let changes: [FromScratchChange] = [
            .client(clients[1]), .kind(.licensing), .workDay(try Self.day("2026-11-01")),
        ]

        for change in changes {
            await #expect(throws: FromScratchChangeRefusal.notMadeFromScratch) {
                try await drafter.apply(change, to: booked.persistentModelID)
            }
            await #expect(throws: FromScratchChangeRefusal.alreadySent) {
                try await drafter.apply(change, to: sent.persistentModelID)
            }
        }
        for id in [booked.persistentModelID, sent.persistentModelID] {
            let kept = try #require(try Self.invoice(id, in: container))
            #expect(kept.client?.name == "Gallery Nine")
            #expect(kept.invoiceDate == Self.today)
        }
        #expect(try #require(try Self.invoice(booked.persistentModelID, in: container)).kind == .photography)
        #expect(try #require(try Self.invoice(sent.persistentModelID, in: container)).kind == .printSale)
    }

    /// What of the current client's can sit on a draft.
    enum TheClients: String, CaseIterable, Sendable { case money, credit }

    @Test("a draft carrying its client's money or credit refuses another client in its own sentence, and keeps the client it had",
          arguments: TheClients.allCases)
    func adraftCarryingItsClientsMoneyRefusesAnotherClient(carrying: TheClients) async throws {
        let (container, clients) = try Self.store(clients: ["Gallery Nine", "Larkspur Strings"])
        let id = try await Self.press(NewInvoiceCommand(), in: container, problems: Self.problems())
        let drafter = FromScratchDrafter(modelContainer: container)
        try await drafter.apply(.client(clients[0]), to: id)
        let context = container.mainContext
        let draft = try #require(try context.fetch(FetchDescriptor<Invoice>())
            .first { $0.persistentModelID == id })
        switch carrying {
        case .money:
            let payment = Payment(client: draft.client, amount: Money(dollars: 100), method: .zelle,
                                  receivedOn: Self.today)
            context.insert(payment)
            context.insert(PaymentAllocation(payment: payment, invoice: draft, amount: Money(dollars: 100),
                                             allocatedOn: Self.today, source: .recordedWithThePayment))
        case .credit:
            draft.referralCredit = try #require(
                ReferralCredit(hours: Hours(hundredths: 100), at: Pricing.standardHourlyRate,
                               earnedFrom: nil))
        }
        try context.save()

        await #expect(throws: FromScratchChangeRefusal.carriesTheClientsMoney) {
            try await drafter.apply(.client(clients[1]), to: id)
        }

        #expect(try #require(try Self.invoice(id, in: container)).client?.name == "Gallery Nine")
        #expect(FromScratchChangeRefusal.carriesTheClientsMoney.sentence
                == "This invoice has the current client's money or credit on it. Take "
                + "that off before choosing another client.")
    }

    @Test("a draft whose first send may have gone out keeps its client, before Mark unsent and after, and still takes a kind")
    func adraftThatMayHaveGoneKeepsItsClient() async throws {
        let (container, clients) = try Self.store(clients: ["Gallery Nine", "Larkspur Strings"])
        let id = try await Self.press(NewInvoiceCommand(), in: container, problems: Self.problems())
        let drafter = FromScratchDrafter(modelContainer: container)
        try await drafter.apply(.client(clients[0]), to: id)
        try await drafter.apply(.client(clients[1]), to: id)
        try await drafter.apply(.client(clients[0]), to: id)
        let context = ModelContext(container)
        let sending = try #require(try context.fetch(FetchDescriptor<Invoice>()).first { $0.persistentModelID == id })
        sending.number = 1_042
        sending.recordSendState(.attempting(SendAttempt(destination: ["office@gallerynine.example"], copied: [], wasRedirected: false,
                                                        renderSHA256: "abc", startedAt: Self.noon, document: nil)))
        try context.save()
        await #expect(throws: FromScratchChangeRefusal.alreadySent) {
            try await drafter.apply(.client(clients[1]), to: id)
        }

        try await SendSettler(modelContainer: container).markNotSent(id)
        await #expect(throws: FromScratchChangeRefusal.mayHaveGoneToTheClient) {
            try await drafter.apply(.client(clients[1]), to: id)
        }
        #expect(FromScratchChangeRefusal.mayHaveGoneToTheClient.sentence
                == "This invoice may already have gone out to its client, so it cannot be put under another one.")

        try await drafter.apply(.client(clients[0]), to: id)
        try await drafter.apply(.kind(.licensing), to: id)
        let kept = try #require(try Self.invoice(id, in: container))
        #expect(kept.client?.name == "Gallery Nine")
        #expect(kept.kind == .licensing)
    }

    @Test("while Gmail shows a draft made from scratch went out, its kind, its date and its client are not changed, and the refusal says why")
    func afoundDraftKeepsItsHeading() async throws {
        let (container, clients) = try Self.store()
        let id = try await Self.press(NewInvoiceCommand(), in: container, problems: Self.problems())
        let drafter = FromScratchDrafter(modelContainer: container)
        try await drafter.apply(.client(clients[0]), to: id)
        try await drafter.apply(.kind(.printSale), to: id)
        let before = try #require(try Self.invoice(id, in: container)).charges
        let today = BusinessDate.stamping(Self.noon)
        let went = GmailShowsItWent(sentence: FoundNotRecorded.band(number: nil, foundAt: Self.noon, readOn: today))

        for change in [FromScratchChange.kind(.licensing), .workDay(try Self.day("2026-11-10")), .client(clients[0])] {
            await #expect(throws: went) {
                try await drafter.apply(change, to: id, on: today, foundNotRecorded: { _, _ in FoundSend(at: Self.noon) })
            }
        }
        #expect(try #require(try Self.invoice(id, in: container)).charges == before)

        try await drafter.apply(.kind(.licensing), to: id, on: today, foundNotRecorded: { _, _ in nil })
        #expect(try #require(try Self.invoice(id, in: container)).kind == .licensing)
    }

    // MARK: what the list shows for one

    /// The list's row for this invoice and the band it sits in, as the app reads them.
    private static func listed(_ id: PersistentIdentifier, in container: ModelContainer) throws
        -> (band: InvoiceBand, row: InvoiceListPresenter.Row) {
        let source = InvoiceListSource(over: container, problems: problems(), now: { noon })
        defer { source.stop() }
        let bands = try #require(source.list, "the list could not be read").bands
        let band = try #require(bands.first { $0.rows.contains { $0.invoiceID == id } },
                                "the list holds no row for the draft")
        return (band.band, try #require(band.rows.first { $0.invoiceID == id }))
    }

    @Test("a draft from scratch kept with no line sits with the drafts to send, says it has no price rather than comped, and offers Add a line until it has one, then Send")
    func adraftKeptWithNoLineIsListedAsADraftWithNoPrice() async throws {
        let (container, clients) = try Self.store()
        let id = try await Self.press(NewInvoiceCommand(), in: container, problems: Self.problems())
        let drafter = FromScratchDrafter(modelContainer: container)
        try await drafter.apply(.client(clients[0]), to: id)

        // With a client alone the first thing missing is the date, which the row names.
        #expect(try Self.listed(id, in: container).row.action == InvoiceListPresenter.Action.addDate)

        try await drafter.apply(.kind(.printSale), to: id)
        try await drafter.apply(.workDay(try Self.day("2026-11-10")), to: id)

        let listed = try Self.listed(id, in: container)
        #expect(listed.band == .draftNeedsSending)
        #expect(listed.row.client == "Gallery Nine")
        #expect(listed.row.shootDate == "10 Nov 2026")
        #expect(listed.row.number == "draft")
        #expect(listed.row.amount == "no price")
        #expect(listed.row.action == InvoiceListPresenter.Action.addALine)
        #expect(try Self.screen(id, in: container).refusal
                == ReviewGate.sentence(for: .nothingIsBeingCharged))

        try await Self.addLine(Money(dollars: 400), to: id, in: container)

        let withALine = try Self.listed(id, in: container)
        #expect(withALine.row.action == InvoiceListPresenter.Action.send)
        #expect(withALine.row.amount != "no price")
        #expect(try Self.screen(id, in: container).mayReview)
    }

    // MARK: leaving, and what a quit leaves

    @Test("leaving a new draft with no client and a line on it keeps the draft and its line")
    func leavingADraftWithNoClientAndALineKeepsIt() async throws {
        let (container, _) = try Self.store()
        let id = try await Self.press(NewInvoiceCommand(), in: container, problems: Self.problems())
        try await Self.addLine(Money(dollars: 400), to: id, in: container)

        try await FromScratchDrafter(modelContainer: container).apply(.left, to: id)

        #expect(try Self.invoice(id, in: container)?.lineItems.count == 1)
    }

    @Test("a draft kept with a line and no client is listed as having no client, waits on Choose where Send would be, is not counted to send, and opens with a client still to choose")
    func adraftKeptWithNoClientIsListedAsWaitingOnAClient() async throws {
        let (container, clients) = try Self.store()
        let id = try await Self.press(NewInvoiceCommand(), in: container, problems: Self.problems())
        let drafter = FromScratchDrafter(modelContainer: container)
        try await drafter.apply(.kind(.printSale), to: id)
        try await drafter.apply(.workDay(try Self.day("2026-11-10")), to: id)
        try await Self.addLine(Money(dollars: 400), to: id, in: container)
        try await drafter.apply(.left, to: id)

        let listed = try Self.listed(id, in: container)
        #expect(listed.band == .draftNeedsSending)
        #expect(listed.row.client == "No client")
        #expect(listed.row.action == InvoiceListPresenter.Action.chooseAClient)
        #expect(listed.row.action != InvoiceListPresenter.Action.send)
        #expect(!listed.row.isCountedOnCard)
        #expect(listed.row.isADraftFromScratch)
        #expect(listed.row.amount != "no price")

        let screen = try Self.screen(id, in: container)
        #expect(screen.client == "No client")
        #expect(screen.fromScratch?.clientIsChosen == false)
        #expect(screen.lines.count == 1)
        #expect(!screen.mayReview)
        #expect(screen.refusal == "This invoice has no client, so there is nobody to send it to.")

        // And once it has a client it is an ordinary draft to send.
        try await drafter.apply(.client(clients[0]), to: id)
        let chosen = try Self.listed(id, in: container)
        #expect(chosen.row.client == "Gallery Nine")
        #expect(chosen.row.action == InvoiceListPresenter.Action.send)
        #expect(chosen.row.isCountedOnCard)
    }

    @Test("leaving a new draft that was never given a client, with nothing on it, discards it")
    func leavingADraftWithNoClientDiscardsIt() async throws {
        let (container, _) = try Self.store()
        let id = try await Self.press(NewInvoiceCommand(), in: container, problems: Self.problems())
        let drafter = FromScratchDrafter(modelContainer: container)
        try await drafter.apply(.kind(.printSale), to: id)

        try await drafter.apply(.left, to: id)

        #expect(try Self.invoice(id, in: container) == nil)
    }

    @Test("leaving a new draft that has a client keeps it")
    func leavingADraftWithAClientKeepsIt() async throws {
        let (container, clients) = try Self.store()
        let id = try await Self.press(NewInvoiceCommand(), in: container, problems: Self.problems())
        let drafter = FromScratchDrafter(modelContainer: container)
        try await drafter.apply(.client(clients[0]), to: id)

        try await drafter.apply(.left, to: id)

        #expect(try Self.invoice(id, in: container) != nil)
    }

    @Test("the launch removes the drafts a quit left with no client and nothing on them, and keeps every other invoice, a clientless draft with a line or a discount among them")
    func theLaunchRemovesWhatAQuitLeft() async throws {
        let (container, clients) = try Self.store()
        let command = NewInvoiceCommand()
        let leftBlank = try await Self.press(command, in: container, problems: Self.problems())
        let leftWithAKind = try await Self.press(command, in: container, problems: Self.problems())
        try await FromScratchDrafter(modelContainer: container).apply(.kind(.printSale), to: leftWithAKind)
        let leftWithALine = try await Self.press(command, in: container, problems: Self.problems())
        try await Self.addLine(Money(dollars: 400), to: leftWithALine, in: container)
        let leftWithADiscount = try await Self.press(command, in: container, problems: Self.problems())
        try await InvoiceDiscountWriter(modelContainer: container)
            .setDiscount(try #require(Discount(percentBasisPoints: 1_000)), on: leftWithADiscount)
        let withAClient = try await Self.press(command, in: container, problems: Self.problems())
        try await FromScratchDrafter(modelContainer: container).apply(.client(clients[0]), to: withAClient)
        let numbered = try await Self.press(command, in: container, problems: Self.problems())
        let context = container.mainContext
        try #require(try context.fetch(FetchDescriptor<Invoice>())
            .first { $0.persistentModelID == numbered }).number = 913
        let client = try #require(try context.fetch(FetchDescriptor<Client>()).first)
        let booked = Invoice.draft(for: client, kind: .fromABooking, workDay: Self.today,
                                   at: Money(dollars: 250), createdOn: Self.today)
        context.insert(booked)
        booked.add(Shoot(name: "Autumn Evensong", when: .dayOnly(Self.today), venue: "St Anne's"))
        try context.save()
        let problems = Self.problems()

        await BlankDraftsLeftAtQuit.discard(over: container, problems: problems, now: Self.noon)

        #expect(try Self.invoice(leftBlank, in: container) == nil)
        #expect(try Self.invoice(leftWithAKind, in: container) == nil)
        #expect(try Self.invoice(leftWithALine, in: container)?.lineItems.count == 1)
        #expect(try Self.invoice(leftWithADiscount, in: container)?.discount != nil)
        #expect(try Self.invoice(withAClient, in: container) != nil)
        #expect(try Self.invoice(numbered, in: container) != nil)
        #expect(try Self.invoice(booked.persistentModelID, in: container) != nil)
        #expect(problems.open.isEmpty)
    }

    @Test("a launch sweep that fails is said in the problems list, and a later one that works clears it")
    func afailedSweepIsSaidAndLaterCleared() async throws {
        struct Refused: Error {}
        let problems = Self.problems()

        await BlankDraftsLeftAtQuit.discard(sweep: { throw Refused() }, problems: problems, now: Self.noon)

        let said = try #require(problems.open.first { $0.kind == .blankDraftsNotDiscarded })
        #expect(said.sentence == "A new invoice left with no client and nothing on it could not be removed. "
                + "It is in the invoice list as a draft, and Ovation will try again next launch.")

        await BlankDraftsLeftAtQuit.discard(sweep: { 0 }, problems: problems,
                                            now: Self.noon.addingTimeInterval(86_400))
        #expect(!problems.open.contains { $0.kind == .blankDraftsNotDiscarded })
    }
}
