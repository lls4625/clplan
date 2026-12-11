import Foundation
import GRDB

struct WorkspaceSnapshot {
    var tables: [Table: [Entry]] = [:]
    private var byID: [Table: [String: Entry]] = [:]
    private var byOwner: [Table: [String: [Entry]]] = [:]

    init(_ db: Database) throws {
        for table in Table.allCases {
            let entries = try ClPlanDatabase.records(db, table)
            tables[table] = entries
            if table.keys == ["id"] {
                byID[table] = Dictionary(entries.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            }
        }
        let associations: [Table: String] = [
            .planTags: "plan_id", .taskTags: "task_id", .planContacts: "plan_id", .taskContacts: "task_id",
            .planReminders: "plan_id", .taskReminders: "task_id", .followups: "task_id", .history: "task_id",
            .recurrences: "plan_id", .milestones: "plan_id", .tasks: "plan_id", .exclusions: "rule_id",
            .templateNodes: "template_id", .instanceNodes: "instance_id"
        ]
        for (table, key) in associations { byOwner[table] = Dictionary(grouping: self[table]) { $0[key] } }
        byOwner[.instances] = Dictionary(grouping: self[.instances]) { "\($0["owner_type"]):\($0["owner_id"])" }
    }

    private init() {}
    static let empty = WorkspaceSnapshot()

    subscript(_ table: Table) -> [Entry] { tables[table] ?? [] }
    func entry(_ table: Table, _ id: String) -> Entry? { byID[table]?[id] }
    func children(_ table: Table, _ id: String) -> [Entry] { byOwner[table]?[id] ?? [] }
    func progress(_ owner: Owner, _ id: String) -> Entry? { byOwner[.instances]?["\(owner.rawValue):\(id)"]?.first }
    func nodes(_ owner: Owner, _ id: String) -> [Entry] { children(.instanceNodes, progress(owner, id)?.id ?? "") }
    func currentNode(_ owner: Owner, _ id: String) -> Entry? { entry(.instanceNodes, progress(owner, id)?["current_node_id"] ?? "") }

    func done(_ owner: Owner, _ entry: Entry) -> Bool {
        if let node = currentNode(owner, entry.id) { return node["kind"] == "end" }
        return !entry["completed_at"].isEmpty || (owner == .task && self.entry(.statuses, entry["status_id"])?.flag("completed") == true)
    }

    var settings: [String: String] {
        Dictionary(self[.settings].map { ($0["key"], $0["value"]) }, uniquingKeysWith: { _, last in last })
    }

    var workspace: PlanWorkspace {
        guard let json = settings["plan_workspace_v1"]?.data(using: .utf8) else { return PlanWorkspace() }
        return (try? JSONDecoder().decode(PlanWorkspace.self, from: json)) ?? PlanWorkspace()
    }
}

struct RecordDraft {
    let owner: Owner
    let original: Entry?
    var record: Entry
    var tags: [Entry]
    var contacts: [Entry]
    var reminders: [Entry]
    var milestones: [Entry]
    var template: String
    var progressNode: String
    var followup = ""

    init(owner: Owner, original: Entry?, data: WorkspaceSnapshot, day: String = LocalDay.key(), planID: String? = nil, parentID: String? = nil) {
        self.owner = owner
        self.original = original
        let id = original?.id ?? UUID().uuidString.lowercased()
        let common = ["id": id, owner.titleKey: "", "description": "", "start_date": day, "updated_at": LocalDay.timestamp()]
        var new = Entry()
        for (key, value) in common { new[key] = value }
        if owner == .plan {
            new["target_date"] = day
        } else {
            new.set("plan_id", planID)
            new.set("parent_task_id", parentID)
            new["status_id"] = data[.statuses].first(where: { !$0.flag("completed") })?.id ?? "todo"
        }
        record = original ?? new
        tags = data.children(owner.tagTable, id)
        contacts = data.children(owner.contactTable, id)
        reminders = data.children(owner.reminderTable, id)
        milestones = owner == .plan ? data.children(.milestones, id) : []
        let progress = data.progress(owner, id)
        template = progress?["source_template_id"] ?? (original == nil ? data[.templates].first?.id ?? "" : "")
        progressNode = progress?["current_node_id"] ?? ""
        if original == nil, owner == .task,
           let planID, let plan = data.entry(.plans, planID) {
            record["type"] = plan["category_name"]
            record.set("source_category_id", plan.string("source_category_id"))
            record.set("category_color_value", plan.number("category_color_value"))
            record["category_icon_name"] = plan["category_icon_name"]
            tags = data.children(.planTags, planID).map { source in
                var tag = source
                tag["tag"] = tag["name"]
                tag.fields.removeValue(forKey: "name")
                tag.fields.removeValue(forKey: "plan_id")
                return tag
            }
        }
    }
}

struct WorkspaceRepository: Sendable {
    let queue: DatabaseQueue

