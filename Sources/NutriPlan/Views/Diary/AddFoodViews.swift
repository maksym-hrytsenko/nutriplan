import SwiftUI
import PhotosUI
import NutriPlanCore

/// Screens inside the "add food" sheet.
enum AddRoute: Hashable {
    case review
    case editor(DiaryEntry)
    case base
    case recipes
    case recent
    case barcode
    case amount(DiaryItem)
}

/// "Add food": photo, description (typed or dictated), barcode, food base, recipes, recent and
/// favourites, "same as yesterday". Cheapest first: base and barcode need no AI.
struct AddFoodSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(DiaryModel.self) private var diary
    @Environment(\.dismiss) private var dismiss
    @State private var meal = Meal.suggested(for: Date())
    @State private var text = ""
    @State private var photoItem: PhotosPickerItem?
    @State private var showCamera = false
    @State private var path: [AddRoute] = []

    var body: some View {
        NavigationStack(path: $path) {
            chooser
                .navigationTitle(L("nutriplan.diary.add"))
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button(L("nutriplan.common.cancel")) { dismiss() } }
                }
                .navigationDestination(for: AddRoute.self) { route in
                    destination(route)
                }
        }
        .onAppear { meal = Meal.suggested(for: diary.newEntryDate) }
        .onDisappear { diary.estimation = nil }
        .onChange(of: diary.estimation) { _, state in
            if case .review = state, path.last != .review { path.append(.review) }
        }
        .onChange(of: photoItem) { _, item in
            guard let item else { return }
            Task {
                if let data = try? await item.loadTransferable(type: Data.self) { diary.estimate(photo: data, text: text) }
                photoItem = nil
            }
        }
        .fullScreenCover(isPresented: $showCamera) {
            CameraPicker { data in diary.estimate(photo: data, text: text) }.ignoresSafeArea()
        }
    }

    @ViewBuilder
    private var chooser: some View {
        switch diary.estimation {
        case .processing(let photo, let refining)?:
            VStack(spacing: 12) {
                ProgressView()
                Text(refining ? L("nutriplan.diary.refining") : photo ? L("nutriplan.diary.readingPhoto") : L("nutriplan.diary.readingText"))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                Button(L("nutriplan.common.cancel")) { diary.estimation = nil }.font(.subheadline)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        case .failed(let message)?:
            ContentUnavailableView {
                Label(L("nutriplan.diary.estimateFailed"), systemImage: "exclamationmark.triangle")
            } description: {
                Text(message)
            } actions: {
                Button(L("nutriplan.common.ok")) { diary.estimation = nil }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
            }
        default:
            form
        }
    }

    private var form: some View {
        Form {
            Picker(L("nutriplan.diary.meal"), selection: $meal) {
                ForEach(Meal.allCases, id: \.self) { Text(L("nutriplan.meal.\($0.rawValue)")).tag($0) }
            }

            Section {
                // Grows with the text (no upper limit), so the whole description stays visible.
                TextField(L("nutriplan.diary.describe"), text: $text, axis: .vertical)
                    .lineLimit(3...)
                    .font(.subheadline)
                Button(L("nutriplan.diary.parse"), systemImage: "text.magnifyingglass") {
                    diary.estimate(photo: nil, text: text)
                }
                .disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                HStack(spacing: 10) {
                    if UIImagePickerController.isSourceTypeAvailable(.camera) {
                        Button { showCamera = true } label: { Label(L("nutriplan.diary.takePhoto"), systemImage: "camera") }
                            .buttonStyle(.bordered)
                    }
                    PhotosPicker(selection: $photoItem, matching: .images) {
                        Label(L("nutriplan.diary.fromLibrary"), systemImage: "photo")
                    }
                    .buttonStyle(.bordered)
                }
                .font(.subheadline)
            } header: {
                Text(L("nutriplan.diary.byText"))
            } footer: {
                Text(aiFooter + "\n" + L("nutriplan.diary.textFooter"))
            }

            Section(L("nutriplan.diary.quick")) {
                NavigationLink(value: AddRoute.barcode) { Label(L("nutriplan.diary.barcode"), systemImage: "barcode.viewfinder") }
                NavigationLink(value: AddRoute.base) { Label(L("nutriplan.diary.base"), systemImage: "books.vertical") }
                NavigationLink(value: AddRoute.recipes) { Label(L("nutriplan.diary.recipes"), systemImage: "book") }
                NavigationLink(value: AddRoute.recent) { Label(L("nutriplan.diary.recent"), systemImage: "clock.arrow.circlepath") }
                Button {
                    let count = diary.repeatPreviousDay()
                    model.toast = count > 0 ? L("nutriplan.diary.copied", count) : L("nutriplan.diary.nothingYesterday")
                    dismiss()
                } label: {
                    Label(L("nutriplan.diary.sameAsYesterday"), systemImage: "arrow.uturn.backward")
                }
            }
        }
    }

    private var aiFooter: String {
        if diary.mockAI { return L("nutriplan.diary.aiMock") }
        if !diary.aiReady { return L("nutriplan.diary.aiOff") }
        return diary.aiMode == .economy ? L("nutriplan.diary.aiEconomy") : L("nutriplan.diary.aiMain", diary.mainModel.title)
    }

    @ViewBuilder
    private func destination(_ route: AddRoute) -> some View {
        switch route {
        case .review:
            if case .review(let draft) = diary.estimation {
                EstimateReviewView(draft: draft) { entry in path.append(.editor(entry)) }
            } else {
                ProgressView()
            }
        case .editor(let entry):
            EntryEditorView(entry: withMeal(entry), pendingPhoto: reviewPhoto) { dismiss() }
        case .base:
            BaseSearchView { item in path.append(.amount(item)) }
        case .amount(let item):
            FoodAmountView(item: item) { chosen in
                path.append(.editor(DiaryEntry(eatenAt: diary.newEntryDate, meal: meal, title: chosen.name, items: [chosen])))
            }
        case .recipes:
            RecipePortionView(meal: meal) { dismiss() }
        case .recent:
            RecentEntriesView { dismiss() }
        case .barcode:
            BarcodeView { item in path.append(.amount(item)) }
        }
    }

    private func withMeal(_ entry: DiaryEntry) -> DiaryEntry {
        var copy = entry
        copy.meal = entry.isDrink ? .drinks : meal
        return copy
    }

    private var reviewPhoto: Data? {
        if case .review(let draft) = diary.estimation { return draft.photoJPEG }
        return nil
    }
}

