import Foundation

struct PlanningProposal {
    var title: String
    var date: String
    var time: String
    var dates: [String] = []
    var times: [String] = []
    var offsets: [Int] = []
    var delivery = "notification"
    var explicitReminder = false
    var ambiguousReminder = false
    var tags: [String] = []
    var evidence: [String] = []
    var warnings: [String] = []
    var blocking = false
}

enum PlanningParser {
    private static let datePattern = #"大后天|今天|今日|明天|明日|后天|(?:本星期|下星期|本周|下周|周|星期)[一二三四五六日天]|(?:(?:\d{4})\s*[年/\-])?(?:\d{1,2})\s*[月/\-](?:\d{1,2})\s*日?"#
    private static let timePattern = #"(凌晨|早上|上午|中午|下午|傍晚|晚上)?\s*([零〇一二两三四五六七八九十\d]{1,3})(?::|点|時)([零〇一二三四五六七八九十\d]{1,2})?(分)?(半)?(刻)?"#
    private static let absoluteDate = #"(?:(\d{4})\s*[年/\-])?(\d{1,2})\s*[月/\-](\d{1,2})\s*日?"#
    private static let offsetPattern = #"提前\s*([零〇一二两三四五六七八九十百\d]+)\s*(分钟|分|小时|钟头|天)"#

    static func parse(_ source: String, now: Date, defaultDay: String, availableTags: Set<String>, language: Locale) -> PlanningProposal {
        let input = source.trimmingCharacters(in: .whitespacesAndNewlines)
        var result = PlanningProposal(title: input, date: "", time: "")
        let original = input as NSString
        var used: [NSRange] = []
        func group(_ match: NSTextCheckingResult, _ index: Int = 0) -> String {
            guard match.range(at: index).location != NSNotFound else { return "" }
            return original.substring(with: match.range(at: index))
        }
        func include(_ match: NSTextCheckingResult) {
            used.append(match.range)
            result.evidence.append(group(match).trimmingCharacters(in: .whitespacesAndNewlines))
        }
        let dates = matches(datePattern, input)
        let times = matches(timePattern, input)
        if dates.count > 1 || times.count > 1 {
            result.warnings.append("包含多个日期或时间，请按原文填写。")
            result.blocking = true
        }
        if input.count > 100 {
            result.warnings.append("输入最多 100 个字符。")
            result.blocking = true
        }
        if !language.identifier.hasPrefix("zh") { result.warnings.append("当前基础解析器以中文时间表达式为主。") }
        if let hit = dates.first {
            if let day = parseDate(group(hit), now: now) {
                result.date = day
                include(hit)
            } else {
                result.warnings.append("日期无效，请保留为空或按原文填写。")
                result.dates = [""]
            }
        }
        if let hit = times.first {
            let part = group(hit, 1)
            let minutes = group(hit, 3)
            let quarter = !group(hit, 6).isEmpty
            var hour = number(group(hit, 2)) ?? -1
            var minute = !group(hit, 5).isEmpty ? 30 : minutes.isEmpty ? 0 : number(minutes) ?? -1
            if quarter {
                minute = ([1, 3].contains(minute) && group(hit, 4).isEmpty && group(hit, 5).isEmpty && !group(hit).contains(":")) ? minute * 15 : -1
            }
            if ["下午", "傍晚", "晚上"].contains(part), (0..<12).contains(hour) { hour += 12 }
            if part == "中午", (0..<11).contains(hour) { hour += 12 }
            if part == "凌晨", hour == 12 { hour = 0 }
            if (0..<24).contains(hour), (0..<60).contains(minute) {
                let time = String(format: "%02d:%02d", hour, minute)
                if part.isEmpty && (1...12).contains(hour) {
                    result.times = [time] + (hour == 12 ? [] : [String(format: "%02d:%02d", hour + 12, minute)]) + [""]
                } else {
                    result.time = time
                }
                if dates.isEmpty {
                    let target = LocalDay.time(time, on: now) ?? now
                    if result.times.isEmpty {
                        result.dates = [LocalDay.key(target > now ? now : LocalDay.add(1, to: now)), ""]
                    } else {
                        result.dates = [LocalDay.key(now), LocalDay.key(LocalDay.add(1, to: now)), ""]
                    }
                }
                include(hit)
            } else {
                result.warnings.append("时间无效，请保留为空或按原文填写。")
                result.times = [""]
            }
        } else if dates.isEmpty {
            result.date = defaultDay
        }
        let none = matches(#"不提醒|无需提醒|不用提醒"#, input)
        if !none.isEmpty {
            result.explicitReminder = true
            for hit in none { include(hit) }
        } else {
            let alarms = matches(#"闹铃|闹钟"#, input)
            if !alarms.isEmpty { result.delivery = "alarm" }
            for hit in alarms { include(hit) }
            let offsets = matches(offsetPattern, input)
            let unsupported = matches(#"提前\s*[零〇一二两三四五六七八九十百半个\d.+-]+\s*(?:分钟|分|小时|钟头|天|刻钟|星期|周|季度|季|月|年|秒钟|秒|日)(?:\s*半|\s*[零〇一二两三四五六七八九十百半个\d.+-]+\s*(?:分钟|分|小时|钟头|天|刻钟|星期|周|季度|季|月|年|秒钟|秒|日))*"#, input)
            result.ambiguousReminder = unsupported.contains { candidate in
                !offsets.contains { $0.range == candidate.range && number(group($0, 1)) != nil }
            }
            for hit in offsets {
                guard let amount = number(group(hit, 1)), (0...99999).contains(amount) else { continue }
                let unit = group(hit, 2)
                result.offsets.append(amount * (unit == "天" ? 1440 : ["小时", "钟头"].contains(unit) ? 60 : 1))
                include(hit)
            }
            for hit in matches(#"准时\s*(?:提醒|通知)?|提醒我?|通知我?"#, input) {
                if !offsets.contains(where: { hit.range.location >= $0.range.location && hit.range.location <= NSMaxRange($0.range) + 3 }) {
                    result.offsets.append(0)
                }
                include(hit)
            }
            result.offsets = Set(result.offsets).sorted()
            result.explicitReminder = !result.offsets.isEmpty || result.ambiguousReminder
            if result.explicitReminder, dates.isEmpty, times.isEmpty { result.date = "" }
            if result.ambiguousReminder {
                result.offsets = []
                result.warnings.append("提醒时长无法解析。")
            }
        }
        for hit in matches(#"#([^\s#，。！？、,;；]+)"#, input) {
            let name = group(hit, 1)
            if availableTags.contains(name), !result.tags.contains(name) {
                result.tags.append(name)
                include(hit)
            }
        }
        if !result.blocking {
            let characters = NSMutableString(string: input)
            var dropped = IndexSet()
            for range in used { dropped.insert(integersIn: range.location..<NSMaxRange(range)) }
            for range in dropped.rangeView.reversed() {
                characters.deleteCharacters(in: NSRange(location: range.lowerBound, length: range.count))
            }
            let cleaned = (characters as String).trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "，。！？、,;；:：")))
            let title = cleaned.split(whereSeparator: \.isWhitespace).joined(separator: " ")
            if !title.isEmpty { result.title = title }
        }
        return result
    }

