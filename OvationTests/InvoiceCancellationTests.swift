import Foundation
import SwiftData
import Testing

/// ovation#47, PRD 5.13. Cancelling an invoice, and the two things that make it
/// more than a status change.
///
/// THE PRIOR YEAR REFUSAL. Under accrual an invoice issued in a prior tax year is
/// income already reported, so cancelling it removes income from a return that
/// has been filed. Ovation refuses, names the year, and leaves the invoice
/// standing until Dan has raised it with his accountant. The refusal carries its
/// own sentence, because a control that is dead with no reason is one somebody
/// presses repeatedly and then works around (L109, L148).
///
/// A SENT INVOICE CARRYING MONEY IS REFUSED. Refunds happen only with deposits,
/// which belong to drafts, so a sent invoice with money on it is corrected by
/// editing and resending, and nothing is written. The refund writer is reached by
/// deleting a draft that holds a deposit and by canceling a numbered draft never
/// sent that holds one; most of its cases here go through `delete`, and
/// `DepositTests` holds the rest of them.
///
/// AND IT IS A VERSION RATHER THAN AN ERASURE. The number is not reused. A gap in
/// a sequence is explainable; a number that means two things is not.
@MainActor
struct InvoiceCancellationTests {

    // MARK: it cancels

    @Test("an issued invoice with no money against it is cancelled")
    func aplainCancellation() async throws {
        let world = try World()
        let invoice = world.invoice(dayKey: "2026-06-01", sent: true, number: 12)
        try world.save()

        try await world.closer().cancel(invoice.persistentModelID,
                                        reason: "the show was called off",
                                        on: .stamping(World.now), now: World.now)

        let read = try world.reread(invoice)
        guard case .cancelled(let on, let reason) = read.closure else {
            Issue.record("it was not cancelled: \(String(describing: read.closure))")
            return
        }
        #expect(reason == "the show was called off")
        #expect(on.dayKey == BusinessCalendar.dayKey(for: World.now))
    }

    @Test("the number is NOT reused, because a gap is explainable and a repeat is not")
    func thenumberSurvivesCancellation() async throws {
        let world = try World()
        let invoice = world.invoice(dayKey: "2026-06-01", sent: true, number: 12)
        try world.save()

        try await world.closer().cancel(invoice.persistentModelID, reason: "called off",
                                        on: .stamping(World.now), now: World.now)

        #expect(try world.reread(invoice).number == 12)
    }

    @Test("a cancelled invoice is still there, with its shoots and its line items")
    func cancellationIsNotAnErasure() async throws {
        // An edit that deletes and recreates discards everything accumulated
        // alongside the invoice (L580). Cancelling is the same shape and must not.
        let world = try World()
        let invoice = world.invoice(dayKey: "2026-06-01", sent: true, number: 12)
        try world.save()

        try await world.closer().cancel(invoice.persistentModelID, reason: "called off",
                                        on: .stamping(World.now), now: World.now)

        let read = try world.reread(invoice)
        #expect(read.lineItems.count == 1)
        #expect(try #require(read.total.price) > .zero, "and it still says what it was for")
    }

    // MARK: the prior year refusal

    @Test("an invoice from a prior tax year is REFUSED, and the refusal names the year")
    func apriorYearInvoiceIsRefused() async throws {
        let world = try World()
        let invoice = world.invoice(dayKey: "2025-06-01", sent: true, number: 3)
        try world.save()

        do {
            try await world.closer().cancel(invoice.persistentModelID, reason: "called off",
                                            on: .stamping(World.now), now: World.now)
            Issue.record("a prior year invoice was cancelled")
        } catch let refusal as CancellationRefusal {
            #expect(refusal == .fromAPriorTaxYear(year: 2025))
            #expect(refusal.sentence.contains("2025"))
            #expect(refusal.sentence.lowercased().contains("accountant"),
                    "and it says what to do instead rather than only refusing")
        }

