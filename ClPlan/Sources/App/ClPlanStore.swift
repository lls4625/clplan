import Foundation
import GRDB
import LocalAuthentication
import Observation

@MainActor @Observable
final class ClPlanStore {
    var data = WorkspaceSnapshot.empty
    var loadError: String?
    var operationError: String?
    var reminderError: String?
    var ready = false
    var loading = false
    var locked = false
    var authenticating = false
    var notificationRoute: Route?
    var day = LocalDay.key()

    @ObservationIgnored private var repository: WorkspaceRepository?
    @ObservationIgnored private var reminderLoop: Task<Void, Never>?
    @ObservationIgnored private var refreshReminders = false
    @ObservationIgnored private var exportAuthenticatedAt: ContinuousClock.Instant?

    var preferences: [String: String] { data.settings }
    var locale: Locale { ClPlanLanguage.locale(preferences["language"]) }
    func text(_ value: String) -> String { ClPlanLanguage.text(value, locale: locale) }
    func named(_ entry: Entry, key: String = "name") -> String {
        entry["name_source"] == "system" ? text(entry[key]) : entry[key]
    }

    func load() async {
        guard !loading, !ready else { return }
        loading = true
        loadError = nil
        defer { loading = false }
        do {
            let database = try await Task.detached(priority: .userInitiated) { try ClPlanDatabase.open() }.value
            let repository = WorkspaceRepository(queue: database)
            data = try repository.write { try WorkspaceRepository.materialize($0) }
            self.repository = repository
            locked = preferences["require_authentication_on_launch"] == "true"
            ready = true
            scheduleReminders()
            if locked { await unlock() }
            drainNotifications()
        } catch {
            loadError = error.localizedDescription
        }
    }

    @discardableResult
    func perform(reminders: Bool = true, _ action: (Database) throws -> Void) -> Bool {
        guard let repository else { return false }
        do {
            data = try repository.write(action)
            if reminders { scheduleReminders() }
            return true
        } catch {
            operationError = error.localizedDescription
            return false
        }
    }

    func refresh() {
        day = LocalDay.key()
        perform { try WorkspaceRepository.materialize($0) }
        drainNotifications()
    }

    func setInterfaceFontStep(_ step: Int) {
        guard FamilyTextSize.valid(step), let repository else { return }
        let key = "interface_font_step"
        let value = String(step)
        guard preferences[key] != value else { return }
        do {
            let settings = try repository.queue.write { db in
                try ClPlanDatabase.set(db, key: key, value: value)
                return try ClPlanDatabase.records(db, .settings)
            }
            data.tables[.settings] = settings
        } catch {
            operationError = error.localizedDescription
        }
    }

    func savePreference(_ key: String, _ value: String) {
        perform(reminders: ["reminder_sound", "default_reminder_minutes", "language"].contains(key)) { db in
            try ClPlanDatabase.set(db, key: key, value: value)
        }
    }

    func mutateWorkspace(_ change: (inout [String: Any]) -> Void) {
        perform(reminders: false) { db in
            let previous = try String.fetchOne(db, sql: "SELECT value FROM app_settings WHERE key = 'plan_workspace_v1'")
            var object: [String: Any] = [:]
            if let previous, let bytes = previous.data(using: .utf8) {
                guard let parsed = try JSONSerialization.jsonObject(with: bytes) as? [String: Any] else { throw ClPlanError("无法读取已保存的计划设置。") }
                object = parsed
            }
            change(&object)
            let bytes = try JSONSerialization.data(withJSONObject: object, options: .sortedKeys)
            try ClPlanDatabase.set(db, key: "plan_workspace_v1", value: String(decoding: bytes, as: UTF8.self))
        }
    }

    func organize(_ id: String, change: (inout PlanOrganization) -> Void) {
        var organization = data.workspace.plans[id] ?? PlanOrganization()
        change(&organization)
        mutateWorkspace { workspace in
            var plans = workspace["plans"] as? [String: Any] ?? [:]
            plans[id] = ["favorite": organization.favorite, "archived": organization.archived,
                         "priority": organization.priority, "focusDate": organization.focusDate]
            workspace["plans"] = plans
        }
    }

