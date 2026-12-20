// ovation#60 step 3b, PRD 5.14 to 5.15. Money that arrived, and where it went.
//
// A PAYMENT IS ITS OWN RECORD, NOT A CHILD OF AN INVOICE. Dan settled this on
// 2026-09-06, replacing the earlier shape. One check settling two invoices is ONE
// record for the amount actually written, split between them, so what is stored
// is what the bank shows rather than a pair of halves nobody wrote.
//
// PAID IN FULL IS CALCULATED AND NEVER TYPED, from what is ALLOCATED to an
// invoice. A stored paid flag is a second copy of a number the allocations
// already answer, and the copy is the one that would be believed (L107).
//
// MONEY RECEIVED AND NOT YET ALLOCATED IS A REAL STATE, NOT AN ERROR (PRD 5.14a).
// It is where an overpayment goes and where a deposit taken before the shoot
// goes. It belongs to the CLIENT and is surfaced under Clients, never on the
// invoice list; how it appears there is ovation#98 and is deliberately not
// decided here.
//
// IT IS NOT REFERRAL CREDIT AND MUST NEVER BE ADDED TO IT (PRD 5.14c). Both read
// as a balance on a client screen, which is exactly why they are easy to merge:
// unallocated money actually arrived and is owed back if it is never used, and
// credit was earned against a ledger and is spent inside an invoice's
// subtotal. Merging them would let credit nobody paid settle an invoice.
import Foundation
import SwiftData

extension OvationSchemaV16 {
    @Model
    final class Payment {
        var id: UUID = UUID()

        var client: Client?

        /// The amount actually written, stamped with the business day it arrived.
        var amount: Money = Money.zero
        var receivedOn: BusinessDate = BusinessDate(storedInstant: .distantPast, storedDayKey: "")

        var method: PaymentMethod = PaymentMethod.zelle

        /// PRD 5.15. CLEARED BELONGS TO THE PAYMENT AND NEVER TO AN ALLOCATION, so
        /// one check clears once however many invoices it settled, and an invoice can
        /// never be cleared on its own.
        ///
        /// SETTABLE ONLY THROUGH `markCleared` (ovation#48). The rule that only a
        /// check has a cleared step lived in that method, which every call site
        /// had to choose to use; a rule each caller must opt into is not enforced
        /// by anything and the first site that assigns the field directly gives a
        /// Zelle payment a cleared date nothing can explain (L621, L27). A
        /// `private(set)` makes the omission impossible rather than discouraged.
        private(set) var clearedOn: BusinessDate?

        /// A check number, a Zelle reference, whatever identifies it on a statement.
        var reference: String?

        /// The row this payment was imported from, the batch that wrote it, and what
        /// it said when it was written (ovation#68, ovation#69, ovation#70, schema
        /// version 9), for the reasons `Invoice` gives for its own three. Set only by
        /// `imported(...)` and `recordImportedState()`. Nil on every payment Dan
        /// recorded.
        private(set) var importKey: String?
        private(set) var importBatchID: UUID?
        private(set) var importedFingerprint: String?

        /// Deleting a payment takes its allocations with it: they are statements
        /// about money this record represents and mean nothing without it. Releasing
        /// one is a different thing entirely and does not delete anything, see
        /// `PaymentAllocation.releasedOn`.
        @Relationship(deleteRule: .cascade, inverse: \PaymentAllocation.payment)
        var allocations: [PaymentAllocation] = []

        init(client: Client?, amount: Money, method: PaymentMethod, receivedOn: BusinessDate) {
            self.client = client
            self.amount = amount
            self.method = method
            self.receivedOn = receivedOn
        }

        /// A payment an import is writing (ovation#68, ovation#69).
        ///
        /// HOW IT ARRIVED IS NOT RECORDED. QuickBooks exports the account the money
        /// was deposited to and never the method, and naming one would assert a fact
        /// nobody recorded, the way PRD 2b refuses to call an imported invoice
        /// photography (L192). A payment whose method is not recorded has no cleared
        /// step, so it never waits on Dan to confirm it.
        static func imported(key: QuickBooksImportKey, batch: UUID, client: Client, amount: Money,
                             receivedOn: BusinessDate) -> Payment {
            let payment = Payment(client: client, amount: amount, method: .notRecorded, receivedOn: receivedOn)
            payment.importKey = key.value
            payment.importBatchID = batch
            return payment
        }

        /// Records what this imported payment says now (ovation#70). Does nothing to
        /// a payment no import wrote.
        func recordImportedState() {
            guard importBatchID != nil else { return }
            importedFingerprint = ImportedState.fingerprint(of: self)
        }

