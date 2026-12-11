import SwiftUI

struct PlanRows: View {
    let plans: [Entry]

    var body: some View {
        ForEach(plans) { plan in
            NavigationLink(value: Route(owner: .plan, id: plan.id)) {
                PlanCard(plan: plan)
            }
            .modifier(PlanActions(plan: plan))
        }
    }
}

struct PlanCard: View {
    @Environment(ClPlanStore.self) private var store
    let plan: Entry

    var body: some View {
        let organization = store.data.workspace.plans[plan.id] ?? PlanOrganization()
        let done = store.data.done(.plan, plan)
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: done ? "checkmark.circle.fill" : "circle.inset.filled")
                .foregroundStyle(ClPlanColor.argb(plan.number("category_color_value")))
                .padding(.top, 2)
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text(plan["name"]).font(.headline)
                    if organization.favorite { Image(systemName: "star.fill").foregroundStyle(.orange).imageScale(.small) }
                    if organization.priority > 0 { Image(systemName: "flag.fill").foregroundStyle(organization.priority == 3 ? Color.red : Color.secondary).imageScale(.small) }
                }
                if !plan["description"].isEmpty {
                    Text(plan["description"]).font(.subheadline).lineLimit(2).foregroundStyle(.secondary)
                }
                Text("\(plan["start_date"]) – \(plan["target_date"])").font(.caption).foregroundStyle(.secondary)
                let node = store.data.currentNode(.plan, plan.id)
                let tags = store.data.children(.planTags, plan.id)
                if node != nil || !tags.isEmpty {
                    let labels = [node.map { store.named($0) }].compactMap { $0 } + tags.map { TagLabels.name($0, owner: .plan, store: store) }
                    Text(labels.joined(separator: " · "))
                        .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
            }
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .combine)
    }
}

private struct PlanActions: ViewModifier {
    @Environment(ClPlanStore.self) private var store
    let plan: Entry
    @State private var deletePrompt = false
    @State private var datePrompt = false
    @State private var editPrompt = false
    @State private var copyPrompt = false
    @State private var date = Date.now

    func body(content: Content) -> some View {
        let state = store.data.workspace.plans[plan.id] ?? PlanOrganization()
        let done = store.data.done(.plan, plan)
        content
            .contextMenu {
                Button { editPrompt = true } label: { Label("编辑", systemImage: "pencil") }
                Button { store.organize(plan.id) { $0.favorite.toggle() } } label: {
                    Label(state.favorite ? "取消收藏" : "收藏", systemImage: state.favorite ? "star.slash" : "star")
                }
                Button { store.organize(plan.id) { $0.focusDate = $0.focusDate == store.day ? "" : store.day } } label: {
                    Label(state.focusDate == store.day ? "取消今日专注" : "设为今日专注", systemImage: "sun.max")
                }
                Menu("优先级") {
                    ForEach(0...3, id: \.self) { value in
                        Button(priorityLabel(value)) { store.organize(plan.id) { $0.priority = value } }
                    }
                }
                Menu("进度") {
                    ForEach(store.data.nodes(.plan, plan.id)) { node in
                        Button(store.named(node)) { store.setProgress(.plan, plan.id, node.id) }
                    }
                }
                Button { store.complete(.plan, plan, done: !done) } label: { Label(done ? "重新打开" : "完成", systemImage: "checkmark.circle") }
                Button { date = LocalDay.date(plan["target_date"]) ?? .now; datePrompt = true } label: { Label("延期", systemImage: "calendar.badge.clock") }
                Button { copyPrompt = true } label: { Label("复用计划结构", systemImage: "plus.square.on.square") }
                Button { store.organize(plan.id) { $0.archived.toggle() } } label: { Label(state.archived ? "取消归档" : "归档", systemImage: "archivebox") }
                Button(role: .destructive) { deletePrompt = true } label: { Label("删除", systemImage: "trash") }
            }
            .swipeActions(edge: .leading) {
                Button { store.organize(plan.id) { $0.favorite.toggle() } } label: { Label("收藏", systemImage: "star") }.tint(.orange)
                Button { store.complete(.plan, plan, done: !done) } label: { Label(done ? "重新打开" : "完成", systemImage: "checkmark") }.tint(.green)
            }
            .confirmationDialog("删除计划？", isPresented: $deletePrompt, titleVisibility: .visible) {
                Button("删除", role: .destructive) { store.perform { try WorkspaceRepository.delete($0, owner: .plan, id: plan.id) } }
            }
            .sheet(isPresented: $editPrompt) { RecordEditor(draft: RecordDraft(owner: .plan, original: plan, data: store.data)) }
            .sheet(isPresented: $copyPrompt) { PlanCopyFeature(source: plan) }
            .sheet(isPresented: $datePrompt) {
                NavigationStack {
                    Form { DatePicker("目标日期", selection: $date, in: (LocalDay.date(plan["target_date"]) ?? .now)..., displayedComponents: .date) }
                        .navigationTitle("延期")
                        .toolbar {
                            ToolbarItem(placement: .cancellationAction) { Button("取消") { datePrompt = false } }
                            ToolbarItem(placement: .confirmationAction) { Button("保存") { store.changeDate(.plan, plan.id, LocalDay.key(date)); datePrompt = false } }
                        }
                }.presentationDetents([.medium])
            }
    }
}

