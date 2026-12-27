import Foundation

struct WhichSend: Equatable {
    struct Send: Equatable, Identifiable {
        let id: UUID
        let name: String
        let total: Money?
        let pdf: InvoiceHistory.Entry

        var says: String { "The \(name)" + (total.map { ", for \(PDFText.amount($0))" } ?? ", total not kept") }
    }

    let number: Int64?
    let foundAt: Date
    let sends: [Send]

    init?(_ invoice: Invoice, found: FoundSend, readOn today: BusinessDate) {
        let answers = invoice.unsentAnswers.filter { found.couldBe.contains($0.id) }
            .sorted { ($0.startedAt, $0.id.uuidString) < ($1.startedAt, $1.id.uuidString) }
        guard answers.count > 1, answers.count == found.couldBe.count else { return nil }
        number = invoice.number
        foundAt = found.at
        sends = zip(answers, Self.names(ofSendsBegunAt: answers.map(\.startedAt), readOn: today)).map { answer, name in
            Send(id: answer.id, name: name, total: answer.charges?.figures?.total,
                 pdf: InvoiceHistory.Entry(id: "unsent-\(answer.id.uuidString)", when: "", what: "the \(name)", more: nil,
                                           was: nil, isPayment: false, pdf: .init(document: answer.document)))
        }
    }

    static func names(ofSendsBegunAt begun: [Date], readOn today: BusinessDate) -> [String] {
        let minutes = begun.map(BusinessCalendar.timeOfDay)
        let seconds = begun.map(BusinessCalendar.timeOfDayToTheSecond)
        let onOneDay = Set(begun.map(BusinessCalendar.dayKey)).count == 1
        return begun.indices.map { index in
            let sharesItsMinute = minutes.filter { $0 == minutes[index] }.count > 1
            let time = sharesItsMinute ? seconds[index] : minutes[index]
            let atThatSecond = begun.indices.filter { seconds[$0] == seconds[index] }
            let place = atThatSecond.count > 1
                ? written(atThatSecond.prefix { $0 <= index }.count, as: .ordinal) + " " : ""
            let day = onOneDay ? nil : BusinessCalendar.dayInASentence(begun[index], readOn: today)
            return "\(place)\(time) send" + (day.map { " on \($0)" } ?? "")
        }
    }

    private static func written(_ count: Int, as style: NumberFormatter.Style) -> String {
        let formatter = NumberFormatter()
        formatter.locale = Locale(identifier: "en_US")
        formatter.numberStyle = style
        return formatter.string(from: NSNumber(value: count)) ?? String(count)
    }

    static func markedUnsent(_ count: Int) -> String {
        "You marked \(written(count, as: .spellOut)) sends of it unsent, and Ovation cannot tell which one went."
    }

    static func open(_ invoice: String) -> String { "Open \(invoice) and say which one went." }

    func band(readOn today: BusinessDate) -> String {
        let shows = FoundNotRecorded.shows(number.map { "invoice \($0)" } ?? "this invoice", on: foundAt, readOn: today)
        let totalsDiffer = Set(sends.compactMap(\.total)).count == sends.count
        return "\(shows). \(Self.markedUnsent(sends.count)) The PDF on the email in Gmail shows "
            + (totalsDiffer ? "which total the client has." : "what the client was charged.")
    }
}
