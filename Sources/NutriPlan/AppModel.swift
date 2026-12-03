import SwiftUI
import UIKit
import PocketKit
import NutriPlanCore
import NutriPlanStorage

enum AppTab: String, Hashable, CaseIterable {
    case diary, plan, recipes, products, history
}

/// Screens pushed inside a tab. Routes from notifications and links map onto these.
enum Route: Hashable {
    case recipe(Int64)
    case product(Int64)
    case order(Int64)
    case analysis(Int64)
    case newAnalysis(UUID)
    /// Rating of past orders (Q/S/R/F), reached from the Food tab.
    case orderAnalyses
    case diaryEntry(Int64)
    case dayDetails
    case trends
    case nutritionSettings
}

/// Keys in `context.defaults` (the hub renders the manifest ones in its settings screen).
enum SettingKey {
    static let language = "language"
    static let aiEnabled = "aiEnabled"
    static let model = "claudeModel"
    static let reminderEnabled = "reminderEnabled"
    static let reminderWeekday = "reminderWeekday"
    static let reminderHour = "reminderHour"
    static let tescoTemplate = "tescoSearchTemplate"
    static let draft = "draftPlan"
    static let hideChecked = "hideChecked"
}

/// A recipe photo on its way to a draft recipe.
enum RecognitionState: Equatable {
    case processing(onDevice: Bool)
    case review(RecognizedRecipe, onDevice: Bool)
    case failed(String, onDevice: Bool)
}

/// One diet rating request shown on its own screen.
@MainActor
@Observable
final class AnalysisRun: Identifiable {
    enum State: Equatable {
        case loading
        case done(Int64)
        case failed(String)
        /// No API key or AI turned off: copy the prompt to the Claude app, paste the answer back.
        case manual
    }

    let id = UUID()
    let orderIDs: [Int64]
    let summary: NutritionSummary
    let input: String
    var state: State

    init(orderIDs: [Int64], summary: NutritionSummary, state: State) {
        self.orderIDs = orderIDs
        self.summary = summary
        self.input = DietRating.input(summary)
        self.state = state
    }
}

/// State and actions of the whole app, shared by the hub module and the standalone app.
@MainActor
@Observable
final class AppModel {
    let context: ModuleContext
    @ObservationIgnored let store: NutriStore?
    @ObservationIgnored let backups: BackupManager
    private(set) var library = Library()
    private(set) var storageError: String?
    /// The food diary (Food tab).
    let diary = DiaryModel()

    var tab: AppTab = .diary
    var paths: [AppTab: [Route]] = [:]
    var showSettings = false
    var toast: String?
    var alert: String?
    private(set) var draft: [PlannedDish] = []
    var recognition: RecognitionState?
    @ObservationIgnored private var lastImage: Data?
    private(set) var runs: [UUID: AnalysisRun] = [:]
    private(set) var language: AppLanguage = .system
    var isActive = true
    /// Shopping list: hide ticked lines.
    var hideChecked = false {
        didSet { defaults.set(hideChecked, forKey: SettingKey.hideChecked) }
    }
    /// Bumps when settings change outside the app's own screens (hub settings).
    private(set) var settingsRevision = 0

    init(context: ModuleContext) {
        self.context = context
        NutriPlanModule.settings.registerDefaults(in: context.defaults)
        backups = BackupManager(storageDirectory: context.storageDirectory)
        do {
            store = try NutriStore(directory: context.ensureStorageDirectory())
        } catch {
            store = nil
            storageError = error.localizedDescription
        }
        if let data = context.defaults.data(forKey: SettingKey.draft),
           let saved = try? JSONDecoder().decode([PlannedDish].self, from: data) {
            draft = saved
        }
        hideChecked = context.defaults.bool(forKey: SettingKey.hideChecked)
        applyLanguage()
        reload()
        diary.attach(self)
    }

    // MARK: Data

    func reload() {
        guard let store else { return }
        do {
            library = try store.load()
            draft.removeAll { library.recipe($0.recipeID)?.archived != false }
        } catch {
            storageError = error.localizedDescription
        }
    }

    var activeProducts: [Product] { library.products.filter { !$0.archived } }
    var activeRecipes: [Recipe] { library.recipes.filter { !$0.archived } }
    var categories: [String] { Array(Set(activeProducts.compactMap { $0.category?.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty })).sorted() }
    var tags: [String] { Array(Set(activeRecipes.flatMap(\.tagList))).sorted() }

