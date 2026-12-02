import SwiftUI
import PhotosUI
import NutriPlanCore

/// Editable ingredient row (text fields keep what the user types).
struct IngredientDraft: Identifiable, Hashable {
    var id = UUID()
    var nameRaw: String
    var quantity: String
    var unitNote: String
    var productID: Int64?

    init(_ ingredient: RecipeIngredient) {
        nameRaw = ingredient.nameRaw
        quantity = Format.editable(ingredient.quantity == 0 ? nil : ingredient.quantity)
        unitNote = ingredient.unitNote ?? ""
        productID = ingredient.productID
    }

    init() {
        nameRaw = ""
        quantity = ""
        unitNote = ""
    }
}

/// Create or edit a recipe; also the review screen of a recognized photo. Manual linking
/// "ingredient → product" lives here (the bot had none, BOT_SPEC §5.2).
struct RecipeEditorView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let original: Recipe
    var banner: AnyView?
    var onSaved: (Int64) -> Void

    @State private var title: String
    @State private var tags: String
    @State private var instructions: String
    @State private var ingredients: [IngredientDraft]
    @State private var pickingFor: IngredientDraft.ID?
    @State private var servings: Double
    @FocusState private var focusedRow: IngredientDraft.ID?

    init(recipe: Recipe, banner: AnyView? = nil, onSaved: @escaping (Int64) -> Void = { _ in }) {
        original = recipe
        self.banner = banner
        self.onSaved = onSaved
        _title = State(initialValue: recipe.title)
        _tags = State(initialValue: recipe.tags)
        _instructions = State(initialValue: recipe.instructions)
        _ingredients = State(initialValue: recipe.ingredients.map(IngredientDraft.init))
        _servings = State(initialValue: recipe.servings)
    }

    var body: some View {
        NavigationStack {
            Form {
                if let banner { Section { banner } }
                Section {
                    TextField(L("nutriplan.recipe.titlePlaceholder"), text: $title)
                        .font(.headline)
                    TextField(L("nutriplan.recipe.tagsPlaceholder"), text: $tags)
                        .font(.subheadline)
                        .textInputAutocapitalization(.never)
                    Stepper(L("nutriplan.recipe.servings", Format.number(servings, maxFractionDigits: 1)), value: $servings, in: 0.5...30, step: 0.5)
                        .font(.subheadline)
                }
                Section {
                    ForEach($ingredients) { $row in
                        ingredientRow($row)
                    }
                    .onDelete { ingredients.remove(atOffsets: $0) }
                    .onMove { ingredients.move(fromOffsets: $0, toOffset: $1) }
                    Button {
                        let row = IngredientDraft()
                        ingredients.append(row)
                        focusedRow = row.id
                    } label: {
                        Label(L("nutriplan.recipe.addIngredient"), systemImage: "plus.circle.fill").font(.subheadline)
                    }
                } header: {
                    Text(L("nutriplan.recipe.ingredients"))
                } footer: {
                    Text(L("nutriplan.recipe.quantityHint"))
                }
                Section(L("nutriplan.recipe.instructions")) {
                    TextEditor(text: $instructions)
                        .font(.subheadline)
                        .frame(minHeight: 140)
                }
            }
            .navigationTitle(original.id == 0 ? L("nutriplan.recipe.new") : L("nutriplan.recipe.edit"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(L("nutriplan.common.cancel")) { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(L("nutriplan.common.save"), action: save)
                        .disabled(title.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
            .sheet(item: Binding(get: { pickingFor.map(PickerTarget.init) }, set: { pickingFor = $0?.id })) { target in
                let index = ingredients.firstIndex { $0.id == target.id }
                ProductPickerView(selected: index.flatMap { ingredients[$0].productID },
                                  suggestion: index.map { ingredients[$0].nameRaw } ?? "") { productID in
                    if let index { ingredients[index].productID = productID }
                }
                .environment(model)
            }
        }
        .interactiveDismissDisabled()
    }

    private struct PickerTarget: Identifiable {
        var id: UUID
    }

    @ViewBuilder
    private func ingredientRow(_ row: Binding<IngredientDraft>) -> some View {
        let product = model.library.product(row.wrappedValue.productID)
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                TextField(L("nutriplan.recipe.ingredientName"), text: row.nameRaw)
                    .font(.subheadline)
                    .focused($focusedRow, equals: row.wrappedValue.id)
                TextField("0", text: row.quantity)
                    .keyboardType(.decimalPad)
                    .multilineTextAlignment(.trailing)
                    .font(.subheadline.monospacedDigit())
                    .frame(width: 64)
                Text(product.map { Format.unit($0.measureDomain) } ?? "≈")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(width: 22, alignment: .leading)
            }
            HStack(spacing: 6) {
                Button { pickingFor = row.wrappedValue.id } label: {
                    Label(product?.displayName ?? L("nutriplan.recipe.linkProduct"),
                          systemImage: product == nil ? "questionmark.circle" : "link")
                        .font(.caption)
                        .lineLimit(1)
                        .foregroundStyle(product == nil ? Color.nutriWarning : Color.nutriAccent)
                }
                .buttonStyle(.borderless)
                Spacer()
                TextField(L("nutriplan.recipe.unitNote"), text: row.unitNote)
                    .font(.caption)
                    .multilineTextAlignment(.trailing)
                    .frame(maxWidth: 110)
            }
        }
        .padding(.vertical, 2)
    }

    private func save() {
        var recipe = original
        recipe.title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        recipe.tags = Recipe.splitTags(tags).joined(separator: ", ")
        recipe.instructions = instructions.trimmingCharacters(in: .whitespacesAndNewlines)
        recipe.servings = servings
        recipe.ingredients = ingredients.enumerated().compactMap { index, row in
            let name = row.nameRaw.trimmingCharacters(in: .whitespaces)
            guard !name.isEmpty else { return nil }
            return RecipeIngredient(productID: row.productID, nameRaw: name, quantity: max(Format.parseDecimal(row.quantity) ?? 0, 0),
                                    unitNote: row.unitNote.trimmingCharacters(in: .whitespaces).nilIfEmpty, position: index)
        }
        guard let id = model.write({ try $0.save(recipe) }) else { return }
        model.toast = L("nutriplan.recipe.saved")
        dismiss()
        onSaved(id)
    }
}

/// Searchable product list for linking an ingredient, with "no product" and a quick new product.
struct ProductPickerView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    var selected: Int64?
    var suggestion: String
    var onPick: (Int64?) -> Void
    @State private var query = ""
    @State private var newProduct: Product?

    var body: some View {
        NavigationStack {
            List {
                Button {
                    onPick(nil)
                    dismiss()
                } label: {
                    Label(L("nutriplan.recipe.unlink"), systemImage: "link.badge.plus").foregroundStyle(.secondary)
                }
                if let best = IngredientMatcher.bestMatch(for: suggestion, in: model.activeProducts, threshold: 0.3), query.isEmpty {
                    Section(L("nutriplan.recipe.suggested")) { row(best) }
                }
                Section {
                    ForEach(filtered) { row($0) }
                }
            }
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always))
            .navigationTitle(L("nutriplan.recipe.linkProduct"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(L("nutriplan.common.cancel")) { dismiss() } }
                ToolbarItem(placement: .primaryAction) {
                    Button { newProduct = Product(nameCZ: query, packageSize: 0, aliases: suggestion.nilIfEmpty) } label: { Image(systemName: "plus") }
                        .accessibilityLabel(L("nutriplan.product.new"))
                }
            }
            .sheet(item: $newProduct) { product in
                ProductEditorView(product: product) { id in
                    onPick(id)
                    dismiss()
                }
                .environment(model)
            }
        }
    }

    private var filtered: [Product] {
        let q = query.trimmingCharacters(in: .whitespaces)
        return model.activeProducts.filter { q.isEmpty || $0.searchText.localizedCaseInsensitiveContains(q) }
    }

    private func row(_ product: Product) -> some View {
        Button {
            onPick(product.id)
            dismiss()
        } label: {
            HStack {
                VStack(alignment: .leading, spacing: 1) {
                    Text(product.displayName).font(.subheadline).foregroundStyle(.primary)
                    Text(Format.quantity(product.packageSize, product.measureDomain) + " · " + Format.unit(product.measureDomain))
                        .font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                if product.id == selected { Image(systemName: "checkmark").foregroundStyle(Color.nutriAccent) }
            }
        }
    }
}

