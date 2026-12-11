import StoreKit
import SwiftUI
import UIKit
import UserNotifications

struct SettingsFeature: View {
    @Environment(ClPlanStore.self) private var store
    @Environment(\.openURL) private var openURL
    @State private var permissionMessage: String?

    var body: some View {
        List {
            Section(ui("外观")) {
                FamilyAppearancePicker(selection: themeSelection, tr: ui)
            }
            Section {
                Picker(selection: languageSelection) {
                    Text(ui("跟随系统")).tag("system")
                    Text("简体中文").tag("zh")
                    Text("繁體中文").tag("tw")
                    Text("日本語").tag("ja")
                    Text("한국어").tag("ko")
                    Text("English").tag("en")
                } label: {
                    Label(ui("语言"), systemImage: "globe")
                }
                .pickerStyle(.menu)
            }
            Section {
                NavigationLink {
                    FamilyTextSizePage(saved: textSizeSelection, systemSize: systemTextSize, tr: ui)
                } label: {
                    LabeledContent {
                        Text(ui(FamilyTextSize.label(textSizeSelection.wrappedValue))).foregroundStyle(.secondary)
                    } label: {
                        Label(ui("文字大小"), systemImage: "textformat.size")
                    }
                }
            }
            Section("显示") {
                NavigationLink("日历") { calendarSettings }
                NavigationLink("完成样式") { completionSettings }
            }
            Section("资料管理") {
                NavigationLink("联系人") { DefinitionList(kind: .contacts) }
                NavigationLink("分类") { DefinitionList(kind: .categories) }
                NavigationLink("标签") { DefinitionList(kind: .tags) }
                NavigationLink("进度方案") { DefinitionList(kind: .templates) }
                NavigationLink("任务状态") { DefinitionList(kind: .statuses) }
                NavigationLink("表格列") { columnSettings }
            }
            Section("提醒") {
                NavigationLink("通知与闹铃") { reminderSettings }
            }
            Section("数据与安全") {
                NavigationLink("导入与导出") { ExchangeFeature() }
                Toggle("启动时验证设备所有者", isOn: guardedSetting("require_authentication_on_launch", false))
                Toggle("导出时验证设备所有者", isOn: guardedSetting("require_authentication_for_export", true))
            }
            Section("关于 ClPlan") {
                NavigationLink("支持开发者") { TipJarFeature() }
                if let review = URL(string: "https://apps.apple.com/app/id6827856322?action=write-review") {
                    Link("评价 ClPlan", destination: review)
                }
                ForEach(InformationSection.allCases) { item in
                    NavigationLink(item.title) { InformationPage(section: item) }
                }
                NavigationLink("关于 ClPlan") { about }
            }
        }
        .navigationTitle("设置")
        .navigationBarTitleDisplayMode(.inline)
        .alert("权限", isPresented: Binding(get: { permissionMessage != nil }, set: { if !$0 { permissionMessage = nil } })) {
            Button("好", role: .cancel) { permissionMessage = nil }
        } message: { Text(permissionMessage ?? "") }
    }

    @Environment(\.familySystemTextSize) private var systemTextSize

    private func ui(_ key: String) -> String {
        let localized = store.text("family.ui." + key)
        return localized == "family.ui." + key ? key : localized
    }

    private var themeSelection: Binding<FamilyAppearance> {
        Binding(get: { FamilyAppearance(rawValue: store.preferences["theme"] ?? "") ?? .system },
                set: { store.savePreference("theme", $0.rawValue) })
    }

    private var languageSelection: Binding<String> { setting("language", "system") }
    private var textSizeSelection: Binding<Int> {
        Binding(get: { FamilyTextSize.planValue(store.preferences) },
                set: { store.setInterfaceFontStep($0) })
    }

    private var calendarSettings: some View {
        let week = CalendarHeightPreference.week
        return Form {
            Picker("日历密度", selection: Binding(
                get: { CalendarHeightPreference.density(in: store.preferences) },
                set: { store.savePreference("calendar_density", $0) }
            )) {
                Text("小").tag("small"); Text("中").tag("medium"); Text("大").tag("large")
            }
            ForEach([("small", "小"), ("medium", "中"), ("large", "大")], id: \.0) { key, label in
                let height = CalendarHeightPreference.month(key)
                Section(store.text(label)) {
                    Slider(value: calendarHeight(height), in: height.range, step: 1)
                }
            }
            Section("周视图卡片高度") {
                Slider(value: calendarHeight(week), in: week.range, step: 1)
                Button("恢复默认") { store.savePreference(week.key, String(week.defaultValue)) }
            }
        }
        .navigationTitle("日历")
    }

