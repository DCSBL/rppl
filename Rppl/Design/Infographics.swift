import SwiftUI
import RpplCore

/// Big number with a smaller, muted unit (`42,2` `km/h`), one line, shrinks before truncating.
/// At accessibility text sizes the unit moves under the number: one line shrunk to 60 % is unreadable there.
struct MetricValue: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.isOnPaintedSky) private var isOnPaintedSky
    enum Size {
        case hero
        case large
        /// Between `.medium` and `.large`: the logbook totals row.
        case total
        case medium
        case small

        var valueFont: Font {
            switch self {
            case .hero: .largeTitle.bold().monospacedDigit()
            case .large: .title.bold().monospacedDigit()
            case .total: .title2.bold().monospacedDigit() // replaced by a scaled 25 pt font in `MetricValue`
            case .medium: .title2.bold().monospacedDigit()
            case .small: .title3.bold().monospacedDigit()
            }
        }

        var unitFont: Font {
            switch self {
            case .hero: .title3.weight(.semibold)
            case .large: .headline
            case .total: .subheadline.weight(.semibold)
            case .medium: .subheadline.weight(.semibold)
            case .small: .footnote.weight(.semibold)
            }
        }
    }

    /// `.total` size: 25 pt at default size (between `.title2` 22 and `.title` 28), scales with Dynamic Type.
    @ScaledMetric(relativeTo: .title2) private var totalPointSize: CGFloat = 25
    private let parts: MetricDisplay.Parts
    private let size: Size
    private let caption: LocalizedStringKey?

    /// `formatted` comes from the Core formatters; the unit is split off when it is a plain suffix.
    /// `caption` names the value when the tile title no longer does (e.g. a shared "Sets & Laps" tile).
    init(_ formatted: String, size: Size = .large, caption: LocalizedStringKey? = nil) {
        self.parts = MetricDisplay.split(formatted)
        self.size = size
        self.caption = caption
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            if dynamicTypeSize.isAccessibilitySize {
                Text(parts.value)
                    .font(valueFont)
                    .foregroundStyle(valueColor)
                if let unit = parts.unit {
                    Text(unit)
                        .font(size.unitFont)
                        .foregroundStyle(unitColor)
                }
            } else {
                Text(attributed)
                    .foregroundStyle(valueColor)
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
            }
            if let caption {
                Text(caption)
                    .font(.caption2)
                    .foregroundStyle(unitColor)
            }
        }
    }

    private var valueColor: Color { isOnPaintedSky ? .white : Color.rpplText }
    private var unitColor: Color { isOnPaintedSky ? .white : RpplDesign.secondaryText }

    /// `.total` stops growing at 56 pt, where `.title2` ends at the largest accessibility size.
    private var valueFont: Font {
        size == .total ? .system(size: min(totalPointSize, 56), weight: .bold).monospacedDigit() : size.valueFont
    }

    private var attributed: AttributedString {
        var value = AttributedString(parts.value)
        value.font = valueFont
        guard let unit = parts.unit else { return value }
        var suffix = AttributedString("\u{00A0}" + unit)
        suffix.font = size.unitFont
        suffix.foregroundColor = unitColor
        return value + suffix
    }
}

/// Ring for a share of a whole (riding vs inactive). Use with a native `Gauge`:
/// `Gauge(value: fraction) { Text("Riding") } currentValueLabel: { Text("27%") }.gaugeStyle(.rpplRing(tint:))`
struct RingGaugeStyle: GaugeStyle {
    @Environment(\.colorSchemeContrast) private var contrast
    var tint: Color
    var lineWidth: CGFloat = 10

