import BackstageGoogle
import Foundation
import SwiftData
import Testing

@MainActor
struct HeldAsSentTests {

    static let begun = Date(timeIntervalSince1970: 1_794_531_600)
    private static let foundAt = begun.addingTimeInterval(20)
    static let day = BusinessDate.stamping(begun)
    private static let concertBooking = "0F6D9B0A-7F0E-4F63-9B1B-3D7F0A9C5E21"
    private static let band = FoundNotRecorded.band(number: 1_123, foundAt: foundAt, readOn: day)
    private static let found: SendFound = { email, _ in email == .invoice ? FoundSend(at: foundAt) : nil }

    private struct NoAnswer: Error {}

    enum Route: String, CaseIterable, CustomTestStringConvertible {
        case cancel, cancelAndRedraft, cancelWithADeposit, delete, billOnItsOwn, neverBill, markUnsent
        case discount, applyCredit, removeCredit
        case addLine, editLine, removeLine, startTime, endTime, shootDate, dueDate
        var testDescription: String { rawValue }
    }

    @Test("while Gmail shows an invoice went out and that is not recorded, nothing that ends in a second invoice or in figures a correction cannot carry is done, and each route says why",
          arguments: Route.allCases)
    func everyRouteToASecondInvoiceIsRefused(route: Route) async throws {
        let world = try await World(marked: route != .markUnsent, number: route == .delete ? nil : 1_123)
        try await world.ready(for: route)
        let before = try world.reading()

        let said = try await world.press(route, found: Self.found)

        #expect(said == (route == .delete
            ? FoundNotRecorded.band(number: nil, foundAt: Self.foundAt, readOn: Self.day) : Self.band))
        #expect(try world.reading() == before)
        #expect(try await world.press(route, found: { _, _ in nil }) == nil)
        #expect(try world.reading() != before)
    }

    @Test("the screen and the menu say it too: Cancel opens on the refusal, and Delete this draft is greyed with it")
    func theScreenAndTheMenuRefuse() async throws {
        let world = try await World()
        let held = try world.screen(foundAt: Self.foundAt)
        #expect(held.cancelling?.refusal == Self.band)
        #expect(held.cancelling?.deposit == nil)
        #expect(held.cancelling?.refusalKeepsTheQuestion == false)

        let unnumbered = try await World(number: nil)
        let heldDraft = try unnumbered.screen(foundAt: Self.foundAt)
        #expect(heldDraft.deletion == nil)
        #expect(InvoiceEditCommand.whyTheDraftCannotBeDeleted(heldDraft.editMenuFacts)
                    == FoundNotRecorded.band(number: nil, foundAt: Self.foundAt, readOn: Self.day))

        #expect(try world.screen(foundAt: nil).cancelling?.refusal == nil)
        #expect(try unnumbered.screen(foundAt: nil).deletion != nil)
    }

    @Test("a booked shoot moved to its own invoice comes back with the send that billed it, and the draft it went to is closed")
    func amovedShootComesBack() async throws {
        let world = try await World()
        let sent = try world.invoice().charges
        try await world.takeOff(.billOnItsOwn)

        #expect(try await world.find() == .recorded)

        let invoice = try world.invoice()
        #expect(invoice.charges == sent)
        #expect(invoice.correction == nil)
        #expect(try world.holders(of: DraftChargesWriterTests.matineeBooking) == [1_123])
        #expect(try ModelContext(world.container).fetchCount(FetchDescriptor<Shoot>()) == 2)
        let own = try #require(try world.invoices().first { $0.persistentModelID != world.id })
        #expect(own.closure != nil)
        #expect(own.shoots.isEmpty && own.lineItems.isEmpty)
    }

    @Test("what was changed on the moved shoot since waits as a correction, not on the sent invoice")
    func achangeToTheMovedShootWaits() async throws {
        let world = try await World()
        let sent = try world.invoice().charges
        try await world.takeOff(.billOnItsOwn)
        let own = try #require(try world.invoices().first { $0.persistentModelID != world.id })
        let matinee = try #require(own.shoots.first).id
        try await DraftChargesWriter(modelContainer: world.container)
            .make(.charges(.endTime(shoot: matinee, try #require(ClockTime("17:00")))), on: own.persistentModelID, day: Self.day)

        #expect(try await world.find() == .recorded)

        let invoice = try world.invoice()
        #expect(invoice.charges == sent)
        let waiting = try #require(invoice.correction).charges
        #expect(waiting.shoots.map(\.id) == sent.shoots.map(\.id))
        #expect(waiting.shoots.map(\.shotUntil) == [ClockTime("21:00"), ClockTime("17:00")])
        #expect(waiting.lines == sent.lines)
    }

    @Test("a booked shoot set to Never bill is on the sent invoice as the client was billed, and the correction waiting takes it off")
    func ashootNeverBilledWaitsToComeOff() async throws {
        let world = try await World()
        let sent = try world.invoice().charges
        try await world.takeOff(.neverBill)
        let wanted = try world.invoice().charges

        #expect(try await world.find() == .recorded)

        let invoice = try world.invoice()
        #expect(invoice.charges == sent)
        #expect(invoice.correction?.charges == wanted)
        #expect(try world.holders(of: DraftChargesWriterTests.matineeBooking) == [1_123])
        let shoots = try ModelContext(world.container).fetch(FetchDescriptor<Shoot>())
        #expect(shoots.filter { $0.bookingKey == DraftChargesWriterTests.matineeBooking }.count == 2)
        #expect(Set(shoots.map(\.id)).count == shoots.count)
        let lines = try ModelContext(world.container).fetch(FetchDescriptor<LineItem>())
        #expect(Set(lines.map(\.id)).count == lines.count)
    }

    @Test("a booking never billed and then drafted again comes back from that draft too")
    func abookingDraftedAgainComesBack() async throws {
        let world = try await World()
        let sent = try world.invoice().charges
        try await world.takeOff(.neverBill)
        let deleted = try #require(try world.invoices().first { $0.closure != nil }).persistentModelID
        let launch = LaunchCutoff.confirmed(try #require(LaunchDay(dayKey: "2026-08-01")))
        _ = try await BookingDrafter(modelContainer: world.container)
            .draftAgain(deleted, at: Money(dollars: 250), on: Self.day, launch: launch)

        #expect(try await world.find() == .recorded)

        #expect(try world.invoice().charges == sent)
        #expect(try world.invoice().correction == nil)
        #expect(try world.holders(of: DraftChargesWriterTests.matineeBooking) == [1_123])
    }

    @Test("a draft that holds more than the shoot that went keeps the rest, and stays open")
    func adraftWithMoreOnItStaysOpen() async throws {
        let world = try await World()
        try await world.takeOff(.billOnItsOwn)
        let own = try #require(try world.invoices().first { $0.persistentModelID != world.id }).persistentModelID
        _ = try await InvoiceLineWriter(modelContainer: world.container)
            .addLine(ofType: world.prints, amount: Money(dollars: 80), to: own, on: Self.day)

        #expect(try await world.find() == .recorded)

        let left = try #require(try world.invoices().first { $0.persistentModelID == own })
        #expect(left.closure == nil)
        #expect(left.shoots.isEmpty)
        #expect(left.lineItems.map(\.summary) == ["Framed prints"])
    }

    enum Other: String, CaseIterable, CustomTestStringConvertible {
        case sent, mayHaveGone, markedUnsent
        var testDescription: String { rawValue }
    }

    @Test("where the invoice the shoot moved to was sent, or may have gone, nothing is recorded, and Send not recorded says why until that invoice is canceled",
          arguments: Other.allCases)
    func ashootBilledElsewhereIsNotBilledTwice(other: Other) async throws {
        let world = try await World()
        try await world.takeOff(.billOnItsOwn)
        let own = try #require(try world.invoices().first { $0.persistentModelID != world.id }).persistentModelID
        try world.numbered(own, 1_124, other)
        let before = try world.reading()
        let problems = ProblemsStore(journal: InMemoryProblemsJournal())

        await world.look(problems)

        #expect(try world.reading() == before)
        let which = other == .sent ? "was sent" : "may have gone out"
        #expect(problems.open.filter { $0.kind == .foundSendNotRecorded }.map(\.sentence) == [
            "Gmail's Sent folder shows invoice 1123, Cedar Hill Youth Orchestra, went out on 12 Nov, but Ovation could "
                + "not record it as sent (its shoot Side by Side matinee is now on invoice 1124, which \(which), so "
                + "recording this one would bill that shoot twice until it comes off that invoice). It tries again "
                + "every hour.",
        ])

        try LostSendFixture.cancel(own, in: world.container)
        await world.look(problems)
        #expect(problems.open.filter { $0.kind == .foundSendNotRecorded }.isEmpty)
        #expect(try world.invoice().sentStatus.wasSent)
        #expect(try world.holders(of: DraftChargesWriterTests.matineeBooking) == [1_123])
    }

    @Test("the draft a shoot moved to is not sent, and its review does not open, while Gmail shows the invoice that billed the shoot went out")
    func thedraftAShootMovedToWaits() async throws {
        let world = try await World()
        try await world.takeOff(.billOnItsOwn)
        let own = try #require(try world.invoices().first { $0.persistentModelID != world.id }).persistentModelID
        try world.numbered(own, 1_124, nil)
        let gone = try world.invoice().id
        let gmail = InvoiceSenderTests.FakeGmail()

        let outcome = await world.send(own, gmail: gmail, found: { email, id in
            email == .invoice && id == gone ? FoundSend(at: Self.foundAt) : nil
        })

        let went = InvoiceMail.shootAlreadyWent("Side by Side matinee", on: 1_123, found: FoundSend(at: Self.foundAt), readOn: Self.day)
        #expect(outcome == .refused(went))
        #expect(gmail.sent.isEmpty)
        let review = await world.reviewer(found: { email, id in
            email == .invoice && id == gone ? FoundSend(at: Self.foundAt) : nil
        }).open(own)
        #expect(review.map(\.number) == .failure(.foundInGmail(went)))
        #expect(await world.reviewer(found: { _, _ in nil }).open(own).map(\.number) == .success(1_124))
        #expect(await world.send(own, gmail: gmail, found: { _, _ in nil }).isSent)
    }

    @Test("where the email could be either of two sends, the draft a shoot moved to says to open that invoice and say which one went, on the send and on the review")
    func thedraftSaysWhichOneWentSettlesIt() async throws {
        let world = try await World()
        try await world.takeOff(.billOnItsOwn)
        let own = try #require(try world.invoices().first { $0.persistentModelID != world.id }).persistentModelID
        try world.numbered(own, 1_124, nil)
        let gone = try world.invoice().id
        let couldBeEither = FoundSend(at: Self.foundAt, couldBe: [UUID(), UUID()])
        let gmail = InvoiceSenderTests.FakeGmail()
        let refusal = "This draft's shoot Side by Side matinee was billed on invoice 1123, which Gmail's Sent folder shows "
            + "went out on 12 Nov, so this draft can't be sent yet. Open invoice 1123 and say which one went."

        let outcome = await world.send(own, gmail: gmail, found: { email, id in
            email == .invoice && id == gone ? couldBeEither : nil
        })
        #expect(outcome == .refused(refusal))
        #expect(gmail.sent.isEmpty)

        let review = await world.reviewer(found: { email, id in
            email == .invoice && id == gone ? couldBeEither : nil
        }).open(own)
        #expect(review.map(\.number) == .failure(.foundInGmail(refusal)))
    }

    enum Between: String, CaseIterable, CustomTestStringConvertible {
        case nothing, aLine, theTaxStatus
        var testDescription: String { rawValue }
    }

    @Test("a message two sends of one invoice marked unsent could each be makes it sent once where both charged the same, and otherwise holds it and says why",
          arguments: Between.allCases)
    func amessageEitherOfTwoSendsCouldBe(changed: Between) async throws {
        let world = try await World()
        switch changed {
        case .nothing: break
        case .aLine:
            _ = try await InvoiceLineWriter(modelContainer: world.container)
                .addLine(ofType: world.prints, amount: Money(dollars: 80), to: world.id, on: Self.day)
        case .theTaxStatus: try world.setTheClientExempt()
        }
        try await world.sendAgainMarkedUnsent(at: Self.begun.addingTimeInterval(10))
        try world.markUnsentASendToSomebodyElse(begunAt: Self.begun.addingTimeInterval(-5))
        let before = try world.reading()
        let problems = ProblemsStore(journal: InMemoryProblemsJournal())

        for _ in 1...2 { await world.look(problems) }

        let said = problems.open.filter { $0.kind == .foundSendNotRecorded }.map(\.sentence)
        let invoice = try world.invoice()
        guard changed != .nothing else {
            #expect(said.isEmpty)
            #expect(invoice.sentStatus == .sent(route: .foundInTheMailbox, at: Self.foundAt))
            #expect(invoice.everySentMessageRow.map(\.gmailMessageID) == ["m1"])
            #expect(invoice.correction == nil)
            return
        }
        #expect(said == [
            "Gmail's Sent folder shows invoice 1123, Cedar Hill Youth Orchestra, went out on 12 Nov. You marked two "
                + "sends of it unsent, and Ovation cannot tell which one went. Open the invoice and say which one went.",
        ])
        #expect(try world.reading() == before)
        #expect(invoice.everySentMessageRow.isEmpty)
        let which = "Gmail's Sent folder shows invoice 1123 went out on 12 Nov. You marked two sends of it unsent, and "
            + "Ovation cannot tell which one went. The PDF on the email in Gmail shows which total the client has."
        #expect(try await world.press(.cancelAndRedraft, found: problems.sendFound) == which)
        let gmail = InvoiceSenderTests.FakeGmail()
        #expect(await world.send(world.id, gmail: gmail, found: problems.sendFound) == .refused(which))
        #expect(gmail.sent.isEmpty)
    }

    @MainActor
    final class World {
        let container: ModelContainer
        let id: PersistentIdentifier
        let prints: PersistentIdentifier

        init(marked: Bool = true, number: Int64? = 1_123) async throws {
            let made = try DraftChargesWriterTests.World()
            container = made.container
            id = made.id
            prints = made.prints
            let context = ModelContext(container)
            let invoice = try #require(try context.fetch(FetchDescriptor<Invoice>()).first)
            invoice.client?.setEmail("booker@client.example")
            invoice.number = 1_123
            invoice.orderedShoots.first?.bookingKey = HeldAsSentTests.concertBooking
            try context.save()
            let gmail = InvoiceSenderTests.FakeGmail()
            gmail.answer = .neverAnswers(NoAnswer())
            let went = await send(id, gmail: gmail, found: { _, _ in nil })
            guard case .couldNotTell = went else {
                Issue.record("the first send ended as \(went)")
                return
            }
            if marked { try await SendSettler(modelContainer: container).markNotSent(id) }
            if number == nil {
                let later = ModelContext(container)
                try #require(try later.fetch(FetchDescriptor<Invoice>()).first).number = nil
                try later.save()
            }
        }

        func invoices() throws -> [Invoice] { try ModelContext(container).fetch(FetchDescriptor<Invoice>()) }

        func invoice() throws -> Invoice {
            let wanted = id
            return try #require(try invoices().first { $0.persistentModelID == wanted })
        }

        func holders(of booking: String) throws -> [Int64?] {
            try invoices().filter { $0.closure == nil && $0.shoots.contains { $0.bookingKey == booking } }.map(\.number)
        }

        func reading() throws -> [String] {
            try invoices().map { "\($0.id) \($0.sentStatus) \(String(describing: $0.closure)) \($0.charges)" }.sorted()
        }

        func screen(foundAt: Date?) throws -> InvoiceScreenPresenter {
            InvoiceScreenPresenter(invoice: try invoice(), footer: .fixed, launch: .beforeAnyFixture,
                                   today: HeldAsSentTests.day, documentsRoot: nil,
                                   firstSendFacts: .init(numbersShared: [], foundNotRecorded: foundAt.map { FoundSend(at: $0) }, firstSendsAreLookedFor: false))
        }

        func takeOff(_ answer: BookedShootAnswer) async throws {
            let matinee = try #require(try invoice().shoots.first { $0.bookingKey == DraftChargesWriterTests.matineeBooking })
            try await DraftChargesWriter(modelContainer: container).make(.bookedShoot(matinee.id, answer), on: id,
                                                                         day: HeldAsSentTests.day)
        }

        func ready(for route: Route) async throws {
            guard route == .applyCredit || route == .removeCredit else { return }
            let client = try #require(try invoice().client).persistentModelID
            try await ReferralLedger(modelContainer: container)
                .earn(Hours(whole: 1), for: client, fromBooking: "cedar-hill-2026-10-01", on: HeldAsSentTests.day)
            guard route == .removeCredit else { return }
            try await InvoiceReferralCreditWriter(modelContainer: container)
                .applyReferralCredit(on: id, on: HeldAsSentTests.day)
        }

        private func saying(_ write: () async throws -> Void) async throws -> String? {
            do {
                try await write()
                return nil
            } catch let went as GmailShowsItWent {
                return went.sentence
            }
        }

        func press(_ route: Route, found: @escaping SendFound) async throws -> String? {
            let now = HeldAsSentTests.begun
            func said(_ outcome: CancelInvoice.Outcome) -> String? {
                if case .refused(let sentence) = outcome { return sentence }
                return nil
            }
            let matinee = try #require(try invoice().shoots.first { $0.bookingKey == DraftChargesWriterTests.matineeBooking }).id
            switch route {
            case .cancel:
                return said(await CancelInvoice.run(.cancel, on: id, container: container, now: now, foundNotRecorded: found))
            case .cancelAndRedraft:
                return said(await CancelInvoice.run(.cancelAndRedraft, on: id, container: container, now: now,
                                                    foundNotRecorded: found))
            case .cancelWithADeposit:
                return said(await CancelInvoice.run(.cancelSettlingTheDeposit(.heldForTheClient), on: id,
                                                    container: container, now: now, foundNotRecorded: found))
            case .delete:
                let (container, id) = (container, id)
                return await DraftDeletion.sentence {
                    try await InvoiceCloser(modelContainer: container)
                        .delete(id, reason: "", money: nil, on: HeldAsSentTests.day, foundNotRecorded: found)
                }
            case .billOnItsOwn:
                return await DraftChargesWriter.run(.bookedShoot(matinee, .billOnItsOwn), on: id, container: container,
                                                    now: now, foundNotRecorded: found)
            case .neverBill:
                return await DraftChargesWriter.run(.bookedShoot(matinee, .neverBill), on: id, container: container,
                                                    now: now, foundNotRecorded: found)
            case .markUnsent:
                return try await saying {
                    try await SendSettler(modelContainer: container).markNotSent(id, on: HeldAsSentTests.day, foundNotRecorded: found)
                }
            case .discount:
                return try await saying {
                    try await InvoiceDiscountWriter(modelContainer: container)
                        .setDiscount(InvoiceEditCommand.whatItAdds, on: id, on: HeldAsSentTests.day,
                                     foundNotRecorded: found)
                }
            case .applyCredit:
                return try await saying {
                    try await InvoiceReferralCreditWriter(modelContainer: container)
                        .applyReferralCredit(on: id, on: HeldAsSentTests.day, foundNotRecorded: found)
                }
            case .removeCredit:
                return try await saying {
                    try await InvoiceReferralCreditWriter(modelContainer: container)
                        .removeReferralCredit(on: id, on: HeldAsSentTests.day, foundNotRecorded: found)
                }
            case .addLine, .editLine, .removeLine:
                let line = try #require(try invoice().lineItems.first { $0.summary == "Gallery prints" }).persistentModelID
                let writer = InvoiceLineWriter(modelContainer: container)
                return try await saying {
                    switch route {
                    case .addLine:
                        try await writer.addLine(ofType: prints, price: .amount(Money(dollars: 80)), to: id,
                                                 on: HeldAsSentTests.day, foundNotRecorded: found)
                    case .editLine:
                        try await writer.editLine(line, summary: "Gallery prints", hours: nil, unitAmount: Money(dollars: 90),
                                                  on: HeldAsSentTests.day, foundNotRecorded: found)
                    default:
                        try await writer.removeLine(line, on: HeldAsSentTests.day, foundNotRecorded: found)
                    }
                }
            case .startTime, .endTime, .shootDate:
                let shoot = try #require(try invoice().shoots.first { $0.id == matinee }).persistentModelID
                let moved = try #require(BusinessCalendar.day(forKey: "2026-08-31"))
                let writer = ShootTimesWriter(modelContainer: container)
                return try await saying {
                    switch route {
                    case .startTime:
                        try await writer.setStart(ClockTime("13:00"), on: shoot, on: HeldAsSentTests.day,
                                                  foundNotRecorded: found)
                    case .endTime:
                        try await writer.setEnd(ClockTime("17:00"), on: shoot, on: HeldAsSentTests.day,
                                                foundNotRecorded: found)
                    default:
                        try await writer.moveShoot(shoot, to: moved, on: HeldAsSentTests.day, foundNotRecorded: found)
                    }
                }
            case .dueDate:
                let due = try #require(BusinessCalendar.day(forKey: "2026-12-15"))
                return try await saying {
                    try await InvoiceDueDateWriter(modelContainer: container)
                        .setDueDate(due, on: id, on: HeldAsSentTests.day, foundNotRecorded: found)
                }
            }
        }

        func setTheClientExempt() throws {
            let context = ModelContext(container)
            try #require(try context.fetch(FetchDescriptor<Client>()).first).taxStatus = .exempt
            try context.save()
        }

        func sendAgainMarkedUnsent(at moment: Date) async throws {
            let gmail = InvoiceSenderTests.FakeGmail()
            gmail.answer = .neverAnswers(NoAnswer())
            let went = await send(id, gmail: gmail, found: { _, _ in nil }, at: moment)
            guard case .couldNotTell = went else {
                Issue.record("the second send ended as \(went)")
                return
            }
            try await SendSettler(modelContainer: container).markNotSent(id)
        }

        func markUnsentASendToSomebodyElse(begunAt moment: Date) throws {
            let context = ModelContext(container)
            let wanted = id
            let invoice = try #require(try context.fetch(FetchDescriptor<Invoice>()).first { $0.persistentModelID == wanted })
            UnsentAnswer.record(.invoice, clearing: LostSendFixture.attempt(from: moment, to: ["another@client.example"]),
                                on: invoice, in: context)
            try context.save()
        }

        func reviewer(found: @escaping SendFound) -> InvoiceReviewer {
            let begun = HeldAsSentTests.begun
            return InvoiceReviewer(container: container, footer: { .fixed }, launch: { .beforeAnyFixture },
                                   foundNotRecorded: found, sentMatch: .allPassed, settingsFile: nil,
                                   makeSender: { _, _ in .failure(SenderUnavailable(sentence: "no Gmail here")) },
                                   loadSignature: SignatureFixtures.loads, clock: { begun })
        }

        func find() async throws -> InvoiceSender.FoundOutcome {
            let recorder = SentFolderRecorder(modelContainer: container)
            let lost = try #require(try await recorder.lostSendsToCheck().first)
            return try await recorder.settleSend(lost, foundAt: HeldAsSentTests.foundAt, gmailMessageID: "m1",
                                                 now: HeldAsSentTests.foundAt)
        }

        static func gmail() -> StandInGmail {
            StandInGmail([.init(
                id: "m1", thread: "thread-1", at: HeldAsSentTests.foundAt, to: ["booker@client.example"],
                subject: "Invoice 1123, Side by Side concert and Side by Side matinee", messageID: "<m1@messages.example>",
                pdf: InvoiceMail.filename(number: 1_123))])
        }

        func look(_ problems: ProblemsStore) async {
            let gmail = Self.gmail()
            let looked = HeldAsSentTests.begun.addingTimeInterval(7_200)
            await SentFolderCheck(recorder: SentFolderRecorder(modelContainer: container), mailbox: { .readable(gmail) },
                                  problems: problems, now: { looked }, hasPassed: { _ in true }, launchedAt: looked,
                                  sleep: { _ in throw CancellationError() }).pass()
        }

        func numbered(_ other: PersistentIdentifier, _ number: Int64, _ went: Other?) throws {
            let context = ModelContext(container)
            let invoice = try #require(try context.fetch(FetchDescriptor<Invoice>()).first { $0.persistentModelID == other })
            invoice.number = number
            let attempt = LostSendFixture.attempt(from: HeldAsSentTests.begun.addingTimeInterval(1_200))
            switch went {
            case nil: break
            case .sent: invoice.recordSendState(.sent(route: .ovationSentIt, at: HeldAsSentTests.begun))
            case .mayHaveGone: invoice.recordSendState(.attempting(attempt))
            case .markedUnsent: UnsentAnswer.record(.invoice, clearing: attempt, on: invoice, in: context)
            }
            try context.save()
        }

        func send(_ id: PersistentIdentifier, gmail: InvoiceSenderTests.FakeGmail,
                  found: @escaping SendFound, at begun: Date = HeldAsSentTests.begun) async -> InvoiceSendOutcome {
            guard let invoice = try? invoices().first(where: { $0.persistentModelID == id }),
                  let figures = SentFigures(of: invoice),
                  let page = try? RenderedInvoice.standIn(for: id, in: container, figures: figures) else {
                return .refused("no page")
            }
            return await InvoiceSender(modelContainer: container).send(
                id, render: page, message: "Hello,\n\nThe invoice is attached.\n\nDan",
                settings: SendingSettings(fromName: "Dan Wright", fromEmail: "dan@studio.example", destination: .clients),
                footer: .fixed, launch: .beforeAnyFixture, approvedRecipients: ["booker@client.example"],
                copying: [], approvedCopied: [],
                foundNotRecorded: found, through: SendingRoute(sender: gmail, ready: { nil }),
                keepingIn: InvoiceSenderTests.sharedDocuments.root, clock: { begun })
        }
    }
}

extension InvoiceSendOutcome {
    var isSent: Bool {
        if case .sent = self { return true }
        return false
    }
}
