import Foundation

// MARK: - 1. 枚举与基础数据模型

enum TriggerMode: String, Codable, CaseIterable, Identifiable {
    case shortcut = "shortcut"
    case smart = "smart"
    case checkin = "checkin"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .shortcut: return "快捷键"
        case .smart: return "智能"
        case .checkin: return "打卡"
        }
    }

    var summary: String {
        switch self {
        case .shortcut: return "仅执行当前方案"
        case .smart: return "窗口期打卡，期外快捷键"
        case .checkin: return "仅写入记录"
        }
    }

    init(from decoder: Decoder) throws {
        let raw = (try? decoder.singleValueContainer().decode(String.self)) ?? "smart"
        switch raw {
        case "shortcut", "boss":
            self = .shortcut
        case "checkin":
            self = .checkin
        case "smart", "both":
            self = .smart
        default:
            self = .smart
        }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(rawValue)
    }
}

enum RepeatCycle: String, Codable, CaseIterable, Identifiable {
    case daily = "daily"
    case weekdays = "weekdays"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .daily: return "每天"
        case .weekdays: return "工作日"
        }
    }
}

enum NoteStorageMode: String, Codable, CaseIterable, Identifiable {
    case daily = "daily"
    case single = "single"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .daily: return "按日文件"
        case .single: return "单一文件"
        }
    }
}

enum FeedbackLevel: String, Codable {
    case info
    case success
    case warning
    case error
}

struct FeedbackMessage: Identifiable, Equatable {
    let id: UUID
    let level: FeedbackLevel
    let text: String
    let detail: String?

    init(id: UUID = UUID(), level: FeedbackLevel, text: String, detail: String? = nil) {
        self.id = id
        self.level = level
        self.text = text
        self.detail = detail
    }
}

struct ConfigValidationResult: Codable, Equatable {
    let valid: Bool
    let errors: [String]
    let warnings: [String]
}

struct CheckinRule: Identifiable, Codable, Equatable {
    var id: UUID = UUID()
    var name: String
    var startMinute: Int
    var endMinute: Int
    var cycle: RepeatCycle
    var enabled: Bool
    var defaultNote: String

    var windowText: String {
        "\(TimeHelper.formatMinute(startMinute))–\(TimeHelper.formatMinute(endMinute))"
    }
}

struct TriggerLogItem: Identifiable, Codable, Equatable {
    var id: UUID = UUID()
    var timestamp: Date
    var kind: String
    var summary: String
}

struct ActionProfile: Identifiable, Codable, Equatable {
    var id: UUID = UUID()
    var name: String
    var muteAudio: Bool = false
    var hideBlacklistApps: Bool = false
    var activateWhitelistApp: Bool = false
    var lockScreen: Bool = false
    var sleepDisplay: Bool = false
    var shortcutName: String = ""
    var shellCommand: String = ""

    var hasAnyAction: Bool {
        lockScreen
            || sleepDisplay
            || muteAudio
            || hideBlacklistApps
            || activateWhitelistApp
            || !shortcutName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            || !shellCommand.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var enabledActionSummary: String {
        var parts: [String] = []
        if lockScreen { parts.append("立即锁屏") }
        else if sleepDisplay { parts.append("仅息屏") }
        if muteAudio { parts.append("静音") }
        if hideBlacklistApps { parts.append("隐藏应用") }
        if activateWhitelistApp { parts.append("置顶应用") }
        let sc = shortcutName.trimmingCharacters(in: .whitespacesAndNewlines)
        if !sc.isEmpty { parts.append("指令:\(sc)") }
        let cmd = shellCommand.trimmingCharacters(in: .whitespacesAndNewlines)
        if !cmd.isEmpty { parts.append("Shell") }
        return parts.isEmpty ? "未启用动作" : parts.joined(separator: " · ")
    }

    static func defaultProfiles() -> [ActionProfile] {
        [
            ActionProfile(name: "仅锁屏", lockScreen: true),
            ActionProfile(name: "静音隐藏", muteAudio: true, hideBlacklistApps: true),
            ActionProfile(name: "办公切换", muteAudio: true, hideBlacklistApps: true, activateWhitelistApp: true)
        ]
    }
}

struct AppConfig: Codable, Equatable {
    var schemaVersion: Int = 2

    // 设备与触发
    var boundPeripheralId: String? = nil
    var boundName: String = "GV_BT_WX"
    var rssiThreshold: Int = -85
    var cooldownSeconds: Int = 40
    var monitoringEnabled: Bool = true
    var checkinSoundEnabled: Bool = true

    // 路由
    var mode: TriggerMode = .smart

