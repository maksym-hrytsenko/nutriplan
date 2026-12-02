import SwiftUI
import NutriPlanCore

/// Profile for the daily norms, goal, AI for food (mode, limit, test mode, spending), drinks and
/// reminders, privacy and the disclaimer.
struct NutritionSettingsView: View {
    @Environment(AppModel.self) private var model
    @Environment(DiaryModel.self) private var diary
    @State private var profile = NutritionProfile()
    @State private var fluidText = ""
    @State private var sizesText = ""
    @State private var loaded = false

    var body: some View {
        let energy = Targets.energy(profile)
        let month = diary.usage(since: Calendar.current.date(from: Calendar.current.dateComponents([.year, .month], from: Date())) ?? Date())
        Form {
            Section {
                Picker(L("nutriplan.nutrition.sex"), selection: $profile.sex) {
                    ForEach(Sex.allCases, id: \.self) { Text(L("nutriplan.sex.\($0.rawValue)")).tag($0) }
                }
                Stepper(L("nutriplan.nutrition.birthYear", String(profile.birthYear)), value: $profile.birthYear,
                        in: 1920...(Calendar.current.component(.year, from: Date()) - 10))
                Stepper(L("nutriplan.nutrition.height", Format.number(profile.heightCm)), value: $profile.heightCm, in: 120...230, step: 1)
                HStack {
                    Text(L("nutriplan.nutrition.weight"))
                    Spacer()
                    TextField("70", value: $profile.weightKg, format: .number.precision(.fractionLength(0...1)))
                        .keyboardType(.decimalPad)
                        .multilineTextAlignment(.trailing)
                        .frame(width: 70)
                    Text(L("nutriplan.unit.kg")).foregroundStyle(.secondary)
                }
                Picker(L("nutriplan.nutrition.activity"), selection: $profile.activity) {
                    ForEach(Activity.allCases, id: \.self) { Text(L("nutriplan.activity.\($0.rawValue)")).tag($0) }
                }
                Picker(L("nutriplan.nutrition.goal"), selection: $profile.goal) {
                    ForEach(Goal.allCases, id: \.self) { Text(L("nutriplan.goal.\($0.rawValue)")).tag($0) }
                }
            } header: {
                Text(L("nutriplan.nutrition.profile"))
            } footer: {
                VStack(alignment: .leading, spacing: 4) {
                    Text(L("nutriplan.nutrition.energy", MetricText.number(.kcal, energy.need), MetricText.number(.kcal, energy.goal)))
                    Text(L("nutriplan.nutrition.safety", MetricText.number(.kcal, Targets.minimumKcal(profile.sex))))
                    Text(L("nutriplan.nutrition.profilePrivate"))
                }
            }

            Section {
                HStack {
                    Text(L("nutriplan.nutrition.fluidTarget"))
                    Spacer()
                    TextField(Format.number(Targets.fluid(NutritionProfile(sex: profile.sex))), text: $fluidText)
                        .keyboardType(.numberPad)
                        .multilineTextAlignment(.trailing)
                        .frame(width: 80)
                    Text(L("nutriplan.unit.ml")).foregroundStyle(.secondary)
                }
                HStack {
                    Text(L("nutriplan.nutrition.drinkSizes"))
                    Spacer()
                    TextField("250, 330, 500", text: $sizesText)
                        .keyboardType(.numbersAndPunctuation)
                        .multilineTextAlignment(.trailing)
                        .frame(width: 140)
                }
                Toggle(L("nutriplan.nutrition.waterReminders"), isOn: Binding(get: { diary.waterReminders }, set: { diary.waterReminders = $0 }))
            } header: {
                Text(L("nutriplan.nutrition.drinks"))
            } footer: {
                Text(L("nutriplan.nutrition.drinksFooter"))
            }

            Section {
                Picker(L("nutriplan.nutrition.aiMode"), selection: Binding(get: { diary.aiMode }, set: { diary.aiMode = $0 })) {
                    ForEach(FoodAIMode.allCases, id: \.self) { Text(L("nutriplan.aiMode.\($0.rawValue)")).tag($0) }
                }
                Stepper(L("nutriplan.nutrition.dailyLimit", diary.dailyLimit), value: Binding(get: { diary.dailyLimit }, set: { diary.dailyLimit = $0 }), in: 1...200)
                Toggle(L("nutriplan.nutrition.mockAI"), isOn: Binding(get: { diary.mockAI }, set: { diary.mockAI = $0 }))
                InfoRow(title: L("nutriplan.nutrition.usageMonth"), value: L("nutriplan.nutrition.usageValue", month.requests, String(format: "%.2f", month.costUSD)))
                if !model.aiAvailable && !diary.mockAI {
                    Text(L("nutriplan.nutrition.noKey")).font(.caption).foregroundStyle(Color.nutriWarning)
                }
            } header: {
                Text(L("nutriplan.nutrition.ai"))
            } footer: {
                VStack(alignment: .leading, spacing: 4) {
                    Text(L("nutriplan.aiMode.\(diary.aiMode.rawValue).footer", diary.mainModel.title))
                    Text(L("nutriplan.nutrition.privacy"))
                }
            }

            Section {
                Text(L("nutriplan.norms.sources")).font(.caption)
                Text(L("nutriplan.diary.baseSource")).font(.caption)
                Text(L("nutriplan.nutrition.offAttribution")).font(.caption)
            } header: {
                Text(L("nutriplan.nutrition.sources"))
            } footer: {
                DisclaimerText()
            }
        }
        .navigationTitle(L("nutriplan.nutrition.title"))
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            guard !loaded else { return }
            profile = diary.profile
            fluidText = profile.fluidTargetMl.map { Format.editable($0) } ?? ""
            sizesText = diary.drinkSizes.map { Format.editable($0) }.joined(separator: ", ")
            loaded = true
        }
        .onDisappear(perform: persist)
        .onChange(of: profile) { _, _ in persist() }
    }

    private func persist() {
        guard loaded else { return }
        var value = profile
        value.weightKg = min(max(value.weightKg, 30), 300)
        value.fluidTargetMl = Format.parseDecimal(fluidText).flatMap { $0 >= 500 && $0 <= 6000 ? $0 : nil }
        diary.saveProfile(value)
        let sizes = sizesText.split(separator: ",").compactMap { Format.parseDecimal(String($0)) }.filter { $0 > 0 && $0 <= 3000 }
        if !sizes.isEmpty { diary.drinkSizes = sizes }
    }
}
