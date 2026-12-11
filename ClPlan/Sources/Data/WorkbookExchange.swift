import Foundation
import GRDB

struct ProgressArchive: Codable {
    struct Node: Codable {
        let name: String
        let nameSource: String
        let sourceNodeId: String?
        let colorValue: Int
        let kind: String
        let sortOrder: Int
    }
    let templateName: String
    let templateNameSource: String
    let currentNodeIndex: Int
    let nodes: [Node]

    var entries: [Entry] {
        nodes.enumerated().map { index, item in
            Entry(["id": String(index), "name": item.name, "name_source": item.nameSource, "source_node_id": item.sourceNodeId,
                   "color_value": item.colorValue, "kind": item.kind, "sort_order": item.sortOrder])
        }
    }

    var valid: Bool {
        nodes.indices.contains(currentNodeIndex) && nodes.count <= 100 &&
            nodes.allSatisfy { !$0.name.isEmpty && ["start", "middle", "end"].contains($0.kind) && (0...0xffffffff).contains($0.colorValue) }
    }
}

enum ExchangeKind: String {
    case plans, contacts
    var label: String { self == .plans ? "计划" : "联系人" }
    var table: Table { self == .plans ? .plans : .contacts }
}

struct ExchangeBatch: Identifiable {
    let id = UUID()
    let kind: ExchangeKind
    var rows: [ExchangeRow]
}

struct ExchangeRow: Identifiable {
    var id: String
    let number: Int
    let original: Entry?
    var selected: Bool
    let values: [String: String]
    let baseline: [String: String]
    let local: [String: String]
    var fields: Set<String>

    var title: String { values["name"] ?? "" }
    var changes: [String] {
        let identities = ["category": "categoryId", "progressTemplate": "progressTemplateId", "progressNode": "progressNodeId",
                          "contacts": "contactIds", "quadrant": "tagIds", "tags": "tagIds"]
        return WorkbookExchange.editable.filter { key in
            guard let value = values[key] else { return false }
            return value != local[key] || identities[key].map { values[$0] != nil && values[$0] != local[$0] } == true
        }
    }
}

private extension WorkbookExchange {
    struct CategoryArchive: Codable { let name: String; let colorValue: Int; let iconName: String }
    struct TagArchive: Codable {
        let visibleName: String
        let group: String
        let sourceId: String?
        let name: String
        let colorValue: Int
        let iconName: String
        var entry: Entry { Entry(["name": name, "source_tag_id": sourceId, "color_value": colorValue, "icon_name": iconName]) }
    }
    struct ContactArchive: Codable {
        let visibleName: String
        let id: String
        let name: String
        let phone: String
        let remark: String
        var entry: Entry { Entry(["contact_id": id, "name": name, "phone": phone, "remark": remark]) }
    }
    struct MilestoneDTO: Codable {
        let id: String?
        let name: String
        let date: String
        let description: String?
        let completed: Bool?
    }
    struct ReminderDTO: Codable {
        let type: String
        let deliveryType: String?
        let enabled: Bool?
        let offsetMinutes: Int?
        let dayOffset: Int?
        let timeOfDay: String?
        let absoluteAt: String?
    }
    struct ProgressIdentity: Codable { let templateId: String; let nodeId: String; let templateName: String; let nodeName: String }
    struct RuleArchive: Codable {
        let planId: String
        let ruleId: String
        let templateId: String
        let nodeId: String
        let templateName: String
        let nodeName: String
        let sourceNodeId: String
        let data: ProgressArchive
    }
    struct RecurrenceDTO: Codable {
        let id: String?
        let title: String
        let description: String?
        let startDate: String
        let endDate: String
        let startTime: String?
        let weekdays: [Int]?
        let enabled: Bool?
        let progressTemplate: String?
        let progressNode: String?
        let progressSnapshotVersion: String?
        let progressSnapshot: RuleArchive?
        let progressIdentity: ProgressIdentity?
    }

    static func fieldAliases(_ kind: ExchangeKind) -> [String: String] {
        let pairs = kind == .plans ? planHeaders : contactHeaders
        var aliases = Dictionary(pairs.flatMap { field, title in
            (translations(title) + [field, title]).map { (normalize($0), field) }
        }, uniquingKeysWith: { first, _ in first })
        if kind == .plans {
            let additional = ["Plan ID": "id", "Plan name": "name", "Plan content": "description", "Start date": "startDate", "Target date": "targetDate",
                "Due date": "targetDate", "Category": "category", "Progress template": "progressTemplate", "Progress step": "progressNode",
                "Tags": "tags", "Contacts": "contacts", "Calendar display": "calendarDisplayMode", "Reminder rules": "reminders",
                "Milestones": "milestones", "Recurring tasks": "recurrenceRules"]
            aliases.merge(Dictionary(additional.map { (normalize($0.key), $0.value) }, uniquingKeysWith: { first, _ in first })) { first, _ in first }
        } else {
            for (title, field) in [("Contact ID", "id"), ("Name", "name"), ("Phone", "phone"), ("Note", "remark"), ("Remarks", "remark")] {
                aliases[normalize(title)] = field
            }
        }
        return aliases
    }

