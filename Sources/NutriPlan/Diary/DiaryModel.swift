import Foundation
import Observation
import PocketKit
import NutriPlanCore
import NutriPlanStorage

/// Keys of the food diary in `context.defaults`.
enum DiaryKey {
    static let profile = "nutritionProfile"
    static let aiMode = "foodAIMode"
    static let dailyLimit = "foodAIDailyLimit"
    static let mockAI = "foodAIMock"
    static let cupSizes = "drinkSizes"
    static let waterReminders = "waterReminders"
}

/// How the diary uses AI for photos and descriptions.
enum FoodAIMode: String, CaseIterable {
    /// Haiku first; the main model only when the answer is uncertain or on request.
    case economy
    /// Always the main model from the AI settings.
    case main
}

/// A meal on its way from a photo or a description to the diary.
enum EstimationState: Equatable {
    case processing(photo: Bool, refining: Bool)
    case review(EstimateDraft)
    case failed(String)
}

struct EstimateDraft: Equatable {
    var estimate: FoodEstimate
    var photoJPEG: Data?
    var note: String?
    var source: Accuracy
    /// Model that answered; nil for on-device parsing.
    var model: ClaudeModel?
    var fromCache: Bool
    var costUSD: Double
}

/// State and actions of the food diary (the "Food" tab). Records live in SQLite and are read by
/// day; calculations are in `DiaryRules` (Core).
@MainActor
@Observable
final class DiaryModel {
    @ObservationIgnored weak var app: AppModel?
    private var store: NutriStore? { app?.store }
    private var defaults: UserDefaults { app?.defaults ?? .standard }

    /// The day on screen (start of day).
    var day: Date = Calendar.current.startOfDay(for: Date())
    private(set) var entries: [DiaryEntry] = []
    /// Water (ml) logged on `day` in other apps of the hub (Tally), shared via `context.measures`.
    private(set) var otherAppsFluid = 0.0
    private(set) var revision = 0
    var estimation: EstimationState?
    /// The "add food" sheet (also opened by the route `diary/add`).
    var showAddFood = false
    private(set) var profile = NutritionProfile()
    @ObservationIgnored private var refineInput: (photo: Data?, text: String?)?
    /// The user's own foods ("Мої продукти"): matched before the bundled base.
    private(set) var userFoods: [UserFood] = []
    /// Foods learned by the last description (shown under its review).
    private(set) var lastLearned: [String] = []

    func attach(_ app: AppModel) {
        self.app = app
        loadProfile()
        reload()
        reloadUserFoods()
        publishWater(daysBack: 13)
        app.context.measures.onOthersChange { [weak self] measure in
            guard measure == .waterML, let self else { return }
            self.otherAppsFluid = self.othersFluid(on: self.day)
            self.revision += 1
            Task { await self.updateWaterReminder() }
        }
    }

    // MARK: Water shared with other apps

    private var measures: ModuleMeasures? { app?.context.measures }

    func othersFluid(on day: Date) -> Double {
        measures?.others(.waterML, day: SharedMeasure.dayKey(day)) ?? 0
    }

    /// Publishes this app's own drinks of `day` (without the other apps' water) for the hub.
    private func publishWater(on day: Date, entries: [DiaryEntry]) {
        let own = DiaryRules.totals(of: entries, day: day).nutrients[.fluid] ?? 0
        measures?.setOwn(own, for: .waterML, day: SharedMeasure.dayKey(day))
    }