    private func calendarHeight(_ preference: CalendarHeightPreference) -> Binding<Double> {
        Binding(get: { preference.value(in: store.preferences) },
                set: { store.savePreference(preference.key, String($0)) })
    }

    private var completionSettings: some View {
        Form {
            completionSection("月视图", "calendar_month_completion_styles", "dimText,strikethrough", allowCheck: false)
            completionSection("周视图", "calendar_week_completion_styles", "dimText,check", allowCheck: true)
            completionSection("四象限", "quadrant_completion_styles", "dimText,check", allowCheck: true)
        }.navigationTitle("完成样式")
    }

    private func completionSection(_ title: LocalizedStringKey, _ key: String, _ fallback: String, allowCheck: Bool) -> some View {
        Section(title) {
            ForEach([("dimText", "淡化"), ("check", "勾选"), ("border", "边框"), ("strikethrough", "删除线")].filter { allowCheck || $0.0 != "check" }, id: \.0) { value, label in
                Toggle(store.text(label), isOn: Binding(get: {
                    (store.preferences[key] ?? fallback).split(separator: ",").contains { $0 == value }
                }, set: { selected in
                    var chosen = Set((store.preferences[key] ?? fallback).split(separator: ",").map(String.init))
                    if selected { chosen.insert(value) } else { chosen.remove(value) }
                    store.savePreference(key, chosen.sorted().joined(separator: ","))
                }))
            }
        }
    }

    private var reminderSettings: some View {
        Form {
            Picker("默认提醒", selection: setting("default_reminder_minutes", "-1")) {
                Text("无").tag("-1")
                let values = Set([0, 5, 10, 15, 30, 60, 120, 1440] + [Int(store.preferences["default_reminder_minutes"] ?? "") ?? 0])
                ForEach(values.filter { $0 >= 0 }.sorted(), id: \.self) { Text("\($0) 分钟").tag(String($0)) }
            }
            Toggle("提醒声音", isOn: flag("reminder_sound", true))
            Section("权限") {
                Button("授权通知") {
                    Task {
                        do {
                            let allowed = try await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge])
                            permissionMessage = store.text(allowed ? "已授权" : "未授权")
                            store.scheduleReminders()
                        } catch { permissionMessage = error.localizedDescription }
                    }
                }
                Button("授权闹铃") {
                    Task {
                        do {
                            permissionMessage = store.text(try await ReminderScheduler.askForAlarms())
                            store.scheduleReminders()
                        } catch { permissionMessage = error.localizedDescription }
                    }
                }
                Button("系统设置") { if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) } }
            }
            Section("同步状态") {
                let notifications = store.data[.notificationJobs]
                let alarms = store.data[.alarmJobs]
                LabeledContent("已安排通知", value: notifications.filter { $0["state"] == "scheduled" }.count.formatted())
                LabeledContent("待安排通知", value: notifications.filter { $0["state"] != "scheduled" && $0["state"] != "failed" }.count.formatted())
                LabeledContent("已安排闹铃", value: alarms.filter { $0["state"] == "scheduled" }.count.formatted())
                LabeledContent("失败", value: (notifications + alarms).filter { $0["state"] == "failed" }.count.formatted())
                Button("同步提醒") { store.scheduleReminders() }
            }
        }.navigationTitle("通知与闹铃")
    }

    private var columnSettings: some View {
        List {
            ForEach(store.data[.columns], id: \.columnKey) { column in
                Toggle(store.text(column["label"]), isOn: Binding(get: { column.flag("visible") }, set: { value in
                    var item = column
                    item.set("visible", value ? 1 : 0)
                    store.perform(reminders: false) { try ClPlanDatabase.save($0, .columns, item) }
                }))
            }.onMove { from, to in
                var columns = store.data[.columns]
                columns.move(fromOffsets: from, toOffset: to)
                store.perform(reminders: false) { db in
                    for (index, previous) in columns.enumerated() {
                        var column = previous
                        column.set("sort_order", index)
                        try ClPlanDatabase.save(db, .columns, column)
                    }
                }
            }
        }.navigationTitle("表格列").toolbar { EditButton() }
    }

    private var about: some View {
        List {
            LabeledContent("版本", value: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "")
            LabeledContent("构建号", value: Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "")
            NavigationLink("开源许可") {
                ScrollView {
                    if let license = Bundle.main.url(forResource: "GRDB-LICENSE", withExtension: "txt"),
                       let text = try? String(contentsOf: license, encoding: .utf8) {
                        Text(text).font(.footnote.monospaced()).textSelection(.enabled).padding()
                    }
                }.navigationTitle("GRDB")
            }
        }.navigationTitle("关于 ClPlan")
    }

    private func setting(_ key: String, _ fallback: String) -> Binding<String> {
        Binding(get: { store.preferences[key] ?? fallback }, set: { store.savePreference(key, $0) })
    }

    private func flag(_ key: String, _ fallback: Bool) -> Binding<Bool> {
        Binding(get: { store.preferences[key].map { $0 == "true" } ?? fallback }, set: { store.savePreference(key, String($0)) })
    }

    private func guardedSetting(_ key: String, _ fallback: Bool) -> Binding<Bool> {
        Binding(get: { store.preferences[key].map { $0 == "true" } ?? fallback }, set: { value in
            Task {
                if await store.authenticate("更改 ClPlan 安全设置") { store.savePreference(key, String(value)) }
            }
        })
    }
}

