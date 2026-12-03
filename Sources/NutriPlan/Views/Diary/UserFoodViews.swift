import SwiftUI
import PhotosUI
import NutriPlanCore

/// One food of "My foods": name, portion, values per 100 g, read from a label photo or typed.
struct UserFoodEditor: View {
    @Environment(DiaryModel.self) private var diary
    @Environment(\.dismiss) private var dismiss
    @State var food: UserFood
    @State private var photoItem: PhotosPickerItem?
    @State private var showCamera = false
    @State private var reading = false
    @State private var labelMessage: String?

    /// The values a label carries, in its usual order.
    static let fields: [Nutrient] = [.kcal, .fat, .saturatedFat, .carbs, .sugars, .fiber, .protein, .salt]

    var body: some View {
        Form {
            Section {
                TextField(L("nutriplan.food.name"), text: $food.name)
                HStack {
                    Text(L("nutriplan.food.portion"))
                    Spacer()
                    TextField("100", value: $food.portionGrams, format: .number)
                        .keyboardType(.decimalPad)
                        .multilineTextAlignment(.trailing)
                        .frame(maxWidth: 90)
                    Text(food.drink ? L("nutriplan.unit.ml") : L("nutriplan.unit.g")).foregroundStyle(.secondary)
                }
                Toggle(L("nutriplan.food.drink"), isOn: $food.drink)
            } footer: {
                Text(L("nutriplan.food.origin.\(food.origin.rawValue)"))
            }

            Section {
                HStack(spacing: 10) {
                    if UIImagePickerController.isSourceTypeAvailable(.camera) {
                        Button { showCamera = true } label: { Label(L("nutriplan.food.labelPhoto"), systemImage: "camera") }
                            .buttonStyle(.bordered)
                    }
                    PhotosPicker(selection: $photoItem, matching: .images) {
                        Label(L("nutriplan.food.labelLibrary"), systemImage: "photo")
                    }
                    .buttonStyle(.bordered)
                }
                .font(.subheadline)
                if reading {
                    Label(L("nutriplan.food.labelReading"), systemImage: "text.viewfinder").font(.subheadline).foregroundStyle(.secondary)
                } else if let labelMessage {
                    Text(labelMessage).font(.subheadline).foregroundStyle(.secondary)
                }
            } footer: {
                Text(L("nutriplan.food.labelFooter"))
            }

            Section(L("nutriplan.food.per100")) {
                ForEach(Self.fields, id: \.self) { nutrient in
                    HStack {
                        Text(L("nutriplan.nutrient.\(nutrient.rawValue)"))
                        Spacer()
                        TextField("—", value: value(nutrient), format: .number)
                            .keyboardType(.decimalPad)
                            .multilineTextAlignment(.trailing)
                            .frame(maxWidth: 90)
                        Text(nutrient == .kcal ? "kcal" : L("nutriplan.unit.g")).foregroundStyle(.secondary).frame(width: 34, alignment: .leading)
                    }
                }
            }

            if food.id != 0 {
                Section {
                    Button(L("nutriplan.common.delete"), role: .destructive) {
                        diary.delete(food)
                        dismiss()
                    }
                }
            }
        }
        .navigationTitle(L("nutriplan.food.title"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button(L("nutriplan.common.cancel")) { dismiss() } }
            ToolbarItem(placement: .confirmationAction) {
                Button(L("nutriplan.common.save")) {
                    diary.save(food)
                    dismiss()
                }
                .disabled(food.name.trimmingCharacters(in: .whitespaces).isEmpty || food.per100[.kcal] == nil)
            }
        }
        .onChange(of: photoItem) { _, item in
            guard let item else { return }
            Task {
                if let data = try? await item.loadTransferable(type: Data.self) { await readLabel(data) }
                photoItem = nil
            }
        }
        .fullScreenCover(isPresented: $showCamera) {
            CameraPicker { data in Task { await readLabel(data) } }.ignoresSafeArea()
        }
    }

    private func value(_ nutrient: Nutrient) -> Binding<Double?> {
        Binding(get: { food.per100[nutrient] }, set: { food.per100[nutrient] = $0 })
    }

    private func readLabel(_ data: Data) async {
        reading = true
        defer { reading = false }
        let jpeg = ImageTools.preparedJPEG(data, maxSide: 2400) ?? data
        let lines = (try? await TextRecognizer.lines(imageJPEG: jpeg)) ?? []
        let read = NutritionLabel.parse(lines: lines)
        let found = Self.fields.filter { read[$0] != nil }
        guard !found.isEmpty else {
            labelMessage = L("nutriplan.food.labelNothing")
            return
        }
        for nutrient in found { food.per100[nutrient] = read[nutrient] }
        food.origin = .label
        labelMessage = L("nutriplan.food.labelRead", found.count)
    }
}
