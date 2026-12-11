import SwiftUI
import UIKit
import UIKit.UIGestureRecognizerSubclass
import QuartzCore

struct CalendarHeightPreference {
    let key: String
    let range: ClosedRange<Double>
    let defaultValue: Double

    static let week = Self(key: "calendar_weekly_card_height", range: 100...620, defaultValue: 120)

    static func density(in preferences: [String: String]) -> String {
        switch preferences["calendar_density"] {
        case "small": "small"
        case "medium": "medium"
        case "large": "large"
        default: preferences["compact"] == "true" ? "small" : "medium"
        }
    }

    static func month(_ density: String) -> Self {
        let defaultValue: Double
        switch density {
        case "small": defaultValue = 64
        case "large": defaultValue = 102
        default: defaultValue = 98
        }
        return Self(key: "calendar_\(density)_height", range: 64...360, defaultValue: defaultValue)
    }

    func value(in preferences: [String: String]) -> Double {
        guard let raw = preferences[key], let value = Double(raw), value.isFinite, value > 0 else {
            return defaultValue
        }
        return min(range.upperBound, max(range.lowerBound, value))
    }
}

private enum CalendarMode: Equatable {
    case month, week

    var switchTitle: LocalizedStringKey {
        self == .month ? "切换到周视图" : "切换到月视图"
    }

    var completionKey: String {
        self == .week ? "calendar_week_completion_styles" : "calendar_month_completion_styles"
    }

    var defaultCompletionStyles: String {
        self == .week ? "dimText,check" : "dimText,strikethrough"
    }
}

private struct CalendarRow: Identifiable, Equatable {
    enum Kind: Hashable { case monthHeading, weekHeading, dates }

    struct ID: Hashable {
        let kind: Kind
        let day: Date
    }

    let id: ID
    var days: [Date?] = []

    static func timeline(yearStart: Date, mode: CalendarMode, calendar: Calendar) -> [Self] {
        func day(_ offset: Int, from date: Date) -> Date {
            calendar.startOfDay(for: LocalDay.add(offset, to: date))
        }

        if mode == .month {
            return (0..<12).flatMap { offset -> [Self] in
                guard let month = calendar.date(byAdding: .month, value: offset, to: yearStart),
                      let interval = calendar.dateInterval(of: .month, for: month),
                      let firstWeek = calendar.dateInterval(of: .weekOfYear, for: month)?.start else { return [] }
                var rows = [Self(id: ID(kind: .monthHeading, day: month))]
                var first = firstWeek
                while first < interval.end {
                    let dates = (0..<7).map { column -> Date? in
                        let date = day(column, from: first)
                        return date >= interval.start && date < interval.end ? date : nil
                    }
                    rows.append(Self(id: ID(kind: .dates, day: max(first, interval.start)), days: dates))
                    first = day(7, from: first)
                }
                return rows
            }
        }

        guard let yearEnd = calendar.date(byAdding: .year, value: 1, to: yearStart),
              let firstWeek = calendar.dateInterval(of: .weekOfYear, for: yearStart)?.start else { return [] }
        var rows: [Self] = []
        var first = firstWeek
        while first < yearEnd {
            rows.append(Self(id: ID(kind: .weekHeading, day: first)))
            for index in stride(from: 0, to: 7, by: 2) {
                let date = day(index, from: first)
                let next = index < 6 ? day(index + 1, from: first) : nil
                rows.append(Self(id: ID(kind: .dates, day: date), days: [date, next]))
            }
            first = day(7, from: first)
        }
        return rows
    }
}

private struct CalendarJump: Equatable {
    let date: Date
    var showHeading = false
    var requestID: UUID?
}

private struct CalendarBadge: Identifiable, Equatable {
    let owner: Kind
    let itemID: String
    let title: String
    let done: Bool
    var colorValue: Int?

    enum Kind: String {
        case plan, task, milestone
    }

    var id: String { "\(owner.rawValue):\(itemID)" }
}

private struct CalendarSchedule: Equatable {
    private struct ScheduledPlan: Equatable {
        let record: Entry
        let badge: CalendarBadge
    }

    private let plans: [ScheduledPlan]
    private let datedItems: [String: [CalendarBadge]]

    init(data: WorkspaceSnapshot) {
        let workspace = data.workspace
        plans = data[.plans].compactMap { plan in
            guard workspace.plans[plan.id]?.archived != true else { return nil }
            let badge = CalendarBadge(owner: .plan, itemID: plan.id, title: plan["name"],
                                      done: data.done(.plan, plan), colorValue: plan.optionalNumber("category_color_value"))
            return ScheduledPlan(record: plan, badge: badge)
        }
        var datedItems: [String: [CalendarBadge]] = [:]
        for milestone in data[.milestones] where workspace.plans[milestone["plan_id"]]?.archived != true {
            datedItems[milestone["milestone_date"], default: []].append(
                CalendarBadge(owner: .milestone, itemID: milestone.id, title: milestone["name"],
                              done: milestone.flag("completed"))
            )
        }
        for task in data[.tasks] where workspace.plans[task["plan_id"]]?.archived != true && !task["start_date"].isEmpty {
            datedItems[task["start_date"], default: []].append(
                CalendarBadge(owner: .task, itemID: task.id, title: task["title"], done: data.done(.task, task))
            )
        }
        self.datedItems = datedItems
    }

    func entries(on date: Date) -> [CalendarBadge] {
        let day = LocalDay.key(date)
        return plans.compactMap { PlanQueries.visibleOnDay($0.record, day) ? $0.badge : nil } + (datedItems[day] ?? [])
    }
}

private struct CalendarPalette {
    let accent = ClPlanColor.accent
    let paper = Color(uiColor: .systemGroupedBackground)
    let card = Color(uiColor: .secondarySystemGroupedBackground)
    let selection: Color
    let rule: Color

    init(dark: Bool) {
        selection = ClPlanColor.accent.opacity(dark ? 0.25 : 0.14)
        rule = dark ? .white.opacity(0.31) : Color(uiColor: .separator)
    }
}

struct CalendarFeature: View {
    @Environment(ClPlanStore.self) private var store
    @Environment(\.colorScheme) private var colorScheme
    @State private var mode: CalendarMode = .month
    @State private var selectedDay: Date?
    @State private var selectedYear: Int?
    @State private var visibleMonth: Int?
    @State private var jump: CalendarJump?
    @State private var destination: Destination?
    @State private var showsYearPicker = false
    @State private var pickerYear = 2000

