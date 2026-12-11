import SwiftUI
import UniformTypeIdentifiers
import UIKit

struct ExchangeFeature: View {
    @Environment(ClPlanStore.self) private var store
    @State private var importing = false
    @State private var importKind: ExchangeKind = .plans
    @State private var batch: ExchangeBatch?
    @State private var output: SharedWorkbook?
    @State private var busy = false
    @State private var result: String?
    @State private var exportSelection: ExportSelection?

    var body: some View {
        List {
            Section("计划") {
                Button("导入计划", systemImage: "square.and.arrow.down") { select(.plans) }
                Button("导出计划", systemImage: "square.and.arrow.up") { exportSelection = ExportSelection(kind: .plans) }
                NavigationLink("查看计划表格") { PlanTableFeature() }
            }
            Section("联系人") {
                Button("导入联系人", systemImage: "square.and.arrow.down") { select(.contacts) }
                Button("导出联系人", systemImage: "square.and.arrow.up") { exportSelection = ExportSelection(kind: .contacts) }
            }
            if busy { ProgressView() }
        }
        .navigationTitle("导入与导出")
        .disabled(busy)
        .fileImporter(isPresented: $importing, allowedContentTypes: [UTType(filenameExtension: "xlsx") ?? .spreadsheet]) { selection in
            switch selection {
            case .success(let url): Task { await prepare(url) }
            case .failure(let error): result = error.localizedDescription
            }
        }
        .sheet(item: $batch) { review in
            ExchangeReview(batch: review) { count in
                batch = nil
                result = store.text("导入完成") + " · \(count)"
            }
        }
        .sheet(item: $output, onDismiss: clearTemporaryFile) { item in
            ActivityShare(file: item.url) { try? FileManager.default.removeItem(at: item.url.deletingLastPathComponent()) }
                .presentationDetents([.medium, .large])
        }
        .sheet(item: $exportSelection, onDismiss: deliverPreparedExport) { selection in
            ExportScopeFeature(kind: selection.kind) { entries in
                let prepared = await export(selection.kind, entries: entries)
                if prepared { exportSelection = nil }
            }
        }
        .alert("导入与导出", isPresented: Binding(get: { result != nil }, set: { if !$0 { result = nil } })) {
            Button("好", role: .cancel) { result = nil }
        } message: { Text(result ?? "") }
    }

    private func select(_ kind: ExchangeKind) { importKind = kind; importing = true }

    private func prepare(_ url: URL) async {
        busy = true
        defer { busy = false }
        let kind = importKind, snapshot = store.data, locale = store.locale
        do {
            batch = try await Task.detached(priority: .userInitiated) {
                let security = url.startAccessingSecurityScopedResource()
                defer { if security { url.stopAccessingSecurityScopedResource() } }
                let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
                guard size <= 50_000_000 else { throw ClPlanError("Excel 文件不能超过 50 MB。") }
                return try WorkbookExchange.read(Data(contentsOf: url), kind: kind, data: snapshot, locale: locale)
            }.value
        } catch { result = error.localizedDescription }
    }

    private func export(_ kind: ExchangeKind, entries: [Entry]) async -> Bool {
        guard !busy else { return false }
        busy = true
        defer { busy = false }
        guard await store.authorizeExport() else { return false }
        let snapshot = store.data, locale = store.locale
        let name = "ClPlan-\(store.text(kind.label))-\(LocalDay.key()).xlsx"
        do {
            let file = try await Task.detached(priority: .userInitiated) {
                let bytes = try WorkbookExchange.encode(kind, data: snapshot, locale: locale, entries: entries)
                let folder = FileManager.default.temporaryDirectory.appendingPathComponent("ClPlan-Export-\(UUID().uuidString)", isDirectory: true)
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                let url = folder.appendingPathComponent(name)
                do {
                    try bytes.write(to: url, options: [.atomic, .completeFileProtection])
                    return url
                } catch {
                    try? FileManager.default.removeItem(at: folder)
                    throw error
                }
            }.value
            exportFolder = file.deletingLastPathComponent()
            preparedOutput = SharedWorkbook(url: file)
            return true
        } catch { store.operationError = error.localizedDescription; return false }
    }

    @State private var preparedOutput: SharedWorkbook?
    @State private var exportFolder: URL?
    private func deliverPreparedExport() {
        output = preparedOutput
        preparedOutput = nil
    }
    private func clearTemporaryFile() {
        if let exportFolder { try? FileManager.default.removeItem(at: exportFolder) }
        exportFolder = nil
    }
}

private struct ExportSelection: Identifiable {
    let kind: ExchangeKind
    var id: String { kind.rawValue }
}