    /// Runs a store write, reloads, reports failures.
    @discardableResult
    func write<T>(_ body: (NutriStore) throws -> T) -> T? {
        guard let store else { alert = storageError; return nil }
        do {
            let result = try body(store)
            reload()
            return result
        } catch {
            alert = L("nutriplan.error.save", error.localizedDescription)
            return nil
        }
    }

    /// Daily backup and reminders; runs on launch, on activation and on hub refreshes.
    func refresh() async {
        applyLanguage()
        settingsRevision += 1
        reload()
        diary.reload()
        if !library.isEmpty { _ = try? backups.writeDaily(library, diary: allDiaryEntries, userFoods: allUserFoods) }
        await Reminders.update(model: self)
        await diary.updateWaterReminder()
    }

    // MARK: Settings

    var defaults: UserDefaults { context.defaults }

    func applyLanguage() {
        let value = AppLanguage(rawValue: defaults.string(forKey: SettingKey.language) ?? "") ?? .system
        if value != language || Localization.language != value {
            Localization.setLanguage(value)
            language = value
        }
    }

    var claudeModel: String { defaults.string(forKey: SettingKey.model) ?? ClaudeModel.default.rawValue }
    var aiEnabled: Bool { defaults.bool(forKey: SettingKey.aiEnabled) }
    var apiKey: String? { Keychain.read(Keychain.apiKeyAccount).flatMap { $0.isEmpty ? nil : $0 } }
    /// Claude can be called: turned on and a key is saved.
    var aiAvailable: Bool { aiEnabled && apiKey != nil }

    var tescoTemplate: String {
        let value = defaults.string(forKey: SettingKey.tescoTemplate) ?? ""
        return value.contains("{query}") ? value : TescoLinks.defaultSearchTemplate
    }

    func tescoURL(for product: Product) -> URL? { TescoLinks.url(for: product, template: tescoTemplate) }

    func saveAPIKey(_ key: String) {
        let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { Keychain.delete(Keychain.apiKeyAccount) } else { Keychain.write(trimmed, account: Keychain.apiKeyAccount) }
        settingsRevision += 1
    }

    // MARK: Plan (draft of the week)

    func times(of recipeID: Int64) -> Int? { draft.first { $0.recipeID == recipeID }?.times }

    /// Adds a dish or replaces its number of cookings (BOT_SPEC §7.12).
    @discardableResult
    func setTimes(_ times: Int, for recipeID: Int64) -> Bool {
        guard let updated = ShoppingCalculator.setTimes(times, for: recipeID, in: draft) else { return false }
        draft = updated
        saveDraft()
        return true
    }

    func removeFromDraft(_ recipeID: Int64) {
        draft.removeAll { $0.recipeID == recipeID }
        saveDraft()
    }

    func moveDraft(from source: IndexSet, to destination: Int) {
        draft.move(fromOffsets: source, toOffset: destination)
        saveDraft()
    }

    func clearDraft() {
        draft = []
        saveDraft()
    }

    private func saveDraft() {
        defaults.set(try? JSONEncoder().encode(draft), forKey: SettingKey.draft)
    }

    /// Live preview of the shopping list for the draft.
    var draftItems: [ShoppingItem] {
        ShoppingCalculator.consolidate(dishes: draft, recipes: library.recipesByID, products: library.productsByID)
    }

    /// Confirms the plan: consolidation, snapshot, new order in history (Screen C → D).
    func confirmDraft() {
        guard !draft.isEmpty else { return }
        let dishes = draft
        guard let id = write({ try $0.createOrder(dishes: dishes, items: draftItems) }) else { return }
        clearDraft()
        open(.order(id), in: .plan, replacing: true)
        if let order = library.orders.first(where: { $0.id == id }), awaitsOrderPhoto(order) {
            Task { await Reminders.scheduleOrderPhoto(model: self, orderID: id) }
        }
    }

    /// "🔁 Repeat purchase": same dishes, CURRENT prices and package sizes, new order (BOT_SPEC §4.5).
    func repeatOrder(_ order: Order) {
        let dishes = order.dishes.filter { library.recipe($0.recipeID) != nil }
        let items = ShoppingCalculator.consolidate(dishes: dishes, recipes: library.recipesByID, products: library.productsByID)
        guard let id = write({ try $0.createOrder(dishes: dishes, items: items) }) else { return }
        toast = L("nutriplan.order.repeated")
        open(.order(id), in: tab)
    }

