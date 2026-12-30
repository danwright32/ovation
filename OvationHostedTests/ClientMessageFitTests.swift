import AppKit
import Foundation
import SwiftData
import Testing
@testable import Ovation

@MainActor
enum SampleClientMessages {

    struct Sample {
        let name: String
        let message: String
    }

    private static let concerts = ["Autumn Evensong", "Winter Gala", "Meadow Matinee"]
    private static let unpaid = "2027-01-25 09:00"
    private static let late = "2027-02-01 09:00"

    static func all() throws -> [Sample] { try invoices() + reminders() + copies() + corrections() }

    private static func invoices() throws -> [Sample] {
        let worked: [(name: String, days: [(day: String, start: String?)], at: String)] = [
            ("tonight", [("2027-01-15", "19:00")], "2027-01-15 22:00"),
            ("today", [("2027-01-15", "14:00")], "2027-01-15 22:00"),
            ("last night", [("2027-01-15", "19:00")], "2027-01-16 09:00"),
            ("yesterday", [("2027-01-15", "14:00")], "2027-01-16 09:00"),
            ("a named day", [("2027-01-15", "19:00")], "2027-01-20 09:00"),
            ("two days", [("2027-01-15", "19:00"), ("2027-01-17", "19:00")], "2027-01-20 09:00"),
            ("three days", [("2026-12-30", "19:00"), ("2027-01-02", "19:00"), ("2027-01-04", "19:00")], "2027-01-20 09:00"),
            ("two on one night", [("2027-01-15", "19:00"), ("2027-01-15", "21:00")], "2027-01-15 23:00"),
            ("before the work", [("2027-01-15", "19:00")], "2027-01-10 09:00"),
            ("made by hand, no start", [("2027-01-15", nil)], "2027-01-15 12:00"),
            ("not photography", [], "2027-01-15 12:00"),
        ]
        var samples: [Sample] = []
        for work in worked {
            samples += try invoice("Invoice, \(work.name)", work.days, on: page(), at: work.at)
        }
        let concert: [(day: String, start: String?)] = [("2027-01-15", "19:00")]
        samples += try invoice("Invoice, part paid", concert, on: page(paid: 250), at: unpaid)
        samples += try invoice("Invoice, paid in full", concert, on: page(paid: 550), at: unpaid)
        samples += try invoice("Invoice, nothing to pay", concert, on: page(percentOff: 100), at: unpaid)
        samples += try invoice("Invoice, after its due date", concert, on: page(), at: late)
        samples += try invoice("Invoice, part paid, after its due date", concert, on: page(paid: 250), at: late)
        return samples
    }

