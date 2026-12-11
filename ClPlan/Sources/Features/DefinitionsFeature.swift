import GRDB
import SwiftUI
import UIKit

enum DefinitionKind {
    case contacts, categories, tags, templates, statuses

    var table: Table {
        switch self {
        case .contacts: .contacts
        case .categories: .categories
        case .tags: .tags
        case .templates: .templates
        case .statuses: .statuses
        }
    }

    var title: LocalizedStringKey {
        switch self {
        case .contacts: "联系人"
        case .categories: "分类"
        case .tags: "标签"
        case .templates: "进度方案"
        case .statuses: "任务状态"
        }
    }
}

struct DefinitionList: View {
    @Environment(ClPlanStore.self) private var store
    let kind: DefinitionKind
    @State private var editing: Entry?
    @State private var creating = false
    @State private var deletion: Entry?
    @State private var query = ""

    var body: some View {
        List {
            ForEach(store.data[kind.table].filter { entry in
                query.isEmpty || [store.named(entry), entry["phone"], entry["remark"]].contains { $0.localizedCaseInsensitiveContains(query) }
            }) { entry in
                Button { editing = entry } label: {
                    HStack {
                        if kind != .contacts, kind != .templates {
                            Circle().fill(ClPlanColor.argb(entry.number("color_value"))).frame(width: 10, height: 10)
                        }
                        VStack(alignment: .leading) {
                            Text(store.named(entry)).foregroundStyle(.primary)
                            if kind == .contacts, !entry["phone"].isEmpty { Text(entry["phone"]).font(.caption).foregroundStyle(.secondary) }
                        }
                        Spacer()
                        Image(systemName: "chevron.right").foregroundStyle(.tertiary).font(.caption.weight(.semibold))
                    }
                }.swipeActions {
                    if !protected(entry) { Button("删除", role: .destructive) { deletion = entry } }
                }
            }.onMove(perform: kind == .contacts || !query.isEmpty ? nil : reorder)
        }
        .searchable(text: $query)
        .navigationTitle(kind.title)
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                if kind != .contacts { EditButton() }
                Button { creating = true } label: { Label("新增", systemImage: "plus") }
            }
        }
        .sheet(item: $editing) { DefinitionEditor(kind: kind, original: $0, data: store.data) }
        .sheet(isPresented: $creating) { DefinitionEditor(kind: kind, original: nil, data: store.data) }
        .confirmationDialog("删除所选记录？", isPresented: Binding(get: { deletion != nil }, set: { if !$0 { deletion = nil } }), titleVisibility: .visible) {
            Button("删除", role: .destructive) {
                if let deletion { remove(deletion) }
                deletion = nil
            }
        }
    }

    private func protected(_ entry: Entry) -> Bool { kind == .tags && TagLabels.quadrant(entry, owner: .plan) }

    private func reorder(_ from: IndexSet, _ to: Int) {
        var entries = store.data[kind.table]
        entries.move(fromOffsets: from, toOffset: to)
        store.perform(reminders: false) { db in
            for (index, previous) in entries.enumerated() {
                var item = previous
                item.set("sort_order", index)
                try ClPlanDatabase.save(db, kind.table, item)
            }
        }
    }

    private func remove(_ entry: Entry) {
        store.perform(reminders: false) { db in
            if kind == .statuses, (try Int.fetchOne(db, sql: "SELECT count(*) FROM tasks WHERE status_id = ?", arguments: [entry.id]) ?? 0) > 0 {
                throw ClPlanError("任务仍在使用此状态。")
            }
            if kind == .templates {
                guard (try Int.fetchOne(db, sql: "SELECT count(*) FROM progress_templates") ?? 0) > 1 else { throw ClPlanError("请保留至少一个进度方案。") }
                try ClPlanDatabase.remove(db, .templateNodes, where: "template_id = ?", [entry.id])
            }
            try ClPlanDatabase.remove(db, kind.table, where: "id = ?", [entry.id])
        }
    }
}

