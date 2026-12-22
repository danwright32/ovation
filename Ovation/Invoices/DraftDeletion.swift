// ovation#96, ovation#692, PRD 1b and 14o. Deleting a draft, or canceling a
// numbered draft never sent (ovation#946), as values: what the panel knows about
// the draft, what it holds while it is open, and every word it says.
//
// THE RULES LIVE HERE AND NOT IN THE VIEW, for the reason `PaymentForm` gives: a
// view tree test cannot type into a field and then read what a view's own state
// made of it. So `DeleteDraftPanel` draws these values and hands edits to them,
// and the sentence saying where the money goes is derived in one place a plain
// test reaches.
//
// THE FIGURES ARE THE ONES THE WRITER USES. The deposit is `Invoice.amountPaid`,
// which is what `InvoiceCloser.delete` releases and refunds against, and so does
// `InvoiceCloser.cancel` on a numbered draft never sent (`Closing.cancel`), and what the
// client will then hold is `Client.moneyHeld` plus whatever of the deposit is not
// refunded, which is what releasing the allocations leaves. A second derivation
// in the view would be a second answer about money.
//
// THE REFUND'S FIELDS ARE THE PAYMENT SHEET'S OWN FORM, so an amount or a date the
// sheet would refuse is refused here in the same words, and the panel cannot come
// to read a figure the sheet does not.
import Foundation

/// What the panel knows about the draft it is asked to delete or cancel, read once.
struct DraftDeletion: Equatable {
    /// The client's name as the invoice's head says it.
    let client: String
    /// What the panel calls the client inside a sentence about the money.
    let clientShort: String
    /// The shoot and its date, as the invoice's head says them.
    let shoot: String
    /// The money standing against the draft, or nil where there is none, in which
    /// case the panel asks nothing about money.
    let deposit: Deposit?
    /// What the client holds before the draft leaves the list, apart from this deposit.
    let heldBefore: Money
    let today: BusinessDate
    /// Whether the panel deletes the draft or cancels it.
    let closing: Closing

    /// How the draft leaves the list. A numbered draft never sent is cancelled,
    /// so its number stays explained, and is asked about its deposit the same way
    /// (Dan, ovation#946).
    enum Closing: Equatable {
        case delete
        case cancel(number: Int64?)
    }

    struct Deposit: Equatable {
        /// Everything standing against the draft, which is the most a refund can be.
        let amount: Money
        /// How many payments it arrived in.
        let arrivals: Int
        /// How and when the latest of them arrived.
        let method: PaymentMethod
        let on: BusinessDate
    }

    init(client: String, clientShort: String, shoot: String, deposit: Deposit?,
         heldBefore: Money, today: BusinessDate, closing: Closing = .delete) {
        self.client = client
        self.clientShort = clientShort
        self.shoot = shoot
        self.deposit = deposit
        self.heldBefore = heldBefore
        self.today = today
        self.closing = closing
    }

    /// Read from the draft, with its client and shoot named as its screen names them.
    ///
    /// THE CLIENT IS CALLED BY ITS ONE NAME. Ovation records a single name for a
    /// client, so the sentences about the money use it whole.
    init(_ invoice: Invoice, client: String, shoot: String, today: BusinessDate,
         closing: Closing = .delete) {
        let payer = invoice.client
        self.init(client: client, clientShort: client, shoot: shoot,
                  deposit: Self.deposit(on: invoice),
                  heldBefore: payer?.moneyHeld ?? .zero, today: today, closing: closing)
    }

    /// The money standing against the draft, named by its latest arrival.
    ///
    /// THE LATEST, BY THE DAY IT WAS RECEIVED, with the allocation's id breaking a
    /// tie, because a collection read from a store has no order of its own and the
    /// panel must name the same arrival on every reading. An allocation that has
    /// lost its payment is dated by itself and names no method.
    private static func deposit(on invoice: Invoice) -> Deposit? {
        let paid = invoice.amountPaid
        let standing = invoice.allocations.filter { $0.releasedOn == nil }
        func arrived(_ allocation: PaymentAllocation) -> BusinessDate {
            allocation.payment?.receivedOn ?? allocation.allocatedOn
        }
        let latest = standing.max { left, right in
            if arrived(left) != arrived(right) { return arrived(left) < arrived(right) }
            return left.id.uuidString < right.id.uuidString
        }
        guard paid > .zero, let latest else { return nil }
        let payments = Set(standing.compactMap { $0.payment?.id })
        return Deposit(amount: paid, arrivals: max(payments.count, 1),
                       method: latest.payment?.method ?? .notRecorded, on: arrived(latest))
    }

    /// What the screen is told once a delete has been tried: nothing when it
    /// landed, a refusal's own sentence, or any other failure named, so a fault
    /// never reads as a delete that happened.
    static func sentence(after attempt: @Sendable () async throws -> Void) async -> String? {
        do {
            try await attempt()
            return nil
        } catch let refusal as DraftDeletionRefusal {
            return refusal.sentence
        } catch {
            return "That draft could not be deleted: \(error)"
        }
    }
}

/// What the panel holds while it is open, and everything derived from it.
struct DraftDeletionForm: Equatable {

    /// The two answers, in the order the panel offers them: keeping it needs no
    /// other fields, so it leads.
    enum Answer: Equatable, CaseIterable { case kept, refunded }

    /// A sentence with one stretch drawn strong.
    struct Phrase: Equatable {
        let before: String
        let strong: String
        let after: String
        var whole: String { before + strong + after }
    }

    /// What the panel's button, Delete or Cancel, hands the writer.
    struct Handover: Equatable {
        /// What happened to the money, or nil where none stood against the draft.
        let money: CancelledInvoiceMoney?
    }