    func load() throws -> WorkspaceSnapshot { try queue.read { try WorkspaceSnapshot($0) } }

    func write(_ body: (Database) throws -> Void) throws -> WorkspaceSnapshot {
        try queue.write { db in
            try body(db)
            return try WorkspaceSnapshot(db)
        }
    }

    static func save(_ db: Database, _ draft: RecordDraft) throws {
        var item = draft.record
        let owner = draft.owner
        let name = item[owner.titleKey].trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, name.count <= 100, item["description"].count <= 200 else {
            throw ClPlanError("名称不能为空且最多 100 字，内容最多 200 字。")
        }
        let old = try ClPlanDatabase.entry(db, owner.table, item.id)
        guard old == draft.original else { throw ClPlanError("记录已修改，请重新打开后再保存。") }
        item[owner.titleKey] = name
        if owner == .plan {
            guard LocalDay.date(item["start_date"]) != nil, LocalDay.date(item["target_date"]) != nil,
                  item["start_date"] <= item["target_date"] else { throw ClPlanError("请核对计划起止日期。") }
        } else {
            try validateTask(db, item, old: old)
            if !item["recurrence_rule_id"].isEmpty { item.set("detached_from_rule", 1) }
        }
        item["updated_at"] = LocalDay.timestamp()
        try ClPlanDatabase.save(db, owner.table, item)
        try updateProgress(db, owner: owner, id: item.id, template: draft.template, node: draft.progressNode)
        try replace(db, owner.tagTable, key: owner.foreignKey, id: item.id, with: draft.tags)
        try replace(db, owner.contactTable, key: owner.foreignKey, id: item.id, with: draft.contacts)
        try replace(db, owner.reminderTable, key: owner.foreignKey, id: item.id, with: draft.reminders)
        if owner == .plan {
            try replace(db, .milestones, key: "plan_id", id: item.id, with: draft.milestones)
            try materialize(db, planID: item.id)
        } else {
            let followup = draft.followup.trimmingCharacters(in: .whitespacesAndNewlines)
            if !followup.isEmpty { try append(db, .followups, taskID: item.id, content: followup) }
            if let old {
                let changed = ["title", "description", "start_date", "start_time", "plan_id", "parent_task_id"].filter { old.fields[$0] != item.fields[$0] }
                if !changed.isEmpty { try append(db, .history, taskID: item.id, content: "已更新任务") }
            } else {
                try append(db, .history, taskID: item.id, content: "已新建任务")
            }
        }
    }