    func saveView(_ name: String, _ filter: PlanFilter) {
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }
        mutateWorkspace { workspace in
            var views = workspace["views"] as? [String: Any] ?? [:]
            if let bytes = try? JSONEncoder().encode(filter), let item = try? JSONSerialization.jsonObject(with: bytes) {
                views[clean] = item
                workspace["views"] = views
            }
        }
    }

    func removeView(_ name: String, rename replacement: String? = nil) {
        mutateWorkspace { workspace in
            var views = workspace["views"] as? [String: Any] ?? [:]
            let item = views.removeValue(forKey: name)
            if let replacement, !replacement.isEmpty, views[replacement] == nil { views[replacement] = item }
            workspace["views"] = views
        }
    }

    func setProgress(_ owner: Owner, _ id: String, _ node: String) {
        perform { try WorkspaceRepository.setNode($0, owner: owner, id: id, node: node) }
    }

    func complete(_ owner: Owner, _ item: Entry, done: Bool) {
        if let node = data.nodes(owner, item.id).first(where: { $0["kind"] == (done ? "end" : "start") }) {
            setProgress(owner, item.id, node.id)
        } else if owner == .task {
            perform { db in
                guard var task = try ClPlanDatabase.entry(db, .tasks, item.id) else { return }
                let fallback = data[.statuses].first { $0.flag("completed") == done }
                task["status_id"] = fallback?.id ?? task["status_id"]
                task.set("completed_at", done ? (task.string("completed_at") ?? LocalDay.timestamp()) : nil)
                task["updated_at"] = LocalDay.timestamp()
                if !task["recurrence_rule_id"].isEmpty { task.set("detached_from_rule", 1) }
                try ClPlanDatabase.save(db, .tasks, task)
                try WorkspaceRepository.append(db, .history, taskID: task.id, content: done ? "已完成" : "重新打开")
            }
        }
    }

    func toggleMilestone(_ milestone: Entry) {
        perform(reminders: false) { db in
            guard var current = try ClPlanDatabase.entry(db, .milestones, milestone.id), current == milestone else { throw ClPlanError("里程碑已更新，请重新选择。") }
            current.set("completed", current.flag("completed") ? 0 : 1)
            try ClPlanDatabase.save(db, .milestones, current)
            try WorkspaceRepository.touch(db, owner: .plan, id: milestone["plan_id"])
        }
    }

    func changeDate(_ owner: Owner, _ id: String, _ value: String) {
        perform { db in
            guard LocalDay.date(value) != nil, var item = try ClPlanDatabase.entry(db, owner.table, id) else { return }
            if owner == .plan {
                guard value >= item["target_date"] else { throw ClPlanError("新的目标日期不能早于原目标日期。") }
                item["target_date"] = value
            } else {
                let oldDate = item["start_date"]
                item["start_date"] = value
                if !item["recurrence_rule_id"].isEmpty { item.set("detached_from_rule", 1) }
                try WorkspaceRepository.append(db, .history, taskID: id, content: "日期：\(oldDate) → \(value)")
            }
            item["updated_at"] = LocalDay.timestamp()
            try ClPlanDatabase.save(db, owner.table, item)
        }
    }

    func scheduleReminders() {
        refreshReminders = true
        guard reminderLoop == nil, let repository else { return }
        reminderLoop = Task {
            defer { reminderLoop = nil }
            while refreshReminders, !Task.isCancelled {
                refreshReminders = false
                do {
                    let failed = try await ReminderScheduler.reconcile(repository, data: data)
                    data = try repository.load()
                    reminderError = failed ? text("部分提醒同步失败，请重试。") : nil
                } catch {
                    reminderError = error.localizedDescription
                }
            }
        }
    }

    func drainNotifications() {
        guard ready, !locked else { return }
        for entry in NotificationInbox.shared.take() {
            let route = entry.route
            guard let item = data.entry(route.owner.table, route.id) else { continue }
            if route.owner == .task, entry.action == "complete" {
                if !data.done(.task, item) { complete(.task, item, done: true) }
            } else if route.owner == .task, entry.action == "snooze_10" {
                guard !data.done(.task, item) else { continue }
                var draft = RecordDraft(owner: .task, original: item, data: data)
                draft.record.set("reminder_enabled", 1)
                draft.reminders.append(Entry(["id": UUID().uuidString.lowercased(), "rule_type": "absolute",
                    "absolute_at": LocalDay.timestamp(.now.addingTimeInterval(600)), "enabled": 1, "delivery_type": "notification"]))
                perform { db in
                    try WorkspaceRepository.save(db, draft)
                    try WorkspaceRepository.append(db, .history, taskID: route.id, content: "通过通知设置 10 分钟后再次提醒")
                }
            } else {
                notificationRoute = route
            }
        }
    }

    func unlock() async {
        guard locked, !authenticating else { return }
        authenticating = true
        defer { authenticating = false }
        if await authenticate("解锁 ClPlan") {
            locked = false
            drainNotifications()
        }
    }

    func authorizeExport() async -> Bool {
        if preferences["require_authentication_for_export"] == "false" { return true }
        if let recent = exportAuthenticatedAt, recent.duration(to: .now) < .seconds(1800) { return true }
        guard await authenticate("导出 ClPlan 数据") else { return false }
        exportAuthenticatedAt = .now
        return true
    }

    func authenticate(_ reason: String) async -> Bool {
        let context = LAContext()
        var error: NSError?
        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &error) else {
            operationError = error?.localizedDescription ?? text("设备认证不可用。")
            return false
        }
        do {
            return try await context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: text(reason))
        } catch let error as LAError where [.userCancel, .systemCancel, .appCancel].contains(error.code) {
            return false
        } catch {
            operationError = error.localizedDescription
            return false
        }
    }
}

enum ClPlanLanguage {
    static func locale(_ code: String?) -> Locale {
        let supported = ["zh": "zh-Hans", "tw": "zh-Hant", "en": "en", "ja": "ja", "ko": "ko"]
        if let code, let language = supported[code] { return Locale(identifier: language) }
        for preference in Locale.preferredLanguages {
            let value = preference.lowercased()
            if value.hasPrefix("zh") {
                return Locale(identifier: value.contains("hant") || ["tw", "hk", "mo"].contains(where: { value.hasSuffix("-\($0)") }) ? "zh-Hant" : "zh-Hans")
            }
            if let key = value.split(separator: "-").first, let language = supported[String(key)] { return Locale(identifier: language) }
        }
        return Locale(identifier: "en")
    }

    static func text(_ key: String, locale: Locale) -> String {
        let language = locale.identifier.replacingOccurrences(of: "_", with: "-")
        guard let path = Bundle.main.path(forResource: language, ofType: "lproj"), let bundle = Bundle(path: path) else { return key }
        return bundle.localizedString(forKey: key, value: key, table: nil)
    }
}
