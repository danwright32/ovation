import SwiftUI

struct LaunchDaySettingsView: View {

    let cutoff: LaunchCutoff
    @Binding var chosen: LaunchDay
    let outcome: String?
    let confirm: () -> Void

    @State private var digits = DateDigits()
    let inspection = Inspection<Self>()

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            VStack(alignment: .leading, spacing: 8) {
                Text("Launch day").typeFace(.bodyStrong)
                    .accessibilityAddTraits(.isHeader)
                Text(LaunchCutoff.whatTheDayDecides)
                    .typeFace(.small)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 12) {
                    DateDigitsField(spoken: "Launch day", date: day, digits: $digits,
                                    change: { day.wrappedValue = $0 })
                    Button(confirmTitle, action: press)
                        .disabled(chosen == cutoff.confirmed)
                }
                if chosen != cutoff.confirmed {
                    status
                }
            }
            if let outcome, chosen == cutoff.confirmed {
                Text(outcome).typeFace(.small).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
        .padding(24)
        .frame(maxWidth: .infinity, alignment: .leading)
        .ovationAppearance()
        .onReceive(inspection.notice) { inspection.visit(self, $0) }
    }

    /// "Confirm 8 Oct 2026", naming the day the press records, or "Confirmed"
    /// once that day is the stored one.
    private var confirmTitle: String {
        chosen == cutoff.confirmed ? "Confirmed" : "Confirm \(chosen.written)"
    }

    /// Where the day stands. Unconfirmed is drawn as a warning, because it stops
    /// something; the sentence says what, so colour is not the only carrier (L149).
    @ViewBuilder
    private var status: some View {
        let said = Self.status(for: cutoff)
        if cutoff.confirmed == nil {
            Label(said, systemImage: "exclamationmark.triangle.fill")
                .typeFace(.tiny)
                .foregroundStyle(.orange)
        } else {
            Text(said).typeFace(.tiny).foregroundStyle(.secondary)
        }
    }

    /// One sentence per state, because each needs something different (L11).
    static func status(for cutoff: LaunchCutoff) -> String {
        switch cutoff {
        case .confirmed(let day):
            return "Currently confirmed as \(day.written)."
        case .notConfirmed:
            return "Not confirmed yet, so nothing is drafted from the booking queue."
        case .unreadable:
            return "The saved day could not be read, so nothing is drafted from the "
                + "booking queue until it is confirmed again."
        }
    }

    private var day: Binding<BusinessDate> {
        Binding(get: { chosen.day }, set: { chosen = LaunchDay(containing: $0.instant) })
    }

    private func press() {
        if digits.isUnsettled(holding: chosen.day) {
            digits.settle()
            return
        }
        confirm()
    }
}

/// The pane Settings shows: the stored launch day, confirmed by a press.
struct LaunchDaySettingsPane: View {

    let setting: LaunchCutoffSetting
    @State private var chosen: LaunchDay
    @State private var outcome: String?

    init(setting: LaunchCutoffSetting, today: BusinessDate) {
        self.setting = setting
        _chosen = State(initialValue: Self.seed(for: setting.cutoff, today: today))
    }

    /// The day the control starts on: the confirmed day, or TODAY when there is
    /// none, never PRD 1d's placeholder. Every booking queued so far was committed
    /// after the placeholder and before launch, so a Confirm pressed on it would
    /// draft each of them a second time; today is the day Ovation is being set up
    /// to draft from (PRD 1d: "the launch moves the cutoff to that day").
    static func seed(for cutoff: LaunchCutoff, today: BusinessDate) -> LaunchDay {
        cutoff.confirmed ?? LaunchDay(containing: today.instant)
    }

    /// Records `day` and says what that means. Internal so its suite can press it
    /// exactly as the button does (L442).
    @discardableResult
    func confirm(_ day: LaunchDay) -> String {
        setting.confirm(day)
        return "Launch day confirmed as \(day.written)."
    }

    var body: some View {
        LaunchDaySettingsView(cutoff: setting.cutoff, chosen: $chosen, outcome: outcome,
                              confirm: { outcome = confirm(chosen) })
    }
}
