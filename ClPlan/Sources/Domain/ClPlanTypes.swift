import Foundation
import GRDB

// Entries keep the original column values, including snapshots whose definitions
// have since changed or been deleted. UI drafts update only their owned fields.
struct Entry: Identifiable, Equatable, Sendable {
    var fields: [String: DatabaseValue] = [:]

    init(_ values: [String: (any DatabaseValueConvertible)?] = [:]) {
        fields = values.mapValues { $0?.databaseValue ?? .null }
    }

    init(row: Row) {
        for (column, value) in row { fields[column] = value }
    }

    var id: String { self["id"] }
    subscript(_ key: String) -> String {
        get { string(key) ?? "" }
        set { set(key, newValue) }
    }

    func string(_ key: String) -> String? { fields[key].flatMap(String.fromDatabaseValue) }
    func number(_ key: String) -> Int { optionalNumber(key) ?? 0 }
    func optionalNumber(_ key: String) -> Int? { fields[key].flatMap(Int.fromDatabaseValue) }
    func flag(_ key: String) -> Bool { number(key) != 0 }

    mutating func set(_ key: String, _ value: (any DatabaseValueConvertible)?) {
        fields[key] = value?.databaseValue ?? .null
    }
}

enum Table: String, CaseIterable {
    case plans, tasks, contacts
    case statuses = "task_statuses"
    case tags = "tag_definitions"
    case categories = "category_definitions"
    case templates = "progress_templates"
    case templateNodes = "progress_template_nodes"
    case instances = "progress_instances"
    case instanceNodes = "progress_instance_nodes"
    case planTags = "plan_tags"
    case taskTags = "task_tags"
    case planContacts = "plan_contacts"
    case taskContacts = "task_contacts"
    case milestones = "plan_milestones"
    case recurrences = "recurrence_rules"
    case exclusions = "recurrence_exclusions"
    case planReminders = "plan_reminder_rules"
    case taskReminders = "task_reminder_rules"
    case notificationJobs = "notification_jobs"
    case alarmJobs = "alarm_jobs"
    case followups = "task_followups"
    case history = "task_history"
    case settings = "app_settings"
    case columns = "table_columns"

    var keys: [String] {
        switch self {
        case .planTags: ["plan_id", "name"]
        case .taskTags: ["task_id", "tag"]
        case .planContacts: ["plan_id", "contact_id"]
        case .taskContacts: ["task_id", "contact_id"]
        case .exclusions: ["rule_id", "occurrence_date"]
        case .notificationJobs: ["request_id"]
        case .alarmJobs: ["alarm_id"]
        case .settings: ["key"]
        case .columns: ["key_name"]
        default: ["id"]
        }
    }

    var order: String {
        switch self {
        case .statuses, .tags, .categories, .templates, .templateNodes, .instanceNodes,
             .milestones, .planTags, .taskTags, .planContacts, .taskContacts,
             .planReminders, .taskReminders, .columns: "sort_order, rowid"
        case .followups, .history: "created_at DESC, rowid DESC"
        case .tasks: "start_date, start_time, rowid"
        case .plans: "start_date, target_date, rowid"
        case .contacts: "name COLLATE NOCASE, phone"
        default: "rowid"
        }
    }
}

enum Owner: String, Hashable {
    case plan, task
    case recurrence = "rule"

    var table: Table {
        switch self {
        case .plan: .plans
        case .task: .tasks
        case .recurrence: .recurrences
        }
    }

    var titleKey: String { self == .plan ? "name" : "title" }
    var foreignKey: String { self == .plan ? "plan_id" : "task_id" }
    var tagTable: Table { self == .plan ? .planTags : .taskTags }
    var contactTable: Table { self == .plan ? .planContacts : .taskContacts }
    var reminderTable: Table { self == .plan ? .planReminders : .taskReminders }
}

struct Route: Identifiable, Hashable {
    let owner: Owner
    let id: String
    var identifier: String { "\(owner.rawValue):\(id)" }
}

struct PlanOrganization: Codable, Equatable {
    var favorite = false
    var archived = false
    var priority = 0
    var focusDate = ""
}

struct PlanWorkspace: Codable {
    var plans: [String: PlanOrganization] = [:]
    var sort = "startDate"
    var sortReversed = false
    var views: [String: PlanFilter] = [:]

    init() {}

    init(from decoder: Decoder) throws {
        let box = try decoder.container(keyedBy: CodingKeys.self)
        plans = (try? box.decode([String: PlanOrganization].self, forKey: .plans)) ?? [:]
        sort = (try? box.decode(String.self, forKey: .sort)) ?? "startDate"
        sortReversed = (try? box.decode(Bool.self, forKey: .sortReversed)) ?? false
        views = (try? box.decode([String: PlanFilter].self, forKey: .views)) ?? [:]
    }
}

struct PlanFilter: Codable, Equatable {
    var smartView = "all"
    var query = ""
    var searchScope = "all"
    var category = ""
    var tagIds: [String] = []
    var matchAllTags = false
    var priorities: [Int] = []
    var completed = "all"
    var month = ""
    var currentMonth = false
    var taskQuery = ""
    var categoryName = ""
    var progressTemplate = ""
    var progressNode = ""

    init() {}

