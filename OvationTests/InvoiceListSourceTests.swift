import Foundation
import SwiftData
import Testing

/// ovation#451. The invoice list re-deriving on every write that feeds it.
///
/// WHAT WAS WRONG. `OvationApp` built the presenter once, inside the launch, and
/// held the result as values. The list, the sidebar card's counts and the rail's
/// held money figure were a photograph of the store taken at launch, and nothing
/// rebuilt any of them. It was invisible by construction: nothing in the app
/// could change an invoice yet, so the photograph was always current and every
/// test passed (L3, L14).
///
/// THE TWO DERIVED FIGURES ARE TESTED TOGETHER, deliberately. The list and the
/// held money line come from one read and are two separate pieces of state on the
/// app, which is exactly the shape where one is rebuilt and the other is
/// forgotten, and the forgotten one goes on reading correctly-formed and wrong.
@MainActor
struct InvoiceListSourceTests {

    /// 2026-11-12, so nothing here depends on when the suite runs (L130).
    private static let noon = Date(timeIntervalSince1970: 1_794_531_600)

    private static func problems() -> ProblemsStore {
        ProblemsStore(journal: InMemoryProblemsJournal())
    }

    /// HELD MONEY IS DERIVED, never set: it is what arrived less what is spoken
    /// for (`Client.moneyHeld`). So a client holding money is a client with an
    /// unallocated payment, which is also the only way the app can produce one.
    private static func client(_ context: ModelContext, holding held: Money = .zero) -> Client {
        let client = Client(name: "Cedar Hill Youth Orchestra", taxStatus: .notExempt)
        context.insert(client)
        if held > .zero { pay(context, client, held) }
        return client
    }

    /// ZELLE RATHER THAN A CHECK, and that is a choice rather than a detail. A
    /// check gains a cleared step (PRD 5.15), so a fully allocated check lands in
    /// `checkNotCleared` and not in `paidOrCleared`. These cases are about the
    /// list re-deriving, so they use the method with no second step, and the
    /// clearing rule is `InvoiceBandTests`' subject rather than this suite's.
    @discardableResult
    private static func pay(_ context: ModelContext, _ client: Client, _ amount: Money) -> Payment {
        let payment = Payment(client: client, amount: amount, method: .zelle,
                              receivedOn: .stamping(noon))
        context.insert(payment)
        return payment
    }

    /// An invoice that is actually owed something, because an invoice with no
    /// line is owed nothing and is settled before anybody looks at it, which would
    /// make every band below the wrong one for the wrong reason.
    @discardableResult
    private static func invoice(
        _ context: ModelContext, for client: Client,
        dollars: Int64 = 400, due: BusinessDate? = nil, sent: Bool = false
    ) -> Invoice {
        // NO TAX ON THE FIXTURE, so the amount owed is the line and nothing else.
        // With sales tax on it, a payment of the line amount leaves the invoice
        // part paid, and a case about the list re-deriving would be failing on the
        // arithmetic instead (L48).
        let invoice = Invoice(client: client, kind: .photography,
                              invoiceDate: .stamping(noon),
                              hourlyRate: Money(dollars: 250),
                              taxRate: TaxRate(thousandthsOfAPercent: 0), createdOn: nil)
        invoice.dueDate = due
        invoice.add(LineItem.flat(Money(dollars: dollars), describedAs: "Photography"))
        if sent {
            invoice.number = 1_123
            invoice.recordSendState(.sent(route: .ovationSentIt, at: noon))
        }
        context.insert(invoice)
        return invoice
    }

    private static func band(_ source: InvoiceListSource) -> InvoiceBand? {
        source.list?.bands.first?.band
    }

    // MARK: a search survives the list being read again (ovation#449)

    /// THE LIST IS BUILT AGAIN ON EVERY WRITE, so a search held on the list alone
    /// would be wiped by the first payment recorded while Dan was searching, and
    /// the whole list would come back under a field still showing his words.
    @Test("a search survives the list being read again after a write")
    func asearchSurvivesARereading() throws {
        let context = ModelContext(try OvationSchema.container(inMemory: true))
        let client = Self.client(context)
        Self.invoice(context, for: client, sent: true)
        let source = InvoiceListSource(
            read: { (invoices: try context.fetch(FetchDescriptor<Invoice>()),
                     clients: try context.fetch(FetchDescriptor<Client>())) },
            problems: Self.problems(), now: { Self.noon })

        let before = try #require(source.list)
        before.query = "Cedar"
        source.reread()

        let after = try #require(source.list)
        #expect(after !== before, "the list was not built again, so this proves nothing")
        #expect(after.query == "Cedar")
    }

