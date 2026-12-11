import Foundation
import UIKit
import UserNotifications
import GRDB
#if canImport(AlarmKit)
import AlarmKit
import SwiftUI
#endif

@MainActor
final class NotificationInbox {
    static let shared = NotificationInbox()
    static let changed = Notification.Name("ClPlanNotificationAction")
    private var items: [(route: Route, action: String)] = []

    func receive(_ route: Route, action: String) {
        items.append((route, action))
        NotificationCenter.default.post(name: Self.changed, object: nil)
    }

    func take() -> [(route: Route, action: String)] {
        defer { items.removeAll() }
        return items
    }
}

final class NotificationDelegate: NSObject, UIApplicationDelegate, UNUserNotificationCenterDelegate {
    func application(_ application: UIApplication, didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        let center = UNUserNotificationCenter.current()
        center.delegate = self
        let locale = ClPlanLanguage.locale(nil)
        let complete = UNNotificationAction(identifier: "complete", title: ClPlanLanguage.text("完成", locale: locale), options: [.foreground])
        let delay = UNNotificationAction(identifier: "snooze_10", title: ClPlanLanguage.text("10 分钟后提醒", locale: locale), options: [.foreground])
        center.setNotificationCategories([UNNotificationCategory(identifier: "task_reminder", actions: [complete, delay], intentIdentifiers: [])])
        return true
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification, withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .list, .sound])
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse, withCompletionHandler completionHandler: @escaping () -> Void) {
        defer { completionHandler() }
        let userInfo = response.notification.request.content.userInfo
        guard let payload = userInfo["payload"] as? String else { return }
        let parts = payload.split(separator: ":", maxSplits: 1)
        guard parts.count == 2, let owner = Owner(rawValue: String(parts[0])), owner != .recurrence else { return }
        let route = Route(owner: owner, id: String(parts[1]))
        let action = response.actionIdentifier
        Task { @MainActor in NotificationInbox.shared.receive(route, action: action) }
    }
}

enum ReminderScheduler {
    struct Candidate {
        let owner: Owner
        let item: Entry
        let rule: Entry
        let fire: Date

        var alarm: Bool { rule["delivery_type"] == "alarm" }
        var payload: String { "\(owner.rawValue):\(item.id)" }
        var requestID: String { "\(payload):\(alarm ? "alarm" : "rem"):\(rule.id)" }
        var title: String { item[owner.titleKey] }

        var platformID: Int {
            var hash: UInt32 = 0x811c9dc5
            for unit in requestID.utf16 { hash = ((hash ^ UInt32(unit)) &* 0x01000193) & 0x7fffffff }
            return Int(hash)
        }
    }

    static func fireDate(_ rule: Entry, _ item: Entry) -> Date? {
        if rule["rule_type"] == "absolute" { return LocalDay.moment(rule["absolute_at"]) }
        guard let day = LocalDay.date(item["start_date"]), let time = LocalDay.time(item["start_time"], on: day) else { return nil }
        if rule["rule_type"] == "relative_day_time" {
            let offset = rule.number("day_offset")
            guard (0...36500).contains(offset) else { return nil }
            return LocalDay.time(rule["time_of_day"], on: LocalDay.add(-offset, to: day))
        }
        guard rule["rule_type"] == "relative_duration" else { return nil }
        return time.addingTimeInterval(-Double(rule.number("offset_minutes")) * 60)
    }

    @MainActor
    static func reconcile(_ repository: WorkspaceRepository, data: WorkspaceSnapshot) async throws -> Bool {
        let now = Date.now
        var candidates: [Candidate] = []
        for owner in [Owner.task, .plan] {
            for item in data[owner.table] where item.flag("reminder_enabled") && !data.done(owner, item) {
                for rule in data.children(owner.reminderTable, item.id) where rule.flag("enabled") {
                    if let fire = fireDate(rule, item), fire > now { candidates.append(Candidate(owner: owner, item: item, rule: rule, fire: fire)) }
                }
            }
        }
        candidates.sort { $0.fire == $1.fire ? $0.requestID < $1.requestID : $0.fire < $1.fire }
        let notificationFailure = try await notifications(repository, data: data, candidates: candidates.filter { !$0.alarm })
        let alarmFailure = try await alarms(repository, data: data, candidates: candidates.filter(\.alarm))
        return notificationFailure || alarmFailure
    }