    /// The newest order whose shopping is not finished, shown on top of the Week tab. It also
    /// stays there for a week while it waits for a photo of the Tesco order (products or prices
    /// missing), so the reminder is not lost.
    var currentShopping: Order? {
        guard let order = library.orders.first else { return nil }
        if !order.isShoppingDone { return order }
        let recent = order.createdAt > Date().addingTimeInterval(-Double(planningDays) * 86_400)
        return recent && awaitsOrderPhoto(order) ? order : nil
    }

    // MARK: Navigation

    func open(_ route: Route, in tab: AppTab, replacing: Bool = false) {
        self.tab = tab
        if replacing { paths[tab] = [route] } else { paths[tab, default: []].append(route) }
    }

    func path(_ tab: AppTab) -> Binding<[Route]> {
        Binding(get: { self.paths[tab] ?? [] }, set: { self.paths[tab] = $0 })
    }

    /// Module-local routes: diary, diary/details|trends|settings|add, plan, recipes, recipe/<id>,
    /// products, product/<id>, history, order/<id>, analysis, analysis/<id>, recognition, settings.
    func open(route: String) {
        let parts = route.split(separator: "/").map(String.init)
        let id = parts.count > 1 ? Int64(parts[1]) : nil
        showSettings = false
        switch parts.first ?? "" {
        case "recipes", "recognition": tab = .recipes; paths[.recipes] = []
        case "recipe": if let id { open(.recipe(id), in: .recipes, replacing: true) }
        case "products": tab = .products; paths[.products] = []
        case "product": if let id { open(.product(id), in: .products, replacing: true) }
        case "history": tab = .history; paths[.history] = []
        case "order": if let id { open(.order(id), in: .history, replacing: true) }
        case "analysis":
            tab = .diary
            paths[.diary] = id.map { [.orderAnalyses, .analysis($0)] } ?? [.orderAnalyses]
        case "diary":
            tab = .diary
            switch parts.count > 1 ? parts[1] : "" {
            case "details": paths[.diary] = [.dayDetails]
            case "trends": paths[.diary] = [.trends]
            case "settings": paths[.diary] = [.nutritionSettings]
            case "add": paths[.diary] = []; diary.showAddFood = true
            default: paths[.diary] = []
            }
        case "settings": showSettings = true
        case "plan": tab = .plan; paths[.plan] = []
        default: tab = .plan; paths[.plan] = []
        }
    }

    // MARK: Recipes from photos

    /// The engine used for photos: Claude when available, else on-device text recognition.
    func recognize(_ imageData: Data, forceOnDevice: Bool = false) {
        guard !activeProducts.isEmpty else {
            alert = L("nutriplan.recognize.catalogEmpty")
            return
        }
        guard let jpeg = ImageTools.preparedJPEG(imageData) else {
            recognition = .failed(L("nutriplan.recognize.badImage"), onDevice: true)
            return
        }
        lastImage = jpeg
        let onDevice = forceOnDevice || !aiAvailable
        let recognizer: RecipeRecognizer = onDevice
            ? OnDeviceRecipeRecognizer()
            : ClaudeRecipeRecognizer(client: ClaudeClient(apiKey: apiKey ?? "", model: claudeModel))
        recognition = .processing(onDevice: onDevice)
        let catalog = activeProducts
        Task {
            let background = UIApplication.shared.beginBackgroundTask(withName: "nutriplan.recognize")
            defer { UIApplication.shared.endBackgroundTask(background) }
            do {
                let result = try await recognizer.recognize(imageJPEG: jpeg, catalog: catalog)
                guard case .processing = recognition else { return }
                recognition = result.outcome == .failure
                    ? .failed(L("nutriplan.recognize.failure"), onDevice: onDevice)
                    : .review(result, onDevice: onDevice)
                await notifyIfInactive(title: L("nutriplan.notify.recognized"), body: result.title.isEmpty ? L("nutriplan.notify.recognizedBody") : result.title, route: "recognition")
            } catch {
                guard case .processing = recognition else { return }
                recognition = .failed(Self.message(for: error), onDevice: onDevice)
                await notifyIfInactive(title: L("nutriplan.notify.recognizeFailed"), body: Self.message(for: error), route: "recognition")
            }
        }
    }

