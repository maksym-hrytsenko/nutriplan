import Foundation

// Daily reference values for an adult, from official recommendations (docs/NUTRITION.md):
// EFSA Dietary Reference Values, WHO guidelines, Mifflin–St Jeor for resting energy.
// A reference estimate for a healthy adult, not medical advice.

public enum Sex: String, Codable, CaseIterable, Sendable { case female, male }

/// Physical activity level (EFSA PAL values).
public enum Activity: String, Codable, CaseIterable, Sendable {
    case sedentary, light, moderate, active

    public var pal: Double {
        switch self {
        case .sedentary: 1.4
        case .light: 1.6
        case .moderate: 1.8
        case .active: 2.0
        }
    }
}

public enum Goal: String, Codable, CaseIterable, Sendable { case lose, maintain, gain }

/// The user's parameters; kept on the device only (never sent to the AI).
public struct NutritionProfile: Codable, Hashable, Sendable {
    public var sex: Sex
    public var birthYear: Int
    public var heightCm: Double
    public var weightKg: Double
    public var activity: Activity
    public var goal: Goal
    /// Drinks per day in ml; nil = EFSA-based default.
    public var fluidTargetMl: Double?
    /// The user has filled the profile in (otherwise targets are generic and say so).
    public var isSet: Bool

    public init(sex: Sex = .female, birthYear: Int = 1990, heightCm: Double = 170, weightKg: Double = 70,
                activity: Activity = .light, goal: Goal = .maintain, fluidTargetMl: Double? = nil, isSet: Bool = false) {
        self.sex = sex
        self.birthYear = birthYear
        self.heightCm = heightCm
        self.weightKg = weightKg
        self.activity = activity
        self.goal = goal
        self.fluidTargetMl = fluidTargetMl
        self.isSet = isSet
    }

    public func age(on date: Date = Date(), calendar: Calendar = .current) -> Int {
        max(0, calendar.component(.year, from: date) - birthYear)
    }

    /// Resting energy, Mifflin–St Jeor (kcal/day).
    public func restingEnergy(on date: Date = Date()) -> Double {
        let base = 10 * weightKg + 6.25 * heightCm - 5 * Double(age(on: date))
        return base + (sex == .male ? 5 : -161)
    }
}

/// What the gauges and the index look at: nutrients plus food-quality measures.
public enum Metric: String, CaseIterable, Codable, Sendable {
    case kcal, protein, fat, saturatedFat, transFat, carbs, sugars, fiber, salt
    case fluid, caffeine, alcohol
    case potassium, calcium, iron, vitaminD
    /// Grams of fruit and vegetables.
    case fruitVeg
    /// Share of energy from ultra-processed foods (NOVA 4), %.
    case ultraProcessed
    /// Share of energy from unprocessed or minimally processed foods (NOVA 1), %.
    case wholeFood

    /// The nutrient behind the metric, if any. Sugars use free (added) sugars, as WHO does.
    public var nutrient: Nutrient? {
        switch self {
        case .kcal: .kcal
        case .protein: .protein
        case .fat: .fat
        case .saturatedFat: .saturatedFat
        case .transFat: .transFat
        case .carbs: .carbs
        case .sugars: .addedSugars
        case .fiber: .fiber
        case .salt: .salt
        case .fluid: .fluid
        case .caffeine: .caffeine
        case .alcohol: .alcohol
        case .potassium: .potassium
        case .calcium: .calcium
        case .iron: .iron
        case .vitaminD: .vitaminD
        case .fruitVeg, .ultraProcessed, .wholeFood: nil
        }
    }

    /// The main gauges, in display order; minerals and vitamin D are in the details.
    public static let main: [Metric] = [.kcal, .protein, .fat, .carbs, .saturatedFat, .sugars, .fiber, .salt,
                                        .fluid, .fruitVeg, .ultraProcessed, .caffeine, .alcohol]
    public static let micro: [Metric] = [.potassium, .calcium, .iron, .vitaminD, .transFat, .wholeFood]
}

/// A daily reference: below `low` is "too little", above `high` is "too much".
public struct Target: Hashable, Sendable {
    public var metric: Metric
    public var low: Double?
    public var high: Double?
    /// The figure shown as "norm" (a minimum, a maximum or the middle of a range).
    public var reference: Double
    /// Where the value comes from: "EFSA", "WHO", "app" (the app's own guide, not an official norm).
    public var source: String

