import Charts
import SwiftUI

struct StatisticsFeature: View {
    @Environment(ClPlanStore.self) private var store
    @State private var mode: Period = .month
    @State private var view = "plans"
    @State private var scope = "plans"
    @State private var date = Date.now
    @State private var customStart = LocalDay.key(LocalDay.calendar.dateInterval(of: .month, for: .now)?.start ?? .now)
    @State private var customEnd = LocalDay.key()
    @State private var category = ""
    @State private var template = ""
    @State private var node = ""
    @State private var tags: Set<String> = []

    private enum Period: String, CaseIterable {
        case week, month, quarter, half, year, custom
        var label: LocalizedStringKey {
            switch self {
            case .week: "周"
            case .month: "月"
            case .quarter: "季"
            case .half: "半年"
            case .year: "年"
            case .custom: "自定义"
            }
        }
        var months: Int { self == .quarter ? 3 : self == .half ? 6 : self == .year ? 12 : 1 }
    }

    private struct Metric: Identifiable {
        let id: String
        let name: String
        let total: Int
        let done: Int
    }

    var body: some View {
        let range = self.range
        let plans = cohort(.plan, range: range)
        let tasks = cohort(.task, range: range)
        List {
            controls
            if view == "plans" {
                overview(.plan, entries: plans, range: range)
            } else if view == "tasks" {
                overview(.task, entries: tasks, range: range)
            } else {
                tagOverview(plans, tasks: tasks)
            }
        }
        .navigationTitle("统计")
        .recordNavigation()
    }

