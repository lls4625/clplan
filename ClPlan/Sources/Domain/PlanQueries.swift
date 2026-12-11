import Foundation

enum PlanQueries {
    static func visibleOnDay(_ plan: Entry, _ day: String) -> Bool {
        switch plan["calendar_display_mode"] {
        case "endpoints": plan["start_date"] == day || plan["target_date"] == day
        case "start_only": plan["start_date"] == day
        case "target_only": plan["target_date"] == day
        default: overlaps(plan, from: day, through: day)
        }
    }

    static func overlaps(_ plan: Entry, from first: String, through last: String) -> Bool {
        let start = plan["start_date"]
        let end = plan["target_date"]
        return !start.isEmpty && !end.isEmpty && start <= end && start <= last && end >= first
    }

    static func sorted(_ plans: [Entry], workspace: PlanWorkspace) -> [Entry] {
        plans.sorted { a, b in
            let lhs = workspace.sortReversed ? b : a
            let rhs = workspace.sortReversed ? a : b
            let comparison: ComparisonResult
            switch workspace.sort {
            case "priority":
                let left = workspace.plans[lhs.id]?.priority ?? 0
                let right = workspace.plans[rhs.id]?.priority ?? 0
                comparison = left == right ? .orderedSame : left > right ? .orderedAscending : .orderedDescending
            case "targetDate": comparison = lhs["target_date"].compare(rhs["target_date"])
            case "updated": comparison = rhs["updated_at"].compare(lhs["updated_at"])
            case "name": comparison = lhs["name"].localizedStandardCompare(rhs["name"])
            default: comparison = lhs["start_date"].compare(rhs["start_date"])
            }
            if comparison == .orderedSame { return lhs.id < rhs.id }
            return comparison == .orderedAscending
        }
    }

    static func list(_ data: WorkspaceSnapshot, filter: PlanFilter, today: String, localized: (String) -> String) -> [Entry] {
        let workspace = data.workspace
        let plans = data[.plans].filter { plan in
            let org = workspace.plans[plan.id] ?? PlanOrganization()
            let isDone = data.done(.plan, plan)
            guard org.archived == (filter.smartView == "archived"),
                  (filter.completed != "completed" || isDone),
                  (filter.completed != "unfinished" || !isDone),
                  (filter.priorities.isEmpty || filter.priorities.contains(org.priority)),
                  (filter.category.isEmpty ? filter.categoryName.isEmpty || plan["category_name"] == filter.categoryName : plan["source_category_id"] == filter.category) else { return false }
            let tasks = data.children(.tasks, plan.id)
            let milestones = data.children(.milestones, plan.id)
            func scheduled(_ through: String) -> Bool {
                tasks.contains { !data.done(.task, $0) && (today...through).contains($0["start_date"]) } ||
                milestones.contains { !$0.flag("completed") && (today...through).contains($0["milestone_date"]) }
            }
            switch filter.smartView {
            case "month":
                let raw = filter.currentMonth || filter.month.isEmpty ? String(today.prefix(7)) : filter.month
                guard overlaps(plan, from: raw + "-01", through: raw + "-31") else { return false }
            case "today": guard org.focusDate == today else { return false }
            case "scheduledToday": guard !isDone, plan["start_date"] == today || plan["target_date"] == today || scheduled(today) else { return false }
            case "overdue": guard !isDone, !plan["target_date"].isEmpty, plan["target_date"] < today else { return false }
            case "upcoming":
                let end = LocalDay.key(LocalDay.add(6, to: LocalDay.date(today) ?? .now))
                guard !isDone, overlaps(plan, from: today, through: end) || scheduled(end) else { return false }
            case "favorites": guard org.favorite else { return false }
            default: break
            }
            let tags = data.children(.planTags, plan.id)
            let values = Set(tags.flatMap { [$0["name"], $0["source_tag_id"], localized($0["name"])] }.filter { !$0.isEmpty })
            let chosen = Set(filter.tagIds)
            guard chosen.isEmpty || (filter.matchAllTags ? chosen.isSubset(of: values) : !chosen.isDisjoint(with: values)) else { return false }
            let progress = data.progress(.plan, plan.id)?["template_name"] ?? ""
            let node = data.currentNode(.plan, plan.id)?["name"] ?? ""
            guard filter.progressTemplate.isEmpty || [progress, localized(progress)].contains(filter.progressTemplate),
                  filter.progressNode.isEmpty || [node, localized(node)].contains(filter.progressNode) else { return false }
            let contacts = data.children(.planContacts, plan.id).flatMap(contactFields)
            let planFields = [plan["name"], plan["description"], plan["category_name"], progress, node] + contacts + Array(values)
                + milestones.flatMap { [$0["name"], $0["description"]] }
            let taskFields = tasks.flatMap { task in
                [task["title"], task["description"], task["reason"], task["type"], task["contact"]]
                    + data.children(.taskTags, task.id).map { $0["tag"] }
                    + data.children(.taskContacts, task.id).flatMap(contactFields)
                    + data.children(.followups, task.id).map { $0["content"] }
            }
            return words(filter.taskQuery, in: taskFields) && words(filter.query, in: filter.searchScope == "plans" ? planFields : planFields + taskFields)
        }
        return sorted(plans, workspace: workspace)
    }

    private static func words(_ query: String, in fields: [String]) -> Bool {
        let text = fields.joined(separator: "\n").lowercased()
        return query.lowercased().split(whereSeparator: \.isWhitespace).allSatisfy { text.contains($0) }
    }

    private static func contactFields(_ entry: Entry) -> [String] { [entry["name"], entry["phone"], entry["remark"]] }
}