private extension Entry { var columnKey: String { self["key_name"] } }

private struct TipJarFeature: View {
    @Environment(ClPlanStore.self) private var store
    @State private var products: [Product] = []
    @State private var loading = true
    @State private var purchasing = false
    @State private var message: String?
    private let purchases = TipPurchaseService.shared

    var body: some View {
        List {
            if let error = purchases.storageError {
                Text(error).font(.footnote).foregroundStyle(.secondary)
                Button("重试") { Task { await purchases.recover() } }
            }
            if loading { ProgressView() }
            if !loading && products.isEmpty { Button("重新获取商品") { Task { await load() } } }
            ForEach(products, id: \.id) { product in
                Button {
                    Task { await purchase(product) }
                } label: {
                    LabeledContent(product.displayName, value: product.displayPrice)
                }.disabled(purchasing || !purchases.ready)
            }
            Button("恢复购买") {
                Task {
                    do { try await AppStore.sync(); await purchases.recover(); message = store.text("已同步 App Store 购买。") }
                    catch { message = error.localizedDescription }
                }
            }.disabled(purchasing)
        }
        .navigationTitle("支持开发者")
        .task { await load() }
        .task(id: purchases.pendingCount) { await showPending() }
        .alert("支持开发者", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
            Button("好", role: .cancel) { message = nil; Task { await showPending() } }
        } message: { Text(message ?? "") }
    }

    private func load() async {
        loading = true
        defer { loading = false }
        do {
            let ids = TipPurchaseService.productIDs
            let loaded = try await Product.products(for: ids)
            products = ids.compactMap { id in loaded.first { $0.id == id } }
        } catch { message = error.localizedDescription }
    }

    private func purchase(_ product: Product) async {
        purchasing = true
        defer { purchasing = false }
        do {
            if let status = try await purchases.purchase(product) { message = store.text(status) }
            else { await showPending() }
        } catch { message = error.localizedDescription }
    }

    private func showPending() async {
        guard message == nil, purchases.pendingCount > 0 else { return }
        do {
            if try await purchases.claimPending() { message = store.text("感谢支持！") }
        } catch { message = error.localizedDescription }
    }
}

enum InformationSection: String, CaseIterable, Identifiable {
    case privacy, terms, permissions, data, contact
    var id: String { rawValue }
    var title: LocalizedStringKey {
        switch self {
        case .privacy: "隐私政策"
        case .terms: "使用条款"
        case .permissions: "权限与系统能力"
        case .data: "数据说明"
        case .contact: "联系与支持"
        }
    }
}

private struct InformationPage: View {
    @Environment(ClPlanStore.self) private var store
    let section: InformationSection
    private struct Paragraph: Decodable { let title: String; let body: String }

    var body: some View {
        List {
            if section == .privacy || section == .terms {
                Text("草案：开发者及联系信息待补充。正式发布前需完善。").font(.footnote).foregroundStyle(.secondary)
            }
            ForEach(Array(paragraphs.enumerated()), id: \.offset) { _, paragraph in
                Section(paragraph.title) { Text(paragraph.body).textSelection(.enabled) }
            }
        }.navigationTitle(section.title)
    }

    private var paragraphs: [Paragraph] {
        guard let url = Bundle.main.url(forResource: "Information", withExtension: "json"),
              let bytes = try? Data(contentsOf: url),
              let all = try? JSONDecoder().decode([String: [String: [Paragraph]]].self, from: bytes) else { return [] }
        let code = store.locale.identifier.replacingOccurrences(of: "_", with: "-")
        return all[code]?[section.rawValue] ?? all["en"]?[section.rawValue] ?? []
    }
}