    static func normalize(_ value: String) -> String {
        value.lowercased().filter { !$0.isWhitespace && $0 != "_" && $0 != "-" }
    }

    static func translations(_ word: String) -> [String] { languages.map { ClPlanLanguage.text(word, locale: $0) } }

    static func yes(_ value: String) -> Bool {
        (translations("是") + ["yes", "true", "1", "on", "はい", "예"]).contains { normalize($0) == normalize(value) }
    }

    static func sheetDate(_ value: String, date1904: Bool) -> String? {
        if LocalDay.date(value) != nil { return value }
        guard let number = Double(value), number.isFinite, number.rounded(.towardZero) == number,
              (0...109_000).contains(number), date1904 || number != 60 else { return nil }
        guard let start = LocalDay.date(date1904 ? "1904-01-01" : "1899-12-31") else { return nil }
        return LocalDay.key(LocalDay.add(Int(number) - (!date1904 && number > 60 ? 1 : 0), to: start))
    }

    static func decode<Value: Decodable>(_ type: Value.Type, _ text: String) throws -> Value {
        do { return try JSONDecoder().decode(type, from: Data(text.utf8)) }
        catch { throw ClPlanError("表格中的结构化字段格式无效。") }
    }
    static func decodeArray<Value: Decodable>(_ type: Value.Type, _ text: String) throws -> [Value] {
        text.isEmpty ? [] : try decode([Value].self, text)
    }
    static func json<Value: Encodable>(_ value: Value) throws -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return String(decoding: try encoder.encode(value), as: UTF8.self)
    }

    static func definition(_ candidates: [Entry], id: String, name: String, preferName: Bool, fallback: Entry?, allowMissing: Bool) throws -> Entry? {
        if !preferName, !id.isEmpty, let match = candidates.first(where: { $0.id == id }) { return match }
        if name.isEmpty && id.isEmpty { return fallback }
        let matches = candidates.filter { item in
            item["name"] == name || (item["name_source"] == "system" && translations(item["name"]).contains(name))
        }
        if matches.count == 1 { return matches.first }
        if allowMissing && matches.isEmpty { return nil }
        throw ClPlanError("表格引用的资料不存在或名称不唯一：\(name.isEmpty ? id : name)")
    }

    static func tokens(_ text: String) -> [String] {
        text.split(whereSeparator: { $0 == "," || $0 == "，" }).map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
    }

    static func quadrant(_ tag: Entry) -> Bool {
        tag.id.hasPrefix("quadrant-") || tag["source_tag_id"].hasPrefix("quadrant-") || ["重要且紧急", "重要不紧急", "不重要但紧急", "不重要不紧急"].contains(tag["name"])
    }

    static func importTags(_ row: ExchangeRow, group: String, snapshot: WorkspaceSnapshot) throws -> [Entry] {
        let names = tokens(row.values[group] ?? "")
        let ids = tokens(row.values["tagIds"] ?? "")
        let baseline = row.baseline
        let matches = group == "quadrant"
        let candidates = snapshot[.tags].filter { quadrant($0) == matches }
        let history = baseline["tagSnapshotVersion"] == "1" ? try decodeArray(TagArchive.self, baseline["tagSelections"] ?? "") : []
        let sameText = row.values[group] == baseline[group]
        let sameIDs = row.values["tagIds"] == baseline["tagIds"]
        if sameText && sameIDs && !history.isEmpty { return history.filter { $0.group == group }.map(\.entry) }
        var items: [Entry] = []
        if !sameText || ids.isEmpty {
            for name in names {
                if let preserved = history.first(where: { $0.group == group && $0.visibleName == name }), sameIDs {
                    items.append(preserved.entry)
                } else {
                    guard let tag = try definition(candidates, id: "", name: name, preferName: true, fallback: nil, allowMissing: false) else { continue }
                    items.append(Entry(["name": tag["name"], "source_tag_id": tag.id, "color_value": tag.number("color_value"), "icon_name": tag["icon_name"]]))
                }
            }
        } else {
            for id in ids {
                if let tag = candidates.first(where: { $0.id == id }) {
                    items.append(Entry(["name": tag["name"], "source_tag_id": tag.id, "color_value": tag.number("color_value"), "icon_name": tag["icon_name"]]))
                } else if let preserved = history.first(where: { $0.group == group && $0.sourceId == id }) {
                    items.append(preserved.entry)
                }
            }
        }
        guard Set(items.map { $0["name"] }).count == items.count, !matches || items.count <= 1 else { throw ClPlanError("导入标签重复，或选择了多个四象限标签。") }
        return items
    }

    static func importContacts(_ row: ExchangeRow, snapshot: WorkspaceSnapshot) throws -> [Entry] {
        let ids = tokens(row.values["contactIds"] ?? "")
        let names = tokens(row.values["contacts"] ?? "")
        let history = row.baseline["contactSnapshotVersion"] == "1" ? try decodeArray(ContactArchive.self, row.baseline["contactSelections"] ?? "") : []
        let sameText = row.values["contacts"] == row.baseline["contacts"]
        let sameIDs = row.values["contactIds"] == row.baseline["contactIds"]
        if sameText && sameIDs && !history.isEmpty { return history.map(\.entry) }
        var entries: [Entry] = []
        if !ids.isEmpty && (sameText || row.baseline.isEmpty || !sameIDs) {
            for id in ids {
                if let entry = snapshot.entry(.contacts, id) {
                    entries.append(ContactArchive(visibleName: entry["name"], id: id, name: entry["name"], phone: entry["phone"], remark: entry["remark"]).entry)
                } else if let preserved = history.first(where: { $0.id == id }) {
                    entries.append(preserved.entry)
                } else { throw ClPlanError("导入的联系人 ID 不存在：\(id)") }
            }
        } else {
            for name in names {
                if let previous = history.first(where: { $0.visibleName == name }) { entries.append(previous.entry); continue }
                guard let entry = try definition(snapshot[.contacts], id: "", name: name, preferName: true, fallback: nil, allowMissing: false) else { continue }
                entries.append(ContactArchive(visibleName: name, id: entry.id, name: entry["name"], phone: entry["phone"], remark: entry["remark"]).entry)
            }
        }
        guard Set(entries.map { $0["contact_id"] }).count == entries.count else { throw ClPlanError("导入的联系人存在重复项。") }
        return entries
    }

    static func display(_ entry: Entry, locale: Locale) -> String {
        entry["name_source"] == "system" ? ClPlanLanguage.text(entry["name"], locale: locale) : entry["name"]
    }

    static func exportedTags(_ item: Entry, data: WorkspaceSnapshot, locale: Locale) -> [TagArchive] {
        data.children(.planTags, item.id).map { tag in
            let title = data.entry(.tags, tag["source_tag_id"]).map { display($0, locale: locale) } ?? tag["name"]
            return TagArchive(visibleName: title, group: quadrant(tag) ? "quadrant" : "tags", sourceId: tag.string("source_tag_id"),
                              name: tag["name"], colorValue: tag.number("color_value"), iconName: tag["icon_name"])
        }
    }

    static func exportedContacts(_ item: Entry, data: WorkspaceSnapshot) -> [ContactArchive] {
        data.children(.planContacts, item.id).map { ContactArchive(visibleName: $0["name"], id: $0["contact_id"], name: $0["name"], phone: $0["phone"], remark: $0["remark"]) }
    }

    static func progressArchive(_ owner: Owner, _ id: String, data: WorkspaceSnapshot) -> ProgressArchive? {
        guard let instance = data.progress(owner, id) else { return nil }
        let nodes = data.nodes(owner, id)
        guard let index = nodes.firstIndex(where: { $0.id == instance["current_node_id"] }) else { return nil }
        return ProgressArchive(templateName: instance["template_name"], templateNameSource: instance["template_name_source"], currentNodeIndex: index,
            nodes: nodes.map { ProgressArchive.Node(name: $0["name"], nameSource: $0["name_source"], sourceNodeId: $0.string("source_node_id"),
                                                  colorValue: $0.number("color_value"), kind: $0["kind"], sortOrder: $0.number("sort_order")) })
    }

    static func baseline(_ item: Entry, values: [String: String], data: WorkspaceSnapshot, locale: Locale) throws -> [String: String] {
        var copy = values
        copy["categorySnapshotVersion"] = "1"
        copy["categorySnapshot"] = try json(CategoryArchive(name: item["category_name"], colorValue: item.number("category_color_value"), iconName: item["category_icon_name"]))
        if let archive = progressArchive(.plan, item.id, data: data) {
            copy["progressSnapshotVersion"] = "1"
            copy["progressSnapshot"] = try json(archive)
        }
        copy["listEditVersion"] = "1"
        copy["tagSnapshotVersion"] = "1"
        copy["contactSnapshotVersion"] = "1"
        copy["tagSelections"] = try json(exportedTags(item, data: data, locale: locale))
        copy["contactSelections"] = try json(exportedContacts(item, data: data))
        return copy
    }

    static func exportValues(_ item: Entry, kind: ExchangeKind, data: WorkspaceSnapshot, locale: Locale) throws -> [String: String] {
        if kind == .contacts { return ["id": item.id, "name": item["name"], "phone": item["phone"], "remark": item["remark"]] }
        let tags = exportedTags(item, data: data, locale: locale)
        let contacts = exportedContacts(item, data: data)
        let progress = data.progress(.plan, item.id)
        let node = data.currentNode(.plan, item.id)
        let templateID = progress?["source_template_id"] ?? ""
        let template = data.entry(.templates, templateID).map { display($0, locale: locale) } ?? progress?["template_name"] ?? ""
        let nodeTitle = node.map { display($0, locale: locale) } ?? ""
        let category = data.entry(.categories, item["source_category_id"]).map { display($0, locale: locale) } ?? item["category_name"]
        let reminders = data.children(.planReminders, item.id).map { rule in
            ReminderDTO(type: rule["rule_type"], deliveryType: rule["delivery_type"], enabled: rule.flag("enabled"), offsetMinutes: rule.optionalNumber("offset_minutes"),
                        dayOffset: rule.optionalNumber("day_offset"), timeOfDay: rule.string("time_of_day"), absoluteAt: rule.string("absolute_at"))
        }
        let milestones = data.children(.milestones, item.id).map {
            MilestoneDTO(id: $0.id, name: $0["name"], date: $0["milestone_date"], description: $0["description"], completed: $0.flag("completed"))
        }
        let recurrences = data.children(.recurrences, item.id).map { rule in
            let progress = data.progress(.recurrence, rule.id)
            let node = data.currentNode(.recurrence, rule.id)
            let templateID = progress?["source_template_id"] ?? rule["progress_template_id"]
            let nodeID = node?.string("source_node_id") ?? node?.id ?? ""
            let template = data.entry(.templates, templateID).map { display($0, locale: locale) } ?? progress?["template_name"] ?? ""
            let title = node.map { display($0, locale: locale) } ?? ""
            let archived = progressArchive(.recurrence, rule.id, data: data).map { RuleArchive(planId: item.id, ruleId: rule.id,
                templateId: templateID, nodeId: nodeID, templateName: template, nodeName: title, sourceNodeId: node?["source_node_id"] ?? "", data: $0) }
            let identity = templateID.isEmpty || nodeID.isEmpty ? nil : ProgressIdentity(templateId: templateID, nodeId: nodeID, templateName: template, nodeName: title)
            return RecurrenceDTO(id: rule.id, title: rule["title"], description: rule["description"], startDate: rule["start_date"], endDate: rule["end_date"],
                startTime: rule["start_time"], weekdays: rule["weekdays"].split(separator: ",").compactMap { Int($0) }, enabled: rule.flag("enabled"),
                progressTemplate: template, progressNode: title, progressSnapshotVersion: archived == nil ? nil : "1", progressSnapshot: archived, progressIdentity: identity)
        }
        return [
            "id": item.id, "name": item["name"], "description": item["description"], "category": category, "categoryId": item["source_category_id"],
            "startDate": item["start_date"], "targetDate": item["target_date"], "completedAt": item["completed_at"], "updatedAt": item["updated_at"],
            "progressTemplate": template, "progressTemplateId": templateID, "progressNode": nodeTitle, "progressNodeId": node?["source_node_id"] ?? "",
            "quadrant": tags.first(where: { $0.group == "quadrant" })?.visibleName ?? "",
            "tags": tags.filter { $0.group == "tags" }.map(\.visibleName).joined(separator: ","), "tagIds": tags.compactMap(\.sourceId).joined(separator: ","),
            "contacts": contacts.map(\.visibleName).joined(separator: ","), "contactIds": contacts.map(\.id).joined(separator: ","),
            "calendarDisplayMode": ClPlanLanguage.text(modes[item["calendar_display_mode"]] ?? "整个期间", locale: locale),
            "reminderEnabled": ClPlanLanguage.text(item.flag("reminder_enabled") ? "是" : "否", locale: locale),
            "reminders": try json(reminders), "milestones": try json(milestones), "recurrenceRules": try json(recurrences)
        ]
    }
}