        /// What went back out of THIS payment (ovation#174, PRD 5.13).
        ///
        /// The inverse exists so held money can be netted against refunds. Without
        /// it a refund recorded no payment, so nothing could reduce what this
        /// payment still holds and no later reconciliation could tell which money
        /// had left (L66).
        @Relationship(deleteRule: .nullify, inverse: \Refund.payment)
        var refunds: [Refund] = []

        /// The allocations that still stand. A released one is kept for the record
        /// and counts towards nothing.
        var activeAllocations: [PaymentAllocation] { allocations.filter { $0.releasedOn == nil } }

        /// THE ONE PREDICATE. Every reader of how much of this payment is spoken for
        /// goes through here, so a count and the rows it promises cannot disagree
        /// (L16).
        var allocated: Money { Money.sum(of: activeAllocations.map(\.amount)) }

        /// What has gone back out of it.
        var refunded: Money { Money.sum(of: refunds.map(\.amount)) }

        /// What is still being held on the client's behalf.
        ///
        /// REFUNDS COUNT AGAINST IT, and this is ovation#174. Deleting a draft that
        /// holds a deposit releases its allocations, which is right: the allocation is a statement
        /// about money that arrived and it stops standing. But where the money was
        /// REFUNDED it did not go back to being held, it left, and until this read
        /// through the refunds both this figure and `Client.moneyHeld` rose by the
        /// full refunded amount and stayed there. PRD section 6 makes that the
        /// ORDINARY ending for a deposit, so it was every refund, permanently.
        ///
        /// A RELEASE AND A REFUND ARE NOT THE SAME EVENT and neither can be inferred
        /// from the other: `.heldForTheClient` releases exactly as much and the money
        /// really is still there. That is why the refund is recorded rather than
        /// derived from the released allocation.
        var unallocated: Money { amount - allocated - refunded }

        /// The invoice this payment's held money came off, which the Clients screen
        /// names as `Overpaid on invoice N` (PRD 14l), or nil where the money only
        /// ever sat as held money, which reads as a deposit.
        ///
        /// Only money recorded with the payment can name an invoice: held money put
        /// on an invoice and given back arrived as a deposit and stays one. Of those
        /// shares, the one released last names it, because a release is what frees
        /// money from an invoice whose total dropped below what was paid, and the
        /// smaller share that stays is written beside it. With none released, the
        /// money was more than the invoice owed when it was recorded onto it.
        ///
        /// `allocations` has no order, so shares released in the same moment are
        /// told apart by the lower invoice number and then by the allocation's id,
        /// and the answer never depends on the order the list was read in.
        var overpaidInvoice: Invoice? { Self.overpaidInvoice(among: allocations) }

        /// `overpaidInvoice` over a given list of this payment's allocations.
        static func overpaidInvoice(among allocations: [PaymentAllocation]) -> Invoice? {
            let recorded = allocations.filter { !$0.isHeldMoney && $0.invoice != nil }
            let released = recorded.filter { $0.releasedOn != nil }
            let candidates = released.isEmpty ? recorded : released
            return candidates.min(by: namesTheInvoiceBefore)?.invoice
        }

        private static func namesTheInvoiceBefore(_ a: PaymentAllocation, _ b: PaymentAllocation) -> Bool {
            let releasedA = a.releasedOn?.instant ?? .distantPast
            let releasedB = b.releasedOn?.instant ?? .distantPast
            if releasedA != releasedB { return releasedA > releasedB }
            let numberA = a.invoice?.number ?? .max
            let numberB = b.invoice?.number ?? .max
            if numberA != numberB { return numberA < numberB }
            return a.id.uuidString < b.id.uuidString
        }

        var canBeCleared: Bool { method.gainsAClearedStep }

        /// A check that has not cleared yet, which is the one payment Dan is ever
        /// asked to confirm (PRD 15, 51n). Every other method is cleared the moment
        /// it is recorded, so it never waits.
        ///
        /// ONE PREDICATE, read by the list's band and by the invoice screen, so
        /// the To confirm count and the line under the Total cannot disagree about
        /// one payment (L16).
        var isWaitingToClear: Bool { canBeCleared && clearedOn == nil }

        /// Records that a check cleared. Answers whether it did anything, because a
        /// control that silently does nothing is worse than one that refuses (L109).
        @discardableResult
        func markCleared(on day: BusinessDate) -> Bool {
            guard canBeCleared else { return false }
            clearedOn = day
            return true
        }
    }
}