    @MainActor
    private static func notifications(_ repository: WorkspaceRepository, data: WorkspaceSnapshot, candidates: [Candidate]) async throws -> Bool {
        let center = UNUserNotificationCenter.current()
        let status = await center.notificationSettings().authorizationStatus
        let permitted = [.authorized, .provisional, .ephemeral].contains(status)
        let expected = Set(candidates.prefix(60).map { String($0.platformID) })
        let old = data[.notificationJobs]
        let obsolete = old.map { String($0.number("notification_id")) }.filter { !permitted || !expected.contains($0) }
        center.removePendingNotificationRequests(withIdentifiers: obsolete)
        let keep = Set(candidates.map(\.requestID))
        try await repository.queue.write { db in
            for entry in old where !keep.contains(entry["request_id"]) {
                try ClPlanDatabase.remove(db, .notificationJobs, where: "request_id = ?", [entry["request_id"]])
            }
        }
        let locale = ClPlanLanguage.locale(data.settings["language"])
        var failed = false
        var usedIDs: Set<Int> = []
        for (index, candidate) in candidates.enumerated() {
            var job = Entry(["request_id": candidate.requestID, "notification_id": candidate.platformID,
                "task_id": candidate.item.id, "reminder_rule_id": candidate.rule.id,
                "fire_at_utc": LocalDay.timestamp(candidate.fire, utc: true), "state": "pending", "last_error": nil,
                "updated_at": LocalDay.timestamp()])
            if !permitted || index >= 60 {
                job["state"] = permitted ? "waiting_window" : "permission_disabled"
            } else if !usedIDs.insert(candidate.platformID).inserted {
                job["state"] = "failed"
                job["last_error"] = "通知编号冲突。"
                failed = true
            } else {
                try await repository.queue.write { [job] db in
                    try ClPlanDatabase.save(db, .notificationJobs, job)
                }
                let content = UNMutableNotificationContent()
                content.title = candidate.title
                content.body = candidate.owner == .task
                    ? "\(ClPlanLanguage.text("任务时间", locale: locale)) \(candidate.item["start_date"]) \(candidate.item["start_time"])"
                    : "\(candidate.item["start_date"]) – \(candidate.item["target_date"])"
                if data.settings["reminder_sound"] != "false" { content.sound = .default }
                content.userInfo = ["payload": candidate.payload]
                if candidate.owner == .task { content.categoryIdentifier = "task_reminder" }
                var parts = LocalDay.calendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: candidate.fire)
                parts.timeZone = LocalDay.calendar.timeZone
                let request = UNNotificationRequest(identifier: String(candidate.platformID), content: content,
                    trigger: UNCalendarNotificationTrigger(dateMatching: parts, repeats: false))
                do {
                    try await center.add(request)
                    job["state"] = "scheduled"
                } catch {
                    failed = true
                    job["state"] = "failed"
                    job["last_error"] = error.localizedDescription
                }
            }
            try await repository.queue.write { [job] db in
                try ClPlanDatabase.save(db, .notificationJobs, job)
            }
        }
        return failed
    }

    @MainActor
    private static func alarms(_ repository: WorkspaceRepository, data: WorkspaceSnapshot, candidates: [Candidate]) async throws -> Bool {
        #if canImport(AlarmKit)
        if #available(iOS 26.0, *) {
            let jobs = data[.alarmJobs]
            guard !jobs.isEmpty || !candidates.isEmpty else { return false }
            let manager = AlarmManager.shared
            let authorized = manager.authorizationState == .authorized
            let scheduled = authorized ? Set(try manager.alarms.map(\.id)) : []
            let keep = Set(candidates.map(\.requestID))
            for old in jobs where authorized && !keep.contains(old["request_id"]) {
                if let id = UUID(uuidString: old["alarm_id"]), scheduled.contains(id) { try manager.cancel(id: id) }
                try await repository.queue.write { db in
                    try ClPlanDatabase.remove(db, .alarmJobs, where: "alarm_id = ?", [old["alarm_id"]])
                }
            }
            var failed = false
            for candidate in candidates {
                let old = jobs.first { $0["request_id"] == candidate.requestID }
                let id = old.flatMap { UUID(uuidString: $0["alarm_id"]) } ?? UUID()
                if authorized, scheduled.contains(id), old?["state"] == "scheduled", old?["scheduled_title"] == candidate.title,
                   let previous = old.flatMap({ LocalDay.moment($0["fire_at_utc"]) }), abs(previous.timeIntervalSince(candidate.fire)) < 1 { continue }
                if scheduled.contains(id) { try manager.cancel(id: id) }
                var job = Entry(["alarm_id": old?["alarm_id"] ?? id.uuidString.lowercased(), "request_id": candidate.requestID,
                    "owner_type": candidate.owner.rawValue, "owner_id": candidate.item.id,
                    "reminder_rule_id": candidate.rule.id, "scheduled_title": candidate.title,
                    "fire_at_utc": LocalDay.timestamp(candidate.fire, utc: true), "state": authorized ? "pending" : "permission_disabled",
                    "last_error": nil, "updated_at": LocalDay.timestamp()])
                try await repository.queue.write { [job] db in
                    try ClPlanDatabase.save(db, .alarmJobs, job)
                }
                guard authorized else { continue }
                let button = AlarmButton(text: "停止", textColor: .white, systemImageName: "stop.fill")
                let alert = AlarmPresentation.Alert(title: LocalizedStringResource(stringLiteral: candidate.title), stopButton: button)
                let attributes = AlarmAttributes(presentation: AlarmPresentation(alert: alert), metadata: ClPlanAlarmMetadata(), tintColor: ClPlanColor.accent)
                do {
                    _ = try await manager.schedule(id: id, configuration: .alarm(schedule: .fixed(candidate.fire), attributes: attributes))
                    job["state"] = "scheduled"
                } catch {
                    job["state"] = "failed"
                    job["last_error"] = error.localizedDescription
                    failed = true
                }
                try await repository.queue.write { [job] db in
                    try ClPlanDatabase.save(db, .alarmJobs, job)
                }
            }
            return failed
        }
        #endif
        return false
    }

    @MainActor
    static func askForAlarms() async throws -> String {
        #if canImport(AlarmKit)
        if #available(iOS 26.0, *) {
            return try await AlarmManager.shared.requestAuthorization() == .authorized ? "已授权" : "未授权"
        }
        #endif
        return "当前系统不支持闹铃。"
    }
}

#if canImport(AlarmKit)
@available(iOS 26.0, *)
private struct ClPlanAlarmMetadata: AlarmMetadata {}
#endif