    private static func validateTask(_ db: Database, _ item: Entry, old: Entry?) throws {
        let planID = item["plan_id"]
        if !planID.isEmpty {
            guard try ClPlanDatabase.entry(db, .plans, planID) != nil else { throw ClPlanError("任务所属的计划不存在。") }
            if old?["plan_id"] != planID {
                guard let current = try progress(db, .plan, planID),
                      let node = try ClPlanDatabase.entry(db, .instanceNodes, current["current_node_id"]),
                      node["instance_id"] == current.id, ["start", "middle"].contains(node["kind"]) else {
                    throw ClPlanError("请选择进度有效且未完成的计划。")
                }
                if let json = try String.fetchOne(db, sql: "SELECT value FROM app_settings WHERE key='plan_workspace_v1'") {
                    guard let workspace = try JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any] else {
                        throw ClPlanError("计划归档资料无法读取。")
                    }
                    if let plans = workspace["plans"] as? [String: Any], let org = plans[planID] as? [String: Any],
                       org["archived"] as? Bool == true {
                        throw ClPlanError("请选择未归档的计划。")
                    }
                }
            }
        } else if old == nil || old?["plan_id"] != "" {
            throw ClPlanError("任务必须属于一个计划。")
        }
        let children = try ClPlanDatabase.records(db, .tasks, where: "parent_task_id = ?", [item.id])
        guard children.allSatisfy({ $0["plan_id"] == planID }) else { throw ClPlanError("请先调整子任务所属的计划。") }
        if !item["parent_task_id"].isEmpty {
            guard children.isEmpty, item["parent_task_id"] != item.id,
                  let parent = try ClPlanDatabase.entry(db, .tasks, item["parent_task_id"]),
                  parent["parent_task_id"].isEmpty, parent["plan_id"] == planID else {
                throw ClPlanError("主任务必须属于同一计划，且只支持一层子任务。")
            }
        }
    }

    static func append(_ db: Database, _ table: Table, taskID: String, content: String) throws {
        try ClPlanDatabase.save(db, table, Entry(["id": UUID().uuidString.lowercased(), "task_id": taskID, "created_at": LocalDay.timestamp(), "content": content]))
    }

    private static func replace(_ db: Database, _ table: Table, key: String, id: String, with values: [Entry]) throws {
        let needsIDCheck = table.keys == ["id"]
        if needsIDCheck, Set(values.map(\.id)).count != values.count { throw ClPlanError("关联记录 ID 重复。") }
        try ClPlanDatabase.remove(db, table, where: "\(key) = ?", [id])
        for (index, old) in values.enumerated() {
            if needsIDCheck, try ClPlanDatabase.entry(db, table, old.id) != nil { throw ClPlanError("关联记录已属于其他项目。") }
            var value = old
            value[key] = id
            value.set("sort_order", index)
            try ClPlanDatabase.save(db, table, value)
        }
    }

    static func progress(_ db: Database, _ owner: Owner, _ id: String) throws -> Entry? {
        try ClPlanDatabase.records(db, .instances, where: "owner_type = ? AND owner_id = ?", [owner.rawValue, id]).first
    }

    static func updateProgress(_ db: Database, owner: Owner, id: String, template: String, node: String) throws {
        let existing = try progress(db, owner, id)
        if let existing, template == existing["source_template_id"] {
            if !node.isEmpty, node != existing["current_node_id"] { try setNode(db, owner: owner, id: id, node: node) }
            return
        }
        let chosen = try ClPlanDatabase.entry(db, .templates, template)
        guard let chosen else {
            if existing != nil { return }
            throw ClPlanError("请先创建或选择进度方案。")
        }
        let templates = try ClPlanDatabase.records(db, .templateNodes, where: "template_id = ?", [chosen.id])
        try cloneProgress(db, owner: owner, id: id, template: chosen.id, title: chosen["name"], nameSource: chosen["name_source"], nodes: templates, selected: node)
    }