enum FamilyAppearance: String, CaseIterable, Identifiable {
    case system, light, dark
    var id: Self { self }
    var title: String {
        switch self {
        case .system: "跟随系统"
        case .light: "浅色"
        case .dark: "深色"
        }
    }
    var previewAssetName: String {
        switch self {
        case .system: "AppearanceSystemGlass"
        case .light: "AppearanceLightGlass"
        case .dark: "AppearanceDarkGlass"
        }
    }
}

private struct FamilyAppearancePicker: View {
    @Binding var selection: FamilyAppearance
    let tr: (String) -> String
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        Group {
            if dynamicTypeSize.isAccessibilitySize { VStack(spacing: 10) { cards } }
            else { HStack(alignment: .top, spacing: 10) { cards } }
        }
        .padding(.vertical, 4)
    }

    private var cards: some View {
        ForEach(FamilyAppearance.allCases) { option in
            Button {
                selection = option
            } label: {
                VStack(alignment: .center, spacing: 10) {
                    FamilyAppearancePreview(appearance: option)
                        .frame(maxWidth: .infinity, alignment: .center)
                        .padding(.horizontal, -8)
                        .padding(.top, -8)

                    Text(tr(option.title))
                        .font(.subheadline)
                        .fixedSize(horizontal: false, vertical: true)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: .infinity, alignment: .center)

                    Image(systemName: selection == option ? "checkmark.circle.fill" : "circle")
                        .font(.title3)
                        .foregroundStyle(
                            selection == option
                                ? Color(uiColor: .systemBlue)
                                : Color(uiColor: .secondaryLabel)
                        )
                        .frame(maxWidth: .infinity, alignment: .center)
                }
                .frame(maxWidth: .infinity, alignment: .center)
                .padding(8)
                .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16))
                .overlay {
                    RoundedRectangle(cornerRadius: 16)
                        .stroke(
                            selection == option ? Color(uiColor: .systemBlue) : Color(uiColor: .separator),
                            lineWidth: selection == option ? 2 : 1
                        )
                }
                .contentShape(RoundedRectangle(cornerRadius: 16))
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(selection == option ? .isSelected : [])
        }
    }
}

private struct FamilyAppearancePreview: View {
    let appearance: FamilyAppearance

    var body: some View {
        Image(appearance.previewAssetName)
            .resizable()
            .scaledToFit()
            .frame(maxWidth: .infinity, alignment: .center)
            .accessibilityHidden(true)
    }
}

enum FamilyTextSize {
    struct Option {
        let storageValue: Int
        let size: DynamicTypeSize
        let label: String
    }

    static let system = -1
    static let standardIndex = 3
    static let firstAccessibilityIndex = 7
    static let options: [Option] = [
        Option(storageValue: 7, size: .xSmall, label: "最小"),
        Option(storageValue: 0, size: .small, label: "较小"),
        Option(storageValue: 1, size: .medium, label: "小"),
        Option(storageValue: 2, size: .large, label: "标准"),
        Option(storageValue: 3, size: .xLarge, label: "较大"),
        Option(storageValue: 4, size: .xxLarge, label: "大"),
        Option(storageValue: 5, size: .xxxLarge, label: "特大"),
        Option(storageValue: 6, size: .accessibility1, label: "辅助功能 1"),
        Option(storageValue: 8, size: .accessibility2, label: "辅助功能 2"),
        Option(storageValue: 9, size: .accessibility3, label: "辅助功能 3"),
        Option(storageValue: 10, size: .accessibility4, label: "辅助功能 4"),
        Option(storageValue: 11, size: .accessibility5, label: "辅助功能 5")
    ]

    static func valid(_ storageValue: Int) -> Bool {
        storageValue == system || size(storageValue) != nil
    }

    static func size(_ storageValue: Int) -> DynamicTypeSize? {
        options.first(where: { $0.storageValue == storageValue })?.size
    }

    static func label(_ storageValue: Int) -> String {
        options.first(where: { $0.storageValue == storageValue })?.label ?? "跟随系统"
    }

    static func index(for size: DynamicTypeSize) -> Int {
        options.firstIndex(where: { $0.size == size }) ?? standardIndex
    }

    static func index(forStorageValue storageValue: Int) -> Int {
        options.firstIndex(where: { $0.storageValue == storageValue }) ?? standardIndex
    }

    static func storageValue(at index: Int) -> Int {
        options.indices.contains(index) ? options[index].storageValue : options[standardIndex].storageValue
    }
}

