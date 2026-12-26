import Foundation
import SwiftData
import Testing

/// ovation#568 and ovation#482. The Clients screen as values, from
/// docs/design/clients.html and PRD 14f, 14l, 14n, 38c, 51j and 51j1.
@MainActor
struct ClientsPresenterTests {

    private static let noon = Date(timeIntervalSince1970: 1_794_531_600)

    private static func store() throws -> ModelContext {
        ModelContext(try OvationSchema.container(inMemory: true))
    }

    @discardableResult
    private static func client(_ context: ModelContext, _ name: String, tax: TaxStatus = .notExempt,
                               email: String? = nil) -> Client {
        let client = Client(name: name, taxStatus: tax)
        client.setEmail(email ?? name.lowercased().filter(\.isLetter) + "@client.example")
        context.insert(client)
        return client
    }

    @discardableResult
    private static func invoice(_ context: ModelContext, for client: Client, number: Int64?,
                                dayKey: String?, shoot: String = "Autumn gala",
                                amount: Money = Money(dollars: 1_000)) -> Invoice {
        let invoice = Invoice(client: client, kind: .photography,
                              invoiceDate: dayKey.flatMap(BusinessCalendar.day(forKey:)),
                              hourlyRate: Money(dollars: 250), taxRate: .newYorkCity, createdOn: nil)
        context.insert(invoice)
        invoice.number = number
        // TIMED, so the invoice has a price: an untimed shoot with no line giving it
        // hours waits on its times, and its total is then not a price (ovation#924).
        let charged = Shoot(name: shoot, when: nil, venue: nil)
        charged.shotFrom = ClockTime("19:00")
        charged.shotUntil = ClockTime("20:00")
        invoice.add(charged)
        invoice.add(LineItem.flat(amount, describedAs: shoot))
        return invoice
    }

    private static func sent(_ invoice: Invoice) {
        invoice.recordSendState(.sent(route: .ovationSentIt, at: noon))
    }

    // MARK: the names