    private static func cloneProgress(_ db: Database, owner: Owner, id: String, template: String, title: String, nameSource: String, nodes: [Entry], selected: String, sourceIsInstance: Bool = false) throws {
        guard let initial = nodes.first(where: { $0["kind"] == "start" }) ?? nodes.first else {
            throw ClPlanError("进度方案没有可用节点。")
        }
        let instanceID = try progress(db, owner, id)?.id ?? "\(owner.rawValue)-progress-\(id)"
        let active = nodes.first { $0.id == selected || ($0.string("source_node_id") == selected && !selected.isEmpty) } ?? initial
        let currentID = "\(instanceID)-\(active.id)"
        try ClPlanDatabase.remove(db, .instanceNodes, where: "instance_id = ?", [instanceID])
        try ClPlanDatabase.save(db, .instances, Entry([
            "id": instanceID, "owner_type": owner.rawValue, "owner_id": id,
            "source_template_id": template.isEmpty ? nil : template, "template_name": title,
            "template_name_source": nameSource.isEmpty ? "user" : nameSource, "current_node_id": currentID
        ]))
        for node in nodes {
            try ClPlanDatabase.save(db, .instanceNodes, Entry([
                "id": "\(instanceID)-\(node.id)", "instance_id": instanceID,
                "source_node_id": sourceIsInstance ? node.string("source_node_id") : node.id,
                "name": node["name"], "kind": node["kind"], "color_value": node.number("color_value"),
                "sort_order": node.number("sort_order"), "name_source": node["name_source"]
            ]))
        }
        if owner != .recurrence { try setNode(db, owner: owner, id: id, node: currentID, logHistory: false) }
    }

    static func setNode(_ db: Database, owner: Owner, id: String, node: String, logHistory: Bool = true) throws {
        guard var instance = try progress(db, owner, id),
              let selected = try ClPlanDatabase.entry(db, .instanceNodes, node),
              selected["instance_id"] == instance.id,
              var item = try ClPlanDatabase.entry(db, owner.table, id) else { throw ClPlanError("进度节点已变化，请重新选择。") }
        let previousNode = instance["current_node_id"]
        instance["current_node_id"] = node
        try ClPlanDatabase.save(db, .instances, instance)
        guard owner != .recurrence else { return }
        item.set("completed_at", selected["kind"] == "end" ? (item.string("completed_at") ?? LocalDay.timestamp()) : nil)
        item["updated_at"] = LocalDay.timestamp()
        if owner == .task {
            let statuses = try ClPlanDatabase.records(db, .statuses)
            let done = selected["kind"] == "end"
            let currentStatus = statuses.first { $0.id == item["status_id"] }
            let targetStatus = statuses.first { "default-\($0.id)" == selected["source_node_id"] && $0.flag("completed") == done }
                ?? (currentStatus?.flag("completed") == done ? currentStatus : nil)
                ?? statuses.first { $0.flag("completed") == done }
            if let targetStatus {
                item["status_id"] = targetStatus.id
            }
            if logHistory, previousNode != node {
                if !item["recurrence_rule_id"].isEmpty { item.set("detached_from_rule", 1) }
                try append(db, .history, taskID: id, content: "进度：\(selected["name"])")
            }
        }
        try ClPlanDatabase.save(db, owner.table, item)
    }

    static func delete(_ db: Database, owner: Owner, id: String) throws {
        guard let item = try ClPlanDatabase.entry(db, owner.table, id) else { return }
        if owner == .plan {
            guard try ClPlanDatabase.records(db, .tasks, where: "plan_id = ?", [id]).isEmpty else { throw ClPlanError("请先删除该计划内的任务。") }
            let rules = try ClPlanDatabase.records(db, .recurrences, where: "plan_id = ?", [id])
            for rule in rules { try removeProgress(db, owner: .recurrence, id: rule.id) }
            for table: Table in [.milestones, .recurrences, .exclusions] {
                try ClPlanDatabase.remove(db, table, where: "plan_id = ?", [id])
            }
        } else {
            guard try ClPlanDatabase.records(db, .tasks, where: "parent_task_id = ?", [id]).isEmpty else { throw ClPlanError("请先删除或移走该主任务下的子任务。") }
            if let rule = item.string("recurrence_rule_id"), let day = item.string("occurrence_date") {
                let rulePlan = try ClPlanDatabase.entry(db, .recurrences, rule)?.string("plan_id")
                try ClPlanDatabase.save(db, .exclusions, Entry(["rule_id": rule, "occurrence_date": day, "plan_id": rulePlan ?? item.string("plan_id"), "created_at": LocalDay.timestamp()]))
            }
        }
        try removeRecord(db, owner: owner, id: id)
    }