private struct FamilyTextSizePage: View {
    @Binding var saved: Int
    @AppStorage("family.interfaceFontAccessibilitySizes") private var allowsAccessibilitySizes = false
    let systemSize: DynamicTypeSize
    let tr: (String) -> String

    private var followsSystem: Binding<Bool> {
        Binding(
            get: { saved == FamilyTextSize.system },
            set: { followsSystem in
                if followsSystem {
                    saved = FamilyTextSize.system
                } else {
                    let index = FamilyTextSize.index(for: systemSize)
                    allowsAccessibilitySizes = index >= FamilyTextSize.firstAccessibilityIndex
                    saved = FamilyTextSize.storageValue(at: index)
                }
            }
        )
    }

    private var accessibilitySizes: Binding<Bool> {
        Binding(
            get: { accessibilityRangeEnabled },
            set: { enabled in
                allowsAccessibilitySizes = enabled
                if !enabled,
                   saved != FamilyTextSize.system,
                   currentIndex >= FamilyTextSize.firstAccessibilityIndex {
                    saved = FamilyTextSize.storageValue(at: FamilyTextSize.firstAccessibilityIndex - 1)
                }
            }
        )
    }

    private var currentIndex: Int {
        guard saved != FamilyTextSize.system else { return FamilyTextSize.index(for: systemSize) }
        return FamilyTextSize.index(forStorageValue: saved)
    }

    private var accessibilityRangeEnabled: Bool {
        allowsAccessibilitySizes || currentIndex >= FamilyTextSize.firstAccessibilityIndex
    }

    private var maximumIndex: Int {
        accessibilityRangeEnabled ? FamilyTextSize.options.count - 1 : FamilyTextSize.firstAccessibilityIndex - 1
    }

    private var sliderValue: Binding<Double> {
        Binding(
            get: { Double(min(currentIndex, maximumIndex)) },
            set: { value in
                let index = Int(value.rounded())
                if index >= FamilyTextSize.firstAccessibilityIndex {
                    allowsAccessibilitySizes = true
                }
                saved = FamilyTextSize.storageValue(at: index)
            }
        )
    }

    private var previewSize: DynamicTypeSize {
        FamilyTextSize.size(saved) ?? systemSize
    }

    var body: some View {
        Form {
            Section {
                Toggle(tr("跟随系统"), isOn: followsSystem)
            } footer: {
                Text(tr("使用系统设置的文字大小"))
            }

            Section(tr("预览")) {
                VStack(alignment: .leading, spacing: 8) {
                    Text(tr("计划示例"))
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.tint)
                    Text(tr("本周安排")).font(.title.bold())
                    Text(tr("星期五完成方案初稿。")).font(.body)
                    Divider().padding(.vertical, 4)
                    Text(tr("下一步"))
                        .font(.headline)
                        .foregroundStyle(.tint)
                    Text(tr("周末检查进度并更新计划。"))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                .dynamicTypeSize(previewSize)
                .padding(.vertical, 4)
            }

            Section {
                HStack(spacing: 12) {
                    Image(systemName: "textformat.size.smaller")
                        .accessibilityHidden(true)
                    Slider(
                        value: sliderValue,
                        in: 0...Double(maximumIndex),
                        step: 1
                    )
                    .accessibilityLabel(Text(tr("文字大小")))
                    .accessibilityValue(Text(tr(FamilyTextSize.options[currentIndex].label)))
                    Image(systemName: "textformat.size.larger")
                        .accessibilityHidden(true)
                }

                Toggle(tr("更大的辅助功能字体"), isOn: accessibilitySizes)
                    .disabled(saved == FamilyTextSize.system)
            }
        }
        .navigationTitle(tr("文字大小"))
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            if currentIndex >= FamilyTextSize.firstAccessibilityIndex {
                allowsAccessibilitySizes = true
            }
        }
    }
}


extension FamilyTextSize {
    static func planValue(_ preferences: [String: String]) -> Int {
        if let value = Int(preferences["interface_font_step"] ?? ""), valid(value) { return value }
        let legacy = preferences["font"]
        let follow = preferences["follow_system_font_scale"] ?? (["small", "large"].contains(legacy ?? "") ? "false" : "true")
        guard follow == "false" else { return system }
        let scale = Double(preferences["font_scale"] ?? "") ?? (legacy == "small" ? 0.88 : legacy == "large" ? 1.14 : 1)
        switch scale {
        case ..<0.85: return 7
        case ..<0.95: return 1
        case ..<1.08: return 2
        case ..<1.17: return 3
        case ..<1.27: return 4
        default: return 5
        }
    }
}
