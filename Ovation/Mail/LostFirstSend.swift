import Foundation
import Observation
import SwiftData

@MainActor
@Observable
final class SendsUnderWay {
    static let shared = SendsUnderWay()

    private var sends: [UUID: Int] = [:]

    var invoices: Set<UUID> { Set(sends.keys) }

    func began(_ invoice: UUID) { sends[invoice, default: 0] += 1 }

    func ended(_ invoice: UUID) {
        let left = (sends[invoice] ?? 0) - 1
        sends[invoice] = left > 0 ? left : nil
    }
}

enum FirstSendLook: Equatable, Hashable, Sendable {
    case notYet
    case foundNothing(at: Date)
    case couldNotTell(at: Date)
    case numberShared
    case cannotLook
    case never

    static let currentFor: TimeInterval = 7_200
}

struct LostFirstSend: Equatable, Hashable, Sendable {
    let invoice: UUID
    let number: Int64?
    let client: String?
    let startedAt: Date?
    let look: FirstSendLook

    init(invoice: UUID, number: Int64?, client: String?, startedAt: Date?, look: FirstSendLook) {
        self.invoice = invoice
        self.number = number
        self.client = client
        self.startedAt = startedAt
        self.look = look
    }

    init?(_ invoice: Invoice, numbersShared: Set<Int64>, underWay: Set<UUID> = [], firstSendsAreLookedFor: Bool) {
        guard invoice.closure == nil, !underWay.contains(invoice.id) else { return nil }
        let attempt: SendAttempt?
        switch invoice.sentStatus {
        case .attempting(let begun): attempt = begun
        case .couldNotDetermine: attempt = nil
        case .notSent, .sent: return nil
        }
        let client = invoice.client
        self.init(invoice: invoice.id, number: invoice.number, client: client?.name, startedAt: attempt?.startedAt,
                  look: Self.look(for: invoice, attempt: attempt, numbersShared: numbersShared,
                                  firstSendsAreLookedFor: firstSendsAreLookedFor))
    }

    private static func look(for invoice: Invoice, attempt: SendAttempt?, numbersShared: Set<Int64>,
                             firstSendsAreLookedFor: Bool) -> FirstSendLook {
        guard let attempt else { return .never }
        guard firstSendsAreLookedFor, let number = invoice.number,
              !invoice.holdsAnUnidentifiedMessage(near: .neverAnswered(attempt), number: number)
        else { return .cannotLook }
        if numbersShared.contains(number) { return .numberShared }
        return invoice.lastLookedForTheSendAt.map { invoice.lastLookCouldNotTell ? .couldNotTell(at: $0) : .foundNothing(at: $0) }
            ?? .notYet
    }

    func band(at now: Date) -> String {
        let named = number.map { "Invoice \($0)" } ?? "This invoice"
        let went = startedAt.flatMap { Self.day(of: $0, readAt: now) }.map { " on \($0)" } ?? ""
        return "\(named) may have gone out\(went); Ovation lost touch with Gmail before learning whether it went."
            + whatTheLookShowed(at: now) + ifItNeverWent + "mark it unsent."
    }

    func read(at now: Date) -> String {
        let named = [number.map { "invoice \($0)" } ?? "an invoice", client].compactMap { $0 }.joined(separator: ", ") + (client == nil ? "" : ",")
        return "Ovation began sending \(named) over an hour ago and lost touch with Gmail before learning whether it "
            + "went out." + whatTheLookShowed(at: now) + ifItNeverWent + "open the invoice and mark it unsent."
    }

    private var ifItNeverWent: String {
        look == .numberShared ? " If this one never went out, " : " If it never went out, "
    }

    private func whatTheLookShowed(at now: Date) -> String {
        let marks = " and marks the invoice sent if the email is there."
        switch look {
        case .never:
            return ""
        case .notYet:
            return " It has not looked in Gmail's Sent folder yet. It tries every hour" + marks
        case .numberShared:
            let carried = number.map { "the number \($0)" } ?? "its number"
            return " Another invoice also carries \(carried), so Ovation cannot tell from Gmail which of them an email "
                + "was for, and is not looking for this one. It will look once the other invoice is canceled."
        case .cannotLook:
            return " " + InvoiceMail.cannotLookYet
        case .foundNothing(let looked):
            return lastLooked(at: looked, now: now, showing: "did not find it") + marks
        case .couldNotTell(let looked):
            return lastLooked(at: looked, now: now, showing: "could not tell whether the email is there")
                + ". Check Gmail's Sent folder yourself."
        }
    }

    private func lastLooked(at looked: Date, now: Date, showing what: String) -> String {
        guard now.timeIntervalSince(looked) <= FirstSendLook.currentFor else {
            return " It last looked in Gmail's Sent folder on \(Self.day(of: looked, readAt: now) ?? "an earlier day") and \(what), "
                + "and has not been able to look since. It tries again every hour"
        }
        let day = BusinessCalendar.dayKey(for: looked) < BusinessCalendar.dayKey(for: now) ? "yesterday" : "today"
        return " It last looked in Gmail's Sent folder at \(BusinessCalendar.timeOfDay(for: looked)) \(day) and \(what). "
            + "It looks again every hour"
    }

    func nextChangeOfWords(after now: Date) -> Date? {
        let looked: Date
        switch look {
        case .foundNothing(let at), .couldNotTell(let at): looked = at
        case .notYet, .numberShared, .cannotLook, .never: return nil
        }
        let goesStale = looked.addingTimeInterval(FirstSendLook.currentFor + 1)
        guard goesStale > now else { return BusinessCalendar.startOfNextYear(ifStillIn: looked, at: now) }
        let midnight = BusinessCalendar.day(1, after: .stamping(now))
            .flatMap { BusinessCalendar.startOfDay(forDayKey: $0.dayKey) }
        return [goesStale, midnight].compactMap { $0 }.min()
    }

    private static func day(of moment: Date, readAt now: Date) -> String? {
        BusinessCalendar.dayInASentence(moment, readOn: .stamping(now))
    }
}

extension InvoiceSender {
    func recordLooks(foundNothing: [LostSendToCheck], couldNotTell: [LostSendToCheck], at moment: Date,
                     save: RecordSave? = nil) async throws {
        var looked: [PersistentIdentifier: (attempt: SendAttempt, couldNotTell: Bool)] = [:]
        for (sends, couldNotTell) in [(foundNothing, false), (couldNotTell, true)] {
            for lost in sends {
                if case .neverAnswered(let attempt) = lost.send { looked[lost.invoice] = (attempt, couldNotTell) }
            }
        }
        guard !looked.isEmpty else { return }
        let gate = MoneyWriteGates.gate(for: modelContainer)
        await gate.lock()
        defer { gate.unlock() }
        try modelContainer.saveUndoingOnFailure(using: save) { context in
            for invoice in try context.fetch(FetchDescriptor<Invoice>()) {
                guard let look = looked[invoice.persistentModelID], invoice.sentStatus == .attempting(look.attempt)
                else { continue }
                invoice.recordLookForTheSend(at: moment, couldNotTell: look.couldNotTell)
            }
            return {}
        }
    }
}
