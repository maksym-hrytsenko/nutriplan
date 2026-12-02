import SwiftUI
import PhotosUI
import NutriPlanCore

/// Recipe list with search and filters; "+" adds from a photo (Claude or on-device) or by hand
/// (BOT_SPEC §4.4 "📸 Додати рецепт").
struct RecipesView: View {
    @Environment(AppModel.self) private var model
    @State private var query = ""
    @State private var filter: RecipeFilter?
    @State private var newRecipe: Recipe?
    @State private var photo: PhotosPickerItem?
    @State private var showPhotos = false
    @State private var showCamera = false

    var body: some View {
        let recipes = filtered
        List {
            ForEach(recipes) { recipe in
                NavigationLink(value: Route.recipe(recipe.id)) {
                    RecipeRow(recipe: recipe, times: model.times(of: recipe.id))
                }
                .swipeActions(edge: .leading) {
                    Button { model.setTimes((model.times(of: recipe.id) ?? 0) + 1, for: recipe.id) } label: {
                        Label(L("nutriplan.recipe.toPlan"), systemImage: "calendar.badge.plus")
                    }
                    .tint(.nutriAccent)
                }
            }
        }
        .listStyle(.plain)
        .safeAreaInset(edge: .top) {
            if !model.activeRecipes.isEmpty {
                ChipBar(items: filters, selection: $filter) { $0.title }
                    .background(.bar)
            }
        }
        .searchable(text: $query)
        .navigationTitle(L("nutriplan.tab.recipes"))
        .navigationBarTitleDisplayMode(.inline)
        .overlay {
            if model.activeRecipes.isEmpty {
                EmptyState(symbol: "book", title: L("nutriplan.recipes.emptyTitle"), message: L("nutriplan.recipes.emptyMessage"),
                           actionTitle: L("nutriplan.recipes.addManual")) { newRecipe = Recipe(title: "") }
            } else if recipes.isEmpty {
                ContentUnavailableView.search(text: query)
            }
        }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    if UIImagePickerController.isSourceTypeAvailable(.camera) {
                        Button(L("nutriplan.recipes.addCamera"), systemImage: "camera") { startPhoto { showCamera = true } }
                    }
                    Button(L("nutriplan.recipes.addPhoto"), systemImage: "photo") { startPhoto { showPhotos = true } }
                    Button(L("nutriplan.recipes.addManual"), systemImage: "square.and.pencil") { newRecipe = Recipe(title: "") }
                    Section(model.aiAvailable ? L("nutriplan.recipes.engineClaude") : L("nutriplan.recipes.engineDevice")) {}
                } label: { Image(systemName: "plus") }
            }
        }
        .photosPicker(isPresented: $showPhotos, selection: $photo, matching: .images)
        .onChange(of: photo) { _, item in
            guard let item else { return }
            Task {
                if let data = try? await item.loadTransferable(type: Data.self) { model.recognize(data) }
                photo = nil
            }
        }
        .fullScreenCover(isPresented: $showCamera) {
            CameraPicker { data in model.recognize(data) }.ignoresSafeArea()
        }
        .sheet(item: $newRecipe) { recipe in
            RecipeEditorView(recipe: recipe) { id in model.open(.recipe(id), in: .recipes) }
                .environment(model)
        }
    }

    /// Photo recognition needs a catalog to match against (BOT_SPEC §7.4).
    private func startPhoto(_ open: () -> Void) {
        if model.activeProducts.isEmpty { model.alert = L("nutriplan.recognize.catalogEmpty") } else { open() }
    }

    private var filters: [RecipeFilter] { model.tags.map(RecipeFilter.tag) + [.unlinked, .inPlan] }

    private var filtered: [Recipe] {
        let products = model.library.productsByID
        return model.activeRecipes.filter { recipe in
            guard RecipeSearch.matches(recipe, query: query, products: products) else { return false }
            switch filter {
            case .none: return true
            case .tag(let tag): return recipe.tagList.contains(tag)
            case .unlinked: return recipe.unmatchedCount > 0
            case .inPlan: return model.times(of: recipe.id) != nil
            }
        }
    }
}

enum RecipeFilter: Hashable {
    case tag(String)
    case unlinked
    case inPlan

    var title: String {
        switch self {
        case .tag(let tag): tag
        case .unlinked: L("nutriplan.recipes.filterUnlinked")
        case .inPlan: L("nutriplan.recipes.filterInPlan")
        }
    }
}

struct RecipeRow: View {
    var recipe: Recipe
    var times: Int?

    var body: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(recipe.title).font(.subheadline.weight(.medium))
                HStack(spacing: 4) {
                    Text(LPlural("nutriplan.plural.ingredients", recipe.ingredients.count))
                    if !recipe.tags.isEmpty { Text("· " + recipe.tagList.joined(separator: ", ")) }
                }
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
            }
            Spacer()
            if recipe.unmatchedCount > 0 {
                Image(systemName: recipe.hasNoLinkedIngredients ? "exclamationmark.triangle.fill" : "questionmark.circle")
                    .foregroundStyle(Color.nutriWarning)
                    .font(.caption)
            }
            if let times {
                Text("×\(times)").font(.caption.monospacedDigit().weight(.semibold)).foregroundStyle(Color.nutriAccent)
            }
        }
    }
}