enum WorkbookExchange {
    static let planHeaders: [(String, String)] = [
        ("id", "计划ID"), ("name", "计划名称"), ("description", "计划内容"), ("category", "分类"),
        ("progressTemplate", "进度方案"), ("progressNode", "进度节点"), ("quadrant", "四象限标签"), ("tags", "普通标签"),
        ("startDate", "开始日期"), ("targetDate", "目标日期"), ("contacts", "联系人"), ("calendarDisplayMode", "日历显示"),
        ("reminderEnabled", "启用提醒"), ("reminders", "提醒规则"), ("completedAt", "完成时间"),
        ("updatedAt", "更新时间"), ("contactIds", "联系人ID"), ("milestones", "里程碑"), ("recurrenceRules", "周期任务"),
        ("categoryId", "分类ID"), ("progressTemplateId", "进度方案ID"), ("progressNodeId", "进度节点ID"), ("tagIds", "标签ID")
    ]
    static let contactHeaders = [("id", "联系人ID"), ("name", "姓名"), ("phone", "电话"), ("remark", "备注")]
    static let editable = ["name", "description", "category", "progressTemplate", "progressNode", "quadrant", "tags",
                           "startDate", "targetDate", "contacts", "calendarDisplayMode", "reminderEnabled", "reminders", "milestones", "recurrenceRules", "phone", "remark"]
    static let modes = ["whole_period": "整个期间", "endpoints": "仅起止日", "start_only": "仅开始日", "target_only": "仅目标日"]
    private static let schemaName = "_ClPlanSchema"
    private static let languages = ["zh-Hans", "zh-Hant", "en", "ja", "ko"].map(Locale.init(identifier:))

