import Foundation

struct ItWas: Equatable, Sendable {
    let word: String
    let noun: String

    static let all: [ItWas] =
        ["fantastic", "terrific", "incredible", "amazing", "excellent", "great", "beautiful", "wonderful",
         "spectacular"].map { ItWas(word: $0, noun: "concert") }
        + ["wonderful", "gorgeous", "stunning", "outstanding", "brilliant", "impressive", "phenomenal",
           "beautiful"].map { ItWas(word: $0, noun: "performance") }
        + ["beautiful", "fantastic", "wonderful"].map { ItWas(word: $0, noun: "program") }

    var phrase: String { ("aeiou".contains(word.prefix(1)) ? "an " : "a ") + word + " " + noun }
    var sentence: String { "It was \(phrase)!" }

    static func next(for invoice: UUID, had: [String]) -> ItWas {
        let start = withUnsafeBytes(of: invoice.uuid) { $0.reduce(0) { $0 + Int($1) } } % all.count
        let timesHad = Dictionary(had.map { ($0, 1) }, uniquingKeysWith: +)
        let inTurn = Array(all[start...] + all[..<start])
        return inTurn.min { timesHad[$0.phrase, default: 0] < timesHad[$1.phrase, default: 0] } ?? all[start]
    }

    static func said(in message: String) -> ItWas? {
        func words(_ text: String) -> String {
            " " + text.lowercased().split { !$0.isLetter }.joined(separator: " ") + " "
        }
        let message = words(message)
        return all.first { message.contains(words($0.phrase)) }
    }
}

extension Client {
    func itWasHad(besides invoice: Invoice) -> [String] {
        invoices.filter { $0.id != invoice.id && $0.sentStatus != .notSent }.compactMap(\.itWas)
    }
}

struct DayWorked: Equatable, Sendable {
    let day: BusinessDate
    let start: ClockTime?

    static let evening = ClockTime(hour: 17, minute: 0)!

    var isEvening: Bool { start.map { $0 >= Self.evening } ?? false }

    func hasBegun(by now: Date) -> Bool {
        let today = BusinessCalendar.dayKey(for: now)
        guard day.dayKey == today, let start else { return day.dayKey <= today }
        return start <= BusinessCalendar.clock(at: now)
    }
}

extension Invoice {
    var isForPhotography: Bool {
        !shoots.isEmpty || lineItems.contains { $0.serviceType?.role == .hourlyPhotography }
    }

    var daysWorked: [DayWorked] {
        guard isForPhotography else { return [] }
        guard !shoots.isEmpty else { return invoiceDate.map { [DayWorked(day: $0, start: nil)] } ?? [] }
        let worked = orderedShoots.compactMap(\.dayWorked)
        return worked.count == shoots.count ? worked : []
    }
}

extension Shoot {
    var dayWorked: DayWorked? {
        guard let when else { return nil }
        guard shotFrom == nil, case .timed(let startsAt, _) = when else {
            return DayWorked(day: when.day, start: shotFrom)
        }
        return DayWorked(day: startsAt, start: BusinessCalendar.clock(at: startsAt.instant))
    }
}

extension InvoiceMail {

    static func message(thanking days: [DayWorked], itWas: ItWas, on page: InvoiceDocument, at now: Date) -> String {
        let attached: String
        switch page.standing {
        case .paidInFull(let day):
            attached = "Your invoice is attached. It was paid on \(day)."
        case .nothingDue:
            attached = "Your invoice is attached." + nothingDue(on: page, "is")
        case .owed(let due) where page.figures.paid > .zero:
            attached = "Your invoice is attached. " + remaining(on: page, due, at: now)
        case .owed(let due):
            attached = "Your invoice is attached and \(due.hasPassed(by: now) ? "was" : "is") due by \(due.written)."
        }
        return "Hello,\n\n\(thanks(for: days, itWas: itWas, at: now)) \(attached)\n\n"
            + "If you have any questions, please let me know.\n\n"
            + "I'm looking forward to working together again soon!"
    }

    static func reminderMessage(about invoice: String, on page: InvoiceDocument, at now: Date) -> String {
        let owing: String
        switch page.standing {
        case .owed(let due): owing = " " + itIsDue(due, at: now) + ", and I want to double check that it's being processed."
        case .paidInFull, .nothingDue: owing = standing(on: page, at: now)
        }
        return "Hello,\n\nI'm checking in on \(invoice), attached again here.\(owing)" + anyQuestions
    }

    static func copyMessage(of invoice: String, on page: InvoiceDocument, at now: Date) -> String {
        "Hello,\n\nHere's another copy of \(invoice).\(standing(on: page, at: now))" + anyQuestions
    }