    public init(metric: Metric, low: Double? = nil, high: Double? = nil, reference: Double, source: String) {
        self.metric = metric
        self.low = low
        self.high = high
        self.reference = reference
        self.source = source
    }
}

public enum Targets {
    /// Never aim below these, whatever the goal (common clinical floor for unsupervised diets).
    public static func minimumKcal(_ sex: Sex) -> Double { sex == .female ? 1200 : 1500 }
    /// Largest deficit/surplus the app suggests.
    public static let maxDeficit = 500.0
    public static let maxSurplus = 300.0

    /// Energy need (resting energy × activity) and the daily goal for the chosen aim.
    public static func energy(_ profile: NutritionProfile, on date: Date = Date()) -> (need: Double, goal: Double) {
        let resting = profile.restingEnergy(on: date)
        let need = resting * profile.activity.pal
        let floor = max(minimumKcal(profile.sex), resting)
        let goal: Double
        switch profile.goal {
        case .maintain: goal = need
        case .lose: goal = max(floor, need - min(maxDeficit, need * 0.15))
        case .gain: goal = need + min(maxSurplus, need * 0.10)
        }
        return (need, max(goal, minimumKcal(profile.sex)))
    }

    /// Default drinks per day: EFSA adequate total water (2.0 l women, 2.5 l men), about 80 % of it from drinks.
    public static func fluid(_ profile: NutritionProfile) -> Double {
        profile.fluidTargetMl ?? (profile.sex == .female ? 1600 : 2000)
    }

    public static func all(_ profile: NutritionProfile, on date: Date = Date()) -> [Metric: Target] {
        let kcal = energy(profile, on: date).goal
        let age = profile.age(on: date)
        let w = profile.weightKg
        var t: [Metric: Target] = [:]
        func add(_ metric: Metric, low: Double? = nil, high: Double? = nil, reference: Double, _ source: String) {
            t[metric] = Target(metric: metric, low: low, high: high, reference: reference, source: source)
        }
        add(.kcal, low: kcal * 0.9, high: kcal * 1.1, reference: kcal, "Mifflin–St Jeor × PAL")
        add(.protein, low: 0.83 * w, high: 2.0 * w, reference: 0.83 * w, "EFSA")          // PRI 0.83 g/kg; up to 2× PRI is safe
        add(.fat, low: kcal * 0.20 / 9, high: kcal * 0.35 / 9, reference: kcal * 0.30 / 9, "EFSA")   // 20–35 % of energy
        add(.carbs, low: kcal * 0.45 / 4, high: kcal * 0.60 / 4, reference: kcal * 0.50 / 4, "EFSA") // 45–60 % of energy
        add(.saturatedFat, high: kcal * 0.10 / 9, reference: kcal * 0.10 / 9, "WHO")      // < 10 % of energy
        add(.transFat, high: kcal * 0.01 / 9, reference: kcal * 0.01 / 9, "WHO")          // < 1 % of energy
        add(.sugars, high: kcal * 0.10 / 4, reference: kcal * 0.05 / 4, "WHO")            // free sugars < 10 %, ideally < 5 %
        add(.fiber, low: 25, reference: 25, "EFSA")                                       // AI 25 g/day; WHO ≥ 25 g
        add(.salt, high: 5, reference: 5, "WHO")                                          // < 5 g salt (2 g sodium)
        add(.fluid, low: fluid(profile) * 0.8, reference: fluid(profile), "EFSA")
        add(.caffeine, high: 400, reference: 400, "EFSA")                                 // safe for adults ≤ 400 mg/day
        add(.alcohol, high: 0, reference: 0, "WHO")                                       // no safe level
        add(.potassium, low: 3500, reference: 3500, "EFSA")                               // AI 3500 mg
        let calcium = age < 25 ? 1000.0 : 950.0
        add(.calcium, low: calcium, high: 2500, reference: calcium, "EFSA")               // PRI; UL 2500 mg
        let iron = profile.sex == .female && age < 50 ? 16.0 : 11.0
        add(.iron, low: iron, reference: iron, "EFSA")                                    // PRI
        add(.vitaminD, low: 15, high: 100, reference: 15, "EFSA")                         // AI 15 µg; UL 100 µg
        add(.fruitVeg, low: 400, reference: 400, "WHO")                                   // ≥ 400 g
        add(.ultraProcessed, high: 20, reference: 20, "app")                              // app guide, no official norm
        add(.wholeFood, low: 50, reference: 50, "app")
        return t
    }
}
