import SwiftUI

struct RecordDetail: View {
    @Environment(ClPlanStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    let route: Route
    @State private var editing = false
    @State private var deleting = false
    @State private var creatingTask = false
    @State private var planningTask = false
    @State private var creatingRule = false
    @State private var editRule: Entry?
    @State private var followup: Entry?
    @State private var followupText = ""
    @State private var editFollowup = false

    var body: some View {
        if let item = store.data.entry(route.owner.table, route.id) {
            contents(item)
                .navigationTitle(item[route.owner.titleKey])
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .topBarTrailing) {
                        Menu {
                            Button("编辑", systemImage: "pencil") { editing = true }
                            if route.owner == .plan {
                                Button("新增任务", systemImage: "plus") { creatingTask = true }
                                Button("规划任务", systemImage: "text.badge.plus") { planningTask = true }
                                Button("新增周期任务", systemImage: "repeat") { creatingRule = true }
                            } else if item["parent_task_id"].isEmpty {
                                Button("新增子任务", systemImage: "plus") { creatingTask = true }
                            }
                            Button("删除", systemImage: "trash", role: .destructive) { deleting = true }
                        } label: { Label("更多", systemImage: "ellipsis.circle") }
                    }
                }
                .sheet(isPresented: $editing) { RecordEditor(draft: RecordDraft(owner: route.owner, original: item, data: store.data)) }
                .sheet(isPresented: $creatingTask) {
                    RecordEditor(draft: RecordDraft(owner: .task, original: nil, data: store.data, day: store.day,
                        planID: route.owner == .plan ? item.id : item.string("plan_id"), parentID: route.owner == .task ? item.id : nil))
                }
                .sheet(isPresented: $planningTask) { PlanningFeature(owner: .task, planID: item.id) }
                .sheet(isPresented: $creatingRule) { RecurrenceEditor(plan: item, original: nil, data: store.data) }
                .sheet(item: $editRule) { RecurrenceEditor(plan: item, original: $0, data: store.data) }
                .confirmationDialog(route.owner == .plan ? "删除计划？" : "删除任务？", isPresented: $deleting, titleVisibility: .visible) {
                    Button("删除", role: .destructive) {
                        if store.perform({ try WorkspaceRepository.delete($0, owner: route.owner, id: item.id) }) { dismiss() }
                    }
                }
        } else {
            ContentUnavailableView("记录已不存在", systemImage: "doc.badge.ellipsis")
        }
    }

    private func contents(_ item: Entry) -> some View {
        List {
            Section {
                if !item["description"].isEmpty { Text(item["description"]).textSelection(.enabled) }
                if !item["start_date"].isEmpty { LabeledContent("开始日期", value: [item["start_date"], item["start_time"]].filter { !$0.isEmpty }.joined(separator: " ")) }
                if route.owner == .plan {
                    LabeledContent("目标日期", value: item["target_date"])
                } else if let plan = store.data.entry(.plans, item["plan_id"]) {
                    NavigationLink(value: Route(owner: .plan, id: plan.id)) { LabeledContent("所属计划", value: plan["name"]) }
                }
                if !item["reason"].isEmpty { LabeledContent("原因", value: item["reason"]) }
                if let progress = store.data.progress(route.owner, item.id) {
                    let title = progress["template_name_source"] == "system" ? store.text(progress["template_name"]) : progress["template_name"]
                    LabeledContent("进度方案", value: title)
                    Menu {
                        ForEach(store.data.nodes(route.owner, item.id)) { node in
                            Button(store.named(node)) { store.setProgress(route.owner, item.id, node.id) }
                        }
                    } label: {
                        LabeledContent("进度", value: store.data.currentNode(route.owner, item.id).map { store.named($0) } ?? "")
                    }
                }
                let done = store.data.done(route.owner, item)
                Button { store.complete(route.owner, item, done: !done) } label: { Label(done ? "重新打开" : "完成", systemImage: "checkmark.circle") }
            }
            let tags = store.data.children(route.owner.tagTable, item.id)
            let contacts = store.data.children(route.owner.contactTable, item.id)
            if !tags.isEmpty {
                Section("标签") {
                    Text(tags.map { TagLabels.name($0, owner: route.owner, store: store) }.joined(separator: " · "))
                }
            }
            if !contacts.isEmpty {
                Section("联系人") {
                    ForEach(contacts, id: \.contactID) { contact in
                        VStack(alignment: .leading) {
                            Text(contact["name"])
                            if !contact["phone"].isEmpty { Text(contact["phone"]).foregroundStyle(.secondary).textSelection(.enabled) }
                            if !contact["remark"].isEmpty { Text(contact["remark"]).foregroundStyle(.secondary) }
                        }
                    }
                }
            }
            let reminders = store.data.children(route.owner.reminderTable, item.id)
            if !reminders.isEmpty {
                Section("提醒") {
                    ForEach(reminders) { reminder in
                        let date = ReminderScheduler.fireDate(reminder, item)
                        Label(date?.formatted(date: .abbreviated, time: .shortened) ?? store.text("未设置"),
                              systemImage: reminder["delivery_type"] == "alarm" ? "alarm" : "bell")
                            .foregroundStyle(item.flag("reminder_enabled") && reminder.flag("enabled") ? Color.primary : Color.secondary)
                    }
                }
            }
            if route.owner == .plan { planContents(item) } else { taskContents(item) }
        }
    }

    @ViewBuilder private func planContents(_ item: Entry) -> some View {
        let milestones = store.data.children(.milestones, item.id)
        if !milestones.isEmpty {
            Section("里程碑") {
                ForEach(milestones) { entry in
                    Button { store.toggleMilestone(entry) } label: {
                        Label {
                            VStack(alignment: .leading) {
                                Text(entry["name"])
                                Text(entry["milestone_date"]).font(.caption).foregroundStyle(.secondary)
                                if !entry["description"].isEmpty { Text(entry["description"]).font(.caption).foregroundStyle(.secondary) }
                            }
                        } icon: { Image(systemName: entry.flag("completed") ? "checkmark.circle.fill" : "circle") }
                    }
                }
            }
        }
        Section("任务") {
            ForEach(store.data.children(.tasks, item.id).filter { $0["parent_task_id"].isEmpty }) { task in TaskRow(task: task) }
            Button("新增任务", systemImage: "plus") { creatingTask = true }
        }
        Section("周期任务") {
            ForEach(store.data.children(.recurrences, item.id)) { rule in
                Button { editRule = rule } label: {
                    LabeledContent(rule["title"], value: "\(rule["start_date"]) – \(rule["end_date"])")
                }
            }
            Button("新增周期任务", systemImage: "plus") { creatingRule = true }
        }
    }

    @ViewBuilder private func taskContents(_ item: Entry) -> some View {
        if item["parent_task_id"].isEmpty {
            Section("子任务") {
                ForEach(store.data.children(.tasks, item["plan_id"]).filter { $0["parent_task_id"] == item.id }) { TaskRow(task: $0) }
                if !item["plan_id"].isEmpty { Button("新增子任务", systemImage: "plus") { creatingTask = true } }
            }
        } else if let parent = store.data.entry(.tasks, item["parent_task_id"]) {
            Section("主任务") { TaskRow(task: parent) }
        }
        Section("跟进") {
            ForEach(store.data.children(.followups, item.id)) { entry in
                VStack(alignment: .leading) {
                    Text(entry["content"])
                    Text(String(entry["created_at"].prefix(16)).replacingOccurrences(of: "T", with: " ")).font(.caption).foregroundStyle(.secondary)
                }
                .swipeActions {
                    Button("删除", role: .destructive) {
                        store.perform(reminders: false) { db in
                            try ClPlanDatabase.remove(db, .followups, where: "id = ?", [entry.id])
                            try WorkspaceRepository.touch(db, owner: .task, id: item.id)
                        }
                    }
                    Button("编辑") { openFollowup(entry) }.tint(.blue)
                }
            }
            Button("新增跟进", systemImage: "plus") { openFollowup(nil) }
        }
        .alert("跟进", isPresented: $editFollowup) {
            TextField("内容", text: $followupText)
            Button("保存") { saveFollowup(item) }
            Button("取消", role: .cancel) {}
        }
        let history = store.data.children(.history, item.id)
        if !history.isEmpty {
            Section("历史") {
                ForEach(history) { entry in
                    VStack(alignment: .leading) {
                        Text(entry["content"])
                        Text(String(entry["created_at"].prefix(16)).replacingOccurrences(of: "T", with: " ")).font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
        }
    }

    private func openFollowup(_ previous: Entry?) {
        followup = previous
        followupText = previous?["content"] ?? ""
        editFollowup = true
    }

    private func saveFollowup(_ task: Entry) {
        let content = followupText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !content.isEmpty else { return }
        store.perform(reminders: false) { db in
            if var existing = followup {
                guard try ClPlanDatabase.entry(db, .followups, existing.id) == existing else { throw ClPlanError("跟进已更新，请重新打开。") }
                existing["content"] = content
                try ClPlanDatabase.save(db, .followups, existing)
            } else {
                try WorkspaceRepository.append(db, .followups, taskID: task.id, content: content)
            }
            try WorkspaceRepository.touch(db, owner: .task, id: task.id)
        }
    }
}

private extension Entry { var contactID: String { self["contact_id"] } }

struct PlanCopyFeature: View {
    @Environment(ClPlanStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    let source: Entry
    @State private var name = ""
    @State private var start = Date.now
    @State private var milestones = true
    @State private var rules = true
    @State private var tags = true
    @State private var contacts = true

    var body: some View {
        NavigationStack {
            Form {
                TextField("名称", text: $name)
                DatePicker("开始日期", selection: $start, displayedComponents: .date)
                Toggle("里程碑", isOn: $milestones)
                Toggle("周期任务", isOn: $rules)
                Toggle("标签", isOn: $tags)
                Toggle("联系人", isOn: $contacts)
            }
            .navigationTitle("复用计划结构")
            .task { if name.isEmpty { name = source["name"] } }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") {
                        if store.perform({ try WorkspaceRepository.copyStructure($0, source: source, title: name, start: start,
                                    milestone: milestones, rule: rules, tag: tags, contact: contacts) }) { dismiss() }
                    }
                }
            }
        }
    }
}