    let facts: DraftDeletion
    /// Nil until Dan answers. There is no default answer about money.
    var answer: Answer?
    /// The refund's amount, date and method, as the payment sheet holds a payment's.
    var refund: PaymentForm

    /// The panel as it opens: unanswered, with the refund starting at the whole
    /// deposit, today and the deposit's method.
    init(_ facts: DraftDeletion) {
        self.facts = facts
        let method = facts.deposit.map(\.method) ?? .zelle
        refund = PaymentForm(starting: InvoiceScreenPresenter.PaymentStart(
            amount: facts.deposit.map { PDFText.amount($0.amount) } ?? "",
            received: facts.today,
            // A method nobody recorded is not one a refund can be said to go back
            // by, so the sheet's own starting method stands in for it.
            method: PaymentMethod.recordable.contains(method) ? method : .zelle))
    }

    // MARK: what it says

    /// The panel's title: the menu entry's words for a delete, the cancel panel's
    /// question for a cancel. The delete's is written out because the menu's own
    /// constant is the main actor's and this form is read off it.
    var title: String {
        switch facts.closing {
        case .delete: return "Delete this draft"
        case .cancel(let number): return CancelInvoice.question(number: number)
        }
    }

    /// What deleting or cancelling does, naming this client and this shoot.
    var says: Phrase {
        let what: String
        switch facts.closing {
        case .delete: what = ". This draft is deleted and does not come back."
        case .cancel: what = ". This invoice is canceled and keeps its number."
        }
        return Phrase(before: "\(facts.client) will not be billed for ", strong: facts.shoot,
                      after: what + (facts.deposit == nil ? " Nothing else about the shoot changes." : ""))
    }

    /// What the panel says while the write is running.
    var working: String {
        switch facts.closing {
        case .delete: return "Deleting"
        case .cancel: return "Canceling"
        }
    }

    /// The question about the money, naming it by amount, method and date, or nil
    /// where no money stands against the draft.
    var asks: Phrase? {
        guard let deposit = facts.deposit else { return nil }
        let arrived = "by \(deposit.method.inASentence) on \(Self.written(deposit.on)). What happened to it?"
        if deposit.arrivals > 1 {
            return Phrase(before: "\(facts.clientShort) paid ",
                          strong: "\(Self.dollars(deposit.amount)) in \(deposit.arrivals) deposits",
                          after: ", the latest \(arrived)")
        }
        return Phrase(before: "\(facts.clientShort) paid a ",
                      strong: "\(Self.dollars(deposit.amount)) deposit", after: " \(arrived)")
    }

    func word(for answer: Answer) -> String {
        switch answer {
        case .kept: return "\(facts.clientShort) keeps it"
        case .refunded: return "It was refunded"
        }
    }

    /// Why the panel's button, Delete or Cancel, is inert, or nil where it may be pressed.
    var whyNot: String? {
        guard let deposit = facts.deposit else { return nil }
        switch answer {
        case nil: return "Say what happened to the deposit."
        case .kept: return nil
        case .refunded:
            if let why = refund.whyNot { return why }
            guard let amount = Money.read(refund.amount), amount <= deposit.amount else {
                return "More than the \(Self.dollars(deposit.amount)) that arrived."
            }
            return nil
        }
    }

    /// What the panel's button hands the writer, or nil while it is inert.
    var handsOver: Handover? {
        guard whyNot == nil else { return nil }
        guard facts.deposit != nil else { return Handover(money: nil) }
        switch answer {
        case nil: return nil
        case .kept: return Handover(money: .heldForTheClient)
        case .refunded:
            guard let amount = Money.read(refund.amount),
                  let day = PaymentTerms.read(refund.received) else { return nil }
            return Handover(money: .refunded(amount: amount, on: day, method: refund.method))
        }
    }

    /// Where every dollar of the deposit goes and what the client will then hold,
    /// or nil until the answer is one the panel's button can act on.
    var outcome: String? {
        guard let deposit = facts.deposit, let money = handsOver?.money else { return nil }
        let name = facts.clientShort
        switch money {
        case .heldForTheClient:
            return "The \(Self.dollars(deposit.amount)) stays on \(name), who will be holding "
                + "\(Self.dollars(facts.heldBefore + deposit.amount)) for their next invoice."
        case .refunded(let amount, let day, let method):
            let back = "\(Self.dollars(amount)) goes back by "
                + "\((method ?? .notRecorded).inASentence) on \(Self.written(day))."
            let rest = deposit.amount - amount
            if rest > .zero {
                return back + " The other \(Self.dollars(rest)) stays on \(name), who will be "
                    + "holding \(Self.dollars(facts.heldBefore + rest)) for their next invoice."
            }
            if facts.heldBefore > .zero {
                return back + " None of it stays on \(name), who will still be holding "
                    + "\(Self.dollars(facts.heldBefore)) for their next invoice."
            }
            return back + " Nothing stays on \(name)."
        }
    }

    /// The panel button's word, Delete or Cancel, which names what pressing it does.
    var deleteWord: String {
        let verb: String
        switch facts.closing {
        case .delete: verb = "Delete"
        case .cancel: verb = "Cancel"
        }
        guard facts.deposit != nil else { return "\(verb) it" }
        switch answer {
        case nil: return "\(verb) it"
        case .kept: return "\(verb) and keep it on \(facts.clientShort)"
        case .refunded: return "\(verb) and record the refund"
        }
    }

    private static func dollars(_ amount: Money) -> String { "$" + PDFText.amount(amount) }

    private static func written(_ day: BusinessDate) -> String {
        BusinessCalendar.shortDate(day) ?? day.dayKey
    }
}
