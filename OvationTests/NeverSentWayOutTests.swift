import Foundation
import SwiftData
import Testing

/// THE STATES ARE DERIVED FROM THE ENUMS. Each kind below switches over its enum
/// with no default, so a send state added to `SentStatus` or a money source added
/// to `AllocationSource` does not compile here until the walk covers it.
@MainActor
struct NeverSentWayOutTests {

    /// THE RULE ACCEPTING IT IS NOT ENOUGH: the writer that rule stands for is run
    /// on the state the walk ends in, first with no answer about money, which a
    /// deposit must refuse, then with the answer the panel would hand over, and the
    /// invoice must then be closed with nothing standing against it.
    @Test("no never sent invoice is left with no way out of the list")
    func everyNeverSentStateHasAWayOut() async throws {
        let world = try World()
        var stranded: [String] = []
        var closed = 0
        for state in State.neverSent {
            let way = try world.wayOut(from: state)
            if let why = way.stranded {
                stranded.append("\(state): \(why)")
                continue
            }
            if let why = try await world.leave(way) {
                stranded.append("\(state): \(why)")
            } else {
                closed += 1
            }
        }
        #expect(stranded.isEmpty, Comment(rawValue: "stranded:\n" + stranded.joined(separator: "\n")))
        #expect(closed == State.neverSent.count)
    }