    private static func removeProgress(_ db: Database, owner: Owner, id: String) throws {
        if let progress = try progress(db, owner, id) {
            try ClPlanDatabase.remove(db, .instanceNodes, where: "instance_id = ?", [progress.id])
            try ClPlanDatabase.remove(db, .instances, where: "id = ?", [progress.id])
        }
    }

    private static func removeRecord(_ db: Database, owner: Owner, id: String) throws {
        var children = [owner.tagTable, owner.contactTable, owner.reminderTable]
        if owner == .task { children += [.followups, .history] }
        for table in children { try ClPlanDatabase.remove(db, table, where: "\(owner.foreignKey) = ?", [id]) }
        try removeProgress(db, owner: owner, id: id)
        // Scheduled job rows remain until the platform reconciles their identifiers.
        try ClPlanDatabase.remove(db, owner.table, where: "id = ?", [id])
    }

    static func saveRecurrence(_ db: Database, rule: Entry, old: Entry?, template: String, materializing: Bool = true) throws {
        guard !rule["title"].trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              rule["title"].count <= 100, rule["description"].count <= 200,
              LocalDay.date(rule["start_date"]) != nil, LocalDay.date(rule["end_date"]) != nil,
              rule["start_date"] <= rule["end_date"],
              let plan = try ClPlanDatabase.entry(db, .plans, rule["plan_id"]) else { throw ClPlanError("请核对周期任务名称、日期和所属计划。") }
        guard try ClPlanDatabase.entry(db, .recurrences, rule.id) == old else { throw ClPlanError("周期规则已更新，请重新打开。") }
        var next = rule
        next["progress_template_id"] = template
        if let old, old != next { try reconcileOccurrences(db, old: old, replacement: next) }
        try ClPlanDatabase.save(db, .recurrences, next)
        try updateProgress(db, owner: .recurrence, id: next.id, template: template, node: "")
        try touch(db, owner: .plan, id: plan.id)
        if materializing { try materialize(db, planID: plan.id) }
    }

    static func deleteRecurrence(_ db: Database, rule: Entry) throws {
        guard try ClPlanDatabase.entry(db, .recurrences, rule.id) == rule else { throw ClPlanError("周期规则已更新，请重新打开。") }
        try reconcileOccurrences(db, old: rule, replacement: nil)
        try removeProgress(db, owner: .recurrence, id: rule.id)
        try ClPlanDatabase.remove(db, .recurrences, where: "id = ?", [rule.id])
        try touch(db, owner: .plan, id: rule["plan_id"])
    }

    private static func reconcileOccurrences(_ db: Database, old: Entry, replacement: Entry?) throws {
        let onlyText = replacement.map { next in
            old.fields.keys.allSatisfy { ["title", "description"].contains($0) || old.fields[$0] == next.fields[$0] }
        } ?? false
        for var item in try ClPlanDatabase.records(db, .tasks, where: "recurrence_rule_id = ? AND detached_from_rule = 0 AND occurrence_date >= ?", [old.id, LocalDay.key()]) {
            let count = try Int.fetchOne(db, sql: "SELECT (SELECT count(*) FROM tasks WHERE parent_task_id = ?) + (SELECT count(*) FROM task_followups WHERE task_id = ?) + (SELECT count(*) FROM task_history WHERE task_id = ?)", arguments: [item.id, item.id, item.id]) ?? 0
            let activeNode = try progress(db, .task, item.id)?["current_node_id"] ?? ""
            let kind = try ClPlanDatabase.entry(db, .instanceNodes, activeNode)?["kind"] ?? "start"
            if count > 0 || !item["completed_at"].isEmpty || kind != "start" {
                item.set("detached_from_rule", 1)
                try ClPlanDatabase.save(db, .tasks, item)
            } else if onlyText, let replacement {
                item["title"] = replacement["title"]
                item["description"] = replacement["description"]
                item["updated_at"] = LocalDay.timestamp()
                try ClPlanDatabase.save(db, .tasks, item)
            } else {
                try removeRecord(db, owner: .task, id: item.id)
            }
        }
    }

