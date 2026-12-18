import Foundation
import Testing
@testable import Ovation

/// PRD 51u. What each key does to the date a date field holds: the field is three
/// parts of digits, and it never holds anything that is not a calendar day.
struct DateDigitsTests {

    private static func day(_ key: String) throws -> BusinessDate {
        try #require(BusinessCalendar.day(forKey: key))
    }

    /// A field with the keyboard in one of its parts, pressed a key at a time as
    /// the view presses it: each key goes to the part the last one moved to.
    private struct Field {
        var digits = DateDigits()
        var date: BusinessDate
        var part: DateDigits.Part
        var left = false

        mutating func press(_ keys: DateDigits.Key...) {
            for key in keys {
                let outcome = digits.press(key, in: part, holding: date)
                date = outcome.date
                switch outcome.moves {
                case .to(let next):
                    part = next
                    digits.keyboardMoved(to: next)
                case .out:
                    left = true
                    digits.keyboardMoved(to: nil)
                case nil: break
                }
            }
        }

        /// Types a line as a person does: digits and slashes.
        mutating func type(_ line: String) {
            for character in line {
                if let digit = character.wholeNumberValue {
                    press(.digit(digit))
                } else {
                    press(.separator)
                }
            }
        }

        var shown: String {
            DateDigits.Part.allCases.map { digits.shows($0, of: date) }.joined(separator: "/")
        }
    }

    private static func field(_ key: String, in part: DateDigits.Part = .month) throws -> Field {
        Field(date: try day(key), part: part)
    }

    @Test("a field at rest shows its date as two digits of month, two of day and four of year")
    func showsMonthDayYear() throws {
        let field = try Self.field("2026-08-09")

        #expect(field.shown == "08/09/2026")
    }

    @Test("1/31/2027 typed with its slashes is 31 January 2027, each part taken as soon as it is a value",
          arguments: ["1/31/2027", "01/31/2027", "01312027", "1/31/2027/"])
    func typedWithOrWithoutSlashes(line: String) throws {
        var field = try Self.field("2026-11-26")

        field.type(line)

        #expect(field.date.dayKey == "2027-01-31", "\(line) left the field on \(field.date.dayKey)")
        #expect(field.part == .year)
        #expect(field.shown == "01/31/2027")
    }

    @Test("the date moves with the first digit that is a value, before the part is finished")
    func aDigitIsTakenAtOnce() throws {
        var field = try Self.field("2026-11-26")

        field.type("1")

        #expect(field.date.dayKey == "2026-01-26")
        #expect(field.part == .month, "a 1 could still become 10, 11 or 12")
        #expect(field.shown == "1/26/2026")
    }

    @Test("a digit that cannot begin a longer value moves on to the next part by itself")
    func aFinishedPartMovesOn() throws {
        var field = try Self.field("2026-11-26")
        field.type("3")
        #expect(field.date.dayKey == "2026-03-26")
        #expect(field.part == .day)

        field.type("4")
        #expect(field.date.dayKey == "2026-03-04")
        #expect(field.part == .year)

        // February 2027 has 28 days, so a 3 cannot begin a longer day there.
        var february = try Self.field("2027-02-10", in: .day)
        february.type("3")
        #expect(february.date.dayKey == "2027-02-03")
        #expect(february.part == .year)
    }

    @Test("a zero waits for the digit after it, and changes nothing until then")
    func aZeroWaits() throws {
        var field = try Self.field("2026-11-26")

        field.type("0")
        #expect(field.date.dayKey == "2026-11-26")
        #expect(field.shown == "0/26/2026")

        field.type("8")
        #expect(field.date.dayKey == "2026-08-26")
        #expect(field.part == .day)
    }

    @Test("two digits the part cannot hold start again from the second")
    func anImpossibleValueStartsAgain() throws {
        var month = try Self.field("2026-11-26")
        month.type("13")
        #expect(month.date.dayKey == "2026-03-26", "13 is no month, so the 3 is March")
        #expect(month.part == .day)

        var day = try Self.field("2027-02-10", in: .day)
        day.type("29")
        #expect(day.date.dayKey == "2027-02-09", "February 2027 has no 29th, so the 9 is the 9th")
    }

    @Test("a month or a year with fewer days brings the day back to its last one")
    func theDayFitsItsMonth() throws {
        var month = try Self.field("2027-01-31")
        month.type("2")
        #expect(month.date.dayKey == "2027-02-28")

        var year = try Self.field("2028-02-29", in: .year)
        year.type("2027")
        #expect(year.date.dayKey == "2027-02-28")

        var stepped = try Self.field("2026-03-31")
        stepped.press(.down)
        #expect(stepped.date.dayKey == "2026-02-28")
    }