    private enum Destination: Hashable, Identifiable {
        case day(String)
        case newPlan(String)

        var id: Self { self }
    }

    var body: some View {
        let today = LocalDay.date(store.day) ?? LocalDay.calendar.startOfDay(for: .now)
        let selection = selectedDay ?? today
        let year = selectedYear ?? LocalDay.calendar.component(.year, from: today)
        let calendar = displayCalendar
        let month = visibleMonth ?? calendar.component(.month, from: today)
        let start = calendar.date(from: DateComponents(year: year, month: 1, day: 1)) ?? today
        let palette = CalendarPalette(dark: colorScheme == .dark)
        let preferences = store.preferences
        let heightPreference: CalendarHeightPreference = mode == .week ? .week : CalendarHeightPreference.month(CalendarHeightPreference.density(in: preferences))
        let completionStyles = Set((preferences[mode.completionKey] ?? mode.defaultCompletionStyles)
            .split(separator: ",").map(String.init))

        VStack(spacing: 0) {
            calendarControls(year: year, month: month, calendar: calendar, palette: palette)
            CalendarTimeline(mode: mode, rows: CalendarRow.timeline(yearStart: start, mode: mode, calendar: calendar),
                             schedule: CalendarSchedule(data: store.data), completionStyles: completionStyles,
                             calendar: calendar, today: today, selection: selection, year: year, palette: palette,
                             jump: jump ?? CalendarJump(date: today), heightPreference: heightPreference,
                             rowHeight: CGFloat(heightPreference.value(in: preferences)),
                             onVisibleMonth: { if visibleMonth != $0 { visibleMonth = $0 } },
                             onSelect: selectDay,
                             onResize: { store.savePreference(heightPreference.key, String(Double($0))) })
        }
        .background(palette.paper)
        .navigationTitle("日历")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .topBarLeading) {
                Button {
                    mode = mode == .month ? .week : .month
                    let date = calendar.component(.year, from: selection) == year
                        ? selection
                        : calendar.date(from: DateComponents(year: year, month: month, day: 1)) ?? start
                    jump = CalendarJump(date: date)
                } label: {
                    Label(mode.switchTitle, systemImage: mode == .month ? "square.grid.2x2" : "calendar")
                }
                .labelStyle(.iconOnly)
                Button {
                    go(to: today, calendar: calendar, showHeading: false)
                } label: {
                    Text(calendar.component(.day, from: today).formatted(.number.locale(store.locale)))
                        .monospacedDigit()
                }
                .accessibilityLabel("回到今天")
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    destination = .newPlan(LocalDay.key(today))
                } label: {
                    Label("新建计划", systemImage: "plus")
                }
                .labelStyle(.iconOnly)
            }
        }
        .fullScreenCover(item: $destination) { screen in
            switch screen {
            case .day(let day):
                NavigationStack {
                    DayDetail(day: day)
                        .recordNavigation()
                }
            case .newPlan(let day):
                RecordEditor(draft: RecordDraft(owner: .plan, original: nil, data: store.data, day: day))
            }
        }
        .sheet(isPresented: $showsYearPicker) {
            NavigationStack {
                Picker("选择年份", selection: $pickerYear) {
                    ForEach(1900...2199, id: \.self) { value in
                        Text(String(value)).tag(value)
                    }
                }
                .pickerStyle(.wheel)
                .navigationTitle("选择年份")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("取消") { showsYearPicker = false }
                    }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("完成") {
                            jumpToMonth(month, year: pickerYear, calendar: calendar)
                            showsYearPicker = false
                        }
                    }
                }
            }
            .presentationDetents([.height(315)])
        }
    }

    private var displayCalendar: Calendar {
        var calendar = LocalDay.calendar
        let firstWeekday = calendar.firstWeekday
        calendar.locale = store.locale
        calendar.firstWeekday = firstWeekday
        return calendar
    }

    private func calendarControls(year: Int, month: Int, calendar: Calendar, palette: CalendarPalette) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Text(verbatim: calendar.standaloneMonthSymbols[month - 1])
                    .font(.title.bold())
                    .lineLimit(1)
                    .minimumScaleFactor(0.65)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 0)
                Button {
                    pickerYear = min(2199, max(1900, year))
                    showsYearPicker = true
                } label: {
                    selectorLabel(String(year), palette: palette)
                }
                .buttonStyle(.plain)
                .accessibilityHint("选择年份")
                Menu {
                    ForEach(1...12, id: \.self) { value in
                        Button(calendar.standaloneMonthSymbols[value - 1]) { jumpToMonth(value, year: year, calendar: calendar) }
                    }
                } label: {
                    selectorLabel(calendar.standaloneMonthSymbols[month - 1], palette: palette)
                }
                .tint(.primary)
                .accessibilityHint("跳转月份")
            }
            if mode == .month {
                HStack(spacing: 0) {
                    ForEach(0..<7) { offset in
                        Text(verbatim: calendar.veryShortStandaloneWeekdaySymbols[(calendar.firstWeekday - 1 + offset) % 7])
                            .frame(maxWidth: .infinity)
                    }
                }
                .font(.subheadline)
                .padding(.vertical, 6)
                .accessibilityHidden(true)
            }
        }
        .padding(.horizontal, 6)
        .padding(.bottom, mode == .week ? 4 : 0)
        .overlay(alignment: .bottom) { Rectangle().fill(palette.rule.opacity(0.45)).frame(height: 1) }
    }

    private func selectorLabel(_ text: String, palette: CalendarPalette) -> some View {
        HStack(spacing: 6) {
            Text(verbatim: text)
                .font(.body.weight(.medium).monospacedDigit())
                .lineLimit(1)
                .minimumScaleFactor(0.65)
            Image(systemName: "arrowtriangle.down.fill")
                .font(.caption2)
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
        }
        .frame(minHeight: 44)
        .overlay(alignment: .bottom) { Rectangle().fill(palette.rule.opacity(0.35)).frame(height: 0.5) }
    }

    private func selectDay(_ date: Date) {
        selectedDay = date
        destination = .day(LocalDay.key(date))
    }

    private func jumpToMonth(_ month: Int, year: Int, calendar: Calendar) {
        guard let date = calendar.date(from: DateComponents(year: year, month: month, day: 1)) else { return }
        go(to: date, calendar: calendar, showHeading: true)
    }

    private func go(to date: Date, calendar: Calendar, showHeading: Bool) {
        selectedDay = date
        selectedYear = calendar.component(.year, from: date)
        visibleMonth = calendar.component(.month, from: date)
        jump = CalendarJump(date: date, showHeading: showHeading, requestID: UUID())
    }
}

