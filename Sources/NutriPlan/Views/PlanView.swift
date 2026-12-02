import SwiftUI
import NutriPlanCore

/// "🛒 Нове замовлення" as a screen: the week's dishes with cookings, a live shopping list
/// preview and confirmation (BOT_SPEC §4.2 screens A–D). The draft survives app restarts.
struct PlanView: View {
    @Environment(AppModel.self) private var model
    @State private var showPicker = false
    @State private var timesFor: Recipe?
    @State private var confirmClear = false

    var body: some View {
        let recipes = model.library.recipesByID
        let items = model.draftItems
        let today = model.diary.todaySuggestions()
        List {
            // What is already eaten today, for choosing tonight's dish.
            if !today.isEmpty {
                Section {
                    ForEach(today) { tip in
                        Label(tip.text, systemImage: "fork.knife").font(.caption)
                    }
                    Button(L("nutriplan.plan.openDiary")) { model.open(route: "diary") }.font(.caption)
                } header: {
                    Text(L("nutriplan.plan.today"))
                }
            }

            if let order = model.currentShopping {
                Section(L("nutriplan.plan.currentList")) {
                    NavigationLink(value: Route.order(order.id)) {
                        HStack {
                            Image(systemName: "cart").foregroundStyle(Color.nutriAccent)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(Format.date(order.createdAt)).font(.subheadline)
                                Text(L("nutriplan.order.bought", order.checkedCount, order.items.count))
                                    .font(.caption).foregroundStyle(.secondary)
                                if model.awaitsOrderPhoto(order) {
                                    Label(L("nutriplan.plan.awaitsPhoto"), systemImage: "camera")
                                        .font(.caption2).foregroundStyle(Color.nutriWarning)
                                }
                            }
                            Spacer()
                            ProgressView(value: Double(order.checkedCount), total: Double(max(order.items.count, 1)))
                                .frame(width: 60)
                        }
                    }
                }
            }

            Section {
                if model.draft.isEmpty {
                    Text(L("nutriplan.plan.emptyDraft"))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                ForEach(model.draft, id: \.recipeID) { dish in
                    if let recipe = recipes[dish.recipeID] {
                        HStack(spacing: 8) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(recipe.title).font(.subheadline.weight(.medium))
                                if recipe.hasNoLinkedIngredients {
                                    Label(L("nutriplan.recipe.noLinkedShort"), systemImage: "exclamationmark.triangle")
                                        .font(.caption2).foregroundStyle(Color.nutriWarning)
                                }
                            }
                            .contentShape(Rectangle())
                            .onTapGesture { timesFor = recipe }
                            Spacer()
                            TimesControl(times: dish.times) { model.setTimes($0, for: recipe.id) }
                        }
                        .contextMenu {
                            Button(L("nutriplan.plan.openRecipe"), systemImage: "book") { model.open(.recipe(recipe.id), in: .plan) }
                            Button(L("nutriplan.plan.otherNumber"), systemImage: "number") { timesFor = recipe }
                            Button(L("nutriplan.common.remove"), systemImage: "trash", role: .destructive) { model.removeFromDraft(recipe.id) }
                        }
                    }
                }
                .onDelete { offsets in
                    for index in offsets { model.removeFromDraft(model.draft[index].recipeID) }
                }
                .onMove { model.moveDraft(from: $0, to: $1) }

                Button {
                    if model.activeRecipes.isEmpty { model.tab = .recipes } else { showPicker = true }
                } label: {
                    Label(L("nutriplan.plan.addDishes"), systemImage: "plus.circle.fill")
                        .font(.subheadline.weight(.medium))
                }
            } header: {
                Text(model.draft.isEmpty ? L("nutriplan.plan.week") : L("nutriplan.plan.selected", model.draft.count, model.draft.reduce(0) { $0 + $1.times }))
            } footer: {
                if model.activeRecipes.isEmpty {
                    Text(L("nutriplan.plan.noRecipes"))
                }
            }

