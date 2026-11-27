import Foundation

/// Planning is always for a fixed week, regardless of how cookings fall on days (BOT_SPEC §5.3).
public let planningDays = 7

/// Allowed number of cookings of one dish per week ("✏️ Other number", BOT_SPEC §7.13).
public let timesRange = 1...99

/// Total of a shopping list: sum of known line totals, how many lines have a price.
public struct ShoppingTotals: Hashable, Sendable {
    public var total: Double
    public var knownPriceCount: Int
    public var lineCount: Int

    public init(lines: [Double?]) {
        total = lines.compactMap { $0 }.reduce(0, +)
        knownPriceCount = lines.filter { $0 != nil }.count
        lineCount = lines.count
    }

    /// Price per day of one order (never cumulative, BOT_SPEC §5.3).
    public var perDay: Double { lineCount == 0 ? 0 : total / Double(planningDays) }
    /// Some prices unknown: show "N of M lines with a known price" (BOT_SPEC §7.7).
    public var isPartial: Bool { knownPriceCount < lineCount }
}

/// Consolidation of a plan into a shopping list rounded up to whole packages (BOT_SPEC §5.1).
public enum ShoppingCalculator {
    /// Tolerance for floating point sums: 0.1 + 0.2 packages must not become an extra package.
    static let epsilon = 1e-9

    public static func consolidate(dishes: [PlannedDish], recipes: [Int64: Recipe], products: [Int64: Product]) -> [ShoppingItem] {
        var needed: [Int64: Double] = [:]
        var order: [Int64] = []
        for dish in dishes where dish.times > 0 {
            guard let recipe = recipes[dish.recipeID] else { continue }
            for ingredient in recipe.ingredients {
                // Unlinked ingredients have no package or price: they stay visible only in the recipe.
                guard let productID = ingredient.productID, products[productID] != nil else { continue }
                if needed[productID] == nil { order.append(productID) }
                needed[productID, default: 0] += ingredient.quantity * Double(dish.times)
            }
        }
        return order.compactMap { productID in
            guard let product = products[productID], product.packageSize > 0, let quantity = needed[productID] else { return nil }
            let packages = max(1, Int((quantity / product.packageSize - epsilon).rounded(.up)))
            let lineTotal = product.priceCZK.map { $0 * Double(packages) }
            return ShoppingItem(productID: productID, quantityNeeded: quantity, packageCount: packages,
                                quantityToBuy: Double(packages) * product.packageSize,
                                unitPriceSnapshot: product.priceCZK, lineTotalSnapshot: lineTotal)
        }
    }

    /// Adds a dish or replaces its number of cookings: a recipe appears at most once in a plan
    /// (BOT_SPEC §3.5, §7.12). `times` outside `timesRange` is rejected.
    public static func setTimes(_ times: Int, for recipeID: Int64, in dishes: [PlannedDish]) -> [PlannedDish]? {
        guard timesRange.contains(times) else { return nil }
        var result = dishes
        if let index = result.firstIndex(where: { $0.recipeID == recipeID }) {
            result[index].times = times
        } else {
            result.append(PlannedDish(recipeID: recipeID, times: times))
        }
        return result
    }

    /// Parses the "other number" text: a whole number in `timesRange`, else nil.
    public static func parseTimes(_ text: String) -> Int? {
        guard let value = Int(text.trimmingCharacters(in: .whitespacesAndNewlines)), timesRange.contains(value) else { return nil }
        return value
    }
}

/// Totals of calories and macros for the Analysis (BOT_SPEC §5.4).
public struct NutritionSummary: Hashable, Sendable {
    public var calories: Double = 0
    public var protein: Double = 0
    public var fat: Double = 0
    public var carbs: Double = 0
    /// Linked ingredient usages looked at.
    public var consideredCount = 0
    /// Linked ingredient usages skipped for missing nutrition or unit weight (BOT_SPEC §7.8).
    public var missingCount = 0
    public var orderCount = 0
    public var dishCount = 0
    /// Sum of cookings of all dishes.
    public var cookingCount = 0
    public var dates: [Date] = []

    public init() {}

    /// Days covered: one planning week per order.
    public var days: Int { orderCount * planningDays }

    public func perDay(_ value: Double) -> Double { days == 0 ? 0 : value / Double(days) }

    public var isIncomplete: Bool { missingCount > 0 }
}

public enum NutritionCalculator {
    /// Uses the CURRENT product data, not a snapshot (BOT_SPEC §3.6, §5.4).
    public static func aggregate(orders: [Order], recipes: [Int64: Recipe], products: [Int64: Product]) -> NutritionSummary {
        var summary = NutritionSummary()
        for order in orders {
            summary.orderCount += 1
            summary.dates.append(order.createdAt)
            for dish in order.dishes {
                summary.dishCount += 1
                summary.cookingCount += dish.times
                guard let recipe = recipes[dish.recipeID] else { continue }
                for ingredient in recipe.ingredients {
                    guard let productID = ingredient.productID, let product = products[productID] else { continue }
                    summary.consideredCount += 1
                    guard let grams = product.grams(for: ingredient.quantity),
                          let kcal = product.caloriesPer100, let protein = product.proteinPer100,
                          let fat = product.fatPer100, let carbs = product.carbsPer100 else {
                        summary.missingCount += 1
                        continue
                    }
                    let factor = grams / 100 * Double(dish.times)
                    summary.calories += kcal * factor
                    summary.protein += protein * factor
                    summary.fat += fat * factor
                    summary.carbs += carbs * factor
                }
            }
        }
        summary.dates.sort()
        return summary
    }
}
