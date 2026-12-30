import BackstageGoogle
import Foundation
import SwiftData
import Testing

@MainActor
struct ClientMessageTests {

    static let phrases = [
        "a fantastic concert", "a terrific concert", "an incredible concert", "an amazing concert",
        "an excellent concert", "a great concert", "a beautiful concert", "a wonderful concert",
        "a spectacular concert",
        "a wonderful performance", "a gorgeous performance", "a stunning performance",
        "an outstanding performance", "a brilliant performance", "an impressive performance",
        "a phenomenal performance", "a beautiful performance",
        "a beautiful program", "a fantastic program", "a wonderful program",
    ]

    private static let due = "Your invoice is attached and is due by January 31, 2027."

    private static func whole(_ opening: String) -> String {
        "Hello,\n\n\(opening)\n\nIf you have any questions, please let me know.\n\n"
            + "I'm looking forward to working together again soon!"
    }

    private static func itWas(in message: String) -> String? {
        let said = phrases.filter { message.contains(" It was \($0)! ") }
        return said.count == 1 ? said[0] : nil
    }

    // MARK: the invoice

    @Test("the invoice's message on the night of a concert, word for word")
    func theNightItself() async throws {
        let desk = try MessageDesk()
        let id = try desk.invoice([.init()])

        let message = try await desk.message(id, at: "2027-01-15 21:30")

        let phrase = try #require(Self.itWas(in: message), "the message reads: \(message)")
        #expect(message == Self.whole("Thank you for having me tonight. It was \(phrase)! " + Self.due))
    }

    struct Moment: CustomTestStringConvertible, Sendable {
        let day: String
        let start: String?
        let opened: String
        let says: String
        var testDescription: String { "\(day) \(start ?? "no start"), opened \(opened): \(says)" }
    }

    @Test("the day of the shoot is said from its own start, in New York, against the moment the message is made", arguments: [
        Moment(day: "2027-01-15", start: "16:59", opened: "2027-01-15 21:30", says: "today"),
        Moment(day: "2027-01-15", start: "17:00", opened: "2027-01-15 21:30", says: "tonight"),
        Moment(day: "2027-01-15", start: "19:00", opened: "2027-01-15 19:00", says: "tonight"),
        Moment(day: "2027-01-15", start: "19:00", opened: "2027-01-15 23:59", says: "tonight"),
        Moment(day: "2027-01-15", start: "19:00", opened: "2027-01-16 00:00", says: "last night"),
        Moment(day: "2027-01-15", start: "22:30", opened: "2027-01-16 01:45", says: "last night"),
        Moment(day: "2027-01-15", start: "17:00", opened: "2027-01-16 23:59", says: "last night"),
        Moment(day: "2027-01-15", start: "16:59", opened: "2027-01-16 09:00", says: "yesterday"),
        Moment(day: "2027-01-15", start: "19:00", opened: "2027-01-17 00:00", says: "on January 15"),
        Moment(day: "2027-01-15", start: "14:00", opened: "2027-01-20 09:00", says: "on January 15"),
        Moment(day: "2026-12-31", start: "19:00", opened: "2027-01-01 10:00", says: "last night"),
        Moment(day: "2026-12-31", start: "14:00", opened: "2027-01-01 10:00", says: "yesterday"),
        Moment(day: "2026-12-30", start: "19:00", opened: "2027-01-05 10:00", says: "on December 30"),
        Moment(day: "2026-11-30", start: "19:00", opened: "2026-12-01 10:00", says: "last night"),
        Moment(day: "2027-01-15", start: nil, opened: "2027-01-15 21:30", says: "today"),
        Moment(day: "2027-01-15", start: nil, opened: "2027-01-16 09:00", says: "yesterday"),
        Moment(day: "2027-01-15", start: nil, opened: "2027-01-20 09:00", says: "on January 15"),
    ])
    func theDay(moment: Moment) async throws {
        let desk = try MessageDesk()
        let id = try desk.invoice([.init(day: moment.day, start: moment.start)])

        let message = try await desk.message(id, at: moment.opened)

        let phrase = try #require(Self.itWas(in: message), "the message reads: \(message)")
        #expect(message == Self.whole("Thank you for having me \(moment.says). It was \(phrase)! " + Self.due))
    }