    @Test("an invoice Gmail shows went out as one of two sends that charged differently is held from every other way out, and saying which one went is its way out")
    func sayingWhichSendWentIsTheWayOut() async throws {
        let world = try await HeldAsSentTests.World()
        _ = try await InvoiceLineWriter(modelContainer: world.container)
            .addLine(ofType: world.prints, amount: Money(dollars: 80), to: world.id, on: HeldAsSentTests.day)
        try await world.sendAgainMarkedUnsent(at: HeldAsSentTests.begun.addingTimeInterval(10))
        let problems = ProblemsStore(journal: InMemoryProblemsJournal())

        for _ in 1...3 {
            await world.look(problems)
            let invoice = try world.invoice()
            let found = try #require(problems.open.foundNotRecorded(.invoice, for: invoice.id))
            #expect(invoice.sentStatus == .notSent)

            let said = try #require(WhichSend(invoice, found: found, readOn: HeldAsSentTests.day))
                .band(readOn: HeldAsSentTests.day)
            let cancel = CancellationRefusal.refusing(invoice, now: HeldAsSentTests.begun, gmailShowsItWent: found)
            let delete = invoice.whyItIsNotADraftToDelete(gmailShowsItWent: found, readOn: HeldAsSentTests.day)
            #expect(cancel == .gmailShowsItWent(said))
            #expect(delete == .gmailShowsItWent(said))
        }
        let held = InvoiceScreenPresenter(
            invoice: try world.invoice(), footer: .fixed, launch: .beforeAnyFixture, today: HeldAsSentTests.day,
            documentsRoot: nil,
            firstSendFacts: .init(numbersShared: [],
                                  foundNotRecorded: problems.open.foundNotRecorded(.invoice, for: try world.invoice().id),
                                  firstSendsAreLookedFor: true))
        #expect(held.footAction == .sayWhichSend)

        var asking = WhichSendAsking(try #require(held.firstSend?.which))
        let told = asking.which.sends[1].id
        let effect1 = asking.press(.choose(told), at: HeldAsSentTests.begun)
        #expect(effect1 == .nothing)
        let effect2 = asking.press(.say, at: HeldAsSentTests.begun)
        #expect(effect2 == .settle(told))
        let settler = WhichSendSettler(container: world.container, mailbox: { .readable(HeldAsSentTests.World.gmail()) }, saySignedOut: {},
                                       firstSendsAreLookedFor: { true }, now: { HeldAsSentTests.begun })
        #expect(await settler.clientHas(told, on: world.id) == nil)

        await world.look(problems)
        #expect(try world.invoice().sentStatus.wasSent)
        #expect(problems.open.filter { $0.kind == .foundSendNotRecorded }.isEmpty)
        #expect(CancellationRefusal.refusing(try world.invoice(), now: HeldAsSentTests.begun, gmailShowsItWent: nil) == nil)
    }

    @Test("the walk covers every never sent send state, both money sources and every correction")
    func theWalkIsWhole() {
        let states = State.neverSent
        #expect(Set(states).count == states.count)
        #expect(Set(states.map(\.send)) == Set(SendKind.allCases.filter { !$0.status.wasSent }))
        #expect(Set(states.map(\.money)) == Set(MoneyKind.allCases))
        #expect(Set(states.map(\.correction)) == Set([nil] + SendKind.allCases.map(Optional.some)))
        #expect(states.count == 2 * MoneyKind.allCases.count * 3 * (SendKind.allCases.count + 1))
    }

    // MARK: the states

    /// Each send state, by kind. `init` switches over `SentStatus` with no default.
    enum SendKind: CaseIterable, Hashable {
        case notSent, sent, couldNotDetermine, attempting

        init(_ status: SentStatus) {
            switch status {
            case .notSent: self = .notSent
            case .sent: self = .sent
            case .couldNotDetermine: self = .couldNotDetermine
            case .attempting: self = .attempting
            }
        }

        var status: SentStatus {
            switch self {
            case .notSent: return .notSent
            case .sent: return .sent(route: .ovationSentIt, at: World.now)
            case .couldNotDetermine: return .couldNotDetermine(checkedAt: World.now)
            case .attempting:
                return .attempting(SendAttempt(destination: ["client@example.invalid"], copied: [], wasRedirected: false,
                                               renderSHA256: "", startedAt: World.now, document: nil))
            }
        }
    }

    /// Whether money stands against the invoice, and where it came from.
    enum MoneyKind: Hashable, CaseIterable {
        case none
        case standing(AllocationSource)

        static var allCases: [MoneyKind] {
            [.none] + AllocationSource.allCases.map(MoneyKind.standing)
        }
    }

    struct State: Hashable, CustomStringConvertible {
        var numbered: Bool
        var money: MoneyKind
        var send: SendKind
        var correction: SendKind?

        /// Every state an invoice never sent can be in and still be in the list.
        static var neverSent: [State] {
            var all: [State] = []
            for numbered in [false, true] {
                for money in MoneyKind.allCases {
                    for send in SendKind.allCases where !send.status.wasSent {
                        for correction in [nil] + SendKind.allCases.map(Optional.some) {
                            all.append(State(numbered: numbered, money: money, send: send,
                                             correction: correction))
                        }
                    }
                }
            }
            return all
        }

        var description: String {
            "\(numbered ? "numbered" : "unnumbered"), money \(money), send \(send), "
                + "correction \(correction.map { "\($0)" } ?? "none")"
        }
    }

    // MARK: the steps that clear a refusal

    /// A step Dan can take that clears a refusal, and the state it leaves.
    struct Step {
        let name: String
        let leaves: State
    }

    /// The step that clears a cancel refusal, or nil where there is none. Switches
    /// with no default, so a new refusal does not compile here until it is answered.
    static func step(clearing refusal: CancellationRefusal, from state: State) -> Step? {
        switch refusal {
        case .sendIsUnsettled:
            return markUnsent(state)
        case .correctionIsWaiting:
            var left = state
            left.correction = nil
            return Step(name: CorrectionFootWords.discard, leaves: left)
        case .correctionMayHaveGone:
            var left = state
            left.correction = .notSent
            return Step(name: CorrectionFootWords.didNotGoOut, leaves: left)
        case .correctionWentOut:
            // Ovation puts a sent correction's charges on by itself, and the foot
            // offers this word when that failed.
            var left = state
            left.correction = nil
            return Step(name: CorrectionTryAgain.word, leaves: left)
        case .paidAgainst:
            // Edit and resend corrects an invoice and takes nothing out of the list,
            // and it is offered only on one that was sent.
            return nil
        // The two about a deposit are the writer's, answered in the panel, and the
        // rule never gives them.
        case .neverIssued, .fromAPriorTaxYear, .alreadyClosed, .noSuchInvoice, .gmailShowsItWent,
             .depositIsNotAccountedFor, .refundExceedsWhatWasPaid:
            return nil
        }
    }

    /// The step that clears a delete refusal, or nil where there is none.
    static func step(clearing refusal: DraftDeletionRefusal, from state: State) -> Step? {
        switch refusal {
        case .sendIsUnsettled:
            return markUnsent(state)
        // A number points at cancel, which the walk asks of the same state.
        case .numbered, .sent, .alreadyClosed, .moneyIsNotAccountedFor, .refundExceedsWhatWasPaid,
             .noSuchInvoice, .gmailShowsItWent:
            return nil
        }
    }

    /// Mark unsent, which `SendSettler` refuses while a correction is on the invoice.
    private static func markUnsent(_ state: State) -> Step? {
        guard state.correction == nil else { return nil }
        var left = state
        left.send = .notSent
        return Step(name: "Mark unsent", leaves: left)
    }

    // MARK: fixtures

    @MainActor
    final class World {
        nonisolated static let now = Date(timeIntervalSince1970: 1_780_000_000)
        let container: ModelContainer
        let context: ModelContext

        init() throws {
            container = try OvationSchema.container(inMemory: true)
            context = ModelContext(container)
        }

        /// How a state leaves the list: the rule that accepts it and the steps taken
        /// to reach that, or why it cannot.
        struct WayOut {
            enum Writer { case cancel, delete }
            var steps: [String] = []
            var acceptedBy: Writer?
            var stranded: String?
            /// The invoice in the state the steps left, which the writer is run on.
            var invoice: PersistentIdentifier?
            var state: State?
        }

        func wayOut(from start: State) throws -> WayOut {
            var way = WayOut()
            var state = start
            for _ in 0..<6 {
                let invoice = try make(state)
                let open = InvoiceEditCommand.Open(invoice)
                let cancelRefusal = CancellationRefusal.refusing(invoice, now: Self.now)
                let deleteRefusal = invoice.whyItIsNotADraftToDelete
                way.invoice = invoice.persistentModelID
                way.state = state
                if cancelRefusal == nil, InvoiceEditCommand.offersToCancel(open) {
                    way.acceptedBy = .cancel
                    return way
                }
                if deleteRefusal == nil, InvoiceEditCommand.offersToDeleteTheDraft(open) {
                    way.acceptedBy = .delete
                    return way
                }
                let step = cancelRefusal.flatMap { NeverSentWayOutTests.step(clearing: $0, from: state) }
                    ?? deleteRefusal.flatMap { NeverSentWayOutTests.step(clearing: $0, from: state) }
                guard let step else {
                    way.stranded = "cancel says \(String(describing: cancelRefusal)), "
                        + "delete says \(String(describing: deleteRefusal)), and neither names a step"
                        + (way.steps.isEmpty ? "" : " after \(way.steps.joined(separator: ", then "))")
                    return way
                }
                way.steps.append(step.name)
                state = step.leaves
            }
            way.stranded = "the steps went round without reaching a rule that accepts it: "
                + way.steps.joined(separator: ", then ")
            return way
        }

        /// Runs the writer the accepting rule stands for, and says what went wrong,
        /// or nil where the invoice left the list with its deposit accounted for.
        ///
        /// A payment is answered as refunded and held money as kept, so both of the
        /// panel's answers are written.
        func leave(_ way: WayOut) async throws -> String? {
            guard let id = way.invoice, let state = way.state, let writer = way.acceptedBy else {
                return "the walk accepted it without an invoice to write"
            }
            let closer = InvoiceCloser(modelContainer: container)
            let today = BusinessDate.stamping(Self.now)
            let answer: CancelledInvoiceMoney?
            switch state.money {
            case .none: answer = nil
            case .standing(.recordedWithThePayment):
                answer = .refunded(amount: Money(dollars: 200), on: today, method: .zelle)
            case .standing(.heldMoney): answer = .heldForTheClient
            }
            func write(_ money: CancelledInvoiceMoney?) async throws {
                switch writer {
                case .cancel: try await closer.cancel(id, reason: "walk", money: money, on: today, now: Self.now)
                case .delete: try await closer.delete(id, reason: "walk", money: money, on: today)
                }
            }
            if answer != nil {
                do {
                    try await write(nil)
                    return "\(writer) wrote it with no answer about the deposit"
                } catch let refusal as CancellationRefusal {
                    guard case .depositIsNotAccountedFor = refusal else { return "\(writer) refused \(refusal)" }
                } catch let refusal as DraftDeletionRefusal {
                    guard case .moneyIsNotAccountedFor = refusal else { return "\(writer) refused \(refusal)" }
                }
            }
            do {
                try await write(answer)
            } catch {
                return "\(writer) refused it after \(way.steps): \(error)"
            }
            guard let read = ModelContext(container).model(for: id) as? Invoice else {
                return "the invoice is gone from the store"
            }
            if read.closure == nil { return "\(writer) left it open" }
            if read.amountPaid != .zero { return "\(read.amountPaid) still stands against it" }
            return nil
        }

        /// An invoice in the state, saved, so the rules read what a store holds.
        @discardableResult
        func make(_ state: State) throws -> Invoice {
            let client = Client(name: "A fictional ensemble", taxStatus: .notExempt)
            context.insert(client)
            let invoice = Invoice(client: client, kind: .photography,
                                  invoiceDate: .stamping(Self.now), hourlyRate: Money(dollars: 100),
                                  taxRate: .newYorkCity, createdOn: nil)
            context.insert(invoice)
            invoice.number = state.numbered ? 41 : nil
            invoice.add(LineItem.flat(Money(dollars: 600), describedAs: "Photography"))
            if case .standing(let source) = state.money {
                let payment = Payment(client: client, amount: Money(dollars: 200),
                                      method: .zelle, receivedOn: .stamping(Self.now))
                context.insert(payment)
                let allocation = PaymentAllocation(payment: payment, invoice: invoice,
                                                   amount: Money(dollars: 200),
                                                   allocatedOn: .stamping(Self.now), source: source)
                context.insert(allocation)
                payment.allocations.append(allocation)
                invoice.allocations.append(allocation)
            }
            invoice.recordSendState(state.send.status)
            if let kind = state.correction {
                let correction = InvoiceCorrection(openedOn: .stamping(Self.now))
                context.insert(correction)
                invoice.correction = correction
                correction.recordSendState(kind.status)
            }
            try context.save()
            return invoice
        }
    }
}