    static func read(_ bytes: Data, kind: ExchangeKind, data: WorkspaceSnapshot, locale: Locale) throws -> ExchangeBatch {
        let book = try OpenXMLWorkbook(bytes: bytes)
        let schema = book.sheets.first { $0.name == schemaName }
        let headers = kind == .plans ? planHeaders : contactHeaders
        let supported = Set(headers.map(\.0))
        var keys: [String]
        let worksheet: OpenXMLWorkbook.Sheet
        if let schema, schema.rows.first?.first == "ClPlanSchema" {
            let meta = schema.rows[0]
            guard meta.count >= 5, ["2", "3", "4"].contains(meta[1]), meta[2] == kind.rawValue, schema.rows.count > 1,
                  let sheet = book.sheets.first(where: { $0.name == meta[4] }) else { throw ClPlanError("文件类型、结构版本或工作表与此导入入口不匹配。") }
            keys = schema.rows[1].map { supported.contains($0) ? $0 : "" }
            worksheet = sheet
        } else {
            let aliases = fieldAliases(kind)
            let required: Set<String> = kind == .plans ? ["name", "startDate", "targetDate"] : ["name"]
            guard let sheet = book.sheets.first(where: { sheet in
                sheet.name != schemaName && required.isSubset(of: Set((sheet.rows.first ?? []).map { aliases[normalize($0)] ?? "" }))
            }) else { throw ClPlanError("找不到包含必填列的工作表。") }
            keys = (sheet.rows.first ?? []).map { aliases[normalize($0)] ?? "" }
            worksheet = sheet
        }
        let present = keys.filter { !$0.isEmpty }
        guard present.count == Set(present).count else { throw ClPlanError("导入表格包含重复的字段。") }
        let required: Set<String> = kind == .plans ? ["name", "startDate", "targetDate"] : ["name"]
        guard required.isSubset(of: Set(present)) else { throw ClPlanError("导入表格缺少必填字段。") }
        guard worksheet.rows.count <= 10_001 else { throw ClPlanError("表格最多包含 10,000 条数据。") }
        var baselines: [String: [String: String]] = [:]
        if let schema, schema.rows.count >= 3, schema.rows[2].first == "ClPlanEditBaselines" {
            for line in schema.rows.dropFirst(3) where line.count >= 2 && !line[0].isEmpty {
                guard baselines[line[0]] == nil else { throw ClPlanError("表格包含重复的快照 ID。") }
                baselines[line[0]] = try decode([String: String].self, line[1])
            }
        }
        var ids: Set<String> = []
        var rows: [ExchangeRow] = []
        for (offset, cells) in worksheet.rows.dropFirst().enumerated() where !cells.allSatisfy(\.isEmpty) {
            let number = offset + 2
            var values: [String: String] = [:]
            for (index, key) in keys.enumerated() where !key.isEmpty {
                let value = cells.indices.contains(index) ? cells[index].trimmingCharacters(in: .whitespacesAndNewlines) : ""
                guard value != "\u{0001}" else { throw ClPlanError("第 \(number) 行包含公式，请转为值后导入。") }
                values[key] = value
            }
            let rawID = values["id"] ?? ""
            let id = rawID.isEmpty ? UUID().uuidString.lowercased() : rawID
            guard ids.insert(id).inserted, let name = values["name"], !name.isEmpty else { throw ClPlanError("第 \(number) 行姓名或名称为空，或 ID 重复。") }
            if kind == .plans {
                guard name.count <= 100, (values["description"] ?? "").count <= 200,
                      let start = sheetDate(values["startDate"] ?? "", date1904: book.date1904),
                      let end = sheetDate(values["targetDate"] ?? "", date1904: book.date1904), start <= end else { throw ClPlanError("第 \(number) 行名称、内容或日期无效。") }
                values["startDate"] = start
                values["targetDate"] = end
            } else if (values["remark"] ?? "").count > 100 { throw ClPlanError("第 \(number) 行联系人备注超过 100 字。") }
            let original = data.entry(kind.table, id)
            let local = try original.map { try exportValues($0, kind: kind, data: data, locale: locale) } ?? [:]
            var row = ExchangeRow(id: id, number: number, original: original, selected: true, values: values,
                                  baseline: baselines[id] ?? [:], local: local, fields: [])
            row.fields = Set(row.changes)
            if row.fields.contains("progressNode") || row.fields.contains("progressTemplate") { row.fields.formUnion(["progressNode", "progressTemplate"]) }
            rows.append(row)
        }
        guard !rows.isEmpty else { throw ClPlanError("表格中没有可导入的记录。") }
        return ExchangeBatch(kind: kind, rows: rows)
    }