private struct RecurrenceEditor: View {
    @Environment(ClPlanStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    let original: Entry?
    @State private var record: Entry
    @State private var template: String
    @State private var deleting = false

    init(plan: Entry, original: Entry?, data: WorkspaceSnapshot) {
        self.original = original
        _record = State(initialValue: original ?? Entry(["id": UUID().uuidString.lowercased(), "plan_id": plan.id, "title": "",
            "start_date": plan["start_date"], "end_date": plan["target_date"], "start_time": "", "enabled": 1, "weekdays": ""]))
        _template = State(initialValue: original?["progress_template_id"] ?? data[.templates].first?.id ?? "default-progress")
    }

    var body: some View {
        NavigationStack {
            Form {
                TextField("名称", text: $record["title"])
                TextField("内容", text: $record["description"], axis: .vertical)
                DateField("开始日期", value: $record["start_date"])
                DateField("结束日期", value: $record["end_date"])
                TimeField(value: $record["start_time"])
                Toggle("启用", isOn: Binding(get: { record.flag("enabled") }, set: { record.set("enabled", $0 ? 1 : 0) }))
                Picker("进度方案", selection: $template) {
                    if store.data.entry(.templates, template) == nil { Text(template).tag(template) }
                    ForEach(store.data[.templates]) { Text(store.named($0)).tag($0.id) }
                }
                Section("重复日期") {
                    let monday = LocalDay.calendar.dateInterval(of: .weekOfYear, for: Date.now)?.start ?? .now
                    ForEach(1...7, id: \.self) { day in
                        Toggle(LocalDay.add(day - 1, to: monday).formatted(.dateTime.weekday(.wide).locale(store.locale)), isOn: Binding(get: {
                            days.contains(day)
                        }, set: { selected in
                            var next = days
                            if selected { next.insert(day) } else { next.remove(day) }
                            record["weekdays"] = next.sorted().map(String.init).joined(separator: ",")
                        }))
                    }
                }
                if original != nil { Button("删除", role: .destructive) { deleting = true } }
            }
            .navigationTitle("周期任务")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") {
                        if store.perform({ try WorkspaceRepository.saveRecurrence($0, rule: record, old: original, template: template) }) { dismiss() }
                    }
                }
            }
            .confirmationDialog("删除周期任务？", isPresented: $deleting, titleVisibility: .visible) {
                Button("删除", role: .destructive) {
                    if let original, store.perform({ try WorkspaceRepository.deleteRecurrence($0, rule: original) }) { dismiss() }
                }
            }
        }
    }

    private var days: Set<Int> { Set(record["weekdays"].split(separator: ",").compactMap { Int($0) }) }
}
