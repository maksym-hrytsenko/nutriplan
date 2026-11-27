import SwiftUI
import PocketKit
import NutriPlanCore

/// Entry point the Pocket hub uses (see `entry` in pocket-module.json).
public enum NutriPlanModule: HubModule {
    public static var manifest: ModuleManifest {
        ModuleManifest(
            name: L("nutriplan.name"),
            summary: L("nutriplan.summary"),
            icon: ModuleIcon(image: "NutriPlanIcon", bundle: .module, symbol: "cart", tint: .green),
            presentation: .fullScreen,
            settings: settings
        )
    }

    /// The same keys as NutriPlan's own settings screen, so both stay in sync. The API key is
    /// not here: it goes to the Keychain from the app's own settings.
    static var settings: [ModuleSetting] {
        [
            .choice(SettingKey.language, title: L("nutriplan.settings.language"),
                    options: AppLanguage.allCases.map { .init(value: $0.rawValue, title: L("nutriplan.language.\($0.rawValue)")) },
                    default: AppLanguage.system.rawValue),
            .toggle(SettingKey.aiEnabled, title: L("nutriplan.settings.ai"), footer: L("nutriplan.settings.aiFooter"), default: true),
            .choice(SettingKey.model, title: L("nutriplan.settings.model"),
                    options: ClaudeModel.allCases.map { .init(value: $0.rawValue, title: $0.title) },
                    default: ClaudeModel.default.rawValue),
            .toggle(SettingKey.reminderEnabled, title: L("nutriplan.settings.reminder"), default: false),
            .stepper(SettingKey.reminderWeekday, title: L("nutriplan.settings.reminderDay"), range: 1...7, default: 5,
                     valueLabel: { Reminders.weekdayName($0) }),
            .stepper(SettingKey.reminderHour, title: L("nutriplan.settings.reminderHour"), range: 6...22, default: 18,
                     valueLabel: { String(format: "%02d:00", $0) }),
            .text(SettingKey.tescoTemplate, title: L("nutriplan.settings.tesco"), footer: L("nutriplan.settings.tescoFooter"),
                  placeholder: TescoLinks.defaultSearchTemplate, default: ""),
        ]
    }

    /// Reminders and results must work while the module is closed: plan on launch and on
    /// every hub refresh, route notification taps and opened backup files.
    public static func didLaunch(context: ModuleContext) {
        let model = NutriPlanRuntime.model(for: context)
        context.onRefresh { await model.refresh() }
        context.onOpenRoute { route in model.open(route: route) }
        context.onOpenFile { url in model.handleOpenedFile(url) }
        Task { await model.refresh() }
    }

    public static func makeRootView(context: ModuleContext) -> some View {
        NutriPlanRootView(context: context)
    }
}

/// Local notifications through the hub's notifier: the weekly planning reminder (the bot had
/// no proactive messages; results of long requests are sent from `AppModel`).
@MainActor
enum Reminders {
    static let weeklyID = "weekly-plan"

    /// ISO weekday (1 = Monday) → localized name.
    nonisolated static func weekdayName(_ isoDay: Int) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.locale = Localization.locale
        let symbols = calendar.standaloneWeekdaySymbols
        return symbols[isoDay % 7].capitalized(with: Localization.locale)
    }

    static func update(model: AppModel) async {
        let notifier = model.context.notifier
        guard model.defaults.bool(forKey: SettingKey.reminderEnabled) else {
            notifier.cancel(ids: [weeklyID])
            return
        }
        if await notifier.authorizationStatus() == .notDetermined {
            guard await notifier.requestAuthorization() else { return }
        }
        let isoDay = model.defaults.integer(forKey: SettingKey.reminderWeekday)
        var components = DateComponents()
        components.weekday = isoDay % 7 + 1 // Calendar: 1 = Sunday.
        components.hour = model.defaults.integer(forKey: SettingKey.reminderHour)
        components.minute = 0
        try? await notifier.schedule(id: weeklyID, title: L("nutriplan.notify.weeklyTitle"), body: L("nutriplan.notify.weeklyBody"),
                                     trigger: .calendar(components, repeats: true), route: "plan")
    }
}
