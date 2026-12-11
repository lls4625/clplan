import SwiftUI

extension Binding where Value == Entry {
    subscript(_ key: String) -> Binding<String> {
        Binding<String>(get: { wrappedValue[key] }, set: { wrappedValue[key] = $0 })
    }
}

struct DateField: View {
    let title: LocalizedStringKey
    @Binding var value: String

    init(_ title: LocalizedStringKey, value: Binding<String>) {
        self.title = title
        _value = value
    }

    var body: some View {
        DatePicker(title, selection: Binding(get: { LocalDay.date(value) ?? .now }, set: { value = LocalDay.key($0) }), displayedComponents: .date)
    }
}

struct TimeField: View {
    @Binding var value: String

    var body: some View {
        Toggle("指定时间", isOn: Binding(get: { !value.isEmpty }, set: { value = $0 ? LocalDay.timeKey(.now) : "" }))
        if !value.isEmpty {
            DatePicker("时间", selection: Binding(get: { LocalDay.time(value, on: .now) ?? .now }, set: { value = LocalDay.timeKey($0) }), displayedComponents: .hourAndMinute)
        }
    }
}

struct RecordEditor: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(ClPlanStore.self) private var store
    @State private var draft: RecordDraft
    @State private var original: RecordDraft
    @State private var discard = false
    @State private var reminderIntent = false
    @State private var error: String?
    var onSaved: (() -> Void)?

    init(draft: RecordDraft, explicitReminder: Bool = false, onSaved: (() -> Void)? = nil) {
        _draft = State(initialValue: draft)
        _original = State(initialValue: draft)
        _reminderIntent = State(initialValue: explicitReminder)
        self.onSaved = onSaved
    }

    var body: some View {
        NavigationStack {
            Form {
                details
                progress
                associations
                if draft.owner == .plan { milestones }
                reminders
                if draft.owner == .task {
                    Section("跟进") { TextField("新增跟进", text: $draft.followup, axis: .vertical).lineLimit(2...5) }
                }
            }
            .navigationTitle(title)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { if modified { discard = true } else { dismiss() } } }
                ToolbarItem(placement: .confirmationAction) { Button("保存") { save() }.disabled(draft.record[draft.owner.titleKey].trimmingCharacters(in: .whitespacesAndNewlines).isEmpty) }
            }
            .confirmationDialog("放弃未保存的更改？", isPresented: $discard, titleVisibility: .visible) {
                Button("放弃", role: .destructive) { dismiss() }
            }
            .alert("保存失败", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
                Button("好", role: .cancel) { error = nil }
            } message: { Text(error ?? "") }
            .interactiveDismissDisabled(modified)
        }
    }

    private var title: LocalizedStringKey {
        if draft.owner == .plan { return draft.original == nil ? "新建计划" : "编辑计划" }
        return draft.original == nil ? "新建任务" : "编辑任务"
    }

    private var modified: Bool {
        original.record != draft.record || original.tags != draft.tags || original.contacts != draft.contacts ||
        original.reminders != draft.reminders || original.milestones != draft.milestones ||
        original.template != draft.template || original.progressNode != draft.progressNode || !draft.followup.isEmpty
    }

    private var details: some View {
        Section {
            TextField("名称", text: field(draft.owner.titleKey))
            TextField("内容", text: field("description"), axis: .vertical).lineLimit(3...8)
            if draft.owner == .plan {
                DateField("开始日期", value: field("start_date"))
                DateField("目标日期", value: field("target_date"))
                Picker("日历显示", selection: Binding(get: { draft.record["calendar_display_mode"].isEmpty ? "whole_period" : draft.record["calendar_display_mode"] }, set: { draft.record["calendar_display_mode"] = $0 })) {
                    Text("整个期间").tag("whole_period")
                    Text("仅起止日").tag("endpoints")
                    Text("仅开始日").tag("start_only")
                    Text("仅目标日").tag("target_only")
                }
            } else {
                Picker("所属计划", selection: Binding(get: { draft.record["plan_id"] }, set: {
                    draft.record.set("plan_id", $0.isEmpty ? nil : $0)
                    draft.record.set("parent_task_id", nil)
                })) {
                    Text("选择计划").tag("")
                    ForEach(store.data[.plans].filter {
                        (store.data.workspace.plans[$0.id]?.archived != true && !store.data.done(.plan, $0)) || $0.id == draft.record["plan_id"]
                    }) { Text($0["name"]).tag($0.id) }
                }
                Picker("主任务", selection: Binding(get: { draft.record["parent_task_id"] }, set: { draft.record.set("parent_task_id", $0.isEmpty ? nil : $0) })) {
                    Text("无").tag("")
                    ForEach(store.data.children(.tasks, draft.record["plan_id"]).filter { $0.id != draft.record.id && $0["parent_task_id"].isEmpty }) { Text($0["title"]).tag($0.id) }
                }
                Toggle("指定日期", isOn: Binding(get: { !draft.record["start_date"].isEmpty }, set: { draft.record["start_date"] = $0 ? store.day : ""; if !$0 { draft.record["start_time"] = "" } }))
                if !draft.record["start_date"].isEmpty {
                    DateField("开始日期", value: field("start_date"))
                    TimeField(value: field("start_time"))
                }
                TextField("原因", text: field("reason"))
            }
            Picker("分类", selection: Binding(get: { draft.record["source_category_id"] }, set: setCategory)) {
                Text("无").tag("")
                if !draft.record["source_category_id"].isEmpty, store.data.entry(.categories, draft.record["source_category_id"]) == nil {
                    Text(draft.record[draft.owner == .plan ? "category_name" : "type"]).tag(draft.record["source_category_id"])
                }
                ForEach(store.data[.categories]) { Text(store.named($0)).tag($0.id) }
            }
        }
    }

    private var progress: some View {
        let templateIsOriginal = draft.template == original.template && draft.original != nil
        let current = templateIsOriginal ? store.data.nodes(draft.owner, draft.record.id) : store.data.children(.templateNodes, draft.template)
        return Section("进度") {
            Picker("进度方案", selection: $draft.template) {
                if !store.data[.templates].contains(where: { $0.id == draft.template }) {
                    Text(store.data.progress(draft.owner, draft.record.id)?["template_name"] ?? "").tag(draft.template)
                }
                ForEach(store.data[.templates]) { Text(store.named($0)).tag($0.id) }
            }
            .onChange(of: draft.template) { _, _ in draft.progressNode = "" }
            Picker("进度节点", selection: $draft.progressNode) {
                Text("默认节点").tag("")
                ForEach(current) { Text(store.named($0)).tag($0.id) }
            }
        }
    }

    private var associations: some View {
        Section {
            NavigationLink("标签") {
                List {
                    ForEach(store.data[.tags]) { definition in
                        let name = definition["name"]
                        let key = draft.owner == .plan ? "name" : "tag"
                        Toggle(store.named(definition), isOn: Binding(get: {
                            draft.tags.contains { $0["source_tag_id"] == definition.id || $0[key] == name }
                        }, set: { selected in
                            draft.tags.removeAll { $0["source_tag_id"] == definition.id || $0[key] == name }
                            if selected {
                                if TagLabels.quadrant(definition, owner: draft.owner) { draft.tags.removeAll { TagLabels.quadrant($0, owner: draft.owner) } }
                                draft.tags.append(Entry([key: name, "source_tag_id": definition.id, "color_value": definition.number("color_value"), "icon_name": definition["icon_name"]]))
                            }
                        }))
                    }
                    ForEach(Array(draft.tags.filter { store.data.entry(.tags, $0["source_tag_id"]) == nil }.enumerated()), id: \.offset) { _, snapshot in
                        Button(role: .destructive) { draft.tags.removeAll { $0 == snapshot } } label: {
                            Label(TagLabels.name(snapshot, owner: draft.owner, store: store), systemImage: "minus.circle")
                        }
                    }
                }.navigationTitle("标签")
            }
            NavigationLink("联系人") {
                List {
                    ForEach(store.data[.contacts]) { contact in
                        Toggle(contact["name"], isOn: Binding(get: { draft.contacts.contains { $0["contact_id"] == contact.id } }, set: { selected in
                            draft.contacts.removeAll { $0["contact_id"] == contact.id }
                            if selected {
                                draft.contacts.append(Entry(["contact_id": contact.id, "name": contact["name"], "phone": contact["phone"], "remark": contact["remark"]]))
                            }
                        }))
                    }
                    ForEach(Array(draft.contacts.filter { store.data.entry(.contacts, $0["contact_id"]) == nil }.enumerated()), id: \.offset) { _, contact in
                        Button(role: .destructive) { draft.contacts.removeAll { $0 == contact } } label: { Label(contact["name"], systemImage: "minus.circle") }
                    }
                }.navigationTitle("联系人")
            }
        }
    }

    private var milestones: some View {
        Section("里程碑") {
            ForEach($draft.milestones) { $entry in
                NavigationLink(entry["name"].isEmpty ? store.text("里程碑") : entry["name"]) {
                    Form {
                        TextField("名称", text: $entry["name"])
                        DateField("日期", value: $entry["milestone_date"])
                        TextField("内容", text: $entry["description"], axis: .vertical)
                        Toggle("已完成", isOn: Binding(get: { entry.flag("completed") }, set: { entry.set("completed", $0 ? 1 : 0) }))
                    }.navigationTitle("里程碑")
                }
            }.onDelete { draft.milestones.remove(atOffsets: $0) }
            Button("新增里程碑") {
                draft.milestones.append(Entry(["id": UUID().uuidString.lowercased(), "name": "", "milestone_date": draft.record["start_date"], "description": "", "completed": 0]))
            }
        }
    }

    private var reminders: some View {
        Section("提醒") {
            Toggle("启用提醒", isOn: Binding(get: { draft.record.flag("reminder_enabled") }, set: {
                reminderIntent = true
                draft.record.set("reminder_enabled", $0 ? 1 : 0)
            }))
            ForEach($draft.reminders) { $item in
                NavigationLink(ReminderRuleForm.summary(item)) { ReminderRuleForm(item: $item, owner: draft.owner) }
            }.onDelete { reminderIntent = true; draft.reminders.remove(atOffsets: $0) }
            Button("新增提醒") {
                reminderIntent = true
                draft.record.set("reminder_enabled", 1)
                draft.reminders.append(ReminderRuleForm.new(for: draft.owner))
            }
        }
    }

    private func field(_ key: String) -> Binding<String> {
        Binding(get: { draft.record[key] }, set: { draft.record[key] = $0 })
    }

    private func setCategory(_ id: String) {
        let category = store.data.entry(.categories, id)
        draft.record.set("source_category_id", category?.id)
        draft.record[draft.owner == .plan ? "category_name" : "type"] = category?["name"] ?? ""
        draft.record.set("category_color_value", category?.number("color_value") ?? 4287532691)
        draft.record["category_icon_name"] = category?["icon_name"] ?? "project"
    }

    private func save() {
        if draft.milestones.contains(where: { $0["name"].trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || LocalDay.date($0["milestone_date"]) == nil }) {
            error = store.text("请填写里程碑名称并核对日期。")
            return
        }
        if draft.owner == .task, draft.original == nil, !reminderIntent, draft.reminders.isEmpty,
           !draft.record["start_time"].isEmpty, let offset = Int(store.preferences["default_reminder_minutes"] ?? ""), offset >= 0 {
            var rule = ReminderRuleForm.new(for: .task)
            rule["rule_type"] = "relative_duration"
            rule.set("offset_minutes", offset)
            draft.record.set("reminder_enabled", 1)
            draft.reminders.append(rule)
        }
        if draft.record.flag("reminder_enabled"),
           draft.reminders.contains(where: { $0.flag("enabled") && ReminderScheduler.fireDate($0, draft.record) == nil }) {
            error = store.text("请核对提醒时间。相对提醒需要任务的开始日期和时间。")
            return
        }
        if store.perform({ try WorkspaceRepository.save($0, draft) }) {
            dismiss()
            onSaved?()
        } else {
            error = store.operationError
            store.operationError = nil
        }
    }
}

