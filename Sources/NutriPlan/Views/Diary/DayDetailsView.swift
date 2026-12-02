import SwiftUI
import Charts
import NutriPlanCore

/// All gauges of the day, the quality index and what it consists of, hints and the norms used.
struct DayDetailsView: View {
    @Environment(AppModel.self) private var model
    @Environment(DiaryModel.self) private var diary

    var body: some View {
        let totals = diary.dayTotals
        let targets = diary.targets
        let index = DiaryRules.qualityIndex(totals, targets: targets, dayIsOver: diary.dayIsOver)
        let main = DiaryRules.gauges(totals, targets: targets, metrics: Metric.main)
        let micro = DiaryRules.gauges(totals, targets: targets, metrics: Metric.micro)
        let start = Calendar.current.date(byAdding: .day, value: -6, to: diary.day) ?? diary.day
        let week = DiaryRules.averageScore(diary.totals(from: start, to: diary.day), targets: targets)
        let columns = [GridItem(.flexible(), spacing: 6), GridItem(.flexible(), spacing: 6), GridItem(.flexible(), spacing: 6)]
        List {
            Section {
                HStack(spacing: 14) {
                    IndexRing(score: index.score, size: 64)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(L("nutriplan.index.title")).font(.headline)
                        Text(index.components.isEmpty ? L("nutriplan.index.noData")
                             : L("nutriplan.index.evaluated", index.components.count, QualityIndex.maxComponents))
                            .font(.caption).foregroundStyle(.secondary)
                        if !diary.dayIsOver, !index.components.isEmpty {
                            Text(L("nutriplan.index.inProgress")).font(.caption2).foregroundStyle(.secondary)
                        }
                        if let week { Text(L("nutriplan.index.week", week)).font(.caption.weight(.medium)) }
                    }
                }
                ForEach(index.components) { component in
                    HStack(spacing: 8) {
                        Text(MetricText.name(component.metric)).font(.caption).lineLimit(1).minimumScaleFactor(0.75)
                            .frame(width: 118, alignment: .leading)
                        ProgressView(value: component.points / 10)
                            .tint(IndexRing.color(Int(component.points * 10)))
                        Text("\(Format.number(component.points, maxFractionDigits: 0))/10")
                            .font(.caption.monospacedDigit())
                            .frame(width: 36, alignment: .trailing)
                    }
                }
            } footer: {
                Text(L("nutriplan.index.explain"))
            }

            Section {
                LazyVGrid(columns: columns, spacing: 8) {
                    ForEach(main) { GaugeTile(gauge: $0) }
                }
            } header: {
                Text(L("nutriplan.diary.gauges"))
            } footer: {
                Text(L("nutriplan.diary.partialNote"))
            }

            Section {
                LazyVGrid(columns: columns, spacing: 8) {
                    ForEach(micro) { GaugeTile(gauge: $0) }
                }
            } header: {
                Text(L("nutriplan.diary.micro"))
            } footer: {
                Text(L("nutriplan.diary.microNote"))
            }

            let tips = DiaryRules.suggestions(main, dayIsOver: diary.dayIsOver, limit: 6)
            if !tips.isEmpty {
                Section(L("nutriplan.diary.tips")) {
                    ForEach(tips) { Text($0.text).font(.subheadline) }
                }
            }

            Section {
                ForEach(Metric.main + Metric.micro, id: \.self) { metric in
                    if let target = targets[metric] {
                        InfoRow(title: MetricText.name(metric), value: "\(MetricText.reference(target)) · \(target.source == "app" ? L("nutriplan.norms.app") : target.source)")
                    }
                }
            } header: {
                Text(L("nutriplan.norms.title"))
            } footer: {
                VStack(alignment: .leading, spacing: 6) {
                    Text(diary.profile.isSet ? L("nutriplan.norms.forProfile") : L("nutriplan.norms.generic"))
                    if diary.profile.isSet, diary.profile.age() < 18 { Text(L("nutriplan.norms.adultsOnly")).foregroundStyle(Color.nutriWarning) }
                    Text(L("nutriplan.norms.sources"))
                    DisclaimerText()
                }
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle(Format.dayMonth(diary.day))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button { model.open(.nutritionSettings, in: .diary) } label: { Image(systemName: "person.crop.circle") }
                    .accessibilityLabel(L("nutriplan.nutrition.title"))
            }
        }
    }
}

