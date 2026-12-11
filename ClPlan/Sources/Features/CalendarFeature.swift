import SwiftUI

struct CalendarFeature: View {
    @Environment(ClPlanStore.self) private var store
    @State private var selection = Date.now
    @State private var scale: Scale = .month
    @State private var jump = false
    @State private var editor = false

    private enum Scale: Int, CaseIterable {
        case year, month, week
        var title: LocalizedStringKey {
            switch self {
            case .year: "年"
            case .month: "月"
            case .week: "周"
            }
        }
        var component: Calendar.Component {
            switch self {
            case .year: .year
            case .month: .month
            case .week: .weekOfYear
            }
        }
    }

    var body: some View {
        let selected = LocalDay.key(selection)
        ScrollView {
            VStack(spacing: 16) {
                Picker("日历视图", selection: $scale) {
                    ForEach(Scale.allCases, id: \.self) { value in Text(value.title).tag(value) }
                }
                .pickerStyle(.segmented)
                HStack {
                    StepButton(back: true) { move(-1) }
                    Spacer()
                    Button { jump = true } label: { Text(period.formatted(periodFormat)).font(.headline) }
                    Spacer()
                    StepButton(back: false) { move(1) }
                }
                if scale == .year {
                    yearGrid
                } else {
                    dayGrid
                }
                NavigationLink(value: CalendarDay(date: selected)) {
                    HStack {
                        Label(selection.formatted(.dateTime.month().day().weekday(.wide).locale(store.locale)), systemImage: "list.bullet")
                        Spacer()
                        Image(systemName: "chevron.right").font(.caption.weight(.semibold))
                    }
                    .padding(14)
                    .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 12))
                }
            }
            .padding()
            .simultaneousGesture(MagnifyGesture().onEnded { gesture in
                let direction = gesture.magnification > 1.15 ? 1 : gesture.magnification < 0.87 ? -1 : 0
                if let next = Scale(rawValue: scale.rawValue + direction) { scale = next }
            })
        }
        .navigationTitle("日历")
        .navigationDestination(for: CalendarDay.self) { DayDetail(day: $0.date) }
        .recordNavigation()
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                Button("今天") { selection = .now }
                Button { editor = true } label: { Label("新建计划", systemImage: "plus") }
            }
        }
        .sheet(isPresented: $jump) {
            NavigationStack {
                DatePicker("选择日期", selection: $selection, displayedComponents: .date)
                    .datePickerStyle(.graphical).padding()
                    .navigationTitle("选择日期")
                    .toolbar { ToolbarItem(placement: .confirmationAction) { Button("完成") { jump = false } } }
            }.presentationDetents([.medium, .large])
        }
        .sheet(isPresented: $editor) { RecordEditor(draft: RecordDraft(owner: .plan, original: nil, data: store.data, day: selected)) }
    }

    private var period: Date { LocalDay.calendar.dateInterval(of: scale.component, for: selection)?.start ?? selection }
    private var periodFormat: Date.FormatStyle {
        switch scale {
        case .year: .dateTime.year().locale(store.locale)
        case .month: .dateTime.year().month(.wide).locale(store.locale)
        case .week: .dateTime.month(.wide).day().locale(store.locale)
        }
    }

    private func move(_ value: Int) {
        if let date = LocalDay.calendar.date(byAdding: scale.component, value: value, to: selection) { selection = date }
    }

    private var yearGrid: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 3), spacing: 12) {
            ForEach(0..<12, id: \.self) { index in
                let date = LocalDay.calendar.date(byAdding: .month, value: index, to: period) ?? period
                let month = String(LocalDay.key(date).prefix(7))
                let plans = store.data[.plans].filter { PlanQueries.overlaps($0, from: month + "-01", through: month + "-31") && store.data.workspace.plans[$0.id]?.archived != true }
                Button {
                    selection = date
                    scale = .month
                } label: {
                    VStack(spacing: 6) {
                        Text(date.formatted(.dateTime.month(.abbreviated).locale(store.locale))).font(.headline)
                        Text(plans.count.formatted()).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, minHeight: 60)
                    .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 10))
                }.buttonStyle(.plain)
            }
        }
    }

    private var dayGrid: some View {
        let calendar = LocalDay.calendar
        let padding = (calendar.component(.weekday, from: period) - calendar.firstWeekday + 7) % 7
        let count = scale == .week ? 7 : (calendar.range(of: .day, in: .month, for: period)?.count ?? 0) + padding
        let start = LocalDay.add(-padding, to: period)
        let dayKeys = (0..<count).map { LocalDay.key(LocalDay.add($0, to: start)) }
        let workspace = store.data.workspace
        let activePlans = store.data[.plans].filter { workspace.plans[$0.id]?.archived != true }
        let tasks = Dictionary(grouping: store.data[.tasks]) { $0["start_date"] }
        let milestones = Dictionary(grouping: store.data[.milestones]) { $0["milestone_date"] }
        let size = store.preferences["calendar_density"] ?? "medium"
        let fallback = size == "small" ? 62.0 : size == "large" ? 102.0 : 82.0
        let height = Double(store.preferences["calendar_\(size)_height"] ?? "") ?? fallback
        return LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 3), count: 7), spacing: 3) {
            ForEach(0..<7, id: \.self) { index in
                let weekday = LocalDay.add(index, to: start)
                Text(weekday.formatted(.dateTime.weekday(.short).locale(store.locale))).font(.caption).foregroundStyle(.secondary)
            }
            ForEach(dayKeys, id: \.self) { day in
                let date = LocalDay.date(day) ?? .now
                let planRows = activePlans.filter { PlanQueries.visibleOnDay($0, day) }
                let taskRows = (tasks[day] ?? []).filter { workspace.plans[$0["plan_id"]]?.archived != true }
                let milestoneRows = (milestones[day] ?? []).filter { workspace.plans[$0["plan_id"]]?.archived != true }
                let selected = day == LocalDay.key(selection)
                NavigationLink(value: CalendarDay(date: day)) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(calendar.component(.day, from: date).formatted())
                            .font(.subheadline.monospacedDigit().weight(day == store.day ? .bold : .regular))
                            .foregroundStyle(day == store.day ? ClPlanColor.accent : Color.primary)
                        ForEach(Array(planRows.prefix(scale == .week ? 3 : 1))) { plan in
                            calendarTitle(plan, title: plan["name"], weekly: scale == .week)
                        }
                        if !taskRows.isEmpty || !milestoneRows.isEmpty {
                            Text("+\((taskRows.count + milestoneRows.count).formatted())").font(.caption2).foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(4)
                    .frame(maxWidth: .infinity, minHeight: scale == .week ? max(82, Double(store.preferences["calendar_weekly_card_height"] ?? "") ?? 96) : min(max(height, 42), 150), alignment: .topLeading)
                    .background(selected ? ClPlanColor.accent.opacity(0.12) : Color(uiColor: .secondarySystemBackground), in: RoundedRectangle(cornerRadius: 7))
                }
                .buttonStyle(.plain)
                .accessibilityLabel(date.formatted(.dateTime.month().day().weekday(.wide)))
                .simultaneousGesture(TapGesture().onEnded { selection = date })
            }
        }
    }

    private func calendarTitle(_ plan: Entry, title: String, weekly: Bool) -> some View {
        let key = weekly ? "calendar_week_completion_styles" : "calendar_month_completion_styles"
        let fallback = weekly ? "dimText,check" : "dimText,strikethrough"
        let styles = Set((store.preferences[key] ?? fallback).split(separator: ",").map(String.init))
        let done = store.data.done(.plan, plan)
        return HStack(spacing: 2) {
            if done, styles.contains("check") { Image(systemName: "checkmark") }
            Text(title).lineLimit(weekly ? 2 : 1).strikethrough(done && styles.contains("strikethrough"))
        }
        .font(.caption2)
        .foregroundStyle(done && styles.contains("dimText") ? Color.secondary : ClPlanColor.argb(plan.number("category_color_value")))
        .padding(.horizontal, 2)
        .overlay {
            if done, styles.contains("border") { RoundedRectangle(cornerRadius: 3).strokeBorder(.secondary, lineWidth: 0.5) }
        }
    }

    private struct CalendarDay: Hashable { let date: String }
}

