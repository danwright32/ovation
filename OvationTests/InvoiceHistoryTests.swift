import Foundation
import SwiftData
import Testing

/// ovation#556, PRD 51d and 51o. The invoice's history, built from what is recorded.
///
/// EVERY ENTRY IS SOMETHING THE STORE HOLDS. The pane names what the system did, one
/// sentence a line, and a fact that was never recorded is said to be missing rather
/// than drawn from a neighbouring one (L192): the creation day on an invoice written
/// before schema version 4, and who a send went to, which a settled send does not keep.
@MainActor
struct InvoiceHistoryTests {

    /// 2026-11-12 at noon in New York, pinned (L130).
    private static let noon = Date(timeIntervalSince1970: 1_794_531_600)
    private static func day(_ offset: Int) -> BusinessDate {
        .stamping(noon.addingTimeInterval(TimeInterval(offset) * 86_400))
    }

    private static func context() throws -> ModelContext {
        ModelContext(try OvationSchema.container(inMemory: true))
    }

    /// A sent invoice for 375.00, created ten days before noon.
    private static func invoice(_ context: ModelContext, createdOn: BusinessDate? = day(-10),
                                sent: Bool = true) -> Invoice {
        let client = Client(name: "Cedar Hill Youth Orchestra", taxStatus: .notExempt)
        client.setEmail("booker@example.com")
        context.insert(client)
        let invoice = Invoice(client: client, kind: .photography, invoiceDate: day(-10),
                              hourlyRate: Money(dollars: 250), taxRate: .newYorkCity, createdOn: createdOn)
        context.insert(invoice)
        invoice.add(LineItem.flat(Money(dollars: 375), describedAs: "Photography"))
        invoice.number = 1_123
        if sent { invoice.recordSendState(.sent(route: .ovationSentIt, at: noon.addingTimeInterval(-5 * 86_400))) }
        return invoice
    }

    private static func pay(_ invoice: Invoice, _ amount: Money, by method: PaymentMethod,
                            on day: BusinessDate, in context: ModelContext,
                            source: AllocationSource = .recordedWithThePayment) -> Payment {
        let payment = Payment(client: invoice.client, amount: amount, method: method, receivedOn: day)
        context.insert(payment)
        context.insert(PaymentAllocation(payment: payment, invoice: invoice, amount: amount,
                                         allocatedOn: day, source: source))
        return payment
    }

    private static func said(_ entries: [InvoiceHistory.Entry]) -> [String] {
        entries.map { [$0.when, $0.what, $0.more].compactMap { $0 }.joined(separator: " | ") }
    }

    @Test("a draft made from a booking says so, on the day it was created")
    func adraftFromABooking() throws {
        let context = try Self.context()
        let invoice = Self.invoice(context, sent: false)
        let shoot = Shoot(name: "Autumn Evensong", when: .dayOnly(Self.day(-10)), venue: "St Anne's")
        shoot.bookingKey = "booking-1"
        invoice.add(shoot)

        let history = InvoiceHistory(invoice, readOn: .inTheFixturesYear)

        #expect(Self.said(history.entries) == ["2 Nov | Draft created | from a Downbeat booking"])
        #expect(history.unrecorded.isEmpty)
    }

    @Test("a draft made by hand says it was created and nothing about where from")
    func adraftByHand() throws {
        let context = try Self.context()
        let history = InvoiceHistory(Self.invoice(context, sent: false), readOn: .inTheFixturesYear)
        #expect(Self.said(history.entries) == ["2 Nov | Draft created"])
    }

    /// Issue #556: `createdOn` is nil on every invoice written before version 4, and
    /// the pane leaves it out rather than guesses. It says the day is missing instead.
    @Test("an invoice with no recorded creation day leaves the entry out and says the day was not recorded")
    func nocreationDay() throws {
        let context = try Self.context()
        let history = InvoiceHistory(Self.invoice(context, createdOn: nil), readOn: .inTheFixturesYear)

        #expect(!history.entries.contains { $0.what == "Draft created" })
        #expect(history.entries.map(\.what) == ["Sent"])
        #expect(history.unrecorded.contains(InvoiceHistory.creationNotRecorded))
    }

    @Test("a send with no record is Sent on its day, with no address rather than the client's")
    func sentByOvation() throws {
        let context = try Self.context()
        let entries = InvoiceHistory(Self.invoice(context), readOn: .inTheFixturesYear).entries
        #expect(Self.said(entries) == ["2 Nov | Draft created", "7 Nov | Sent"])
    }

