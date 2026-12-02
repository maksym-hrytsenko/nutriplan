import SwiftUI
import UniformTypeIdentifiers
import NutriPlanCore

/// "📦 Моя база товарів": search, category and data-gap filters, quick add, CSV import/export
/// (in the bot the catalog was read-only and filled in the database directly, BOT_SPEC §4.3).
struct ProductsView: View {
    @Environment(AppModel.self) private var model
    @State private var query = ""
    @State private var filter: ProductFilter?
    @State private var editing: Product?
    @State private var importing = false
    @State private var exportFile: CSVFile?

    var body: some View {
        let products = filtered
        let groups = Dictionary(grouping: products) { $0.category?.trimmingCharacters(in: .whitespaces).nilIfEmpty ?? L("nutriplan.product.noCategory") }
        List {
            ForEach(groups.keys.sorted(), id: \.self) { category in
                Section(category) {
                    ForEach(groups[category] ?? []) { product in
                        NavigationLink(value: Route.product(product.id)) { ProductRow(product: product) }
                            .swipeActions {
                                Button(L("nutriplan.common.edit")) { editing = product }.tint(.nutriAccent)
                            }
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
        .environment(\.defaultMinListRowHeight, 36)
        .safeAreaInset(edge: .top) {
            if !model.activeProducts.isEmpty {
                ChipBar(items: model.categories.map(ProductFilter.category) + [.noPrice, .noNutrition], selection: $filter) { $0.title }
                    .background(.bar)
            }
        }
        .searchable(text: $query)
        .navigationTitle(L("nutriplan.tab.products"))
        .navigationBarTitleDisplayMode(.inline)
        .overlay {
            if model.activeProducts.isEmpty {
                VStack(spacing: 0) {
                    EmptyState(symbol: "shippingbox", title: L("nutriplan.products.emptyTitle"), message: L("nutriplan.products.emptyMessage"),
                               actionTitle: L("nutriplan.product.new")) { editing = Product(nameCZ: "", packageSize: 0) }
                    HStack {
                        Button(L("nutriplan.csv.import")) { importing = true }
                        Text("·").foregroundStyle(.secondary)
                        Button(L("nutriplan.data.sample")) { model.write { try $0.addSampleData() } }
                    }
                    .font(.subheadline)
                    .padding(.bottom, 40)
                }
            } else if products.isEmpty {
                ContentUnavailableView.search(text: query)
            }
        }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button(L("nutriplan.product.new"), systemImage: "plus") { editing = Product(nameCZ: "", packageSize: 0) }
                    Button(L("nutriplan.csv.import"), systemImage: "square.and.arrow.down") { importing = true }
                    Button(L("nutriplan.csv.export"), systemImage: "square.and.arrow.up") {
                        exportFile = CSVFile(text: ProductCSV.export(model.library.products))
                    }
                } label: { Image(systemName: "plus") }
            }
        }
        .sheet(item: $editing) { product in
            ProductEditorView(product: product).environment(model)
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.commaSeparatedText, .plainText]) { result in
            if case .success(let url) = result { model.importCSVFile(url) }
        }
        .fileExporter(isPresented: Binding(get: { exportFile != nil }, set: { if !$0 { exportFile = nil } }),
                      document: exportFile, contentType: .commaSeparatedText, defaultFilename: "nutriplan-products") { _ in }
    }

    private var filtered: [Product] {
        let q = query.trimmingCharacters(in: .whitespaces)
        return model.activeProducts.filter { product in
            guard q.isEmpty || product.searchText.localizedCaseInsensitiveContains(q) else { return false }
            switch filter {
            case .none: return true
            case .category(let c): return product.category?.trimmingCharacters(in: .whitespaces) == c
            case .noPrice: return product.priceCZK == nil
            case .noNutrition: return !product.hasNutrition || (product.measureDomain == .count && product.avgUnitWeightG == nil)
            }
        }
    }
}

enum ProductFilter: Hashable {
    case category(String)
    case noPrice
    case noNutrition

    var title: String {
        switch self {
        case .category(let c): c
        case .noPrice: L("nutriplan.products.filterNoPrice")
        case .noNutrition: L("nutriplan.products.filterNoNutrition")
        }
    }
}

struct ProductRow: View {
    var product: Product