    @Test("a year is taken when its four digits are typed and shows what has been typed until then; one outside 2000 to 2100 is dropped")
    func aYearNeedsFourDigits() throws {
        var field = try Self.field("2026-08-29", in: .year)

        field.type("202")
        #expect(field.date.dayKey == "2026-08-29")
        #expect(field.shown == "08/29/202")
        #expect(field.digits.isUnsettled(holding: field.date))

        field.type("7")
        #expect(field.date.dayKey == "2027-08-29")
        #expect(field.part == .year)
        #expect(!field.digits.isUnsettled(holding: field.date))

        field.type("1999")
        #expect(field.date.dayKey == "2027-08-29")
        #expect(field.shown == "08/29/2027")
        field.type("2101")
        #expect(field.date.dayKey == "2027-08-29")
        field.type("2100")
        #expect(field.date.dayKey == "2100-08-29")
    }

    @Test("digits the date does not hold are dropped when the field settles, and digits it does hold are not unsettled")
    func settlingDropsWhatWasNotTaken() throws {
        var field = try Self.field("2026-08-29", in: .year)
        field.type("20")
        #expect(field.digits.isUnsettled(holding: field.date))

        field.digits.settle()

        #expect(!field.digits.isUnsettled(holding: field.date))
        #expect(field.shown == "08/29/2026")

        var month = try Self.field("2026-08-29")
        month.type("1")
        #expect(!month.digits.isUnsettled(holding: month.date), "the 1 is January, which the date holds")
        month.digits.settle()
        #expect(month.shown == "01/29/2026")

        var zero = try Self.field("2026-08-29")
        zero.type("0")
        #expect(zero.digits.isUnsettled(holding: zero.date))
    }

    @Test("up and down step the part they are in: the month and the day go round, and the year stops at 2000 and 2100")
    func upAndDownStep() throws {
        var month = try Self.field("2026-12-15")
        month.press(.up)
        #expect(month.date.dayKey == "2026-01-15", "December steps to January of the same year")
        month.press(.down)
        #expect(month.date.dayKey == "2026-12-15")

        var day = try Self.field("2026-08-31", in: .day)
        day.press(.up)
        #expect(day.date.dayKey == "2026-08-01")
        day.press(.down)
        #expect(day.date.dayKey == "2026-08-31")
        day.press(.down)
        #expect(day.date.dayKey == "2026-08-30")

        var year = try Self.field("2099-08-29", in: .year)
        year.press(.up, .up)
        #expect(year.date.dayKey == "2100-08-29")
        var first = try Self.field("2000-08-29", in: .year)
        first.press(.down)
        #expect(first.date.dayKey == "2000-08-29")
        #expect(month.part == .month && day.part == .day && year.part == .year)
    }

    @Test("left and right move between the parts and stop at the ends; Tab and Shift Tab do too, and past either end are not the field's")
    func movingBetweenParts() throws {
        var field = try Self.field("2026-08-29")
        field.press(.left)
        #expect(field.part == .month)
        field.press(.right)
        #expect(field.part == .day)
        field.press(.right, .right)
        #expect(field.part == .year)
        #expect(!field.left)

        field.press(.previous)
        #expect(field.part == .day)
        field.press(.next)
        #expect(field.part == .year)
        #expect(!field.left)
        field.press(.next)
        #expect(field.left, "Tab in the year was kept by the field")

        var back = try Self.field("2026-08-29")
        back.press(.previous)
        #expect(back.left, "Shift Tab in the month was kept by the field")
        #expect(field.date.dayKey == "2026-08-29" && back.date.dayKey == "2026-08-29")
    }

    @Test("moving to another part drops digits the date did not take")
    func movingSettles() throws {
        var field = try Self.field("2026-08-29", in: .year)
        field.type("20")
        field.press(.left)
        #expect(field.shown == "08/29/2026")
        #expect(field.part == .day)
    }

    @Test("the keyboard clicked into another part, or out of the field, drops digits the date did not take")
    func aClickElsewhereSettles() throws {
        var field = try Self.field("2026-08-29", in: .year)
        field.type("20")

        field.digits.keyboardMoved(to: .month)

        #expect(field.shown == "08/29/2026")

        // A part moved to by a click passes no slash: this one ends the month.
        field.part = .month
        field.type("/")
        #expect(field.part == .day)

        field.type("0")
        field.digits.keyboardMoved(to: nil)
        #expect(field.shown == "08/29/2026")
        #expect(!field.digits.isUnsettled(holding: field.date))
    }

    @Test("Backspace takes back the last digit typed and the date with it, and with nothing typed steps back a part")
    func backspaceTakesBack() throws {
        var month = try Self.field("2026-11-26")
        month.type("1")
        #expect(month.date.dayKey == "2026-01-26")
        month.press(.delete)
        #expect(month.date.dayKey == "2026-11-26")
        #expect(month.shown == "11/26/2026")
        #expect(month.part == .month)

        var year = try Self.field("2026-08-29", in: .year)
        year.type("202")
        year.press(.delete)
        #expect(year.shown == "08/29/20")
        year.press(.delete, .delete)
        #expect(year.shown == "08/29/2026")
        #expect(year.part == .year)
        year.press(.delete)
        #expect(year.part == .day)
        year.press(.delete, .delete)
        #expect(year.part == .month)
        #expect(year.date.dayKey == "2026-08-29")
    }
}
