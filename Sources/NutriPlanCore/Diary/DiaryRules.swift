import Foundation

/// Sums of one day of the diary. Unknown values are not zeros: `missing` counts the items that
/// lack a nutrient, so gauges can say the data are incomplete.
public struct DayTotals: Hashable, Sendable {
    public var day: Date
    public var entryCount = 0
    public var foodEntryCount = 0
    public var itemCount = 0
    public var nutrients = Nutrients()
    public var missing: [Nutrient: Int] = [:]
    public var fruitVegGrams = 0.0
    /// Energy by NOVA group (key 0: unknown).
    public var kcalByNova: [Int: Double] = [:]
    /// Water (ml) logged that day in other apps of the hub (Tally's water habit), counted in `.fluid`.
    public var otherAppsFluid = 0.0

    public init(day: Date) {
        self.day = day
    }

    /// Value of a metric; nil when nothing in the day carries it.
    public func value(_ metric: Metric) -> Double? {
        switch metric {
        case .fruitVeg: return foodEntryCount > 0 ? fruitVegGrams : nil
        case .ultraProcessed: return novaShare { $0 == 4 }
        case .wholeFood: return novaShare { $0 == 1 }
        case .fluid where otherAppsFluid > 0:
            return (nutrients[.fluid] ?? 0) + otherAppsFluid
        case .fluid, .caffeine, .alcohol:
            // Known to be zero when the day has entries but nothing contains them.
            guard entryCount > 0, let nutrient = metric.nutrient else { return nil }
            return nutrients[nutrient] ?? 0
        default:
            guard let nutrient = metric.nutrient else { return nil }
            return nutrients[nutrient]
        }
    }

    /// Share of energy (%) among items with a known NOVA group.
    private func novaShare(_ include: (Int) -> Bool) -> Double? {
        let known = kcalByNova.filter { $0.key != 0 }
        let total = known.values.reduce(0, +)
        guard total > 0 else { return nil }
        return known.filter { include($0.key) }.values.reduce(0, +) / total * 100
    }

    /// The data for a metric miss some items.
    public func isPartial(_ metric: Metric) -> Bool {
        guard let nutrient = metric.nutrient else { return false }
        return (missing[nutrient] ?? 0) > 0
    }
}

public enum Zone: String, Sendable {
    case low, normal, high, unknown
}

/// One "speedometer": value, reference and zone.
public struct MetricGauge: Hashable, Sendable, Identifiable {
    public var metric: Metric
    public var value: Double?
    public var target: Target
    public var zone: Zone
    public var partial: Bool
    public var id: Metric { metric }
}

/// The day's quality index: up to 10 points per component, scaled to 0–100 over the components
/// that could be evaluated.
public struct QualityIndex: Hashable, Sendable {
    public struct Component: Hashable, Sendable, Identifiable {
        public var metric: Metric
        public var points: Double
        public var id: Metric { metric }
    }

    public var components: [Component]

    public var score: Int? {
        guard !components.isEmpty else { return nil }
        let total = components.reduce(0) { $0 + $1.points }
        return Int((total / Double(components.count * 10) * 100).rounded())
    }

    public static let maxComponents = DiaryRules.indexMetrics.count
}

/// A neutral, practical hint derived from the gauges (localized key + arguments).
public struct Suggestion: Hashable, Sendable, Identifiable {
    public var metric: Metric
    public var zone: Zone
    public var key: String { "nutriplan.tip.\(metric.rawValue).\(zone.rawValue)" }
    public var id: String { key }
    public var text: String { L(key) }
}