    private static func matches(_ expression: String, _ input: String) -> [NSTextCheckingResult] {
        (try? NSRegularExpression(pattern: expression))?.matches(in: input, range: NSRange(input.startIndex..., in: input)) ?? []
    }

    private static func parseDate(_ value: String, now: Date) -> String? {
        let relative = ["今天": 0, "今日": 0, "明天": 1, "明日": 1, "后天": 2, "大后天": 3]
        if let offset = relative[value] { return LocalDay.key(LocalDay.add(offset, to: now)) }
        let calendar = LocalDay.calendar
        if value.contains("周") || value.contains("星期"), let end = value.last {
            let weekdays = Array("一二三四五六日")
            let index = weekdays.firstIndex(of: end) ?? 6
            let start = calendar.dateInterval(of: .weekOfYear, for: now)?.start ?? now
            var next = LocalDay.add(index, to: start)
            if value.hasPrefix("下") || (!value.hasPrefix("本") && LocalDay.key(next) < LocalDay.key(now)) {
                next = LocalDay.add(7, to: next)
            }
            return LocalDay.key(next)
        }
        guard let date = matches(absoluteDate, value).first else { return nil }
        let ns = value as NSString
        func component(_ i: Int) -> Int? {
            let range = date.range(at: i)
            return range.location == NSNotFound ? nil : Int(ns.substring(with: range))
        }
        let key = String(format: "%04d-%02d-%02d", component(1) ?? calendar.component(.year, from: now), component(2) ?? 0, component(3) ?? 0)
        return LocalDay.date(key) == nil ? nil : key
    }

    private static func number(_ value: String) -> Int? {
        if let number = Int(value) { return number }
        let digits: [Character: Int] = ["零": 0, "〇": 0, "一": 1, "二": 2, "两": 2, "三": 3, "四": 4, "五": 5, "六": 6, "七": 7, "八": 8, "九": 9]
        let units: [(Character, Int)] = [("百", 100), ("十", 10)]
        for (unit, multiplier) in units where value.contains(unit) {
            let halves = value.split(separator: unit, omittingEmptySubsequences: false)
            guard halves.count == 2,
                  let high = halves[0].isEmpty ? 1 : halves[0].first.flatMap({ digits[$0] }),
                  let low = halves[1].isEmpty ? 0 : number(String(halves[1])) else { return nil }
            return high * multiplier + low
        }
        guard !value.isEmpty, value.count <= 8 else { return nil }
        var result = 0
        for symbol in value {
            guard let digit = digits[symbol] else { return nil }
            result = result * 10 + digit
        }
        return result
    }
}