    /// The same photo again on the device (after a Claude error).
    func recognizeLastOnDevice() {
        guard let lastImage else { return }
        recognize(lastImage, forceOnDevice: true)
    }

    func cancelRecognition() {
        recognition = nil
        lastImage = nil
    }

    static func message(for error: Error) -> String {
        guard let error = error as? ClaudeAPI.APIError else { return error.localizedDescription }
        switch error {
        case .missingKey: return L("nutriplan.error.missingKey")
        case .http(let status, let message): return L("nutriplan.error.http", status, message)
        case .refusal: return L("nutriplan.error.refusal")
        case .truncated: return L("nutriplan.error.truncated")
        case .emptyAnswer, .badJSON: return L("nutriplan.error.badAnswer")
        case .network(let message): return L("nutriplan.error.network", message)
        }
    }

    // MARK: Analysis

    func run(_ id: UUID) -> AnalysisRun? { runs[id] }

    /// Aggregates the selected orders and asks for the rating (or offers the manual way).
    func startAnalysis(orderIDs: [Int64]) {
        let orders = library.orders.filter { orderIDs.contains($0.id) }
        guard !orders.isEmpty else { return }
        let summary = NutritionCalculator.aggregate(orders: orders, recipes: library.recipesByID, products: library.productsByID)
        let run = AnalysisRun(orderIDs: orders.map(\.id), summary: summary, state: aiAvailable ? .loading : .manual)
        runs[run.id] = run
        open(.newAnalysis(run.id), in: .diary)
        if aiAvailable { rate(run) }
    }

    func rate(_ run: AnalysisRun) {
        run.state = .loading
        let rater = ClaudeDietRater(client: ClaudeClient(apiKey: apiKey ?? "", model: claudeModel))
        let model = claudeModel
        Task {
            let background = UIApplication.shared.beginBackgroundTask(withName: "nutriplan.rate")
            defer { UIApplication.shared.endBackgroundTask(background) }
            do {
                let text = try await rater.rate(input: run.input)
                let analysis = Analysis(orderIDs: run.orderIDs, inputText: run.input, resultText: text, source: .claude, model: model)
                guard let id = write({ try $0.save(analysis) }) else { return }
                run.state = .done(id)
                await notifyIfInactive(title: L("nutriplan.notify.rated"), body: analysis.verdict ?? analysis.headline, route: "analysis/\(id)")
            } catch {
                run.state = .failed(Self.message(for: error))
                await notifyIfInactive(title: L("nutriplan.notify.rateFailed"), body: Self.message(for: error), route: "analysis")
            }
        }
    }