    /// Re-publishes the last days, e.g. on the first launch with the shared water.
    func publishWater(daysBack: Int) {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: Date())
        guard let start = calendar.date(byAdding: .day, value: -daysBack, to: today),
              let list = try? store?.diaryEntries(from: start, to: today) else { return }
        let byDay = Dictionary(grouping: list) { calendar.startOfDay(for: $0.eatenAt) }
        var current = start
        while current <= today {
            publishWater(on: current, entries: byDay[current] ?? [])
            guard let next = calendar.date(byAdding: .day, value: 1, to: current) else { break }
            current = next
        }
    }

    // MARK: The user's own foods

    func reloadUserFoods() {
        userFoods = (try? store?.userFoods()) ?? []
    }

    func save(_ food: UserFood) {
        var value = food
        value.name = value.name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.name.isEmpty else { return }
        value.updatedAt = Date()
        _ = try? store?.save(value)
        reloadUserFoods()
    }

    func delete(_ food: UserFood) {
        try? store?.deleteUserFood(id: food.id)
        reloadUserFoods()
    }

    // MARK: Loading

    func reload() {
        if let list = try? store?.diaryEntries(from: day, to: day) {
            entries = list
            publishWater(on: day, entries: list)
        } else {
            entries = []
        }
        otherAppsFluid = othersFluid(on: day)
        revision += 1
    }

    func select(day: Date) {
        self.day = Calendar.current.startOfDay(for: day)
        reload()
    }

    func shiftDay(_ days: Int) {
        guard let next = Calendar.current.date(byAdding: .day, value: days, to: day) else { return }
        select(day: next)
    }

    var isToday: Bool { Calendar.current.isDateInToday(day) }

    /// Days from `start` to `end` with their totals (days without records included).
    func totals(from start: Date, to end: Date) -> [DayTotals] {
        let calendar = Calendar.current
        let entries = (try? store?.diaryEntries(from: start, to: end)) ?? []
        let byDay = Dictionary(grouping: entries) { calendar.startOfDay(for: $0.eatenAt) }
        var result: [DayTotals] = []
        var current = calendar.startOfDay(for: start)
        let last = calendar.startOfDay(for: end)
        while current <= last {
            result.append(DiaryRules.totals(of: byDay[current] ?? [], day: current, otherAppsFluid: othersFluid(on: current)))
            guard let next = calendar.date(byAdding: .day, value: 1, to: current) else { break }
            current = next
        }
        return result
    }

    var dayTotals: DayTotals { DiaryRules.totals(of: entries, day: day, otherAppsFluid: otherAppsFluid) }
    var targets: [Metric: Target] { Targets.all(profile, on: day) }
    var gauges: [MetricGauge] { DiaryRules.gauges(dayTotals, targets: targets) }
    var index: QualityIndex { DiaryRules.qualityIndex(dayTotals, targets: targets, dayIsOver: dayIsOver) }

    /// Whether a given day is complete for the index (past days, or today in the evening).
    func isOver(_ day: Date) -> Bool {
        !Calendar.current.isDateInToday(day) || Calendar.current.component(.hour, from: Date()) >= 20
    }

    /// A past day, or today after 20:00: "too little" hints make sense.
    var dayIsOver: Bool {
        !isToday || Calendar.current.component(.hour, from: Date()) >= 20
    }

    var suggestions: [Suggestion] { DiaryRules.suggestions(gauges, dayIsOver: dayIsOver) }

    /// Today's hints for the week planner (empty when nothing is logged today).
    func todaySuggestions() -> [Suggestion] {
        let today = Calendar.current.startOfDay(for: Date())
        let list = (try? store?.diaryEntries(from: today, to: today)) ?? []
        guard list.contains(where: { !$0.isDrink }) else { return [] }
        let totals = DiaryRules.totals(of: list, day: today)
        let gauges = DiaryRules.gauges(totals, targets: Targets.all(profile))
        return DiaryRules.suggestions(gauges, dayIsOver: false, limit: 2).filter { $0.zone == .high }
    }

    // MARK: Profile and settings

    private func loadProfile() {
        if let data = defaults.data(forKey: DiaryKey.profile), let saved = try? JSONDecoder().decode(NutritionProfile.self, from: data) {
            profile = saved
        }
    }

    func saveProfile(_ profile: NutritionProfile) {
        var value = profile
        value.isSet = true
        self.profile = value
        defaults.set(try? JSONEncoder().encode(value), forKey: DiaryKey.profile)
        revision += 1
    }

    var aiMode: FoodAIMode {
        get { FoodAIMode(rawValue: defaults.string(forKey: DiaryKey.aiMode) ?? "") ?? .economy }
        set { defaults.set(newValue.rawValue, forKey: DiaryKey.aiMode); revision += 1 }
    }

    var dailyLimit: Int {
        get { defaults.object(forKey: DiaryKey.dailyLimit) as? Int ?? 20 }
        set { defaults.set(max(1, newValue), forKey: DiaryKey.dailyLimit); revision += 1 }
    }

    var mockAI: Bool {
        get { defaults.bool(forKey: DiaryKey.mockAI) }
        set { defaults.set(newValue, forKey: DiaryKey.mockAI); revision += 1 }
    }

    var waterReminders: Bool {
        get { defaults.bool(forKey: DiaryKey.waterReminders) }
        set { defaults.set(newValue, forKey: DiaryKey.waterReminders); revision += 1; Task { await updateWaterReminder() } }
    }

    /// Quick drink sizes in ml (Settings, comma-separated).
    var drinkSizes: [Double] {
        get {
            let values = (defaults.string(forKey: DiaryKey.cupSizes) ?? "").split(separator: ",")
                .compactMap { Format.parseDecimal(String($0)) }.filter { $0 > 0 && $0 <= 3000 }
            return values.isEmpty ? [250, 330, 500] : Array(values.prefix(5))
        }
        set { defaults.set(newValue.map { Format.editable($0) }.joined(separator: ", "), forKey: DiaryKey.cupSizes); revision += 1 }
    }

    /// AI can be used for photos and descriptions right now.
    var aiReady: Bool { mockAI || (app?.aiAvailable ?? false) }

    var mainModel: ClaudeModel { ClaudeModel(rawValue: app?.claudeModel ?? "") ?? .default }

    func usage(since start: Date) -> NutriStore.AIUsage {
        (try? store?.aiUsage(since: start)) ?? .init(requests: 0, costUSD: 0)
    }

    var requestsToday: Int { usage(since: Calendar.current.startOfDay(for: Date())).requests }

    // MARK: Writing

    /// Time for a new record: now on today, noon on another day.
    var newEntryDate: Date {
        if isToday { return Date() }
        return Calendar.current.date(bySettingHour: 12, minute: 0, second: 0, of: day) ?? day
    }

    @discardableResult
    func save(_ entry: DiaryEntry) -> Int64? {
        guard let store else { return nil }
        do {
            let id = try store.save(entry)
            reload()
            if entry.isDrink { Task { await updateWaterReminder() } }
            return id
        } catch {
            app?.alert = error.localizedDescription
            return nil
        }
    }

    func delete(_ entry: DiaryEntry) {
        try? store?.deleteDiaryEntry(id: entry.id)
        if let photo = entry.photo { try? FileManager.default.removeItem(at: photoURL(photo)) }
        reload()
    }

    func toggleFavorite(_ entry: DiaryEntry) {
        try? store?.setFavorite(diaryEntryID: entry.id, !entry.favorite)
        reload()
    }

    func logDrink(_ food: BaseFood, ml: Double) {
        let entry = DiaryEntry(eatenAt: newEntryDate, meal: .drinks, title: food.name, items: [food.item(grams: ml)])
        save(entry)
        app?.toast = L("nutriplan.diary.drinkAdded", food.name, Format.number(ml))
    }

    /// `portions` of a recipe (its servings from the recipe card).
    func logRecipe(_ recipe: Recipe, portions: Double, meal: Meal) -> Bool {
        guard let app else { return false }
        let items = DiaryRules.recipeItems(recipe, products: app.library.productsByID, portions: portions)
        let title = portions == 1 ? recipe.title : "\(recipe.title) ×\(Format.number(portions))"
        save(DiaryEntry(eatenAt: newEntryDate, meal: meal, title: title, items: items, recipeID: recipe.id))
        return !items.isEmpty
    }

    func repeatEntry(_ entry: DiaryEntry) {
        let date = newEntryDate
        save(entry.repeated(at: date, meal: Meal.suggested(for: date)))
    }

    /// Copies the previous day's records into the day on screen, at the same times.
    func repeatPreviousDay() -> Int {
        let calendar = Calendar.current
        guard let previous = calendar.date(byAdding: .day, value: -1, to: day),
              let list = try? store?.diaryEntries(from: previous, to: previous), !list.isEmpty else { return 0 }
        for entry in list {
            let date = calendar.date(byAdding: .day, value: 1, to: entry.eatenAt) ?? newEntryDate
            _ = try? store?.save(entry.repeated(at: date))
        }
        reload()
        return list.count
    }

    var recentEntries: [DiaryEntry] { (try? store?.recentDiaryEntries(limit: 25)) ?? [] }
    var favoriteEntries: [DiaryEntry] { (try? store?.favoriteDiaryEntries()) ?? [] }

    // MARK: Photos

    var photoDirectory: URL? { app?.context.storageDirectory.appendingPathComponent("DiaryPhotos", isDirectory: true) }

    func photoURL(_ name: String) -> URL {
        (photoDirectory ?? FileManager.default.temporaryDirectory).appendingPathComponent(name)
    }

    /// Saves a meal photo next to the database (never in backups or requests other than the estimate).
    func storePhoto(_ jpeg: Data) -> String? {
        guard let directory = photoDirectory else { return nil }
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let name = UUID().uuidString + ".jpg"
        do {
            try jpeg.write(to: directory.appendingPathComponent(name), options: .atomic)
            return name
        } catch {
            return nil
        }
    }

    // MARK: Estimation

    /// Photo and/or description → variants to review. With the AI on, a description goes to it whole
    /// and the model gives every component's nutrients itself (cache, then the cheap model, the main
    /// one only when needed). Without the AI it is parsed on the device (own foods, the base, brands
    /// in Open Food Facts). A photo always goes to the AI.
    func estimate(photo: Data?, text: String?) {
        let note = text?.trimmingCharacters(in: .whitespacesAndNewlines)
        let jpeg = photo.flatMap { ImageTools.preparedJPEG($0, maxSide: CGFloat(FoodAI.photoMaxSide)) }
        if photo != nil, jpeg == nil {
            estimation = .failed(L("nutriplan.recognize.badImage"))
            return
        }
        guard let jpeg else {
            guard let note, !note.isEmpty else {
                estimation = .failed(L("nutriplan.diary.nothingFound"))
                return
            }
            if aiReady { askAI(jpeg: nil, note: note) } else { onDevice(note) }
            return
        }
        guard aiReady else {
            estimation = .failed(L("nutriplan.diary.aiOffPhoto"))
            return
        }
        askAI(jpeg: jpeg, note: note)
    }

    /// The whole description to the AI at once (variants, portions it reads from the wording).
    func estimateWithAI(text: String) {
        guard aiReady else { return }
        askAI(jpeg: nil, note: text.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    private func askAI(jpeg: Data?, note: String?) {
        let source: Accuracy = jpeg == nil ? .text : .photo
        let first = aiMode == .economy ? FoodAI.fastModel : mainModel
        refineInput = (jpeg, note)
        estimation = .processing(photo: jpeg != nil, refining: false)
        Task { await run(jpeg: jpeg, note: note, model: first, source: source, allowEscalation: aiMode == .economy) }
    }

    /// The main model can still be asked about this answer.
    func canRefine(_ draft: EstimateDraft) -> Bool {
        guard let model = draft.model else { return false }
        return model != mainModel
    }

    /// Asks the main model for a better answer to the same input.
    func refine() {
        guard let input = refineInput, case .review(let draft) = estimation else { return }
        estimation = .processing(photo: input.photo != nil, refining: true)
        Task { await run(jpeg: input.photo, note: input.text, model: mainModel, source: draft.source, allowEscalation: false) }
    }

    /// Without AI: the food base on the device; parts it does not know (often brands, "Tatranky",
    /// "Kinder Bueno") are looked up in Open Food Facts, at most 5 per description (its search
    /// allows about 10 a minute; answers are cached).
    private func onDevice(_ note: String) {
        let parsed = FoodTextParser.parseDetailed(note, userFoods: userFoods.map(\.baseFood))
        guard !parsed.items.isEmpty else {
            estimation = .failed(L("nutriplan.diary.nothingFound"))
            return
        }
        guard !parsed.unknown.isEmpty else {
            showOnDevice(note, items: parsed.items)
            return
        }
        estimation = .processing(photo: false, refining: false)
        lastLearned = []
        Task {
            var items = parsed.items
            // Replaced from the last part back, so earlier indices stay valid.
            for part in parsed.unknown.prefix(6).reversed() {
                let range = part.index..<(part.index + part.span)
                if let found = await lookUp(part) {
                    items.replaceSubrange(range, with: [found])
                } else {
                    items.replaceSubrange(range, with: items[range].map { FoodTextParser.approximate($0, drink: part.liquid) })
                }
            }
            // Nothing found online: still an approximate value, never an item without nutrients.
            items = items.map { FoodTextParser.approximate($0) }
            guard estimation != nil else { return } // cancelled meanwhile
            showOnDevice(note, items: items)
        }
    }

    /// A part nothing knew (the AI is off here): a brand in Open Food Facts. What is found is saved
    /// to the user's foods, so the next description knows it.
    private func lookUp(_ part: FoodTextParser.UnknownPart) async -> DiaryItem? {
        guard part.brand else { return nil }
        var product: DiaryItem?
        if let hint = part.hint { product = await searchProducts(part.query + " " + hint).first }
        if product == nil { product = await searchProducts(part.query).first }
        guard let product else { return nil }
        learn(part, per100: product.per100, portion: product.grams <= 250 ? product.grams : 100, drink: product.drink, origin: .online)
        return FoodTextParser.resolve(part, with: product)
    }

    private func learn(_ part: FoodTextParser.UnknownPart, per100: Nutrients, portion: Double, drink: Bool, origin: UserFood.Origin) {
        let words = part.name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !words.isEmpty, per100[.kcal] != nil else { return }
        let name = words.prefix(1).uppercased() + words.dropFirst()
        save(UserFood(name: name, per100: per100, portionGrams: max(1, portion.rounded()), drink: drink, origin: origin))
        lastLearned.append(name)
    }

    /// Products by name or brand from Open Food Facts (cached per query; empty offline).
    func searchProducts(_ query: String) async -> [DiaryItem] {
        let terms = query.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        guard terms.count >= 2 else { return [] }
        let key = "offs:" + terms
        if let cached = try? store?.cachedAnswer(key: key) {
            return OpenFoodFacts.parseSearch(Data(cached.answer.utf8))
        }
        guard let data = try? await OpenFoodFactsClient.search(query: terms) else { return [] }
        try? store?.storeAnswer(key: key, kind: "off", model: "openfoodfacts", answer: String(decoding: data, as: UTF8.self),
                                usage: TokenUsage(), cost: 0)
        return OpenFoodFacts.parseSearch(data)
    }

    private func showOnDevice(_ note: String, items: [DiaryItem]) {
        let variant = FoodEstimate.Variant(id: 0, title: note.count <= 40 ? note : items.map(\.name).joined(separator: ", "),
                                           probability: 1, items: items.map { .init(item: $0, gramsMin: $0.grams, gramsMax: $0.grams) })
        estimation = .review(EstimateDraft(estimate: FoodEstimate(variants: [variant], questions: []), photoJPEG: nil, note: note,
                                           source: .text, model: nil, fromCache: false, costUSD: 0))
    }

    private func run(jpeg: Data?, note: String?, model: ClaudeModel, source: Accuracy, allowEscalation: Bool) async {
        do {
            var draft = try await ask(jpeg: jpeg, note: note, model: model, source: source)
            if allowEscalation, draft.estimate.isUncertain, model != mainModel {
                if let better = try? await ask(jpeg: jpeg, note: note, model: mainModel, source: source) {
                    draft = better
                }
            }
            guard estimation != nil else { return } // cancelled meanwhile
            estimation = .review(draft)
        } catch let error as LimitError {
            estimation = .failed(error.message)
        } catch {
            estimation = .failed(AppModel.message(for: error))
        }
    }

    private struct LimitError: Error { var message: String }

    /// One answer: from the cache, from the test mode, or a paid request within the daily limit.
    private func ask(jpeg: Data?, note: String?, model: ClaudeModel, source: Accuracy) async throws -> EstimateDraft {
        let key = FoodAI.cacheKey(model: model, imageJPEG: jpeg, text: note)
        if !mockAI, let cached = try? store?.cachedAnswer(key: key),
           let estimate = try? FoodAI.parseAnswer(cached.answer, source: source) {
            return EstimateDraft(estimate: estimate, photoJPEG: jpeg, note: note, source: source, model: model, fromCache: true, costUSD: 0)
        }
        if mockAI {
            let result = try await MockFoodEstimator().estimate(imageJPEG: jpeg, text: note, model: model, source: source)
            return EstimateDraft(estimate: result.estimate, photoJPEG: jpeg, note: note, source: source, model: model, fromCache: false, costUSD: 0)
        }
        guard requestsToday < dailyLimit else {
            throw LimitError(message: L("nutriplan.diary.limitReached", dailyLimit))
        }
        let result = try await ClaudeFoodEstimator(apiKey: app?.apiKey ?? "").estimate(imageJPEG: jpeg, text: note, model: model, source: source)
        let cost = result.usage.cost(model)
        try? store?.storeAnswer(key: key, kind: source == .photo ? "photo" : "text", model: model.rawValue, answer: result.answer,
                                usage: result.usage, cost: cost)
        return EstimateDraft(estimate: result.estimate, photoJPEG: jpeg, note: note, source: source, model: model, fromCache: false, costUSD: cost)
    }

    // MARK: Barcode

    /// Catalog product with this barcode, else Open Food Facts (cached per barcode).
    func lookup(barcode: String) async -> DiaryItem? {
        let code = barcode.filter(\.isNumber)
        guard !code.isEmpty else { return nil }
        if let product = app?.library.products.first(where: { $0.barcode == code && !$0.archived }) {
            let grams = product.measureDomain == .weight ? min(product.packageSize, 250) : (product.avgUnitWeightG ?? 100)
            return product.diaryItem(grams: grams)
        }
        let key = "off:" + code
        if let cached = try? store?.cachedAnswer(key: key) {
            return OpenFoodFacts.parse(Data(cached.answer.utf8), barcode: code)
        }
        guard let data = try? await OpenFoodFactsClient.fetch(barcode: code) else { return nil }
        guard let item = OpenFoodFacts.parse(data, barcode: code) else { return nil }
        try? store?.storeAnswer(key: key, kind: "off", model: "openfoodfacts", answer: String(decoding: data, as: UTF8.self),
                                usage: TokenUsage(), cost: 0)
        return item
    }

    // MARK: Water reminder

    /// One reminder at a time: the next check (11, 14, 17, 20 h) when drinks are behind the
    /// day's pace. Rescheduled after every drink and on refresh.
    func updateWaterReminder() async {
        guard let app else { return }
        let notifier = app.context.notifier
        notifier.cancel(ids: [Reminders.waterID])
        guard waterReminders else { return }
        let calendar = Calendar.current
        let now = Date()
        let today = calendar.startOfDay(for: now)
        let drunk = DiaryRules.totals(of: (try? store?.diaryEntries(from: today, to: today)) ?? [], day: today,
                                      otherAppsFluid: othersFluid(on: today)).value(.fluid) ?? 0
        let target = Targets.fluid(profile)
        for hour in [11, 14, 17, 20] {
            guard let slot = calendar.date(bySettingHour: hour, minute: 0, second: 0, of: now), slot > now else { continue }
            let expected = target * Double(hour - 8) / 12
            guard drunk < expected else { continue }
            await Reminders.scheduleWater(model: app, at: slot, drunk: drunk, target: target)
            return
        }
    }
}