    /// ovation#1055, PRD 38e. The sending address is read at every reading, as the
    /// clock is, so a sending settings file written while the app is open is seen
    /// at the next write rather than at the next launch.
    @Test("the Clients screen says which address used before is Dan's sending address, as read at each reading")
    func theSendingAddressIsReadEachTime() throws {
        let context = ModelContext(try OvationSchema.container(inMemory: true))
        let client = Self.client(context)
        client.setEmail("dan@danwrightphoto.example")
        client.setEmail("office@cedarhill.example")
        var sending: String?
        let source = InvoiceListSource(
            read: { (invoices: try context.fetch(FetchDescriptor<Invoice>()),
                     clients: try context.fetch(FetchDescriptor<Client>())) },
            problems: Self.problems(), sendsUnderWay: SendsUnderWay(), sentMatch: .allPassed, now: { Self.noon },
            sendingAddress: { sending })
        #expect(try #require(source.clients?.pages[client.id]).usedBefore.map(\.said) == ["No invoices"])

        sending = "dan@danwrightphoto.example"
        source.reread()

        #expect(try #require(source.clients?.pages[client.id]).usedBefore.map(\.said)
                == ["Your own address, no invoices"])
    }

    /// ovation#685 (L1019). The open invoice is read again when the list's reading
    /// changes, so every re-read a write causes must give a reading the screen has
    /// not seen, including once the list before it has been freed and its memory
    /// handed on. Nothing here holds an old list, which is the case the address
    /// key got wrong.
    @Test("every re-read after a write is a new reading, even once the list before it is gone")
    func everyRereadIsANewReading() throws {
        let context = ModelContext(try OvationSchema.container(inMemory: true))
        Self.invoice(context, for: Self.client(context), sent: true)
        let source = InvoiceListSource(
            read: { (invoices: try context.fetch(FetchDescriptor<Invoice>()),
                     clients: try context.fetch(FetchDescriptor<Client>())) },
            problems: Self.problems(), now: { Self.noon })

        var seen = Set<UUID>()
        let rereads = 32
        for _ in 0..<rereads {
            seen.insert(try #require(source.list).reading)
            source.reread()
        }
        #expect(seen.count == rereads, "a re-read came back as a reading the screen had already seen")
    }

    /// A READ THAT FAILS TAKES THE LIST AWAY, and the list was the only thing
    /// holding the search. The field keeps showing Dan's words through the
    /// failure, so the next good read must narrow by them rather than bring the
    /// whole list back under them (L14).
    @Test("a search survives a read that failed, and narrows the next one that works")
    func asearchSurvivesAFailedRead() throws {
        struct Unreadable: Error {}
        let context = ModelContext(try OvationSchema.container(inMemory: true))
        let client = Self.client(context)
        Self.invoice(context, for: client, sent: true)
        var failing = false
        let source = InvoiceListSource(
            read: {
                if failing { throw Unreadable() }
                return (invoices: try context.fetch(FetchDescriptor<Invoice>()),
                        clients: try context.fetch(FetchDescriptor<Client>()))
            },
            problems: Self.problems(), now: { Self.noon })

        try #require(source.list).query = "Cedar"
        failing = true
        source.reread()
        #expect(source.list == nil, "the read did not fail, so this proves nothing")
        failing = false
        source.reread()

        #expect(try #require(source.list).query == "Cedar")
    }

    // MARK: the defect itself

    /// THE ACCEPTANCE TEST FOR ovation#451, and it is written over a real
    /// container and a real writer actor rather than over a stubbed read. The
    /// defect was that a value survived a write; a test whose write is a closure
    /// call cannot see the thing that actually went wrong, which is that SwiftData
    /// contexts do not merge (L52, L472).
    @Test("a writer actor's save re-derives the list")
    func awriteRedrawsTheList() async throws {
        let container = try OvationSchema.container(inMemory: true)
        let setUp = ModelContext(container)
        let client = Self.client(setUp, holding: Money(dollars: 400))
        let invoice = Self.invoice(setUp, for: client, sent: true)
        try setUp.save()

        let source = InvoiceListSource(over: container, problems: Self.problems(),
                                       now: { Self.noon })
        defer { source.stop() }
        #expect(Self.band(source) == .sentAwaitingPayment, "the band before anything wrote")

        let payment = try #require(try ModelContext(container)
            .fetch(FetchDescriptor<Payment>()).first)
        try await PaymentAllocator(modelContainer: container).allocate(
            Money(dollars: 400), from: payment.persistentModelID,
            to: invoice.persistentModelID, on: .stamping(Self.noon))

        #expect(await Self.settle { Self.band(source) == .paidOrCleared },
                "the invoice was paid in full and the list still bands it as waiting")
    }

    /// THE SECOND FIGURE FROM THE SAME READ. PRD 46b's held money line is on the
    /// rail rather than in the list, and was a separate piece of state on the app,
    /// so it is the one a rebuild of "the list" leaves behind.
    @Test("the rail's held money figure re-derives with the list")
    func heldMoneyRedrawsToo() async throws {
        let container = try OvationSchema.container(inMemory: true)
        let setUp = ModelContext(container)
        let client = Self.client(setUp, holding: Money(dollars: 400))
        let invoice = Self.invoice(setUp, for: client, sent: true)
        try setUp.save()

        let source = InvoiceListSource(over: container, problems: Self.problems(),
                                       now: { Self.noon })
        defer { source.stop() }
        #expect(source.heldMoney == "400.00", "the figure at the start")

        // SPENT BY THE REAL WRITER, from its own context, exactly as the app does
        // it. The money stops being held because it was applied to the invoice,
        // which is the only way it stops being held (PRD 14k).
        let payment = try #require(try ModelContext(container)
            .fetch(FetchDescriptor<Payment>()).first)
        try await PaymentAllocator(modelContainer: container).allocate(
            Money(dollars: 400), from: payment.persistentModelID,
            to: invoice.persistentModelID, on: .stamping(Self.noon))

        #expect(await Self.settle { source.heldMoney == nil },
                "the money was applied to the invoice and the rail still says something")
    }

    /// ovation#568 and ovation#482. THE CLIENTS SCREEN IS THE THIRD FIGURE FROM THE
    /// SAME READ, and the correction it makes is a write from its own actor: the
    /// client's page must show the corrected status, and a sent invoice on it must
    /// keep the total it went out with while the page re-derives.
    @Test("a tax status corrected by the writer re-derives the client's page, and a sent invoice's total stays")
    func acorrectionRedrawsTheClientsPage() async throws {
        let container = try OvationSchema.container(inMemory: true)
        let setUp = ModelContext(container)
        let client = Self.client(setUp)
        let invoice = Invoice(client: client, kind: .photography, invoiceDate: .stamping(Self.noon),
                              hourlyRate: Money(dollars: 250), taxRate: .newYorkCity, createdOn: nil)
        setUp.insert(invoice)
        invoice.number = 1_131
        invoice.add(LineItem.flat(Money(dollars: 1_000), describedAs: "Autumn gala"))
        invoice.recordSendState(.sent(route: .ovationSentIt, at: Self.noon))
        try setUp.save()

        let source = InvoiceListSource(over: container, problems: Self.problems(),
                                       now: { Self.noon })
        defer { source.stop() }
        let page = { source.clients?.pages[client.id] }
        #expect(page()?.taxStatus == .notExempt)
        #expect(page()?.invoices.first?.amount == "1,088.75")

        try await ClientTaxStatusWriter(modelContainer: container)
            .setTaxStatus(.exempt, on: client.persistentModelID)

        #expect(await Self.settle { page()?.taxStatus == .exempt },
                "the status was corrected and the client's page still shows the old one")
        #expect(page()?.invoices.first?.amount == "1,088.75", "the sent invoice was re-drawn")
    }

    /// A QUANTITY OF NOTHING IS NOT DRAWN (PRD 46b), and that has to survive a
    /// re-read in the other direction too: the figure appearing is as much a
    /// change as it going away.
    @Test("held money appearing is drawn, having not been there before")
    func heldMoneyAppearing() async throws {
        let container = try OvationSchema.container(inMemory: true)
        let setUp = ModelContext(container)
        let client = Self.client(setUp)
        Self.invoice(setUp, for: client)
        try setUp.save()

        let source = InvoiceListSource(over: container, problems: Self.problems(),
                                       now: { Self.noon })
        defer { source.stop() }
        #expect(source.heldMoney == nil, "nothing is held at the start")

        // Written from another context, exactly as a writer actor writes.
        let writer = ModelContext(container)
        let there = try #require(try writer.fetch(FetchDescriptor<Client>()).first)
        Self.pay(writer, there, Money(dollars: 250))
        try writer.save()

        #expect(await Self.settle { source.heldMoney == "250.00" },
                "money arrived and the rail does not say 250.00")
    }

    // MARK: the day the list is read on

    /// THE CLOCK IS READ AT EVERY READ, not captured at launch. The bands are
    /// decided against a day (PRD 46), so an app left open overnight would go on
    /// banding against the day it was opened, and an invoice would become overdue
    /// with the screen never saying so. The defect and its fix are the same shape:
    /// a value that was true once and is then held (L175).
    @Test("a re-read bands against the day it is read on, not the day of launch")
    func thebandsFollowTheClock() throws {
        let container = try OvationSchema.container(inMemory: true)
        let setUp = ModelContext(container)
        let client = Self.client(setUp)
        Self.invoice(setUp, for: client,
                     due: .stamping(Self.noon.addingTimeInterval(86_400)), sent: true)
        try setUp.save()

        var today = Self.noon
        let source = InvoiceListSource(over: container, problems: Self.problems(),
                                       now: { today })
        defer { source.stop() }
        #expect(Self.band(source) == .sentAwaitingPayment,
                "it is not yet due, so it cannot be overdue")

        today = Self.noon.addingTimeInterval(86_400 * 5)
        source.reread()

        #expect(Self.band(source) == .overdue,
                "five days past its due date and the list still bands it as waiting")
    }

    // MARK: a read that fails

    /// A re-read runs after every committed write, so while the read keeps failing
    /// each write repeats the notice; the list already shows it could not be read.
    @Test("a re-read that keeps throwing leaves a notice Dan has read as read")
    func arepeatedFailedRereadStaysRead() throws {
        let problems = Self.problems()
        let source = InvoiceListSource(
            read: { throw CocoaError(.fileReadUnknown) },
            problems: problems, now: { Self.noon })
        defer { source.stop() }
        let raised = try #require(problems.open.first { $0.kind == .invoicesUnreadable })
        #expect(problems.acknowledge(raised.id, now: Self.noon))

        source.reread()

        let after = try #require(problems.open.first { $0.kind == .invoicesUnreadable })
        #expect(after.acknowledgedAt != nil, "a repeat driven by a write showed the read notice again")
    }

    /// A FAILED RE-READ IS NOT AN EMPTY LIST, for the same reason a failed read at
    /// launch is not: this screen's empty state says everything is paid, and a
    /// list drawn empty because the fetch threw says that too (L10, L215).
    ///
    /// AND IT DOES NOT KEEP THE LAST GOOD ANSWER EITHER. A stale list of rows that
    /// may no longer exist, drawn exactly like a current one, is the defect this
    /// issue is about wearing a different hat.
    @Test("a re-read that throws raises the problem and draws no list")
    func afailedRereadRaises() throws {
        var readFails = false
        let problems = Self.problems()
        let source = InvoiceListSource(
            read: {
                if readFails { throw CocoaError(.fileReadUnknown) }
                return ([], [])
            },
            problems: problems, now: { Self.noon })
        defer { source.stop() }

        #expect(source.list != nil, "the first read succeeded, so there is a list")
        #expect(problems.open.isEmpty, "nothing is wrong yet")

        readFails = true
        source.reread()

        #expect(source.list == nil, "a list was still drawn after the read threw")
        #expect(source.clients == nil, "the Clients screen was still drawn after the read threw")
        #expect(problems.open.map(\.kind) == [ProblemKind.invoicesUnreadable],
                "the failure was not reported")
    }

    /// A RE-READ THAT WORKS IS PROOF THE INVOICES ARE READABLE, which is the whole
    /// of what the problem claimed. It is resolved for the same reason the launch
    /// sequence resolves the backup folder notice on a backup happening: nothing
    /// else retracts it, `ProblemsStore` never retracts on its own, and a standing
    /// notice about a condition that has passed is one Dan learns to click past
    /// (L36).
    @Test("a read that recovers resolves the problem it raised")
    func arecoveredReadResolves() throws {
        var readFails = true
        let problems = Self.problems()
        let source = InvoiceListSource(
            read: {
                if readFails { throw CocoaError(.fileReadUnknown) }
                return ([], [])
            },
            problems: problems, now: { Self.noon })
        defer { source.stop() }
        #expect(problems.open.count == 1, "the first read failed, so there is a problem")

        readFails = false
        source.reread()

        #expect(source.list != nil, "the read recovered and there is still no list")
        #expect(problems.open.isEmpty,
                "the invoices are readable again and the notice still stands")
        let resolved = try #require(problems.all.first)
        #expect(resolved.resolutionReason?.isEmpty == false,
                "resolved with no reason, which is a notice tidied away rather than settled")
    }

    // MARK: waiting

    /// Waits on the CONDITION rather than on a duration, because a fixed wait
    /// asserts about the machine's load (L290). The deadline only exists so a
    /// broken case fails instead of hanging.
    private static func settle(
        within seconds: Double = 5,
        until condition: @MainActor () -> Bool
    ) async -> Bool {
        let deadline = Date().addingTimeInterval(seconds)
        while Date() < deadline {
            if condition() { return true }
            await Task.yield()
            try? await Task.sleep(for: .milliseconds(5))
        }
        return condition()
    }

    // MARK: the screen it builds (ovation#457)

    /// THE TYPES COME FROM THE SAME READ AS THE INVOICE. This is the only place
    /// that owns the store, so if it does not fetch them the screen offers an
    /// empty list and draws no way to add a line at all, which is indistinguishable
    /// from a store with no types in it (L3, L622).
    @Test("the screen it builds is offered the store's active service types")
    func thescreenCarriesTheServiceTypes() throws {
        let container = try OvationSchema.container(inMemory: true)
        let setUp = ModelContext(container)
        let client = Self.client(setUp)
        let invoice = Self.invoice(setUp, for: client)
        let retired = ServiceType(name: "Contact sheets", role: .ordinary,
                                  defaultUnitAmount: nil)
        retired.retiredOn = .stamping(Self.noon)
        setUp.insert(retired)
        setUp.insert(ServiceType(name: "Rush turnaround", role: .ordinary,
                                 defaultUnitAmount: Money(dollars: 150)))
        try setUp.save()
        let source = InvoiceListSource(over: container, problems: Self.problems(),
                                       now: { Self.noon })
        defer { source.stop() }

        let screen = try #require(source.screen(for: invoice.persistentModelID,
                                                footer: .fixed, launch: .beforeAnyFixture, documentsRoot: nil))

        #expect(screen.serviceTypes.map(\.name) == ["Rush turnaround"],
                "the retired type was offered, or the active one was not")
        #expect(screen.mayAddLine(canMakeAType: true))
    }

    /// THE POSITIVE CONTROL. Without it a source that never fetched would pass
    /// the case above whenever the store happened to hold one type (L159).
    @Test("and a store with no service type offers no line to add")
    func astoreWithNoTypesOffersNoLine() throws {
        let container = try OvationSchema.container(inMemory: true)
        let setUp = ModelContext(container)
        let client = Self.client(setUp)
        let invoice = Self.invoice(setUp, for: client)
        try setUp.save()
        let source = InvoiceListSource(over: container, problems: Self.problems(),
                                       now: { Self.noon })
        defer { source.stop() }

        let screen = try #require(source.screen(for: invoice.persistentModelID,
                                                footer: .fixed, launch: .beforeAnyFixture, documentsRoot: nil))

        #expect(screen.serviceTypes.isEmpty)
        #expect(screen.mayAddLine(canMakeAType: false) == false)
        #expect(screen.mayAddLine(canMakeAType: true), "an empty list still offers making a type (ovation#490)")
    }

    @Test("a row stops offering anything the moment Gmail shows its first send went out and it could not be recorded, and offers it again once that clears, with nothing written")
    func arowFollowsAFoundSendNotRecorded() async throws {
        let container = try OvationSchema.container(inMemory: true)
        let setUp = ModelContext(container)
        let invoice = Self.invoice(setUp, for: Self.client(setUp))
        try setUp.save()
        let problems = Self.problems()
        let source = InvoiceListSource(over: container, problems: problems, now: { Self.noon })
        defer { source.stop() }
        func action() -> String? { source.list?.bands.flatMap(\.rows).first?.action }
        func until(_ holds: () -> Bool) async throws {
            for _ in 0..<2_000 where !holds() { try await Task.sleep(for: .milliseconds(5)) }
        }
        let offered = try #require(action())
        let found = FoundNotRecorded(email: .invoice, id: invoice.id, number: 1_123, client: nil, foundAt: Self.noon)

        let raised = problems.raise(kind: .foundSendNotRecorded, subject: found.subject, sentence: found.sentence,
                                    now: Self.noon, ifOpenAndRead: .updateQuietly)
        try await until { action() == nil }
        #expect(action() == nil)
        #expect(source.list?.bands.flatMap(\.rows).count == 1)

        _ = problems.resolve(raised.id, because: "the email is recorded", now: Self.noon)
        try await until { action() == offered }
        #expect(action() == offered)
    }

    @Test("a row whose first send is under way asks nothing, asks Did it go? once that send ends, and follows only the sends its own source was given")
    func arowFollowsTheSendsItWasGiven() async throws {
        let container = try OvationSchema.container(inMemory: true)
        let id = try LostSendFixture.add(.attempting(LostSendFixture.attempt()), to: container)
        let invoice = try LostSendFixture.reread(id, in: container).id
        let (given, elsewhere) = (SendsUnderWay(), SendsUnderWay())
        given.began(invoice)
        elsewhere.began(invoice)
        func following(_ sends: SendsUnderWay) -> InvoiceListSource {
            let source = InvoiceListSource(over: container, problems: Self.problems(), sendsUnderWay: sends,
                                           sentMatch: .allPassed, now: { LostSendFixture.begun })
            source.followTheSends()
            return source
        }
        func action(_ source: InvoiceListSource) -> String? { source.list?.bands.flatMap(\.rows).first?.action }
        let (source, other) = (following(given), following(elsewhere))
        defer {
            source.stop()
            other.stop()
        }
        #expect(action(source) == nil)

        given.ended(invoice)
        for _ in 0..<2_000 where action(source) == nil { try await Task.sleep(for: .milliseconds(5)) }

        #expect(action(source) == "Did it go?")
        #expect(action(other) == nil)
    }

    @Test("an open invoice whose first send may have gone out reads again by itself when a pass from the probe arrives, and says Ovation looks")
    func anopenInvoiceFollowsThePass() async throws {
        let container = try OvationSchema.container(inMemory: true)
        let id = try LostSendFixture.add(.attempting(LostSendFixture.attempt()), to: container)
        let throwaway = try ThrowawayDefaults()
        let probePass = SentMatchProbePass(defaults: throwaway.defaults)
        let sentMatch = SentMatchPasses(probePass)
        let source = InvoiceListSource(over: container, problems: Self.problems(), sendsUnderWay: SendsUnderWay(),
                                       sentMatch: sentMatch, now: { LostSendFixture.anHourOn })
        defer { source.stop() }
        func band() -> String? {
            source.screen(for: id, footer: .fixed, launch: .beforeAnyFixture, documentsRoot: nil)?
                .firstSend?.band(at: LostSendFixture.anHourOn)
        }
        #expect(band()?.contains(" Ovation cannot look for it in Gmail's Sent folder yet. ") == true)

        let before = try #require(source.list)
        probePass.record(.firstSend, met: SentMatchKind.firstSend.requiredMarks, at: LostSendFixture.anHourOn)
        #expect(sentMatch.hasPassed(.firstSend))
        for _ in 0..<2_000 where source.list === before { try await Task.sleep(for: .milliseconds(5)) }

        #expect(source.list !== before, "nothing redraws the open invoice when the pass arrives")
        #expect(band()?.contains(" It has not looked in Gmail's Sent folder yet. ") == true)
    }

    @Test("a store that cannot be read is read once for a found send, however many notices that raises")
    func afailedReadDoesNotReadWithoutEnd() async throws {
        let problems = Self.problems()
        var reads = 0
        let source = InvoiceListSource(read: {
            reads += 1
            throw CocoaError(.fileReadUnknown)
        }, problems: problems, now: { Self.noon })
        source.followTheSends()
        defer { source.stop() }
        let atRest = reads

        let found = FoundNotRecorded(email: .correction, id: UUID(), number: 1_123, client: nil, foundAt: Self.noon)
        _ = problems.raise(kind: .foundSendNotRecorded, subject: found.subject, sentence: found.sentence,
                           now: Self.noon, ifOpenAndRead: .updateQuietly)
        for _ in 0..<2_000 where reads == atRest { try await Task.sleep(for: .milliseconds(5)) }
        for _ in 0..<200 { await Task.yield() }

        #expect(reads == atRest + 1)
    }

    // MARK: a screen's reads that fail (ovation#936)

    /// A source over this store whose screen reads fail where asked, which a real
    /// store cannot be asked to do. The list's own read always works.
    private static func source(over container: ModelContainer, problems: ProblemsStore,
                               invoicesFail: @escaping () -> Bool = { false },
                               typesFail: @escaping () -> Bool = { false }) -> InvoiceListSource {
        InvoiceListSource(
            read: {
                let reader = ModelContext(container)
                return (invoices: try reader.fetch(FetchDescriptor<Invoice>()),
                        clients: try reader.fetch(FetchDescriptor<Client>()))
            },
            problems: problems, sendsUnderWay: SendsUnderWay(), sentMatch: .allPassed, now: { Self.noon },
            readingFrom: container,
            readInvoices: { reader in
                if invoicesFail() { throw CocoaError(.fileReadUnknown) }
                return try reader.fetch(FetchDescriptor<Invoice>())
            },
            readServiceTypes: { reader in
                if typesFail() { throw CocoaError(.fileReadUnknown) }
                return try reader.fetch(FetchDescriptor<ServiceType>())
            })
    }

    /// A store holding one active service type and one draft, so a types list that
    /// comes back empty can only be the read failing.
    private static func storeWithATypeAndADraft() throws -> (ModelContainer, PersistentIdentifier) {
        let container = try OvationSchema.container(inMemory: true)
        let setUp = ModelContext(container)
        let invoice = Self.invoice(setUp, for: Self.client(setUp))
        setUp.insert(ServiceType(name: "Rush turnaround", role: .ordinary,
                                 defaultUnitAmount: Money(dollars: 150)))
        try setUp.save()
        return (container, invoice.persistentModelID)
    }

    @Test("an invoice that could not be read opens nothing and says the read failed, never that the invoice is gone")
    func aninvoiceThatCouldNotBeReadIsSaid() throws {
        let (container, id) = try Self.storeWithATypeAndADraft()
        let problems = Self.problems()
        let source = Self.source(over: container, problems: problems, invoicesFail: { true })
        defer { source.stop() }
        #expect(problems.open.isEmpty, "something was wrong before the screen was read")

        let screen = source.screen(for: id, footer: .fixed, launch: .beforeAnyFixture, documentsRoot: nil)

        #expect(screen == nil, "an invoice that was never read was opened")
        #expect(problems.open.map(\.kind) == [ProblemKind.invoicesUnreadable], "the failure was not reported")
        #expect(problems.open.first?.sentence.contains("could not read the invoice") == true)
    }

    /// THE CONTROL. A row that is not there is read, and is not there: nil and no
    /// report, which the case above must not be mistaken for.
    @Test("an invoice no longer in the store opens nothing and reports nothing")
    func aninvoiceThatIsGoneReportsNothing() throws {
        let (container, id) = try Self.storeWithATypeAndADraft()
        let remove = ModelContext(container)
        for each in try remove.fetch(FetchDescriptor<Invoice>()) { remove.delete(each) }
        try remove.save()
        let problems = Self.problems()
        let source = Self.source(over: container, problems: problems)
        defer { source.stop() }

        #expect(source.screen(for: id, footer: .fixed, launch: .beforeAnyFixture, documentsRoot: nil) == nil)
        #expect(problems.open.isEmpty)
    }

    @Test("service types that could not be read are said, and the screen offers no line rather than a store with no types")
    func typesThatCouldNotBeReadAreNotAnEmptyList() throws {
        let (container, id) = try Self.storeWithATypeAndADraft()
        let problems = Self.problems()
        let source = Self.source(over: container, problems: problems, typesFail: { true })
        defer { source.stop() }

        let screen = try #require(source.screen(for: id, footer: .fixed, launch: .beforeAnyFixture, documentsRoot: nil),
                                  "the draft did not open at all")

        #expect(screen.serviceTypesCouldNotBeRead, "types that were never read were handed over as a list")
        #expect(screen.mayAddLine(canMakeAType: true) == false,
                "Add a line was offered over a list that was never read, as if the store held no type")
        #expect(problems.open.map(\.kind) == [ProblemKind.invoicesUnreadable], "the failure was not reported")
        #expect(problems.open.first?.sentence.contains("could not read the service types") == true)
    }

    @Test("a types read that works says nothing failed")
    func typesThatWereReadAreNotAFailure() throws {
        let (container, id) = try Self.storeWithATypeAndADraft()
        let problems = Self.problems()
        let source = Self.source(over: container, problems: problems)
        defer { source.stop() }

        let screen = try #require(source.screen(for: id, footer: .fixed, launch: .beforeAnyFixture, documentsRoot: nil))

        #expect(!screen.serviceTypesCouldNotBeRead)
        #expect(screen.serviceTypes.map(\.name) == ["Rush turnaround"])
        #expect(problems.open.isEmpty)
    }

    /// The list is read again only when the store is written, so the invoice
    /// opening is the first evidence the read works again.
    @Test("an invoice read that works again takes back the notice that it could not be opened")
    func aninvoiceReadThatWorksAgainSettlesItsNotice() throws {
        let (container, id) = try Self.storeWithATypeAndADraft()
        var invoicesFail = true
        let problems = Self.problems()
        let source = Self.source(over: container, problems: problems, invoicesFail: { invoicesFail })
        defer { source.stop() }

        _ = source.screen(for: id, footer: .fixed, launch: .beforeAnyFixture, documentsRoot: nil)
        #expect(problems.open.count == 1, "the failed read was not reported")
        invoicesFail = false
        let screen = source.screen(for: id, footer: .fixed, launch: .beforeAnyFixture, documentsRoot: nil)

        #expect(screen != nil)
        #expect(problems.open.isEmpty, "the invoice opened and the notice that it cannot be opened still stands")
    }

    /// EACH READ IS ITS OWN PROBLEM. `ProblemsStore.raise` keys on kind plus
    /// subject and overwrites the sentence, so two reads raised under one key
    /// would leave only whichever spoke last.
    @Test("the invoice read and the types read each keep their own sentence, a list read that works takes back the invoice's, and only a types read that works takes back the types'")
    func eachFailedReadIsItsOwnAndIsTakenBackOnlyByWhatReadsIt() throws {
        let (container, id) = try Self.storeWithATypeAndADraft()
        var invoicesFail = false
        var typesFail = true
        let problems = Self.problems()
        let source = Self.source(over: container, problems: problems,
                                 invoicesFail: { invoicesFail }, typesFail: { typesFail })
        defer { source.stop() }

        _ = source.screen(for: id, footer: .fixed, launch: .beforeAnyFixture, documentsRoot: nil)
        invoicesFail = true
        _ = source.screen(for: id, footer: .fixed, launch: .beforeAnyFixture, documentsRoot: nil)

        let sentences = problems.open.map(\.sentence)
        #expect(sentences.count == 2, "one failed read's sentence took the place of the other's")
        #expect(sentences.contains { $0.contains("could not read the service types") })
        #expect(sentences.contains { $0.contains("could not read the invoice") })

        invoicesFail = false
        source.reread()

        // The list read fetches invoices and clients, never the types, so it
        // proves nothing about them.
        let standing = problems.open.map(\.sentence)
        #expect(standing.count == 1 && standing.first?.contains("could not read the service types") == true,
                "a list read that never fetched the types took back their notice, or kept the invoice's")

        typesFail = false
        _ = source.screen(for: id, footer: .fixed, launch: .beforeAnyFixture, documentsRoot: nil)

        #expect(problems.open.isEmpty, "the types were read again and their notice still stands")
        #expect(problems.all.count == 2)
        #expect(problems.all.allSatisfy { $0.resolutionReason?.isEmpty == false },
                "resolved with no reason, which is a notice tidied away rather than settled")
    }

    /// THE SCREEN IS JUDGED BY THE LAUNCH DAY IT WAS OPENED WITH (ovation#914), so the
    /// day Settings holds reaches the screen rather than stopping at the source.
    @Test("a screen opened with a launch day after the draft's work refuses Review in the launch rule's words")
    func thescreenIsJudgedByTheLaunchDayItIsGiven() throws {
        let container = try OvationSchema.container(inMemory: true)
        let setUp = ModelContext(container)
        let invoice = Self.invoice(setUp, for: Self.client(setUp))
        try setUp.save()
        let source = InvoiceListSource(over: container, problems: Self.problems(),
                                       now: { Self.noon })
        defer { source.stop() }
        // The draft is dated 2026-11-12.
        let launch = LaunchCutoff.confirmed(try #require(LaunchDay(dayKey: "2026-11-13")))

        let screen = try #require(source.screen(for: invoice.persistentModelID, footer: .fixed, launch: launch, documentsRoot: nil))

        #expect(screen.refusal == ReviewGate.sentence(for: .workBeforeLaunchDay))
    }

    /// ovation#949. THE SCREEN READS ITS KEPT PDFS FROM THE FOLDER IT WAS OPENED WITH, so
    /// the folder the app keeps them in reaches the history rather than stopping here.
    @Test("a screen opened with the documents folder carries Open PDF under a send whose kept PDF is in it")
    func thescreenReadsTheDocumentsFolderItIsGiven() throws {
        let container = try OvationSchema.container(inMemory: true)
        let setUp = ModelContext(container)
        let invoice = Self.invoice(setUp, for: Self.client(setUp))
        invoice.number = 1_123
        invoice.recordSendState(.sent(route: .ovationSentIt, at: Self.noon))
        let root = URL.temporaryDirectory
            .appending(path: "ovation-list-source-\(UUID().uuidString)", directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: root) }
        let kept = try DocumentStore(root: root).store(Data("%PDF-1.7 as it went".utf8), extension: "pdf")
        let message = SentMessage(kind: .invoice, recipients: ["booker@example.com"], copied: [], sentAt: Self.noon,
                                  subject: "Invoice 1123", gmailThreadID: "thread-1",
                                  messageID: "<m1@messages.example>", gmailMessageID: nil, document: kept, figures: nil)
        setUp.insert(message)
        message.invoice = invoice
        try setUp.save()
        let source = InvoiceListSource(over: container, problems: Self.problems(), now: { Self.noon })
        defer { source.stop() }

        let screen = try #require(source.screen(for: invoice.persistentModelID, footer: .fixed,
                                                launch: .beforeAnyFixture, documentsRoot: root))

        let sent = try #require(screen.history.entries.first { $0.what == "Sent" })
        #expect(screen.pdfLines[sent.id] == .openPDF)
        #expect(screen.documentsRoot == root)

        // READ AGAIN, AS IT IS AFTER EVERY WRITE: the kept PDF looks as it did, so it
        // is not read and hashed a second time.
        let again = try #require(source.screen(for: invoice.persistentModelID, footer: .fixed,
                                               launch: .beforeAnyFixture, documentsRoot: root))
        #expect(again.pdfLines[sent.id] == .openPDF)
        #expect(again.keptPDFs === screen.keptPDFs, "each reading of the invoice starts with nothing remembered")
        #expect(again.keptPDFs.verifications == 1)
    }
}