/// Recognition progress, result review and errors (BOT_SPEC §4.4: success, partial, failure).
struct RecognitionSheet: View {
    @Environment(AppModel.self) private var model
    @State private var photo: PhotosPickerItem?

    var body: some View {
        switch model.recognition {
        case .processing(let onDevice):
            VStack(spacing: 14) {
                ProgressView().controlSize(.large)
                Text(L("nutriplan.recognize.progress")).font(.headline)
                Text(onDevice ? L("nutriplan.recipes.engineDevice") : L("nutriplan.recipes.engineClaude"))
                    .font(.caption).foregroundStyle(.secondary)
                Button(L("nutriplan.common.cancel")) { model.cancelRecognition() }
                    .padding(.top, 8)
            }
            .presentationDetents([.medium])
            .interactiveDismissDisabled()
        case .review(let recognized, let onDevice):
            RecipeEditorView(recipe: Recipe(title: recognized.title, instructions: recognized.instructions,
                                            ingredients: recognized.recipeIngredients),
                             banner: recognized.outcome == .failure ? nil : AnyView(banner(recognized, onDevice: onDevice))) { id in
                model.recognition = nil
                model.open(.recipe(id), in: .recipes, replacing: true)
            }
            .environment(model)
        case .failed(let message, let onDevice):
            VStack(spacing: 12) {
                Image(systemName: "photo.badge.exclamationmark").font(.largeTitle).foregroundStyle(.secondary)
                Text(message).font(.subheadline).multilineTextAlignment(.center)
                retryPicker
                if !onDevice {
                    Button(L("nutriplan.recognize.onDevice")) { model.recognizeLastOnDevice() }
                        .font(.subheadline)
                }
                Button(L("nutriplan.recognize.manual")) {
                    model.recognition = .review(RecognizedRecipe(title: "", instructions: "", ingredients: []), onDevice: true)
                }
                .font(.subheadline)
                Button(L("nutriplan.common.cancel"), role: .cancel) { model.cancelRecognition() }
            }
            .padding(24)
            .presentationDetents([.medium])
        case nil:
            EmptyView()
        }
    }