private struct ReminderRuleForm: View {
    @Binding var item: Entry
    let owner: Owner

    static func new(for owner: Owner) -> Entry {
        Entry(["id": UUID().uuidString.lowercased(), "rule_type": owner == .plan ? "absolute" : "relative_duration",
               "offset_minutes": 10, "day_offset": 0, "time_of_day": "09:00", "absolute_at": LocalDay.timestamp(.now.addingTimeInterval(3600)), "enabled": 1, "delivery_type": "notification"])
    }

    static func summary(_ rule: Entry) -> String {
        switch rule["rule_type"] {
        case "absolute": String(rule["absolute_at"].prefix(16)).replacingOccurrences(of: "T", with: " ")
        case "relative_day_time": "−\(rule.number("day_offset"))d · \(rule["time_of_day"])"
        default: "−\(rule.number("offset_minutes")) min"
        }
    }

    var body: some View {
        Form {
            Toggle("启用提醒", isOn: Binding(get: { item.flag("enabled") }, set: { item.set("enabled", $0 ? 1 : 0) }))
            Picker("送达方式", selection: $item["delivery_type"]) { Text("通知").tag("notification"); Text("闹铃").tag("alarm") }
            if owner == .task {
                Picker("提醒时间", selection: $item["rule_type"]) {
                    Text("提前时长").tag("relative_duration")
                    Text("提前天数").tag("relative_day_time")
                    Text("指定时间").tag("absolute")
                }
            }
            switch item["rule_type"] {
            case "relative_duration":
                Stepper("提前 \(item.number("offset_minutes")) 分钟", value: Binding(get: { item.number("offset_minutes") }, set: { item.set("offset_minutes", $0) }), in: 0...10080)
            case "relative_day_time":
                Stepper("提前 \(item.number("day_offset")) 天", value: Binding(get: { item.number("day_offset") }, set: { item.set("day_offset", $0) }), in: 0...365)
                DatePicker("时间", selection: Binding(get: { LocalDay.time(item["time_of_day"], on: .now) ?? .now }, set: { item["time_of_day"] = LocalDay.timeKey($0) }), displayedComponents: .hourAndMinute)
            default:
                DatePicker("提醒时间", selection: Binding(get: { LocalDay.moment(item["absolute_at"]) ?? .now }, set: { item["absolute_at"] = LocalDay.timestamp($0) }))
            }
        }.navigationTitle("提醒")
    }
}