    static func correctionMessage(to invoice: String, replacing sentOn: BusinessDate?, on page: InvoiceDocument,
                                  held: Money, creditBack: (now: Hours?, back: Hours)?, at now: Date) -> String {
        let replaces = sentOn.flatMap(PDFText.date).map { "It replaces the one I sent on \($0)." }
            ?? "It replaces the one you have."
        let total = "The total is now \(PDFText.money(page.figures.total))"
        let figure: String
        switch page.standing {
        case .paidInFull(let day): figure = " \(total), and it was paid on \(day)."
        case .nothingDue: figure = nothingDue(on: page, "is now")
        case .owed(let due) where page.figures.paid > .zero: figure = " \(total). " + remaining(on: page, due, at: now)
        case .owed(let due): figure = " \(total) and \(due.hasPassed(by: now) ? "it was" : "it's") due by \(due.written)."
        }
        let kept = held > .zero ? " You've paid \(PDFText.money(held)) more than that, and I'm holding it for you." : ""
        let credit = creditBack.map { " " + creditSaid(now: $0.now, back: $0.back) } ?? ""
        return "Hello,\n\nI've made a correction to \(invoice), and the new version is attached. "
            + "\(replaces)\(figure)\(kept)\(credit)" + anyQuestions
    }

    static func creditSaid(now: Hours?, back: Hours) -> String {
        let returned = "\(hours(back)) \(back == Hours(whole: 1) ? "is" : "are") back in your balance for next time."
        return now.map { "Your referral credit now covers \(hours($0)) of it, and the other \(returned)" }
            ?? "Your referral credit isn't used on it anymore, so your \(returned)"
    }

    static func named(number: Int64?, shoots: [String]) -> String {
        var names: [String] = []
        for name in shoots.map({ $0.trimmingCharacters(in: .whitespacesAndNewlines) })
        where !name.isEmpty && !names.contains(name) { names.append(name) }
        return "the invoice" + (names.isEmpty ? "" : " for " + listed(names)) + (number.map { " (#\($0))" } ?? "")
    }

    private static let anyQuestions = "\n\nPlease let me know if you have any questions."

    private static func thanks(for days: [DayWorked], itWas: ItWas, at now: Date) -> String {
        guard let said = said(days, at: now) else { return "Thank you for working with me." }
        return "Thank you for having me \(said)." + (days.count == 1 ? " " + itWas.sentence : "")
    }

    private static func said(_ days: [DayWorked], at now: Date) -> String? {
        guard !days.isEmpty, days.allSatisfy({ $0.hasBegun(by: now) }) else { return nil }
        let today = BusinessDate.stamping(now)
        let keys = Set(days.map(\.day.dayKey))
        let evening = days.allSatisfy(\.isEvening)
        if keys == [today.dayKey] { return evening ? "tonight" : "today" }
        if let yesterday = BusinessCalendar.day(-1, after: today), keys == [yesterday.dayKey] {
            return evening ? "last night" : "yesterday"
        }
        let written = keys.sorted().compactMap(PDFText.monthAndDay(ofKey:))
        return written.count == keys.count ? "on " + listed(written) : nil
    }

    private static func standing(on page: InvoiceDocument, at now: Date) -> String {
        switch page.standing {
        case .paidInFull(let day): return " It was paid on \(day)."
        case .nothingDue: return nothingDue(on: page, "is")
        case .owed(let due): return " " + itIsDue(due, at: now) + "."
        }
    }

    private static func itIsDue(_ due: InvoiceDocument.DueDay, at now: Date) -> String {
        "\(due.hasPassed(by: now) ? "It was" : "It's") due by \(due.written)"
    }

    private static func remaining(on page: InvoiceDocument, _ due: InvoiceDocument.DueDay, at now: Date) -> String {
        "You've already paid \(PDFText.money(page.figures.paid)), and the remaining "
            + "\(PDFText.money(page.figures.owed)) \(due.hasPassed(by: now) ? "was" : "is") due by \(due.written)."
    }

    private static func nothingDue(on page: InvoiceDocument, _ comes: String) -> String {
        page.figures.total == .zero ? " The total \(comes) \(PDFText.money(.zero)), so nothing is due." : ""
    }

    private static func hours(_ hours: Hours) -> String {
        PDFText.hoursSaid(hours) + (hours == Hours(whole: 1) ? " hour" : " hours")
    }

    private static func listed(_ items: [String]) -> String {
        guard items.count > 2, let last = items.last else { return items.joined(separator: " and ") }
        return items.dropLast().joined(separator: ", ") + ", and " + last
    }
}