private struct StepButton: View {
    let back: Bool
    let action: () -> Void
    var body: some View {
        Button(action: action) { Image(systemName: back ? "chevron.left" : "chevron.right").frame(width: 32, height: 32) }
            .accessibilityLabel(back ? "上一页" : "下一页")
    }
}

struct DayDetail: View {
    @Environment(ClPlanStore.self) private var store
    let day: String
    @State private var create = false

    var body: some View {
        let workspace = store.data.workspace
        let plans = PlanQueries.sorted(store.data[.plans].filter { PlanQueries.visibleOnDay($0, day) && workspace.plans[$0.id]?.archived != true }, workspace: workspace)
        let tasks = store.data[.tasks].filter { $0["start_date"] == day && workspace.plans[$0["plan_id"]]?.archived != true }
        let milestones = store.data[.milestones].filter { $0["milestone_date"] == day && workspace.plans[$0["plan_id"]]?.archived != true }
        List {
            if plans.isEmpty, tasks.isEmpty, milestones.isEmpty {
                ContentUnavailableView("当天没有安排", systemImage: "calendar")
            }
            if !plans.isEmpty { Section("计划") { PlanRows(plans: plans) } }
            if !milestones.isEmpty {
                Section("里程碑") {
                    ForEach(milestones) { item in
                        Button { store.toggleMilestone(item) } label: { Label(item["name"], systemImage: item.flag("completed") ? "checkmark.circle.fill" : "circle") }
                    }
                }
            }
            if !tasks.isEmpty { Section("任务") { ForEach(tasks) { TaskRow(task: $0) } } }
        }
        .navigationTitle(LocalDay.date(day)?.formatted(.dateTime.month().day().weekday(.wide).locale(store.locale)) ?? day)
        .toolbar { ToolbarItem(placement: .topBarTrailing) { Button { create = true } label: { Label("新建计划", systemImage: "plus") } } }
        .sheet(isPresented: $create) { RecordEditor(draft: RecordDraft(owner: .plan, original: nil, data: store.data, day: day)) }
    }
}