    private static func invoice(_ name: String, _ days: [(day: String, start: String?)], on page: InvoiceDocument,
                                at written: String) throws -> [Sample] {
        let now = try moment(written)
        let worked = try days.map { worked in
            DayWorked(day: try day(worked.day), start: try worked.start.map { try #require(ClockTime($0)) })
        }
        let messages = ItWas.all.map { InvoiceMail.message(thanking: worked, itWas: $0, on: page, at: now) }
        guard Set(messages).count > 1 else { return [Sample(name: name, message: messages[0])] }
        return zip(ItWas.all, messages).map { Sample(name: "\(name), \($0.phrase)", message: $1) }
    }

    private static func reminders() throws -> [Sample] {
        try [("on its due date", [concerts[0]], Int64(0), "2027-01-31 09:00"), ("after its due date", [concerts[0]], 0, late),
             ("three concerts", concerts, 0, late), ("no concert named", [], 0, late),
             ("part paid, before its due date", [concerts[0]], 250, unpaid),
             ("part paid, after its due date", [concerts[0]], 250, late)].map { name, shoots, paid, at in
            Sample(name: "Reminder, \(name)", message: InvoiceMail.reminderMessage(
                about: InvoiceMail.named(number: 1_042, shoots: shoots), on: try page(paid: paid), at: try moment(at)))
        }
    }

    private static func copies() throws -> [Sample] {
        try [("paid", try page(paid: 550), late), ("before its due date", try page(), unpaid),
             ("after its due date", try page(), late), ("part paid, before its due date", try page(paid: 250), unpaid),
             ("part paid, after its due date", try page(paid: 250), late), ("nothing to pay", try page(percentOff: 100), late)].map { name, page, at in
            Sample(name: "Copy, \(name)", message: InvoiceMail.copyMessage(
                of: InvoiceMail.named(number: 1_042, shoots: [concerts[0]]), on: page, at: try moment(at)))
        }
    }

    private static func corrections() throws -> [Sample] {
        let trimmed = (now: Hours(hundredths: 224), back: Hours(hundredths: 76))
        let none: (now: Hours?, back: Hours) = (nil, Hours(whole: 3))
        let first = try day("2027-01-17")
        func correction(_ name: String, on page: InvoiceDocument, at written: String = unpaid, held: Int64 = 0,
                        creditBack: (now: Hours?, back: Hours)? = nil, replacing: BusinessDate? = first,
                        shoots: [String] = [concerts[0]]) throws -> Sample {
            Sample(name: "Correction, \(name)", message: InvoiceMail.correctionMessage(
                to: InvoiceMail.named(number: 1_042, shoots: shoots), replacing: replacing, on: page,
                held: Money(dollars: held), creditBack: creditBack, at: try moment(written)))
        }
        return [
            try correction("not paid", on: page()),
            try correction("not paid, after its due date", on: page(), at: late),
            try correction("part paid", on: page(paid: 250)),
            try correction("part paid, after its due date", on: page(paid: 250), at: late),
            try correction("paid in full", on: page(paid: 550)),
            try correction("overpaid", on: page(paid: 550), held: 90),
            try correction("nothing to pay, with a payment held", on: page(percentOff: 100), held: 200),
            try correction("some referral hours back", on: page(percentOff: 100), creditBack: trimmed),
            try correction("every referral hour back", on: page(percentOff: 100), creditBack: none,
                           shoots: ["Side by Side concert", "Dress rehearsal"]),
            try correction("no day for the first send", on: page(), replacing: nil),
        ]
    }

    private static func page(paid: Int64 = 0, percentOff: Int64 = 0) throws -> InvoiceDocument {
        let container = try OvationSchema.container(inMemory: true)
        let context = container.mainContext
        let client = Client(name: "Cedar Hill Youth Orchestra", taxStatus: .exempt)
        context.insert(client)
        let issued = try day("2027-01-15")
        let invoice = Invoice(client: client, kind: .photography, invoiceDate: issued, hourlyRate: Money(dollars: 275),
                              taxRate: .newYorkCity, createdOn: issued)
        context.insert(invoice)
        invoice.number = 1_042
        invoice.dueDate = try day("2027-01-31")
        invoice.add(LineItem.flat(Money(dollars: 550), describedAs: "Photography"))
        if percentOff > 0 { invoice.discount = Discount(percentBasisPoints: percentOff * 100) }
        if paid > 0 {
            let received = try day("2027-01-20")
            let payment = Payment(client: client, amount: Money(dollars: paid), method: .check, receivedOn: received)
            context.insert(payment)
            context.insert(PaymentAllocation(payment: payment, invoice: invoice, amount: Money(dollars: paid),
                                             allocatedOn: received, source: .recordedWithThePayment))
        }
        try context.save()
        return try InvoiceDocument(invoice: invoice, footer: .fixed)
    }

    private static func day(_ key: String) throws -> BusinessDate { try #require(BusinessCalendar.day(forKey: key)) }

    private static func moment(_ written: String) throws -> Date {
        let parts = written.split(separator: " ")
        let start = try #require(BusinessCalendar.startOfDay(forDayKey: String(parts[0])))
        return start.addingTimeInterval(Double(try #require(ClockTime(String(parts[1]))).minutesSinceMidnight) * 60)
    }
}

@MainActor
@Suite(.timeLimit(.minutes(1)), .leavesNoWindow)
struct ClientMessageFitTests {

    @Test("every message Ovation writes is shown whole before its box scrolls, beside either kind of scroll bar",
          arguments: [NSScroller.Style.overlay, .legacy])
    func everyMessageFitsItsBox(beside scrollBars: NSScroller.Style) throws {
        let editor = ReviewSheet.fieldWidth - 2 * ReviewMessage.inset - scrollBars.room
        let samples = try SampleClientMessages.all()
        #expect(samples.count > 36)
        for sample in samples {
            let tall = ReviewMessage.height(of: sample.message, acrossEditor: editor)
            #expect(tall <= ReviewMessage.tallestMessage,
                    "\(sample.name): \(tall / OvationType.body.pitch) lines, and the box shows \(ReviewMessage.tallestMessage / OvationType.body.pitch)")
        }
    }
}