    @Test("the names are in alphabetical order whatever order the store gave them")
    func thenamesAreOrdered() throws {
        let context = try Self.store()
        for name in ["Zephyr Hall Concerts", "ashgrove Chamber Players", "Marrowbone Percussion Group"] {
            Self.client(context, name)
        }
        let presenter = ClientsPresenter(clients: try context.fetch(FetchDescriptor<Client>()))

        #expect(presenter.rows.map(\.name)
                == ["ashgrove Chamber Players", "Marrowbone Percussion Group", "Zephyr Hall Concerts"])
        #expect(presenter.count == 3)
    }

    @Test("with nothing selected the first name's page is the one shown")
    func thefirstPageIsShownByDefault() throws {
        let context = try Self.store()
        Self.client(context, "Bellweather Dance Collective")
        Self.client(context, "Ashgrove Chamber Players")
        let presenter = ClientsPresenter(clients: try context.fetch(FetchDescriptor<Client>()))

        #expect(presenter.page(for: nil)?.name == "Ashgrove Chamber Players")
        #expect(presenter.page(for: UUID())?.name == "Ashgrove Chamber Players",
                "a selection that is no longer there falls back rather than showing nothing")
    }

    /// PRD 14n, and the defect the record's own check plants: a version drawing the
    /// figure only where the row is built is right on load and never again.
    @Test("the held figure rides on every holding row except the one whose page is open")
    func theheldFigureFollowsTheSelection() throws {
        let context = try Self.store()
        let ashgrove = Self.client(context, "Ashgrove Chamber Players")
        let harborlight = Self.client(context, "Harborlight Ballet")
        Self.client(context, "Calder Street Theatre")
        for (client, dollars) in [(ashgrove, 500), (harborlight, 1_250)] {
            context.insert(Payment(client: client, amount: Money(dollars: Int64(dollars)),
                                   method: .zelle, receivedOn: .stamping(Self.noon)))
        }
        let presenter = ClientsPresenter(clients: try context.fetch(FetchDescriptor<Client>()))
        let row = { (name: String) in try #require(presenter.rows.first { $0.name == name }) }

        #expect(presenter.heldFigure(on: try row("Ashgrove Chamber Players"), selected: ashgrove.id) == nil)
        #expect(presenter.heldFigure(on: try row("Harborlight Ballet"), selected: ashgrove.id) == "$1,250.00")
        #expect(presenter.heldFigure(on: try row("Ashgrove Chamber Players"), selected: harborlight.id) == "$500.00")
        #expect(presenter.heldFigure(on: try row("Calder Street Theatre"), selected: ashgrove.id) == nil,
                "a quantity of nothing is not drawn")
    }

    // MARK: a page

    @Test("a client holding nothing has no money boxes, and one arrival is said, never listed")
    func themoneyBoxesFollowTheZeroRule() throws {
        let context = try Self.store()
        let quiet = Self.client(context, "Tobias Fenn")
        let deposit = Self.client(context, "Ashgrove Chamber Players")
        context.insert(Payment(client: deposit, amount: Money(dollars: 500), method: .zelle,
                               receivedOn: try #require(BusinessCalendar.day(forKey: "2026-08-28"))))
        let presenter = ClientsPresenter(clients: try context.fetch(FetchDescriptor<Client>()))

        let none = try #require(presenter.pages[quiet.id])
        #expect(none.held == nil && none.heldSaid == nil && none.referral == nil)
        let one = try #require(presenter.pages[deposit.id])
        #expect(one.held == "$500.00")
        #expect(one.heldSaid == "Deposit received 28 Aug")
        #expect(one.arrivals.isEmpty)
    }

    @Test("two arrivals are listed, an overpayment named by the invoice it came in on")
    func twoArrivalsAreListed() throws {
        let context = try Self.store()
        let client = Self.client(context, "Harborlight Ballet")
        let paid = Self.invoice(context, for: client, number: 1_126, dayKey: "2026-10-02",
                                amount: Money(dollars: 750))
        let deposit = Payment(client: client, amount: Money(dollars: 1_000), method: .zelle,
                              receivedOn: try #require(BusinessCalendar.day(forKey: "2026-09-03")))
        let over = Payment(client: client, amount: Money(dollars: 1_000), method: .check,
                           receivedOn: try #require(BusinessCalendar.day(forKey: "2026-10-02")))
        context.insert(deposit)
        context.insert(over)
        let allocation = PaymentAllocation(payment: over, invoice: paid, amount: Money(dollars: 750),
                                           allocatedOn: over.receivedOn, source: .recordedWithThePayment)
        context.insert(allocation)
        over.allocations.append(allocation)
        let presenter = ClientsPresenter(clients: try context.fetch(FetchDescriptor<Client>()))

        let page = try #require(presenter.pages[client.id])
        #expect(page.held == "$1,250.00")
        #expect(page.heldSaid == nil)
        #expect(page.arrivals == [
            .init(words: "Deposit received 3 Sep", amount: "$1,000.00"),
            .init(words: "Overpaid on invoice 1126", amount: "$250.00"),
        ])
    }

    @Test("a payment with shares on two invoices names the one its money came off, in every order, every read")
    func anoverpaymentNamesOneInvoiceWhateverTheOrder() throws {
        let context = try Self.store()
        let client = Self.client(context, "Harborlight Ballet")
        let cameOff = Self.invoice(context, for: client, number: 1_126, dayKey: "2026-10-02")
        let other = Self.invoice(context, for: client, number: 1_131, dayKey: "2026-10-09")
        let received = try #require(BusinessCalendar.day(forKey: "2026-10-02"))
        let corrected = try #require(BusinessCalendar.day(forKey: "2026-11-03"))
        let payment = Payment(client: client, amount: Money(dollars: 1_000), method: .check,
                              receivedOn: received)
        context.insert(payment)
        let released = PaymentAllocation(payment: payment, invoice: cameOff, amount: Money(dollars: 600),
                                         allocatedOn: received, source: .recordedWithThePayment)
        released.releasedOn = corrected
        let stays = PaymentAllocation(payment: payment, invoice: cameOff, amount: Money(dollars: 400),
                                      allocatedOn: corrected, source: .recordedWithThePayment)
        let live = PaymentAllocation(payment: payment, invoice: other, amount: Money(dollars: 500),
                                     allocatedOn: received, source: .recordedWithThePayment)
        for allocation in [released, stays, live] { context.insert(allocation) }
        let orders = [[released, stays, live], [live, released, stays], [stays, live, released],
                      [live, stays, released], [released, live, stays], [stays, released, live]]

        var said: [String?] = []
        for read in 0..<60 {
            payment.allocations = orders[read % orders.count]
            let presenter = ClientsPresenter(clients: try context.fetch(FetchDescriptor<Client>()))
            said.append(presenter.pages[client.id]?.heldSaid)
        }

        #expect(Set(said) == ["Overpaid on invoice 1126"])
    }

    @Test("two payments received the same day keep one order, whatever order the store gives them")
    func sameDayArrivalsKeepOneOrder() throws {
        let context = try Self.store()
        let client = Self.client(context, "Harborlight Ballet")
        let received = try #require(BusinessCalendar.day(forKey: "2026-09-03"))
        let smaller = Payment(client: client, amount: Money(dollars: 100), method: .zelle, receivedOn: received)
        smaller.id = try #require(UUID(uuidString: "00000000-0000-0000-0000-000000000002"))
        let larger = Payment(client: client, amount: Money(dollars: 200), method: .zelle, receivedOn: received)
        larger.id = try #require(UUID(uuidString: "00000000-0000-0000-0000-000000000001"))
        context.insert(smaller)
        context.insert(larger)

        var listed: Set<[String]> = []
        for read in 0..<40 {
            client.payments = read.isMultiple(of: 2) ? [smaller, larger] : [larger, smaller]
            let presenter = ClientsPresenter(clients: try context.fetch(FetchDescriptor<Client>()))
            listed.insert(presenter.pages[client.id]?.arrivals.map(\.amount) ?? [])
        }

        #expect(listed == [["$200.00", "$100.00"]])
    }

    @Test("money placed from held money and given back still reads as the deposit it arrived as")
    func agivenBackDepositIsStillADeposit() throws {
        let context = try Self.store()
        let client = Self.client(context, "Harborlight Ballet")
        let placed = Self.invoice(context, for: client, number: 1_126, dayKey: "2026-10-02")
        let received = try #require(BusinessCalendar.day(forKey: "2026-09-03"))
        let payment = Payment(client: client, amount: Money(dollars: 500), method: .zelle,
                              receivedOn: received)
        context.insert(payment)
        let share = PaymentAllocation(payment: payment, invoice: placed, amount: Money(dollars: 500),
                                      allocatedOn: received, source: .heldMoney)
        share.releasedOn = try #require(BusinessCalendar.day(forKey: "2026-10-05"))
        context.insert(share)
        payment.allocations = [share]
        let presenter = ClientsPresenter(clients: try context.fetch(FetchDescriptor<Client>()))

        #expect(presenter.pages[client.id]?.heldSaid == "Deposit received 3 Sep")
    }

    @Test("referral credit is hours, spelled by the shared rule with its unit")
    func referralCreditIsHours() throws {
        let context = try Self.store()
        let client = Self.client(context, "Orchard Hill Symphonia")
        let entry = ReferralLedgerEntry(client: client, hours: Hours(whole: 1),
                                        occurredOn: .stamping(Self.noon),
                                        earnedFromBookingKey: nil, note: nil)
        context.insert(entry)
        client.referralEntries.append(entry)
        let presenter = ClientsPresenter(clients: try context.fetch(FetchDescriptor<Client>()))

        #expect(presenter.pages[client.id]?.referral == "1.0 hr")
    }

    @Test("an override names who booked; the ordinary case names nobody")
    func bookedByOnlyWhereItDiffers() throws {
        let context = try Self.store()
        let ordinary = Self.client(context, "Calder Street Theatre", email: "box@calder.example")
        ordinary.setContractEmail("box@calder.example")
        let over = Self.client(context, "Harborlight Ballet", email: "studio@harborlight.example")
        over.setContractEmail("treasurer@harborlight.example")
        let presenter = ClientsPresenter(clients: try context.fetch(FetchDescriptor<Client>()))

        #expect(presenter.pages[ordinary.id]?.bookedBy == nil)
        #expect(presenter.pages[ordinary.id]?.goesTo == "box@calder.example")
        #expect(presenter.pages[over.id]?.goesTo == "treasurer@harborlight.example")
        #expect(presenter.pages[over.id]?.bookedBy == "studio@harborlight.example")
    }

    @Test("an address that is not one is named as such, and two addresses are a value")
    func contactFactsAreSaid() throws {
        let context = try Self.store()
        let bad = Self.client(context, "Pennywhistle Folk Circle", email: "ask at the box office")
        let two = Self.client(context, "Thistledown Puppet Theatre",
                              email: "puppets@thistledown.example, admin@thistledown.example")
        let presenter = ClientsPresenter(clients: try context.fetch(FetchDescriptor<Client>()))

        #expect(presenter.pages[bad.id]?.addressProblem == "Not an address")
        #expect(presenter.pages[two.id]?.addressProblem == nil)
        #expect(presenter.pages[two.id]?.recipients == "Two recipients")
    }

    @Test("a shared address asks on both clients until it is said to be correct for that address")
    func asharedAddressAsks() throws {
        let context = try Self.store()
        let drayton = Self.client(context, "Drayton Wind Ensemble", email: "office@draytonarts.example")
        let eastvale = Self.client(context, "Eastvale Opera Workshop", email: "office@draytonarts.example")
        Self.client(context, "Tobias Fenn")
        eastvale.acknowledgeSharedAddress(on: .stamping(Self.noon))
        let presenter = ClientsPresenter(clients: try context.fetch(FetchDescriptor<Client>()))

        #expect(presenter.pages[drayton.id]?.sharedAddressAsks == true)
        #expect(presenter.pages[eastvale.id]?.sharedAddressAsks == false)
    }

    /// ovation#616. The notice names who else is on the address, so Dan can judge
    /// "That is correct" without going to find out who it is.
    @Test("the shared address names the other client, and says who it is by identity")
    func thesharedAddressNamesTheOther() throws {
        let context = try Self.store()
        let drayton = Self.client(context, "Drayton Wind Ensemble", email: "office@draytonarts.example")
        let eastvale = Self.client(context, "Eastvale Opera Workshop", email: "office@draytonarts.example")
        Self.client(context, "Tobias Fenn")
        let presenter = ClientsPresenter(clients: try context.fetch(FetchDescriptor<Client>()))

        let page = try #require(presenter.pages[drayton.id])
        #expect(page.sharesAddressWith == [.init(clientID: eastvale.id, name: "Eastvale Opera Workshop")])
        #expect(page.sharedSaid == [.init(sharer: page.sharesAddressWith[0],
                                          after: " uses this address too.")])
    }

    /// NEVER ONLY THE FIRST (L131): a notice naming one of two reads as the whole
    /// answer, and "That is correct" would be said about a client nobody saw.
    @Test("with two others on the address, both are named, in the names' order")
    func twoOthersAreBothNamed() throws {
        let context = try Self.store()
        let drayton = Self.client(context, "Drayton Wind Ensemble", email: "office@draytonarts.example")
        Self.client(context, "Zephyr Hall Concerts", email: "Office@DraytonArts.example")
        Self.client(context, "Eastvale Opera Workshop", email: "office@draytonarts.example")
        Self.client(context, "Tobias Fenn")
        let presenter = ClientsPresenter(clients: try context.fetch(FetchDescriptor<Client>()))

        let page = try #require(presenter.pages[drayton.id])
        #expect(page.sharesAddressWith.map(\.name) == ["Eastvale Opera Workshop", "Zephyr Hall Concerts"])
        #expect(page.sharedSaid.map(\.after) == [" and", " use this address too."])
    }

    @Test("with three, the names are listed and the last joined by and")
    func threeOthersAreListed() throws {
        let context = try Self.store()
        let first = Self.client(context, "Ashgrove Chamber Players", email: "box@shared.example")
        for name in ["Brackenridge Youth Orchestra", "Calder Street Theatre", "Drayton Wind Ensemble"] {
            Self.client(context, name, email: "box@shared.example")
        }
        let presenter = ClientsPresenter(clients: try context.fetch(FetchDescriptor<Client>()))

        let page = try #require(presenter.pages[first.id])
        #expect(page.sharedSaid.map(\.after) == [",", " and", " use this address too."])
        // SPOKEN AS ONE SENTENCE (review of ovation#616, L20): each name carries
        // the words after it, so a screen reader reading the names in order
        // hears the sentence once, whole.
        #expect(page.sharedSaid.map(\.spoken).joined(separator: " ")
                == "Brackenridge Youth Orchestra, Calder Street Theatre and Drayton Wind Ensemble use this address too.")
    }

    /// ONE LOOKUP (L16). Whether the notice shows and whom it names are the same
    /// answer, so an answered share names nobody and asks nothing, and there is no
    /// state in which the notice shows with no name or a name shows with no notice.
    @Test("once the share is said to be correct, the notice names nobody and asks nothing")
    func ananswerEmptiesTheNamesAndTheNotice() throws {
        let context = try Self.store()
        let drayton = Self.client(context, "Drayton Wind Ensemble", email: "office@draytonarts.example")
        Self.client(context, "Eastvale Opera Workshop", email: "office@draytonarts.example")
        drayton.acknowledgeSharedAddress(on: .stamping(Self.noon))
        let presenter = ClientsPresenter(clients: try context.fetch(FetchDescriptor<Client>()))

        let page = try #require(presenter.pages[drayton.id])
        #expect(page.sharesAddressWith.isEmpty)
        #expect(page.sharedSaid.isEmpty)
        #expect(!page.sharedAddressAsks)
    }

    @Test("the payment terms read the client's own, and the default where none is recorded")
    func thetermsAreTheClients() throws {
        let context = try Self.store()
        let standing = Self.client(context, "Calder Street Theatre")
        let own = Self.client(context, "Harborlight Ballet")
        own.paymentTermDays = 30
        let presenter = ClientsPresenter(clients: try context.fetch(FetchDescriptor<Client>()))

        #expect(presenter.pages[standing.id]?.paymentTerm.says == "14 days")
        #expect(presenter.pages[own.id]?.paymentTerm.says == "30 days")
    }

    @Test("the invoices are newest first, with the words for where each stands")
    func theinvoicesAreListed() throws {
        let context = try Self.store()
        let client = Self.client(context, "Calder Street Theatre")
        Self.sent(Self.invoice(context, for: client, number: 1_112, dayKey: "2026-02-09", shoot: "Winter matinee"))
        Self.sent(Self.invoice(context, for: client, number: 1_131, dayKey: "2026-11-14"))
        Self.invoice(context, for: client, number: nil, dayKey: nil, shoot: "Spring showcase")
        let presenter = ClientsPresenter(clients: try context.fetch(FetchDescriptor<Client>()))

        let lines = try #require(presenter.pages[client.id]).invoices
        #expect(lines.map(\.number) == ["", "1131", "1112"])
        #expect(lines.map(\.status) == ["Draft", "Sent, unpaid", "Sent, unpaid"])
        #expect(lines[1].shoot == "Autumn gala")
        #expect(lines[1].date == "14 Nov 2026")
        #expect(lines[1].amount == "1,088.75")
    }

    // MARK: client history opens each invoice (PRD 13b, 13c)

    @Test("a canceled invoice stays in its client's history, marked Canceled, carrying the id that opens it")
    func aCanceledInvoiceStaysInTheHistory() throws {
        let context = try Self.store()
        let client = Self.client(context, "Drayton Wind Ensemble")
        let kept = Self.invoice(context, for: client, number: 1_131, dayKey: "2026-11-14")
        Self.sent(kept)
        let canceled = Self.invoice(context, for: client, number: 1_128, dayKey: "2026-11-01",
                                    shoot: "Holiday matinee")
        Self.sent(canceled)
        canceled.closure = .cancelled(on: try #require(BusinessCalendar.day(forKey: "2026-11-03")),
                                      reason: "the shoot was called off")
        let presenter = ClientsPresenter(clients: try context.fetch(FetchDescriptor<Client>()))

        let lines = try #require(presenter.pages[client.id]).invoices
        #expect(lines.map(\.number) == ["1131", "1128"])
        #expect(lines.map(\.status) == ["Sent, unpaid", "Canceled"])
        #expect(lines.map(\.invoiceID) == [kept.persistentModelID, canceled.persistentModelID])
    }

    @Test("each line names what pressing it opens by number and shoot, and reads its figures as its value")
    func eachLineSaysWhatItOpens() throws {
        let context = try Self.store()
        let client = Self.client(context, "Drayton Wind Ensemble")
        Self.sent(Self.invoice(context, for: client, number: 1_131, dayKey: "2026-11-14"))
        Self.sent(Self.invoice(context, for: client, number: 1_126, dayKey: "2026-10-02", shoot: ""))
        Self.invoice(context, for: client, number: nil, dayKey: nil, shoot: "Spring showcase")
        let presenter = ClientsPresenter(clients: try context.fetch(FetchDescriptor<Client>()))

        let lines = try #require(presenter.pages[client.id]).invoices
        #expect(lines.map(\.openLabel) == [
            "Open invoice, Spring showcase",
            "Open invoice 1131, Autumn gala",
            "Open invoice 1126",
        ])
        // What the label leaves out is still read, each fact once, and a draft's
        // missing date leaves no gap.
        #expect(lines.map(\.openValue) == [
            "1,088.75, Draft",
            "14 Nov 2026, 1,088.75, Sent, unpaid",
            "2 Oct 2026, 1,088.75, Sent, unpaid",
        ])
    }

    /// ovation#924. The rate on a booking draft's untimed line is not a price.
    @Test("a draft waiting on its shoot's times says no price, in the invoice list's words")
    func anunpricedDraftSaysNoPrice() throws {
        let context = try Self.store()
        let client = Self.client(context, "Calder Street Theatre")
        let invoice = Invoice(client: client, kind: .fromABooking, invoiceDate: nil,
                              hourlyRate: Money(dollars: 250), taxRate: .newYorkCity, createdOn: nil)
        context.insert(invoice)
        let shoot = Shoot(name: "Winter matinee", when: nil, venue: nil)
        invoice.add(shoot)
        let line = LineItem.hourly(hours: Hours(whole: 1), at: Money(dollars: 250),
                                   describedAs: "Photography", for: shoot)
        line.hours = nil
        invoice.add(line)
        let presenter = ClientsPresenter(clients: try context.fetch(FetchDescriptor<Client>()))

        let lines = try #require(presenter.pages[client.id]).invoices
        #expect(lines.map(\.amount) == ["no price"])
    }

    /// ovation#983, Dan 2026-12-16: a total below zero reads as the invoice list reads it.
    @Test("an invoice below zero shows its minus on the client's page, as the invoice list does")
    func anInvoiceBelowZeroShowsItsMinus() throws {
        let context = try Self.store()
        let client = Self.client(context, "Thornbury Youth Theatre")
        let invoice = Self.invoice(context, for: client, number: nil, dayKey: nil,
                                   amount: Money(dollars: 375))
        invoice.add(LineItem.flat(Money(dollars: -500), describedAs: "Correction"))
        let presenter = ClientsPresenter(clients: try context.fetch(FetchDescriptor<Client>()))

        // -125.00 and -11.09 of tax at 8.875%.
        let lines = try #require(presenter.pages[client.id]).invoices
        #expect(lines.map(\.amount) == ["-136.09"])
    }

    /// ovation#1000. Its tax is not a price either, so it is not counted as having
    /// charged one.
    @Test("a sent invoice with no price is not counted as one that charged tax")
    func anunpricedInvoiceChargedNoTax() throws {
        let context = try Self.store()
        let client = Self.client(context, "Calder Street Theatre")
        let invoice = Invoice(client: client, kind: .fromABooking, invoiceDate: nil,
                              hourlyRate: Money(dollars: 250), taxRate: .newYorkCity, createdOn: nil)
        context.insert(invoice)
        let shoot = Shoot(name: "Winter matinee", when: nil, venue: nil)
        invoice.add(shoot)
        let line = LineItem.hourly(hours: Hours(whole: 1), at: Money(dollars: 250),
                                   describedAs: "Photography", for: shoot)
        line.hours = nil
        invoice.add(line)
        invoice.number = 1_140
        Self.sent(invoice)
        let presenter = ClientsPresenter(clients: try context.fetch(FetchDescriptor<Client>()))

        let page = try #require(presenter.pages[client.id])
        #expect(page.invoices.map(\.isSent) == [true])
        #expect(page.sentCharged(under: .notExempt) == 0)
    }

    // MARK: correcting a tax status (ovation#482, PRD 51j1)

    @Test("an answer where none was recorded is saved at once, and the same answer does nothing")
    func afirstAnswerIsSavedAtOnce() throws {
        let context = try Self.store()
        let unanswered = Self.client(context, "Bellweather Dance Collective", tax: .neverRecorded)
        let answered = Self.client(context, "Calder Street Theatre", tax: .notExempt)
        let presenter = ClientsPresenter(clients: try context.fetch(FetchDescriptor<Client>()))

        #expect(presenter.pages[unanswered.id]?.taxSaid == "Not recorded")
        #expect(presenter.pages[unanswered.id]?.press(.exempt) == .record(.exempt))
        #expect(presenter.pages[answered.id]?.press(.notExempt) == .nothing)
    }

    @Test("changing a recorded status asks first, counting the sent invoices charged under it")
    func achangeAsksFirst() throws {
        let context = try Self.store()
        let client = Self.client(context, "Calder Street Theatre", tax: .notExempt)
        Self.sent(Self.invoice(context, for: client, number: 1_131, dayKey: "2026-11-14"))
        Self.sent(Self.invoice(context, for: client, number: 1_126, dayKey: "2026-10-02"))
        Self.invoice(context, for: client, number: nil, dayKey: nil)
        let presenter = ClientsPresenter(clients: try context.fetch(FetchDescriptor<Client>()))
        let page = try #require(presenter.pages[client.id])

        guard case .ask(let question) = page.press(.exempt) else {
            Issue.record("a recorded status changed without being asked"); return
        }
        #expect(question.sentence == "2 invoices already sent to this client were charged sales tax, "
                + "and stay as they were sent. Drafts and every invoice from now on will be Exempt.")
        #expect(question.change == "Change to Exempt")
        #expect(question.keep == "Keep Not exempt")
    }

    /// Dan, 2026-09-27 on ovation#600: where nothing went out under the old status
    /// the sentence says so plainly, never "0 invoices ... were charged". The words
    /// are Claude's drafting under that instruction.
    @Test("with nothing sent under the old status, the sentence says so plainly", arguments: [false, true])
    func thezeroCaseIsSaidPlainly(exempt: Bool) throws {
        let context = try Self.store()
        let client = Self.client(context, "Tobias Fenn", tax: exempt ? .exempt : .notExempt)
        Self.invoice(context, for: client, number: nil, dayKey: nil)
        let presenter = ClientsPresenter(clients: try context.fetch(FetchDescriptor<Client>()))

        guard case .ask(let question) = try #require(presenter.pages[client.id])
            .press(exempt ? .notExempt : .exempt) else {
            Issue.record("not asked"); return
        }
        if exempt {
            #expect(question.sentence == "No invoice already sent to this client went out without "
                    + "sales tax, so none change. Drafts and every invoice from now on will be Not exempt.")
            return
        }
        #expect(question.sentence == "No invoice already sent to this client was charged sales tax, "
                + "so none change. Drafts and every invoice from now on will be Exempt.")
    }

    /// Review of ovation#600 (L629): the count is of invoices the same page lists as
    /// SENT. A send not yet settled is listed as "Send not settled", so it is not
    /// counted as sent; and "charged sales tax" is said only of an invoice that was.
    @Test("the count takes only settled sends, and only those actually charged sales tax")
    func thecountIsOfSettledChargedSends() throws {
        let context = try Self.store()
        let client = Self.client(context, "Calder Street Theatre", tax: .notExempt)
        Self.sent(Self.invoice(context, for: client, number: 1_131, dayKey: "2026-11-14"))
        Self.invoice(context, for: client, number: 1_130, dayKey: "2026-11-10")
            .recordSendState(.couldNotDetermine(checkedAt: Self.noon))
        Self.sent(Self.invoice(context, for: client, number: 1_129, dayKey: "2026-11-01",
                               amount: .zero))
        let presenter = ClientsPresenter(clients: try context.fetch(FetchDescriptor<Client>()))
        let page = try #require(presenter.pages[client.id])

        #expect(page.invoices.map(\.status).contains("Send not settled"))
        guard case .ask(let question) = page.press(.exempt) else { Issue.record("not asked"); return }
        #expect(question.sentence == "1 invoice already sent to this client was charged sales tax, "
                + "and stay as they were sent. Drafts and every invoice from now on will be Exempt.")
    }

    @Test("the count is of invoices sent under the OLD status, and one reads in the singular")
    func thecountIsOfTheOldStatus() throws {
        let context = try Self.store()
        let client = Self.client(context, "Larkspur Community Chorus", tax: .exempt)
        Self.sent(Self.invoice(context, for: client, number: 1_119, dayKey: "2026-05-18"))
        let before = Self.invoice(context, for: client, number: 1_104, dayKey: "2026-03-01")
        // Sent under another status, which a correction to that status would not reach.
        client.taxStatus = .notExempt
        Self.sent(before)
        client.taxStatus = .exempt
        let presenter = ClientsPresenter(clients: try context.fetch(FetchDescriptor<Client>()))

        guard case .ask(let question) = try #require(presenter.pages[client.id]).press(.notExempt) else {
            Issue.record("not asked"); return
        }
        #expect(question.sentence == "1 invoice already sent to this client was not charged sales tax, "
                + "and stay as they were sent. Drafts and every invoice from now on will be Not exempt.")
    }

    // MARK: used before (ovation#1055, PRD 38d and 38e)

    private static func send(_ invoice: Invoice, to recipients: [String], copied: [String] = [],
                             in context: ModelContext) {
        let message = SentMessage(kind: .invoice, recipients: recipients, copied: copied, sentAt: noon, subject: "Invoice",
                                  gmailThreadID: nil, messageID: nil, gmailMessageID: nil, document: nil, figures: nil)
        context.insert(message)
        message.invoice = invoice
        sent(invoice)
    }

    /// Drayton, whose invoices went first to Dan's own address by mistake, then to
    /// its treasurer, and now go to its office.
    private static func drayton(_ context: ModelContext) -> Client {
        let client = Self.client(context, "Drayton Wind Ensemble", email: "dan@danwrightphoto.example")
        client.setEmail("treasurer@draytonarts.example")
        client.setEmail("office@draytonarts.example")
        return client
    }

    @Test("a client's page lists each address it used before, in the order it left them, with how many of its invoices went to each and which is Dan's own sending address")
    func usedBeforeIsListed() throws {
        let context = try Self.store()
        let client = Self.drayton(context)
        let test = Self.invoice(context, for: client, number: 1_101, dayKey: "2026-01-10")
        Self.send(test, to: ["dan@danwrightphoto.example"], in: context)
        Self.send(test, to: ["Dan@DanWrightPhoto.example"], in: context)
        for number: Int64 in [1_102, 1_103] {
            Self.send(Self.invoice(context, for: client, number: number, dayKey: "2026-02-10"),
                      to: ["treasurer@draytonarts.example"], in: context)
        }
        Self.send(Self.invoice(context, for: client, number: 1_104, dayKey: "2026-03-10"),
                  to: ["office@draytonarts.example"], in: context)
        Self.invoice(context, for: client, number: nil, dayKey: nil)
        let presenter = ClientsPresenter(clients: try context.fetch(FetchDescriptor<Client>()),
                                         sendingAddress: " DAN@danwrightphoto.example")

        let used = try #require(presenter.pages[client.id]).usedBefore
        #expect(used.map(\.address) == ["dan@danwrightphoto.example", "treasurer@draytonarts.example"])
        #expect(used.map(\.said) == ["Your own address, 1 invoice", "2 invoices"])
        #expect(used.map(\.asking) == ["Remove it? Its 1 invoice will count as a test send.",
                                       "Remove it? Its 2 invoices will count as test sends."])
    }

    @Test("an address found from a send says so after its count, and only that address is carried as found (PRD 38f)")
    func afoundAddressSaysSo() throws {
        let context = try Self.store()
        let client = Self.client(context, "Drayton Wind Ensemble", email: "dan@danwrightphoto.example")
        client.setEmail("office@draytonarts.example")
        for number: Int64 in [1_102, 1_103] {
            Self.send(Self.invoice(context, for: client, number: number, dayKey: "2026-02-10"),
                      to: ["treasurer@draytonarts.example"], in: context)
        }
        _ = client.findPastAddressesFromSends(skipping: ["dan@danwrightphoto.example"])
        let presenter = ClientsPresenter(clients: try context.fetch(FetchDescriptor<Client>()),
                                         sendingAddress: "dan@danwrightphoto.example")

        let used = try #require(presenter.pages[client.id]).usedBefore
        #expect(used.map(\.address) == ["dan@danwrightphoto.example", "treasurer@draytonarts.example"])
        #expect(used.map(\.found) == [false, true])
        #expect(used.map(\.said) == ["Your own address, no invoices", "2 invoices, found from a send"])
        #expect(ClientsPresenter.said(invoices: 0, isYourOwn: false, found: true) == "No invoices, found from a send")
        #expect(ClientsPresenter.said(invoices: 1, isYourOwn: true, found: true)
                == "Your own address, 1 invoice, found from a send")
    }

    @Test("with no sending address known, no address is said to be Dan's own")
    func noSendingAddressNamesNone() throws {
        let context = try Self.store()
        let client = Self.drayton(context)
        let presenter = ClientsPresenter(clients: try context.fetch(FetchDescriptor<Client>()))

        let used = try #require(presenter.pages[client.id]).usedBefore
        #expect(used.map(\.said) == ["No invoices", "No invoices"])
        #expect(!used.contains { $0.said.contains("Your own address") })
    }

    @Test("an address no invoice went to says so, on its line and when asked about")
    func anaddressNoInvoiceWentTo() throws {
        let context = try Self.store()
        let client = Self.drayton(context)
        let presenter = ClientsPresenter(clients: try context.fetch(FetchDescriptor<Client>()),
                                         sendingAddress: "dan@danwrightphoto.example")

        let used = try #require(presenter.pages[client.id]).usedBefore
        #expect(used.map(\.said) == ["Your own address, no invoices", "No invoices"])
        #expect(used.map(\.asking) == ["Remove it? No invoice went to it.", "Remove it? No invoice went to it."])
    }

    @Test("an invoice whose send to the address also reached another of the client's addresses is not said to become a test send")
    func asendThatAlsoReachedTheClientStaysReal() throws {
        let context = try Self.store()
        let client = Self.drayton(context)
        Self.send(Self.invoice(context, for: client, number: 1_102, dayKey: "2026-02-10"),
                  to: ["treasurer@draytonarts.example", "office@draytonarts.example"], in: context)
        let presenter = ClientsPresenter(clients: try context.fetch(FetchDescriptor<Client>()))
        let alone = try #require(presenter.pages[client.id]).usedBefore[1]
        #expect(alone.said == "1 invoice")
        #expect(alone.asking == "Remove it? Its invoice also went to another of the client's addresses, "
                + "so it will not count as a test send.")

        for number: Int64 in [1_103, 1_104] {
            Self.send(Self.invoice(context, for: client, number: number, dayKey: "2026-03-10"),
                      to: ["treasurer@draytonarts.example"], in: context)
        }
        let some = try #require(ClientsPresenter(clients: try context.fetch(FetchDescriptor<Client>()))
            .pages[client.id]).usedBefore[1]
        #expect(some.said == "3 invoices")
        #expect(some.asking == "Remove it? 2 of its 3 invoices will count as test sends; "
                + "the other also went to another of the client's addresses.")
    }

    @Test("an invoice copied to the address counts as one that went to it, and one copied to another of the client's addresses is not said to become a test send")
    func acopiedAddressCountsAsReached() throws {
        let context = try Self.store()
        let client = Self.drayton(context)
        Self.send(Self.invoice(context, for: client, number: 1_102, dayKey: "2026-02-10"),
                  to: ["treasurer@draytonarts.example"], copied: ["office@draytonarts.example"], in: context)
        Self.send(Self.invoice(context, for: client, number: 1_103, dayKey: "2026-03-10"),
                  to: ["bookkeeper@cedarhillyo.example"], copied: ["treasurer@draytonarts.example"], in: context)
        let presenter = ClientsPresenter(clients: try context.fetch(FetchDescriptor<Client>()))

        let line = try #require(presenter.pages[client.id]).usedBefore[1]
        #expect(line.said == "2 invoices")
        #expect(line.asking == "Remove it? 1 of its 2 invoices will count as a test send; "
                + "the other also went to another of the client's addresses.")
    }

    @Test("an invoice sent to the address and, in a message of its own, to another of the client's addresses is not said to become a test send")
    func aseparateSendToAnotherAddressKeepsTheInvoiceReal() throws {
        let context = try Self.store()
        let client = Self.drayton(context)
        let invoice = Self.invoice(context, for: client, number: 1_102, dayKey: "2026-02-10")
        Self.send(invoice, to: ["treasurer@draytonarts.example"], in: context)
        Self.send(invoice, to: ["office@draytonarts.example"], in: context)
        let presenter = ClientsPresenter(clients: try context.fetch(FetchDescriptor<Client>()))

        let line = try #require(presenter.pages[client.id]).usedBefore[1]
        #expect(line.said == "1 invoice")
        #expect(line.asking == "Remove it? Its invoice also went to another of the client's addresses, "
                + "so it will not count as a test send.")
    }

    @Test("a client that never moved lists nothing used before")
    func aclientThatNeverMovedListsNothing() throws {
        let context = try Self.store()
        let client = Self.client(context, "Calder Street Theatre")
        let presenter = ClientsPresenter(clients: try context.fetch(FetchDescriptor<Client>()),
                                         sendingAddress: "calderstreettheatre@client.example")

        #expect(try #require(presenter.pages[client.id]).usedBefore.isEmpty)
    }
}