    // 动作方案（兼容旧字段）
    var muteAudio: Bool = true
    var hideBlacklistApps: Bool = true
    var activateWhitelistApp: Bool = true
    var lockScreen: Bool = false
    var blacklistBundleIds: [String] = []
    var whitelistBundleId: String? = nil
    var actionProfiles: [ActionProfile] = ActionProfile.defaultProfiles()
    var activeActionProfileId: UUID? = nil

    // 打卡笔记
    var noteMode: NoteStorageMode = .daily
    var noteDirectory: String = "~/Documents/ETC桌面开关"
    var singleFilePath: String = "~/Documents/ETC桌面开关/打卡记录.md"
    var anchorHeading: String = "## 打卡记录"
    var lineTemplate: String = "- [x] {TIME}｜{RULE}｜{NOTE}"

    // 规则与提醒
    var rules: [CheckinRule] = AppConfig.defaultRules()
    var missedNotifyEnabled: Bool = true
    var webhookURL: String = ""

    // 记录态与流水
    var completedByDate: [String: [String: String]] = [:]
    var recentLogs: [TriggerLogItem] = []

    var activeProfile: ActionProfile {
        if let id = activeActionProfileId, let found = actionProfiles.first(where: { $0.id == id }) {
            return found
        }
        return actionProfiles.first(where: { $0.name == "静音隐藏" })
            ?? actionProfiles.first
            ?? ActionProfile(
                name: "静音隐藏",
                muteAudio: muteAudio,
                hideBlacklistApps: hideBlacklistApps,
                activateWhitelistApp: activateWhitelistApp,
                lockScreen: lockScreen
            )
    }

    init() {
        if activeActionProfileId == nil {
            activeActionProfileId = actionProfiles.first(where: { $0.name == "仅锁屏" })?.id
                ?? actionProfiles.first?.id
        }
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        schemaVersion = try c.decodeIfPresent(Int.self, forKey: .schemaVersion) ?? 2

        boundPeripheralId = try c.decodeIfPresent(String.self, forKey: .boundPeripheralId)
        boundName = try c.decodeIfPresent(String.self, forKey: .boundName) ?? "GV_BT_WX"
        rssiThreshold = try c.decodeIfPresent(Int.self, forKey: .rssiThreshold) ?? -85
        cooldownSeconds = try c.decodeIfPresent(Int.self, forKey: .cooldownSeconds) ?? 40
        monitoringEnabled = try c.decodeIfPresent(Bool.self, forKey: .monitoringEnabled) ?? true
        checkinSoundEnabled = try c.decodeIfPresent(Bool.self, forKey: .checkinSoundEnabled) ?? true

        mode = try c.decodeIfPresent(TriggerMode.self, forKey: .mode) ?? .smart

        muteAudio = try c.decodeIfPresent(Bool.self, forKey: .muteAudio) ?? true
        hideBlacklistApps = try c.decodeIfPresent(Bool.self, forKey: .hideBlacklistApps) ?? true
        activateWhitelistApp = try c.decodeIfPresent(Bool.self, forKey: .activateWhitelistApp) ?? true
        lockScreen = try c.decodeIfPresent(Bool.self, forKey: .lockScreen) ?? false
        blacklistBundleIds = try c.decodeIfPresent([String].self, forKey: .blacklistBundleIds) ?? []
        whitelistBundleId = try c.decodeIfPresent(String.self, forKey: .whitelistBundleId)

        let decodedProfiles = try c.decodeIfPresent([ActionProfile].self, forKey: .actionProfiles)
        if let decodedProfiles = decodedProfiles, !decodedProfiles.isEmpty {
            actionProfiles = decodedProfiles
        } else {
            var defaults = ActionProfile.defaultProfiles()
            if let idx = defaults.firstIndex(where: { $0.name == "静音隐藏" }) {
                defaults[idx].muteAudio = muteAudio
                defaults[idx].hideBlacklistApps = hideBlacklistApps
                defaults[idx].activateWhitelistApp = activateWhitelistApp
                defaults[idx].lockScreen = lockScreen
            }
            actionProfiles = defaults
        }

        let decodedActiveId = try c.decodeIfPresent(UUID.self, forKey: .activeActionProfileId)
        if let decodedActiveId = decodedActiveId, actionProfiles.contains(where: { $0.id == decodedActiveId }) {
            activeActionProfileId = decodedActiveId
        } else {
            activeActionProfileId = actionProfiles.first(where: { $0.name == "仅锁屏" })?.id
                ?? actionProfiles.first?.id
        }

        noteMode = try c.decodeIfPresent(NoteStorageMode.self, forKey: .noteMode) ?? .daily
        noteDirectory = try c.decodeIfPresent(String.self, forKey: .noteDirectory) ?? "~/Documents/ETC桌面开关"
        singleFilePath = try c.decodeIfPresent(String.self, forKey: .singleFilePath) ?? "~/Documents/ETC桌面开关/打卡记录.md"
        anchorHeading = try c.decodeIfPresent(String.self, forKey: .anchorHeading) ?? "## 打卡记录"
        lineTemplate = try c.decodeIfPresent(String.self, forKey: .lineTemplate) ?? "- [x] {TIME}｜{RULE}｜{NOTE}"

        rules = try c.decodeIfPresent([CheckinRule].self, forKey: .rules) ?? AppConfig.defaultRules()
        missedNotifyEnabled = try c.decodeIfPresent(Bool.self, forKey: .missedNotifyEnabled) ?? true
        webhookURL = try c.decodeIfPresent(String.self, forKey: .webhookURL) ?? ""

        completedByDate = try c.decodeIfPresent([String: [String: String]].self, forKey: .completedByDate) ?? [:]
        recentLogs = try c.decodeIfPresent([TriggerLogItem].self, forKey: .recentLogs) ?? []
    }