    static func apply(_ batch: ExchangeBatch, db: Database, snapshot: WorkspaceSnapshot) throws {
        let rows = batch.rows.filter(\.selected)
        if batch.kind == .contacts {
            let ids = Set(rows.map(\.id))
            let others = try ClPlanDatabase.records(db, .contacts).filter { !ids.contains($0.id) }
            var identities = Set(others.map { $0["name"].lowercased() + "\u{0}" + $0["phone"] })
            for row in rows {
                guard try ClPlanDatabase.entry(db, .contacts, row.id) == row.original else { throw ClPlanError("联系人已变化，请重新打开导入预览核对。") }
                var item = row.original ?? Entry(["id": row.id, "name": "", "phone": "", "remark": ""])
                for key in ["name", "phone", "remark"] where row.original == nil || row.fields.contains(key) {
                    if let value = row.values[key] { item[key] = value }
                }
                guard identities.insert(item["name"].lowercased() + "\u{0}" + item["phone"]).inserted else { throw ClPlanError("联系人姓名和电话重复。") }
                try ClPlanDatabase.save(db, .contacts, item)
            }
            return
        }
        for row in rows where row.original == nil || !row.fields.isEmpty {
            try applyPlan(row, db: db, snapshot: snapshot)
        }
    }

    private static func applyPlan(_ row: ExchangeRow, db: Database, snapshot: WorkspaceSnapshot) throws {
        let values = row.values
        func selected(_ name: String) -> Bool { values[name] != nil && (row.original == nil || row.fields.contains(name)) }
        func value(_ key: String) -> String { values[key] ?? "" }
        func unchanged(_ label: String, _ id: String) -> Bool {
            value(label) == row.baseline[label] && value(id) == row.baseline[id]
        }
        var draft = RecordDraft(owner: .plan, original: row.original, data: snapshot)
        draft.record["id"] = row.id
        for (key, column) in [("name", "name"), ("description", "description"), ("startDate", "start_date"), ("targetDate", "target_date")] where selected(key) {
            draft.record[column] = value(key)
        }
        if selected("category") {
            let category = try definition(snapshot[.categories], id: value("categoryId"), name: value("category"), preferName: row.baseline["category"] != nil && !unchanged("category", "categoryId") && value("categoryId") == row.baseline["categoryId"], fallback: nil, allowMissing: true)
            if category == nil, unchanged("category", "categoryId"), row.baseline["categorySnapshotVersion"] == "1" {
                let archive = try decode(CategoryArchive.self, row.baseline["categorySnapshot"] ?? "")
                draft.record.set("source_category_id", value("categoryId").isEmpty ? nil : value("categoryId"))
                draft.record["category_name"] = archive.name
                draft.record["category_icon_name"] = archive.iconName
                draft.record.set("category_color_value", archive.colorValue)
            } else if let category {
                draft.record["source_category_id"] = category.id
                draft.record["category_name"] = category["name"]
                draft.record["category_icon_name"] = category["icon_name"]
                draft.record.set("category_color_value", category.number("color_value"))
            } else {
                guard value("category").isEmpty else { throw ClPlanError("第 \(row.number) 行分类不存在。") }
                draft.record.set("source_category_id", nil)
                draft.record["category_name"] = ""
                draft.record["category_icon_name"] = "project"
                draft.record.set("category_color_value", 4287532691)
            }
        }
        var archive: ProgressArchive?
        if selected("progressTemplate") || selected("progressNode") {
            let hasHistorical = row.baseline["progressSnapshotVersion"] == "1" &&
                unchanged("progressTemplate", "progressTemplateId") && unchanged("progressNode", "progressNodeId")
            if hasHistorical, snapshot.entry(.templates, value("progressTemplateId")) == nil {
                archive = try decode(ProgressArchive.self, row.baseline["progressSnapshot"] ?? "")
                guard archive?.valid == true else { throw ClPlanError("第 \(row.number) 行进度快照无效。") }
            } else if let template = try definition(snapshot[.templates], id: value("progressTemplateId"), name: value("progressTemplate"),
                preferName: row.baseline["progressTemplate"] != nil && !unchanged("progressTemplate", "progressTemplateId") && value("progressTemplateId") == row.baseline["progressTemplateId"],
                fallback: snapshot[.templates].first, allowMissing: false) {
                draft.template = template.id
                let nodes = snapshot.children(.templateNodes, template.id)
                let same = snapshot.progress(.plan, row.id)?["source_template_id"] == template.id
                let chosen = try definition(nodes, id: value("progressNodeId"), name: value("progressNode"),
                    preferName: row.baseline["progressNode"] != nil && !unchanged("progressNode", "progressNodeId") && value("progressNodeId") == row.baseline["progressNodeId"],
                    fallback: nodes.first, allowMissing: false)
                if same, let chosen {
                    draft.progressNode = snapshot.nodes(.plan, row.id).first { $0["source_node_id"] == chosen.id }?.id ?? draft.progressNode
                } else {
                    draft.progressNode = chosen?.id ?? ""
                }
            }
        }
        if selected("calendarDisplayMode") {
            let mode = value("calendarDisplayMode")
            let found = modes.first { key, title in mode == key || translations(title).contains(mode) }?.key
            guard mode.isEmpty || found != nil else { throw ClPlanError("第 \(row.number) 行日历显示方式无效。") }
            draft.record["calendar_display_mode"] = found ?? "whole_period"
        }
        if selected("reminderEnabled") { draft.record.set("reminder_enabled", yes(value("reminderEnabled")) ? 1 : 0) }
        if selected("reminders") {
            let rules = try decodeArray(ReminderDTO.self, value("reminders"))
            draft.reminders = try rules.enumerated().map { index, rule in
                guard rule.type == "absolute", let time = rule.absoluteAt, LocalDay.moment(time) != nil,
                      ["notification", "alarm"].contains(rule.deliveryType ?? "notification") else { throw ClPlanError("第 \(row.number) 行提醒格式无效。") }
                let previous = draft.reminders.indices.contains(index) ? draft.reminders[index].id : UUID().uuidString.lowercased()
                return Entry(["id": previous, "rule_type": rule.type, "delivery_type": rule.deliveryType ?? "notification", "absolute_at": time, "enabled": rule.enabled == false ? 0 : 1])
            }
        }
        if selected("milestones") {
            let milestones = try decodeArray(MilestoneDTO.self, value("milestones"))
            draft.milestones = try milestones.map { item in
                guard !item.name.isEmpty, LocalDay.date(item.date) != nil else { throw ClPlanError("第 \(row.number) 行里程碑格式无效。") }
                return Entry(["id": item.id ?? UUID().uuidString.lowercased(), "name": item.name, "milestone_date": item.date,
                              "description": item.description ?? "", "completed": item.completed == true ? 1 : 0])
            }
        }
        for group in ["quadrant", "tags"] where selected(group) {
            draft.tags.removeAll { quadrant($0) == (group == "quadrant") }
            draft.tags += try importTags(row, group: group, snapshot: snapshot)
        }
        if selected("contacts") { draft.contacts = try importContacts(row, snapshot: snapshot) }
        try WorkspaceRepository.save(db, draft)
        if let archive { try WorkspaceRepository.restoreProgress(db, owner: .plan, id: row.id, source: value("progressTemplateId"), archive: archive) }
        if row.original == nil || selected("progressNode"), let timestamp = values["completedAt"], !timestamp.isEmpty {
            guard LocalDay.moment(timestamp) != nil || LocalDay.date(timestamp) != nil else { throw ClPlanError("第 \(row.number) 行完成时间无效。") }
            if let plan = try ClPlanDatabase.entry(db, .plans, row.id), !plan["completed_at"].isEmpty {
                try db.execute(sql: "UPDATE plans SET completed_at = ? WHERE id = ?", arguments: [timestamp, row.id])
            }
        }
        if selected("recurrenceRules") { try importRecurrences(row, db: db, snapshot: snapshot) }
    }

