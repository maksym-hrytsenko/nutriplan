import SwiftUI
import NutriPlanCore

/// The Food tab: the day's records by meal, the main gauges, water, hints, and the way to add
/// food (photo, text, barcode, base, recipes, recent).
struct DiaryView: View {
    @Environment(AppModel.self) private var model
    @Environment(DiaryModel.self) private var diary
    @State private var pickingDate = false

    var body: some View {
        let totals = diary.dayTotals
        let targets = diary.targets
        let gauges = DiaryRules.gauges(totals, targets: targets)
        let byMeal = Dictionary(grouping: diary.entries, by: \.meal)
        List {
            Section {
                DaySummary(totals: totals, gauges: gauges, index: DiaryRules.qualityIndex(totals, targets: targets, dayIsOver: diary.dayIsOver))
            } footer: {
                if !diary.profile.isSet {
                    Button(L("nutriplan.diary.setProfile")) { model.open(.nutritionSettings, in: .diary) }
                        .font(.caption)
                }
            }

            WaterSection(totals: totals, target: targets[.fluid])

            let tips = DiaryRules.suggestions(gauges, dayIsOver: diary.dayIsOver)
            if !tips.isEmpty {
                Section(L("nutriplan.diary.tips")) {
                    ForEach(tips) { tip in
                        Label(tip.text, systemImage: tip.zone == .high ? "arrow.down.circle" : "arrow.up.circle")
                            .font(.subheadline)
                            .foregroundStyle(.primary)
                    }
                }
            }

            if diary.entries.isEmpty {
                Section {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(L("nutriplan.diary.empty")).font(.subheadline).foregroundStyle(.secondary)
                        Button(L("nutriplan.diary.sameAsYesterday"), systemImage: "arrow.uturn.backward") {
                            let count = diary.repeatPreviousDay()
                            model.toast = count > 0 ? L("nutriplan.diary.copied", count) : L("nutriplan.diary.nothingYesterday")
                        }
                        .font(.subheadline)
                    }
                }
            }

            ForEach(Meal.allCases, id: \.self) { meal in
                if let list = byMeal[meal], !list.isEmpty {
                    Section {
                        ForEach(list) { entry in
                            NavigationLink(value: Route.diaryEntry(entry.id)) {
                                DiaryEntryRow(entry: entry)
                            }
                            .swipeActions(edge: .trailing) {
                                Button(role: .destructive) { diary.delete(entry) } label: { Label(L("nutriplan.common.delete"), systemImage: "trash") }
                            }
                            .swipeActions(edge: .leading) {
                                Button { diary.toggleFavorite(entry) } label: {
                                    Label(L("nutriplan.diary.favorite"), systemImage: entry.favorite ? "star.slash" : "star")
                                }
                                .tint(.yellow)
                                Button { diary.repeatEntry(entry) } label: { Label(L("nutriplan.diary.again"), systemImage: "plus.square.on.square") }
                                    .tint(.nutriAccent)
                            }
                        }
                    } header: {
                        HStack {
                            Text(L("nutriplan.meal.\(meal.rawValue)"))
                            Spacer()
                            let kcal = list.reduce(0) { $0 + $1.kcal }
                            Text(meal == .drinks ? MetricText.value(.fluid, list.reduce(0) { $0 + $1.fluid }) : MetricText.value(.kcal, kcal))
                                .monospacedDigit()
                        }
                    }
                }
            }

            Section {
                NavigationLink(value: Route.dayDetails) { Label(L("nutriplan.diary.details"), systemImage: "gauge.with.dots.needle.50percent") }
                NavigationLink(value: Route.trends) { Label(L("nutriplan.diary.trends"), systemImage: "chart.xyaxis.line") }
                NavigationLink(value: Route.orderAnalyses) { Label(L("nutriplan.diary.orderRating"), systemImage: "chart.pie") }
            } footer: {
                DisclaimerText()
            }
        }
        .listStyle(.insetGrouped)
        .environment(\.defaultMinListRowHeight, 34)
        .navigationTitle(L("nutriplan.tab.diary"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .principal) {
                HStack(spacing: 4) {
                    Button { diary.shiftDay(-1) } label: { Image(systemName: "chevron.left") }
                        .accessibilityLabel(L("nutriplan.diary.previousDay"))
                    Button { pickingDate = true } label: {
                        Text(dayTitle).font(.subheadline.weight(.semibold)).frame(minWidth: 110)
                    }
                    .buttonStyle(.plain)
                    Button { diary.shiftDay(1) } label: { Image(systemName: "chevron.right") }
                        .disabled(diary.isToday)
                        .accessibilityLabel(L("nutriplan.diary.nextDay"))
                }
            }
        }
        .safeAreaInset(edge: .bottom) {
            Button { diary.showAddFood = true } label: {
                Label(L("nutriplan.diary.add"), systemImage: "plus.circle.fill")
                    .font(.headline)
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .padding(.horizontal, 16)
            .padding(.bottom, 6)
        }
        .sheet(isPresented: Binding(get: { diary.showAddFood }, set: { diary.showAddFood = $0 })) {
            AddFoodSheet().environment(model).environment(diary)
        }
        .sheet(isPresented: $pickingDate) {
            DayPickerSheet(day: diary.day) { diary.select(day: $0) }
                .presentationDetents([.medium])
        }
    }

