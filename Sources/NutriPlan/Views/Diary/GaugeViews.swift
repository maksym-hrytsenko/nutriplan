import SwiftUI
import NutriPlanCore

/// Names, units and values of diary metrics for display.
enum MetricText {
    static func name(_ metric: Metric) -> String { L("nutriplan.metric.\(metric.rawValue)") }

    static func unit(_ metric: Metric) -> String {
        switch metric {
        case .kcal: L("nutriplan.unit.kcal")
        case .potassium, .calcium, .iron, .caffeine: L("nutriplan.unit.mg")
        case .vitaminD: L("nutriplan.unit.ug")
        case .fluid: L("nutriplan.unit.ml")
        case .ultraProcessed, .wholeFood: "%"
        default: L("nutriplan.unit.g")
        }
    }

    static func number(_ metric: Metric, _ value: Double) -> String {
        switch metric {
        case .fluid where value >= 1000: return L("nutriplan.unit.lValue", Format.number(value / 1000, maxFractionDigits: 2))
        case .kcal, .potassium, .calcium, .caffeine, .fluid, .fruitVeg, .ultraProcessed, .wholeFood: return Format.number(value.rounded(), maxFractionDigits: 0)
        default: return Format.number(value, maxFractionDigits: value < 10 ? 1 : 0)
        }
    }

    static func value(_ metric: Metric, _ value: Double?) -> String {
        guard let value else { return "—" }
        if metric == .fluid, value >= 1000 { return number(metric, value) }
        let unit = unit(metric)
        return unit == "%" ? number(metric, value) + " %" : number(metric, value) + " " + unit
    }

    /// "норма 62–150 г", "≤ 5 г", "≥ 25 г".
    static func reference(_ target: Target) -> String {
        let metric = target.metric
        switch (target.low, target.high) {
        case (let low?, let high?) where metric != .calcium && metric != .vitaminD:
            return L("nutriplan.gauge.range", number(metric, low), value(metric, high))
        case (let low?, _):
            return L("nutriplan.gauge.atLeast", value(metric, low))
        case (nil, let high?) where high == 0:
            return L("nutriplan.gauge.noSafeLevel")
        case (nil, let high?):
            return L("nutriplan.gauge.atMost", value(metric, high))
        default:
            return value(metric, target.reference)
        }
    }

    static func zone(_ zone: Zone) -> String { L("nutriplan.zone.\(zone.rawValue)") }
}

extension Zone {
    var color: Color {
        switch self {
        case .low: .orange
        case .normal: .green
        case .high: .red
        case .unknown: .secondary
        }
    }
}

/// A semicircular gauge: zones "too little / norm / too much" and a needle at the value.
struct SpeedometerView: View {
    var gauge: MetricGauge
    var lineWidth: CGFloat = 7

    var body: some View {
        Canvas { context, size in
            let radius = min(size.width / 2, size.height) - lineWidth / 2
            let center = CGPoint(x: size.width / 2, y: size.height - 1)
            let scale = Self.scale(gauge.target)
            for (from, to, color) in Self.segments(gauge.target, scale: scale) where to > from {
                var path = Path()
                path.addArc(center: center, radius: radius, startAngle: angle(from / scale), endAngle: angle(to / scale), clockwise: false)
                context.stroke(path, with: .color(color.opacity(0.55)), style: StrokeStyle(lineWidth: lineWidth, lineCap: .butt))
            }
            if let value = gauge.value {
                let fraction = min(1, max(0, value / scale))
                let a = angle(fraction).radians
                let tip = CGPoint(x: center.x + cos(a) * (radius - lineWidth), y: center.y + sin(a) * (radius - lineWidth))
                var needle = Path()
                needle.move(to: center)
                needle.addLine(to: tip)
                context.stroke(needle, with: .color(.primary), style: StrokeStyle(lineWidth: 2, lineCap: .round))
                context.fill(Path(ellipseIn: CGRect(x: center.x - 3, y: center.y - 3, width: 6, height: 6)), with: .color(.primary))
            }
        }
        .accessibilityElement()
        .accessibilityLabel(MetricText.name(gauge.metric))
        .accessibilityValue("\(MetricText.value(gauge.metric, gauge.value)), \(MetricText.zone(gauge.zone))")
    }

