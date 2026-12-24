import Foundation

enum TimeHelper {
    static func formatMinute(_ total: Int) -> String {
        let clamped = max(0, min(23 * 60 + 59, total))
        return String(format: "%02d:%02d", clamped / 60, clamped % 60)
    }

    static func dateKey(_ date: Date, calendar: Calendar = .current) -> String {
        let comps = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", comps.year ?? 0, comps.month ?? 0, comps.day ?? 0)
    }

    static func timeHM(_ date: Date, calendar: Calendar = .current) -> String {
        let comps = calendar.dateComponents([.hour, .minute], from: date)
        return String(format: "%02d:%02d", comps.hour ?? 0, comps.minute ?? 0)
    }

    static func timeHMS(_ date: Date, calendar: Calendar = .current) -> String {
        let comps = calendar.dateComponents([.hour, .minute, .second], from: date)
        return String(format: "%02d:%02d:%02d", comps.hour ?? 0, comps.minute ?? 0, comps.second ?? 0)
    }

    static func minuteOfDay(_ date: Date, calendar: Calendar = .current) -> Int {
        let comps = calendar.dateComponents([.hour, .minute], from: date)
        return (comps.hour ?? 0) * 60 + (comps.minute ?? 0)
    }

    static func isWeekday(_ date: Date, calendar: Calendar = .current) -> Bool {
        let wd = calendar.component(.weekday, from: date)
        return wd >= 2 && wd <= 6
    }

    static func dateFromMinute(_ minute: Int, calendar: Calendar = .current) -> Date {
        let now = Date()
        var comps = calendar.dateComponents([.year, .month, .day], from: now)
        comps.hour = max(0, min(23, minute / 60))
        comps.minute = max(0, min(59, minute % 60))
        comps.second = 0
        return calendar.date(from: comps) ?? now
    }

    static func ruleAppliesToday(_ rule: CheckinRule, date: Date, calendar: Calendar = .current) -> Bool {
        guard rule.enabled else { return false }
        switch rule.cycle {
        case .daily: return true
        case .weekdays: return isWeekday(date, calendar: calendar)
        }
    }
}