    private var dayTitle: String {
        let calendar = Calendar.current
        if calendar.isDateInToday(diary.day) { return L("nutriplan.diary.today") }
        if calendar.isDateInYesterday(diary.day) { return L("nutriplan.diary.yesterday") }
        return Format.dayMonth(diary.day)
    }
}

/// Energy gauge, macros and the quality index of the day.
struct DaySummary: View {
    var totals: DayTotals
    var gauges: [MetricGauge]
    var index: QualityIndex

    var body: some View {
        let byMetric = Dictionary(gauges.map { ($0.metric, $0) }, uniquingKeysWith: { first, _ in first })
        NavigationLink(value: Route.dayDetails) {
            HStack(alignment: .center, spacing: 12) {
                if let kcal = byMetric[.kcal] {
                    VStack(spacing: 0) {
                        SpeedometerView(gauge: kcal, lineWidth: 9)
                            .frame(width: 112, height: 58)
                        Text(MetricText.number(.kcal, kcal.value ?? 0))
                            .font(.title3.weight(.bold).monospacedDigit())
                        Text(L("nutriplan.diary.ofKcal", MetricText.number(.kcal, kcal.target.reference)))
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
                VStack(alignment: .leading, spacing: 5) {
                    ForEach([Metric.protein, .fat, .carbs], id: \.self) { metric in
                        if let gauge = byMetric[metric] { MacroBar(gauge: gauge) }
                    }
                }
                Spacer(minLength: 0)
                IndexRing(score: index.score, size: 50)
            }
            .padding(.vertical, 2)
        }
    }
}

/// "Білки 45 / 62 г" with a thin bar.
struct MacroBar: View {
    var gauge: MetricGauge

    var body: some View {
        let reference = gauge.target.low ?? gauge.target.reference
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 3) {
                Text(MetricText.name(gauge.metric)).font(.caption2).foregroundStyle(.secondary)
                Spacer(minLength: 2)
                Text("\(MetricText.number(gauge.metric, gauge.value ?? 0))/\(MetricText.number(gauge.metric, reference)) \(MetricText.unit(gauge.metric))")
                    .font(.caption2.monospacedDigit())
            }
            ProgressView(value: min(1, (gauge.value ?? 0) / max(reference, 1)))
                .tint(gauge.zone == .unknown ? .secondary : gauge.zone.color)
                .scaleEffect(x: 1, y: 0.7)
        }
        .frame(maxWidth: 150)
    }
}