    /// Saves an answer pasted from the Claude app.
    func saveManualRating(_ text: String, for run: AnalysisRun) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let analysis = Analysis(orderIDs: run.orderIDs, inputText: run.input, resultText: trimmed, source: .manual)
        if let id = write({ try $0.save(analysis) }) { run.state = .done(id) }
    }

    // MARK: Notifications

    /// Results of long requests reach the user as notifications when the app is not on screen
    /// (where the bot simply sent a message).
    func notifyIfInactive(title: String, body: String, route: String) async {
        guard !isActive || UIApplication.shared.applicationState != .active else { return }
        try? await context.notifier.schedule(id: "result-\(UUID().uuidString)", title: title, body: body,
                                             trigger: .after(1), route: route)
    }

    // MARK: Backups and import

    func backupData() throws -> Data { try Backup(library: library, diary: allDiaryEntries, userFoods: allUserFoods).encoded() }

    /// The whole diary for backups (photos are not included).
    var allDiaryEntries: [DiaryEntry] { (try? store?.allDiaryEntries()) ?? [] }
    var allUserFoods: [UserFood] { (try? store?.userFoods()) ?? [] }

    /// Replaces all data with a backup file; the current data is saved first.
    func restore(from data: Data) {
        do {
            let backup = try Backup.decode(data)
            if !library.isEmpty {
                try backups.write(library, diary: allDiaryEntries, userFoods: allUserFoods, name: "before-restore-\(Int(Date().timeIntervalSince1970)).\(Backup.fileExtension)")
            }
            let restored: Bool? = write { store in
                try store.replaceAll(with: backup.library)
                // Files made before the diary have none: the current diary stays.
                if let diary = backup.diary { try store.replaceDiary(with: diary) }
                if let foods = backup.userFoods { try store.replaceUserFoods(with: foods) }
                return true
            }
            if restored != nil {
                diary.reload()
                draft = []
                saveDraft()
                paths = [:]
                toast = L("nutriplan.data.restored")
            }
        } catch Backup.BackupError.newerVersion {
            alert = L("nutriplan.data.newerBackup")
        } catch {
            alert = L("nutriplan.data.notBackup")
        }
    }

    func importCSV(_ text: String) {
        let result = ProductCSV.parse(text)
        guard !result.products.isEmpty else {
            alert = L("nutriplan.csv.nothing")
            return
        }
        guard let summary = write({ try $0.importProducts(result.products) }) else { return }
        var message = L("nutriplan.csv.done", summary.added, summary.updated)
        if !result.errors.isEmpty {
            message += "\n" + L("nutriplan.csv.skipped", result.errors.map { "\($0.line)" }.joined(separator: ", "))
        }
        alert = message
    }

    func importCSVFile(_ url: URL) {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        guard let data = try? Data(contentsOf: url) else { return }
        importCSV(String(decoding: data, as: UTF8.self))
    }

    /// A file opened in the app (AirDrop, Files): update files and backups ask first, CSV is imported.
    @ObservationIgnored var pendingRestore: Data?
    var confirmRestore = false

    func handleOpenedFile(_ url: URL) {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        guard let data = try? Data(contentsOf: url) else { return }
        if url.pathExtension.lowercased() == "csv" {
            importCSV(String(decoding: data, as: UTF8.self))
        } else if LibraryUpdate.isUpdate(data) {
            prepareUpdate(data)
        } else {
            pendingRestore = data
            confirmRestore = true
        }
    }

    // MARK: Update files from Claude

    /// An update file waiting for confirmation, and what it would change.
    @ObservationIgnored var pendingUpdate: LibraryUpdate?
    var confirmUpdate = false
    var updatePreview = ""

    func prepareUpdate(_ data: Data) {
        do {
            let update = try LibraryUpdate.decode(data)
            let summary = update.applied(to: library).summary
            guard summary.hasChanges else {
                alert = L("nutriplan.update.nothing") + (summary.text.isEmpty ? "" : "\n" + summary.text)
                return
            }
            pendingUpdate = update
            updatePreview = [update.note, summary.text].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: "\n\n")
            confirmUpdate = true
        } catch LibraryUpdate.UpdateError.newerVersion {
            alert = L("nutriplan.update.newer")
        } catch {
            alert = L("nutriplan.update.invalid")
        }
    }

    /// Merges the pending update; the current data is saved to a backup first.
    func applyPendingUpdate() {
        guard let update = pendingUpdate else { return }
        pendingUpdate = nil
        if !library.isEmpty {
            _ = try? backups.write(library, diary: allDiaryEntries, userFoods: allUserFoods, name: "before-update-\(Int(Date().timeIntervalSince1970)).\(Backup.fileExtension)")
        }
        guard let summary = write({ try $0.apply(update) }) else { return }
        if let order = library.orders.first, !awaitsOrderPhoto(order) {
            context.notifier.cancel(ids: [Reminders.orderPhotoID])
        }
        alert = L("nutriplan.update.done") + "\n" + summary.text
    }

    // MARK: After shopping

    /// Ingredients of these dishes that have no product, by the current recipes.
    func unlinkedNeeds(for dishes: [PlannedDish]) -> [UnlinkedNeed] {
        ShoppingCalculator.unlinked(dishes: dishes, recipes: library.recipesByID, products: library.productsByID)
    }

    /// Lines of an order whose product still has no price.
    func unpricedCount(_ order: Order) -> Int {
        let products = library.productsByID
        return order.items.filter { products[$0.productID]?.priceCZK == nil }.count
    }

    /// Products or prices are still missing: the cue to send Claude a photo of the Tesco order.
    func awaitsOrderPhoto(_ order: Order) -> Bool {
        unpricedCount(order) > 0 || !unlinkedNeeds(for: order.dishes).isEmpty
    }
}

/// One model per module context: the hub opens the module many times per launch.
@MainActor
enum NutriPlanRuntime {
    private static var models: [ObjectIdentifier: AppModel] = [:]

    static func model(for context: ModuleContext) -> AppModel {
        let key = ObjectIdentifier(context)
        if let model = models[key] { return model }
        let model = AppModel(context: context)
        models[key] = model
        return model
    }
}
