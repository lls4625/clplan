import SwiftUI

struct PlansFeature: View {
    @Environment(ClPlanStore.self) private var store
    @State private var filter = PlansFeature.initialFilter
    @State private var filterOpen = false
    @State private var add = false
    @State private var parse = false
    @State private var newView = false
    @State private var name = ""
    @State private var manageViews = false

    private let views: [(String, LocalizedStringKey)] = [
        ("all", "全部日期"), ("month", "按月查看"), ("today", "今日专注"), ("scheduledToday", "今日安排"),
        ("overdue", "逾期计划"), ("upcoming", "未来七天"), ("favorites", "收藏计划"), ("archived", "已归档")
    ]
    private static var initialFilter: PlanFilter {
        var filter = PlanFilter()
        filter.completed = "unfinished"
        return filter
    }

    var body: some View {
        List {
            Section {
                ScrollView(.horizontal) {
                    HStack {
                        ForEach(views, id: \.0) { value, title in
                            Button(title) {
                                filter.smartView = value
                                if value == "archived" { filter.completed = "all" }
                            }
                                .buttonStyle(.bordered)
                                .tint(value == filter.smartView ? ClPlanColor.accent : .secondary)
                                .accessibilityAddTraits(value == filter.smartView ? .isSelected : [])
                        }
                    }
                }.scrollIndicators(.hidden)
                if filter.smartView == "month" {
                    DateField("月份", value: Binding(get: { (filter.month.isEmpty ? String(store.day.prefix(7)) : filter.month) + "-01" }, set: { filter.month = String($0.prefix(7)); filter.currentMonth = false }))
                }
            }
            let plans = PlanQueries.list(store.data, filter: filter, today: store.day, localized: store.text)
            Section {
                if plans.isEmpty {
                    ContentUnavailableView {
                        Label("没有匹配的计划", systemImage: "list.bullet.rectangle")
                    } actions: {
                        if filter != PlanFilter() { Button("清除筛选") { filter = PlanFilter() } }
                    }
                } else {
                    PlanRows(plans: plans)
                }
            }
            let legacy = store.data[.tasks].filter { $0["plan_id"].isEmpty && $0["parent_task_id"].isEmpty }
            if !legacy.isEmpty, filter.smartView == "all" {
                Section("未分配计划的任务") { ForEach(legacy) { TaskRow(task: $0) } }
            }
        }
        .navigationTitle("计划")
        .searchable(text: $filter.query, prompt: "搜索计划和任务")
        .recordNavigation()
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                Menu {
                    Button("保存当前视图") { name = ""; newView = true }
                    if !store.data.workspace.views.isEmpty {
                        Button("管理视图") { manageViews = true }
                        ForEach(store.data.workspace.views.keys.sorted(), id: \.self) { key in
                            Button(key) { filter = store.data.workspace.views[key] ?? PlanFilter() }
                        }
                    }
                    Menu("排序") {
                        ForEach([("startDate", "开始日期"), ("targetDate", "目标日期"), ("priority", "优先级"), ("updated", "最近更新"), ("name", "计划名称")], id: \.0) { key, label in
                            Button(store.text(label)) { store.mutateWorkspace { $0["sort"] = key } }
                        }
                        Button("反向排序") { let reversed = store.data.workspace.sortReversed; store.mutateWorkspace { $0["sortReversed"] = !reversed } }
                    }
                } label: { Label("视图", systemImage: "rectangle.on.rectangle") }
            }
            ToolbarItemGroup(placement: .topBarTrailing) {
                Button { filterOpen = true } label: { Label("筛选", systemImage: "line.3.horizontal.decrease.circle") }
                Menu {
                    Button("新建计划") { add = true }
                    Button("规划面板") { parse = true }
                } label: { Label("新增", systemImage: "plus") }
            }
        }
        .sheet(isPresented: $add) { RecordEditor(draft: RecordDraft(owner: .plan, original: nil, data: store.data)) }
        .sheet(isPresented: $parse) { PlanningFeature() }
        .sheet(isPresented: $filterOpen) { PlanFilterFeature(filter: $filter) }
        .sheet(isPresented: $manageViews) { SavedViewsFeature(filter: filter) }
        .alert("保存视图", isPresented: $newView) {
            TextField("名称", text: $name)
            Button("保存") { store.saveView(name, filter) }
            Button("取消", role: .cancel) {}
        }
    }
}