private struct DefinitionEditor: View {
    @Environment(ClPlanStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    let kind: DefinitionKind
    let original: Entry?
    @State private var entry: Entry
    @State private var nodes: [Entry]

    init(kind: DefinitionKind, original: Entry?, data: WorkspaceSnapshot) {
        self.kind = kind
        self.original = original
        let id = UUID().uuidString.lowercased()
        var item = Entry(["id": id, "name": ""])
        if kind != .contacts {
            item.set("sort_order", (data[kind.table].last?.number("sort_order") ?? -1) + 1)
            item["name_source"] = "user"
        }
        if kind == .categories || kind == .tags {
            item["icon_name"] = kind == .tags ? "label" : "project"
        }
        if kind != .contacts && kind != .templates { item.set("color_value", 0xff8e8e93) }
        if kind == .statuses { item.set("completed", 0) }
        _entry = State(initialValue: original ?? item)
        let initialNodes = [
            Entry(["id": UUID().uuidString.lowercased(), "name": "未开始", "kind": "start", "color_value": 0xff8c91a3, "name_source": "system"]),
            Entry(["id": UUID().uuidString.lowercased(), "name": "已完成", "kind": "end", "color_value": 0xff3f9875, "name_source": "system"])
        ]
        _nodes = State(initialValue: kind == .templates ? original.map { data.children(.templateNodes, $0.id) } ?? initialNodes : [])
    }

    var body: some View {
        NavigationStack {
            Form {
                TextField("名称", text: $entry["name"]).disabled(kind == .tags && TagLabels.quadrant(entry, owner: .plan))
                if kind == .contacts {
                    TextField("电话", text: $entry["phone"]).keyboardType(.phonePad)
                    TextField("备注", text: $entry["remark"], axis: .vertical).lineLimit(2...5)
                }
                if kind == .categories || kind == .tags {
                    Picker("图标", selection: $entry["icon_name"]) {
                        ForEach(Self.icons, id: \.0) { key, symbol in Label(store.text(key), systemImage: symbol).tag(key) }
                        if !Self.icons.contains(where: { $0.0 == entry["icon_name"] }) { Text(entry["icon_name"]).tag(entry["icon_name"]) }
                    }
                }
                if kind != .contacts && kind != .templates { ColorPicker("颜色", selection: color($entry), supportsOpacity: false) }
                if kind == .statuses {
                    Toggle("完成状态", isOn: Binding(get: { entry.flag("completed") }, set: { entry.set("completed", $0 ? 1 : 0) }))
                }
                if kind == .templates { templateNodes }
            }
            .navigationTitle(kind.title)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("保存") { save() } }
            }
        }
    }

    private var templateNodes: some View {
        Section("进度节点") {
            ForEach($nodes) { $node in
                NavigationLink(store.named(node)) {
                    Form {
                        TextField("名称", text: $node["name"])
                        ColorPicker("颜色", selection: color($node), supportsOpacity: false)
                        Picker("类型", selection: $node["kind"]) {
                            Text("开始").tag("start"); Text("中间").tag("middle"); Text("结束").tag("end")
                        }
                    }.navigationTitle("进度节点")
                }
            }
            .onDelete { nodes.remove(atOffsets: $0) }
            .onMove { nodes.move(fromOffsets: $0, toOffset: $1) }
            Button("新增节点") {
                nodes.append(Entry(["id": UUID().uuidString.lowercased(), "name": store.text("新增节点"), "kind": "middle", "color_value": 0xff497fc4, "name_source": "user"]))
            }
        }
    }

    private func color(_ entry: Binding<Entry>) -> Binding<Color> {
        Binding(get: { ClPlanColor.argb(entry.wrappedValue.number("color_value")) }, set: { color in
            var red: CGFloat = 0, green: CGFloat = 0, blue: CGFloat = 0, alpha: CGFloat = 0
            guard UIColor(color).getRed(&red, green: &green, blue: &blue, alpha: &alpha) else { return }
            let argb = (255 << 24) | (Int(red * 255) << 16) | (Int(green * 255) << 8) | Int(blue * 255)
            entry.wrappedValue.set("color_value", argb)
        })
    }

    private func save() {
        var item = entry
        item["name"] = entry["name"].trimmingCharacters(in: .whitespacesAndNewlines)
        guard !item["name"].isEmpty else { store.operationError = store.text("名称不能为空。"); return }
        if kind == .contacts {
            item["phone"] = item["phone"].trimmingCharacters(in: .whitespacesAndNewlines)
            guard item["remark"].count <= 100 else { store.operationError = store.text("联系人备注最多 100 个字符。"); return }
        } else if original?["name"] != item["name"] {
            item["name_source"] = "user"
        }
        if kind == .templates {
            guard nodes.count >= 2, nodes.first?["kind"] == "start", nodes.last?["kind"] == "end",
                  nodes.dropFirst().dropLast().allSatisfy({ $0["kind"] == "middle" }),
                  nodes.allSatisfy({ !$0["name"].trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }),
                  Set(nodes.map { $0["name"] }).count == nodes.count else {
                store.operationError = store.text("请保留一个开始节点和一个结束节点，并为节点设置不同名称。")
                return
            }
        }
        if store.perform(reminders: false, { db in
            guard try ClPlanDatabase.entry(db, kind.table, item.id) == original else { throw ClPlanError("记录已更新，请重新打开。") }
            if kind == .contacts {
                let duplicates = try ClPlanDatabase.records(db, .contacts, where: "id <> ? AND phone = ?", [item.id, item["phone"]])
                guard !duplicates.contains(where: { $0["name"].caseInsensitiveCompare(item["name"]) == .orderedSame }) else { throw ClPlanError("联系人姓名和电话重复。") }
            } else {
                let duplicates = try ClPlanDatabase.records(db, kind.table, where: "id <> ? AND name = ? COLLATE NOCASE", [item.id, item["name"]])
                guard duplicates.isEmpty else { throw ClPlanError("名称已存在。") }
            }
            try ClPlanDatabase.save(db, kind.table, item)
            try syncReferences(db, item)
        }) { dismiss() }
    }

    private func syncReferences(_ db: Database, _ item: Entry) throws {
        let stamp = LocalDay.timestamp()
        switch kind {
        case .tags:
            for owner in [Owner.plan, .task] {
                let key = owner == .plan ? "name" : "tag"
                try db.execute(sql: "UPDATE \(owner.table.rawValue) SET updated_at = ? WHERE id IN (SELECT \(owner.foreignKey) FROM \(owner.tagTable.rawValue) WHERE source_tag_id = ?)", arguments: [stamp, item.id])
                try db.execute(sql: "UPDATE \(owner.tagTable.rawValue) SET \(key) = ? WHERE source_tag_id = ?", arguments: [item["name"], item.id])
            }
        case .categories:
            try db.execute(sql: "UPDATE plans SET category_name = ?, updated_at = ? WHERE source_category_id = ?", arguments: [item["name"], stamp, item.id])
            try db.execute(sql: "UPDATE tasks SET type = ?, updated_at = ? WHERE source_category_id = ?", arguments: [item["name"], stamp, item.id])
        case .templates:
            let existing = store.data.children(.templateNodes, item.id)
            try db.execute(sql: "UPDATE progress_instances SET template_name = ?, template_name_source = ? WHERE source_template_id = ?", arguments: [item["name"], item["name_source"], item.id])
            try ClPlanDatabase.remove(db, .templateNodes, where: "template_id = ?", [item.id])
            for (index, previous) in nodes.enumerated() {
                var node = previous
                if existing.first(where: { $0.id == node.id })?["name"] != node["name"], !existing.isEmpty {
                    node["name_source"] = "user"
                }
                node["template_id"] = item.id
                node.set("sort_order", index)
                try ClPlanDatabase.save(db, .templateNodes, node)
                try db.execute(sql: "UPDATE progress_instance_nodes SET name = ?, name_source = ? WHERE source_node_id = ?", arguments: [node["name"], node["name_source"], node.id])
            }
            for owner in [Owner.plan, .task] {
                try db.execute(sql: "UPDATE \(owner.table.rawValue) SET updated_at = ? WHERE id IN (SELECT owner_id FROM progress_instances WHERE owner_type = ? AND source_template_id = ?)", arguments: [stamp, owner.rawValue, item.id])
            }
            try db.execute(sql: "UPDATE plans SET updated_at = ? WHERE id IN (SELECT r.plan_id FROM recurrence_rules r JOIN progress_instances p ON p.owner_id = r.id WHERE p.owner_type = 'rule' AND p.source_template_id = ?)", arguments: [stamp, item.id])
        default: break
        }
    }

    private static let icons = [("label", "tag"), ("project", "folder"), ("work", "briefcase"), ("study", "book"),
        ("home", "house"), ("meeting", "person.2"), ("repeat", "repeat"), ("location", "location"),
        ("priority", "flag"), ("target", "target"), ("schedule", "calendar"), ("checklist", "checklist")]
}
