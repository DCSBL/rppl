import RpplCore
import SwiftUI

/// Sessions, distance and speed over the whole logbook, in one row right under the title of the Logbook and
/// Statistics tabs. No tile of its own, so the first card starts higher. A tap on a figure cycles what it shows
/// (quiet easter egg, no visual affordance); the choice is stored, so both tabs show the same.
struct SeasonTotals: View {
    @AppStorage(AppSettingsKey.speedTotal) private var speedTotal = SpeedTotal.max
    @AppStorage(AppSettingsKey.countTotal) private var countTotal = CountTotal.sessions
    @AppStorage(AppSettingsKey.distanceTotal) private var distanceTotal = DistanceTotal.distance

    let season: SeasonStats
    let isLoading: Bool

    var body: some View {
        let loading = isLoading
        let countLabel: LocalizedStringKey
        let countValue: Int
        switch countTotal {
        case .sessions:
            countLabel = "Sessions"
            countValue = season.sessionCount
        case .sets:
            countLabel = "Sets"
            countValue = season.totalSets
        case .laps:
            countLabel = "Laps"
            countValue = season.totalLaps
        }
        let sessionsValue = loading ? "-" : "\(countValue)"

        let distanceLabel: LocalizedStringKey
        let distanceValue: String
        switch distanceTotal {
        case .distance:
            distanceLabel = "Distance"
            distanceValue = DistanceFormat.kilometers(season.totalDistanceMeters, fixedFraction: 1)
        case .duration:
            distanceLabel = "Total time"
            distanceValue = DurationFormat.total(season.totalDuration, fractionDigits: 1)
        case .riding:
            distanceLabel = "Total riding time"
            distanceValue = DurationFormat.total(season.totalRidingDuration, fractionDigits: 1)
        }

        let speedLabel: LocalizedStringKey = speedTotal == .max ? "Maximum speed" : "Average speed"
        let speedShortLabel: LocalizedStringKey = speedTotal == .max ? "Max speed" : "Avg speed"
        let speed = speedTotal == .max ? season.topSpeedKmh : season.typicalSpeedKmh
        let speedValue = if let speed, speed > 0 { DistanceFormat.kilometersPerHour(speed) } else { "-" }

        return AdaptiveStack(rowAlignment: .top, spacing: 12) {
            totalMetric(value: sessionsValue, label: countLabel, id: "logbook-total-sessions") {
                countTotal = countTotal.cycled()
            }
            totalMetric(value: loading ? "-" : distanceValue, label: distanceLabel, id: "logbook-total-distance") {
                distanceTotal = distanceTotal.cycled()
            }
            totalMetric(value: loading ? "-" : speedValue, label: speedLabel, shortLabel: speedShortLabel, id: "logbook-total-speed") {
                speedTotal = speedTotal.cycled()
            }
        }
        .padding(.horizontal, LogbookLayout.titleInset)
        .sensoryFeedback(.selection, trigger: countTotal)
        .sensoryFeedback(.selection, trigger: speedTotal)
        .sensoryFeedback(.selection, trigger: distanceTotal)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text("Total"))
    }

    /// A tap on `action` cycles what the total shows.
    private func totalMetric(
        value: String,
        label: LocalizedStringKey,
        shortLabel: LocalizedStringKey? = nil,
        id: String,
        action: @escaping () -> Void
    ) -> some View {
        // Full label when it fits on one line, else the abbreviation. Never scaled, so the text size
        // stays the same when a tap swaps the metric.
        let content = VStack(alignment: .leading, spacing: 2) {
            MetricValue(value, size: .total)
            ViewThatFits(in: .horizontal) {
                if shortLabel != nil { Text(label).lineLimit(1) }
                Text(shortLabel ?? label).lineLimit(2)
            }
            .font(.subheadline)
            .multilineTextAlignment(.leading)
            .foregroundStyle(RpplDesign.secondaryText)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier(id)

        return Button(action: action) { content.contentShape(.rect) }
            .buttonStyle(.plain)
    }
}