/// One decision that a share of one payment settles one invoice.
///
/// IT IS RELEASED, NEVER DELETED (PRD 5.14d). Deleting a draft that holds a
/// deposit returns the money to unallocated on the client, and the money still
/// exists and still arrived; a sent invoice carrying money is refused, never
/// cancelled. Deleting the row would destroy the record of
/// what was decided and when, which is the question an audit exists to answer
/// (L529).
extension OvationSchemaV16 {
    @Model
    final class PaymentAllocation {
        var id: UUID = UUID()

        var payment: Payment?
        var invoice: Invoice?

        var amount: Money = Money.zero
        var allocatedOn: BusinessDate = BusinessDate(storedInstant: .distantPast, storedDayKey: "")

        /// When it stopped standing. Nil while it stands.
        var releasedOn: BusinessDate?

        /// Where the money on it came from (ovation#185, schema version 5).
        ///
        /// NIL ON EVERY ROW WRITTEN BEFORE VERSION 5, and nil there means the
        /// money was recorded with its payment. That is measured rather than
        /// assumed: until version 5 nothing in the app applied held money, and
        /// `PaymentAllocator.record` wrote every allocation there was. Every row
        /// written since says which it is, because the initialiser has no default
        /// (L168).
        var source: AllocationSource?

        /// The import run that wrote this allocation, or nil where Dan or Ovation
        /// itself did (ovation#69, schema version 9). It is what tells a payment an
        /// import brought with its invoice from one recorded against it since, which
        /// a revert must refuse over (ovation#70).
        private(set) var importBatchID: UUID?

        /// The allocation an import writes with its payment, which is money
        /// QuickBooks recorded against that invoice, so it is recorded with the
        /// payment rather than held money applied.
        static func imported(payment: Payment, invoice: Invoice, amount: Money,
                             allocatedOn: BusinessDate, batch: UUID) -> PaymentAllocation {
            let allocation = PaymentAllocation(payment: payment, invoice: invoice, amount: amount,
                                               allocatedOn: allocatedOn, source: .recordedWithThePayment)
            allocation.importBatchID = batch
            return allocation
        }

        /// Whether this is a client's held money applied to the invoice, which
        /// is the one allocation the invoice offers to take back off (PRD 14i).
        var isHeldMoney: Bool { source == .heldMoney }

        /// `source` HAS NO DEFAULT, so each writer has to say where the money came
        /// from, and one that forgot cannot silently draw held money as a payment
        /// or a payment as something `Remove` may take off (L168).
        init(payment: Payment?, invoice: Invoice?, amount: Money, allocatedOn: BusinessDate,
             source: AllocationSource) {
            self.payment = payment
            self.invoice = invoice
            self.amount = amount
            self.allocatedOn = allocatedOn
            self.source = source
        }
    }
}

/// Where the money on one allocation came from (ovation#185).
///
/// TWO ANSWERS AND NOT A FLAG, because each is a positive fact about the row
/// rather than the absence of the other (L163, L544).
enum AllocationSource: String, Codable, Hashable, Sendable, CaseIterable {
    /// Recorded against this invoice when the payment itself was recorded.
    case recordedWithThePayment
    /// Money the client was holding, put on this invoice afterwards, by Ovation
    /// itself (PRD 14h) or by `Use it here` (PRD 14j).
    case heldMoney
}

/// Money that went back out. PRD 5.13.
///
/// It carries its OWN date, because under the accrual basis the invoice was
/// income in the year it was issued and a refund can move in a different calendar
/// year. How that is reported is one of the questions for the accountant recorded
/// in PRD 9.3, so nothing here asserts a year for it.
extension OvationSchemaV16 {
    @Model
    final class Refund {
        var id: UUID = UUID()

        var invoice: Invoice?
        /// Which payment went back, where it was one payment.
        var payment: Payment?

        var amount: Money = Money.zero
        var refundedOn: BusinessDate = BusinessDate(storedInstant: .distantPast, storedDayKey: "")
        var method: PaymentMethod?
        var note: String?

        init(
            invoice: Invoice?, payment: Payment?, amount: Money,
            refundedOn: BusinessDate, method: PaymentMethod?
        ) {
            self.invoice = invoice
            self.payment = payment
            self.amount = amount
            self.refundedOn = refundedOn
            self.method = method
        }
    }
}

// THE NAME THE REST OF THE APP USES (ovation#134). The type belongs to a
// schema VERSION, because a version has to be able to describe a shape that
// is no longer current. Everything outside the store speaks about the shape
// in force, so it says the bare name and this is what points that name at the
// version in force. When a newer version exists, this line moves to it and
// every call site is already correct.
typealias Payment = OvationSchemaV16.Payment
typealias PaymentAllocation = OvationSchemaV16.PaymentAllocation
typealias Refund = OvationSchemaV16.Refund