/// Recipe card: ingredients "raw → product", unmatched ones marked ❓, steps (BOT_SPEC §4.4, §7.3, §7.10).
struct RecipeDetailView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    var recipeID: Int64
    @State private var editing: Recipe?
    @State private var timesFor: Recipe?
    @State private var confirmDelete = false

    var body: some View {
        if let recipe = model.library.recipe(recipeID) {
            List {
                if recipe.archived {
                    Label(L("nutriplan.recipe.archived"), systemImage: "archivebox").font(.subheadline).foregroundStyle(.secondary)
                }
                if !recipe.ingredients.isEmpty && recipe.hasNoLinkedIngredients {
                    Label(L("nutriplan.recipe.noLinked"), systemImage: "exclamationmark.triangle")
                        .font(.subheadline)
                        .foregroundStyle(Color.nutriWarning)
                }
                Section(L("nutriplan.recipe.ingredients")) {
                    if recipe.ingredients.isEmpty {
                        Text(L("nutriplan.recipe.noIngredients")).font(.subheadline).foregroundStyle(.secondary)
                    }
                    ForEach(recipe.ingredients) { ingredient in
                        IngredientRow(ingredient: ingredient, product: model.library.product(ingredient.productID))
                    }
                }
                Section {
                    let products = model.library.productsByID
                    InfoRow(title: L("nutriplan.recipe.servingsTitle"), value: Format.number(recipe.servings, maxFractionDigits: 1))
                    InfoRow(title: L("nutriplan.recipe.portionKcal"),
                            value: DiaryRules.portionKcal(recipe, products: products).map { MetricText.value(.kcal, $0) } ?? "—")
                    InfoRow(title: L("nutriplan.recipe.portionCost"),
                            value: DiaryRules.portionCost(recipe, products: products).map { Format.approxPrice($0) } ?? "—")
                    if !recipe.archived {
                        Button(L("nutriplan.recipe.logPortion"), systemImage: "fork.knife") {
                            let complete = model.diary.logRecipe(recipe, portions: 1, meal: Meal.suggested(for: Date()))
                            model.toast = complete ? L("nutriplan.diary.saved") : L("nutriplan.diary.recipeNoData")
                        }
                        .font(.subheadline)
                    }
                } header: {
                    Text(L("nutriplan.recipe.portion"))
                } footer: {
                    Text(L("nutriplan.recipe.portionFooter"))
                }
                Section(L("nutriplan.recipe.instructions")) {
                    Text(recipe.instructions.isEmpty ? L("nutriplan.recipe.noInstructions") : recipe.instructions)
                        .font(.subheadline)
                        .foregroundStyle(recipe.instructions.isEmpty ? .secondary : .primary)
                        .textSelection(.enabled)
                }
                if !recipe.tags.isEmpty {
                    Section(L("nutriplan.recipe.tags")) {
                        Text(recipe.tagList.joined(separator: ", ")).font(.subheadline)
                    }
                }
            }
            .listStyle(.insetGrouped)
            .navigationTitle(recipe.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItemGroup(placement: .topBarTrailing) {
                    if !recipe.archived {
                        Button { timesFor = recipe } label: {
                            Image(systemName: model.times(of: recipe.id) == nil ? "calendar.badge.plus" : "calendar.badge.checkmark")
                        }
                        .accessibilityLabel(L("nutriplan.recipe.toPlan"))
                    }
                    Menu {
                        Button(L("nutriplan.common.edit"), systemImage: "pencil") { editing = recipe }
                        Button(L("nutriplan.recipe.duplicate"), systemImage: "plus.square.on.square") {
                            var copy = recipe
                            copy.id = 0
                            copy.archived = false
                            copy.title += " (2)"
                            editing = copy
                        }
                        if recipe.archived {
                            Button(L("nutriplan.common.restore"), systemImage: "arrow.uturn.backward") {
                                var restored = recipe
                                restored.archived = false
                                model.write { try $0.save(restored) }
                            }
                        } else {
                            Button(L("nutriplan.common.delete"), systemImage: "trash", role: .destructive) { confirmDelete = true }
                        }
                    } label: { Image(systemName: "ellipsis.circle") }
                }
            }
            .sheet(item: $editing) { recipe in
                RecipeEditorView(recipe: recipe) { id in
                    if id != recipeID { model.open(.recipe(id), in: model.tab) }
                }
                .environment(model)
            }
            .sheet(item: $timesFor) { recipe in
                TimesSheet(recipe: recipe).environment(model).presentationDetents([.height(260)])
            }
            .confirmationDialog(L("nutriplan.recipe.deleteTitle"), isPresented: $confirmDelete, titleVisibility: .visible) {
                Button(L("nutriplan.common.delete"), role: .destructive) {
                    model.removeFromDraft(recipe.id)
                    let result = model.write { try $0.remove(recipeID: recipe.id) }
                    if result == .archived { model.toast = L("nutriplan.recipe.archivedToast") }
                    dismiss()
                }
                Button(L("nutriplan.common.no"), role: .cancel) {}
            } message: {
                Text(L("nutriplan.recipe.deleteMessage"))
            }
        } else {
            ContentUnavailableView(L("nutriplan.recipe.missing"), systemImage: "book")
        }
    }
}

struct IngredientRow: View {
    var ingredient: RecipeIngredient
    var product: Product?

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(alignment: .firstTextBaseline) {
                if product == nil { Text("❓") }
                Text(ingredient.nameRaw).font(.subheadline)
                if let note = ingredient.unitNote, product == nil || !["г", "g", "шт", "pcs", "ks"].contains(note.lowercased()) {
                    Text(note).font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                if let product {
                    Text(Format.quantity(ingredient.quantity, product.measureDomain)).font(.subheadline.monospacedDigit())
                } else if ingredient.quantity > 0 {
                    Text("≈ " + Format.number(ingredient.quantity)).font(.subheadline.monospacedDigit()).foregroundStyle(.secondary)
                }
            }
            if let product {
                Label(product.displayName, systemImage: "arrow.turn.down.right")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                Text(L("nutriplan.recipe.notInCatalog")).font(.caption).foregroundStyle(Color.nutriWarning)
            }
        }
    }
}