private struct ExportScopeFeature: View {
    @Environment(ClPlanStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    let kind: ExchangeKind
    let export: ([Entry]) async -> Void
    @State private var filtered = false
    @State private var query = ""
    @State private var category = ""
    @State private var template = ""
    @State private var node = ""
    @State private var completion = "all"
    @State private var tags: Set<String> = []
    @State private var contacts: Set<String> = []
    @State private var start = String(LocalDay.key().prefix(4)) + "-01-01"
    @State private var end = String(LocalDay.key().prefix(4)) + "-12-31"
    @State private var busy = false

    var body: some View {
        NavigationStack {
            Form {
                Picker("导出范围", selection: $filtered) {
                    Text("全量导出").tag(false); Text("按条件导出").tag(true)
                }.pickerStyle(.segmented)
                if filtered {
                    TextField(kind == .plans ? "搜索计划" : "查询联系人", text: $query)
                    if kind == .plans { planControls }
                    NavigationLink("联系人") {
                        List(store.data[.contacts].filter { kind == .plans || matches($0, fields: ["name", "phone", "remark"]) || contacts.contains($0.id) }) { entry in
                            Toggle(entry["name"], isOn: membership($contacts, entry.id))
                        }.navigationTitle("联系人")
                    }
                }
                LabeledContent("记录数", value: records.count.formatted())
                if busy { ProgressView() }
            }
            .navigationTitle(kind == .plans ? "导出计划" : "导出联系人")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() }.disabled(busy) }
                ToolbarItem(placement: .confirmationAction) {
                    Button("导出") {
                        let entries = records
                        Task { busy = true; await export(entries); busy = false }
                    }.disabled(busy || records.isEmpty)
                }
            }
            .interactiveDismissDisabled(busy)
        }
    }

    @ViewBuilder private var planControls: some View {
        DateField("开始日期", value: $start)
        DateField("结束日期", value: $end)
        Picker("完成状态", selection: $completion) { Text("全部").tag("all"); Text("未完成").tag("unfinished"); Text("已完成").tag("completed") }
        Picker("分类", selection: $category) {
            Text("全部").tag("")
            ForEach(store.data[.categories]) { Text(store.named($0)).tag($0["name"]) }
        }
        Picker("进度方案", selection: $template) {
            Text("全部").tag("")
            ForEach(store.data[.templates]) { Text(store.named($0)).tag($0["name"]) }
        }
        Picker("进度节点", selection: $node) {
            Text("全部").tag("")
            ForEach(Set(store.data[.templateNodes].map { $0["name"] }).sorted(), id: \.self) { Text(store.text($0)).tag($0) }
        }
        NavigationLink("标签") {
            List(store.data[.tags]) { entry in Toggle(store.named(entry), isOn: membership($tags, entry["name"])) }.navigationTitle("标签")
        }
    }

    private var records: [Entry] {
        let entries = store.data[kind.table]
        guard filtered else { return entries }
        if kind == .contacts {
            return entries.filter { contacts.isEmpty ? matches($0, fields: ["name", "phone", "remark"]) : contacts.contains($0.id) }
        }
        return entries.filter { plan in
            let done = store.data.done(.plan, plan)
            return PlanQueries.overlaps(plan, from: start, through: end) &&
                (completion == "all" || (completion == "completed") == done) &&
                (category.isEmpty || plan["category_name"] == category) &&
                (template.isEmpty || store.data.progress(.plan, plan.id)?["template_name"] == template) &&
                (node.isEmpty || store.data.currentNode(.plan, plan.id)?["name"] == node) &&
                (tags.isEmpty || store.data.children(.planTags, plan.id).contains { tags.contains($0["name"]) }) &&
                (contacts.isEmpty || store.data.children(.planContacts, plan.id).contains { contacts.contains($0["contact_id"]) }) &&
                matches(plan, fields: ["name", "description"])
        }
    }

    private func matches(_ entry: Entry, fields: [String]) -> Bool {
        let value = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return value.isEmpty || fields.contains { entry[$0].localizedCaseInsensitiveContains(value) }
    }

    private func membership(_ items: Binding<Set<String>>, _ id: String) -> Binding<Bool> {
        Binding(get: { items.wrappedValue.contains(id) }, set: { selected in
            if selected { items.wrappedValue.insert(id) } else { items.wrappedValue.remove(id) }
        })
    }
}

private struct PlanTableFeature: View {
    @Environment(ClPlanStore.self) private var store
    var body: some View {
        let visible = store.data[.columns].filter { $0.flag("visible") }
        let columns = visible.isEmpty ? store.data[.columns].filter { $0["key_name"] == "name" } : visible
        ScrollView([.vertical, .horizontal]) {
            LazyVStack(alignment: .leading, spacing: 0, pinnedViews: [.sectionHeaders]) {
                Section {
                    ForEach(store.data[.plans]) { plan in
                        HStack(alignment: .top, spacing: 0) {
                            ForEach(columns, id: \.settingsKey) { column in
                                cell(value(plan, column.settingsKey), width: width(column.settingsKey))
                            }
                        }
                        Divider()
                    }
                } header: {
                    HStack(spacing: 0) {
                        ForEach(columns, id: \.settingsKey) { column in
                            cell(store.text(column["label"]), width: width(column.settingsKey)).fontWeight(.semibold)
                        }
                    }.background(.regularMaterial)
                }
            }
        }.navigationTitle("计划表格")
    }