    func makeBody(configuration: Configuration) -> some View {
        ZStack {
            Circle()
                .stroke(tint.opacity(contrast == .increased ? 0.4 : 0.2), lineWidth: lineWidth)
            Circle()
                .trim(from: 0, to: configuration.value)
                .stroke(tint, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                .rotationEffect(.degrees(-90))
            configuration.currentValueLabel
                .font(.title3.bold().monospacedDigit())
                .foregroundStyle(Color.rpplText)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                .padding(lineWidth)
        }
        .padding(lineWidth / 2)
        .aspectRatio(1, contentMode: .fit)
    }
}

/// Horizontal bar for a value against a max (avg vs max speed, sets vs laps).
struct BarGaugeStyle: GaugeStyle {
    @Environment(\.colorSchemeContrast) private var contrast
    var tint: Color
    var height: CGFloat = 8
    /// Full-width track with a dot at the value instead of a filled bar.
    var dot = false

    func makeBody(configuration: Configuration) -> some View {
        Capsule()
            .fill(tint.opacity(contrast == .increased ? 0.4 : 0.2))
            .overlay(alignment: .leading) {
                GeometryReader { proxy in
                    if dot {
                        Circle()
                            .fill(tint)
                            .frame(width: height, height: height)
                            .offset(x: (proxy.size.width - height) * min(max(configuration.value, 0), 1))
                    } else if configuration.value > 0 {
                        Capsule()
                            .fill(tint)
                            .frame(width: max(height, proxy.size.width * configuration.value))
                    }
                }
            }
            .frame(height: height)
    }
}

extension GaugeStyle where Self == RingGaugeStyle {
    static func rpplRing(tint: Color, lineWidth: CGFloat = 10) -> RingGaugeStyle {
        RingGaugeStyle(tint: tint, lineWidth: lineWidth)
    }
}

extension GaugeStyle where Self == BarGaugeStyle {
    static func rpplBar(tint: Color, height: CGFloat = 8, dot: Bool = false) -> BarGaugeStyle {
        BarGaugeStyle(tint: tint, height: height, dot: dot)
    }
}

/// Horizontal timeline: one tinted segment per span (fractions of the whole, e.g. sets in a session).
/// Decorative: pair it with the count and times as text.
struct TimelineBar: View {
    @Environment(\.colorSchemeContrast) private var contrast
    let spans: [ClosedRange<Double>]
    var tint: Color
    var height: CGFloat = 14

    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Rectangle()
                    .fill(tint.opacity(contrast == .increased ? 0.35 : 0.15))
                ForEach(spans.indices, id: \.self) { index in
                    let span = spans[index]
                    Rectangle()
                        .fill(tint)
                        .frame(width: max(2, proxy.size.width * (span.upperBound - span.lowerBound)))
                        .offset(x: proxy.size.width * span.lowerBound)
                }
            }
        }
        .frame(height: height)
        .clipShape(.rect(cornerRadius: height / 3, style: .continuous))
        .accessibilityHidden(true)
    }
}

/// Compact metric: tinted symbol + value, optional caption underneath. One line that never wraps, except at
/// accessibility text sizes, where a value such as `NW · 12 km/h` is wider than a tile and wraps instead.
struct StatChip: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.isOnPaintedSky) private var isOnPaintedSky
    let metric: MetricKind
    let value: String
    var caption: LocalizedStringKey?

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 4) {
                MetricIcon(metric: metric)
                    .imageScale(.small)
                    .foregroundStyle(isOnPaintedSky ? .white : metric.tint)
                    .accessibilityHidden(true)
                Text(value)
                    .font(.subheadline.weight(.semibold))
                    .monospacedDigit()
                    .foregroundStyle(isOnPaintedSky ? .white : Color.rpplText)
                    .lineLimit(wraps ? nil : 1)
                    .minimumScaleFactor(wraps ? 1 : 0.75)
            }
            if let caption {
                Text(caption)
                    .font(.caption2)
                    .foregroundStyle(isOnPaintedSky ? .white : RpplDesign.secondaryText)
            }
        }
        .fixedSize(horizontal: !wraps, vertical: false)
        .accessibilityElement(children: .combine)
    }

    private var wraps: Bool { dynamicTypeSize.isAccessibilitySize }
}