            if !model.draft.isEmpty {
                Section {
                    TotalsView(totals: ShoppingTotals(lines: items.map(\.lineTotalSnapshot)))
                    ForEach(items, id: \.productID) { item in
                        if let product = model.library.product(item.productID) {
                            ShoppingLineRow(product: product, item: item)
                        }
                    }
                    if items.isEmpty {
                        Text(L("nutriplan.plan.noItems")).font(.caption).foregroundStyle(.secondary)
                    }
                } header: {
                    Text(L("nutriplan.plan.preview"))
                }

                let unlinked = model.unlinkedNeeds(for: model.draft)
                if !unlinked.isEmpty {
                    Section {
                        ForEach(unlinked, id: \.self) { UnlinkedNeedRow(need: $0) }
                    } header: {
                        Text(L("nutriplan.plan.unlinked", unlinked.count))
                    } footer: {
                        Text(L("nutriplan.plan.unlinkedFooter"))
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
        .environment(\.defaultMinListRowHeight, 36)
        .navigationTitle(L("nutriplan.tab.plan"))
        .navigationBarTitleDisplayMode(.inline)
        .safeAreaInset(edge: .bottom) {
            if !model.draft.isEmpty {
                Button { model.confirmDraft() } label: {
                    Label(L("nutriplan.plan.confirm"), systemImage: "checkmark.circle.fill")
                        .font(.headline)
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .padding(.horizontal, 16)
                .padding(.bottom, 6)
            }
        }
        .toolbar {
            if !model.draft.isEmpty {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        EditButton()
                        Button(L("nutriplan.plan.clear"), systemImage: "trash", role: .destructive) { confirmClear = true }
                    } label: { Image(systemName: "ellipsis.circle") }
                }
            }
        }
        .confirmationDialog(L("nutriplan.plan.clearTitle"), isPresented: $confirmClear, titleVisibility: .visible) {
            Button(L("nutriplan.plan.clear"), role: .destructive) { model.clearDraft() }
            Button(L("nutriplan.common.no"), role: .cancel) {}
        }
        .sheet(isPresented: $showPicker) {
            RecipePickerSheet().environment(model)
        }
        .sheet(item: $timesFor) { recipe in
            TimesSheet(recipe: recipe).environment(model)
                .presentationDetents([.height(260)])
        }
    }
}

/// One shopping list line: name, packages, price.
/// An ingredient without a product in the plan or an order: name and approximate amount, to
/// find in Tesco by hand.
struct UnlinkedNeedRow: View {
    var need: UnlinkedNeed

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text("❓ " + need.name).font(.subheadline)
            Spacer()
            Text(need.amountText).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
        }
    }
}

struct ShoppingLineRow: View {
    var product: Product
    var item: ShoppingItem

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 1) {
                Text(product.displayName).font(.subheadline)
                Text(Format.packages(item.packageCount, size: product.packageSize, product.measureDomain)
                     + " · " + L("nutriplan.order.needed", Format.quantity(item.quantityNeeded, product.measureDomain)))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Text(Format.price(item.lineTotalSnapshot))
                .font(.subheadline.monospacedDigit())
                .foregroundStyle(item.lineTotalSnapshot == nil ? .secondary : .primary)
        }
    }
}