struct PlanFilterFeature: View {
    @Environment(ClPlanStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @Binding var filter: PlanFilter

    var body: some View {
        NavigationStack {
            Form {
                Picker("完成状态", selection: $filter.completed) {
                    Text("全部").tag("all"); Text("未完成").tag("unfinished"); Text("已完成").tag("completed")
                }
                Picker("分类", selection: $filter.category) {
                    Text("全部").tag("")
                    ForEach(store.data[.categories]) { category in Text(store.named(category)).tag(category.id) }
                }
                Picker("进度方案", selection: $filter.progressTemplate) {
                    Text("全部").tag("")
                    ForEach(store.data[.templates]) { item in Text(store.named(item)).tag(item["name"]) }
                }
                let nodes = Set(store.data[.templateNodes].map { $0["name"] }).sorted()
                Picker("进度节点", selection: $filter.progressNode) {
                    Text("全部").tag("")
                    ForEach(nodes, id: \.self) { Text(store.text($0)).tag($0) }
                }
                Picker("搜索范围", selection: $filter.searchScope) {
                    Text("计划和任务").tag("all"); Text("仅计划").tag("plans")
                }
                TextField("任务关键词", text: $filter.taskQuery)
                Toggle("使用当前月份", isOn: $filter.currentMonth)
                Section("优先级") {
                    ForEach(0...3, id: \.self) { priority in
                        Toggle(priorityLabel(priority), isOn: Binding(get: { filter.priorities.contains(priority) }, set: { value in
                            filter.priorities.removeAll { $0 == priority }
                            if value { filter.priorities.append(priority) }
                        }))
                    }
                }
                Section("标签") {
                    Toggle("匹配全部选中标签", isOn: $filter.matchAllTags)
                    ForEach(store.data[.tags]) { tag in
                        Toggle(store.named(tag), isOn: Binding(get: { filter.tagIds.contains(tag.id) || filter.tagIds.contains(tag["name"]) }, set: { value in
                            filter.tagIds.removeAll { $0 == tag.id || $0 == tag["name"] }
                            if value { filter.tagIds.append(tag.id) }
                        }))
                    }
                }
            }
            .onChange(of: filter.category) { _, _ in filter.categoryName = "" }
            .navigationTitle("筛选")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("清除筛选") { filter = PlanFilter() } }
                ToolbarItem(placement: .confirmationAction) { Button("完成") { dismiss() } }
            }
        }
    }
}

private struct SavedViewsFeature: View {
    @Environment(ClPlanStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    let filter: PlanFilter
    @State private var oldName = ""
    @State private var newName = ""
    @State private var renaming = false

    var body: some View {
        NavigationStack {
            List {
                ForEach(store.data.workspace.views.keys.sorted(), id: \.self) { key in
                    Text(key).swipeActions(edge: .trailing) {
                        Button("删除", role: .destructive) { store.removeView(key) }
                        Button("重命名") { oldName = key; newName = key; renaming = true }.tint(.blue)
                    }.contextMenu {
                        Button("更新为当前筛选") { store.saveView(key, filter) }
                    }
                }
            }
            .navigationTitle("管理视图")
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("完成") { dismiss() } } }
            .alert("重命名", isPresented: $renaming) {
                TextField("名称", text: $newName)
                Button("保存") { if newName != oldName { store.removeView(oldName, rename: newName) } }
                Button("取消", role: .cancel) {}
            }
        }
    }
}