    static func touch(_ db: Database, owner: Owner, id: String) throws {
        try db.execute(sql: "UPDATE \(owner.table.rawValue) SET updated_at = ? WHERE id = ?", arguments: [LocalDay.timestamp(), id])
    }

    static func copyStructure(_ db: Database, source: Entry, title: String, start: Date, milestone: Bool, rule: Bool, tag: Bool, contact: Bool) throws {
        let name = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, name.count <= 100, let oldStart = LocalDay.date(source["start_date"]),
              try ClPlanDatabase.entry(db, .plans, source.id) == source else { throw ClPlanError("请核对计划名称、日期与内容是否有更新。") }
        let days = LocalDay.calendar.dateComponents([.day], from: oldStart, to: LocalDay.calendar.startOfDay(for: start)).day ?? 0
        func shifted(_ value: String) throws -> String {
            guard let date = LocalDay.date(value) else { throw ClPlanError("原计划包含无效日期。") }
            let new = LocalDay.add(days, to: date)
            guard (1900...2199).contains(LocalDay.calendar.component(.year, from: new)) else { throw ClPlanError("复用后的日期必须在 1900 至 2199 年之间。") }
            return LocalDay.key(new)
        }
        var item = source
        item["id"] = UUID().uuidString.lowercased()
        item["name"] = name
        item["start_date"] = try shifted(source["start_date"])
        item["target_date"] = try shifted(source["target_date"])
        item["updated_at"] = LocalDay.timestamp()
        item.set("completed_at", nil)
        item.set("reminder_enabled", 0)
        try ClPlanDatabase.save(db, .plans, item)
        try copyProgress(db, owner: .plan, from: source.id, to: item.id)
        if tag {
            try replace(db, .planTags, key: "plan_id", id: item.id, with: ClPlanDatabase.records(db, .planTags, where: "plan_id = ?", [source.id]))
        }
        if contact {
            try replace(db, .planContacts, key: "plan_id", id: item.id, with: ClPlanDatabase.records(db, .planContacts, where: "plan_id = ?", [source.id]))
        }
        if milestone {
            let old = try ClPlanDatabase.records(db, .milestones, where: "plan_id = ?", [source.id])
            try replace(db, .milestones, key: "plan_id", id: item.id, with: old.map { previous in
                var current = previous
                current["id"] = UUID().uuidString.lowercased()
                current["milestone_date"] = try shifted(previous["milestone_date"])
                current.set("completed", 0)
                return current
            })
        }
        if rule {
            for old in try ClPlanDatabase.records(db, .recurrences, where: "plan_id = ?", [source.id]) {
                var next = old
                next["id"] = UUID().uuidString.lowercased()
                next["plan_id"] = item.id
                next["start_date"] = try shifted(old["start_date"])
                next["end_date"] = try shifted(old["end_date"])
                try ClPlanDatabase.save(db, .recurrences, next)
                try copyProgress(db, owner: .recurrence, from: old.id, to: next.id)
            }
            try materialize(db, planID: item.id)
        }
    }

    private static func copyProgress(_ db: Database, owner: Owner, from: String, to: String) throws {
        guard let previous = try progress(db, owner, from) else { throw ClPlanError("缺少原进度快照。") }
        let nodes = try ClPlanDatabase.records(db, .instanceNodes, where: "instance_id = ?", [previous.id])
        guard let first = nodes.first(where: { $0["kind"] == "start" }) ?? nodes.first(where: { $0["kind"] != "end" }) else {
            throw ClPlanError("原进度方案缺少未完成节点。")
        }
        try cloneProgress(db, owner: owner, id: to, template: previous["source_template_id"], title: previous["template_name"],
                          nameSource: previous["template_name_source"], nodes: nodes, selected: first.id, sourceIsInstance: true)
    }

    static func restoreProgress(_ db: Database, owner: Owner, id: String, source: String, archive: ProgressArchive) throws {
        try cloneProgress(db, owner: owner, id: id, template: source, title: archive.templateName, nameSource: archive.templateNameSource,
                          nodes: archive.entries, selected: archive.entries[archive.currentNodeIndex].id, sourceIsInstance: true)
    }