func priorityLabel(_ value: Int) -> LocalizedStringKey {
    switch value {
    case 3: "高优先级"
    case 2: "中优先级"
    case 1: "低优先级"
    default: "无优先级"
    }
}

@MainActor enum TagLabels {
    static func name(_ tag: Entry, owner: Owner, store: ClPlanStore) -> String {
        if let origin = store.data.entry(.tags, tag["source_tag_id"]) { return store.named(origin) }
        return tag[owner == .plan ? "name" : "tag"]
    }

    static func quadrant(_ tag: Entry, owner: Owner) -> Bool {
        let ids = ["quadrant-important-urgent", "quadrant-important-not-urgent", "quadrant-not-important-urgent", "quadrant-not-important-not-urgent"]
        let names = ["重要且紧急", "重要不紧急", "不重要但紧急", "不重要不紧急"]
        return ids.contains(tag.id) || ids.contains(tag["source_tag_id"]) || names.contains(tag["name"].isEmpty ? tag[owner == .plan ? "name" : "tag"] : tag["name"])
    }
}

struct TaskRow: View {
    @Environment(ClPlanStore.self) private var store
    let task: Entry
    @State private var deleting = false
    @State private var rescheduling = false
    @State private var day = Date.now

    var body: some View {
        let done = store.data.done(.task, task)
        NavigationLink(value: Route(owner: .task, id: task.id)) {
            Label {
                VStack(alignment: .leading, spacing: 3) {
                    Text(task["title"]).strikethrough(done)
                    let date = [task["start_date"], task["start_time"]].filter { !$0.isEmpty }.joined(separator: " ")
                    if !date.isEmpty { Text(date).font(.caption).foregroundStyle(.secondary) }
                }
            } icon: {
                Image(systemName: done ? "checkmark.circle.fill" : "circle").foregroundStyle(done ? Color.green : Color.secondary)
            }
        }
        .swipeActions(edge: .leading) {
            Button { store.complete(.task, task, done: !done) } label: { Label(done ? "重新打开" : "完成", systemImage: "checkmark") }.tint(.green)
        }
        .contextMenu {
            Button { store.complete(.task, task, done: !done) } label: { Label(done ? "重新打开" : "完成", systemImage: "checkmark") }
            Button { day = LocalDay.date(task["start_date"]) ?? .now; rescheduling = true } label: { Label("改期", systemImage: "calendar") }
            Button(role: .destructive) { deleting = true } label: { Label("删除", systemImage: "trash") }
        }
        .confirmationDialog("删除任务？", isPresented: $deleting, titleVisibility: .visible) {
            Button("删除", role: .destructive) { store.perform { try WorkspaceRepository.delete($0, owner: .task, id: task.id) } }
        }
        .sheet(isPresented: $rescheduling) {
            NavigationStack {
                Form { DatePicker("开始日期", selection: $day, displayedComponents: .date) }
                    .navigationTitle("改期")
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) { Button("取消") { rescheduling = false } }
                        ToolbarItem(placement: .confirmationAction) { Button("保存") { store.changeDate(.task, task.id, LocalDay.key(day)); rescheduling = false } }
                    }
            }.presentationDetents([.medium])
        }
    }
}

extension View {
    func recordNavigation() -> some View {
        navigationDestination(for: Route.self) { RecordDetail(route: $0) }
    }
}