    @Test("an invoice sent before the work never says he was there", arguments: [
        ("2027-01-14 21:30", ["2027-01-15 19:00"]),
        ("2027-01-15 18:59", ["2027-01-15 19:00"]),
        ("2026-12-31 12:00", ["2027-01-01 14:00"]),
        ("2027-01-16 12:00", ["2027-01-15 19:00", "2027-01-17 19:00"]),
        ("2027-01-15 16:00", ["2027-01-15 14:00", "2027-01-15 19:00"]),
    ])
    func beforeTheWork(opened: String, starts: [String]) async throws {
        let desk = try MessageDesk()
        let id = try desk.invoice(starts.map {
            let parts = $0.split(separator: " ").map(String.init)
            return .init(day: parts[0], start: parts[1])
        }, hourly: starts.count == 1 ? 275 : 137.5)

        #expect(try await desk.message(id, at: opened) == Self.whole("Thank you for working with me. " + Self.due))
    }

    @Test("several shoots name each day once, in the order they were, and say no It was", arguments: [
        (["2027-01-15 19:00", "2027-01-17 19:00"], "2027-01-20 09:00", "on January 15 and January 17"),
        (["2027-01-17 19:00", "2027-01-15 19:00"], "2027-01-17 23:00", "on January 15 and January 17"),
        (["2026-12-30 19:00", "2027-01-02 19:00", "2027-01-04 14:00"], "2027-01-05 09:00",
         "on December 30, January 2, and January 4"),
        (["2027-01-15 14:00", "2027-01-15 19:00"], "2027-01-20 09:00", "on January 15"),
        (["2027-01-15 14:00", "2027-01-15 19:00", "2027-01-17 19:00"], "2027-01-20 09:00", "on January 15 and January 17"),
        (["2027-01-15 14:00", "2027-01-15 19:00"], "2027-01-15 22:00", "today"),
        (["2027-01-15 17:00", "2027-01-15 20:00"], "2027-01-15 22:00", "tonight"),
        (["2027-01-15 14:00", "2027-01-15 19:00"], "2027-01-16 09:00", "yesterday"),
        (["2027-01-15 17:00", "2027-01-15 20:00"], "2027-01-16 09:00", "last night"),
    ])
    func severalShoots(starts: [String], opened: String, says: String) async throws {
        let desk = try MessageDesk()
        let id = try desk.invoice(starts.map {
            let parts = $0.split(separator: " ").map(String.init)
            return .init(day: parts[0], start: parts[1])
        }, hourly: 100)

        #expect(try await desk.message(id, at: opened) == Self.whole("Thank you for having me \(says). " + Self.due))
    }

    @Test("an invoice made by hand is thanked for by its lines, whatever kind is stored on it", arguments: [
        (ServiceRole.hourlyPhotography, InvoiceKind.other, true),
        (.hourlyPhotography, .printSale, true),
        (.ordinary, .printSale, false),
        (.ordinary, .licensing, false),
        (.ordinary, .other, false),
        (.ordinary, .photography, false),
    ])
    func madeByHand(role: ServiceRole, kind: InvoiceKind, saysTheDay: Bool) async throws {
        let desk = try MessageDesk()
        let id = try desk.invoice([], byHand: (role, kind, "2027-01-15"))

        let message = try await desk.message(id, at: "2027-01-15 21:30")

        guard saysTheDay else {
            #expect(message == Self.whole("Thank you for working with me. " + Self.due))
            return
        }
        let phrase = try #require(Self.itWas(in: message), "the message reads: \(message)")
        #expect(message == Self.whole("Thank you for having me today. It was \(phrase)! " + Self.due))
    }

    @Test("the invoice's message says what is left to pay, whether the day it is due has passed, or that it was paid", arguments: [
        (0, 0, "2027-01-31 23:59", "Your invoice is attached and is due by January 31, 2027."),
        (0, 0, "2027-02-01 00:00", "Your invoice is attached and was due by January 31, 2027."),
        (250, 0, "2027-01-31 23:59",
         "Your invoice is attached. You've already paid $250.00, and the remaining $300.00 is due by January 31, 2027."),
        (250, 0, "2027-02-01 00:00",
         "Your invoice is attached. You've already paid $250.00, and the remaining $300.00 was due by January 31, 2027."),
        (550, 0, "2027-02-01 00:00", "Your invoice is attached. It was paid on January 20, 2027."),
        (0, 100, "2027-02-01 00:00", "Your invoice is attached. The total is $0.00, so nothing is due."),
    ])
    func whatIsLeftToPay(paid: Int64, percentOff: Int64, opened: String, says: String) async throws {
        let desk = try MessageDesk()
        let id = try desk.invoice([.init()], paid: paid, percentOff: percentOff)

        let message = try await desk.message(id, at: opened)

        let phrase = try #require(Self.itWas(in: message), "the message reads: \(message)")
        #expect(message == Self.whole("Thank you for having me on January 15. It was \(phrase)! \(says)"))
    }