    static func materialize(_ db: Database, planID: String? = nil, now: Date = .now) throws {
        let calendar = LocalDay.calendar
        let today = calendar.startOfDay(for: now)
        let horizon = LocalDay.add(30, to: today)
        let status = try ClPlanDatabase.records(db, .statuses).first(where: { !$0.flag("completed") })?.id ?? "todo"
        let defaultOffset = Int(try String.fetchOne(db, sql: "SELECT value FROM app_settings WHERE key='default_reminder_minutes'") ?? "") ?? -1
        let rules = try planID.map { try ClPlanDatabase.records(db, .recurrences, where: "enabled = 1 AND plan_id = ?", [$0]) }
            ?? ClPlanDatabase.records(db, .recurrences, where: "enabled = 1")
        for rule in rules {
            guard let first = LocalDay.date(rule["start_date"]), let last = LocalDay.date(rule["end_date"]),
                  let plan = try ClPlanDatabase.entry(db, .plans, rule["plan_id"]) else { continue }
            let weekdays = Set(rule["weekdays"].split(separator: ",").compactMap { Int($0) })
            let exclusions = Set(try ClPlanDatabase.records(db, .exclusions, where: "rule_id = ?", [rule.id]).map { $0["occurrence_date"] })
            let tags = try ClPlanDatabase.records(db, .planTags, where: "plan_id = ?", [plan.id])
            let snapshot = try progress(db, .recurrence, rule.id)
            let nodes = try snapshot.map { try ClPlanDatabase.records(db, .instanceNodes, where: "instance_id = ?", [$0.id]) } ?? []
            var date = max(today, first)
            let end = min(horizon, last)
            while date <= end {
                let day = LocalDay.key(date)
                let weekday = (calendar.component(.weekday, from: date) + 5) % 7 + 1
                date = LocalDay.add(1, to: date)
                guard weekdays.isEmpty || weekdays.contains(weekday), !exclusions.contains(day) else { continue }
                let id = "occurrence-\(rule.id)-\(day)"
                guard try Int.fetchOne(db, sql: "SELECT count(*) FROM tasks WHERE id = ? OR (recurrence_rule_id = ? AND occurrence_date = ?)", arguments: [id, rule.id, day]) == 0 else { continue }
                let reminder = !rule["start_time"].isEmpty && defaultOffset >= 0
                try ClPlanDatabase.save(db, .tasks, Entry(["id": id, "title": rule["title"], "description": rule["description"], "type": plan["category_name"], "status_id": status,
                    "start_date": day, "start_time": rule["start_time"], "source_category_id": plan.string("source_category_id"), "category_color_value": plan.number("category_color_value"),
                    "category_icon_name": plan["category_icon_name"], "plan_id": plan.id, "recurrence_rule_id": rule.id, "occurrence_date": day,
                    "reminder_enabled": reminder ? 1 : 0, "updated_at": LocalDay.timestamp(now)]))
                for tag in tags {
                    try ClPlanDatabase.save(db, .taskTags, Entry(["task_id": id, "tag": tag["name"], "source_tag_id": tag.string("source_tag_id"),
                        "color_value": tag.number("color_value"), "icon_name": tag["icon_name"], "sort_order": tag.number("sort_order")]))
                }
                if reminder {
                    try ClPlanDatabase.save(db, .taskReminders, Entry(["id": "reminder-default-\(id)", "task_id": id, "rule_type": "relative_duration", "offset_minutes": defaultOffset]))
                }
                if let snapshot, !nodes.isEmpty {
                    try cloneProgress(db, owner: .task, id: id, template: snapshot["source_template_id"], title: snapshot["template_name"], nameSource: snapshot["template_name_source"], nodes: nodes, selected: "", sourceIsInstance: true)
                } else {
                    try updateProgress(db, owner: .task, id: id, template: rule["progress_template_id"], node: "")
                }
            }
        }
    }
}