    var body: some View {
        HStack {
            VStack(alignment: .leading, spacing: 1) {
                Text(product.nameCZ).font(.subheadline)
                Text([product.brand, Format.quantity(product.packageSize, product.measureDomain)].compactMap { $0?.nilIfEmpty }.joined(separator: " · "))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            if !product.hasNutrition {
                Image(systemName: "leaf").font(.caption2).foregroundStyle(.tertiary)
            }
            Text(Format.price(product.priceCZK))
                .font(.subheadline.monospacedDigit())
                .foregroundStyle(product.priceCZK == nil ? .secondary : .primary)
        }
    }
}

/// Product card: package, price, nutrition per 100 g ("невідомо" for missing values), links.
struct ProductDetailView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    var productID: Int64
    @State private var editing: Product?
    @State private var confirmDelete = false

    var body: some View {
        if let product = model.library.product(productID) {
            let usedIn = model.activeRecipes.filter { $0.ingredients.contains { $0.productID == productID } }
            List {
                Section {
                    if let brand = product.brand { InfoRow(title: L("nutriplan.product.brand"), value: brand) }
                    InfoRow(title: L("nutriplan.product.package"), value: Format.quantity(product.packageSize, product.measureDomain))
                    if product.measureDomain == .count {
                        InfoRow(title: L("nutriplan.product.unitWeight"),
                                value: product.avgUnitWeightG.map { Format.quantity($0, .weight) } ?? L("nutriplan.common.unknown"),
                                dimmed: product.avgUnitWeightG == nil)
                    }
                    InfoRow(title: L("nutriplan.product.price"), value: Format.price(product.priceCZK), dimmed: product.priceCZK == nil)
                    InfoRow(title: L("nutriplan.product.category"), value: product.category ?? L("nutriplan.product.noCategory"), dimmed: product.category == nil)
                    if product.archived {
                        Label(L("nutriplan.product.archived"), systemImage: "archivebox").font(.subheadline).foregroundStyle(.secondary)
                    }
                }
                Section(L("nutriplan.product.nutrition")) {
                    nutrient(L("nutriplan.nutrient.kcal"), product.caloriesPer100, unit: L("nutriplan.unit.kcal"))
                    nutrient(L("nutriplan.nutrient.protein"), product.proteinPer100, unit: L("nutriplan.unit.g"))
                    nutrient(L("nutriplan.nutrient.fat"), product.fatPer100, unit: L("nutriplan.unit.g"))
                    nutrient(L("nutriplan.nutrient.carbs"), product.carbsPer100, unit: L("nutriplan.unit.g"))
                    if product.fiberPer100 != nil || product.sugarsPer100 != nil || product.saturatedFatPer100 != nil || product.saltPer100 != nil {
                        nutrient(L("nutriplan.nutrient.saturated_fat"), product.saturatedFatPer100, unit: L("nutriplan.unit.g"))
                        nutrient(L("nutriplan.nutrient.sugars"), product.sugarsPer100, unit: L("nutriplan.unit.g"))
                        nutrient(L("nutriplan.nutrient.fiber"), product.fiberPer100, unit: L("nutriplan.unit.g"))
                        nutrient(L("nutriplan.nutrient.salt"), product.saltPer100, unit: L("nutriplan.unit.g"))
                    }
                    if let barcode = product.barcode { InfoRow(title: L("nutriplan.product.barcode"), value: barcode) }
                }
                if let aliases = product.aliases {
                    Section(L("nutriplan.product.aliases")) { Text(aliases).font(.subheadline) }
                }
                Section {
                    if let url = model.tescoURL(for: product) {
                        Button { openURL(url) } label: { Label(L("nutriplan.product.openTesco"), systemImage: "safari") }
                    }
                }
                if !usedIn.isEmpty {
                    Section(L("nutriplan.product.usedIn")) {
                        ForEach(usedIn) { recipe in
                            NavigationLink(recipe.title, value: Route.recipe(recipe.id)).font(.subheadline)
                        }
                    }
                }
            }
            .listStyle(.insetGrouped)
            .navigationTitle(product.nameCZ)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Button(L("nutriplan.common.edit"), systemImage: "pencil") { editing = product }
                        if product.archived {
                            Button(L("nutriplan.common.restore"), systemImage: "arrow.uturn.backward") {
                                var restored = product
                                restored.archived = false
                                model.write { try $0.save(restored) }
                            }
                        } else {
                            Button(L("nutriplan.common.delete"), systemImage: "trash", role: .destructive) { confirmDelete = true }
                        }
                    } label: { Image(systemName: "ellipsis.circle") }
                }
            }
            .sheet(item: $editing) { product in
                ProductEditorView(product: product).environment(model)
            }
            .confirmationDialog(L("nutriplan.product.deleteTitle"), isPresented: $confirmDelete, titleVisibility: .visible) {
                Button(L("nutriplan.common.delete"), role: .destructive) {
                    let result = model.write { try $0.remove(productID: product.id) }
                    if result == .archived { model.toast = L("nutriplan.product.archivedToast") }
                    dismiss()
                }
                Button(L("nutriplan.common.no"), role: .cancel) {}
            } message: {
                Text(L("nutriplan.product.deleteMessage"))
            }
        } else {
            ContentUnavailableView(L("nutriplan.product.missing"), systemImage: "shippingbox")
        }
    }

    private func nutrient(_ title: String, _ value: Double?, unit: String) -> some View {
        InfoRow(title: title, value: value.map { "\(Format.number($0)) \(unit)" } ?? L("nutriplan.common.unknown"), dimmed: value == nil)
    }
}