private struct CalendarTimeline: View {
    @ScaledMetric(relativeTo: .headline) private var weekHeadingHeight: CGFloat = 44
    @ScaledMetric(relativeTo: .title) private var monthHeadingHeight: CGFloat = 60
    @ScaledMetric(relativeTo: .caption2) private var badgeHeight: CGFloat = 23
    @ScaledMetric(relativeTo: .subheadline) private var dayHeadingHeight: CGFloat = 25
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.locale) private var locale
    @Environment(\.layoutDirection) private var layoutDirection

    let mode: CalendarMode
    let rows: [CalendarRow]
    let schedule: CalendarSchedule
    let completionStyles: Set<String>
    let calendar: Calendar
    let today: Date
    let selection: Date
    let year: Int
    let palette: CalendarPalette
    let jump: CalendarJump
    let heightPreference: CalendarHeightPreference
    let rowHeight: CGFloat
    let onVisibleMonth: (Int) -> Void
    let onSelect: (Date) -> Void
    let onResize: (CGFloat) -> Void

    private var weekly: Bool { mode == .week }
    private var dateRowPadding: CGFloat { weekly ? 8 : 0 }

    var body: some View {
        CalendarScrollView(mode: mode, rows: rows, year: year, schedule: schedule,
                           completionStyles: completionStyles, calendar: calendar, today: today,
                           selection: selection, colorScheme: colorScheme, dynamicTypeSize: dynamicTypeSize,
                           locale: locale, layoutDirection: layoutDirection, jump: jump,
                           heightPreference: heightPreference, rowHeight: rowHeight,
                           weekHeadingHeight: weekHeadingHeight, monthHeadingHeight: monthHeadingHeight,
                           dateRowPadding: dateRowPadding, onVisibleMonth: onVisibleMonth,
                           onSelect: onSelect, onResize: onResize,
                           rowContent: { row in
                               AnyView(contentRow(row)
                                   .environment(\.locale, locale)
                                   .environment(\.colorScheme, colorScheme)
                                   .environment(\.layoutDirection, layoutDirection)
                                   .dynamicTypeSize(dynamicTypeSize))
                           })
    }

    @ViewBuilder private func contentRow(_ row: CalendarRow) -> some View {
        switch row.id.kind {
        case .monthHeading:
            Text(verbatim: calendar.standaloneMonthSymbols[calendar.component(.month, from: row.id.day) - 1])
                .font(.title.bold())
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
                .padding(.bottom, 5)
                .accessibilityAddTraits(.isHeader)
        case .weekHeading:
            let first = row.id.day
            let last = LocalDay.add(6, to: first)
            Text(verbatim: "\(shortDate(first)) — \(shortDate(last))")
                .font(.headline)
                .lineLimit(2)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
                .padding(.bottom, 7)
                .accessibilityAddTraits(.isHeader)
        case .dates:
            let entries = row.days.map { $0.map(schedule.entries(on:)) ?? [] }
            GeometryReader { geometry in
                let height = max(0, geometry.size.height - dateRowPadding)
                let grid = CalendarGridGeometry(width: geometry.size.width, count: row.days.count, weekly: weekly)
                HStack(spacing: grid.spacing) {
                    ForEach(row.days.indices, id: \.self) { index in
                        Group {
                            if let date = row.days[index] {
                                dayCell(date, entries: entries[index], height: height)
                            } else {
                                Color.clear.accessibilityHidden(true)
                            }
                        }
                        .frame(width: grid.columnWidth, height: height)
                    }
                }
            }
        }
    }

    private func dayCell(_ date: Date, entries: [CalendarBadge], height: CGFloat) -> some View {
        let inset: CGFloat = weekly ? 8 : 2
        let selected = date == selection
        return VStack(alignment: weekly ? .leading : .center, spacing: 3) {
            dayHeading(date)
            visibleEntries(entries, availableHeight: height - dayHeadingHeight - 2 * inset - 3)
        }
        .padding(inset)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: weekly ? .topLeading : .top)
        .background {
            if weekly {
                RoundedRectangle(cornerRadius: 12).fill(selected ? palette.selection : palette.card)
            } else if selected {
                palette.selection
            }
        }
        .overlay(alignment: .top) {
            if !weekly { Rectangle().fill(palette.rule).frame(height: 1) }
        }
        .clipped()
        .opacity(calendar.component(.year, from: date) == year ? 1 : 0.68)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
        .accessibilityIdentifier("calendar.day." + LocalDay.key(date))
        .accessibilityAction { onSelect(date) }
    }

    private func dayHeading(_ date: Date) -> some View {
        let isToday = date == today
        let weekday = calendar.component(.weekday, from: date)
        return HStack(spacing: 7) {
            Text(calendar.component(.day, from: date).formatted(.number.locale(locale)))
                .monospacedDigit()
                .foregroundStyle(isToday ? Color.white : .primary)
                .padding(.horizontal, 4)
                .frame(minWidth: 25, minHeight: dayHeadingHeight)
                .background {
                    if isToday { Capsule().fill(palette.accent) }
                }
            if weekly {
                Text(verbatim: calendar.shortStandaloneWeekdaySymbols[weekday - 1])
            }
        }
        .font(.subheadline.weight(isToday ? .semibold : .regular))
        .lineLimit(1)
        .minimumScaleFactor(0.65)
        .frame(height: dayHeadingHeight)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(isToday ? Text("今天，\(dateLabel(date))") : Text(verbatim: dateLabel(date)))
    }

    @ViewBuilder private func visibleEntries(_ entries: [CalendarBadge], availableHeight: CGFloat) -> some View {
        if !entries.isEmpty {
            let spacing: CGFloat = weekly ? 3 : 2
            let capacity = max(0, Int((availableHeight + spacing) / (badgeHeight + spacing)))
            let visible = entries.count <= capacity ? entries.count : max(0, capacity - 1)
            let hidden = entries.count - visible
            VStack(alignment: .leading, spacing: spacing) {
                ForEach(entries.prefix(visible)) { badge in
                    badgeView(badge)
                }
                if hidden > 0 {
                    Text("+\(hidden.formatted(.number.locale(locale)))")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .frame(height: badgeHeight)
                        .accessibilityLabel(Text("另有 \(hidden) 项安排"))
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func badgeView(_ badge: CalendarBadge) -> some View {
        let color: Color
        switch badge.owner {
        case .plan: color = badge.colorValue.map(ClPlanColor.argb) ?? palette.accent
        case .milestone: color = palette.accent
        case .task: color = .secondary
        }
        return HStack(spacing: 3) {
            if badge.done && completionStyles.contains("check") {
                Image(systemName: "checkmark")
            } else if weekly && badge.owner == .milestone {
                Image(systemName: "flag")
            } else if weekly && badge.owner == .task {
                Image(systemName: "checklist")
            }
            Text(verbatim: badge.title)
                .lineLimit(1)
                .strikethrough(badge.done && completionStyles.contains("strikethrough"))
        }
        .font(.caption2)
        .foregroundStyle(badge.done && completionStyles.contains("dimText") ? Color.secondary : color)
        .padding(.horizontal, 3)
        .frame(maxWidth: .infinity, alignment: .leading)
        .frame(height: badgeHeight)
        .background(color.opacity(0.12), in: RoundedRectangle(cornerRadius: 4))
        .overlay {
            if badge.done && completionStyles.contains("border") {
                RoundedRectangle(cornerRadius: 4).strokeBorder(Color.secondary, lineWidth: 0.5)
            }
        }
    }

    private func shortDate(_ date: Date) -> String {
        date.formatted(Date.FormatStyle(locale: locale, calendar: calendar, timeZone: calendar.timeZone).month().day())
    }

    private func dateLabel(_ date: Date) -> String {
        date.formatted(Date.FormatStyle(locale: locale, calendar: calendar, timeZone: calendar.timeZone)
            .year().month().day().weekday(.wide))
    }
}

private struct CalendarGridGeometry {
    let width: CGFloat
    let count: Int
    let weekly: Bool

    var spacing: CGFloat { weekly ? 9 : 0 }
    var columnWidth: CGFloat {
        max(0, (width - spacing * CGFloat(max(0, count - 1))) / CGFloat(max(1, count)))
    }

    func index(at x: CGFloat, rightToLeft: Bool) -> Int? {
        guard x >= 0, x < width, columnWidth > 0, count > 0 else { return nil }
        let pitch = columnWidth + spacing
        let index = min(count - 1, Int(x / pitch))
        guard x - CGFloat(index) * pitch < columnWidth else { return nil }
        return rightToLeft ? count - 1 - index : index
    }
}

private struct CalendarScrollView: UIViewRepresentable {
    let mode: CalendarMode
    let rows: [CalendarRow]
    let year: Int
    let schedule: CalendarSchedule
    let completionStyles: Set<String>
    let calendar: Calendar
    let today: Date
    let selection: Date
    let colorScheme: ColorScheme
    let dynamicTypeSize: DynamicTypeSize
    let locale: Locale
    let layoutDirection: LayoutDirection
    let jump: CalendarJump
    let heightPreference: CalendarHeightPreference
    let rowHeight: CGFloat
    let weekHeadingHeight: CGFloat
    let monthHeadingHeight: CGFloat
    let dateRowPadding: CGFloat
    let onVisibleMonth: (Int) -> Void
    let onSelect: (Date) -> Void
    let onResize: (CGFloat) -> Void
    let rowContent: (CalendarRow) -> AnyView

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> CalendarCollectionView {
        let layout = CalendarRowsLayout()
        let view = CalendarCollectionView(frame: .zero, collectionViewLayout: layout)
        view.backgroundColor = .clear
        view.contentInsetAdjustmentBehavior = .never
        view.alwaysBounceVertical = true
        view.register(UICollectionViewCell.self, forCellWithReuseIdentifier: Coordinator.cellID)
        view.dataSource = context.coordinator
        view.delegate = context.coordinator
        view.isMultipleTouchEnabled = true
        view.panGestureRecognizer.maximumNumberOfTouches = 1
        let interaction = CalendarInteractionGestureRecognizer(
            target: context.coordinator,
            action: #selector(Coordinator.handleInteraction(_:))
        )
        interaction.allowedTouchTypes = [NSNumber(value: UITouch.TouchType.direct.rawValue)]
        interaction.delaysTouchesBegan = false
        interaction.delaysTouchesEnded = false
        interaction.cancelsTouchesInView = true
        context.coordinator.install(interaction, in: view)
        view.addGestureRecognizer(interaction)
        // UIKit resolves tap vs. scroll and two-finger input on the same view.
        // The pinch claims the cycle on the second contact, even without movement.
        let tap = UITapGestureRecognizer(target: context.coordinator,
                                         action: #selector(Coordinator.handleDateTap(_:)))
        tap.require(toFail: interaction)
        tap.require(toFail: view.panGestureRecognizer)
        view.addGestureRecognizer(tap)
        view.didLayout = { [weak coordinator = context.coordinator] view in
            coordinator?.applyJump(in: view)
        }
        return view
    }

    func updateUIView(_ view: CalendarCollectionView, context: Context) {
        context.coordinator.update(self, in: view)
    }

    static func dismantleUIView(_ view: CalendarCollectionView, coordinator: Coordinator) {
        coordinator.teardown(in: view)
        view.didLayout = nil
    }

    final class Coordinator: NSObject, UICollectionViewDataSource, UICollectionViewDelegate,
                             UIGestureRecognizerDelegate {
        static let cellID = "CalendarRow"

        private struct Interaction {
            var anchor: Anchor
            let initialHeight: CGFloat
            let panWasEnabled: Bool
            var pinch: CalendarPinchHeight
            var pairGeneration: Int
            var pending: PendingFrame?
        }

        private struct Anchor {
            let row: IndexPath
            let fraction: CGFloat
            let fixedOffset: CGFloat
        }

        private struct PendingFrame {
            let height: CGFloat
            let fingerY: CGFloat
        }

        private final class DisplayLinkTarget: NSObject {
            weak var owner: Coordinator?

            init(owner: Coordinator) {
                self.owner = owner
            }

            @objc func tick(_ displayLink: CADisplayLink) {
                owner?.displayLinkDidFire(displayLink)
            }
        }

        private var parent: CalendarScrollView
        private var height: CGFloat
        private var interaction: Interaction?
        private weak var interactionGesture: CalendarInteractionGestureRecognizer?
        private weak var collectionView: CalendarCollectionView?
        private var displayLink: CADisplayLink?
        private lazy var displayLinkTarget = DisplayLinkTarget(owner: self)
        private var pendingJump: IndexPath?
        private var lastMonth: Int?
        private var needsInitialJump = true
        private var isUpdating = false

        init(_ parent: CalendarScrollView) {
            self.parent = parent
            height = Self.clamped(parent.rowHeight, to: parent.heightPreference.range)
        }

        deinit {
            displayLink?.invalidate()
        }

        func install(_ gesture: CalendarInteractionGestureRecognizer, in view: CalendarCollectionView) {
            interactionGesture = gesture
            collectionView = view
            gesture.delegate = self
            updateLayout(in: view, rebuild: true)
        }

        private static func clamped(_ height: CGFloat, to range: ClosedRange<Double>) -> CGFloat {
            min(CGFloat(range.upperBound), max(CGFloat(range.lowerBound), height))
        }

        private static func pixelAligned(_ height: CGFloat, limits: ClosedRange<Double>,
                                         in view: UICollectionView) -> CGFloat {
            let scale = max(1, view.traitCollection.displayScale)
            return clamped((height * scale).rounded() / scale, to: limits)
        }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                               shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer) -> Bool {
            guard let interactionGesture,
                  let view = interactionGesture.view as? UICollectionView else { return false }
            let pair = (gestureRecognizer === interactionGesture
                        && otherGestureRecognizer === view.panGestureRecognizer)
                || (otherGestureRecognizer === interactionGesture
                    && gestureRecognizer === view.panGestureRecognizer)
            return pair
        }

        func update(_ next: CalendarScrollView, in view: CalendarCollectionView) {
            let previous = parent
            let rowsChanged = previous.rows != next.rows || previous.mode != next.mode
            let headingsChanged = previous.weekHeadingHeight != next.weekHeadingHeight
                || previous.monthHeadingHeight != next.monthHeadingHeight
            let jumpChanged = previous.jump != next.jump
            let preferenceChanged = previous.heightPreference.key != next.heightPreference.key
                || previous.rowHeight != next.rowHeight
            let contentChanged = previous.schedule != next.schedule || previous.completionStyles != next.completionStyles
                || previous.calendar != next.calendar || previous.today != next.today || previous.selection != next.selection
                || previous.colorScheme != next.colorScheme || previous.locale != next.locale
                || previous.layoutDirection != next.layoutDirection || previous.dynamicTypeSize != next.dynamicTypeSize

            let interruptsPinch = interaction != nil && (rowsChanged || headingsChanged || jumpChanged || preferenceChanged)
            if interruptsPinch {
                finishInteraction(in: view, persist: false, reportVisibleMonth: false, flushPendingFrame: false)
                interactionGesture?.cancelRecognition()
            }
            parent = next
            isUpdating = true
            defer { isUpdating = false }

            if needsInitialJump || rowsChanged || jumpChanged {
                needsInitialJump = false
                lastMonth = nil
                let target = targetIndex(for: next.jump)
                pendingJump = target.map { IndexPath(item: $0, section: 0) }
                view.setNeedsLayout()
            }

            if preferenceChanged || interruptsPinch {
                height = Self.pixelAligned(next.rowHeight, limits: next.heightPreference.range, in: view)
            }
            if rowsChanged || headingsChanged {
                updateLayout(in: view, rebuild: true)
            } else if preferenceChanged || interruptsPinch {
                updateLayout(in: view)
            }
            if rowsChanged { view.reloadData() }
            if contentChanged && !rowsChanged {
                for indexPath in view.indexPathsForVisibleItems {
                    if let cell = view.cellForItem(at: indexPath) { configure(cell, at: indexPath) }
                }
            }
        }

        private func targetIndex(for request: CalendarJump) -> Int? {
            guard !parent.rows.isEmpty else { return nil }
            guard let index = parent.rows.firstIndex(where: { $0.days.contains(request.date) }) else { return 0 }
            if request.showHeading {
                let kind: CalendarRow.Kind = parent.mode == .week ? .weekHeading : .monthHeading
                return parent.rows[...index].lastIndex { $0.id.kind == kind } ?? index
            }
            // At large card heights, aiming at an earlier row can leave the selected date offscreen.
            return index
        }

        func applyJump(in view: CalendarCollectionView) {
            guard interaction == nil, let target = pendingJump, view.bounds.height > 0,
                  let frame = view.layoutAttributesForItem(at: target)?.frame else { return }
            pendingJump = nil
            setOffset(frame.minY, in: view)
            reportMonth(in: view)
        }

        func collectionView(_ collectionView: UICollectionView, numberOfItemsInSection section: Int) -> Int {
            parent.rows.count
        }

        func collectionView(_ collectionView: UICollectionView, cellForItemAt indexPath: IndexPath) -> UICollectionViewCell {
            let cell = collectionView.dequeueReusableCell(withReuseIdentifier: Self.cellID, for: indexPath)
            configure(cell, at: indexPath)
            return cell
        }

        private func configure(_ cell: UICollectionViewCell, at indexPath: IndexPath) {
            guard parent.rows.indices.contains(indexPath.item) else { return }
            let content = parent.rowContent(parent.rows[indexPath.item])
            cell.clipsToBounds = true
            cell.contentView.clipsToBounds = true
            cell.contentConfiguration = UIHostingConfiguration { content }
                .margins(.all, 0)
                .minSize(width: 0, height: 0)
        }

        private func updateLayout(in view: UICollectionView, rebuild: Bool = false) {
            guard let layout = view.collectionViewLayout as? CalendarRowsLayout else { return }
            // Only fixed heading offsets and the number of preceding date rows are cached.
            // A pinch updates a single scalar; attributes are created for visible rows only.
            if rebuild {
                layout.setRows(parent.rows, weekHeadingHeight: parent.weekHeadingHeight + 7,
                               monthHeadingHeight: parent.monthHeadingHeight)
            }
            layout.dateRowHeight = height + parent.dateRowPadding
            layout.invalidateLayout()
        }

        @objc func handleDateTap(_ tap: UITapGestureRecognizer) {
            guard tap.state == .recognized, interaction == nil,
                  let view = tap.view as? UICollectionView else { return }
            let point = tap.location(in: view)
            guard let path = view.indexPathForItem(at: point),
                  parent.rows.indices.contains(path.item),
                  let frame = view.layoutAttributesForItem(at: path)?.frame,
                  point.y < frame.maxY - parent.dateRowPadding else { return }
            let row = parent.rows[path.item]
            guard row.id.kind == .dates else { return }
            let grid = CalendarGridGeometry(width: frame.width, count: row.days.count,
                                            weekly: parent.mode == .week)
            guard let column = grid.index(at: point.x - frame.minX,
                                          rightToLeft: parent.layoutDirection == .rightToLeft),
                  let day = row.days[column] else { return }
            parent.onSelect(day)
        }

        func scrollViewDidScroll(_ scrollView: UIScrollView) {
            guard let view = scrollView as? UICollectionView else { return }
            reportMonth(in: view)
        }

        private func reportMonth(in view: UICollectionView) {
            guard !isUpdating, interaction == nil, pendingJump == nil,
                  let first = view.indexPathsForVisibleItems.min(by: { $0.item < $1.item }),
                  parent.rows.indices.contains(first.item) else { return }
            let day = parent.rows[first.item].id.day
            let date = parent.calendar.dateComponents([.year, .month], from: day)
            let year = date.year ?? parent.year
            let month = year == parent.year ? (date.month ?? 1) : (year < parent.year ? 1 : 12)
            guard month != lastMonth else { return }
            lastMonth = month
            DispatchQueue.main.async { [weak self] in
                guard let self, self.interaction == nil, self.lastMonth == month else { return }
                self.parent.onVisibleMonth(month)
            }
        }

        @objc func handleInteraction(_ gesture: CalendarInteractionGestureRecognizer) {
            guard let view = gesture.view as? CalendarCollectionView else { return }
            switch gesture.state {
            case .began:
                beginInteraction(gesture, in: view)
            case .changed:
                updateInteraction(gesture, in: view)
            case .ended:
                finishInteraction(in: view, persist: true, reportVisibleMonth: true)
            case .cancelled:
                finishInteraction(in: view, persist: true, reportVisibleMonth: true,
                                  flushPendingFrame: false)
            case .failed:
                if interaction != nil {
                    finishInteraction(in: view, persist: true, reportVisibleMonth: true,
                                      flushPendingFrame: false)
                }
            default:
                break
            }
        }

        private func beginInteraction(_ gesture: CalendarInteractionGestureRecognizer,
                                      in view: CalendarCollectionView) {
            guard interaction == nil else { return }
            view.setContentOffset(view.contentOffset, animated: false)
            let panWasEnabled = view.panGestureRecognizer.isEnabled
            if panWasEnabled { view.panGestureRecognizer.isEnabled = false }
            view.layoutIfNeeded()

            guard let anchor = anchor(at: gesture.focalPointInWindow, in: view) else {
                view.panGestureRecognizer.isEnabled = panWasEnabled
                // Still let the recognizer own two contacts until all touches lift.
                return
            }

            interaction = Interaction(anchor: anchor, initialHeight: height, panWasEnabled: panWasEnabled,
                                      pinch: CalendarPinchHeight(height: height, distance: gesture.distance),
                                      pairGeneration: gesture.pairGeneration)
            startDisplayLink()
        }

        private func anchor(at windowPoint: CGPoint, in view: UICollectionView) -> Anchor? {
            let focal = view.convert(windowPoint, from: nil)
            let point = CGPoint(x: view.bounds.midX, y: focal.y)
            let row = view.indexPathForItem(at: point)
                ?? view.indexPathsForVisibleItems.min { first, second in
                    func distance(_ path: IndexPath) -> CGFloat {
                        guard let frame = view.layoutAttributesForItem(at: path)?.frame else { return .infinity }
                        return max(0, max(frame.minY - point.y, point.y - frame.maxY))
                    }
                    return distance(first) < distance(second)
                }
            guard let row, parent.rows.indices.contains(row.item),
                  let frame = view.layoutAttributesForItem(at: row)?.frame else { return nil }
            let withinRow = focal.y - frame.minY
            let resizable = resizableHeight(in: frame, row: row)
            let fraction = min(1, max(0, withinRow / resizable))
            return Anchor(row: row, fraction: fraction, fixedOffset: withinRow - resizable * fraction)
        }

        private func updateInteraction(_ gesture: CalendarInteractionGestureRecognizer,
                                       in view: CalendarCollectionView) {
            guard var state = interaction else { return }

            if gesture.pairGeneration != state.pairGeneration {
                applyPendingScaleFrame(in: view)
                guard var rebased = interaction,
                      let anchor = anchor(at: gesture.focalPointInWindow, in: view) else { return }
                rebased.anchor = anchor
                rebased.pinch = CalendarPinchHeight(height: height, distance: gesture.distance)
                rebased.pairGeneration = gesture.pairGeneration
                interaction = rebased
                state = rebased
            }

            switch gesture.interactionMode {
            case .pinching:
                let fingerY = viewportY(ofWindowPoint: gesture.focalPointInWindow, in: view)
                let range = parent.heightPreference.range
                let next = state.pinch.sample(distance: gesture.distance,
                    limits: CGFloat(range.lowerBound)...CGFloat(range.upperBound))
                state.pending = PendingFrame(height: Self.pixelAligned(next, limits: range, in: view),
                                             fingerY: fingerY)
                interaction = state
            case .handoff:
                applyPendingScaleFrame(in: view)
                let deltaY = gesture.consumeHandoffDeltaY()
                if abs(deltaY) > 0.0001 {
                    setOffset(view.contentOffset.y - deltaY, in: view)
                }
            case .observing:
                break
            }
        }

        private func startDisplayLink() {
            guard displayLink == nil else { return }
            let link = CADisplayLink(target: displayLinkTarget,
                                     selector: #selector(DisplayLinkTarget.tick(_:)))
            let maximumFPS = Float(collectionView?.window?.windowScene?.screen.maximumFramesPerSecond ?? 60)
            link.preferredFrameRateRange = CAFrameRateRange(
                minimum: min(60, maximumFPS), maximum: maximumFPS, preferred: maximumFPS
            )
            link.add(to: .main, forMode: .common)
            displayLink = link
        }

        private func stopDisplayLink() {
            displayLink?.invalidate()
            displayLink = nil
        }

        private func displayLinkDidFire(_ displayLink: CADisplayLink) {
            guard displayLink === self.displayLink,
                  let view = collectionView else { return }
            applyPendingScaleFrame(in: view)
        }

        private func applyPendingScaleFrame(in view: UICollectionView) {
            guard var state = interaction, let pending = state.pending,
                  parent.rows.indices.contains(state.anchor.row.item) else { return }
            state.pending = nil
            let heightChanged = height != pending.height
            height = pending.height

            UIView.performWithoutAnimation {
                CATransaction.begin()
                CATransaction.setDisableActions(true)
                if heightChanged {
                    updateLayout(in: view)
                    view.layoutIfNeeded()
                }
                if let frame = view.layoutAttributesForItem(at: state.anchor.row)?.frame {
                    let y = frame.minY
                        + resizableHeight(in: frame, row: state.anchor.row) * state.anchor.fraction
                        + state.anchor.fixedOffset
                    setOffset(y - pending.fingerY, in: view)
                }
                CATransaction.commit()
            }

            interaction = state
        }

        private func finishInteraction(in view: UICollectionView, persist: Bool,
                                       reportVisibleMonth: Bool,
                                       flushPendingFrame: Bool = true) {
            guard interaction != nil else {
                stopDisplayLink()
                return
            }
            if flushPendingFrame {
                applyPendingScaleFrame(in: view)
            } else if var state = interaction {
                state.pending = nil
                interaction = state
            }
            guard let completed = interaction else { return }
            stopDisplayLink()
            interaction = nil
            view.panGestureRecognizer.isEnabled = completed.panWasEnabled
            lastMonth = nil
            if persist && height != completed.initialHeight {
                parent.onResize(height)
            }
            if reportVisibleMonth { reportMonth(in: view) }
        }

        func teardown(in view: CalendarCollectionView) {
            finishInteraction(in: view, persist: false, reportVisibleMonth: false,
                              flushPendingFrame: false)
            stopDisplayLink()
            if let gesture = interactionGesture {
                gesture.delegate = nil
                gesture.removeTarget(self, action: #selector(handleInteraction(_:)))
                if gesture.view === view { view.removeGestureRecognizer(gesture) }
            }
            interactionGesture = nil
            collectionView = nil
        }

        private func viewportY(ofWindowPoint point: CGPoint, in view: UICollectionView) -> CGFloat {
            view.convert(point, from: nil).y - view.bounds.minY
        }

        private func resizableHeight(in frame: CGRect, row: IndexPath) -> CGFloat {
            let padding = parent.rows[row.item].id.kind == .dates ? parent.dateRowPadding : 0
            return max(1, frame.height - padding)
        }

        private func setOffset(_ y: CGFloat, in view: UICollectionView) {
            let minimum = -view.adjustedContentInset.top
            let maximum = max(minimum,
                              view.contentSize.height - view.bounds.height + view.adjustedContentInset.bottom)
            let nextY = min(maximum, max(minimum, y))
            guard abs(nextY - view.contentOffset.y) > 0.0001 else { return }
            view.setContentOffset(CGPoint(x: view.contentOffset.x, y: nextY), animated: false)
        }
    }
}

// Consume each change in distance once (Apple's incremental pinch pattern).
// Clamp the continuous value before rendering so reversing at a limit works immediately.
private struct CalendarPinchHeight {
    var height: CGFloat
    var distance: CGFloat

    mutating func sample(distance next: CGFloat, limits: ClosedRange<CGFloat>) -> CGFloat {
        guard next.isFinite else { return height }
        // Use the normal distance ratio for a spread pair. With nearly
        // coincident fingers, damp the gain without discarding their motion.
        let referenceSpan = max(distance, 48)
        let scale = 1 + (next - distance) / referenceSpan
        height = min(limits.upperBound, max(limits.lowerBound, height * scale))
        distance = next
        return height
    }
}

private final class CalendarRowsLayout: UICollectionViewLayout {
    private struct RowMetric {
        let fixedY: CGFloat
        let precedingDates: Int
        let headingHeight: CGFloat?
    }

    private var metrics: [RowMetric] = []
    private var totalHeadingHeight: CGFloat = 0
    private var dateCount = 0
    var dateRowHeight: CGFloat = 98

    func setRows(_ rows: [CalendarRow], weekHeadingHeight: CGFloat, monthHeadingHeight: CGFloat) {
        var fixedY: CGFloat = 0
        var dates = 0
        metrics = rows.map { row in
            let heading: CGFloat?
            switch row.id.kind {
            case .monthHeading: heading = monthHeadingHeight
            case .weekHeading: heading = weekHeadingHeight
            case .dates: heading = nil
            }
            let metric = RowMetric(fixedY: fixedY, precedingDates: dates, headingHeight: heading)
            if let heading { fixedY += heading } else { dates += 1 }
            return metric
        }
        totalHeadingHeight = fixedY
        dateCount = dates
    }

    override var collectionViewContentSize: CGSize {
        CGSize(width: collectionView?.bounds.width ?? 0,
               height: totalHeadingHeight + CGFloat(dateCount) * dateRowHeight + 12)
    }

    private func frame(at index: Int, width: CGFloat) -> CGRect {
        let row = metrics[index]
        return CGRect(x: 6, y: row.fixedY + CGFloat(row.precedingDates) * dateRowHeight,
                      width: max(1, width - 12), height: row.headingHeight ?? dateRowHeight)
    }

    override func layoutAttributesForItem(at indexPath: IndexPath) -> UICollectionViewLayoutAttributes? {
        guard indexPath.section == 0, metrics.indices.contains(indexPath.item),
              let width = collectionView?.bounds.width else { return nil }
        let attributes = UICollectionViewLayoutAttributes(forCellWith: indexPath)
        attributes.frame = frame(at: indexPath.item, width: width)
        return attributes
    }

    override func layoutAttributesForElements(in rect: CGRect) -> [UICollectionViewLayoutAttributes]? {
        guard let width = collectionView?.bounds.width else { return nil }
        var low = 0
        var high = metrics.count
        while low < high {
            let mid = (low + high) / 2
            if frame(at: mid, width: width).maxY <= rect.minY { low = mid + 1 } else { high = mid }
        }
        var result: [UICollectionViewLayoutAttributes] = []
        for item in low..<metrics.count {
            let row = frame(at: item, width: width)
            if row.minY >= rect.maxY { break }
            guard row.intersects(rect) else { continue }
            let attributes = UICollectionViewLayoutAttributes(forCellWith: IndexPath(item: item, section: 0))
            attributes.frame = row
            result.append(attributes)
        }
        return result
    }

    override func shouldInvalidateLayout(forBoundsChange newBounds: CGRect) -> Bool {
        collectionView?.bounds.width != newBounds.width
    }
}

private final class CalendarInteractionGestureRecognizer: UIGestureRecognizer {
    enum InteractionMode { case observing, pinching, handoff }

    private var touchesByID: [ObjectIdentifier: UITouch] = [:]
    private var touchOrder: [ObjectIdentifier] = []
    private var activePair: (ObjectIdentifier, ObjectIdentifier)?
    private var handoffTouchID: ObjectIdentifier?
    private var previousHandoffY: CGFloat?
    private var accumulatedHandoffDeltaY: CGFloat = 0

    private(set) var interactionMode: InteractionMode = .observing
    private(set) var distance: CGFloat = 0
    private(set) var focalPointInWindow: CGPoint = .zero
    private(set) var pairGeneration = 0

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        for touch in touches {
            let id = ObjectIdentifier(touch)
            guard touchesByID[id] == nil else { continue }
            touchesByID[id] = touch
            touchOrder.append(id)
        }

        if state == .possible, touchesByID.count >= 2 {
            guard rebaseActivePair() else {
                state = .failed
                return
            }
            interactionMode = .pinching
            state = .began
        } else if (state == .began || state == .changed),
                  interactionMode == .handoff, touchesByID.count >= 2 {
            guard rebaseActivePair() else { return }
            interactionMode = .pinching
            handoffTouchID = nil
            previousHandoffY = nil
            accumulatedHandoffDeltaY = 0
            state = .changed
        }
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
        switch interactionMode {
        case .pinching:
            guard state == .began || state == .changed,
                  updatePinchSample() else { return }
            state = .changed
        case .handoff:
            guard state == .began || state == .changed,
                  let handoffTouchID,
                  touches.contains(where: { ObjectIdentifier($0) == handoffTouchID }),
                  let touch = touchesByID[handoffTouchID] else { return }
            let currentY = touch.location(in: nil).y
            if let previousHandoffY {
                accumulatedHandoffDeltaY += currentY - previousHandoffY
            }
            previousHandoffY = currentY
            if abs(accumulatedHandoffDeltaY) > 0.0001 { state = .changed }
        case .observing:
            break
        }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
        let endedIDs = Set(touches.map { ObjectIdentifier($0) })
        for id in endedIDs {
            touchesByID.removeValue(forKey: id)
        }
        touchOrder.removeAll { endedIDs.contains($0) }

        if state == .possible {
            if touchesByID.isEmpty { state = .failed }
            return
        }
        guard state == .began || state == .changed else { return }
        if touchesByID.isEmpty {
            state = .ended
            return
        }

        switch interactionMode {
        case .pinching:
            let activeEnded = activePair.map {
                endedIDs.contains($0.0) || endedIDs.contains($0.1)
            } ?? true
            guard activeEnded else { return }
            if touchesByID.count >= 2, rebaseActivePair() {
                interactionMode = .pinching
                state = .changed
            } else {
                beginHandoff()
                state = .changed
            }
        case .handoff:
            if touchesByID.count >= 2, rebaseActivePair() {
                interactionMode = .pinching
            } else {
                beginHandoff()
            }
            state = .changed
        case .observing:
            state = .cancelled
        }
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) {
        if state == .began || state == .changed {
            state = .cancelled
        } else if state == .possible {
            state = .failed
        }
    }

    override func reset() {
        super.reset()
        touchesByID.removeAll(keepingCapacity: true)
        touchOrder.removeAll(keepingCapacity: true)
        activePair = nil
        handoffTouchID = nil
        previousHandoffY = nil
        accumulatedHandoffDeltaY = 0
        interactionMode = .observing
        distance = 0
        focalPointInWindow = .zero
        pairGeneration = 0
    }

    override func canBePrevented(by preventingGestureRecognizer: UIGestureRecognizer) -> Bool {
        if isAttachedScrollViewPan(preventingGestureRecognizer) { return false }
        return super.canBePrevented(by: preventingGestureRecognizer)
    }

    override func canPrevent(_ preventedGestureRecognizer: UIGestureRecognizer) -> Bool {
        if isAttachedScrollViewPan(preventedGestureRecognizer) { return false }
        return super.canPrevent(preventedGestureRecognizer)
    }

    func consumeHandoffDeltaY() -> CGFloat {
        let delta = accumulatedHandoffDeltaY
        accumulatedHandoffDeltaY = 0
        return delta
    }

    func cancelRecognition() {
        switch state {
        case .possible:
            state = .failed
        case .began, .changed:
            state = .cancelled
        default:
            break
        }
    }

    private func rebaseActivePair() -> Bool {
        let activeIDs = touchOrder.filter { touchesByID[$0] != nil }
        guard activeIDs.count >= 2,
              let first = touchesByID[activeIDs[0]],
              let second = touchesByID[activeIDs[1]] else { return false }
        let firstPoint = first.location(in: nil)
        let secondPoint = second.location(in: nil)
        activePair = (activeIDs[0], activeIDs[1])
        distance = hypot(secondPoint.x - firstPoint.x, secondPoint.y - firstPoint.y)
        focalPointInWindow = CGPoint(x: (firstPoint.x + secondPoint.x) / 2,
                                     y: (firstPoint.y + secondPoint.y) / 2)
        pairGeneration += 1
        return true
    }

    private func updatePinchSample() -> Bool {
        guard let activePair,
              let first = touchesByID[activePair.0],
              let second = touchesByID[activePair.1] else { return false }
        let firstPoint = first.location(in: nil)
        let secondPoint = second.location(in: nil)
        let distance = hypot(secondPoint.x - firstPoint.x,
                             secondPoint.y - firstPoint.y)
        guard distance.isFinite else { return false }
        self.distance = distance
        focalPointInWindow = CGPoint(x: (firstPoint.x + secondPoint.x) / 2,
                                     y: (firstPoint.y + secondPoint.y) / 2)
        return true
    }

    private func beginHandoff() {
        activePair = nil
        distance = 0
        interactionMode = .handoff
        handoffTouchID = touchOrder.first(where: { touchesByID[$0] != nil })
        previousHandoffY = handoffTouchID.flatMap { touchesByID[$0]?.location(in: nil).y }
        accumulatedHandoffDeltaY = 0
    }

    private func isAttachedScrollViewPan(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        guard let scrollView = view as? UIScrollView else { return false }
        return gestureRecognizer === scrollView.panGestureRecognizer
    }
}

private final class CalendarCollectionView: UICollectionView {
    var didLayout: ((CalendarCollectionView) -> Void)?

    override func layoutSubviews() {
        super.layoutSubviews()
        didLayout?(self)
    }
}

private struct DayDetail: View {
    @Environment(ClPlanStore.self) private var store
    @Environment(\.dismiss) private var dismiss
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
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                Button { dismiss() } label: { Label("返回日历", systemImage: "chevron.left") }
                    .labelStyle(.iconOnly)
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button { create = true } label: { Label("新建计划", systemImage: "plus") }
                    .labelStyle(.iconOnly)
            }
        }
        .fullScreenCover(isPresented: $create) {
            RecordEditor(draft: RecordDraft(owner: .plan, original: nil, data: store.data, day: day))
        }
    }
}