    init(from decoder: Decoder) throws {
        let box = try decoder.container(keyedBy: CodingKeys.self)
        smartView = (try? box.decode(String.self, forKey: .smartView)) ?? "all"
        query = (try? box.decode(String.self, forKey: .planKeyword)) ?? ""
        taskQuery = (try? box.decode(String.self, forKey: .taskKeyword)) ?? ""
        searchScope = (try? box.decode(Bool.self, forKey: .includeTaskContent)) == false ? "plans" : "all"
        category = (try? box.decode(String.self, forKey: .categoryId)) ?? ""
        categoryName = (try? box.decode(String.self, forKey: .categoryName)) ?? ""
        progressTemplate = (try? box.decode(String.self, forKey: .progressTemplateName)) ?? ""
        progressNode = (try? box.decode(String.self, forKey: .progressNodeName)) ?? ""
        tagIds = (try? box.decode([String].self, forKey: .tags)) ?? []
        matchAllTags = (try? box.decode(Bool.self, forKey: .matchAllTags)) ?? false
        priorities = (try? box.decode([Int].self, forKey: .priorities)) ?? []
        completed = (try? box.decode(String.self, forKey: .completed)) ?? "all"
        currentMonth = (try? box.decode(Bool.self, forKey: .currentMonth)) ?? false
        if let year = try? box.decode(Int.self, forKey: .year), let number = try? box.decode(Int.self, forKey: .month),
           (1900...2199).contains(year), (1...12).contains(number) {
            month = String(format: "%04d-%02d", year, number)
        }
    }

    private enum CodingKeys: String, CodingKey {
        case smartView, planKeyword, taskKeyword, includeTaskContent, categoryId, categoryName
        case progressTemplateName, progressNodeName, tags, matchAllTags, priorities, completed, currentMonth, year, month
    }

    func encode(to encoder: Encoder) throws {
        var box = encoder.container(keyedBy: CodingKeys.self)
        try box.encode(smartView, forKey: .smartView)
        try box.encode(query, forKey: .planKeyword)
        try box.encode(taskQuery, forKey: .taskKeyword)
        try box.encode(searchScope != "plans", forKey: .includeTaskContent)
        if !category.isEmpty { try box.encode(category, forKey: .categoryId) }
        try box.encode(categoryName, forKey: .categoryName)
        try box.encode(progressTemplate, forKey: .progressTemplateName)
        try box.encode(progressNode, forKey: .progressNodeName)
        try box.encode(tagIds, forKey: .tags)
        try box.encode(matchAllTags, forKey: .matchAllTags)
        try box.encode(priorities, forKey: .priorities)
        try box.encode(completed, forKey: .completed)
        try box.encode(currentMonth, forKey: .currentMonth)
        let components = (month.isEmpty ? String(LocalDay.key().prefix(7)) : month).split(separator: "-").compactMap { Int($0) }
        if components.count == 2 {
            try box.encode(components[0], forKey: .year)
            try box.encode(components[1], forKey: .month)
        }
    }
}

enum LocalDay {
    static var calendar: Calendar {
        var value = Calendar(identifier: .gregorian)
        value.timeZone = .autoupdatingCurrent
        value.firstWeekday = 2
        return value
    }

    static func key(_ date: Date = .now) -> String {
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }

    static func date(_ key: String) -> Date? {
        let parts = key.split(separator: "-", omittingEmptySubsequences: false).compactMap { Int($0) }
        guard parts.count == 3, let date = calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2])), self.key(date) == key else { return nil }
        return date
    }

    static func add(_ days: Int, to date: Date) -> Date {
        calendar.date(byAdding: .day, value: days, to: date) ?? date
    }

    static func time(_ key: String, on date: Date) -> Date? {
        let parts = key.split(separator: ":", omittingEmptySubsequences: false).compactMap { Int($0) }
        guard parts.count == 2, (0..<24).contains(parts[0]), (0..<60).contains(parts[1]) else { return nil }
        var components = calendar.dateComponents([.year, .month, .day], from: date)
        components.hour = parts[0]
        components.minute = parts[1]
        return calendar.date(from: components)
    }

    static func timeKey(_ date: Date) -> String {
        let parts = calendar.dateComponents([.hour, .minute], from: date)
        return String(format: "%02d:%02d", parts.hour ?? 0, parts.minute ?? 0)
    }

    static func timestamp(_ date: Date = .now, utc: Bool = false) -> String {
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.calendar = calendar
        format.timeZone = utc ? TimeZone(secondsFromGMT: 0) : .autoupdatingCurrent
        format.dateFormat = utc ? "yyyy-MM-dd'T'HH:mm:ss.SSS'Z'" : "yyyy-MM-dd'T'HH:mm:ss.SSSSSS"
        return format.string(from: date)
    }

    static func moment(_ text: String) -> Date? {
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = iso.date(from: text) { return date }
        iso.formatOptions = .withInternetDateTime
        if let date = iso.date(from: text) { return date }
        guard text.count == 16 || text.count == 19 || (21...26).contains(text.count),
              let day = date(String(text.prefix(10))) else { return nil }
        let local = String(text.dropFirst(11))
        guard let minute = time(String(local.prefix(5)), on: day) else { return nil }
        guard local.count > 5 else { return minute }
        guard local.dropFirst(5).first == ":", let seconds = Double(local.dropFirst(6)), (0..<60).contains(seconds) else { return nil }
        return minute.addingTimeInterval(seconds)
    }
}

struct ClPlanError: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}
