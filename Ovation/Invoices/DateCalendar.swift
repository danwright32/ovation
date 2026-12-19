// PRD 51u, 51v. The month a date panel keeps open beside its field.
//
// It holds no date of its own: the panel hands it the month to draw and the day
// picked, and hears a press. A day the client has a shoot booked carries a dot,
// and nothing on the calendar says what a dot means, which is the settled
// design's own decision.
import SwiftUI

struct DateCalendar: View {
    /// Seven columns of `column`.
    static let width: CGFloat = 224
    private static let column: CGFloat = 32
    private static let disc: CGFloat = 28

    let showing: CalendarMonth
    let picked: BusinessDate
    /// The day keys this client has a shoot booked on.
    let booked: Set<String>
    let pick: (BusinessDate) -> Void
    let show: (CalendarMonth) -> Void

    /// What a hosted test finds a day by.
    static func dayID(_ dayKey: String) -> String { "date-calendar-day-\(dayKey)" }
    /// What a hosted test finds a booked day's dot by.
    static func bookedID(_ dayKey: String) -> String { "date-calendar-booked-\(dayKey)" }

    var body: some View {
        let page = showing.page
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                step("\u{2039}", to: showing.previous, spoken: "Previous month")
                Spacer(minLength: 0)
                Text(showing.title)
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(OvationPalette.ink)
                Spacer(minLength: 0)
                step("\u{203A}", to: showing.next, spoken: "Next month")
            }
            .frame(height: 21)
            .padding(.bottom, 6)
            HStack(spacing: 0) {
                ForEach(Array(["S", "M", "T", "W", "T", "F", "S"].enumerated()), id: \.offset) { _, letter in
                    Text(letter)
                        .font(.system(size: 11))
                        .foregroundStyle(OvationPalette.quiet)
                        .frame(width: Self.column, height: 17)
                        .padding(.top, 2)
                        .padding(.bottom, 6)
                }
            }
            .accessibilityHidden(true)
            VStack(spacing: 2) {
                ForEach(0..<(page.count / 7), id: \.self) { week in
                    HStack(spacing: 0) {
                        ForEach(page[(week * 7)..<(week * 7 + 7)]) { day in
                            cell(day)
                        }
                    }
                }
            }
        }
        .frame(width: Self.width)
    }

    private func step(_ mark: String, to month: CalendarMonth?, spoken: String) -> some View {
        Button { if let month { show(month) } } label: {
            Text(mark)
                .font(.system(size: 17))
                .foregroundStyle(OvationPalette.soft)
                .padding(.horizontal, 8)
                .padding(.vertical, 2)
        }
        .buttonStyle(WholeTarget())
        .disabled(month == nil)
        .accessibilityLabel(spoken)
    }

    private func cell(_ day: CalendarMonth.Day) -> some View {
        let isPicked = day.date.dayKey == picked.dayKey
        let isBooked = booked.contains(day.date.dayKey)
        return Button { pick(day.date) } label: {
            Text("\(day.number)")
                .font(.system(size: 12.5, weight: isPicked ? .semibold : .regular, design: .monospaced))
                .foregroundStyle(isPicked ? OvationPalette.background
                                 : day.isInMonth ? OvationPalette.ink : OvationPalette.faint.opacity(0.55))
                .frame(width: Self.disc, height: Self.disc)
                .background { if isPicked { Circle().fill(OvationPalette.accent) } }
                .overlay(alignment: .bottom) {
                    if isBooked {
                        Circle()
                            .fill(isPicked ? OvationPalette.background : OvationPalette.soft)
                            .frame(width: 4, height: 4)
                            .offset(y: 1)
                            .accessibilityIdentifier(Self.bookedID(day.date.dayKey))
                    }
                }
                .frame(width: Self.column, height: Self.disc)
        }
        .buttonStyle(WholeTarget())
        // A day past either end of the years a date may fall in is drawn to fill
        // its week and cannot be picked.
        .disabled(CalendarMonth(holding: day.date) == nil)
        .accessibilityLabel(BusinessCalendar.shortDate(day.date) ?? "\(day.number)")
        .accessibilityValue(isBooked ? "A shoot is booked" : "")
        .accessibilityAddTraits(isPicked ? .isSelected : [])
        .accessibilityIdentifier(Self.dayID(day.date.dayKey))
    }
}
