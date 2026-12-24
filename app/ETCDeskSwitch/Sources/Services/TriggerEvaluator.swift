import Foundation

struct TriggerResolution: Equatable {
    let runShortcut: Bool
    let runCheckin: Bool
    let matchedRule: CheckinRule?
}

enum TriggerEvaluator {
    static func shouldTrigger(
        deviceId: String,
        name: String,
        services: Set<String>,
        rssi: Int,
        now: Date,
        lastTrigger: Date?,
        config: AppConfig
    ) -> Bool {
        guard config.monitoringEnabled else { return false }
        guard let boundId = config.boundPeripheralId, !boundId.isEmpty else { return false }
        guard boundId.caseInsensitiveCompare(deviceId) == .orderedSame else { return false }
        guard rssi >= config.rssiThreshold else { return false }
        if let last = lastTrigger {
            guard now.timeIntervalSince(last) >= Double(config.cooldownSeconds) else { return false }
        }
        return true
    }

    static func resolveAction(
        config: AppConfig,
        now: Date,
        calendar: Calendar = .current
    ) -> TriggerResolution {
        let minute = TimeHelper.minuteOfDay(now, calendar: calendar)
        let todayKey = TimeHelper.dateKey(now, calendar: calendar)
        let doneMap = config.completedByDate[todayKey] ?? [:]

        let activeRules = config.rules.filter {
            TimeHelper.ruleAppliesToday($0, date: now, calendar: calendar)
        }
        let inWindowUndone = activeRules.first {
            minute >= $0.startMinute && minute <= $0.endMinute && doneMap[$0.id.uuidString] == nil
        }
        let inWindowAny = activeRules.first {
            minute >= $0.startMinute && minute <= $0.endMinute
        }
        let nextUndone = activeRules.first { doneMap[$0.id.uuidString] == nil }

        switch config.mode {
        case .shortcut:
            return TriggerResolution(runShortcut: true, runCheckin: false, matchedRule: nil)
        case .checkin:
            return TriggerResolution(runShortcut: false, runCheckin: true, matchedRule: inWindowUndone ?? nextUndone ?? inWindowAny)
        case .smart:
            if let hit = inWindowUndone ?? inWindowAny {
                return TriggerResolution(runShortcut: false, runCheckin: true, matchedRule: hit)
            }
            return TriggerResolution(runShortcut: true, runCheckin: false, matchedRule: nil)
        }
    }

    static func findMissedRules(
        config: AppConfig,
        now: Date,
        notifiedToday: Set<String>,
        snoozedUntil: [String: Date],
        calendar: Calendar = .current
    ) -> [CheckinRule] {
        guard config.missedNotifyEnabled else { return [] }
        let minute = TimeHelper.minuteOfDay(now, calendar: calendar)
        let todayKey = TimeHelper.dateKey(now, calendar: calendar)
        let doneMap = config.completedByDate[todayKey] ?? [:]

        return config.rules.filter { rule in
            guard TimeHelper.ruleAppliesToday(rule, date: now, calendar: calendar) else { return false }
            let key = rule.id.uuidString
            guard doneMap[key] == nil else { return false }
            guard minute > rule.endMinute else { return false }
            if notifiedToday.contains(key) { return false }
            if let snooze = snoozedUntil[key], now < snooze { return false }
            return true
        }
    }
}
