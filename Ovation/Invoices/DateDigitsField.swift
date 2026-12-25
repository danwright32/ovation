import SwiftUI

struct DateDigitsField: View {
    typealias PartsKey = DigitsField<DateDigits.Part>.PartsKey

    let spoken: String
    @Binding var date: BusinessDate
    @Binding var digits: DateDigits
    let change: (BusinessDate) -> Void

    static var stepUpID: String { DigitsField<DateDigits.Part>.stepUpID }
    static var stepDownID: String { DigitsField<DateDigits.Part>.stepDownID }

    var body: some View {
        DigitsField(spoken: spoken, mark: "/", stepsAtFirst: .day,
                    shows: { digits.shows($0, of: date) },
                    key: BusinessDate.key(for:),
                    press: press,
                    moved: { digits.keyboardMoved(to: $0) })
    }

    private func press(_ key: DigitsKey, in part: DateDigits.Part) -> DigitsMove<DateDigits.Part>? {
        let outcome = digits.press(key, in: part, holding: date)
        if outcome.value != date { change(outcome.value) }
        return outcome.moves
    }
}