/// Quick product form: only the Czech name and package size are required.
struct ProductEditorView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let original: Product
    var onSaved: (Int64) -> Void

    @State private var name: String
    @State private var brand: String
    @State private var domain: MeasureDomain
    @State private var packageSize: String
    @State private var unitWeight: String
    @State private var price: String
    @State private var kcal: String
    @State private var protein: String
    @State private var fat: String
    @State private var carbs: String
    @State private var saturatedFat: String
    @State private var sugars: String
    @State private var fiber: String
    @State private var salt: String
    @State private var barcode: String
    @State private var category: String
    @State private var aliases: String
    @State private var tescoURL: String

    init(product: Product, onSaved: @escaping (Int64) -> Void = { _ in }) {
        original = product
        self.onSaved = onSaved
        _name = State(initialValue: product.nameCZ)
        _brand = State(initialValue: product.brand ?? "")
        _domain = State(initialValue: product.measureDomain)
        _packageSize = State(initialValue: product.packageSize > 0 ? Format.editable(product.packageSize) : "")
        _unitWeight = State(initialValue: Format.editable(product.avgUnitWeightG))
        _price = State(initialValue: Format.editable(product.priceCZK))
        _kcal = State(initialValue: Format.editable(product.caloriesPer100))
        _protein = State(initialValue: Format.editable(product.proteinPer100))
        _fat = State(initialValue: Format.editable(product.fatPer100))
        _carbs = State(initialValue: Format.editable(product.carbsPer100))
        _saturatedFat = State(initialValue: Format.editable(product.saturatedFatPer100))
        _sugars = State(initialValue: Format.editable(product.sugarsPer100))
        _fiber = State(initialValue: Format.editable(product.fiberPer100))
        _salt = State(initialValue: Format.editable(product.saltPer100))
        _barcode = State(initialValue: product.barcode ?? "")
        _category = State(initialValue: product.category ?? "")
        _aliases = State(initialValue: product.aliases ?? "")
        _tescoURL = State(initialValue: product.tescoURL ?? "")
    }

    private var size: Double? { Format.parseDecimal(packageSize).flatMap { $0 > 0 ? $0 : nil } }
    private var canSave: Bool { !name.trimmingCharacters(in: .whitespaces).isEmpty && size != nil }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField(L("nutriplan.product.namePlaceholder"), text: $name).font(.headline)
                    TextField(L("nutriplan.product.brand"), text: $brand)
                    Picker(L("nutriplan.product.domain"), selection: $domain) {
                        Text(L("nutriplan.domain.weight")).tag(MeasureDomain.weight)
                        Text(L("nutriplan.domain.count")).tag(MeasureDomain.count)
                    }
                    .pickerStyle(.segmented)
                    numberField(L("nutriplan.product.package"), $packageSize, unit: Format.unit(domain))
                    if domain == .count {
                        numberField(L("nutriplan.product.unitWeight"), $unitWeight, unit: L("nutriplan.unit.g"))
                    }
                    numberField(L("nutriplan.product.price"), $price, unit: "Kč")
                } footer: {
                    Text(domain == .count ? L("nutriplan.product.countHint") : L("nutriplan.product.weightHint"))
                }
                Section(L("nutriplan.product.nutrition")) {
                    numberField(L("nutriplan.nutrient.kcal"), $kcal, unit: L("nutriplan.unit.kcal"))
                    numberField(L("nutriplan.nutrient.protein"), $protein, unit: L("nutriplan.unit.g"))
                    numberField(L("nutriplan.nutrient.fat"), $fat, unit: L("nutriplan.unit.g"))
                    numberField(L("nutriplan.nutrient.carbs"), $carbs, unit: L("nutriplan.unit.g"))
                }
                Section {
                    numberField(L("nutriplan.nutrient.saturated_fat"), $saturatedFat, unit: L("nutriplan.unit.g"))
                    numberField(L("nutriplan.nutrient.sugars"), $sugars, unit: L("nutriplan.unit.g"))
                    numberField(L("nutriplan.nutrient.fiber"), $fiber, unit: L("nutriplan.unit.g"))
                    numberField(L("nutriplan.nutrient.salt"), $salt, unit: L("nutriplan.unit.g"))
                    TextField(L("nutriplan.product.barcode"), text: $barcode)
                        .keyboardType(.numberPad)
                } header: {
                    Text(L("nutriplan.product.diaryData"))
                } footer: {
                    Text(L("nutriplan.product.diaryDataFooter"))
                }
                Section {
                    TextField(L("nutriplan.product.category"), text: $category)
                        .textInputAutocapitalization(.never)
                    if !model.categories.isEmpty {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 6) {
                                ForEach(model.categories, id: \.self) { c in
                                    Button(c) { category = c }
                                        .buttonStyle(.bordered)
                                        .controlSize(.mini)
                                }
                            }
                        }
                    }
                    TextField(L("nutriplan.product.aliasesPlaceholder"), text: $aliases)
                    TextField(L("nutriplan.product.tescoPlaceholder"), text: $tescoURL)
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                } footer: {
                    Text(L("nutriplan.product.aliasesHint"))
                }
            }
            .font(.subheadline)
            .navigationTitle(original.id == 0 ? L("nutriplan.product.new") : L("nutriplan.product.edit"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(L("nutriplan.common.cancel")) { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(L("nutriplan.common.save"), action: save).disabled(!canSave)
                }
            }
        }
    }

    private func numberField(_ title: String, _ text: Binding<String>, unit: String) -> some View {
        HStack {
            Text(title)
            Spacer()
            TextField("—", text: text)
                .keyboardType(.decimalPad)
                .multilineTextAlignment(.trailing)
                .frame(maxWidth: 110)
            Text(unit).foregroundStyle(.secondary).frame(width: 34, alignment: .leading)
        }
    }

    private func save() {
        guard let size else { return }
        var product = original
        product.nameCZ = name.trimmingCharacters(in: .whitespaces)
        product.brand = brand.trimmingCharacters(in: .whitespaces).nilIfEmpty
        product.measureDomain = domain
        product.packageSize = size
        product.avgUnitWeightG = domain == .count ? Format.parseDecimal(unitWeight) : nil
        product.priceCZK = Format.parseDecimal(price)
        product.caloriesPer100 = Format.parseDecimal(kcal)
        product.proteinPer100 = Format.parseDecimal(protein)
        product.fatPer100 = Format.parseDecimal(fat)
        product.carbsPer100 = Format.parseDecimal(carbs)
        product.saturatedFatPer100 = Format.parseDecimal(saturatedFat)
        product.sugarsPer100 = Format.parseDecimal(sugars)
        product.fiberPer100 = Format.parseDecimal(fiber)
        product.saltPer100 = Format.parseDecimal(salt)
        product.barcode = barcode.filter(\.isNumber).nilIfEmpty
        product.category = category.trimmingCharacters(in: .whitespaces).nilIfEmpty
        product.aliases = aliases.trimmingCharacters(in: .whitespaces).nilIfEmpty
        product.tescoURL = tescoURL.trimmingCharacters(in: .whitespaces).nilIfEmpty
        guard let id = model.write({ try $0.save(product) }) else { return }
        dismiss()
        onSaved(id)
    }
}

/// CSV for `fileExporter`.
struct CSVFile: FileDocument, Identifiable {
    static let readableContentTypes: [UTType] = [.commaSeparatedText]
    let id = UUID()
    var text: String

    init(text: String) { self.text = text }

    init(configuration: ReadConfiguration) throws {
        text = String(decoding: configuration.file.regularFileContents ?? Data(), as: UTF8.self)
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: Data(text.utf8))
    }
}