    private func cell(_ value: String, width: CGFloat) -> some View {
        Text(value).font(.subheadline).lineLimit(2).textSelection(.enabled)
            .padding(8).frame(width: width, alignment: .leading)
    }

    private func width(_ key: String) -> CGFloat {
        ["name", "description", "contacts", "tags"].contains(key) ? 190 : 135
    }

    private func value(_ plan: Entry, _ name: String) -> String {
        switch name {
        case "category": store.data.entry(.categories, plan["source_category_id"]).map { store.named($0) } ?? plan["category_name"]
        case "progressTemplate": store.text(store.data.progress(.plan, plan.id)?["template_name"] ?? "")
        case "progressNode": store.data.currentNode(.plan, plan.id).map { store.named($0) } ?? ""
        case "tags": store.data.children(.planTags, plan.id).map { TagLabels.name($0, owner: .plan, store: store) }.joined(separator: " · ")
        case "contacts": store.data.children(.planContacts, plan.id).map { $0["name"] }.joined(separator: " · ")
        case "startDate": plan["start_date"]
        case "targetDate": plan["target_date"]
        case "calendarDisplayMode": store.text(WorkbookExchange.modes[plan["calendar_display_mode"]] ?? "整个期间")
        case "reminderEnabled": store.text(plan.flag("reminder_enabled") ? "是" : "否")
        case "completedAt": plan["completed_at"]
        case "updatedAt": plan["updated_at"]
        default: plan[name]
        }
    }
}

private extension Entry { var settingsKey: String { self["key_name"] } }

private struct SharedWorkbook: Identifiable {
    let url: URL
    var id: URL { url }
}

private struct ActivityShare: UIViewControllerRepresentable {
    let file: URL
    let onCompletion: () -> Void
    func makeUIViewController(context: Context) -> UIActivityViewController {
        let controller = UIActivityViewController(activityItems: [file], applicationActivities: nil)
        controller.completionWithItemsHandler = { _, _, _, _ in onCompletion() }
        return controller
    }
    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}

private struct ExchangeReview: View {
    @Environment(ClPlanStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State var batch: ExchangeBatch
    let completed: (Int) -> Void
    @State private var error: String?

    var body: some View {
        NavigationStack {
            List {
                ForEach($batch.rows) { $row in
                    Section {
                        Toggle(row.title, isOn: $row.selected)
                        if row.selected, row.original != nil {
                            if row.changes.isEmpty { Text("无变更").font(.caption).foregroundStyle(.secondary) }
                            ForEach(row.changes, id: \.self) { field in
                                let labels = batch.kind == .plans ? WorkbookExchange.planHeaders : WorkbookExchange.contactHeaders
                                let title = store.text(labels.first { $0.0 == field }?.1 ?? field)
                                Toggle(isOn: Binding(get: { row.fields.contains(field) }, set: { chosen in
                                    let group = ["progressTemplate", "progressNode"].contains(field) ? Set(["progressTemplate", "progressNode"]) : Set([field])
                                    if chosen { row.fields.formUnion(group) } else { row.fields.subtract(group) }
                                })) {
                                    VStack(alignment: .leading, spacing: 4) {
                                        Text(title)
                                        let old = row.local[field] ?? ""
                                        let new = row.values[field] ?? ""
                                        Text("\(old.isEmpty ? "—" : old) → \(new.isEmpty ? "—" : new)").font(.caption).foregroundStyle(.secondary).lineLimit(2)
                                    }
                                }
                            }
                        }
                    } header: {
                        Text("\(row.number) · \(store.text(row.original == nil ? "新增" : "更新"))")
                    }
                }
            }
            .navigationTitle("导入预览")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("导入") { commit() }.disabled(!batch.rows.contains { $0.selected && ($0.original == nil || !$0.fields.isEmpty) })
                }
            }
            .alert("导入失败", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
                Button("好", role: .cancel) { error = nil }
            } message: { Text(error ?? "") }
        }
    }

    private func commit() {
        let count = batch.rows.filter { $0.selected && ($0.original == nil || !$0.fields.isEmpty) }.count
        let snapshot = store.data
        if store.perform({ try WorkbookExchange.apply(batch, db: $0, snapshot: snapshot) }) {
            completed(count)
        } else {
            error = store.operationError
            store.operationError = nil
        }
    }
}