/// Drinks of the day against the target, with quick buttons.
struct WaterSection: View {
    @Environment(DiaryModel.self) private var diary
    var totals: DayTotals
    var target: Target?

    var body: some View {
        let drunk = totals.value(.fluid) ?? 0
        let goal = target?.reference ?? 2000
        Section {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Image(systemName: "drop.fill").foregroundStyle(.blue)
                    Text(L("nutriplan.diary.water", MetricText.value(.fluid, drunk), MetricText.value(.fluid, goal)))
                        .font(.subheadline.monospacedDigit())
                    Spacer()
                    if let caffeine = totals.value(.caffeine), caffeine > 0 {
                        Text(L("nutriplan.diary.caffeine", MetricText.number(.caffeine, caffeine)))
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(caffeine > 400 ? .red : .secondary)
                    }
                }
                ProgressView(value: min(1, drunk / max(goal, 1))).tint(.blue)
                if totals.otherAppsFluid > 0 {
                    Text(L("nutriplan.diary.waterOtherApps", MetricText.value(.fluid, totals.otherAppsFluid)))
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                HStack(spacing: 6) {
                    if let water = FoodBase.food("water") {
                        ForEach(diary.drinkSizes, id: \.self) { ml in
                            Button("+\(Format.number(ml)) \(L("nutriplan.unit.ml"))") { diary.logDrink(water, ml: ml) }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                                .font(.caption)
                        }
                    }
                    Spacer(minLength: 0)
                    Menu {
                        ForEach(FoodBase.drinks.filter { $0.key != "water" }) { drink in
                            Button("\(drink.name) · \(Format.number(drink.portionGrams)) \(L("nutriplan.unit.ml"))") {
                                diary.logDrink(drink, ml: drink.portionGrams)
                            }
                        }
                    } label: {
                        Label(L("nutriplan.diary.otherDrink"), systemImage: "cup.and.saucer")
                            .font(.caption)
                            .lineLimit(1)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
            }
        }
    }
}

/// A diary record in the day list.
struct DiaryEntryRow: View {
    @Environment(DiaryModel.self) private var diary
    var entry: DiaryEntry

    var body: some View {
        HStack(spacing: 10) {
            if let photo = entry.photo, let image = UIImage(contentsOfFile: diary.photoURL(photo).path) {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
                    .frame(width: 38, height: 38)
                    .clipShape(RoundedRectangle(cornerRadius: 7))
            }
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 4) {
                    Text(entry.title).font(.subheadline).lineLimit(1)
                    if entry.favorite { Image(systemName: "star.fill").font(.caption2).foregroundStyle(.yellow) }
                }
                HStack(spacing: 5) {
                    Text(entry.eatenAt, style: .time).font(.caption2).foregroundStyle(.secondary)
                    AccuracyBadge(accuracy: entry.accuracy)
                }
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 1) {
                Text(entry.isDrink ? MetricText.value(.fluid, entry.fluid) : MetricText.value(.kcal, entry.kcal))
                    .font(.subheadline.monospacedDigit())
                if !entry.isDrink, let protein = entry.nutrients[.protein] {
                    Text(L("nutriplan.diary.proteinShort", Format.number(protein, maxFractionDigits: 0)))
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            }
        }
    }
}

struct DayPickerSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State var day: Date
    var onPick: (Date) -> Void

    var body: some View {
        NavigationStack {
            DatePicker(L("nutriplan.diary.pickDay"), selection: $day, in: ...Date(), displayedComponents: .date)
                .datePickerStyle(.graphical)
                .padding(.horizontal)
                .navigationTitle(L("nutriplan.diary.pickDay"))
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button(L("nutriplan.common.done")) { onPick(day); dismiss() }
                    }
                    ToolbarItem(placement: .cancellationAction) {
                        Button(L("nutriplan.common.cancel")) { dismiss() }
                    }
                }
        }
    }
}