    private static func importRecurrences(_ row: ExchangeRow, db: Database, snapshot: WorkspaceSnapshot) throws {
        let imported = try decodeArray(RecurrenceDTO.self, row.values["recurrenceRules"] ?? "")
        let old = try ClPlanDatabase.records(db, .recurrences, where: "plan_id = ?", [row.id])
        var ids: Set<String> = []
        for item in imported {
            let id = item.id ?? UUID().uuidString.lowercased()
            let previous = old.first { $0.id == id }
            guard ids.insert(id).inserted, (item.weekdays ?? []).allSatisfy({ (1...7).contains($0) }),
                  let day = LocalDay.date(item.startDate), (item.startTime ?? "").isEmpty || LocalDay.time(item.startTime ?? "", on: day) != nil else {
                throw ClPlanError("第 \(row.number) 行周期任务无效。")
            }
            let identity = item.progressIdentity
            let archive = item.progressSnapshot
            let retain = item.progressSnapshotVersion == "1" && archive?.planId == row.id && archive?.ruleId == id &&
                archive?.templateName == item.progressTemplate && archive?.nodeName == item.progressNode &&
                snapshot.entry(.templates, archive?.templateId ?? "") == nil
            let template = try definition(snapshot[.templates], id: retain ? "" : identity?.templateId ?? "",
                name: retain ? "" : item.progressTemplate ?? "", preferName: identity != nil && item.progressTemplate != identity?.templateName,
                fallback: snapshot[.templates].first, allowMissing: false)
            guard let template else { throw ClPlanError("缺少可用进度方案。") }
            let record = Entry(["id": id, "plan_id": row.id, "title": item.title, "description": item.description ?? "",
                "start_date": item.startDate, "end_date": item.endDate, "start_time": item.startTime ?? "",
                "weekdays": Set(item.weekdays ?? []).sorted().map(String.init).joined(separator: ","), "enabled": item.enabled == false ? 0 : 1])
            try WorkspaceRepository.saveRecurrence(db, rule: record, old: previous, template: template.id, materializing: false)
            if retain, let archive {
                guard archive.data.valid else { throw ClPlanError("周期任务进度快照无效。") }
                try WorkspaceRepository.restoreProgress(db, owner: .recurrence, id: id, source: archive.templateId, archive: archive.data)
            } else if let node = try definition(snapshot.children(.templateNodes, template.id), id: identity?.nodeId ?? "",
                name: item.progressNode ?? "", preferName: identity != nil && item.progressNode != identity?.nodeName,
                fallback: nil, allowMissing: false),
                let instance = try WorkspaceRepository.progress(db, .recurrence, id),
                let selected = try ClPlanDatabase.records(db, .instanceNodes, where: "instance_id = ? AND source_node_id = ?", [instance.id, node.id]).first {
                try WorkspaceRepository.setNode(db, owner: .recurrence, id: id, node: selected.id)
            }
        }
        for entry in old where !ids.contains(entry.id) { try WorkspaceRepository.deleteRecurrence(db, rule: entry) }
        try WorkspaceRepository.materialize(db, planID: row.id)
    }

