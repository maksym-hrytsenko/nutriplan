import SwiftUI
import PocketKit
import NutriPlanCore

/// The whole app: tabs Food (diary), Week, Recipes, Products, History; the order rating lives in the Food tab. Used by the hub module and
/// by the standalone app (`showsHubButton: false`). The theme follows the system.
public struct NutriPlanRootView: View {
    private let showsHubButton: Bool
    @State private var model: AppModel
    @Environment(\.scenePhase) private var scenePhase

    public init(context: ModuleContext, showsHubButton: Bool = true) {
        self.showsHubButton = showsHubButton
        _model = State(initialValue: NutriPlanRuntime.model(for: context))
    }

    public var body: some View {
        @Bindable var model = model
        TabView(selection: $model.tab) {
            tab(.diary, L("nutriplan.tab.diary"), "fork.knife") { DiaryView() }
            tab(.plan, L("nutriplan.tab.plan"), "calendar") { PlanView() }
            tab(.recipes, L("nutriplan.tab.recipes"), "book") { RecipesView() }
            tab(.products, L("nutriplan.tab.products"), "shippingbox") { ProductsView() }
            tab(.history, L("nutriplan.tab.history"), "clock.arrow.circlepath") { HistoryView() }
        }
        .tint(.nutriAccent)
        .environment(model)
        .environment(model.diary)
        .environment(\.showsHubButton, showsHubButton)
        .environment(\.locale, Localization.locale)
        .id(model.language)
        .sheet(isPresented: $model.showSettings) {
            SettingsView().environment(model).environment(model.diary)
        }
        .sheet(isPresented: Binding(get: { model.recognition != nil }, set: { if !$0 { model.cancelRecognition() } })) {
            RecognitionSheet().environment(model)
        }
        .alert(L("nutriplan.name"), isPresented: Binding(get: { model.alert != nil }, set: { if !$0 { model.alert = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(model.alert ?? "")
        }
        .confirmationDialog(L("nutriplan.data.restoreTitle"), isPresented: $model.confirmRestore, titleVisibility: .visible) {
            Button(L("nutriplan.data.restoreConfirm"), role: .destructive) {
                if let data = model.pendingRestore { model.restore(from: data) }
                model.pendingRestore = nil
            }
            Button(L("nutriplan.common.cancel"), role: .cancel) { model.pendingRestore = nil }
        } message: {
            Text(L("nutriplan.data.restoreMessage"))
        }
        .confirmationDialog(L("nutriplan.update.title"), isPresented: $model.confirmUpdate, titleVisibility: .visible) {
            Button(L("nutriplan.update.apply")) { model.applyPendingUpdate() }
            Button(L("nutriplan.common.cancel"), role: .cancel) { model.pendingUpdate = nil }
        } message: {
            Text(model.updatePreview)
        }
        .toast($model.toast)
        .onChange(of: scenePhase) { _, phase in
            model.isActive = phase == .active
            if phase == .active { Task { await model.refresh() } }
        }
        .task { await model.refresh() }
    }

    private func tab<Content: View>(_ tab: AppTab, _ title: String, _ symbol: String, @ViewBuilder content: () -> Content) -> some View {
        NavigationStack(path: model.path(tab)) {
            content()
                .rootToolbar()
                .navigationDestination(for: Route.self) { route in
                    destination(route)
                }
        }
        .tabItem { Label(title, systemImage: symbol) }
        .tag(tab)
    }

    @ViewBuilder
    private func destination(_ route: Route) -> some View {
        switch route {
        case .recipe(let id): RecipeDetailView(recipeID: id)
        case .product(let id): ProductDetailView(productID: id)
        case .order(let id): OrderDetailView(orderID: id)
        case .analysis(let id): AnalysisResultView(analysisID: id)
        case .newAnalysis(let id): AnalysisRunView(runID: id)
        case .orderAnalyses: AnalysisView()
        case .diaryEntry(let id): DiaryEntryScreen(entryID: id)
        case .dayDetails: DayDetailsView()
        case .trends: TrendsView()
        case .nutritionSettings: NutritionSettingsView()
        }
    }
}