    @Test("a send found in the mailbox says where it was found")
    func sentFromTheMailbox() throws {
        let context = try Self.context()
        let invoice = Self.invoice(context)
        invoice.recordSendState(.sent(route: .foundInTheMailbox, at: Self.noon))
        #expect(Self.said(InvoiceHistory(invoice, readOn: .inTheFixturesYear).entries).last
                    == "12 Nov | Sent | found in Gmail's Sent folder")
    }

    @Test("a send Gmail never answered is a send started, and says it is not known whether it went")
    func anunsettledSend() throws {
        let context = try Self.context()
        let invoice = Self.invoice(context)
        invoice.recordSendState(.attempting(SendAttempt(destination: ["booker@example.com"], copied: [],
                                                     wasRedirected: false, renderSHA256: "x",
                                                     startedAt: Self.noon, document: nil)))
        #expect(Self.said(InvoiceHistory(invoice, readOn: .inTheFixturesYear).entries).last
                    == "12 Nov | Send started | Gmail has not said whether it went")
    }

    @Test("each payment is its own entry naming its amount and method, oldest first")
    func payments() throws {
        let context = try Self.context()
        let invoice = Self.invoice(context)
        _ = Self.pay(invoice, Money(dollars: 100), by: .zelle, on: Self.day(-1), in: context)
        _ = Self.pay(invoice, Money(dollars: 200), by: .check, on: Self.day(-3), in: context)

        let said = Self.said(InvoiceHistory(invoice, readOn: .inTheFixturesYear).entries)

        #expect(Array(said.suffix(2)) == ["9 Nov | Payment recorded | $200.00 by check",
                                          "11 Nov | Payment recorded | $100.00 by Zelle"])
    }

    @Test("a check that cleared is its own entry on the day it cleared, after the payment")
    func acheckThatCleared() throws {
        let context = try Self.context()
        let invoice = Self.invoice(context)
        let check = Self.pay(invoice, Money(dollars: 375), by: .check, on: Self.day(-3), in: context)
        check.markCleared(on: Self.day(-1))

        let said = Self.said(InvoiceHistory(invoice, readOn: .inTheFixturesYear).entries)

        #expect(Array(said.suffix(2)) == ["9 Nov | Payment recorded | $375.00 by check",
                                          "11 Nov | Cleared"])
    }

    @Test("held money put on the invoice is not called a payment, and taking it off is its own entry")
    func heldMoney() throws {
        let context = try Self.context()
        let invoice = Self.invoice(context)
        let deposit = Payment(client: invoice.client, amount: Money(dollars: 100), method: .zelle,
                              receivedOn: Self.day(-20))
        context.insert(deposit)
        let applied = PaymentAllocation(payment: deposit, invoice: invoice, amount: Money(dollars: 100),
                                        allocatedOn: Self.day(-4), source: .heldMoney)
        context.insert(applied)
        applied.releasedOn = Self.day(-2)

        let said = Self.said(InvoiceHistory(invoice, readOn: .inTheFixturesYear).entries)

        #expect(Array(said.suffix(2)) == ["8 Nov | Held money applied | $100.00",
                                          "10 Nov | Held money removed | $100.00"])
        #expect(!said.contains { $0.contains("Payment recorded") })
    }

    /// ovation#96, decision 3. When a draft's total falls under the money on it, the
    /// pass releases the share and writes what still fits in its place IN THE SAME
    /// WRITE, so the two rows carry one stamped moment. The history says the move
    /// once, as the amount that left, and never records one payment twice.
    @Test("a share cut when the total fell says how much moved to held money, and the payment is recorded once")
    func ashareCutByTheTotalSaysWhereItWent() throws {
        let context = try Self.context()
        let invoice = Self.invoice(context, sent: false)
        let payment = Self.pay(invoice, Money(dollars: 375), by: .zelle, on: Self.day(-6), in: context)
        let first = try #require(invoice.allocations.only)
        first.releasedOn = Self.day(-3)
        context.insert(PaymentAllocation(payment: payment, invoice: invoice, amount: Money(dollars: 300),
                                         allocatedOn: Self.day(-3), source: .recordedWithThePayment))

        let said = Self.said(InvoiceHistory(invoice, readOn: .inTheFixturesYear).entries)

        #expect(said == ["2 Nov | Draft created",
                         "6 Nov | Payment recorded | $375.00 by Zelle",
                         "9 Nov | Moved to held money | $75.00"])
    }

    @Test("held money cut when the total fell says how much moved, and is applied once")
    func heldMoneyCutByTheTotalSaysWhereItWent() throws {
        let context = try Self.context()
        let invoice = Self.invoice(context, sent: false)
        let deposit = Payment(client: invoice.client, amount: Money(dollars: 500), method: .zelle,
                              receivedOn: Self.day(-20))
        context.insert(deposit)
        let applied = PaymentAllocation(payment: deposit, invoice: invoice, amount: Money(dollars: 375),
                                        allocatedOn: Self.day(-6), source: .heldMoney)
        context.insert(applied)
        applied.releasedOn = Self.day(-3)
        context.insert(PaymentAllocation(payment: deposit, invoice: invoice, amount: Money(dollars: 100),
                                         allocatedOn: Self.day(-3), source: .heldMoney))

        let said = Self.said(InvoiceHistory(invoice, readOn: .inTheFixturesYear).entries)

        #expect(Array(said.suffix(2)) == ["6 Nov | Held money applied | $375.00",
                                          "9 Nov | Moved to held money | $275.00"])
    }

    @Test("a payment taken off a live draft whole says it moved to held money, and a cancellation still releases")
    func apaymentTakenOffWholeSaysWhereItWent() throws {
        let context = try Self.context()
        let draft = Self.invoice(context, sent: false)
        _ = Self.pay(draft, Money(dollars: 100), by: .zelle, on: Self.day(-6), in: context)
        try #require(draft.allocations.only).releasedOn = Self.day(-3)
        let cancelled = Self.invoice(context)
        _ = Self.pay(cancelled, Money(dollars: 100), by: .zelle, on: Self.day(-6), in: context)
        try #require(cancelled.allocations.only).releasedOn = Self.day(-1)
        cancelled.closure = .cancelled(on: Self.day(-1), reason: "the concert moved")

        #expect(Self.said(InvoiceHistory(draft, readOn: .inTheFixturesYear).entries).last == "9 Nov | Moved to held money | $100.00")
        #expect(Self.said(InvoiceHistory(cancelled, readOn: .inTheFixturesYear).entries).suffix(2)
                    == ["11 Nov | Payment released | $100.00", "11 Nov | Canceled"])
    }

    @Test("a canceled invoice ends with Canceled")
    func cancelled() throws {
        let context = try Self.context()
        let invoice = Self.invoice(context)
        invoice.closure = .cancelled(on: Self.day(0), reason: "")
        #expect(Self.said(InvoiceHistory(invoice, readOn: .inTheFixturesYear).entries).last == "12 Nov | Canceled")
    }

    // MARK: where the pane goes (ovation#597)

    /// Dan, 2026-09-28: at the full 1064 window the screen is 856 wide and the pane
    /// pushes, leaving the invoice its 556; at the 860 half screen window the screen
    /// is 652 and it covers the right of the invoice instead of squeezing it to 352.
    @Test("the pane pushes at the full window and covers at half screen, decided by the width left to the invoice")
    func thepaneCoversAtHalfScreen() {
        typealias Layout = InvoiceScreenView.HistoryLayout
        #expect(Layout.forWidth(OvationWindow.minimumWidth - OvationWindow.railWidth) == .cover)
        #expect(Layout.forWidth(652) == .cover)
        #expect(Layout.forWidth(856) == .push, "556 left beside the pane is PRD 51d's width, so it pushes")
        #expect(Layout.forWidth(855.5) == .cover, "half a point short of 556 left is too narrow")
        #expect(Layout.forWidth(1_200) == .push)
    }

    // MARK: the messages sent (ovation#596)

    /// A message Gmail accepted, recorded against the invoice as the sender records one.
    @discardableResult
    private static func record(_ kind: SentMessageKind, on invoice: Invoice, dayOffset: Int,
                               to recipients: [String] = ["booker@example.com"],
                               document: DocumentReference? = nil, figures: SentFigures? = nil,
                               in context: ModelContext) -> SentMessage {
        let message = SentMessage(kind: kind, recipients: recipients, copied: [],
                                  sentAt: noon.addingTimeInterval(TimeInterval(dayOffset) * 86_400),
                                  subject: "Invoice 1123", gmailThreadID: "thread-1", messageID: "<m1@messages.example>", gmailMessageID: nil,
                                  document: document, figures: figures)
        context.insert(message)
        message.invoice = invoice
        return message
    }

    @Test("a send Ovation recorded says who it went to, as it went, not the client's address today")
    func sentSaysWhoItWentTo() throws {
        let context = try Self.context()
        let invoice = Self.invoice(context)
        Self.record(.invoice, on: invoice, dayOffset: -5, to: ["booker@example.com", "office@example.com"],
                    in: context)
        invoice.client?.setEmail("someone.new@example.com")

        let history = InvoiceHistory(invoice, readOn: .inTheFixturesYear)

        #expect(Self.said(history.entries)
                    == ["2 Nov | Draft created", "7 Nov | Sent | to booker@example.com, office@example.com"])
        #expect(history.unrecorded.isEmpty, "nothing is missing once the first send was recorded")
    }

    @Test("each reminder and copy is its own entry, on its day, saying who it went to")
    func remindersAndCopiesAreListed() throws {
        let context = try Self.context()
        let invoice = Self.invoice(context)
        Self.record(.invoice, on: invoice, dayOffset: -5, in: context)
        Self.record(.copy, on: invoice, dayOffset: -1, to: ["accounts@example.com"], in: context)
        Self.record(.reminder, on: invoice, dayOffset: -3, in: context)
        Self.record(.reminder, on: invoice, dayOffset: 0, in: context)

        #expect(Self.said(InvoiceHistory(invoice, readOn: .inTheFixturesYear).entries) == [
            "2 Nov | Draft created",
            "7 Nov | Sent | to booker@example.com",
            "9 Nov | Reminder sent | to booker@example.com",
            "11 Nov | Copy sent | to accounts@example.com",
            "12 Nov | Reminder sent | to booker@example.com",
        ])
    }

    /// ovation#949. A corrected copy is its own kind of message, never read as a copy,
    /// and never as the send that issued the invoice, which stays the first send:
    /// a reminder replies onto that, and its subject is the one Gmail threads by.
    @Test("a corrected invoice is its own entry, not a copy, and the first send still issued the invoice")
    func acorrectionIsItsOwnEntry() throws {
        let context = try Self.context()
        let invoice = Self.invoice(context)
        let first = Self.record(.invoice, on: invoice, dayOffset: -5, in: context)
        Self.record(.correction, on: invoice, dayOffset: -2, to: ["accounts@example.com"], in: context)

        #expect(Self.said(InvoiceHistory(invoice, readOn: .inTheFixturesYear).entries) == [
            "2 Nov | Draft created",
            "7 Nov | Sent | to booker@example.com",
            "10 Nov | Corrected invoice sent | to accounts@example.com",
        ])
        #expect(invoice.issuingMessage?.id == first.id, "a correction was taken for the send that issued the invoice")
    }

    // MARK: what a correction replaced (ovation#1090)

    /// A page's figures, with only the total and what was owed mattering here.
    private static func page(total: Int64, owed: Int64) -> SentFigures {
        SentFigures(total: Money(cents: total), tax: .zero, discount: .zero, paid: Money(cents: total - owed),
                    owed: Money(cents: owed), chargedUnder: .notExempt, taxRate: .newYorkCity)
    }

    @Test("a corrected invoice's entry says the total the client was sent before it and that nothing was owed")
    func acorrectionSaysWhatItReplacedWithNothingOwed() throws {
        let context = try Self.context()
        let invoice = Self.invoice(context)
        Self.record(.invoice, on: invoice, dayOffset: -5, figures: Self.page(total: 55_526, owed: 0), in: context)
        Self.record(.correction, on: invoice, dayOffset: -1, figures: Self.page(total: 69_136, owed: 13_610),
                    in: context).appliedAt = Self.noon

        let corrected = try Self.entry("Corrected invoice sent", in: invoice)

        #expect(corrected.was == "Was $555.26 total, nothing owed")
        #expect(corrected.more == "to booker@example.com", "the line was put in place of who it went to")
    }

    @Test("a corrected invoice's entry says what was still owed when an amount was")
    func acorrectionSaysWhatWasOwed() throws {
        let context = try Self.context()
        let invoice = Self.invoice(context)
        Self.record(.invoice, on: invoice, dayOffset: -5, figures: Self.page(total: 125_000, owed: 113_610),
                    in: context)
        Self.record(.correction, on: invoice, dayOffset: -1, figures: Self.page(total: 140_000, owed: 128_610),
                    in: context).appliedAt = Self.noon

        #expect(try Self.entry("Corrected invoice sent", in: invoice).was == "Was $1,250.00 total, $1,136.10 owed")
    }

    @Test("a second correction's entry says what the first correction told the client, and the first says what the send did")
    func asecondCorrectionSaysWhatTheFirstSaid() throws {
        let context = try Self.context()
        let invoice = Self.invoice(context)
        Self.record(.invoice, on: invoice, dayOffset: -5, figures: Self.page(total: 55_526, owed: 0), in: context)
        Self.record(.reminder, on: invoice, dayOffset: -4, in: context)
        Self.record(.correction, on: invoice, dayOffset: -3, figures: Self.page(total: 69_136, owed: 13_610),
                    in: context).appliedAt = Self.noon
        Self.record(.copy, on: invoice, dayOffset: -2, in: context)
        Self.record(.correction, on: invoice, dayOffset: -1, figures: Self.page(total: 77_301, owed: 21_775),
                    in: context).appliedAt = Self.noon

        let history = InvoiceHistory(invoice, readOn: .inTheFixturesYear)

        #expect(history.entries.filter { $0.what == "Corrected invoice sent" }.map(\.was) == [
            "Was $555.26 total, nothing owed",
            "Was $691.36 total, $136.10 owed",
        ])
    }

    @Test("a first correction of an invoice billed in QuickBooks says the figures kept with it")
    func acorrectionOfAQuickBooksInvoiceSaysTheKeptFigures() throws {
        let context = try Self.context()
        let invoice = Self.invoice(context)
        invoice.recordSendState(.sent(route: .billedInQuickBooks, at: Self.noon.addingTimeInterval(-5 * 86_400)))
        let corrected = Self.record(.correction, on: invoice, dayOffset: -1,
                                    figures: Self.page(total: 69_136, owed: 69_136), in: context)
        corrected.appliedAt = Self.noon
        corrected.replacedFigures = Self.page(total: 55_526, owed: 55_526)

        #expect(try Self.entry("Corrected invoice sent", in: invoice).was == "Was $555.26 total, $555.26 owed")
    }

    @Test("no entry but a correction's says what it replaced")
    func onlyACorrectionSaysWhatItReplaced() throws {
        let context = try Self.context()
        let invoice = Self.invoice(context)
        Self.record(.invoice, on: invoice, dayOffset: -5, figures: Self.page(total: 55_526, owed: 0), in: context)
        Self.record(.reminder, on: invoice, dayOffset: -3, figures: Self.page(total: 55_526, owed: 0), in: context)
        Self.record(.copy, on: invoice, dayOffset: -2, figures: Self.page(total: 55_526, owed: 0), in: context)
        _ = Self.pay(invoice, Money(dollars: 100), by: .zelle, on: Self.day(0), in: context)

        #expect(InvoiceHistory(invoice, readOn: .inTheFixturesYear).entries.allSatisfy { $0.was == nil })
    }

    // MARK: how each send is known (ovation#1110)

    /// What each kind of message's row says beside who it went to, for each thing
    /// that can say it went. Only a send Gmail was seen to accept says nothing more.
    @Test("each message row says beside who it went to how its send is known, unless Gmail was seen to accept it",
          arguments: [SentMessageKind.reminder, .copy, .correction],
          [SendEvidence?.none, .gmailAccepted, .foundInTheMailbox, .danSaidSo])
    func eachRowSaysHowItsSendIsKnown(kind: SentMessageKind, evidence: SendEvidence?) throws {
        let context = try Self.context()
        let invoice = Self.invoice(context)
        Self.record(.invoice, on: invoice, dayOffset: -5, in: context)
        Self.record(kind, on: invoice, dayOffset: -2, to: ["accounts@example.com", "office@example.com"],
                    in: context).establishedBy = evidence

        let how: String
        switch evidence {
        case nil, .gmailAccepted?: how = ""
        case .foundInTheMailbox?: how = ", found in Gmail's Sent folder"
        case .danSaidSo?: how = ", you said it went out"
        }
        let what = ["reminder": "Reminder sent", "copy": "Copy sent", "correction": "Corrected invoice sent"][kind.rawValue]!
        #expect(Self.said(InvoiceHistory(invoice, readOn: .inTheFixturesYear).entries).last
                    == "10 Nov | \(what) | to accounts@example.com, office@example.com\(how)")
    }

    /// The send that issued the invoice reads the same rule, so its row cannot keep
    /// quiet about a send Gmail was not seen to accept.
    @Test("the send that issued the invoice says how it is known too", arguments: SendEvidence.allCases)
    func theIssuingSendSaysHowItIsKnown(evidence: SendEvidence) throws {
        let context = try Self.context()
        let invoice = Self.invoice(context)
        Self.record(.invoice, on: invoice, dayOffset: -5, in: context).establishedBy = evidence

        let expected: String
        switch evidence {
        case .gmailAccepted: expected = "7 Nov | Sent | to booker@example.com"
        case .foundInTheMailbox: expected = "7 Nov | Sent | to booker@example.com, found in Gmail's Sent folder"
        case .danSaidSo: expected = "7 Nov | Sent | to booker@example.com, you said it went out"
        }
        #expect(Self.said(InvoiceHistory(invoice, readOn: .inTheFixturesYear).entries).last == expected)
    }

    @Test("a message with no recorded address still says how its send is known, on its own")
    func noAddressStillSaysHowItIsKnown() throws {
        let context = try Self.context()
        let invoice = Self.invoice(context)
        Self.record(.correction, on: invoice, dayOffset: -2, to: [], in: context).establishedBy = .foundInTheMailbox
        #expect(Self.said(InvoiceHistory(invoice, readOn: .inTheFixturesYear).entries).last
                    == "10 Nov | Corrected invoice sent | found in Gmail's Sent folder")
    }

    /// A correction found in the Sent folder and the invoice found there read one
    /// phrase, so the two rows cannot drift apart.
    @Test("a correction found in the Sent folder says it in the invoice's own Sent row's words")
    func oneWordingForTheSentFolder() throws {
        let context = try Self.context()
        let invoice = Self.invoice(context)
        invoice.recordSendState(.sent(route: .foundInTheMailbox, at: Self.noon.addingTimeInterval(-5 * 86_400)))
        Self.record(.correction, on: invoice, dayOffset: -2, to: [], in: context).establishedBy = .foundInTheMailbox

        let said = InvoiceHistory(invoice, readOn: .inTheFixturesYear).entries
        #expect(said.first { $0.what == "Sent" }?.more == InvoiceHistory.foundInGmailsSentFolder)
        #expect(said.first { $0.what == "Corrected invoice sent" }?.more == InvoiceHistory.foundInGmailsSentFolder)
    }

    @Test("every kind of message keeps the raw value it is stored under")
    func everyKindKeepsItsStoredValue() {
        #expect(SentMessageKind.allCases.map(\.rawValue) == ["invoice", "reminder", "copy", "correction"])
    }

    @Test("an invoice sent before sends were recorded says who it first went to was not recorded")
    func anEarlierSendSaysItWasNotRecorded() throws {
        let context = try Self.context()
        let invoice = Self.invoice(context)
        Self.record(.reminder, on: invoice, dayOffset: 0, in: context)

        let history = InvoiceHistory(invoice, readOn: .inTheFixturesYear)

        #expect(Self.said(history.entries).suffix(2) == ["7 Nov | Sent", "12 Nov | Reminder sent | to booker@example.com"])
        #expect(history.unrecorded == [InvoiceHistory.firstSendNotRecorded])
        #expect(InvoiceHistory.firstSendNotRecorded
                    == "Who this invoice first went to was not recorded, and neither was any reminder or copy sent before Ovation began recording them.")
        #expect(InvoiceHistory(Self.invoice(context, sent: false), readOn: .inTheFixturesYear).unrecorded.isEmpty,
                "a draft has not gone anywhere, so nothing about a send is missing")
    }

    /// PRD 51o. After Record, the history opens with the new payment marked, and the
    /// new payment is found by comparing the entries before and after, never by
    /// position, which a second payment on the same day would make ambiguous (L237).
    @Test("the payment just recorded is the payment entry that was not there before")
    func theNewPaymentIsFound() throws {
        let context = try Self.context()
        let invoice = Self.invoice(context)
        _ = Self.pay(invoice, Money(dollars: 100), by: .zelle, on: Self.day(0), in: context)
        let before = InvoiceHistory(invoice, readOn: .inTheFixturesYear).entries
        _ = Self.pay(invoice, Money(dollars: 100), by: .zelle, on: Self.day(0), in: context)
        let after = InvoiceHistory(invoice, readOn: .inTheFixturesYear).entries

        let marked = InvoiceHistory.newlyRecorded(before: before, after: after)

        #expect(marked.count == 1)
        let entry = try #require(after.first { marked.contains($0.id) })
        #expect(entry.what == "Payment recorded")
        #expect(!before.contains { $0.id == entry.id })
    }

    @Test("nothing new, nothing marked, and a new entry that is not a payment is not marked")
    func onlyPaymentsAreMarked() throws {
        let context = try Self.context()
        let invoice = Self.invoice(context, sent: false)
        let before = InvoiceHistory(invoice, readOn: .inTheFixturesYear).entries
        invoice.recordSendState(.sent(route: .ovationSentIt, at: Self.noon))
        let after = InvoiceHistory(invoice, readOn: .inTheFixturesYear).entries

        #expect(InvoiceHistory.newlyRecorded(before: before, after: before).isEmpty)
        #expect(InvoiceHistory.newlyRecorded(before: before, after: after).isEmpty)
    }

    // MARK: paid in full, one predicate (L16)

    @Test("paid in full is money covering a priced total, never a comp and never an unpriced draft")
    func paidInFull() throws {
        let context = try Self.context()
        let owed = Self.invoice(context)
        #expect(!owed.isPaidInFull)
        _ = Self.pay(owed, try #require(owed.total.price), by: .zelle, on: Self.day(0), in: context)
        #expect(owed.isPaidInFull)

        let part = Self.invoice(context)
        _ = Self.pay(part, Money(dollars: 100), by: .zelle, on: Self.day(0), in: context)
        #expect(!part.isPaidInFull)

        // A PRICED COMP OWES NOTHING AND WAS NOT PAID (PRD 5.1b): no receipt, no Paid in full.
        let comp = Self.invoice(context)
        comp.lineItems.forEach { $0.unitAmount = .zero }
        #expect(!comp.isPaidInFull)

        // ovation#582. An unpriced draft with money on it is not paid, whatever it totals.
        let unpriced = Invoice(client: owed.client, kind: .photography, invoiceDate: Self.day(0),
                               hourlyRate: Money(dollars: 250), taxRate: .newYorkCity, createdOn: nil)
        context.insert(unpriced)
        unpriced.add(Shoot(name: "Autumn Evensong", when: .dayOnly(Self.day(0)), venue: nil))
        _ = Self.pay(unpriced, Money(dollars: 50), by: .zelle, on: Self.day(0), in: context)
        #expect(unpriced.isUnpriced)
        #expect(!unpriced.isPaidInFull)
    }

    @Test("an invoice whose total is below zero is never paid in full, and still owes nothing")
    func belowZeroIsNeverPaidInFull() throws {
        let context = try Self.context()
        let invoice = Self.invoice(context, sent: false)
        invoice.referralCredit = ReferralCredit(hours: Hours(whole: 2), at: Money(dollars: 250),
                                                earnedFrom: nil)
        _ = Self.pay(invoice, Money(dollars: 50), by: .zelle, on: Self.day(0), in: context)
        try #require(invoice.total.price.map { $0 < .zero } == true, "the fixture no longer totals below zero")

        #expect(!invoice.isPaidInFull)
        // Owing nothing keeps it out of the open invoices held money is offered to.
        #expect(invoice.paymentState == .paid)
        #expect(invoice.amountDue == .priced(.zero))
    }

    // MARK: the PDF each message went out with (ovation#949)

    /// A folder of kept PDFs for one case, removed with it.
    private final class Documents {
        let root = URL.temporaryDirectory
            .appending(path: "ovation-history-\(UUID().uuidString)", directoryHint: .isDirectory)
        /// Where opened copies go, beside the kept PDFs and never inside them.
        let opened = URL.temporaryDirectory
            .appending(path: "ovation-opened-\(UUID().uuidString)", directoryHint: .isDirectory)
        var store: DocumentStore { DocumentStore(root: root) }
        deinit {
            try? FileManager.default.removeItem(at: root)
            try? FileManager.default.removeItem(at: opened)
        }
    }

    private static func entry(_ what: String, in invoice: Invoice) throws -> InvoiceHistory.Entry {
        try #require(InvoiceHistory(invoice, readOn: .inTheFixturesYear).entries.first { $0.what == what })
    }

    @Test("a message's entry carries the PDF it went out with, one sent before version 11 says none was kept, and no other entry has one")
    func amessageEntryCarriesItsPDF() throws {
        let context = try Self.context()
        let invoice = Self.invoice(context)
        let reference = DocumentReference(relativePath: "ab/abc.pdf", sha256: "abc", byteCount: 9)
        Self.record(.invoice, on: invoice, dayOffset: -5, document: reference, in: context)
        Self.record(.reminder, on: invoice, dayOffset: -1, in: context)
        _ = Self.pay(invoice, Money(dollars: 100), by: .zelle, on: Self.day(0), in: context)

        #expect(try Self.entry("Sent", in: invoice).pdf == .kept(reference))
        #expect(try Self.entry("Reminder sent", in: invoice).pdf == .notKept)
        #expect(try Self.entry("Draft created", in: invoice).pdf == nil)
        #expect(try Self.entry("Payment recorded", in: invoice).pdf == nil)
        #expect(try Self.entry("Reminder sent", in: invoice).openPDF(in: Documents().root)
                    == .refused("No PDF kept, sent before this version"))
        #expect(try Self.entry("Payment recorded", in: invoice).openPDF(in: Documents().root) == nil)
    }

    /// The client may hold the page of a send Gmail never answered, so its entry
    /// carries the PDF the attempt names.
    @Test("a send started carries the PDF its attempt kept")
    func asendStartedCarriesItsPDF() throws {
        let context = try Self.context()
        let invoice = Self.invoice(context)
        let reference = DocumentReference(relativePath: "ab/abc.pdf", sha256: "abc", byteCount: 9)
        invoice.recordSendState(.attempting(SendAttempt(destination: ["booker@example.com"], copied: [],
                                                     wasRedirected: false, renderSHA256: "abc",
                                                     startedAt: Self.noon, document: reference)))

        #expect(try Self.entry("Send started", in: invoice).pdf == .kept(reference))
    }

    @Test("a lost send found in Gmail says who it went to and where it was found, and carries its PDF")
    func aFoundSendSaysWhoItWentTo() throws {
        let context = try Self.context()
        let invoice = Self.invoice(context)
        let reference = DocumentReference(relativePath: "ab/abc.pdf", sha256: "abc", byteCount: 9)
        invoice.recordSendState(.sent(route: .foundInTheMailbox, at: Self.noon))
        Self.record(.invoice, on: invoice, dayOffset: 0, document: reference, in: context)
            .establishedBy = .foundInTheMailbox

        let entry = try Self.entry("Sent", in: invoice)
        #expect(entry.more == "to booker@example.com, found in Gmail's Sent folder")
        #expect(entry.pdf == .kept(reference))
    }

    @Test("a send Ovation did not make carries no PDF, and one it made before recording sends kept none")
    func asendOvationDidNotMakeHasNoPDF() throws {
        let context = try Self.context()
        let found = Self.invoice(context)
        found.recordSendState(.sent(route: .foundInTheMailbox, at: Self.noon))
        #expect(try Self.entry("Sent", in: found).pdf == nil)

        let unrecorded = Self.invoice(context)
        #expect(try Self.entry("Sent", in: unrecorded).pdf == .notKept)
    }

    /// THE KEPT FILE ITSELF IS NEVER HANDED OUT. Whatever opens it can save into it,
    /// and the PDF the client got would then fail to verify for good, so what opens
    /// is a read only copy of the bytes just verified.
    @Test("opening a kept PDF verifies it and hands back a read only copy, so saving the copy leaves the kept file as sent")
    func opensAVerifiedCopy() throws {
        let context = try Self.context()
        let invoice = Self.invoice(context)
        let documents = Documents()
        let bytes = Data("%PDF-1.7 as it went".utf8)
        let reference = try documents.store.store(bytes, extension: "pdf")
        Self.record(.copy, on: invoice, dayOffset: -1, document: reference, in: context)

        let opened = try Self.entry("Copy sent", in: invoice).openPDF(in: documents.root, copyingInto: documents.opened)

        guard case .open(let url) = opened else {
            Issue.record("expected a copy to open, got \(String(describing: opened))")
            return
        }
        #expect(url != documents.store.url(for: reference), "the kept file itself was handed out")
        #expect(url.standardizedFileURL.path.hasPrefix(documents.opened.standardizedFileURL.path + "/"))
        #expect(try Data(contentsOf: url) == bytes)
        let permissions = try FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? Int
        #expect(permissions == 0o444)

        try Data("%PDF-1.7 highlighted".utf8).write(to: url, options: .atomic)
        #expect(documents.store.verify(reference) == .verified)
    }

    @Test("opening the same kept PDF twice opens it again, over the earlier read only copy")
    func opensTheSamePDFTwice() throws {
        let context = try Self.context()
        let invoice = Self.invoice(context)
        let documents = Documents()
        let reference = try documents.store.store(Data("%PDF-1.7 as it went".utf8), extension: "pdf")
        Self.record(.copy, on: invoice, dayOffset: -1, document: reference, in: context)
        let entry = try Self.entry("Copy sent", in: invoice)

        let first = entry.openPDF(in: documents.root, copyingInto: documents.opened)
        let second = entry.openPDF(in: documents.root, copyingInto: documents.opened)

        #expect(first == second)
        guard case .open = second else { Issue.record("the second open was refused: \(String(describing: second))"); return }
    }

    @Test("a verified PDF that cannot be copied to open says so, and hands out nothing")
    func acopyThatCannotBeMadeSaysSo() throws {
        let context = try Self.context()
        let invoice = Self.invoice(context)
        let documents = Documents()
        let reference = try documents.store.store(Data("%PDF-1.7 as it went".utf8), extension: "pdf")
        Self.record(.copy, on: invoice, dayOffset: -1, document: reference, in: context)
        // A file where the folder for copies belongs, so no copy can be written.
        try Data("in the way".utf8).write(to: documents.opened)

        let opened = try Self.entry("Copy sent", in: invoice).openPDF(in: documents.root, copyingInto: documents.opened)

        #expect(opened == .refused("Ovation could not make a copy of this PDF to open, so it was not opened."))
    }

    /// EACH VERDICT IS ITS OWN SENTENCE, because each needs a different remedy and none
    /// may be reported as another, and none of them opens the file.
    @Test("a kept PDF that does not verify says why in a sentence of its own, and is not opened",
          arguments: ["absent", "unreadable", "mismatch", "noHashRecorded", "pathRefused"])
    func eachVerdictHasItsOwnSentence(_ verdict: String) throws {
        let context = try Self.context()
        let invoice = Self.invoice(context)
        let documents = Documents()
        let stored = try documents.store.store(Data("%PDF-1.7 as it went".utf8), extension: "pdf")
        let url = try #require(documents.store.url(for: stored))
        var reference = stored
        switch verdict {
        case "absent": try FileManager.default.removeItem(at: url)
        case "unreadable":
            try FileManager.default.removeItem(at: url)
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        case "mismatch": try Data("%PDF-1.7 changed since".utf8).write(to: url, options: .atomic)
        case "noHashRecorded":
            reference = DocumentReference(relativePath: stored.relativePath, sha256: "", byteCount: stored.byteCount)
        default:
            reference = DocumentReference(relativePath: "../elsewhere.pdf", sha256: stored.sha256,
                                          byteCount: stored.byteCount)
        }
        Self.record(.reminder, on: invoice, dayOffset: -1, document: reference, in: context)

        let opened = try Self.entry("Reminder sent", in: invoice).openPDF(in: documents.root,
                                                                          copyingInto: documents.opened)

        let expected: [String: String] = [
            "absent": "The PDF kept for this message is missing from Ovation's documents folder.",
            "unreadable": "The PDF kept for this message is there but could not be read.",
            "mismatch": "The PDF kept for this message has changed since it was sent, so it is not the one the client got.",
            "noHashRecorded": "This message's record names a PDF but no fingerprint for it, so Ovation cannot tell it is the one that was sent.",
            "pathRefused": "This message's record points outside Ovation's documents folder, so the PDF was not opened.",
        ]
        #expect(opened == .refused(try #require(expected[verdict])))
        #expect(Set(expected.values).count == expected.count, "two verdicts share a sentence")
    }

    @Test("with no documents folder in this run, a kept PDF cannot be opened, and says so")
    func noDocumentsFolderSaysSo() throws {
        let context = try Self.context()
        let invoice = Self.invoice(context)
        Self.record(.copy, on: invoice, dayOffset: -1,
                    document: DocumentReference(relativePath: "ab/abc.pdf", sha256: "abc", byteCount: 9), in: context)

        #expect(try Self.entry("Copy sent", in: invoice).openPDF(in: nil)
                    == .refused("This copy of Ovation has no documents folder, so the PDF cannot be opened."))
    }

    // MARK: Open PDF under each send (ovation#949, PRD 11j)

    private static let changedSinceSent
        = "The PDF kept for this message has changed since it was sent, so it is not the one the client got."

    /// D17. EVERY SEND CARRIES THE LINE AND NOTHING ELSE DOES: the first send, a
    /// corrected invoice, a reminder and a copy each went to the client with a PDF,
    /// and a payment or the draft's creation did not.
    @Test("each send whose kept PDF verifies carries Open PDF, and no other entry carries a line")
    func eachSendCarriesOpenPDF() throws {
        let context = try Self.context()
        let invoice = Self.invoice(context)
        let documents = Documents()
        let kinds: [(SentMessageKind, Int)] = [(.invoice, -5), (.reminder, -3), (.copy, -2), (.correction, -1)]
        for (kind, offset) in kinds {
            let kept = try documents.store.store(Data("%PDF-1.7 \(kind.rawValue)".utf8), extension: "pdf")
            Self.record(kind, on: invoice, dayOffset: offset, document: kept, in: context)
        }
        _ = Self.pay(invoice, Money(dollars: 100), by: .zelle, on: Self.day(0), in: context)
        let history = InvoiceHistory(invoice, readOn: .inTheFixturesYear)

        let lines = InvoiceHistory.KeptPDFVerdicts().lines(for: history.entries, in: documents.root)

        let carrying = history.entries.filter { lines[$0.id] != nil }.map(\.what)
        #expect(carrying == ["Sent", "Reminder sent", "Copy sent", "Corrected invoice sent"])
        #expect(lines.values.allSatisfy { $0 == .openPDF })
        #expect(try Self.entry("Draft created", in: invoice).pdfLine(in: documents.root) == nil)
        #expect(try Self.entry("Payment recorded", in: invoice).pdfLine(in: documents.root) == nil)
    }

    /// D18, frame f11. The sentence is the code's own for that verdict, the same one
    /// a press would be told, so the line at rest and the press cannot name two
    /// different faults for one file.
    @Test("a send with no kept PDF says none was kept, and one that does not verify says why, in Open PDF's place",
          arguments: ["absent", "unreadable", "mismatch", "noHashRecorded", "pathRefused"])
    func asendThatCannotOpenSaysWhyAtRest(_ verdict: String) throws {
        let context = try Self.context()
        let invoice = Self.invoice(context)
        let documents = Documents()
        let stored = try documents.store.store(Data("%PDF-1.7 as it went".utf8), extension: "pdf")
        let url = try #require(documents.store.url(for: stored))
        var reference = stored
        switch verdict {
        case "absent": try FileManager.default.removeItem(at: url)
        case "unreadable":
            try FileManager.default.removeItem(at: url)
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        case "mismatch": try Data("%PDF-1.7 changed since".utf8).write(to: url, options: .atomic)
        case "noHashRecorded":
            reference = DocumentReference(relativePath: stored.relativePath, sha256: "", byteCount: stored.byteCount)
        default:
            reference = DocumentReference(relativePath: "../elsewhere.pdf", sha256: stored.sha256,
                                          byteCount: stored.byteCount)
        }
        Self.record(.correction, on: invoice, dayOffset: -1, document: reference, in: context)

        let sent = try Self.entry("Sent", in: invoice)
        let corrected = try Self.entry("Corrected invoice sent", in: invoice)

        #expect(sent.pdfLine(in: documents.root) == .notKept)
        #expect(InvoiceHistory.PDFLine.notKept.said == "No PDF kept, sent before this version")
        let line = corrected.pdfLine(in: documents.root)
        guard case .refused(let sentence) = line else {
            Issue.record("expected the sentence of the verdict, got \(String(describing: line))")
            return
        }
        #expect(line?.said == sentence)
        if verdict == "absent" {
            #expect(sentence == "The PDF kept for this message is missing from Ovation's documents folder.")
        }
        #expect(corrected.openPDF(in: documents.root, copyingInto: documents.opened) == .refused(sentence))
    }

    @Test("reading the line under a send copies nothing, which only a press does")
    func readingTheLineCopiesNothing() throws {
        let context = try Self.context()
        let invoice = Self.invoice(context)
        let documents = Documents()
        // Bytes of this case's own, so no other run's copy can stand at the path looked at.
        let reference = try documents.store.store(Data("%PDF-1.7 \(UUID().uuidString)".utf8), extension: "pdf")
        Self.record(.copy, on: invoice, dayOffset: -1, document: reference, in: context)
        let before = try documents.store.allFiles()

        #expect(try Self.entry("Copy sent", in: invoice).pdfLine(in: documents.root) == .openPDF)

        #expect(try documents.store.allFiles() == before)
        #expect(!FileManager.default.fileExists(atPath: InvoiceHistory.openedCopies
            .appending(path: reference.sha256 + ".pdf", directoryHint: .notDirectory).path))
    }

    @Test("with no documents folder in this run, a kept PDF's line says so and carries no control")
    func noDocumentsFolderSaysSoAtRest() throws {
        let context = try Self.context()
        let invoice = Self.invoice(context)
        Self.record(.copy, on: invoice, dayOffset: -1,
                    document: DocumentReference(relativePath: "ab/abc.pdf", sha256: "abc", byteCount: 9), in: context)

        #expect(try Self.entry("Copy sent", in: invoice).pdfLine(in: nil)
                    == .refused("This copy of Ovation has no documents folder, so the PDF cannot be opened."))
    }

    /// What the opener was handed, in order.
    private final class Opener {
        var handed: [URL] = []
        var answer: String?
        func open(_ file: URL) -> String? {
            handed.append(file)
            return answer
        }
    }

    @Test("a press on Open PDF hands the opener a read only copy of exactly what was kept, and says nothing")
    func apressOpensAVerifiedCopy() async throws {
        let context = try Self.context()
        let invoice = Self.invoice(context)
        let documents = Documents()
        let bytes = Data("%PDF-1.7 as it went".utf8)
        let reference = try documents.store.store(bytes, extension: "pdf")
        Self.record(.correction, on: invoice, dayOffset: -1, document: reference, in: context)
        let opener = Opener()

        let refusal = try await Self.entry("Corrected invoice sent", in: invoice)
            .openPDF(in: documents.root, copyingInto: documents.opened, handingTo: opener.open)

        #expect(refusal == nil)
        let copy = try #require(opener.handed.only)
        #expect(try Data(contentsOf: copy) == bytes)
        #expect(copy != documents.store.url(for: reference), "the kept file itself was handed out")
    }

    /// The file verified when the screen was read, so the control is on screen, and
    /// has changed by the time it is pressed.
    @Test("a press on a PDF changed since it was sent opens nothing, and answers with the sentence for a changed file")
    func apressOnAChangedFileRefuses() async throws {
        let context = try Self.context()
        let invoice = Self.invoice(context)
        let documents = Documents()
        let reference = try documents.store.store(Data("%PDF-1.7 as it went".utf8), extension: "pdf")
        Self.record(.correction, on: invoice, dayOffset: -1, document: reference, in: context)
        let entry = try Self.entry("Corrected invoice sent", in: invoice)
        try #require(entry.pdfLine(in: documents.root) == .openPDF, "the control was never on screen to press")
        try Data("%PDF-1.7 changed since".utf8)
            .write(to: try #require(documents.store.url(for: reference)), options: .atomic)
        let opener = Opener()

        let refusal = await entry.openPDF(in: documents.root, copyingInto: documents.opened,
                                          handingTo: opener.open)

        #expect(refusal == Self.changedSinceSent)
        #expect(opener.handed.isEmpty, "a file that is not the one the client got was opened")
        #expect(entry.pdfLine(in: documents.root) == .refused(Self.changedSinceSent))
    }

    @Test("a verified PDF the Mac could not open answers with what the Mac said")
    func whattheMacSaidIsHandedBack() async throws {
        let context = try Self.context()
        let invoice = Self.invoice(context)
        let documents = Documents()
        let reference = try documents.store.store(Data("%PDF-1.7 as it went".utf8), extension: "pdf")
        Self.record(.copy, on: invoice, dayOffset: -1, document: reference, in: context)
        let opener = Opener()
        opener.answer = "macOS could not open this PDF: no application is set to open it."

        let refusal = try await Self.entry("Copy sent", in: invoice)
            .openPDF(in: documents.root, copyingInto: documents.opened, handingTo: opener.open)

        #expect(refusal == opener.answer)
        #expect(opener.handed.count == 1)
    }

    // MARK: what a press shows (ovation#949)

    @Test("a press shows it started, a second press while it is opening is not taken, and an opened PDF puts Open PDF back")
    func apressShowsItStarted() {
        var presses = InvoiceHistory.PDFPresses()

        #expect(presses.line(for: "sent", atRest: .openPDF) == .openPDF)
        let taken = presses.press("sent")
        #expect(taken)
        #expect(presses.line(for: "sent", atRest: .openPDF) == .opening)
        #expect(InvoiceHistory.PDFLine.opening.said == "Opening")
        let takenTwice = presses.press("sent")
        #expect(!takenTwice, "a press was taken while the first was still opening")
        #expect(presses.line(for: "message-2", atRest: .openPDF) == .openPDF, "one press marked another send")

        presses.finish("sent", refusal: nil)
        #expect(presses.line(for: "sent", atRest: .openPDF) == .openPDF)
        let takenAgain = presses.press("sent")
        #expect(takenAgain, "an opened PDF could not be opened again")
    }

    @Test("a press that was refused says why where Open PDF was and keeps a control under it, until the invoice is read again")
    func arefusedPressTakesTheControlsPlace() {
        var presses = InvoiceHistory.PDFPresses()
        _ = presses.press("sent")
        presses.finish("sent", refusal: Self.changedSinceSent)

        let stands = presses.line(for: "sent", atRest: .openPDF)
        #expect(stands == .couldNotOpen(Self.changedSinceSent))
        #expect(stands?.said == Self.changedSinceSent)
        #expect(stands?.word == "Try again", "a refused press left nothing to press")
        #expect(stands?.isARefusal == true)
        #expect(presses.line(for: "message-2", atRest: .openPDF) == .openPDF)

        // Read again, the file is verified again: what stands at rest is the newer answer.
        presses.readAgain()
        #expect(presses.line(for: "sent", atRest: .openPDF) == .openPDF)
        #expect(presses.line(for: "sent", atRest: .refused(Self.changedSinceSent)) == .refused(Self.changedSinceSent))
    }

    @Test("a press still opening when the invoice is read again shows it is opening, and its refusal is not said over the newer reading")
    func apressAnsweredAfterARereadSaysNothingStale() {
        var presses = InvoiceHistory.PDFPresses()
        _ = presses.press("sent")

        presses.readAgain()
        #expect(presses.line(for: "sent", atRest: .openPDF) == .opening, "the press still running stopped showing")
        let takenWhileOpening = presses.press("sent")
        #expect(!takenWhileOpening, "a second press was taken while the first was still opening")

        presses.finish("sent", refusal: Self.changedSinceSent)
        #expect(presses.line(for: "sent", atRest: .openPDF) == .openPDF,
                "a refusal from before the reading was said over it")
        let takenAfter = presses.press("sent")
        #expect(takenAfter, "the control could not be pressed once the old press ended")
    }

    @Test("a press made before the invoice was opened again says nothing on the newer opening, even over a press made there")
    func apressFromAnEarlierOpeningSaysNothing() {
        var earlier = InvoiceHistory.PDFPresses()
        _ = earlier.press("sent")

        var opened = InvoiceHistory.PDFPresses()
        let taken = opened.press("sent")
        #expect(taken, "the newer opening could not be pressed")

        opened.finish("sent", pressedOn: earlier.openedAs, refusal: Self.changedSinceSent)
        #expect(opened.line(for: "sent", atRest: .openPDF) == .opening,
                "an earlier opening's press ended this opening's press")

        opened.finish("sent", pressedOn: opened.openedAs, refusal: nil)
        #expect(opened.line(for: "sent", atRest: .openPDF) == .openPDF)
    }

    @Test("two openings nobody has pressed on hold the same, and a press is a difference")
    func openingsNobodyPressedOnHoldTheSame() {
        #expect(InvoiceHistory.PDFPresses() == InvoiceHistory.PDFPresses(),
                "two untouched openings read as holding something")
        var pressed = InvoiceHistory.PDFPresses()
        _ = pressed.press("sent")
        #expect(pressed != InvoiceHistory.PDFPresses(), "a press held nothing")
    }

    /// THE WAY BACK. What stopped a press can pass (a copy that could not be written,
    /// a Mac that could not open it), so the sentence may not be the end of it.
    @Test("Try again is a press like the first: it takes the sentence down, shows it started, and comes to its own answer")
    func tryAgainIsAPress() {
        var presses = InvoiceHistory.PDFPresses()
        _ = presses.press("sent")
        presses.finish("sent", refusal: InvoiceHistory.couldNotCopy)
        #expect(presses.line(for: "sent", atRest: .openPDF) == .couldNotOpen(InvoiceHistory.couldNotCopy))

        let taken = presses.press("sent")
        #expect(taken, "the control under a refused press could not be pressed")
        #expect(presses.line(for: "sent", atRest: .openPDF) == .opening, "the sentence stood on through the second try")

        presses.finish("sent", refusal: nil)
        #expect(presses.line(for: "sent", atRest: .openPDF) == .openPDF)
    }

    @Test("only Open PDF and Try again are controls, and a sentence read with the screen has none")
    func whichLinesCarryAControl() {
        #expect(InvoiceHistory.PDFLine.openPDF.word == "Open PDF")
        #expect(InvoiceHistory.PDFLine.couldNotOpen("why").word == "Try again")
        #expect(InvoiceHistory.PDFLine.opening.word == nil)
        #expect(InvoiceHistory.PDFLine.notKept.word == nil)
        #expect(InvoiceHistory.PDFLine.refused("why").word == nil)
    }

    @Test("a sentence standing at rest stands whatever was pressed, and an entry that is no send has no line")
    func asentenceAtRestStands() {
        var presses = InvoiceHistory.PDFPresses()
        _ = presses.press("sent")

        #expect(presses.line(for: "sent", atRest: .notKept) == .notKept)
        #expect(presses.line(for: "sent", atRest: .refused("why")) == .refused("why"))
        #expect(presses.line(for: "sent", atRest: nil) == nil)
    }

    @Test("a screen reader hears which send each Open PDF opens")
    func openPDFSaysWhichSend() throws {
        let context = try Self.context()
        let invoice = Self.invoice(context)
        Self.record(.correction, on: invoice, dayOffset: -1, in: context)
        let sent = try Self.entry("Sent", in: invoice)
        let corrected = try Self.entry("Corrected invoice sent", in: invoice)

        #expect(InvoiceHistory.spokenOpenPDF(sent) == "Open PDF, Sent, \(sent.when)")
        #expect(InvoiceHistory.spokenOpenPDF(corrected) == "Open PDF, Corrected invoice sent, \(corrected.when)")
        #expect(InvoiceHistory.spokenOpenPDF(sent) != InvoiceHistory.spokenOpenPDF(corrected))
        #expect(InvoiceHistory.spokenOpenPDF(sent, again: true) == "Try again to open the PDF, Sent, \(sent.when)")
    }

    // MARK: a kept PDF is not read again for every reading of the invoice (ovation#949)

    /// One send whose kept PDF verifies, and where that PDF is.
    private static func oneKeptSend(_ bytes: String = "%PDF-1.7 as it went")
        throws -> (documents: Documents, entry: InvoiceHistory.Entry, file: URL) {
        let context = try Self.context()
        let invoice = Self.invoice(context)
        let documents = Documents()
        let reference = try documents.store.store(Data(bytes.utf8), extension: "pdf")
        Self.record(.correction, on: invoice, dayOffset: -1, document: reference, in: context)
        let file = try #require(documents.store.url(for: reference))
        try Self.date(file, Self.asVerified)
        return (documents, try Self.entry("Corrected invoice sent", in: invoice), file)
    }

    /// A whole second, so the date a case puts back is exactly the date that was there.
    private static let asVerified = Date(timeIntervalSince1970: 1_700_000_000)

    private static func date(_ file: URL, _ when: Date) throws {
        try FileManager.default.setAttributes([.modificationDate: when], ofItemAtPath: file.path)
    }

    /// Writes over a kept file where it stands, leaving its number on the disk as it was.
    private static func rewrite(_ file: URL, as bytes: String) throws {
        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: file.path)
        let handle = try FileHandle(forWritingTo: file)
        try handle.truncate(atOffset: 0)
        try handle.write(contentsOf: Data(bytes.utf8))
        try handle.close()
    }

    /// THE SCREEN IS READ AGAIN AFTER EVERY WRITE, so the reading that costs a whole
    /// file read and a hash is done once for a file that looks as it did.
    @Test("a kept PDF that looks untouched is read and hashed once however often the invoice is read")
    func anUntouchedPDFIsVerifiedOnce() throws {
        let (documents, entry, _) = try Self.oneKeptSend()
        let verdicts = InvoiceHistory.KeptPDFVerdicts()

        for _ in 0..<3 {
            #expect(verdicts.line(for: entry, in: documents.root) == .openPDF)
        }

        #expect(verdicts.verifications == 1)
    }

    /// EACH WAY A FILE CAN LOOK DIFFERENT IS ITS OWN CASE, and the date is moved both
    /// ways, because a copy put back from a backup is older than what it replaces.
    @Test("a kept PDF that looks different since it was verified is verified again, and its new line is the one remembered",
          arguments: ["a different size", "the same size, changed later", "the same size, changed earlier",
                      "the same size and date, another file"])
    func achangedPDFIsVerifiedAgain(_ change: String) throws {
        let (documents, entry, file) = try Self.oneKeptSend("%PDF-1.7 as it went")
        let verdicts = InvoiceHistory.KeptPDFVerdicts()
        try #require(verdicts.line(for: entry, in: documents.root) == .openPDF)

        switch change {
        case "a different size":
            try Self.rewrite(file, as: "%PDF-1.7 as it went, and then some")
            try Self.date(file, Self.asVerified)
        case "the same size, changed later":
            try Self.rewrite(file, as: "%PDF-1.7 as it WENT")
            try Self.date(file, Self.asVerified.addingTimeInterval(60))
        case "the same size, changed earlier":
            try Self.rewrite(file, as: "%PDF-1.7 as it WENT")
            try Self.date(file, Self.asVerified.addingTimeInterval(-86_400))
        default:
            try Data("%PDF-1.7 as it WENT".utf8).write(to: file, options: .atomic)
            try Self.date(file, Self.asVerified)
        }

        #expect(verdicts.line(for: entry, in: documents.root) == .refused(Self.changedSinceSent))
        #expect(verdicts.verifications == 2)
        #expect(verdicts.line(for: entry, in: documents.root) == .refused(Self.changedSinceSent))
        #expect(verdicts.verifications == 2, "the changed file's own line was not remembered")
    }

    /// WHAT THE LOOK CANNOT SEE, AND WHY THAT IS SAFE. Only the line at rest is
    /// remembered. A press always reads the file, so a PDF that is not the one the
    /// client got is never opened, and what the press found replaces what was
    /// remembered.
    @Test("a kept PDF rewritten to look the same is still refused at the press, and reads as changed from then on")
    func apressNeverTrustsWhatIsRemembered() async throws {
        let (documents, entry, file) = try Self.oneKeptSend("%PDF-1.7 as it went")
        let verdicts = InvoiceHistory.KeptPDFVerdicts()
        try #require(verdicts.line(for: entry, in: documents.root) == .openPDF)
        try Self.rewrite(file, as: "%PDF-1.7 as it WENT")
        try Self.date(file, Self.asVerified)
        #expect(verdicts.line(for: entry, in: documents.root) == .openPDF,
                "the look saw this rewrite, so this case no longer stages what it is about")
        #expect(verdicts.verifications == 1)
        let opener = Opener()

        let refusal = await verdicts.press(entry, in: documents.root, copyingInto: documents.opened,
                                           handingTo: opener.open)

        #expect(refusal == Self.changedSinceSent)
        #expect(opener.handed.isEmpty, "a file that is not the one the client got was opened")
        #expect(verdicts.line(for: entry, in: documents.root) == .refused(Self.changedSinceSent),
                "what the press found was outlived by the older answer")
    }

    @Test("a press that opens leaves what is remembered alone, and a missing file is never remembered as anything")
    func whatIsRememberedAndWhatIsNot() async throws {
        let (documents, entry, file) = try Self.oneKeptSend()
        let verdicts = InvoiceHistory.KeptPDFVerdicts()
        try #require(verdicts.line(for: entry, in: documents.root) == .openPDF)

        let refusal = await verdicts.press(entry, in: documents.root, copyingInto: documents.opened,
                                           handingTo: Opener().open)
        #expect(refusal == nil)
        #expect(verdicts.line(for: entry, in: documents.root) == .openPDF)
        #expect(verdicts.verifications == 1)

        try FileManager.default.removeItem(at: file)
        #expect(verdicts.line(for: entry, in: documents.root)
                    == .refused("The PDF kept for this message is missing from Ovation's documents folder."))
        #expect(verdicts.line(for: entry, in: nil)
                    == .refused("This copy of Ovation has no documents folder, so the PDF cannot be opened."))
    }

    @Test("two readings of one invoice that share what is remembered verify its kept PDF once, and each reading alone verifies it")
    func readingsShareWhatIsRemembered() throws {
        let context = try Self.context()
        let invoice = Self.invoice(context)
        let documents = Documents()
        let kept = try documents.store.store(Data("%PDF-1.7 corrected".utf8), extension: "pdf")
        Self.record(.correction, on: invoice, dayOffset: -1, document: kept, in: context)
        let verdicts = InvoiceHistory.KeptPDFVerdicts()

        let first = InvoiceScreenPresenter(invoice: invoice, footer: .fixed, launch: .beforeAnyFixture,
                                           today: Self.day(0), documentsRoot: documents.root, keptPDFs: verdicts)
        let second = InvoiceScreenPresenter(invoice: invoice, footer: .fixed, launch: .beforeAnyFixture,
                                            today: Self.day(0), documentsRoot: documents.root, keptPDFs: verdicts)

        #expect(first.pdfLines == second.pdfLines)
        #expect(second.keptPDFs === verdicts)
        #expect(verdicts.verifications == 1)

        let alone = InvoiceScreenPresenter(invoice: invoice, footer: .fixed, launch: .beforeAnyFixture,
                                           today: Self.day(0), documentsRoot: documents.root)
        #expect(alone.keptPDFs.verifications == 1)
    }

    @Test("a history read in a later year gives each day of the year before with its year, and a day of this year without one")
    func aLaterYearIsSaid() throws {
        let context = try Self.context()
        let invoice = Self.invoice(context)
        _ = Self.pay(invoice, Money(dollars: 375), by: .check, on: Self.day(60), in: context)

        let read = InvoiceHistory(invoice, readOn: Self.day(60)).entries

        #expect(read.map(\.when) == ["2 Nov 2026", "7 Nov 2026", "11 Jan"])
    }

    // MARK: the screen is read with its documents folder (ovation#949)

    @Test("the invoice screen is read with the line under each send, from the documents folder it is given")
    func thescreenCarriesTheLines() throws {
        let context = try Self.context()
        let invoice = Self.invoice(context)
        let documents = Documents()
        let kept = try documents.store.store(Data("%PDF-1.7 corrected".utf8), extension: "pdf")
        Self.record(.correction, on: invoice, dayOffset: -1, document: kept, in: context)
        let sent = try Self.entry("Sent", in: invoice)
        let corrected = try Self.entry("Corrected invoice sent", in: invoice)

        let screen = InvoiceScreenPresenter(invoice: invoice, footer: .fixed, launch: .beforeAnyFixture,
                                            today: Self.day(0), documentsRoot: documents.root)

        #expect(screen.pdfLines == [sent.id: .notKept, corrected.id: .openPDF])
        #expect(screen.documentsRoot == documents.root)

        let nowhere = InvoiceScreenPresenter(invoice: invoice, footer: .fixed, launch: .beforeAnyFixture,
                                             today: Self.day(0), documentsRoot: nil)
        #expect(nowhere.pdfLines[corrected.id]
                    == .refused("This copy of Ovation has no documents folder, so the PDF cannot be opened."))
    }
}

extension BusinessDate {
    static let inTheFixturesYear = BusinessDate.stamping(Date(timeIntervalSince1970: 1_794_531_600))
}

private extension Array {
    /// The one element, or nil where there is not exactly one.
    var only: Element? { count == 1 ? first : nil }
}