/// ovation#482. What the presses on a client's page do, as a value (PRD 51j1).
@MainActor
struct ClientPageInteractionTests {

    private static func page(_ status: TaxStatus) throws -> ClientsPresenter.Page {
        let context = ModelContext(try OvationSchema.container(inMemory: true))
        let client = Client(name: "Calder Street Theatre", taxStatus: status)
        context.insert(client)
        return try #require(ClientsPresenter(clients: [client]).pages[client.id])
    }

    @Test("pressing the value opens the two answers and pressing it again closes them")
    func thevalueOpensTheAnswers() {
        var state = ClientPageInteraction()
        state.pressTaxValue()
        #expect(state.taxIsOpen)
        state.pressTaxValue()
        #expect(!state.taxIsOpen)
    }

    @Test("a change to a recorded status writes nothing until Change to is pressed")
    func achangeWaitsForChangeTo() throws {
        var state = ClientPageInteraction()
        state.pressTaxValue()

        #expect(state.pressAnswer(.exempt, on: try Self.page(.notExempt)) == nil)
        #expect(state.asking?.to == .exempt)
        #expect(!state.taxIsOpen, "the answers close while it asks")

        #expect(state.change() == .exempt)
        #expect(state.asking == nil)
    }

    @Test("Keep writes nothing and closes the question")
    func keepWritesNothing() throws {
        var state = ClientPageInteraction()
        _ = state.pressAnswer(.exempt, on: try Self.page(.notExempt))

        state.keep()

        #expect(state.asking == nil)
        #expect(state.change() == nil, "nothing is left to change to")
    }

    @Test("a first answer is written at once, with no question")
    func afirstAnswerIsWrittenAtOnce() throws {
        var state = ClientPageInteraction()
        #expect(state.pressAnswer(.notExempt, on: try Self.page(.neverRecorded)) == .notExempt)
        #expect(state.asking == nil)
    }

    @Test("Remove on an address used before asks first, and only its second Remove names the address to remove (ovation#1055)")
    func removeAsksFirst() {
        var state = ClientPageInteraction()
        state.pressRemove("dan@danwrightphoto.example")
        #expect(state.removing == "dan@danwrightphoto.example")

        #expect(state.confirmRemove() == "dan@danwrightphoto.example")
        #expect(state.removing == nil)
        #expect(state.confirmRemove() == nil, "a second press removes nothing more")
    }

    @Test("Keep closes the question and removes nothing, and Remove on another address moves the question to it")
    func keepRemovesNothing() {
        var state = ClientPageInteraction()
        state.pressRemove("dan@danwrightphoto.example")
        state.pressRemove("treasurer@draytonarts.example")
        #expect(state.removing == "treasurer@draytonarts.example")

        state.keepAddress()

        #expect(state.removing == nil)
        #expect(state.confirmRemove() == nil)
    }
}