    private var retryPicker: some View {
        PhotosPicker(selection: $photo, matching: .images) {
            Label(L("nutriplan.recognize.retry"), systemImage: "arrow.clockwise")
        }
        .buttonStyle(.borderedProminent)
        .onChange(of: photo) { _, item in
            guard let item else { return }
            Task {
                if let data = try? await item.loadTransferable(type: Data.self) { model.recognize(data) }
                photo = nil
            }
        }
    }

    @ViewBuilder
    private func banner(_ recognized: RecognizedRecipe, onDevice: Bool) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            switch recognized.outcome {
            case .success, .failure: // .failure never gets a banner, see `body`.
                Label(L("nutriplan.recognize.success"), systemImage: "checkmark.seal").foregroundStyle(Color.nutriAccent)
            case .partial(let noIngredients, let noSteps):
                let missing = [noIngredients ? L("nutriplan.recognize.missingIngredients") : nil,
                               noSteps ? L("nutriplan.recognize.missingSteps") : nil].compactMap { $0 }
                Label(L("nutriplan.recognize.partial", missing.joined(separator: ", ")), systemImage: "exclamationmark.triangle")
                    .foregroundStyle(Color.nutriWarning)
            }
            let unmatched = recognized.ingredients.filter { $0.productID == nil }.count
            if unmatched > 0 {
                Text(L("nutriplan.recognize.unmatched", unmatched)).font(.caption).foregroundStyle(.secondary)
            }
            HStack {
                Text(onDevice ? L("nutriplan.recipes.engineDevice") : L("nutriplan.recipes.engineClaude"))
                    .font(.caption2).foregroundStyle(.secondary)
                Spacer()
                PhotosPicker(selection: $photo, matching: .images) {
                    Label(L("nutriplan.recognize.retry"), systemImage: "arrow.clockwise").font(.caption)
                }
                .onChange(of: photo) { _, item in
                    guard let item else { return }
                    Task {
                        if let data = try? await item.loadTransferable(type: Data.self) { model.recognize(data) }
                        photo = nil
                    }
                }
            }
        }
        .font(.subheadline)
    }
}

/// System camera for photographing a recipe (needs the camera permission).
struct CameraPicker: UIViewControllerRepresentable {
    var onImage: (Data) -> Void
    @Environment(\.dismiss) private var dismiss

    func makeUIViewController(context: Context) -> UIImagePickerController {
        let picker = UIImagePickerController()
        picker.sourceType = .camera
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ controller: UIImagePickerController, context: Context) {}

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        let parent: CameraPicker
        init(_ parent: CameraPicker) { self.parent = parent }

        func imagePickerController(_ picker: UIImagePickerController, didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
            if let image = info[.originalImage] as? UIImage, let data = image.jpegData(compressionQuality: 0.9) {
                parent.onImage(data)
            }
            parent.dismiss()
        }

        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) {
            parent.dismiss()
        }
    }
}