    // MARK: It was

    @Test("a client is told all twenty, one invoice at a time, before any is said twice")
    func allTwentyThenAgain() async throws {
        let desk = try MessageDesk()
        var said: [String] = []
        for _ in 0..<40 {
            let id = try desk.invoice([.init()])
            let review = try await desk.review(id, at: "2027-01-20 09:00")
            said.append(try #require(Self.itWas(in: review.message), "the message reads: \(review.message)"))
            await review.send()
            #expect(review.state.isSent, "\(review.state)")
        }
        #expect(Set(said.prefix(20)) == Set(Self.phrases))
        #expect(Set(said.suffix(20)) == Set(Self.phrases), "the second time round does not say all twenty")
    }

    @Test("the review of one unsent invoice says the same It was however often it is opened, until another invoice says it")
    func reopeningSaysTheSame() async throws {
        let desk = try MessageDesk()
        let waiting = try desk.invoice([.init()])
        let first = try await desk.message(waiting, at: "2027-01-20 09:00")

        for _ in 0..<5 {
            let review = try await desk.review(waiting, at: "2027-01-20 09:00")
            #expect(review.message == first)
            try await desk.reviewer(at: "2027-01-20 09:00").close(review)
        }

        let phrase = try #require(Self.itWas(in: first))
        let other = try await desk.review(try desk.invoice([.init()]), at: "2027-01-20 09:00")
        let others = try #require(Self.itWas(in: other.message))
        other.message = other.message.replacingOccurrences(of: others, with: phrase)
        await other.send()
        #expect(other.state.isSent)
        #expect(Self.itWas(in: try await desk.message(waiting, at: "2027-01-20 09:00")) != phrase)
    }

    enum NotHad: CaseIterable {
        case editedAway, closedUnsent, gmailRefused, markedUnsent, wentToTheTestAddress, anotherClients
    }

    @Test("an It was the client never got is not one they have had", arguments: NotHad.allCases)
    func notHad(why: NotHad) async throws {
        let desk = try MessageDesk(toTestAddress: why == .wentToTheTestAddress)
        let probe = try desk.invoice([.init()])
        let phrase = try #require(Self.itWas(in: try await desk.message(probe, at: "2027-01-20 09:00")))
        let ordinaryWords = "It was \(phrase)!"
        let elsewhere = why == .anotherClients ? try desk.anotherClient() : nil
        let id = try desk.invoice([.init()], for: elsewhere)
        switch why {
        case .gmailRefused: desk.gmail.answer = .refuses(GmailSendError.api("no"))
        case .markedUnsent: desk.gmail.answer = .neverAnswers(URLError(.timedOut))
        default: break
        }
        let review = try await desk.review(id, at: "2027-01-20 09:00")
        let own = try #require(Self.itWas(in: review.message))
        review.message = review.message.replacingOccurrences(
            of: "It was \(own)!", with: why == .editedAway ? "What a night." : ordinaryWords)
        if why == .closedUnsent {
            try await desk.reviewer(at: "2027-01-20 09:00").close(review)
        } else {
            await review.send()
        }
        let ended = switch (why, review.state) {
        case (.closedUnsent, .ready), (.gmailRefused, .refused), (.markedUnsent, .couldNotTell),
             (.editedAway, .sent), (.wentToTheTestAddress, .sent), (.anotherClients, .sent): true
        default: false
        }
        #expect(ended, "\(why) ended \(review.state)")
        if why == .markedUnsent { await review.markNotSent() }

        #expect(Self.itWas(in: try await desk.message(probe, at: "2027-01-20 09:00")) == phrase)
    }

    @Test("the message that goes is the one on the sheet, It was and all, and the client has then had it")
    func whatIsReviewedIsWhatGoes() async throws {
        let desk = try MessageDesk()
        let id = try desk.invoice([.init()])
        let review = try await desk.review(id, at: "2027-01-20 09:00")
        let phrase = try #require(Self.itWas(in: review.message))

        await review.send()

        #expect(desk.gmail.sent.map(\.body) == [review.message])
        for _ in 0..<19 {
            let next = try await desk.review(try desk.invoice([.init()]), at: "2027-01-20 09:00")
            #expect(Self.itWas(in: next.message) != phrase)
            await next.send()
            #expect(next.state.isSent)
        }
    }

    @Test("the twenty are the ones Dan chose, each with its own a or an")
    func theTwenty() {
        #expect(ItWas.all.map(\.phrase) == Self.phrases)
    }

    @Test("an It was is found however the message round it was edited, and one half changed is not", arguments: [
        ("It was an amazing concert!", "an amazing concert"),
        ("What a fantastic\nconcert, all of it.", "a fantastic concert"),
        ("It was a Beautiful Program!", "a beautiful program"),
        ("It was a fantastic night!", nil),
        ("It was a fantastic concerto!", nil),
        ("", nil),
    ] as [(String, String?)])
    func whatAMessageSays(message: String, phrase: String?) {
        #expect(ItWas.said(in: message)?.phrase == phrase)
    }

    // MARK: the correction

    @Test("the referral hours a correction gives back are said in hours, one of them as one hour", arguments: [
        (100, 50, "Your referral credit now covers 1 hour of it, and the other 0.5 hours are back in your balance for next time."),
        (nil, 150, "Your referral credit isn't used on it anymore, so your 1.5 hours are back in your balance for next time."),
        (150, 100, "Your referral credit now covers 1.5 hours of it, and the other 1 hour is back in your balance for next time."),
        (nil, 100, "Your referral credit isn't used on it anymore, so your 1 hour is back in your balance for next time."),
    ] as [(Int64?, Int64, String)])
    func hoursGivenBack(now: Int64?, back: Int64, says: String) {
        #expect(InvoiceMail.creditSaid(now: now.map { Hours(hundredths: $0) }, back: Hours(hundredths: back)) == says)
    }

    @Test("a correction to an invoice whose first send has no known day says it replaces the one they have")
    func noDayForTheFirstSend() async throws {
        let desk = try MessageDesk()
        let id = try desk.invoice([.init()], sent: true)
        let invoice = try #require(try desk.container.mainContext.fetch(FetchDescriptor<Invoice>())
            .first { $0.persistentModelID == id })

        let message = InvoiceMail.correctionMessage(
            to: InvoiceMail.named(number: 1_042, shoots: ["Autumn Evensong"]), replacing: nil,
            on: try InvoiceDocument(invoice: invoice, footer: .fixed), held: .zero, creditBack: nil,
            at: try MessageDesk.moment("2027-01-20 09:00"))

        #expect(message == "Hello,\n\nI've made a correction to the invoice for Autumn Evensong (#1042), and the new "
            + "version is attached. It replaces the one you have. The total is now $550.00 and it's due by "
            + "January 31, 2027.\n\nPlease let me know if you have any questions.")
    }

    @Test("an invoice with no number is named without one")
    func noNumber() {
        #expect(InvoiceMail.named(number: nil, shoots: ["Autumn Evensong"]) == "the invoice for Autumn Evensong")
        #expect(InvoiceMail.named(number: nil, shoots: []) == "the invoice")
    }

    // MARK: the reminder

    private static func reminder(_ what: String, _ owing: String) -> String {
        "Hello,\n\nI'm checking in on \(what), attached again here. \(owing), and I want to double check that "
            + "it's being processed.\n\nPlease let me know if you have any questions."
    }

    @Test("a reminder says what is left to pay is due through its due date, and was due from the day after", arguments: [
        (0, "2027-01-30 09:00", "It's due by January 31, 2027"),
        (0, "2027-01-31 23:59", "It's due by January 31, 2027"),
        (0, "2027-02-01 00:00", "It was due by January 31, 2027"),
        (250, "2027-01-31 23:59", "You've already paid $250.00, and the remaining $300.00 is due by January 31, 2027"),
        (250, "2027-02-01 00:00", "You've already paid $250.00, and the remaining $300.00 was due by January 31, 2027"),
    ])
    func reminders(paid: Int64, opened: String, owing: String) async throws {
        let desk = try MessageDesk()
        let id = try desk.invoice([.init()], paid: paid, sent: true)

        #expect(try await desk.message(id, as: .reminder, at: opened)
                == Self.reminder("the invoice for Autumn Evensong (#1042)", owing))
    }

    @Test("a reminder about an invoice with no shoot, a blank name or several shoots names what there is", arguments: [
        ([], "the invoice (#1042)"),
        (["  "], "the invoice (#1042)"),
        (["Autumn Evensong", "Winter Vespers"], "the invoice for Autumn Evensong and Winter Vespers (#1042)"),
        (["Autumn Evensong", "Winter Vespers", "Spring Matins"],
         "the invoice for Autumn Evensong, Winter Vespers, and Spring Matins (#1042)"),
        (["Autumn Evensong", "Autumn Evensong"], "the invoice for Autumn Evensong (#1042)"),
    ])
    func whatTheReminderIsAbout(names: [String], what: String) async throws {
        let desk = try MessageDesk()
        let id = names.isEmpty
            ? try desk.invoice([], byHand: (.hourlyPhotography, .photography, "2027-01-15"), sent: true)
            : try desk.invoice(names.map { .init(name: $0) }, hourly: 100, sent: true)

        #expect(try await desk.message(id, as: .reminder, at: "2027-01-20 09:00")
                == Self.reminder(what, "It's due by January 31, 2027"))
    }

    // MARK: the copy

    @Test("a copy says it was paid, or what is left to pay and when it is or was due", arguments: [
        (550, 0, "2027-02-10 09:00", "It was paid on January 20, 2027."),
        (0, 0, "2027-01-31 23:59", "It's due by January 31, 2027."),
        (0, 0, "2027-02-01 00:00", "It was due by January 31, 2027."),
        (250, 0, "2027-01-31 23:59", "You've already paid $250.00, and the remaining $300.00 is due by January 31, 2027."),
        (250, 0, "2027-02-01 00:00", "You've already paid $250.00, and the remaining $300.00 was due by January 31, 2027."),
        (0, 100, "2027-02-01 00:00", "The total is $0.00, so nothing is due."),
    ])
    func copies(paid: Int64, percentOff: Int64, opened: String, says: String) async throws {
        let desk = try MessageDesk()
        let id = try desk.invoice([.init()], paid: paid, percentOff: percentOff, sent: true)

        #expect(try await desk.message(id, as: .copy, at: opened)
                == "Hello,\n\nHere's another copy of the invoice for Autumn Evensong (#1042). \(says)\n\n"
                + "Please let me know if you have any questions.")
    }

    @Test("a copy of an invoice made by hand names its number alone")
    func aCopyWithNoShoot() async throws {
        let desk = try MessageDesk()
        let id = try desk.invoice([], paid: 550, byHand: (.ordinary, .printSale, "2027-01-15"), sent: true)

        #expect(try await desk.message(id, as: .copy, at: "2027-02-10 09:00")
                == "Hello,\n\nHere's another copy of the invoice (#1042). It was paid on January 20, 2027.\n\n"
                + "Please let me know if you have any questions.")
    }
}