    static func encode(_ kind: ExchangeKind, data: WorkspaceSnapshot, locale: Locale, entries: [Entry]? = nil) throws -> Data {
        let title = ClPlanLanguage.text(kind.label, locale: locale)
        let headers = kind == .plans ? planHeaders : contactHeaders
        var rows = [headers.map { ClPlanLanguage.text($0.1, locale: locale) }]
        var schema = [["ClPlanSchema", "4", kind.rawValue, locale.identifier, title], headers.map(\.0)]
        if kind == .plans { schema.append(["ClPlanEditBaselines"]) }
        for entry in entries ?? data[kind.table] {
            let values = try exportValues(entry, kind: kind, data: data, locale: locale)
            rows.append(headers.map { values[$0.0] ?? "" })
            if kind == .plans { schema.append([entry.id, try json(try baseline(entry, values: values, data: data, locale: locale))]) }
        }
        var help: [[String]] = [
            [ClPlanLanguage.text(kind == .plans ? "ClPlan 计划导入说明" : "ClPlan 联系人导入说明", locale: locale)],
            [ClPlanLanguage.text(kind == .plans ? "计划名称、开始日期、目标日期为必填项。" : "姓名为必填项。", locale: locale)]
        ]
        var names: [(name: String, reference: String)] = []
        var validations: [(range: String, formula: String)] = []
        let guide = ClPlanLanguage.text("填写说明", locale: locale)
        if kind == .plans {
            let templates = data[.templates]
            let lists: [[String]] = [
                data[.categories].map { display($0, locale: locale) },
                templates.map { display($0, locale: locale) },
                data[.tags].filter(quadrant).map { display($0, locale: locale) },
                ["whole_period", "endpoints", "start_only", "target_only"].map { ClPlanLanguage.text(modes[$0] ?? "", locale: locale) },
                ["是", "否"].map { ClPlanLanguage.text($0, locale: locale) },
                data[.tags].filter { !quadrant($0) }.map { display($0, locale: locale) },
                data[.contacts].map { $0["name"] }
            ] + templates.map { data.children(.templateNodes, $0.id).map { display($0, locale: locale) } }
            let labels = ["分类", "进度方案", "四象限标签", "日历显示", "启用提醒", "普通标签", "联系人"]
            help.append(labels.map { ClPlanLanguage.text($0, locale: locale) } + templates.map { display($0, locale: locale) })
            for index in 0..<(lists.map(\.count).max() ?? 0) {
                help.append(lists.map { $0.indices.contains(index) ? $0[index] : "" })
            }
            let listNames = ["ClPlanCategories", "ClPlanTemplates", "ClPlanQuadrants", "ClPlanCalendarModes", "ClPlanYesNo", "ClPlanTags", "ClPlanContacts"]
                + templates.indices.map { "ClPlanNodes\($0 + 1)" }
            let quotedGuide = "'" + guide.replacingOccurrences(of: "'", with: "''") + "'"
            for (index, list) in lists.enumerated() where !list.isEmpty {
                let column = OpenXMLWorkbook.column(index)
                names.append((listNames[index], "\(quotedGuide)!$\(column)$4:$\(column)$\(3 + list.count)"))
            }
            for (index, column) in ["D", "E", "G", "L", "M"].enumerated() where !lists[index].isEmpty {
                validations.append(("\(column)2:\(column)10001", listNames[index]))
            }
            if !templates.isEmpty { validations.append(("F2:F10001", "INDIRECT(\"ClPlanNodes\"&MATCH(E2,ClPlanTemplates,0))")) }
        }
        return try OpenXMLWorkbook.encode([.init(name: title, rows: rows, hidePrimaryKey: true, validations: validations),
            .init(name: guide, rows: help), .init(name: schemaName, rows: schema, hidden: true)], namedRanges: names)
    }
}
