import RpplCore
import SwiftUI

/// Sessions, distance and speed over the whole logbook, in one small line right under the title of the Logbook and
/// Statistics tabs. No tile of its own, so the first card starts higher. A tap on a figure cycles what it shows
/// (quiet easter egg, no visual affordance); the choice is stored, so both tabs show the same.
struct SeasonTotals: View {
    @AppStorage(AppSettingsKey.speedTotal) private var speedTotal = SpeedTotal.max
    @AppStorage(AppSettingsKey.countTotal) private var countTotal = CountTotal.sessions
    @AppStorage(AppSettingsKey.distanceTotal) private var distanceTotal = DistanceTotal.distance

    let season: SeasonStats
    let isLoading: Bool
    /// See `LogbookLayout.titleInset`.
    let inset: CGFloat

    var body: some View {
        // Side by side when it fits on one line, else below each other. Never scaled, so the text size stays the
        // same when a tap swaps the metric.
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 14) { totals }
            VStack(alignment: .leading, spacing: 0) { totals }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, inset)
        .sensoryFeedback(.selection, trigger: countTotal)
        .sensoryFeedback(.selection, trigger: speedTotal)
        .sensoryFeedback(.selection, trigger: distanceTotal)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text("Total"))
    }

    @ViewBuilder
    private var totals: some View {
        total(count, id: "logbook-total-sessions") { countTotal = countTotal.cycled() }

        total(distance, suffix: distanceSuffix, label: distanceLabel, id: "logbook-total-distance") {
            distanceTotal = distanceTotal.cycled()
        }

        let speed = speedTotal == .max ? season.topSpeedKmh : season.typicalSpeedKmh
        total(
            speed.flatMap { $0 > 0 ? DistanceFormat.kilometersPerHour($0) : nil } ?? "-",
            suffix: speedTotal == .max ? "max" : "avg",
            label: speedTotal == .max ? "Maximum speed" : "Average speed",
            id: "logbook-total-speed"
        ) {
            speedTotal = speedTotal.cycled()
        }
    }

    private var count: String {
        switch countTotal {
        case .sessions: LogbookFormatting.sessionCount(season.sessionCount)
        case .sets: LogbookFormatting.setCount(season.totalSets)
        case .laps: LogbookFormatting.lapCount(season.totalLaps)
        }
    }

    private var distance: String {
        switch distanceTotal {
        case .distance: DistanceFormat.kilometers(season.totalDistanceMeters, fixedFraction: 1)
        case .duration: DurationFormat.total(season.totalDuration, fractionDigits: 1)
        case .riding: DurationFormat.total(season.totalRidingDuration, fractionDigits: 1)
        }
    }

    private var distanceSuffix: LocalizedStringResource? {
        switch distanceTotal {
        case .distance: nil
        case .duration: "total"
        case .riding: "riding"
        }
    }

    private var distanceLabel: LocalizedStringResource {
        switch distanceTotal {
        case .distance: "Distance"
        case .duration: "Total time"
        case .riding: "Total riding time"
        }
    }

    /// A bold number with its unit and `suffix` in smaller text; a tap on `action` cycles what it shows. `label` is
    /// the full name for VoiceOver, for a number whose unit does not name it.
    private func total(
        _ formatted: String,
        suffix: LocalizedStringResource? = nil,
        label: LocalizedStringResource? = nil,
        id: String,
        action: @escaping () -> Void
    ) -> some View {
        let shown = isLoading ? "-" : formatted
        let parts = MetricDisplay.split(shown)
        let small = [parts.unit, suffix.map { String(localized: $0) }].compactMap(\.self).joined(separator: " ")
        return Button(action: action) {
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(parts.value)
                    .font(.headline.monospacedDigit())
                    .foregroundStyle(Color.rpplText)
                if !small.isEmpty {
                    Text(small)
                        .font(.subheadline)
                        .foregroundStyle(RpplDesign.secondaryText)
                }
            }
            .lineLimit(1)
            .padding(.vertical, 8)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(verbatim: [shown, label.map { String(localized: $0) }].compactMap(\.self).joined(separator: ", ")))
        .accessibilityIdentifier(id)
    }
}