/// Diary calculations. Screens only display these results (CLAUDE.md: rules live in Core).
public enum DiaryRules {
    /// Sums of the day's records; `otherAppsFluid` is water logged in other apps of the hub,
    /// added to the day's drinks (and only to them).
    public static func totals(of entries: [DiaryEntry], day: Date, otherAppsFluid: Double = 0) -> DayTotals {
        var totals = DayTotals(day: day)
        totals.otherAppsFluid = max(otherAppsFluid, 0)
        let tracked = Nutrient.allCases.filter { $0 != .fluid && $0 != .caffeine && $0 != .alcohol }
        for entry in entries {
            totals.entryCount += 1
            if !entry.isDrink { totals.foodEntryCount += 1 }
            for item in entry.items {
                totals.itemCount += 1
                let n = item.nutrients
                totals.nutrients = totals.nutrients + n
                for nutrient in tracked where n[nutrient] == nil {
                    totals.missing[nutrient, default: 0] += 1
                }
                if item.fruitVeg { totals.fruitVegGrams += item.grams }
                if let kcal = n[.kcal], kcal > 0 {
                    totals.kcalByNova[item.nova ?? 0, default: 0] += kcal
                }
            }
        }
        return totals
    }

    public static func zone(_ value: Double?, _ target: Target) -> Zone {
        guard let value else { return .unknown }
        if let low = target.low, value < low { return .low }
        if let high = target.high, value > high + 1e-9 { return .high }
        return .normal
    }

    public static func gauges(_ totals: DayTotals, targets: [Metric: Target], metrics: [Metric] = Metric.main) -> [MetricGauge] {
        metrics.compactMap { metric in
            guard let target = targets[metric] else { return nil }
            let value = totals.value(metric)
            return MetricGauge(metric: metric, value: value, target: target, zone: zone(value, target), partial: totals.isPartial(metric))
        }
    }

    // MARK: Quality index

    static let indexMetrics: [Metric] = [.kcal, .protein, .saturatedFat, .sugars, .salt, .fiber, .fruitVeg, .ultraProcessed, .fluid, .alcohol]

    /// Components that need the whole day ("at least…"); while the day goes on only the limits count.
    static let wholeDayMetrics: Set<Metric> = [.kcal, .protein, .fiber, .fruitVeg, .fluid]

    /// 10 points for being within the reference, falling linearly to 0 at the given distance.
    /// `dayIsOver` false (today before the evening): only limits are judged, not what is still to come.
    public static func qualityIndex(_ totals: DayTotals, targets: [Metric: Target], dayIsOver: Bool = true) -> QualityIndex {
        guard totals.foodEntryCount > 0 else { return QualityIndex(components: []) }
        var components: [QualityIndex.Component] = []
        func add(_ metric: Metric, _ points: Double?) {
            guard let points, dayIsOver || !wholeDayMetrics.contains(metric) else { return }
            components.append(.init(metric: metric, points: min(10, max(0, points))))
        }
        func atLeast(_ metric: Metric) -> Double? {
            guard let value = totals.value(metric), let low = targets[metric]?.low, low > 0 else { return nil }
            return value / low * 10
        }
        func atMost(_ metric: Metric, zeroAt factor: Double) -> Double? {
            guard let value = totals.value(metric), let high = targets[metric]?.high, high > 0 else { return nil }
            if value <= high { return 10 }
            return 10 * (1 - (value - high) / (high * (factor - 1)))
        }
        if let value = totals.value(.kcal), let goal = targets[.kcal]?.reference, goal > 0 {
            let deviation = abs(value - goal) / goal
            add(.kcal, deviation <= 0.10 ? 10 : 10 * (1 - (deviation - 0.10) / 0.20))
        }
        add(.protein, atLeast(.protein))
        add(.saturatedFat, atMost(.saturatedFat, zeroAt: 2))
        if let value = totals.value(.sugars), let kcal = targets[.kcal]?.reference, kcal > 0 {
            let share = value * 4 / kcal * 100   // % of energy
            add(.sugars, share <= 5 ? 10 : share <= 10 ? 10 - (share - 5) * 0.6 : 7 * (1 - (share - 10) / 10))
        }
        add(.salt, atMost(.salt, zeroAt: 2))
        add(.fiber, atLeast(.fiber))
        add(.fruitVeg, atLeast(.fruitVeg))
        if let share = totals.value(.ultraProcessed) {
            add(.ultraProcessed, share <= 20 ? 10 : 10 * (1 - (share - 20) / 40))
        }
        add(.fluid, atLeast(.fluid))
        if let alcohol = totals.value(.alcohol) {
            add(.alcohol, 10 * (1 - alcohol / 30))
        }
        return QualityIndex(components: components)
    }