    func validate() -> ConfigValidationResult {
        var errors: [String] = []
        var warnings: [String] = []

        if !(-95 ... -45).contains(rssiThreshold) {
            errors.append("rssiThreshold (\(rssiThreshold)) 超出允许范围 -95...-45")
        }
        if !(15 ... 120).contains(cooldownSeconds) {
            errors.append("cooldownSeconds (\(cooldownSeconds)) 超出允许范围 15...120")
        }
        if actionProfiles.isEmpty {
            errors.append("actionProfiles 不能为空")
        } else {
            if let activeId = activeActionProfileId, !actionProfiles.contains(where: { $0.id == activeId }) {
                errors.append("activeActionProfileId 未匹配任何已定义方案")
            }
            for profile in actionProfiles {
                let trimmed = profile.name.trimmingCharacters(in: .whitespacesAndNewlines)
                if trimmed.isEmpty {
                    errors.append("存在名称为空的动作方案 (id: \(profile.id.uuidString.suffix(6)))")
                }
                if !profile.hasAnyAction {
                    warnings.append("方案「\(trimmed.isEmpty ? "未命名" : trimmed)」未启用任何动作")
                }
                if profile.hideBlacklistApps && blacklistBundleIds.isEmpty {
                    warnings.append("方案「\(trimmed)」启用了隐藏应用，但隐藏名单为空")
                }
                if profile.activateWhitelistApp && (whitelistBundleId ?? "").isEmpty {
                    warnings.append("方案「\(trimmed)」启用了置顶应用，但未选择目标应用")
                }
            }
        }

        for rule in rules {
            let trimmed = rule.name.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty {
                errors.append("存在名称为空的打卡规则 (id: \(rule.id.uuidString.suffix(6)))")
            }
            if !(0 ... (23 * 60 + 59)).contains(rule.startMinute) || !(0 ... (23 * 60 + 59)).contains(rule.endMinute) {
                errors.append("规则「\(trimmed)」时间超出 00:00-23:59")
            }
            if rule.startMinute > rule.endMinute {
                errors.append("规则「\(trimmed)」开始时间晚于截止时间")
            }
        }

        let trimmedWebhook = webhookURL.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedWebhook.isEmpty {
            if let url = URL(string: trimmedWebhook), let scheme = url.scheme?.lowercased(), (scheme == "http" || scheme == "https"), url.host != nil {
                // valid
            } else {
                errors.append("webhookURL 不是有效的 http/https 地址")
            }
        }

        if (boundPeripheralId ?? "").isEmpty {
            warnings.append("尚未绑定 ETC 蓝牙设备")
        }

        return ConfigValidationResult(valid: errors.isEmpty, errors: errors, warnings: warnings)
    }

    static func defaultRules() -> [CheckinRule] {
        [
            CheckinRule(
                name: "早间打卡",
                startMinute: 8 * 60 + 30,
                endMinute: 9 * 60 + 30,
                cycle: .weekdays,
                enabled: true,
                defaultNote: "ETC开关"
            ),
            CheckinRule(
                name: "午间休息",
                startMinute: 12 * 60,
                endMinute: 12 * 60 + 30,
                cycle: .daily,
                enabled: true,
                defaultNote: "ETC开关"
            ),
            CheckinRule(
                name: "晚间提醒",
                startMinute: 21 * 60,
                endMinute: 21 * 60 + 30,
                cycle: .daily,
                enabled: true,
                defaultNote: "ETC开关"
            )
        ]
    }
}