/// "Скільки разів готуватимете «…» цього тижня?" with 1–5 and another number (BOT_SPEC §4.2 B,
/// §7.12–7.13): a repeated choice replaces the number, invalid input is explained.
struct TimesSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    var recipe: Recipe
    @State private var custom = ""
    @State private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(L("nutriplan.times.question", recipe.title))
                .font(.headline)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 8) {
                ForEach(1...5, id: \.self) { n in
                    let current = model.times(of: recipe.id) == n
                    Button { choose(n) } label: {
                        Text("\(n)").font(.headline).frame(maxWidth: .infinity, minHeight: 34)
                    }
                    .buttonStyle(.bordered)
                    .tint(current ? .nutriAccent : .secondary)
                }
            }
            HStack {
                TextField(L("nutriplan.times.other"), text: $custom)
                    .keyboardType(.numberPad)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit(chooseCustom)
                Button(L("nutriplan.common.ok"), action: chooseCustom)
                    .buttonStyle(.borderedProminent)
                    .disabled(custom.isEmpty)
            }
            if let error {
                Text(error).font(.caption).foregroundStyle(.red)
            }
            if model.times(of: recipe.id) != nil {
                Button(L("nutriplan.plan.removeDish"), role: .destructive) {
                    model.removeFromDraft(recipe.id)
                    dismiss()
                }
                .font(.subheadline)
            }
        }
        .padding(20)
        .onAppear { custom = model.times(of: recipe.id).map { $0 > 5 ? String($0) : "" } ?? "" }
    }

    private func choose(_ n: Int) {
        model.setTimes(n, for: recipe.id)
        dismiss()
    }

    private func chooseCustom() {
        guard let n = ShoppingCalculator.parseTimes(custom) else {
            error = L("nutriplan.times.invalid", timesRange.upperBound)
            return
        }
        choose(n)
    }
}

/// Recipe list to add dishes to the plan (Screen A): search, tags, selected ones marked "✅ ×N".
struct RecipePickerSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var tag: String?
    @State private var timesFor: Recipe?

    var body: some View {
        NavigationStack {
            List {
                ForEach(filtered) { recipe in
                    let times = model.times(of: recipe.id)
                    HStack {
                        Image(systemName: times == nil ? "circle" : "checkmark.circle.fill")
                            .foregroundStyle(times == nil ? Color.secondary : Color.nutriAccent)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(recipe.title).font(.subheadline)
                            if !recipe.tags.isEmpty {
                                Text(recipe.tagList.joined(separator: " · ")).font(.caption2).foregroundStyle(.secondary)
                            }
                        }
                        Spacer()
                        if let times {
                            Text("×\(times)").font(.subheadline.monospacedDigit().weight(.semibold)).foregroundStyle(Color.nutriAccent)
                        }
                    }
                    .contentShape(Rectangle())
                    .onTapGesture { timesFor = recipe }
                    .swipeActions {
                        if times != nil {
                            Button(L("nutriplan.common.remove"), role: .destructive) { model.removeFromDraft(recipe.id) }
                        } else {
                            Button("×1") { model.setTimes(1, for: recipe.id) }.tint(.nutriAccent)
                        }
                    }
                }
            }
            .listStyle(.plain)
            .safeAreaInset(edge: .top) {
                if !model.tags.isEmpty {
                    ChipBar(items: model.tags, selection: $tag) { $0 }
                        .background(.bar)
                }
            }
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always))
            .navigationTitle(L("nutriplan.plan.pickTitle"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(L("nutriplan.common.done")) { dismiss() }
                }
            }
            .sheet(item: $timesFor) { recipe in
                TimesSheet(recipe: recipe).environment(model)
                    .presentationDetents([.height(260)])
            }
            .overlay {
                if filtered.isEmpty {
                    ContentUnavailableView.search(text: query)
                }
            }
        }
    }

    private var filtered: [Recipe] {
        model.activeRecipes.filter { recipe in
            (tag == nil || recipe.tagList.contains(tag!)) && RecipeSearch.matches(recipe, query: query, products: model.library.productsByID)
        }
    }
}

enum RecipeSearch {
    /// By title, tags, ingredient names and linked product names.
    static func matches(_ recipe: Recipe, query: String, products: [Int64: Product]) -> Bool {
        let q = query.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return true }
        if recipe.title.localizedCaseInsensitiveContains(q) || recipe.tags.localizedCaseInsensitiveContains(q) { return true }
        return recipe.ingredients.contains { ing in
            ing.nameRaw.localizedCaseInsensitiveContains(q) || (ing.productID.flatMap { products[$0]?.nameCZ.localizedCaseInsensitiveContains(q) } ?? false)
        }
    }
}