    /// Average of the days that have food entries.
    public static func averageScore(_ days: [DayTotals], targets: [Metric: Target]) -> Int? {
        let scores = days.compactMap { qualityIndex($0, targets: targets).score }
        guard !scores.isEmpty else { return nil }
        return Int((Double(scores.reduce(0, +)) / Double(scores.count)).rounded())
    }

    // MARK: Suggestions

    /// Up to `limit` hints, most important first. `dayIsOver` allows "too little" hints for energy.
    public static func suggestions(_ gauges: [MetricGauge], dayIsOver: Bool, limit: Int = 3) -> [Suggestion] {
        let order: [(Metric, Zone)] = [
            (.salt, .high), (.sugars, .high), (.fiber, .low), (.fruitVeg, .low), (.saturatedFat, .high),
            (.ultraProcessed, .high), (.protein, .low), (.fluid, .low), (.caffeine, .high), (.alcohol, .high),
            (.kcal, .high), (.kcal, .low),
        ]
        let byMetric = Dictionary(gauges.map { ($0.metric, $0) }, uniquingKeysWith: { first, _ in first })
        var result: [Suggestion] = []
        for (metric, zone) in order {
            guard let gauge = byMetric[metric], gauge.zone == zone else { continue }
            // "Too little" during the day is expected; say it only once the day is over.
            if zone == .low, !dayIsOver, metric != .fluid { continue }
            result.append(Suggestion(metric: metric, zone: zone))
            if result.count == limit { break }
        }
        return result
    }

    // MARK: Recipes

    /// Diary items for `portions` of a recipe with `servings` portions, from linked products
    /// (current data). Unlinked ingredients have no nutrients and are left out.
    public static func recipeItems(_ recipe: Recipe, products: [Int64: Product], portions: Double) -> [DiaryItem] {
        let factor = portions / max(recipe.servings, 0.01)
        return recipe.ingredients.compactMap { ingredient in
            guard let id = ingredient.productID, let product = products[id], let grams = product.grams(for: ingredient.quantity) else { return nil }
            var item = product.diaryItem(grams: grams * factor)
            item.source = .recipe
            item.name = ingredient.nameRaw
            return item
        }
    }

    /// Price of one portion from the linked products' package prices; nil when nothing is priced.
    public static func portionCost(_ recipe: Recipe, products: [Int64: Product]) -> Double? {
        var total = 0.0
        var any = false
        for ingredient in recipe.ingredients {
            guard let id = ingredient.productID, let product = products[id], let price = product.priceCZK, product.packageSize > 0 else { continue }
            total += price / product.packageSize * ingredient.quantity
            any = true
        }
        return any ? total / max(recipe.servings, 0.01) : nil
    }

    /// Energy of one portion, nil when no linked product has calories.
    public static func portionKcal(_ recipe: Recipe, products: [Int64: Product]) -> Double? {
        let items = recipeItems(recipe, products: products, portions: 1)
        let values = items.compactMap(\.kcal)
        return values.isEmpty ? nil : values.reduce(0, +)
    }
}

extension Product {
    /// Nutrients per 100 g known for the product (calories, macros and the extended values).
    public var per100: Nutrients {
        var n = Nutrients()
        n[.kcal] = caloriesPer100
        n[.protein] = proteinPer100
        n[.fat] = fatPer100
        n[.carbs] = carbsPer100
        n[.fiber] = fiberPer100
        n[.sugars] = sugarsPer100
        n[.saturatedFat] = saturatedFatPer100
        n[.salt] = saltPer100
        return n
    }

    /// The product as a diary item: label data, so accuracy "label".
    public func diaryItem(grams: Double) -> DiaryItem {
        DiaryItem(name: displayName, grams: grams, per100: per100, source: hasNutrition ? .label : .manual,
                  productID: id, barcode: barcode)
    }
}