        #expect(try world.reread(invoice).closure == nil, "and it is left standing")
    }

    @Test("an invoice from THIS tax year is not refused, so the rule is not simply always on")
    func thisyearIsAllowed() async throws {
        // The positive control. A refusal that fired on everything would satisfy
        // the test above and make cancelling impossible (L159).
        let world = try World()
        let invoice = world.invoice(dayKey: "2026-01-01", sent: true, number: 4)
        try world.save()

        try await world.closer().cancel(invoice.persistentModelID, reason: "called off",
                                        on: .stamping(World.now), now: World.now)

        #expect(try world.reread(invoice).closure != nil)
    }

    @Test("the year is the one the invoice is STAMPED with, not the one it is cancelled in")
    func theyearComesFromTheStamp() async throws {
        // The stamped day key decides the tax year everywhere else (ovation#55),
        // and an invoice dated 31 December in Dan's shooting zone is already the
        // next year in UTC. A rule reading the instant would refuse a December
        // invoice cancelled the same week.
        let world = try World()
        let lateOnNewYearsEve = ISO8601DateFormatter().date(from: "2027-01-01T04:30:00Z")!
        #expect(BusinessCalendar.dayKey(for: lateOnNewYearsEve) == "2026-12-31")
        let invoice = world.invoice(stamping: lateOnNewYearsEve, sent: true, number: 5)
        try world.save()

        try await world.closer().cancel(invoice.persistentModelID, reason: "called off",
                                        on: .stamping(World.now), now: World.now)

        #expect(try world.reread(invoice).closure != nil,
                "2026 is the current year here, so this is not a prior year invoice")
    }

    // MARK: the money

    @Test("a sent invoice carrying money is REFUSED with the amount, and nothing is written")
    func apaidInvoiceIsRefused() async throws {
        // Refunds happen only with deposits, which are a draft's, so a sent
        // invoice with money on it is corrected by editing and resending.
        let world = try World()
        let invoice = world.invoice(dayKey: "2026-06-01", sent: true, number: 6)
        let payment = world.pay(invoice, Money(dollars: 100))
        try world.save()

        await #expect(throws: CancellationRefusal.paidAgainst(amount: Money(dollars: 100))) {
            try await world.closer().cancel(invoice.persistentModelID, reason: "called off",
                                            on: .stamping(World.now), now: World.now)
        }

        let read = try world.reread(invoice)
        #expect(read.closure == nil)
        #expect(read.amountPaid == Money(dollars: 100))
        #expect(read.allocations.allSatisfy { $0.releasedOn == nil })
        #expect(read.refunds.isEmpty)
        #expect(try world.reread(payment).unallocated == .zero)
    }

    // MARK: the refund writer, reached through deleting or canceling a draft that holds a deposit

    @Test("deleting releases the allocations rather than destroying them")
    func deletingReleasesRatherThanDestroys() async throws {
        // PRD 5.14d. An allocation is a statement about money that actually
        // arrived, so it outlives the invoice it was pointed at.
        let world = try World()
        let draft = world.invoice(dayKey: "2026-06-01", sent: false, number: nil)
        let payment = world.pay(draft, Money(dollars: 100))
        try world.save()

        try await world.closer().delete(
            draft.persistentModelID, reason: "called off",
            money: .refunded(amount: Money(dollars: 100), on: .stamping(World.now), method: .zelle),
            on: .stamping(World.now))

        let read = try world.reread(draft)
        #expect(read.allocations.count == 1, "the record of the decision is kept")
        #expect(read.allocations.first?.releasedOn != nil)
        #expect(read.amountPaid == .zero, "and it no longer counts against the draft")
        #expect(try world.reread(payment).unallocated == .zero,
                "the allocation is released AND the money left, so nothing is held")
        #expect(try world.reread(try #require(draft.client)).moneyHeld == .zero)
    }

    @Test("a refund spanning two payments takes from each, and names each")
    func arefundSpanningTwoPayments() async throws {
        // A draft holding two payments is ordinary, and a refund that recorded one
        // row for the total would name a payment it did not all come out of.
        let world = try World()
        let draft = world.invoice(dayKey: "2026-06-01", sent: false, number: nil)
        let first = world.pay(draft, Money(dollars: 60))
        let second = world.pay(draft, Money(dollars: 40))
        try world.save()

        try await world.closer().delete(
            draft.persistentModelID, reason: "called off",
            money: .refunded(amount: Money(dollars: 80), on: .stamping(World.now), method: .zelle),
            on: .stamping(World.now))

        let read = try world.reread(draft)
        #expect(read.refunds.count == 2, "one row per payment it actually left")
        #expect(Money.sum(of: read.refunds.map(\.amount)) == Money(dollars: 80))
        #expect(read.refunds.allSatisfy { $0.payment != nil },
                "and every row names the payment it came out of")
        // ASSERTED ON THE PAIR, not on which one was taken from first: the two
        // allocations share a day, so the order is the id tiebreak.
        let leftHeld = try Money.sum(of: [world.reread(first), world.reread(second)]
            .map(\.unallocated))
        #expect(leftHeld == Money(dollars: 20), "$80 of the $100 went back")
    }

    // MARK: what cannot be cancelled

    @Test("an UNNUMBERED draft is not cancelled, it is deleted, and the refusal says so")
    func anunnumberedDraftIsNotCancellable() async throws {
        // Two words for two states. A draft with no number was never issued, so
        // there is no income to remove, nothing a client has seen and no number to
        // account for; ovation#150 owns deleting one. Folding them would make a
        // cancelled invoice and an abandoned draft the same row.
        let world = try World()
        let draft = world.invoice(dayKey: "2026-06-01", sent: false, number: nil)
        try world.save()

        do {
            try await world.closer().cancel(draft.persistentModelID, reason: "changed my mind",
                                            on: .stamping(World.now), now: World.now)
            Issue.record("a draft was cancelled")
        } catch let refusal as CancellationRefusal {
            #expect(refusal == .neverIssued)
            #expect(refusal.sentence.lowercased().contains("delete"))
        }
    }

    /// Dan, ovation#45: a numbered draft that never went is canceled, keeping its
    /// number, so the gap in the sequence is explained.
    @Test("a numbered draft that was never sent is canceled, and keeps its number")
    func anumberedUnsentDraftIsCanceled() async throws {
        let world = try World()
        let draft = world.invoice(dayKey: "2026-06-01", sent: false, number: 14)
        try world.save()

        try await world.closer().cancel(draft.persistentModelID, reason: "the duplicate",
                                        on: .stamping(World.now), now: World.now)

        let read = try world.reread(draft)
        guard case .cancelled(_, let reason) = read.closure else {
            Issue.record("it was not canceled: \(String(describing: read.closure))")
            return
        }
        #expect(reason == "the duplicate")
        #expect(read.number == 14)
        #expect(read.sentStatus == .notSent)
    }

    /// No income was ever reported for a draft that never went, so the refusal that
    /// protects a filed return has nothing to protect and would say something false.
    @Test("a numbered draft from a prior year that was never sent is canceled, not refused")
    func apriorYearUnsentDraftIsCanceled() async throws {
        let world = try World()
        let draft = world.invoice(dayKey: "2025-11-01", sent: false, number: 15)
        try world.save()

        try await world.closer().cancel(draft.persistentModelID, reason: "the duplicate",
                                        on: .stamping(World.now), now: World.now)

        guard case .cancelled = try world.reread(draft).closure else {
            Issue.record("a never sent draft was refused as income already reported")
            return
        }
    }

    @Test("a send Ovation has not settled is refused, as delete refuses it",
          arguments: [SentStatus.attempting(SendAttempt(destination: ["booker@example.com"], copied: [], wasRedirected: false,
                                                         renderSHA256: "abc", startedAt: Date(timeIntervalSince1970: 1_780_000_000),
                                                         document: nil)),
                      .couldNotDetermine(checkedAt: Date(timeIntervalSince1970: 1_780_000_000))])
    func anunsettledSendIsRefused(status: SentStatus) async throws {
        let world = try World()
        let invoice = world.invoice(dayKey: "2026-06-01", sent: false, number: 16)
        invoice.recordSendState(status)
        try world.save()

        do {
            try await world.closer().cancel(invoice.persistentModelID, reason: "the duplicate",
                                            on: .stamping(World.now), now: World.now)
            Issue.record("an unsettled send was canceled")
        } catch let refusal as CancellationRefusal {
            #expect(refusal == .sendIsUnsettled)
            #expect(refusal.sentence.contains("Mark unsent"))
        }
        #expect(try world.reread(invoice).closure == nil)
    }

    /// The two refusals once sent Dan in a circle: delete said cancel it, cancel said
    /// delete it. A numbered unsent draft must end closed by following them.
    @Test("a numbered unsent draft refused by delete is canceled when the refusal is followed")
    func theRefusalsLeadSomewhere() async throws {
        let world = try World()
        let draft = world.invoice(dayKey: "2026-06-01", sent: false, number: 17)
        try world.save()

        do {
            try await world.closer().delete(draft.persistentModelID, reason: "the duplicate",
                                            money: nil, on: .stamping(World.now))
            Issue.record("a numbered draft was deleted")
        } catch let refusal as DraftDeletionRefusal {
            #expect(refusal == .numbered(17))
            #expect(refusal.sentence.contains("cancel it"))
        }

        try await world.closer().cancel(draft.persistentModelID, reason: "the duplicate",
                                        on: .stamping(World.now), now: World.now)

        guard case .cancelled = try world.reread(draft).closure else {
            Issue.record("following delete's refusal did not close the draft")
            return
        }
    }

    @Test("an invoice already closed is refused rather than closed twice")
    func analreadyClosedInvoiceIsRefused() async throws {
        // Assume it runs twice: a retry, a double press, a second window. The
        // second must not overwrite the first cancellation's date and reason.
        let world = try World()
        let invoice = world.invoice(dayKey: "2026-06-01", sent: true, number: 11)
        try world.save()
        try await world.closer().cancel(invoice.persistentModelID, reason: "the first reason",
                                        on: .stamping(World.now), now: World.now)

        do {
            try await world.closer().cancel(invoice.persistentModelID, reason: "the second reason",
                                            on: .stamping(World.now), now: World.now)
            Issue.record("it was cancelled twice")
        } catch let refusal as CancellationRefusal {
            guard case .alreadyClosed = refusal else {
                Issue.record("it refused for the wrong reason: \(refusal)")
                return
            }
        }

        guard case .cancelled(_, let reason) = try world.reread(invoice).closure else {
            Issue.record("the first cancellation did not stand")
            return
        }
        #expect(reason == "the first reason")
    }

    @Test("a closing save that fails leaves nothing behind, so a retry is not refused as already closed")
    func aFailedSaveIsUndone() async throws {
        struct DiskFull: Error {}
        let world = try World()
        let invoice = world.invoice(dayKey: "2026-06-01", sent: true, number: 11)
        try world.save()
        let id = invoice.persistentModelID

        #expect(throws: DiskFull.self) {
            try world.container.saveUndoingOnFailure(using: { _ in throw DiskFull() }) { context in
                let held = try #require(context.model(for: id) as? Invoice)
                held.closure = .cancelled(on: .stamping(World.now), reason: "never stored")
                return {}
            }
        }
        #expect(try world.reread(invoice).closure == nil, "a closure that failed to save was stored")

        try await world.closer().cancel(id, reason: "the retry", on: .stamping(World.now), now: World.now)

        guard case .cancelled(_, let reason) = try world.reread(invoice).closure else {
            Issue.record("the retry did not cancel the invoice")
            return
        }
        #expect(reason == "the retry", "the failed closure was stored by the retry's save")
    }

    @Test("the closing writers call no save of their own, and write through the undoing save")
    func closingWritersMakeNoSaveOfTheirOwn() throws {
        let source = try String(contentsOf: URL(fileURLWithPath: "\(#filePath)")
            .deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Ovation/Domain/InvoiceCloser.swift"), encoding: .utf8)
        // The undoing save lives in Persistence/UndoingSave.swift, so no plain save is
        // left here; scripts/check-forbidden-constructs.sh holds the same rule app wide.
        #expect(source.components(separatedBy: ".save()").count - 1 == 0,
                "a closing writer saves without undoing a failed save")
        #expect(source.contains("saveUndoingOnFailure"), "the closing writers no longer save through the undoing save")
    }

    @Test("a closing save that works is kept")
    func aSaveThatWorksIsKept() throws {
        let world = try World()
        let invoice = world.invoice(dayKey: "2026-06-01", sent: true, number: 11)
        try world.save()
        let id = invoice.persistentModelID
        try world.container.saveUndoingOnFailure { context in
            let held = try #require(context.model(for: id) as? Invoice)
            held.closure = .cancelled(on: .stamping(World.now), reason: "stored")
            return {}
        }
        #expect(try world.reread(invoice).closure != nil)
    }

    @Test("an invoice that is not there is refused by name rather than crashing")
    func amissingInvoiceIsRefused() async throws {
        let world = try World()
        let invoice = world.invoice(dayKey: "2026-06-01", sent: true, number: 13)
        try world.save()
        let id = invoice.persistentModelID
        world.context.delete(invoice)
        try world.save()

        do {
            try await world.closer().cancel(id, reason: "called off",
                                            on: .stamping(World.now), now: World.now)
            Issue.record("a deleted invoice was cancelled")
        } catch let refusal as CancellationRefusal {
            #expect(refusal == .noSuchInvoice)
        }
    }

    /// ovation#46. A waiting correction is Dan's own unsent edit, so cancelling under
    /// it is refused until he has discarded it, ahead of every other refusal: the
    /// paid invoice here would otherwise be told to use Edit and resend, which is
    /// what is already waiting.
    @Test("an invoice with a correction waiting is not cancelled, and is told to discard the correction first",
          arguments: ["2026-06-01", "2025-06-01"])
    func awaitingCorrectionRefusesCancel(dayKey: String) async throws {
        let world = try World()
        let invoice = world.invoice(dayKey: dayKey, sent: true, number: 12)
        world.pay(invoice, Money(dollars: 50))
        let correction = InvoiceCorrection(openedOn: .stamping(World.now))
        world.context.insert(correction)
        invoice.correction = correction
        try world.save()

        #expect(CancellationRefusal.refusing(try world.reread(invoice), now: World.now) == .correctionIsWaiting)
        await #expect(throws: CancellationRefusal.correctionIsWaiting) {
            try await world.closer().cancel(invoice.persistentModelID, reason: "called off",
                                            on: .stamping(World.now), now: World.now)
        }
        await #expect(throws: CancellationRefusal.correctionIsWaiting) {
            _ = try await world.closer().cancelAndRedraft(invoice.persistentModelID, reason: "called off",
                                                          on: .stamping(World.now), now: World.now)
        }

        let read = try world.reread(invoice)
        #expect(read.closure == nil)
        #expect(read.correction != nil, "the refusal took the correction with it")
        #expect(CancellationRefusal.correctionIsWaiting.sentence
                    == "A correction to this invoice is waiting, so it is not canceled. Discard the "
                    + "correction first, then cancel it. Nothing has been changed.")
    }

    /// ovation#1018. Discard is refused once a correction's send may have gone, so
    /// the refusal names the way out that state has instead.
    @Test("a correction whose send may have gone, or went, refuses cancelling without naming Discard")
    func acorrectionPastDiscardNamesItsOwnWayOut() async throws {
        let world = try World()
        let invoice = world.invoice(dayKey: "2026-06-01", sent: true, number: 12)
        let correction = InvoiceCorrection(openedOn: .stamping(World.now))
        world.context.insert(correction)
        invoice.correction = correction
        correction.recordSendBegan(
            SendAttempt(destination: ["a@b.example"], copied: [], wasRedirected: false, renderSHA256: "",
                        startedAt: World.now, document: nil),
            carrying: SentFigures(total: Money(dollars: 100), tax: .zero, discount: .zero, paid: .zero,
                                  owed: Money(dollars: 100), chargedUnder: .notExempt, taxRate: .newYorkCity))
        try world.save()

        let attempting = CancellationRefusal.refusing(try world.reread(invoice), now: World.now)
        #expect(attempting == .correctionMayHaveGone)
        #expect(attempting?.sentence == "A correction to this invoice may have gone out, so it is not canceled. "
            + "Say on the invoice whether it went out first. Nothing has been changed.")

        correction.recordSendState(.sent(route: .ovationSentIt, at: World.now))
        try world.save()
        let accepted = CancellationRefusal.refusing(try world.reread(invoice), now: World.now)
        #expect(accepted == .correctionWentOut)
        #expect(accepted?.sentence == "A correction to this invoice went out and its charges are not on it yet, "
            + "so it is not canceled until they are. Nothing has been changed.")
        for refusal in [attempting, accepted] {
            #expect(refusal?.sentence.contains("Discard") == false)
        }
        await #expect(throws: CancellationRefusal.correctionWentOut) {
            try await world.closer().cancel(invoice.persistentModelID, reason: "called off",
                                            on: .stamping(World.now), now: World.now)
        }
    }

    /// ovation#946. A numbered draft never sent is cancelled with its deposit
    /// answered, and the answer is checked as delete checks it.
    @Test("a numbered draft never sent holding a deposit refuses a refund larger than the deposit, and a redraft with no answer")
    func aneverSentDepositIsCheckedAsDeleteChecksIt() async throws {
        let world = try World()
        let invoice = world.invoice(dayKey: "2026-06-01", sent: false, number: 12)
        world.pay(invoice, Money(dollars: 100))
        try world.save()
        #expect(CancellationRefusal.refusing(try world.reread(invoice), now: World.now) == nil)

        await #expect(throws: CancellationRefusal.refundExceedsWhatWasPaid(
            paid: Money(dollars: 100), asked: Money(dollars: 150))) {
            try await world.closer().cancel(
                invoice.persistentModelID, reason: "called off",
                money: .refunded(amount: Money(dollars: 150), on: .stamping(World.now), method: .zelle),
                on: .stamping(World.now), now: World.now)
        }
        await #expect(throws: CancellationRefusal.depositIsNotAccountedFor(paid: Money(dollars: 100))) {
            _ = try await world.closer().cancelAndRedraft(invoice.persistentModelID, reason: "called off",
                                                          on: .stamping(World.now), now: World.now)
        }
        #expect(try world.reread(invoice).closure == nil)

        try await world.closer().cancel(
            invoice.persistentModelID, reason: "called off",
            money: .refunded(amount: Money(dollars: 100), on: .stamping(World.now), method: .zelle),
            on: .stamping(World.now), now: World.now)
        let read = try world.reread(invoice)
        guard case .cancelled = read.closure else {
            Issue.record("it was not cancelled: \(String(describing: read.closure))")
            return
        }
        #expect(read.number == 12)
        #expect(read.refunds.map(\.amount) == [Money(dollars: 100)])
        #expect(read.amountPaid == .zero)
    }

    @Test("every refusal can say what happened, in a sentence that is not a case name")
    func everyRefusalHasASentence() {
        let refusals = RefusalKind.allCases.map(\.example)
        #expect(refusals.map(RefusalKind.init) == RefusalKind.allCases)
        #expect(refusals.contains(.correctionMayHaveGone))
        #expect(refusals.contains(.correctionWentOut))
        for refusal in refusals {
            #expect(refusal.sentence.count > 40,
                    Comment(rawValue: "\(refusal) says too little"))
        }
    }

    /// Each kind of refusal, so the list above is every refusal there is: `init`
    /// switches over the refusals with no default, so a refusal added to
    /// `CancellationRefusal` does not compile here until it has a kind and an example.
    private enum RefusalKind: CaseIterable {
        case fromAPriorTaxYear, paidAgainst, neverIssued, sendIsUnsettled, gmailShowsItWent, alreadyClosed
        case correctionIsWaiting, correctionMayHaveGone, correctionWentOut, noSuchInvoice
        case depositIsNotAccountedFor, refundExceedsWhatWasPaid

        init(_ refusal: CancellationRefusal) {
            switch refusal {
            case .fromAPriorTaxYear: self = .fromAPriorTaxYear
            case .paidAgainst: self = .paidAgainst
            case .neverIssued: self = .neverIssued
            case .sendIsUnsettled: self = .sendIsUnsettled
            case .gmailShowsItWent: self = .gmailShowsItWent
            case .alreadyClosed: self = .alreadyClosed
            case .correctionIsWaiting: self = .correctionIsWaiting
            case .correctionMayHaveGone: self = .correctionMayHaveGone
            case .correctionWentOut: self = .correctionWentOut
            case .noSuchInvoice: self = .noSuchInvoice
            case .depositIsNotAccountedFor: self = .depositIsNotAccountedFor
            case .refundExceedsWhatWasPaid: self = .refundExceedsWhatWasPaid
            }
        }

        var example: CancellationRefusal {
            switch self {
            case .fromAPriorTaxYear: return .fromAPriorTaxYear(year: 2025)
            case .paidAgainst: return .paidAgainst(amount: Money(dollars: 100))
            case .neverIssued: return .neverIssued
            case .sendIsUnsettled: return .sendIsUnsettled
            case .gmailShowsItWent:
                return .gmailShowsItWent(FoundNotRecorded.band(number: 1_042, foundAt: Date(timeIntervalSince1970: 1_780_000_000),
                                                                 readOn: .stamping(Date(timeIntervalSince1970: 1_780_000_000))))
            case .alreadyClosed: return .alreadyClosed(on: "2026-06-01")
            case .correctionIsWaiting: return .correctionIsWaiting
            case .correctionMayHaveGone: return .correctionMayHaveGone
            case .correctionWentOut: return .correctionWentOut
            case .noSuchInvoice: return .noSuchInvoice
            case .depositIsNotAccountedFor: return .depositIsNotAccountedFor(paid: Money(dollars: 200))
            case .refundExceedsWhatWasPaid:
                return .refundExceedsWhatWasPaid(paid: Money(dollars: 200), asked: Money(dollars: 300))
            }
        }
    }

    // MARK: fixtures

    @MainActor
    private final class World {
        static let now = Date(timeIntervalSince1970: 1_780_000_000)  // 2026-06-08
        let container: ModelContainer
        let context: ModelContext

        init() throws {
            container = try OvationSchema.container(inMemory: true)
            context = ModelContext(container)
        }

        func closer() -> InvoiceCloser { InvoiceCloser(modelContainer: container) }
        func save() throws { try context.save() }

        /// Read back through a FRESH context, because the writer has its own and
        /// a context holding an object from before another wrote to it still
        /// holds the old value (ovation#133, measured).
        func reread<T: PersistentModel>(_ model: T) throws -> T {
            let id = model.persistentModelID
            let reader = ModelContext(container)
            guard let read = reader.model(for: id) as? T else {
                throw CancellationRefusal.noSuchInvoice
            }
            return read
        }

        @discardableResult
        func invoice(dayKey: String? = nil, stamping instant: Date? = nil,
                     sent: Bool, number: Int64?) -> Invoice {
            let date = instant ?? dayKey.flatMap { BusinessCalendar.startOfDay(forDayKey: $0) }
            let client = Client(name: "A fictional ensemble", taxStatus: .notExempt)
            context.insert(client)
            let invoice = Invoice(client: client, kind: .photography,
                                  invoiceDate: date.map { BusinessDate.stamping($0) },
                                  hourlyRate: Money(dollars: 100), taxRate: .newYorkCity, createdOn: nil)
            context.insert(invoice)
            invoice.number = number
            invoice.add(LineItem.flat(Money(dollars: 100), describedAs: "Photography"))
            if sent {
                invoice.recordSendState(.sent(route: .ovationSentIt, at: Self.now))
            }
            return invoice
        }

        @discardableResult
        func pay(_ invoice: Invoice, _ amount: Money) -> Payment {
            let payment = Payment(client: invoice.client, amount: amount,
                                  method: .zelle, receivedOn: .stamping(Self.now))
            context.insert(payment)
            let allocation = PaymentAllocation(payment: payment, invoice: invoice,
                                               amount: amount, allocatedOn: .stamping(Self.now),
                                               source: .recordedWithThePayment)
            context.insert(allocation)
            payment.allocations.append(allocation)
            invoice.allocations.append(allocation)
            return payment
        }
    }
}
