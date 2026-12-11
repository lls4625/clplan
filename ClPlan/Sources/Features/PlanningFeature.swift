import SwiftUI

struct PlanningFeature: View {
    @Environment(ClPlanStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    var owner: Owner = .plan
    var planID: String?
    @State private var input = ""
    @State private var result: PlanningProposal?
    @State private var dateChoice: String?
    @State private var timeChoice: String?
    @State private var skipReminder = false
    @State private var next: DraftPresentation?

    private struct DraftPresentation: Identifiable {
        let id = UUID()
        let draft: RecordDraft
        let explicitReminder: Bool
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("规划面板") {
                    TextField("输入计划或任务", text: $input, axis: .vertical).lineLimit(4...10)
                    Button("解析") { parse() }.disabled(input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
                if let result { proposal(result) }
                Section {
                    Button("按原文填写") { proceed(nil) }.disabled(input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    Button("应用并继续") { proceed(result) }.disabled(!canApply)
                }
            }
            .navigationTitle("规划面板")
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } } }
            .onChange(of: input) { _, _ in result = nil }
            .sheet(item: $next) { item in
                RecordEditor(draft: item.draft, explicitReminder: item.explicitReminder, onSaved: { dismiss() })
            }
        }
    }

    @ViewBuilder private func proposal(_ item: PlanningProposal) -> some View {
        Section("解析结果") {
            Text(item.title).font(.headline)
            if item.dates.isEmpty, !item.date.isEmpty { LabeledContent("日期", value: item.date) }
            if item.times.isEmpty, !item.time.isEmpty { LabeledContent("时间", value: item.time) }
            if !item.dates.isEmpty {
                Picker("确认日期", selection: $dateChoice) {
                    Text("选择日期").tag(nil as String?)
                    ForEach(item.dates, id: \.self) { Text($0.isEmpty ? store.text("无日期") : $0).tag(Optional($0)) }
                }
            }
            if !item.times.isEmpty {
                Picker("确认时间", selection: $timeChoice) {
                    Text("选择时间").tag(nil as String?)
                    ForEach(item.times, id: \.self) { Text($0.isEmpty ? store.text("无时间") : $0).tag(Optional($0)) }
                }
            }
            if !item.tags.isEmpty { LabeledContent("标签", value: item.tags.joined(separator: " · ")) }
            if !item.offsets.isEmpty { LabeledContent("提醒", value: item.offsets.map { "\($0) min" }.joined(separator: ", ")) }
            if item.ambiguousReminder || !item.offsets.isEmpty { Toggle("不提醒", isOn: $skipReminder) }
            if !item.evidence.isEmpty {
                DisclosureGroup("识别依据") {
                    ForEach(Array(item.evidence.enumerated()), id: \.offset) { _, value in Text(value).foregroundStyle(.secondary) }
                }
            }
            ForEach(item.warnings, id: \.self) { Text(store.text($0)).font(.footnote).foregroundStyle(.orange) }
            if let moment = schedule(item), moment < .now, !selectedTime(item).isEmpty {
                Text("识别的时间已过去。").font(.footnote).foregroundStyle(.orange)
            }
        }
    }

    private var canApply: Bool {
        guard let item = result, !item.blocking else { return false }
        if !item.dates.isEmpty && dateChoice == nil { return false }
        if !item.times.isEmpty && timeChoice == nil { return false }
        if item.ambiguousReminder && !skipReminder { return false }
        if !item.offsets.isEmpty && !skipReminder && schedule(item) == nil { return false }
        return true
    }

    private func selectedDay(_ item: PlanningProposal) -> String { dateChoice ?? item.date }
    private func selectedTime(_ item: PlanningProposal) -> String { timeChoice ?? item.time }
    private func schedule(_ item: PlanningProposal) -> Date? {
        LocalDay.date(selectedDay(item)).flatMap { LocalDay.time(selectedTime(item), on: $0) }
    }

    private func parse() {
        let tags = Set(store.data[.tags].flatMap { [$0["name"], store.named($0)] })
        result = PlanningParser.parse(input, now: .now, defaultDay: store.day, availableTags: tags, language: store.locale)
        dateChoice = nil
        timeChoice = nil
        skipReminder = false
    }

    private func proceed(_ proposal: PlanningProposal?) {
        let chosenDay = proposal.map(selectedDay) ?? store.day
        let day = owner == .plan && chosenDay.isEmpty ? store.day : chosenDay
        var draft = RecordDraft(owner: owner, original: nil, data: store.data, day: day, planID: planID)
        draft.record[owner.titleKey] = String((proposal?.title ?? input).trimmingCharacters(in: .whitespacesAndNewlines).prefix(100))
        if let proposal {
            if owner == .task { draft.record["start_time"] = selectedTime(proposal) }
            let tagKey = owner == .plan ? "name" : "tag"
            for name in proposal.tags {
                if let tag = store.data[.tags].first(where: { $0["name"] == name || store.named($0) == name }),
                   !draft.tags.contains(where: { $0["source_tag_id"] == tag.id }) {
                    if TagLabels.quadrant(tag, owner: owner) { draft.tags.removeAll { TagLabels.quadrant($0, owner: owner) } }
                    draft.tags.append(Entry([tagKey: tag["name"], "source_tag_id": tag.id, "color_value": tag.number("color_value"), "icon_name": tag["icon_name"]]))
                }
            }
            if !skipReminder, let time = schedule(proposal) {
                draft.reminders = proposal.offsets.map { offset in
                    let id = UUID().uuidString.lowercased()
                    if owner == .plan {
                        return Entry(["id": id, "rule_type": "absolute", "absolute_at": LocalDay.timestamp(time.addingTimeInterval(-Double(offset) * 60)),
                                      "enabled": 1, "delivery_type": proposal.delivery])
                    }
                    return Entry(["id": id, "rule_type": "relative_duration", "offset_minutes": offset, "enabled": 1, "delivery_type": proposal.delivery])
                }
                draft.record.set("reminder_enabled", draft.reminders.isEmpty ? 0 : 1)
            }
        }
        next = DraftPresentation(draft: draft, explicitReminder: proposal?.explicitReminder ?? false)
    }
}
