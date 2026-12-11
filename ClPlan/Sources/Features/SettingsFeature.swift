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
            Section("显示") {
                Picker("主题", selection: setting("theme", "system")) {
                    Text("跟随系统").tag("system"); Text("浅色").tag("light"); Text("深色").tag("dark")
                }
                Picker("语言", selection: setting("language", "system")) {
                    Text("跟随系统").tag("system"); Text("简体中文").tag("zh"); Text("繁體中文").tag("tw")
                    Text("English").tag("en"); Text("日本語").tag("ja"); Text("한국어").tag("ko")
                }
                NavigationLink("字号") { fontSettings }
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
        .alert("权限", isPresented: Binding(get: { permissionMessage != nil }, set: { if !$0 { permissionMessage = nil } })) {
            Button("好", role: .cancel) { permissionMessage = nil }
        } message: { Text(permissionMessage ?? "") }
    }

    private var fontSettings: some View {
        Form {
            Toggle("跟随系统字号", isOn: flag("follow_system_font_scale", !["small", "large"].contains(store.preferences["font"] ?? "")))
            if store.preferences["follow_system_font_scale"] == "false" || ["small", "large"].contains(store.preferences["font"] ?? "") {
                let fallback = store.preferences["font"] == "small" ? 0.88 : store.preferences["font"] == "large" ? 1.14 : 1.0
                Slider(value: decimal("font_scale", fallback, range: 0.8...1.4), in: 0.8...1.4, step: 0.02)
            }
        }.navigationTitle("字号")
    }

    private var calendarSettings: some View {
        Form {
            Picker("日历密度", selection: setting("calendar_density", store.preferences["compact"] == "true" ? "small" : "medium")) {
                Text("小").tag("small"); Text("中").tag("medium"); Text("大").tag("large")
            }
            ForEach([("small", "小", 62.0), ("medium", "中", 82.0), ("large", "大", 102.0)], id: \.0) { key, label, fallback in
                Section(store.text(label)) {
                    Slider(value: decimal("calendar_\(key)_height", fallback, range: 42...150), in: 42...150, step: 1)
                }
            }
            Section("周视图卡片高度") {
                Slider(value: decimal("calendar_weekly_card_height", 96, range: 82...280), in: 82...280, step: 1)
                Button("恢复默认") { store.savePreference("calendar_weekly_card_height", "0") }
            }
        }.navigationTitle("日历")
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

    private func decimal(_ key: String, _ fallback: Double, range: ClosedRange<Double>) -> Binding<Double> {
        Binding(get: { let value = Double(store.preferences[key] ?? "") ?? fallback; return range.contains(value) ? value : fallback },
                set: { store.savePreference(key, String($0)) })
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