/// Week and month: energy against the goal, quality index, drinks, averages.
struct TrendsView: View {
    @Environment(DiaryModel.self) private var diary
    @State private var days = 7

    var body: some View {
        let end = Calendar.current.startOfDay(for: Date())
        let start = Calendar.current.date(byAdding: .day, value: -(days - 1), to: end) ?? end
        let totals = diary.totals(from: start, to: end)
        let targets = diary.targets
        let logged = totals.filter { $0.foodEntryCount > 0 }
        let kcalGoal = targets[.kcal]?.reference ?? 2000
        List {
            Picker(L("nutriplan.trends.period"), selection: $days) {
                Text(L("nutriplan.trends.week")).tag(7)
                Text(L("nutriplan.trends.month")).tag(30)
            }
            .pickerStyle(.segmented)
            .listRowBackground(Color.clear)

            Section(L("nutriplan.metric.kcal")) {
                Chart {
                    ForEach(totals, id: \.day) { day in
                        BarMark(x: .value("day", day.day, unit: .day), y: .value("kcal", day.value(.kcal) ?? 0))
                            .foregroundStyle(Color.nutriAccent.opacity(0.75))
                    }
                    RuleMark(y: .value("goal", kcalGoal))
                        .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 3]))
                        .foregroundStyle(.secondary)
                }
                .chartXAxis { AxisMarks(values: .stride(by: .day, count: days > 7 ? 7 : 1)) { _ in AxisValueLabel(format: .dateTime.day()) } }
                .frame(height: 150)
            }

            Section(L("nutriplan.index.title")) {
                Chart {
                    ForEach(totals, id: \.day) { day in
                        if let score = DiaryRules.qualityIndex(day, targets: targets, dayIsOver: diary.isOver(day.day)).score {
                            LineMark(x: .value("day", day.day, unit: .day), y: .value("index", score))
                                .foregroundStyle(Color.nutriAccent)
                            PointMark(x: .value("day", day.day, unit: .day), y: .value("index", score))
                                .foregroundStyle(IndexRing.color(score))
                        }
                    }
                }
                .chartYScale(domain: 0...100)
                .chartXAxis { AxisMarks(values: .stride(by: .day, count: days > 7 ? 7 : 1)) { _ in AxisValueLabel(format: .dateTime.day()) } }
                .frame(height: 130)
            }

            Section(L("nutriplan.metric.fluid")) {
                Chart {
                    ForEach(totals, id: \.day) { day in
                        BarMark(x: .value("day", day.day, unit: .day), y: .value("ml", day.value(.fluid) ?? 0))
                            .foregroundStyle(.blue.opacity(0.6))
                    }
                    RuleMark(y: .value("goal", targets[.fluid]?.reference ?? 2000))
                        .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 3]))
                        .foregroundStyle(.secondary)
                }
                .chartXAxis { AxisMarks(values: .stride(by: .day, count: days > 7 ? 7 : 1)) { _ in AxisValueLabel(format: .dateTime.day()) } }
                .frame(height: 120)
            }

            Section {
                if logged.isEmpty {
                    Text(L("nutriplan.trends.empty")).font(.subheadline).foregroundStyle(.secondary)
                } else {
                    if let score = DiaryRules.averageScore(totals, targets: targets) {
                        InfoRow(title: L("nutriplan.index.title"), value: "\(score) / 100")
                    }
                    ForEach([Metric.kcal, .protein, .saturatedFat, .sugars, .fiber, .salt, .fruitVeg, .ultraProcessed, .fluid], id: \.self) { metric in
                        let values = logged.compactMap { $0.value(metric) }
                        if !values.isEmpty, let target = targets[metric] {
                            let average = values.reduce(0, +) / Double(values.count)
                            let zone = DiaryRules.zone(average, target)
                            HStack {
                                Text(MetricText.name(metric)).foregroundStyle(.secondary)
                                Spacer()
                                Text(MetricText.value(metric, average)).foregroundStyle(zone.color)
                                Text(MetricText.reference(target)).font(.caption2).foregroundStyle(.secondary)
                            }
                            .font(.subheadline.monospacedDigit())
                        }
                    }
                }
            } header: {
                Text(L("nutriplan.trends.averages", logged.count))
            } footer: {
                DisclaimerText()
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle(L("nutriplan.diary.trends"))
        .navigationBarTitleDisplayMode(.inline)
    }
}