/// The AI's variants: probability, energy and weight ranges, components. A component can be
/// swiped away or tapped to change its portion right here; the next screen edits everything else.
struct EstimateReviewView: View {
    @Environment(DiaryModel.self) private var diary
    var draft: EstimateDraft
    var onPick: (DiaryEntry) -> Void
    @State private var selected = 0
    /// The user's changes per variant id: removed components and new weights.
    @State private var edited: [Int: [FoodEstimate.Item]] = [:]
    @State private var editing: PortionTarget?

    private struct PortionTarget: Identifiable {
        var variant: Int
        var index: Int
        var id: String { "\(variant).\(index)" }
    }

    private func withEdits(_ variant: FoodEstimate.Variant) -> FoodEstimate.Variant {
        var copy = variant
        copy.items = edited[variant.id] ?? variant.items
        return copy
    }

    var body: some View {
        let variants = draft.estimate.variants.map(withEdits)
        let current = variants.first { $0.id == selected } ?? variants.first
        List {
            if let jpeg = draft.photoJPEG, let image = UIImage(data: jpeg) {
                Section {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFit()
                        .frame(maxHeight: 170)
                        .frame(maxWidth: .infinity)
                }
            }
            if variants.isEmpty {
                Section { Text(L("nutriplan.diary.nothingFound")).font(.subheadline).foregroundStyle(.secondary) }
            }
            if variants.count > 1 || draft.model != nil {
                Section(L("nutriplan.diary.variants")) {
                    ForEach(variants) { variant in
                        Button { selected = variant.id } label: {
                            HStack(spacing: 10) {
                                Image(systemName: variant.id == (current?.id ?? -1) ? "largecircle.fill.circle" : "circle")
                                    .foregroundStyle(Color.nutriAccent)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(variant.title).font(.subheadline).foregroundStyle(.primary)
                                    Text(L("nutriplan.diary.variantRange", rangeText(variant.kcalRange), rangeText(variant.gramsRange)))
                                        .font(.caption.monospacedDigit())
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                                Text("\(Int((variant.probability * 100).rounded())) %")
                                    .font(.subheadline.monospacedDigit())
                                    .foregroundStyle(.secondary)
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            if let current {
                Section {
                    ForEach(Array(current.items.enumerated()), id: \.offset) { index, part in
                        Button { editing = PortionTarget(variant: current.id, index: index) } label: {
                            HStack {
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(part.item.name).font(.subheadline)
                                    HStack(spacing: 4) {
                                        let unit = part.item.drink ? L("nutriplan.unit.ml") : L("nutriplan.unit.g")
                                        Text(part.gramsMin == part.gramsMax ? "\(Format.number(part.item.grams)) \(unit)"
                                             : "\(Format.number(part.gramsMin))–\(Format.number(part.gramsMax)) \(unit)")
                                            .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                                        if part.item.source != .manual { AccuracyBadge(accuracy: part.item.source) }
                                    }
                                }
                                Spacer()
                                Text(MetricText.value(.kcal, part.item.kcal)).font(.subheadline.monospacedDigit())
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                    .onDelete { offsets in
                        var items = current.items
                        items.remove(atOffsets: offsets)
                        edited[current.id] = items
                    }
                    HStack {
                        Text(L("nutriplan.diary.totals")).font(.subheadline.weight(.semibold))
                        Spacer()
                        Text(MetricText.value(.kcal, current.kcal)).font(.subheadline.weight(.semibold).monospacedDigit())
                    }
                } header: {
                    Text(L("nutriplan.diary.components"))
                } footer: {
                    Text(L("nutriplan.diary.reviewEditHint"))
                }
            }
            if !draft.estimate.questions.isEmpty {
                Section {
                    ForEach(draft.estimate.questions, id: \.self) { Label($0, systemImage: "questionmark.bubble").font(.subheadline) }
                } header: {
                    Text(L("nutriplan.diary.questions"))
                } footer: {
                    Text(L("nutriplan.diary.questionsFooter"))
                }
            }
            Section {
                if let current {
                    Button {
                        onPick(DiaryEntry(eatenAt: diary.newEntryDate, title: current.title, note: draft.note,
                                          items: current.items.map(\.item)))
                    } label: {
                        Label(L("nutriplan.diary.useVariant"), systemImage: "checkmark.circle.fill").font(.headline)
                    }
                }
                if diary.canRefine(draft) {
                    Button(L("nutriplan.diary.refine", diary.mainModel.title), systemImage: "sparkles") { diary.refine() }
                }
                if draft.model == nil, diary.aiReady, let note = draft.note, !note.isEmpty {
                    Button(L("nutriplan.diary.wholeWithAI"), systemImage: "sparkles") { diary.estimateWithAI(text: note) }
                }
            } footer: {
                Text(footerText(current))
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle(L("nutriplan.diary.review"))
        .navigationBarTitleDisplayMode(.inline)
        .onChange(of: draft) { _, _ in
            selected = 0
            edited = [:]
        }
        .sheet(item: $editing) { target in
            if let variant = variants.first(where: { $0.id == target.variant }), target.index < variant.items.count {
                NavigationStack {
                    PortionEditor(part: variant.items[target.index]) { grams in
                        if let grams {
                            var items = variant.items
                            items[target.index] = items[target.index].withGrams(grams)
                            edited[variant.id] = items
                        }
                        editing = nil
                    }
                }
                .presentationDetents([.medium, .large])
            }
        }
    }

    private func rangeText(_ range: ClosedRange<Double>) -> String {
        let low = Format.number(range.lowerBound.rounded(), maxFractionDigits: 0)
        let high = Format.number(range.upperBound.rounded(), maxFractionDigits: 0)
        return low == high ? low : "\(low)–\(high)"
    }

    private func footerText(_ variant: FoodEstimate.Variant?) -> String {
        var lines = [sourceText]
        if draft.model == nil, !diary.lastLearned.isEmpty {
            lines.append(L("nutriplan.diary.learned", diary.lastLearned.joined(separator: ", ")))
        }
        if draft.model == nil, variant?.items.contains(where: { $0.item.name.hasSuffix("≈") }) == true {
            lines.append(L("nutriplan.diary.approxHint"))
        }
        return lines.joined(separator: "\n")
    }

    private var sourceText: String {
        guard let model = draft.model else { return L("nutriplan.diary.sourceOnDevice") }
        if diary.mockAI { return L("nutriplan.diary.aiMock") }
        if draft.fromCache { return L("nutriplan.diary.sourceCache", model.title) }
        return L("nutriplan.diary.sourceModel", model.title, String(format: "%.4f", draft.costUSD))
    }
}

/// One component's portion on the review screen: weight by hand, quick fractions, live nutrients.
struct PortionEditor: View {
    var part: FoodEstimate.Item
    var onDone: (Double?) -> Void
    @State private var grams: Double = 0

    var body: some View {
        let unit = part.item.drink ? L("nutriplan.unit.ml") : L("nutriplan.unit.g")
        let scaled = part.withGrams(grams).item
        Form {
            Section {
                HStack {
                    TextField("0", value: $grams, format: .number.precision(.fractionLength(0...1)))
                        .keyboardType(.decimalPad)
                        .font(.title3.monospacedDigit())
                    Text(unit).foregroundStyle(.secondary)
                }
                Stepper(L("nutriplan.diary.portionStep", Format.number(step), unit), value: $grams, in: 0...5000, step: step)
                    .font(.subheadline)
            } header: {
                Text(part.item.name)
            }
            Section(L("nutriplan.diary.portionQuick")) {
                HStack(spacing: 8) {
                    ForEach([0.25, 0.5, 0.75, 1.5], id: \.self) { factor in
                        Button("×\(Format.number(factor, maxFractionDigits: 2))") { grams = (part.item.grams * factor).rounded() }
                            .buttonStyle(.bordered)
                            .frame(maxWidth: .infinity)
                    }
                }
            }
            Section(L("nutriplan.diary.totals")) {
                ForEach([Nutrient.kcal, .protein, .fat, .carbs, .sugars], id: \.self) { nutrient in
                    InfoRow(title: L("nutriplan.nutrient.\(nutrient.rawValue)"), value: NutrientText.value(nutrient, scaled.nutrients[nutrient]),
                            dimmed: scaled.nutrients[nutrient] == nil)
                }
            }
        }
        .navigationTitle(L("nutriplan.diary.portionTitle"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button(L("nutriplan.common.cancel")) { onDone(nil) } }
            ToolbarItem(placement: .confirmationAction) { Button(L("nutriplan.common.done")) { onDone(grams) }.disabled(grams <= 0) }
        }
        .onAppear { grams = part.item.grams.rounded() }
    }

    /// Steps that fit the portion: 5 g for sauces, 10 g for most food, 50 for big drinks.
    private var step: Double { part.item.grams < 50 ? 5 : part.item.grams < 400 ? 10 : 50 }
}

/// Editing a record (new or saved): title, meal, time, note, items with weights, totals.
struct EntryEditorView: View {
    @Environment(AppModel.self) private var model
    @Environment(DiaryModel.self) private var diary
    @Environment(\.dismiss) private var dismiss
    @State var entry: DiaryEntry
    var pendingPhoto: Data?
    var onDone: () -> Void
    @State private var addingFromBase = false
    @State private var editingItem: Int?
    @State private var confirmDelete = false

    var body: some View {
        let totals = entry.nutrients
        Form {
            Section {
                TextField(L("nutriplan.diary.titlePlaceholder"), text: $entry.title).font(.headline)
                Picker(L("nutriplan.diary.meal"), selection: $entry.meal) {
                    ForEach(Meal.allCases, id: \.self) { Text(L("nutriplan.meal.\($0.rawValue)")).tag($0) }
                }
                DatePicker(L("nutriplan.diary.time"), selection: $entry.eatenAt, in: ...Date().addingTimeInterval(3600))
                TextField(L("nutriplan.diary.photoNote"), text: Binding(get: { entry.note ?? "" }, set: { entry.note = $0.isEmpty ? nil : $0 }), axis: .vertical)
                    .font(.subheadline)
            }

            Section {
                ForEach(Array(entry.items.enumerated()), id: \.offset) { index, item in
                    HStack(spacing: 8) {
                        Button { editingItem = index } label: {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(item.name).font(.subheadline).foregroundStyle(.primary).lineLimit(2)
                                HStack(spacing: 4) {
                                    AccuracyBadge(accuracy: item.source)
                                    Text(MetricText.value(.kcal, item.kcal)).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                                }
                            }
                        }
                        Spacer()
                        TextField("0", value: $entry.items[index].grams, format: .number.precision(.fractionLength(0...1)))
                            .keyboardType(.decimalPad)
                            .multilineTextAlignment(.trailing)
                            .frame(width: 64)
                            .textFieldStyle(.roundedBorder)
                        Text(item.drink ? L("nutriplan.unit.ml") : L("nutriplan.unit.g")).font(.caption).foregroundStyle(.secondary)
                    }
                }
                .onDelete { entry.items.remove(atOffsets: $0) }
                Button(L("nutriplan.diary.addFromBase"), systemImage: "plus") { addingFromBase = true }
                Button(L("nutriplan.diary.addManual"), systemImage: "pencil") {
                    entry.items.append(DiaryItem(name: "", grams: 100, source: .manual))
                    editingItem = entry.items.count - 1
                }
            } header: {
                Text(L("nutriplan.diary.components"))
            }

            Section(L("nutriplan.diary.totals")) {
                ForEach([Nutrient.kcal, .protein, .fat, .saturatedFat, .carbs, .sugars, .addedSugars, .fiber, .salt], id: \.self) { nutrient in
                    InfoRow(title: L("nutriplan.nutrient.\(nutrient.rawValue)"), value: NutrientText.value(nutrient, totals[nutrient]),
                            dimmed: totals[nutrient] == nil)
                }
                if let fluid = totals[.fluid], fluid > 0 { InfoRow(title: L("nutriplan.nutrient.fluid"), value: NutrientText.value(.fluid, fluid)) }
                if let caffeine = totals[.caffeine], caffeine > 0 { InfoRow(title: L("nutriplan.nutrient.caffeine"), value: NutrientText.value(.caffeine, caffeine)) }
                if let alcohol = totals[.alcohol], alcohol > 0 { InfoRow(title: L("nutriplan.nutrient.alcohol"), value: NutrientText.value(.alcohol, alcohol)) }
            }

            Section {
                Toggle(L("nutriplan.diary.favorite"), isOn: $entry.favorite)
                if entry.id != 0 {
                    Button(L("nutriplan.common.delete"), role: .destructive) { confirmDelete = true }
                }
            }
        }
        .navigationTitle(entry.id == 0 ? L("nutriplan.diary.newEntry") : L("nutriplan.diary.editEntry"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button(L("nutriplan.common.save")) { save() }
                    .disabled(entry.items.isEmpty || entry.title.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .sheet(isPresented: $addingFromBase) {
            NavigationStack {
                BaseSearchView { item in
                    entry.items.append(item)
                    addingFromBase = false
                }
                .toolbar { ToolbarItem(placement: .cancellationAction) { Button(L("nutriplan.common.cancel")) { addingFromBase = false } } }
            }
        }
        .sheet(item: Binding(get: { editingItem.map { ItemIndex(index: $0) } }, set: { editingItem = $0?.index })) { box in
            NavigationStack {
                DiaryItemEditor(item: entry.items[box.index]) { updated in
                    if let updated { entry.items[box.index] = updated } else if entry.items[box.index].name.isEmpty { entry.items.remove(at: box.index) }
                    editingItem = nil
                }
            }
        }
        .confirmationDialog(L("nutriplan.diary.deleteTitle"), isPresented: $confirmDelete, titleVisibility: .visible) {
            Button(L("nutriplan.common.delete"), role: .destructive) {
                diary.delete(entry)
                onDone()
            }
        }
    }

    private func save() {
        var value = entry
        value.title = value.title.trimmingCharacters(in: .whitespaces)
        value.items = value.items.filter { !$0.name.trimmingCharacters(in: .whitespaces).isEmpty && $0.grams > 0 }
        if value.isDrink { value.meal = .drinks }
        if value.photo == nil, let pendingPhoto { value.photo = diary.storePhoto(pendingPhoto) }
        if diary.save(value) != nil {
            model.toast = L("nutriplan.diary.saved")
            onDone()
        }
    }

    private struct ItemIndex: Identifiable {
        var index: Int
        var id: Int { index }
    }
}

/// Nutrient values for display (per item or total).
enum NutrientText {
    static func value(_ nutrient: Nutrient, _ value: Double?) -> String {
        guard let value else { return "—" }
        let unit: String
        switch nutrient.unit {
        case .kcal: unit = L("nutriplan.unit.kcal")
        case .g: unit = L("nutriplan.unit.g")
        case .mg: unit = L("nutriplan.unit.mg")
        case .ug: unit = L("nutriplan.unit.ug")
        case .ml: unit = L("nutriplan.unit.ml")
        }
        let digits = nutrient == .kcal || value >= 100 ? 0 : 1
        return "\(Format.number(value, maxFractionDigits: digits)) \(unit)"
    }
}

/// One item: name, weight, processing, fruit/veg flag and nutrients per 100 g.
struct DiaryItemEditor: View {
    @State var item: DiaryItem
    var onDone: (DiaryItem?) -> Void
    @State private var values: [Nutrient: String] = [:]
    private let editable: [Nutrient] = [.kcal, .protein, .fat, .saturatedFat, .carbs, .sugars, .addedSugars, .fiber, .salt, .caffeine, .alcohol]

    var body: some View {
        Form {
            Section {
                TextField(L("nutriplan.diary.itemName"), text: $item.name)
                HStack {
                    Text(L("nutriplan.diary.amount"))
                    Spacer()
                    TextField("0", value: $item.grams, format: .number.precision(.fractionLength(0...1)))
                        .keyboardType(.decimalPad)
                        .multilineTextAlignment(.trailing)
                        .frame(width: 80)
                    Text(item.drink ? L("nutriplan.unit.ml") : L("nutriplan.unit.g")).foregroundStyle(.secondary)
                }
                Picker(L("nutriplan.diary.nova"), selection: Binding(get: { item.nova ?? 0 }, set: { item.nova = $0 == 0 ? nil : $0 })) {
                    Text(L("nutriplan.common.unknown")).tag(0)
                    ForEach(1...4, id: \.self) { Text(L("nutriplan.nova.\($0)")).tag($0) }
                }
                Toggle(L("nutriplan.diary.fruitVeg"), isOn: $item.fruitVeg)
                Toggle(L("nutriplan.diary.isDrink"), isOn: $item.drink)
            } footer: {
                AccuracyBadge(accuracy: item.source)
            }
            Section {
                ForEach(editable, id: \.self) { nutrient in
                    HStack {
                        Text(L("nutriplan.nutrient.\(nutrient.rawValue)"))
                        Spacer()
                        TextField("—", text: Binding(get: { values[nutrient] ?? "" }, set: { values[nutrient] = $0 }))
                            .keyboardType(.decimalPad)
                            .multilineTextAlignment(.trailing)
                            .frame(width: 80)
                    }
                    .font(.subheadline)
                }
            } header: {
                Text(L("nutriplan.diary.per100"))
            } footer: {
                Text(L("nutriplan.diary.per100Footer"))
            }
        }
        .navigationTitle(item.name.isEmpty ? L("nutriplan.diary.addManual") : item.name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button(L("nutriplan.common.cancel")) { onDone(nil) } }
            ToolbarItem(placement: .confirmationAction) {
                Button(L("nutriplan.common.done")) { onDone(applied()) }
                    .disabled(item.name.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .onAppear {
            for nutrient in editable { values[nutrient] = Format.editable(item.per100[nutrient]) }
        }
    }

    private func applied() -> DiaryItem {
        var result = item
        var changed = false
        for nutrient in editable {
            let parsed = Format.parseDecimal(values[nutrient] ?? "")
            if parsed != item.per100[nutrient], !(parsed == nil && item.per100[nutrient] == nil) {
                result.per100[nutrient] = parsed
                changed = true
            }
        }
        if result.drink, result.per100[.fluid] == nil { result.per100[.fluid] = 95 }
        if changed { result.source = .manual }
        return result
    }
}

/// Generic foods and catalog products with nutrition, searchable.
struct BaseSearchView: View {
    @Environment(AppModel.self) private var model
    @Environment(DiaryModel.self) private var diary
    var onPick: (DiaryItem) -> Void
    @State private var query = ""
    /// Open Food Facts results for `onlineQuery`; only on request (the search API is rate-limited).
    @State private var online: [DiaryItem]?
    @State private var onlineQuery = ""
    @State private var searching = false
    @State private var editing: UserFood?

    var body: some View {
        let products = model.activeProducts.filter { $0.hasNutrition && (query.isEmpty || IngredientMatcher.bestMatch(for: query, in: [$0], threshold: 0.3) != nil) }
        let foods = FoodBase.search(query, limit: query.isEmpty ? 200 : 40)
        let queryWords = FoodBase.words(query)
        let own = diary.userFoods.filter { food in
            let names = FoodBase.words(food.name)
            return query.isEmpty || food.name.localizedCaseInsensitiveContains(query)
                || queryWords.allSatisfy { word in names.contains { FoodBase.sameWord(word, $0) } }
        }
        List {
            Section {
                ForEach(own) { food in
                    HStack {
                        Button { onPick(food.item()) } label: {
                            FoodRow(name: food.name, kcal: food.per100[.kcal],
                                    detail: L("nutriplan.food.origin.\(food.origin.rawValue)") + " · \(Format.number(food.portionGrams)) \(food.drink ? L("nutriplan.unit.ml") : L("nutriplan.unit.g"))")
                        }
                        Button { editing = food } label: { Image(systemName: "pencil.circle") }
                            .buttonStyle(.borderless)
                    }
                }
                Button(L("nutriplan.food.add"), systemImage: "plus.circle") {
                    editing = UserFood(name: query.trimmingCharacters(in: .whitespaces))
                }
            } header: {
                Text(L("nutriplan.food.mine"))
            } footer: {
                Text(L("nutriplan.food.mineFooter"))
            }
            if !products.isEmpty {
                Section(L("nutriplan.diary.myProducts")) {
                    ForEach(products.prefix(20)) { product in
                        Button {
                            let grams = product.measureDomain == .count ? (product.avgUnitWeightG ?? 100) : min(product.packageSize, 100)
                            onPick(product.diaryItem(grams: grams))
                        } label: {
                            FoodRow(name: product.displayName, kcal: product.caloriesPer100, detail: L("nutriplan.accuracy.label"))
                        }
                    }
                }
            }
            if !query.trimmingCharacters(in: .whitespaces).isEmpty {
                Section {
                    if searching {
                        ProgressView()
                    } else if let online, online.isEmpty {
                        Text(L("nutriplan.diary.onlineNothing")).font(.subheadline).foregroundStyle(.secondary)
                    } else if let online {
                        ForEach(online) { item in
                            Button { onPick(item) } label: {
                                FoodRow(name: item.name, kcal: item.per100[.kcal],
                                        detail: L("nutriplan.accuracy.label") + " · \(Format.number(item.grams)) \(item.drink ? L("nutriplan.unit.ml") : L("nutriplan.unit.g"))")
                            }
                        }
                    }
                    if online == nil || onlineQuery != query {
                        Button(L("nutriplan.diary.searchOnline", query), systemImage: "globe") { searchOnline() }
                    }
                } header: {
                    Text(L("nutriplan.diary.online"))
                } footer: {
                    Text(L("nutriplan.diary.onlineFooter"))
                }
            }
            Section {
                ForEach(foods) { food in
                    Button { onPick(food.item()) } label: {
                        FoodRow(name: food.name, kcal: food.per100[.kcal], detail: L("nutriplan.portion.\(food.portion)") + " · \(Format.number(food.portionGrams)) \(food.drink ? L("nutriplan.unit.ml") : L("nutriplan.unit.g"))")
                    }
                }
            } header: {
                Text(L("nutriplan.diary.base"))
            } footer: {
                Text(L("nutriplan.diary.baseSource"))
            }
        }
        .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: L("nutriplan.diary.searchFood"))
        .onSubmit(of: .search) { if foods.isEmpty && products.isEmpty && own.isEmpty { searchOnline() } }
        .sheet(item: $editing) { food in
            NavigationStack { UserFoodEditor(food: food) }
        }
        .navigationTitle(L("nutriplan.diary.base"))
        .navigationBarTitleDisplayMode(.inline)
    }
}

extension BaseSearchView {
    fileprivate func searchOnline() {
        let terms = query
        searching = true
        Task {
            online = await diary.searchProducts(terms)
            onlineQuery = terms
            searching = false
        }
    }
}

private struct FoodRow: View {
    var name: String
    var kcal: Double?
    var detail: String

    var body: some View {
        HStack {
            VStack(alignment: .leading, spacing: 1) {
                Text(name).font(.subheadline).foregroundStyle(.primary)
                Text(detail).font(.caption2).foregroundStyle(.secondary)
            }
            Spacer()
            Text(kcal.map { L("nutriplan.diary.kcalPer100", Format.number($0, maxFractionDigits: 0)) } ?? "—")
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
        }
    }
}

/// Amount of one food: portions or grams, with the energy it gives.
struct FoodAmountView: View {
    @State var item: DiaryItem
    var onAdd: (DiaryItem) -> Void

    var body: some View {
        let portion = FoodBase.food(item.foodKey)?.portionGrams
        Form {
            Section {
                Text(item.name).font(.headline)
                HStack {
                    Text(L("nutriplan.diary.amount"))
                    Spacer()
                    TextField("0", value: $item.grams, format: .number.precision(.fractionLength(0...1)))
                        .keyboardType(.decimalPad)
                        .multilineTextAlignment(.trailing)
                        .frame(width: 80)
                        .textFieldStyle(.roundedBorder)
                    Text(item.drink ? L("nutriplan.unit.ml") : L("nutriplan.unit.g")).foregroundStyle(.secondary)
                }
                if let portion {
                    Stepper(L("nutriplan.diary.portions", Format.number(item.grams / portion, maxFractionDigits: 1)),
                            onIncrement: { item.grams = ((item.grams / portion * 2).rounded() + 1) / 2 * portion },
                            onDecrement: { item.grams = max(portion / 2, ((item.grams / portion * 2).rounded() - 1) / 2 * portion) })
                }
            } footer: {
                AccuracyBadge(accuracy: item.source)
            }
            Section {
                ForEach([Nutrient.kcal, .protein, .fat, .carbs, .sugars, .fiber, .salt], id: \.self) { nutrient in
                    InfoRow(title: L("nutriplan.nutrient.\(nutrient.rawValue)"), value: NutrientText.value(nutrient, item.nutrients[nutrient]),
                            dimmed: item.nutrients[nutrient] == nil)
                }
            }
            Section {
                Button(L("nutriplan.diary.addThis"), systemImage: "plus.circle.fill") { onAdd(item) }
                    .disabled(item.grams <= 0)
            }
        }
        .navigationTitle(L("nutriplan.diary.amount"))
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// A portion of one of the user's recipes; dishes of this week's plan come first.
struct RecipePortionView: View {
    @Environment(AppModel.self) private var model
    @Environment(DiaryModel.self) private var diary
    var meal: Meal
    var onDone: () -> Void
    @State private var chosen: Recipe?
    @State private var portions = 1.0

    var body: some View {
        let products = model.library.productsByID
        let planned = Set(model.draft.map(\.recipeID) + (model.currentShopping?.dishes.map(\.recipeID) ?? []))
        let recipes = model.activeRecipes.sorted { (planned.contains($0.id) ? 0 : 1, $0.title) < (planned.contains($1.id) ? 0 : 1, $1.title) }
        List {
            if recipes.isEmpty {
                Text(L("nutriplan.plan.noRecipes")).font(.subheadline).foregroundStyle(.secondary)
            }
            ForEach(recipes) { recipe in
                Button { chosen = recipe; portions = 1 } label: {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 4) {
                                Text(recipe.title).font(.subheadline).foregroundStyle(.primary)
                                if planned.contains(recipe.id) { Image(systemName: "calendar").font(.caption2).foregroundStyle(Color.nutriAccent) }
                            }
                            Text(portionText(recipe, products)).font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        if chosen?.id == recipe.id { Image(systemName: "checkmark").foregroundStyle(Color.nutriAccent) }
                    }
                }
            }
        }
        .safeAreaInset(edge: .bottom) {
            if let chosen {
                VStack(spacing: 6) {
                    Stepper(L("nutriplan.diary.portionsOf", Format.number(portions, maxFractionDigits: 1), Format.number(chosen.servings, maxFractionDigits: 1)),
                            value: $portions, in: 0.25...20, step: 0.25)
                        .font(.subheadline)
                    Button {
                        let complete = diary.logRecipe(chosen, portions: portions, meal: meal)
                        model.toast = complete ? L("nutriplan.diary.saved") : L("nutriplan.diary.recipeNoData")
                        onDone()
                    } label: {
                        Label(L("nutriplan.diary.addThis"), systemImage: "plus.circle.fill").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                }
                .padding(12)
                .background(.bar)
            }
        }
        .navigationTitle(L("nutriplan.diary.recipes"))
        .navigationBarTitleDisplayMode(.inline)
    }

    private func portionText(_ recipe: Recipe, _ products: [Int64: Product]) -> String {
        var parts: [String] = []
        if let kcal = DiaryRules.portionKcal(recipe, products: products) { parts.append(MetricText.value(.kcal, kcal)) }
        if let cost = DiaryRules.portionCost(recipe, products: products) { parts.append(Format.approxPrice(cost)) }
        parts.append(L("nutriplan.recipe.servingsShort", Format.number(recipe.servings, maxFractionDigits: 1)))
        return parts.joined(separator: " · ")
    }
}

/// Favourites and recent records: one tap logs the same again, with no AI.
struct RecentEntriesView: View {
    @Environment(AppModel.self) private var model
    @Environment(DiaryModel.self) private var diary
    var onDone: () -> Void

    var body: some View {
        let favorites = diary.favoriteEntries
        let recent = diary.recentEntries
        List {
            if favorites.isEmpty && recent.isEmpty {
                Text(L("nutriplan.diary.noRecent")).font(.subheadline).foregroundStyle(.secondary)
            }
            if !favorites.isEmpty {
                Section(L("nutriplan.diary.favorites")) { rows(favorites) }
            }
            if !recent.isEmpty {
                Section(L("nutriplan.diary.recentTitle")) { rows(recent) }
            }
        }
        .navigationTitle(L("nutriplan.diary.recent"))
        .navigationBarTitleDisplayMode(.inline)
    }

    private func rows(_ entries: [DiaryEntry]) -> some View {
        ForEach(entries) { entry in
            Button {
                diary.repeatEntry(entry)
                model.toast = L("nutriplan.diary.saved")
                onDone()
            } label: {
                HStack {
                    Text(entry.title).font(.subheadline).foregroundStyle(.primary)
                    Spacer()
                    Text(entry.isDrink ? MetricText.value(.fluid, entry.fluid) : MetricText.value(.kcal, entry.kcal))
                        .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                }
            }
        }
    }
}
