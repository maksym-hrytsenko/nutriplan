import SwiftUI
import UniformTypeIdentifiers
import NutriPlanCore
import NutriPlanStorage

/// App settings: language, AI (key in the Keychain), reminders, shop links, data and backups.
/// The keys are the same as in the hub's settings screen for the module.
struct SettingsView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    @State private var language = AppLanguage.system
    @State private var aiEnabled = true
    @State private var claudeModel = ClaudeModel.default.rawValue
    @State private var keyInput = ""
    @State private var hasKey = false
    @State private var reminderEnabled = false
    @State private var reminderWeekday = 5
    @State private var reminderHour = 18
    @State private var tescoTemplate = ""
    @State private var exportBackup: BackupFile?
    @State private var exportCSV: CSVFile?
    @State private var importingBackup = false
    @State private var importingCSV = false
    @State private var restoreItem: BackupManager.Item?
    @State private var loaded = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker(L("nutriplan.settings.language"), selection: $language) {
                        ForEach(AppLanguage.allCases, id: \.self) { Text(L("nutriplan.language.\($0.rawValue)")).tag($0) }
                    }
                } footer: {
                    Text(L("nutriplan.settings.themeFooter"))
                }

                Section {
                    NavigationLink {
                        NutritionSettingsView()
                    } label: {
                        Label(L("nutriplan.nutrition.title"), systemImage: "fork.knife")
                    }
                } footer: {
                    Text(L("nutriplan.nutrition.settingsFooter"))
                }

                Section {
                    Toggle(L("nutriplan.settings.ai"), isOn: $aiEnabled)
                    if hasKey {
                        HStack {
                            Label(L("nutriplan.settings.keySaved"), systemImage: "key.fill").foregroundStyle(Color.nutriAccent)
                            Spacer()
                            Button(L("nutriplan.settings.keyRemove"), role: .destructive) {
                                model.saveAPIKey("")
                                hasKey = false
                            }
                        }
                    } else {
                        SecureField(L("nutriplan.settings.keyPlaceholder"), text: $keyInput)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .onSubmit(saveKey)
                        Button(L("nutriplan.settings.keySave"), action: saveKey)
                            .disabled(keyInput.trimmingCharacters(in: .whitespaces).isEmpty)
                    }
                    Picker(L("nutriplan.settings.model"), selection: $claudeModel) {
                        ForEach(ClaudeModel.allCases, id: \.rawValue) { model in
                            Text("\(model.title) · $\(Format.number(model.pricePerMillion.input, maxFractionDigits: 2))/$\(Format.number(model.pricePerMillion.output, maxFractionDigits: 2))")
                                .tag(model.rawValue)
                        }
                    }
                } header: {
                    Text(L("nutriplan.settings.aiSection"))
                } footer: {
                    Text(L("nutriplan.settings.aiFooterLong"))
                }

                Section {
                    Toggle(L("nutriplan.settings.reminder"), isOn: $reminderEnabled)
                    if reminderEnabled {
                        Picker(L("nutriplan.settings.reminderDay"), selection: $reminderWeekday) {
                            ForEach(1...7, id: \.self) { Text(Reminders.weekdayName($0)).tag($0) }
                        }
                        Picker(L("nutriplan.settings.reminderHour"), selection: $reminderHour) {
                            ForEach(6...22, id: \.self) { Text(String(format: "%02d:00", $0)).tag($0) }
                        }
                    }
                } header: {
                    Text(L("nutriplan.settings.notifications"))
                } footer: {
                    Text(L("nutriplan.settings.notificationsFooter"))
                }

                Section {
                    TextField(TescoLinks.defaultSearchTemplate, text: $tescoTemplate)
                        .font(.caption)
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                } header: {
                    Text(L("nutriplan.settings.tesco"))
                } footer: {
                    Text(L("nutriplan.settings.tescoFooter"))
                }

                Section {
                    Button(L("nutriplan.data.export"), systemImage: "square.and.arrow.up") {
                        if let data = try? model.backupData() { exportBackup = BackupFile(data: data) }
                    }
                    Button(L("nutriplan.data.import"), systemImage: "square.and.arrow.down") { importingBackup = true }
                    // Same picker: an update file is recognized by its content and merged, not restored.
                    Button(L("nutriplan.update.open"), systemImage: "sparkles") { importingBackup = true }
                    Button(L("nutriplan.csv.export"), systemImage: "tablecells") {
                        exportCSV = CSVFile(text: ProductCSV.export(model.library.products))
                    }
                    Button(L("nutriplan.csv.import"), systemImage: "tablecells.badge.ellipsis") { importingCSV = true }
                    Button(L("nutriplan.data.sample"), systemImage: "wand.and.stars") {
                        model.write { try $0.addSampleData() }
                        model.toast = L("nutriplan.data.sampleAdded")
                    }
                } header: {
                    Text(L("nutriplan.data.section"))
                } footer: {
                    Text(L("nutriplan.data.footer", model.library.products.count, model.library.recipes.count, model.library.orders.count))
                }

                let backups = model.backups.list()
                if !backups.isEmpty {
                    Section(L("nutriplan.data.auto")) {
                        ForEach(backups) { item in
                            Button { restoreItem = item } label: {
                                HStack {
                                    Text(Format.date(item.date)).font(.subheadline).foregroundStyle(.primary)
                                    Spacer()
                                    Text(ByteCountFormatter.string(fromByteCount: Int64(item.size), countStyle: .file))
                                        .font(.caption).foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                }

                Section {
                    InfoRow(title: L("nutriplan.settings.version"), value: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "—")
                } footer: {
                    Text(L("nutriplan.settings.about"))
                }
            }
            .navigationTitle(L("nutriplan.settings.title"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button(L("nutriplan.common.done")) { dismiss() } }
            }
            .onAppear(perform: load)
            .onChange(of: language) { _, value in persist(value.rawValue, SettingKey.language); model.applyLanguage() }
            .onChange(of: aiEnabled) { _, value in persist(value, SettingKey.aiEnabled) }
            .onChange(of: claudeModel) { _, value in persist(value, SettingKey.model) }
            .onChange(of: reminderEnabled) { _, value in persist(value, SettingKey.reminderEnabled); updateReminders() }
            .onChange(of: reminderWeekday) { _, value in persist(value, SettingKey.reminderWeekday); updateReminders() }
            .onChange(of: reminderHour) { _, value in persist(value, SettingKey.reminderHour); updateReminders() }
            .onChange(of: tescoTemplate) { _, value in persist(value, SettingKey.tescoTemplate) }
            .fileExporter(isPresented: Binding(get: { exportBackup != nil }, set: { if !$0 { exportBackup = nil } }),
                          document: exportBackup, contentType: BackupFile.type, defaultFilename: (BackupManager.dayName(Date()) as NSString).deletingPathExtension) { _ in }
            .fileExporter(isPresented: Binding(get: { exportCSV != nil }, set: { if !$0 { exportCSV = nil } }),
                          document: exportCSV, contentType: .commaSeparatedText, defaultFilename: "nutriplan-products") { _ in }
            .fileImporter(isPresented: $importingBackup, allowedContentTypes: [BackupFile.type, .json]) { result in
                if case .success(let url) = result { model.handleOpenedFile(url) }
            }
            .fileImporter(isPresented: $importingCSV, allowedContentTypes: [.commaSeparatedText, .plainText]) { result in
                if case .success(let url) = result { model.importCSVFile(url) }
            }
            .confirmationDialog(L("nutriplan.data.restoreTitle"), isPresented: Binding(get: { restoreItem != nil }, set: { if !$0 { restoreItem = nil } }),
                                titleVisibility: .visible) {
                Button(L("nutriplan.data.restoreConfirm"), role: .destructive) {
                    if let item = restoreItem, let data = try? Data(contentsOf: item.url) { model.restore(from: data) }
                }
                Button(L("nutriplan.common.cancel"), role: .cancel) {}
            } message: {
                Text(L("nutriplan.data.restoreMessage"))
            }
        }
    }

    private func load() {
        guard !loaded else { return }
        let d = model.defaults
        language = AppLanguage(rawValue: d.string(forKey: SettingKey.language) ?? "") ?? .system
        aiEnabled = d.bool(forKey: SettingKey.aiEnabled)
        claudeModel = d.string(forKey: SettingKey.model) ?? ClaudeModel.default.rawValue
        hasKey = model.apiKey != nil
        reminderEnabled = d.bool(forKey: SettingKey.reminderEnabled)
        reminderWeekday = d.integer(forKey: SettingKey.reminderWeekday)
        reminderHour = d.integer(forKey: SettingKey.reminderHour)
        tescoTemplate = d.string(forKey: SettingKey.tescoTemplate) ?? ""
        loaded = true
    }

    private func persist(_ value: Any, _ key: String) {
        guard loaded else { return }
        model.defaults.set(value, forKey: key)
    }

    private func updateReminders() {
        guard loaded else { return }
        Task { await Reminders.update(model: model) }
    }

    private func saveKey() {
        model.saveAPIKey(keyInput)
        keyInput = ""
        hasKey = model.apiKey != nil
    }
}

/// `.nutriplan` backup for `fileExporter`.
struct BackupFile: FileDocument, Identifiable {
    static let type = UTType(filenameExtension: Backup.fileExtension, conformingTo: .json) ?? .json
    static let readableContentTypes: [UTType] = [type]
    let id = UUID()
    var data: Data

    init(data: Data) { self.data = data }

    init(configuration: ReadConfiguration) throws {
        data = configuration.file.regularFileContents ?? Data()
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}
