import SwiftUI

struct TimeDigitsField: View {
    typealias PartsKey = DigitsField<TimeDigits.Part>.PartsKey

    let spoken: String
    let time: ClockTime?
    let startsFrom: ClockTime
    let reading: AnyObject?
    let change: (ClockTime) -> Void

    @State private var entry: TimeEntry
    let inspection = Inspection<Self>()

    init(spoken: String, time: ClockTime?, startsFrom: ClockTime, reading: AnyObject?,
         change: @escaping (ClockTime) -> Void) {
        self.spoken = spoken
        self.time = time
        self.startsFrom = startsFrom
        self.reading = reading
        self.change = change
        _entry = State(initialValue: TimeEntry(recorded: time, startsFrom: startsFrom))
    }

    private struct Read: Equatable {
        let reading: AnyObject?
        let time: ClockTime?
        let startsFrom: ClockTime

        static func == (lhs: Read, rhs: Read) -> Bool {
            lhs.reading === rhs.reading && lhs.time == rhs.time && lhs.startsFrom == rhs.startsFrom
        }
    }

    var body: some View {
        DigitsField(spoken: spoken, mark: ":", stepsAtFirst: .hour, keepsChangesUntilLeft: true,
                    shows: entry.shows,
                    key: ClockTime.key(for:),
                    press: { entry.press($0, in: $1) },
                    moved: { if let time = entry.keyboardMoved(to: $0) { change(time) } })
            .onChange(of: Read(reading: reading, time: time, startsFrom: startsFrom)) { _, now in
                entry.read(recorded: now.time, startsFrom: now.startsFrom)
            }
            .onReceive(inspection.notice) { inspection.visit(self, $0) }
    }
}