    /// 0 → left (180°), 1 → right (360°).
    private func angle(_ fraction: Double) -> Angle { .degrees(180 + 180 * fraction) }

    /// End of the scale: a bit past the upper reference so "too much" has room.
    static func scale(_ target: Target) -> Double {
        if let high = target.high, high == 0 { return 40 }   // alcohol: grams
        let top = max(target.high ?? 0, target.low ?? 0, target.reference)
        let factor = target.high != nil && target.low != nil ? 1.3 : 1.6
        return max(top * factor, 1)
    }

    static func segments(_ target: Target, scale: Double) -> [(Double, Double, Color)] {
        switch (target.low, target.high) {
        case (let low?, let high?): [(0, low, .orange), (low, high, .green), (high, scale, .red)]
        case (let low?, nil): [(0, low, .orange), (low, scale, .green)]
        case (nil, let high?) where high == 0: [(0, scale, .orange)]
        case (nil, let high?): [(0, high, .green), (high, scale, .red)]
        default: [(0, scale, .green)]
        }
    }
}

/// MetricGauge with its name, value and reference: a tile of the day details grid.
struct GaugeTile: View {
    var gauge: MetricGauge

    var body: some View {
        VStack(spacing: 2) {
            SpeedometerView(gauge: gauge, lineWidth: 6)
                .frame(height: 38)
            Text(MetricText.name(gauge.metric))
                .font(.caption2.weight(.medium))
                .lineLimit(1)
            Text(MetricText.value(gauge.metric, gauge.value) + (gauge.partial ? "*" : ""))
                .font(.caption.monospacedDigit().weight(.semibold))
                .foregroundStyle(gauge.zone == .unknown ? .secondary : gauge.zone.color)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            Text(MetricText.reference(gauge.target))
                .font(.system(size: 10))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
        .padding(.vertical, 4)
        .frame(maxWidth: .infinity)
    }
}

/// The day's quality index as a ring with the score.
struct IndexRing: View {
    var score: Int?
    var size: CGFloat = 54

    var body: some View {
        ZStack {
            Circle().stroke(Color.secondary.opacity(0.2), lineWidth: 6)
            if let score {
                Circle()
                    .trim(from: 0, to: CGFloat(score) / 100)
                    .stroke(Self.color(score), style: StrokeStyle(lineWidth: 6, lineCap: .round))
                    .rotationEffect(.degrees(-90))
            }
            VStack(spacing: 0) {
                Text(score.map(String.init) ?? "—")
                    .font(.system(size: size * 0.32, weight: .bold).monospacedDigit())
                Text(L("nutriplan.index.short")).font(.system(size: size * 0.15)).foregroundStyle(.secondary)
            }
        }
        .frame(width: size, height: size)
        .accessibilityElement()
        .accessibilityLabel(L("nutriplan.index.title"))
        .accessibilityValue(score.map { "\($0) / 100" } ?? "—")
    }

    static func color(_ score: Int) -> Color {
        score >= 75 ? .green : score >= 50 ? .yellow : .orange
    }
}

/// A small "accuracy" badge for diary items and records.
struct AccuracyBadge: View {
    var accuracy: Accuracy

    var body: some View {
        Label(L("nutriplan.accuracy.\(accuracy.rawValue)"), systemImage: symbol)
            .font(.system(size: 10, weight: .medium))
            .labelStyle(.titleAndIcon)
            .padding(.horizontal, 5)
            .padding(.vertical, 1)
            .background(Capsule().fill(Color.secondary.opacity(0.12)))
            .foregroundStyle(.secondary)
    }

    private var symbol: String {
        switch accuracy {
        case .label: "barcode"
        case .database: "books.vertical"
        case .recipe: "book"
        case .photo: "camera"
        case .text: "text.bubble"
        case .manual: "pencil"
        }
    }
}

/// "Довідкова оцінка, не медична порада" footer.
struct DisclaimerText: View {
    var body: some View {
        Text(L("nutriplan.diary.disclaimer"))
            .font(.caption2)
            .foregroundStyle(.secondary)
    }
}