    private var controls: some View {
        Section {
            Picker("统计类型", selection: $view) {
                Text("计划").tag("plans"); Text("任务").tag("tasks"); Text("四象限").tag("quadrant"); Text("标签").tag("tags")
            }.pickerStyle(.segmented)
            Picker("时间范围", selection: $mode) { ForEach(Period.allCases, id: \.self) { Text($0.label).tag($0) } }
            if mode == .custom {
                DateField("开始日期", value: $customStart)
                DateField("结束日期", value: $customEnd)
            }
            HStack {
                Button { shift(-1) } label: { Image(systemName: "chevron.left") }.buttonStyle(.borderless)
                Spacer()
                Text("\(range.lowerBound) – \(range.upperBound)").font(.subheadline.monospacedDigit())
                Spacer()
                Button { shift(1) } label: { Image(systemName: "chevron.right") }.buttonStyle(.borderless)
            }
            if mode != .custom { Button("当前期间") { date = .now } }
            DisclosureGroup("筛选") {
                if view == "quadrant" || view == "tags" {
                    Picker("统计对象", selection: $scope) { Text("计划").tag("plans"); Text("任务").tag("tasks"); Text("全部").tag("both") }
                }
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
                    List(store.data[.tags]) { item in
                        Toggle(store.named(item), isOn: Binding(get: { tags.contains(item.id) }, set: { value in
                            if value { tags.insert(item.id) } else { tags.remove(item.id) }
                        }))
                    }.navigationTitle("标签")
                }
                Button("清除筛选") { category = ""; template = ""; node = ""; tags = [] }
            }
        }
    }

    private var range: ClosedRange<String> {
        let cal = LocalDay.calendar
        if mode == .custom { return min(customStart, customEnd)...max(customStart, customEnd) }
        if mode == .week {
            let start = cal.dateInterval(of: .weekOfYear, for: date)?.start ?? date
            return LocalDay.key(start)...LocalDay.key(LocalDay.add(6, to: start))
        }
        let parts = cal.dateComponents([.year, .month], from: date)
        let month = parts.month ?? 1
        let offset = (month - 1) / mode.months * mode.months
        let first = cal.date(from: DateComponents(year: parts.year, month: 1 + offset, day: 1)) ?? date
        let following = cal.date(byAdding: .month, value: mode.months, to: first) ?? first
        return LocalDay.key(first)...max(LocalDay.key(first), LocalDay.key(LocalDay.add(-1, to: following)))
    }

    private func shift(_ sign: Int) {
        let cal = LocalDay.calendar
        if mode == .custom, let first = LocalDay.date(range.lowerBound), let last = LocalDay.date(range.upperBound) {
            let days = (cal.dateComponents([.day], from: first, to: last).day ?? 0) + 1
            customStart = LocalDay.key(LocalDay.add(sign * days, to: first))
            customEnd = LocalDay.key(LocalDay.add(sign * days, to: last))
        } else if mode == .week {
            date = LocalDay.add(sign * 7, to: date)
        } else if let result = cal.date(byAdding: .month, value: sign * mode.months, to: date) {
            date = result
        }
    }

    private func cohort(_ owner: Owner, range: ClosedRange<String>) -> [Entry] {
        store.data[owner.table].filter { entry in
            let dateMatch = owner == .plan ? PlanQueries.overlaps(entry, from: range.lowerBound, through: range.upperBound) : range.contains(entry["start_date"])
            let categoryMatch = category.isEmpty || entry[owner == .plan ? "category_name" : "type"] == category
            let progressMatch = template.isEmpty || store.data.progress(owner, entry.id)?["template_name"] == template
            let nodeMatch = node.isEmpty || store.data.currentNode(owner, entry.id)?["name"] == node
            let tagMatch = tags.isEmpty || tags.contains { tag in
                matchesTag(store.data.entry(.tags, tag), owner: owner, entry: entry)
            }
            return dateMatch && categoryMatch && progressMatch && nodeMatch && tagMatch
        }
    }

    private func matchesTag(_ tag: Entry?, owner: Owner, entry: Entry) -> Bool {
        guard let tag else { return false }
        return store.data.children(owner.tagTable, entry.id).contains {
            $0["source_tag_id"] == tag.id || $0[owner == .plan ? "name" : "tag"] == tag["name"]
        }
    }

    @ViewBuilder private func overview(_ owner: Owner, entries: [Entry], range: ClosedRange<String>) -> some View {
        let done = entries.filter { store.data.done(owner, $0) }
        let rate = entries.isEmpty ? 0 : Double(done.count) / Double(entries.count)
        Section("完成情况") {
            LabeledContent("总数", value: entries.count.formatted())
            LabeledContent("已完成", value: done.count.formatted())
            LabeledContent("未完成", value: (entries.count - done.count).formatted())
            LabeledContent("完成率", value: rate.formatted(.percent.precision(.fractionLength(0))))
            ProgressView(value: rate)
        }
        if !entries.isEmpty {
            Section("趋势") { trend(owner, entries: entries, range: range).frame(height: 185) }
            let field = owner == .plan ? "category_name" : "reason"
            let group = owner == .task ? entries.filter { !store.data.done(owner, $0) } : entries
            let metrics = Dictionary(grouping: group) { $0[field].isEmpty ? store.text("未填写") : store.text($0[field]) }
                .map { Metric(id: $0.key, name: $0.key, total: $0.value.count, done: $0.value.filter { store.data.done(owner, $0) }.count) }
                .sorted { $0.total > $1.total }
            if !metrics.isEmpty {
                Section(owner == .plan ? "分类分布" : "未完成原因") {
                    Chart(metrics) { item in
                        BarMark(x: .value("数目", item.total), y: .value("分组", item.name)).foregroundStyle(ClPlanColor.accent.opacity(0.8))
                    }.frame(height: CGFloat(max(100, metrics.count * 29)))
                }
            }
            if owner == .plan {
                Section("期间分布") {
                    LabeledContent("期间内", value: entries.filter { $0["start_date"] >= range.lowerBound && $0["target_date"] <= range.upperBound }.count.formatted())
                    LabeledContent("上期延续", value: entries.filter { $0["start_date"] < range.lowerBound && $0["target_date"] <= range.upperBound }.count.formatted())
                    LabeledContent("延续下期", value: entries.filter { $0["start_date"] >= range.lowerBound && $0["target_date"] > range.upperBound }.count.formatted())
                    LabeledContent("贯穿期间", value: entries.filter { $0["start_date"] < range.lowerBound && $0["target_date"] > range.upperBound }.count.formatted())
                }
            }
            Section(owner == .plan ? "计划" : "任务") {
                if owner == .plan { PlanRows(plans: entries) } else { ForEach(entries) { TaskRow(task: $0) } }
            }
        }
    }

    private func trend(_ owner: Owner, entries: [Entry], range: ClosedRange<String>) -> some View {
        let calendar = LocalDay.calendar
        let first = LocalDay.date(range.lowerBound) ?? .now
        let last = LocalDay.date(range.upperBound) ?? first
        let days = calendar.dateComponents([.day], from: first, to: last).day ?? 0
        let daily = days <= 31
        let unit: Calendar.Component = daily ? .day : .month
        let count = daily ? days : calendar.dateComponents([.month], from: first, to: last).month ?? 0
        let metrics = (0...max(0, min(count, 3600))).map { offset -> Metric in
            let date = calendar.date(byAdding: unit, value: offset, to: first) ?? first
            let bucket = calendar.dateInterval(of: unit, for: date)
            let start = LocalDay.key(date)
            let end = min(range.upperBound, LocalDay.key(LocalDay.add(-1, to: bucket?.end ?? LocalDay.add(1, to: date))))
            let active = entries.filter { owner == .plan ? $0["start_date"] <= end : $0["start_date"] >= start && $0["start_date"] <= end }
            let completed = active.filter { item in
                guard store.data.done(owner, item) else { return false }
                return owner == .task || String((item.string("completed_at") ?? item["updated_at"]).prefix(10)) <= end
            }
            return Metric(id: start, name: daily ? String(start.suffix(2)) : String(start.prefix(7)), total: active.count, done: completed.count)
        }
        return Chart(metrics) { bucket in
            BarMark(x: .value("日期", bucket.name), y: .value("未完成", bucket.total - bucket.done)).foregroundStyle(.gray.opacity(0.3))
            BarMark(x: .value("日期", bucket.name), y: .value("已完成", bucket.done)).foregroundStyle(ClPlanColor.accent)
        }
    }

    private func tagOverview(_ plans: [Entry], tasks: [Entry]) -> some View {
        let definitions = store.data[.tags].filter { TagLabels.quadrant($0, owner: .plan) == (view == "quadrant") }
        let styles = Set((store.preferences["quadrant_completion_styles"] ?? "dimText,check").split(separator: ",").map(String.init))
        return ForEach(definitions) { tag in
            let selectedPlans = scope == "tasks" ? [] : plans.filter { matchesTag(tag, owner: .plan, entry: $0) }
            let selectedTasks = scope == "plans" ? [] : tasks.filter { matchesTag(tag, owner: .task, entry: $0) }
            let done = selectedPlans.filter { store.data.done(.plan, $0) }.count + selectedTasks.filter { store.data.done(.task, $0) }.count
            let total = selectedPlans.count + selectedTasks.count
            Section(store.named(tag)) {
                LabeledContent("已完成", value: "\(done)/\(total)")
                ForEach(selectedPlans) { plan in
                    let finished = store.data.done(.plan, plan)
                    NavigationLink(value: Route(owner: .plan, id: plan.id)) {
                        Label(plan["name"], systemImage: finished && styles.contains("check") ? "checkmark.circle" : "circle")
                            .foregroundStyle(finished && styles.contains("dimText") ? .secondary : .primary)
                            .strikethrough(finished && styles.contains("strikethrough"))
                    }
                }
                ForEach(selectedTasks) { TaskRow(task: $0) }
            }
        }
    }
}