private extension ReviewSendState {
    var isSent: Bool {
        if case .sent = self { return true }
        return false
    }
}

@MainActor
final class MessageDesk {

    struct Booked: Sendable {
        var name = "Autumn Evensong"
        var day = "2027-01-15"
        var start: String? = "19:00"
    }

    let container: ModelContainer
    let gmail = InvoiceSenderTests.FakeGmail()
    private let client: Client
    private let settings: URL
    private var numbers: Int64 = 1_041

    init(toTestAddress: Bool = false) throws {
        container = try OvationSchema.container(inMemory: true)
        client = Client(name: "Cedar Hill Youth Orchestra", taxStatus: .exempt)
        client.setEmail("booker@client.example")
        container.mainContext.insert(client)
        let folder = URL.temporaryDirectory
            .appending(path: "ovation-message-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        settings = folder.appending(path: "sending.json")
        let destination = toTestAddress ? #""test","testAddress":"second@elsewhere.example""# : #""clients""#
        try Data(#"{"fromName":"Dan Wright","fromEmail":"dan@studio.example","destination":\#(destination)}"#.utf8)
            .write(to: settings)
        try container.mainContext.save()
    }

    deinit {
        try? FileManager.default.removeItem(at: settings.deletingLastPathComponent())
    }

    func anotherClient() throws -> Client {
        let other = Client(name: "Calder Street Theatre", taxStatus: .exempt)
        other.setEmail("office@calderstreet.example")
        container.mainContext.insert(other)
        try container.mainContext.save()
        return other
    }

    static func moment(_ written: String) throws -> Date {
        let parts = written.split(whereSeparator: { " -:".contains($0) }).compactMap { Int($0) }
        try #require(parts.count == 5, "\(written) is not a moment these cases write")
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(identifier: "America/New_York"))
        return try #require(calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2],
                                                               hour: parts[3], minute: parts[4])))
    }

    func invoice(_ shoots: [Booked], for billed: Client? = nil, hourly: Double = 275, paid: Int64 = 0,
                 percentOff: Int64 = 0, byHand: (role: ServiceRole, kind: InvoiceKind, day: String)? = nil,
                 sent: Bool = false) throws -> PersistentIdentifier {
        let context = container.mainContext
        let day = try #require(BusinessCalendar.day(forKey: byHand?.day ?? shoots.first?.day ?? "2027-01-15"))
        let rate = Money(cents: Int64(hourly * 100))
        let invoice = Invoice(client: billed ?? client, kind: byHand?.kind ?? .photography, invoiceDate: day,
                              hourlyRate: rate, taxRate: .newYorkCity, createdOn: day)
        context.insert(invoice)
        numbers += 1
        invoice.number = numbers
        invoice.dueDate = BusinessCalendar.day(forKey: "2027-01-31")
        for booked in shoots {
            let when = ShootWhen.dayOnly(try #require(BusinessCalendar.day(forKey: booked.day)))
            let shoot = Shoot(name: booked.name, when: when, venue: nil)
            if let start = booked.start {
                let from = try #require(ClockTime(start))
                shoot.shotFrom = from
                shoot.shotUntil = ClockTime(hour: (from.minutesSinceMidnight / 60 + 2) % 24,
                                            minute: from.minutesSinceMidnight % 60)
            }
            invoice.add(shoot)
            invoice.add(LineItem.hourly(hours: Hours(whole: 2), at: rate, describedAs: "Photography", for: shoot))
        }
        if let byHand {
            let type = ServiceType(name: "\(byHand.role)", role: byHand.role, defaultUnitAmount: nil)
            context.insert(type)
            let line = LineItem.flat(Money(dollars: 550), describedAs: "Work")
            line.serviceType = type
            invoice.add(line)
        }
        if percentOff > 0 { invoice.discount = Discount(percentBasisPoints: percentOff * 100) }
        if paid > 0 {
            let received = try #require(BusinessCalendar.day(forKey: "2027-01-20"))
            let payment = Payment(client: billed ?? client, amount: Money(dollars: paid), method: .check,
                                  receivedOn: received)
            context.insert(payment)
            context.insert(PaymentAllocation(payment: payment, invoice: invoice, amount: Money(dollars: paid),
                                             allocatedOn: received, source: .recordedWithThePayment))
        }
        if sent {
            invoice.recordSendState(.sent(route: .ovationSentIt, at: try Self.moment("2027-01-17 09:00")))
        }
        try context.save()
        return invoice.persistentModelID
    }

    func reviewer(at opened: String) throws -> InvoiceReviewer {
        let moment = try Self.moment(opened)
        let gmail = gmail
        return InvoiceReviewer(container: container, footer: { .fixed }, launch: { .beforeAnyFixture },
                               foundNotRecorded: { _, _ in nil }, sentMatch: .allPassed, settingsFile: settings,
                               makeSender: { _, _ in .success(SendingRoute(sender: gmail, ready: { nil })) },
                               loadSignature: SignatureFixtures.loads,
                               documentsRoot: InvoiceSenderTests.sharedDocuments.root,
                               clock: { moment })
    }

    func review(_ id: PersistentIdentifier, as kind: InvoiceMailKind? = nil, at opened: String) async throws -> InvoiceReview {
        try await reviewer(at: opened).open(id, as: kind).get()
    }

    func message(_ id: PersistentIdentifier, as kind: InvoiceMailKind? = nil, at opened: String) async throws -> String {
        try await review(id, as: kind, at: opened).message
    }
}
