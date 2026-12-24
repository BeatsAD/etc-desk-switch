import AppKit
import Foundation
import SwiftUI

struct CLIEnvelope<T: Encodable>: Encodable {
    let ok: Bool
    let command: String
    let data: T
    let durationMs: Int
}

struct CLIErrorPayload: Encodable {
    let message: String
}

enum CLIHandler {
    static let knownCommands: Set<String> = [
        "--help", "-h", "help",
        "--self-test", "--ui-test",
        "status", "schema", "doctor", "config", "profile",
        "mode", "trigger", "checkin", "logs", "render-preview"
    ]

    static func shouldHandle(arguments: [String]) -> Bool {
        guard arguments.count >= 2 else { return false }
        let first = arguments[1]
        if first.hasPrefix("-psn_") { return false }
        return knownCommands.contains(first)
    }

    static func run(arguments: [String]) -> Int32 {
        let start = CFAbsoluteTimeGetCurrent()
        let args = Array(arguments.dropFirst())
        let useJSON = args.contains("--json")
        let filtered = args.filter { $0 != "--json" }
        guard let cmd = filtered.first else { return 0 }

        func elapsedMs() -> Int {
            max(0, Int(((CFAbsoluteTimeGetCurrent() - start) * 1000.0).rounded()))
        }

        func emitJSON<T: Encodable>(ok: Bool, command: String, data: T) {
            let env = CLIEnvelope(ok: ok, command: command, data: data, durationMs: elapsedMs())
            let enc = JSONEncoder()
            enc.outputFormatting = [.prettyPrinted, .sortedKeys]
            enc.dateEncodingStrategy = .iso8601
            if let d = try? enc.encode(env), let s = String(data: d, encoding: .utf8) {
                print(s)
            }
        }

        func emitError(_ command: String, message: String, exitCode: Int32 = 1) -> Int32 {
            if useJSON {
                emitJSON(ok: false, command: command, data: CLIErrorPayload(message: message))
            } else {
                FileHandle.standardError.write("错误：\(message)\n".data(using: .utf8)!)
            }
            return exitCode
        }

        func flagValue(_ name: String) -> String? {
            if let idx = filtered.firstIndex(of: name), idx + 1 < filtered.count {
                return filtered[idx + 1]
            }
            return nil
        }

        switch cmd {
        case "--help", "-h", "help":
            let usage = [
                "用法: ETCDeskSwitch <command> [options] [--json]",
                "命令:",
                "  status                                    查看设备、模式、方案与今日打卡状态",
                "  schema                                    输出配置与 CLI 契约定义",
                "  doctor                                    运行本机环境与配置健康检查",
                "  config validate [--file <path>]           校验配置文件合法性",
                "  profile list                              列出所有动作方案",
                "  profile use <name-or-id>                  切换当前动作方案并热同步 GUI",
                "  mode set <shortcut|smart|checkin>         切换触发路由模式并热同步 GUI",
                "  trigger [--profile <name>] [--dry-run]    执行或干跑指定动作方案",
                "  checkin status                            查看今日打卡规则与完成状态",
                "  checkin add [--rule <name>] [--note <t>]  追加一条打卡记录并热同步 GUI",
                "  logs [--limit <N>]                        查看最近触发日志",
                "  render-preview <dir> [--appearance dark|light]  导出离屏界面快照 PNG",
                "  --self-test                               运行离线逻辑自测",
                "  --ui-test                                 运行 SwiftUI 与悬浮提示构造自测"
            ]
            if useJSON {
                emitJSON(ok: true, command: "help", data: ["usage": usage])
            } else {
                print(usage.joined(separator: "\n"))
            }
            return 0

        case "--self-test":
            do {
                let summary = try runSelfTest()
                if useJSON {
                    emitJSON(ok: true, command: "self-test", data: summary)
                } else {
                    print("PASS self-test: \(summary["checks"] ?? "") (\(summary["scannedApps"] ?? "") apps)")
                }
                return 0
            } catch {
                return emitError("self-test", message: error.localizedDescription)
            }

        case "--ui-test":
            do {
                let summary = try runUiTest()
                if useJSON {
                    emitJSON(ok: true, command: "ui-test", data: summary)
                } else {
                    print("PASS ui-test: \(summary["components"] ?? "")")
                }
                return 0
            } catch {
                return emitError("ui-test", message: error.localizedDescription)
            }

        case "status":
            let cfg = ConfigStore.load()
            let now = Date()
            let todayKey = TimeHelper.dateKey(now)
            let doneMap = cfg.completedByDate[todayKey] ?? [:]
            let activeRules = cfg.rules.filter { $0.enabled }
            let missed = TriggerEvaluator.findMissedRules(config: cfg, now: now, notifiedToday: [], snoozedUntil: [:])

            struct RuleStatus: Encodable {
                let name: String
                let window: String
                let doneAt: String?
                let missed: Bool
            }
            struct StatusPayload: Encodable {
                let schemaVersion: Int
                let boundName: String
                let boundIdSuffix: String?
                let monitoringEnabled: Bool
                let mode: String
                let activeProfile: String
                let activeProfileSummary: String
                let rssiThreshold: Int
                let cooldownSeconds: Int
                let todayDate: String
                let todayCompleted: Int
                let todayTotal: Int
                let missedCount: Int
                let rules: [RuleStatus]
                let recentLogs: [TriggerLogItem]
                let configPath: String
                let noteFilePath: String
            }

            let ruleStatuses = activeRules.map { r in
                RuleStatus(
                    name: r.name,
                    window: r.windowText,
                    doneAt: doneMap[r.id.uuidString],
                    missed: missed.contains(where: { $0.id == r.id })
                )
            }
            let payload = StatusPayload(
                schemaVersion: cfg.schemaVersion,
                boundName: cfg.boundName,
                boundIdSuffix: cfg.boundPeripheralId.map { String($0.suffix(8)) },
                monitoringEnabled: cfg.monitoringEnabled,
                mode: cfg.mode.rawValue,
                activeProfile: cfg.activeProfile.name,
                activeProfileSummary: cfg.activeProfile.enabledActionSummary,
                rssiThreshold: cfg.rssiThreshold,
                cooldownSeconds: cfg.cooldownSeconds,
                todayDate: todayKey,
                todayCompleted: ruleStatuses.filter { $0.doneAt != nil }.count,
                todayTotal: ruleStatuses.count,
                missedCount: missed.count,
                rules: ruleStatuses,
                recentLogs: Array(cfg.recentLogs.prefix(5)),
                configPath: ConfigStore.configURL.path,
                noteFilePath: NoteStore.resolveFileURL(config: cfg, date: now).path
            )
            if useJSON {
                emitJSON(ok: true, command: "status", data: payload)
            } else {
                print("设备: \(payload.boundName) (\(payload.boundIdSuffix ?? "未绑定")) · 监听: \(payload.monitoringEnabled ? "开启" : "暂停")")
                print("模式: \(cfg.mode.title) · 方案: \(payload.activeProfile) [\(payload.activeProfileSummary)]")
                print("今日打卡: \(payload.todayCompleted)/\(payload.todayTotal) · 漏卡: \(payload.missedCount)")
                print("记录文件: \(payload.noteFilePath)")
            }
            return 0

        case "schema":
            struct FieldSpec: Encodable {
                let name: String
                let type: String
                let constraint: String
            }
            struct SchemaPayload: Encodable {
                let schemaVersion: Int
                let configPath: String
                let notificationName: String
                let modes: [String]
                let noteModes: [String]
                let templateVariables: [String]
                let fields: [FieldSpec]
                let commands: [String]
            }
            let payload = SchemaPayload(
                schemaVersion: 2,
                configPath: ConfigStore.configURL.path,
                notificationName: ConfigStore.configDidChangeNotification.rawValue,
                modes: TriggerMode.allCases.map { $0.rawValue },
                noteModes: NoteStorageMode.allCases.map { $0.rawValue },
                templateVariables: ["{DATE}", "{TIME}", "{RULE}", "{MODE}", "{RSSI}", "{NOTE}"],
                fields: [
                    FieldSpec(name: "rssiThreshold", type: "Int", constraint: "-95...-45"),
                    FieldSpec(name: "cooldownSeconds", type: "Int", constraint: "15...120"),
                    FieldSpec(name: "mode", type: "TriggerMode", constraint: "shortcut|smart|checkin"),
                    FieldSpec(name: "actionProfiles", type: "[ActionProfile]", constraint: "非空"),
                    FieldSpec(name: "rules", type: "[CheckinRule]", constraint: "startMinute <= endMinute"),
                    FieldSpec(name: "webhookURL", type: "String", constraint: "空或 http/https URL")
                ],
                commands: [
                    "status", "schema", "doctor", "config validate",
                    "profile list", "profile use <name-or-id>",
                    "mode set <shortcut|smart|checkin>",
                    "trigger [--profile <name>] [--dry-run]",
                    "checkin status", "checkin add [--rule <name>] [--note <text>]",
                    "logs [--limit <N>]", "render-preview <dir> [--appearance dark|light]"
                ]
            )
            if useJSON {
                emitJSON(ok: true, command: "schema", data: payload)
            } else {
                print("Schema v\(payload.schemaVersion) · 配置文件: \(payload.configPath)")
                print("命令: \(payload.commands.joined(separator: ", "))")
            }
            return 0

        case "doctor":
            struct CheckItem: Encodable {
                let name: String
                let ok: Bool
                let detail: String
            }
            struct DoctorPayload: Encodable {
                let healthy: Bool
                let checks: [CheckItem]
            }

            var checks: [CheckItem] = []
            let cfgURL = ConfigStore.configURL
            var loadedCfg = AppConfig()
            if FileManager.default.fileExists(atPath: cfgURL.path) {
                do {
                    loadedCfg = try ConfigStore.loadStrict(from: cfgURL)
                    checks.append(CheckItem(name: "config_readable", ok: true, detail: cfgURL.path))
                } catch {
                    checks.append(CheckItem(name: "config_readable", ok: false, detail: error.localizedDescription))
                }
            } else {
                checks.append(CheckItem(name: "config_readable", ok: true, detail: "尚无配置文件，将使用默认值"))
            }

            let val = loadedCfg.validate()
            checks.append(CheckItem(
                name: "config_validation",
                ok: val.valid,
                detail: val.valid ? (val.warnings.isEmpty ? "校验通过" : "警告: \(val.warnings.joined(separator: "；"))") : val.errors.joined(separator: "；")
            ))

            let noteDir = NoteStore.resolveFileURL(config: loadedCfg).deletingLastPathComponent()
            let fm = FileManager.default
            var isDir: ObjCBool = false
            let dirReady: Bool
            if fm.fileExists(atPath: noteDir.path, isDirectory: &isDir) {
                dirReady = isDir.boolValue && fm.isWritableFile(atPath: noteDir.path)
            } else {
                let parent = noteDir.deletingLastPathComponent()
                dirReady = fm.isWritableFile(atPath: parent.path)
            }
            checks.append(CheckItem(name: "note_directory_writable", ok: dirReady, detail: noteDir.path))

            let lockOk = SystemController.isLockScreenAPIAvailable()
            checks.append(CheckItem(name: "lock_screen_api", ok: lockOk, detail: lockOk ? "SACLockScreenImmediate 可用" : "不可用，将回退 pmset"))

            let audioOk = CoreAudioVolumeControl.hasDefaultOutputDevice()
            let audioDetail: String
            if let dev = CoreAudioVolumeControl.defaultOutputDevice() {
                audioDetail = CoreAudioVolumeControl.supportsMute(device: dev) ? "CoreAudio 原生静音可用" : "默认设备不支持 Mute，将回退 osascript"
            } else {
                audioDetail = "未检测到默认音频输出设备"
            }
            checks.append(CheckItem(name: "coreaudio_output", ok: audioOk, detail: audioDetail))

            let apps = InstalledAppScanner.scan()
            checks.append(CheckItem(name: "app_scanner", ok: !apps.isEmpty, detail: "已扫描 \(apps.count) 个本机应用"))

            let running = NSRunningApplication.runningApplications(withBundleIdentifier: "local.etc.obu.deskswitch")
            checks.append(CheckItem(name: "gui_running", ok: true, detail: running.isEmpty ? "GUI 未运行" : "运行中 (PID \(running.map { String($0.processIdentifier) }.joined(separator: ",")))"))

            let allHealthy = checks.allSatisfy { $0.ok }
            let payload = DoctorPayload(healthy: allHealthy, checks: checks)
            if useJSON {
                emitJSON(ok: allHealthy, command: "doctor", data: payload)
            } else {
                for item in checks {
                    print("[\(item.ok ? "OK" : "FAIL")] \(item.name): \(item.detail)")
                }
            }
            return allHealthy ? 0 : 1

        case "config":
            guard filtered.count >= 2, filtered[1] == "validate" else {
                return emitError("config", message: "请使用: config validate [--file <path>]", exitCode: 2)
            }
            let targetURL = flagValue("--file").map { URL(fileURLWithPath: NoteStore.expandPath($0)) } ?? ConfigStore.configURL
            do {
                let cfg = try ConfigStore.loadStrict(from: targetURL)
                let result = cfg.validate()
                if useJSON {
                    emitJSON(ok: result.valid, command: "config validate", data: result)
                } else {
                    print(result.valid ? "配置合法" : "配置存在错误")
                    for e in result.errors { print("  ERROR: \(e)") }
                    for w in result.warnings { print("  WARN: \(w)") }
                }
                return result.valid ? 0 : 1
            } catch {
                return emitError("config validate", message: error.localizedDescription)
            }

        case "profile":
            guard filtered.count >= 2 else {
                return emitError("profile", message: "请使用: profile list | profile use <name-or-id>", exitCode: 2)
            }
            var cfg = ConfigStore.load()
            if filtered[1] == "list" {
                struct ProfileItem: Encodable {
                    let id: String
                    let name: String
                    let active: Bool
                    let summary: String
                }
                let items = cfg.actionProfiles.map {
                    ProfileItem(id: $0.id.uuidString, name: $0.name, active: $0.id == cfg.activeProfile.id, summary: $0.enabledActionSummary)
                }
                if useJSON {
                    emitJSON(ok: true, command: "profile list", data: items)
                } else {
                    for p in items {
                        print("\(p.active ? "*" : " ") \(p.name)  [\(p.summary)]")
                    }
                }
                return 0
            } else if filtered[1] == "use", filtered.count >= 3 {
                let query = filtered[2]
                guard let found = cfg.actionProfiles.first(where: {
                    $0.name == query || $0.id.uuidString.caseInsensitiveCompare(query) == .orderedSame
                }) else {
                    return emitError("profile use", message: "未找到方案：\(query)")
                }
                cfg.activeActionProfileId = found.id
                ConfigStore.saveSync(cfg, notifyObservers: true)
                if useJSON {
                    emitJSON(ok: true, command: "profile use", data: ["id": found.id.uuidString, "name": found.name, "summary": found.enabledActionSummary])
                } else {
                    print("已切换当前方案为：\(found.name)")
                }
                return 0
            }
            return emitError("profile", message: "无效子命令，请使用 list 或 use", exitCode: 2)

        case "mode":
            guard filtered.count >= 3, filtered[1] == "set" else {
                return emitError("mode set", message: "请使用: mode set <shortcut|smart|checkin>", exitCode: 2)
            }
            let rawMode = filtered[2]
            let newMode: TriggerMode
            switch rawMode {
            case "shortcut", "boss": newMode = .shortcut
            case "smart": newMode = .smart
            case "checkin": newMode = .checkin
            default:
                return emitError("mode set", message: "无效模式：\(rawMode)，请使用 shortcut|smart|checkin", exitCode: 2)
            }
            var cfg = ConfigStore.load()
            cfg.mode = newMode
            ConfigStore.saveSync(cfg, notifyObservers: true)
            if useJSON {
                emitJSON(ok: true, command: "mode set", data: ["mode": newMode.rawValue, "title": newMode.title, "summary": newMode.summary])
            } else {
                print("已切换模式为：\(newMode.title)（\(newMode.summary)）")
            }
            return 0

        case "trigger":
            let cfg = ConfigStore.load()
            let dryRun = filtered.contains("--dry-run")
            let profileQuery = flagValue("--profile")
            let targetProfile: ActionProfile
            if let q = profileQuery {
                guard let found = cfg.actionProfiles.first(where: {
                    $0.name == q || $0.id.uuidString.caseInsensitiveCompare(q) == .orderedSame
                }) else {
                    return emitError("trigger", message: "未找到方案：\(q)")
                }
                targetProfile = found
            } else {
                targetProfile = cfg.activeProfile
            }

            let controller = SystemController()
            let result = controller.runAction(
                profile: targetProfile,
                blacklist: cfg.blacklistBundleIds,
                whitelist: cfg.whitelistBundleId,
                dryRun: dryRun
            )
            if useJSON {
                emitJSON(ok: true, command: "trigger", data: result)
            } else {
                let tag = dryRun ? "[干跑]" : "[已执行]"
                print("\(tag) \(result.profileName): \(result.actions.joined(separator: " · ")) (\(result.durationMs) ms)")
            }
            return 0

        case "checkin":
            guard filtered.count >= 2 else {
                return emitError("checkin", message: "请使用: checkin status | checkin add [--rule <name>] [--note <text>]", exitCode: 2)
            }
            var cfg = ConfigStore.load()
            let now = Date()
            let todayKey = TimeHelper.dateKey(now)
            if filtered[1] == "status" {
                let doneMap = cfg.completedByDate[todayKey] ?? [:]
                struct Item: Encodable { let name: String; let window: String; let enabled: Bool; let doneAt: String? }
                let items = cfg.rules.map { Item(name: $0.name, window: $0.windowText, enabled: $0.enabled, doneAt: doneMap[$0.id.uuidString]) }
                if useJSON {
                    emitJSON(ok: true, command: "checkin status", data: items)
                } else {
                    for i in items {
                        print("\(i.doneAt != nil ? "✓" : "○") \(i.name) \(i.window) \(i.doneAt ?? "")")
                    }
                }
                return 0
            } else if filtered[1] == "add" {
                let ruleNameQuery = flagValue("--rule")
                let noteText = flagValue("--note") ?? "CLI打卡"
                let doneMap = cfg.completedByDate[todayKey] ?? [:]
                let matchedRule: CheckinRule?
                if let q = ruleNameQuery {
                    matchedRule = cfg.rules.first { $0.name == q }
                } else {
                    matchedRule = cfg.rules.first { TimeHelper.ruleAppliesToday($0, date: now) && doneMap[$0.id.uuidString] == nil }
                }
                let finalRuleName = matchedRule?.name ?? ruleNameQuery ?? "自定义打卡"
                if let r = matchedRule {
                    var dayMap = cfg.completedByDate[todayKey] ?? [:]
                    dayMap[r.id.uuidString] = TimeHelper.timeHM(now)
                    cfg.completedByDate[todayKey] = dayMap
                }
                do {
                    let appended = try NoteStore.appendEntry(config: cfg, date: now, ruleName: finalRuleName, rssi: nil, note: noteText)
                    cfg.recentLogs.insert(TriggerLogItem(timestamp: now, kind: "打卡", summary: "\(finalRuleName) → \(appended.url.lastPathComponent)"), at: 0)
                    if cfg.recentLogs.count > 20 { cfg.recentLogs = Array(cfg.recentLogs.prefix(20)) }
                    ConfigStore.saveSync(cfg, notifyObservers: true)
                    if useJSON {
                        emitJSON(ok: true, command: "checkin add", data: ["rule": finalRuleName, "file": appended.url.path, "line": appended.line])
                    } else {
                        print("已打卡：\(finalRuleName) → \(appended.url.path)")
                    }
                    return 0
                } catch {
                    return emitError("checkin add", message: error.localizedDescription)
                }
            }
            return emitError("checkin", message: "无效子命令，请使用 status 或 add", exitCode: 2)

        case "logs":
            let limit = flagValue("--limit").flatMap(Int.init).map { max(1, min(20, $0)) } ?? 10
            let cfg = ConfigStore.load()
            let items = Array(cfg.recentLogs.prefix(limit))
            if useJSON {
                emitJSON(ok: true, command: "logs", data: items)
            } else {
                for item in items {
                    print("\(TimeHelper.timeHMS(item.timestamp)) [\(item.kind)] \(item.summary)")
                }
            }
            return 0

        case "render-preview":
            guard filtered.count >= 2 else {
                return emitError("render-preview", message: "请使用: render-preview <output-dir> [--appearance dark|light]", exitCode: 2)
            }
            let outDir = URL(fileURLWithPath: NoteStore.expandPath(filtered[1]), isDirectory: true)
            let appearanceName = flagValue("--appearance") ?? "dark"
            do {
                let files = try renderPreviews(to: outDir, appearance: appearanceName)
                if useJSON {
                    struct PreviewPayload: Encodable {
                        let appearance: String
                        let files: [String]
                    }
                    emitJSON(ok: true, command: "render-preview", data: PreviewPayload(appearance: appearanceName, files: files))
                } else {
                    for f in files { print("RENDERED: \(f)") }
                }
                return 0
            } catch {
                return emitError("render-preview", message: error.localizedDescription)
            }

        default:
            return emitError(cmd, message: "未知命令：\(cmd)", exitCode: 2)
        }
    }

    // MARK: 离线自测

    private static func runSelfTest() throws -> [String: String] {
        let cal = Calendar.current
        var cfg = AppConfig()
        cfg.boundPeripheralId = "11111111-2222-3333-4444-555555555555"
        cfg.rssiThreshold = -75
        cfg.cooldownSeconds = 40

        let base = cal.date(from: DateComponents(year: 2026, month: 12, day: 23, hour: 9, minute: 0))!
        precondition(TriggerEvaluator.shouldTrigger(
            deviceId: cfg.boundPeripheralId!, name: "GV_BT_WX", services: ["FEE7"],
            rssi: -60, now: base, lastTrigger: nil, config: cfg
        ), "正常触发失败")
        precondition(TriggerEvaluator.shouldTrigger(
            deviceId: cfg.boundPeripheralId!, name: "", services: [],
            rssi: -60, now: base, lastTrigger: nil, config: cfg
        ), "首包无 name/services 触发失败")
        precondition(!TriggerEvaluator.shouldTrigger(
            deviceId: cfg.boundPeripheralId!, name: "GV_BT_WX", services: ["FEE7"],
            rssi: -82, now: base, lastTrigger: nil, config: cfg
        ), "RSSI 过滤失败")
        precondition(!TriggerEvaluator.shouldTrigger(
            deviceId: cfg.boundPeripheralId!, name: "GV_BT_WX", services: ["FEE7"],
            rssi: -60, now: base.addingTimeInterval(20), lastTrigger: base, config: cfg
        ), "冷却防抖失败")
        precondition(TriggerEvaluator.shouldTrigger(
            deviceId: cfg.boundPeripheralId!, name: "GV_BT_WX", services: ["FEE7"],
            rssi: -60, now: base.addingTimeInterval(45), lastTrigger: base, config: cfg
        ), "冷却结束恢复触发失败")

        cfg.mode = .smart
        let rIn = TriggerEvaluator.resolveAction(config: cfg, now: base, calendar: cal)
        precondition(!rIn.runShortcut && rIn.runCheckin && rIn.matchedRule?.name == "早间打卡")
        let outWin = cal.date(from: DateComponents(year: 2026, month: 12, day: 23, hour: 15, minute: 0))!
        let rOut = TriggerEvaluator.resolveAction(config: cfg, now: outWin, calendar: cal)
        precondition(rOut.runShortcut && !rOut.runCheckin)
        cfg.mode = .shortcut
        let rShortcut = TriggerEvaluator.resolveAction(config: cfg, now: base, calendar: cal)
        precondition(rShortcut.runShortcut && !rShortcut.runCheckin)
        cfg.mode = .smart

        let afterMorning = cal.date(from: DateComponents(year: 2026, month: 12, day: 23, hour: 9, minute: 45))!
        let missed = TriggerEvaluator.findMissedRules(config: cfg, now: afterMorning, notifiedToday: [], snoozedUntil: [:], calendar: cal)
        precondition(missed.count == 1 && missed[0].name == "早间打卡")

        let doc = "# 日记\n\n## 打卡记录\n- [x] 08:00:00｜起床\n\n## 其他\n内容\n"
        let inserted = NoteStore.insertLine(into: doc, anchor: "## 打卡记录", line: "- [x] 09:00:00｜早间打卡")
        precondition(inserted.contains("- [x] 08:00:00｜起床\n- [x] 09:00:00｜早间打卡\n\n## 其他"))

        let formatted = NoteStore.formatLine(template: "- [x] {TIME}｜{RULE}｜{RSSI}｜{NOTE}", date: base, ruleName: "早间", modeName: "智能", rssi: -55, note: "测试")
        precondition(formatted == "- [x] 09:00:00｜早间｜-55 dBm｜测试")

        // validate() 测试
        precondition(cfg.validate().valid, "默认配置应合法")
        var invalidCfg = cfg
        invalidCfg.rssiThreshold = -10
        invalidCfg.webhookURL = "ftp://invalid"
        let invRes = invalidCfg.validate()
        precondition(!invRes.valid && invRes.errors.count >= 2, "非法配置应被拦截")

        // JSON 往返与旧版迁移
        let tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent("etc-deskswitch-test-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }
        let tmpCfgURL = tmpDir.appendingPathComponent("config.json")
        ConfigStore.saveSync(cfg, to: tmpCfgURL)
        let loaded = try ConfigStore.loadStrict(from: tmpCfgURL)
        precondition(loaded.boundPeripheralId == cfg.boundPeripheralId && loaded.cooldownSeconds == 40)

        let legacyJSON = """
        {"boundPeripheralId":"AABBCCDD-0000-0000-0000-000000000001","boundName":"GV_BT_WX","mode":"both","lockScreen":true,"blacklistBundleIds":["com.tencent.xinWeChat"]}
        """.data(using: .utf8)!
        let legacyURL = tmpDir.appendingPathComponent("legacy.json")
        try legacyJSON.write(to: legacyURL)
        let migrated = try ConfigStore.loadStrict(from: legacyURL)
        precondition(migrated.boundPeripheralId == "AABBCCDD-0000-0000-0000-000000000001")
        precondition(migrated.mode == .smart, "旧版 both 应自动迁移为 smart")
        precondition(migrated.actionProfiles.contains(where: { $0.name == "静音隐藏" && $0.lockScreen }))
        precondition(migrated.actionProfiles.contains(where: { $0.name == "仅锁屏" && $0.lockScreen }))

        let legacyBossJSON = """
        {"mode":"boss"}
        """.data(using: .utf8)!
        let legacyBossURL = tmpDir.appendingPathComponent("legacy-boss.json")
        try legacyBossJSON.write(to: legacyBossURL)
        let migratedBoss = try ConfigStore.loadStrict(from: legacyBossURL)
        precondition(migratedBoss.mode == .shortcut, "旧版 boss 应自动迁移为 shortcut")

        // Dry-run 执行测试
        let sys = SystemController()
        let dryRes = sys.runAction(profile: ActionProfile(name: "测试锁屏", muteAudio: true, lockScreen: true), blacklist: [], whitelist: nil, dryRun: true)
        precondition(dryRes.dryRun && dryRes.actions.contains("锁屏") && dryRes.actions.contains("静音"))

        let apps = InstalledAppScanner.scan()
        precondition(!apps.isEmpty, "应至少扫描到一个本机应用")

        let _ = CoreAudioVolumeControl.hasDefaultOutputDevice()

        return [
            "checks": "trigger/cooldown/smart-mode/missed/markdown/validate/legacy-migration/dry-run/coreaudio/app-scan",
            "scannedApps": "\(apps.count)",
            "lockScreenAPI": SystemController.isLockScreenAPIAvailable() ? "available" : "fallback"
        ]
    }

    private static func runUiTest() throws -> [String: String] {
        let app = NSApplication.shared
        app.setActivationPolicy(.prohibited)
        let store = AppStore(enableServices: false)
        _ = NSHostingController(rootView: PopoverView(store: store)).view
        _ = NSHostingController(rootView: PreferencesView(store: store)).view
        _ = NSHostingController(rootView: RecordEditorView(store: store)).view
        _ = NSHostingController(rootView: InfoTip(text: "测试悬浮提示")).view
        let tipPanel = HoverTooltipController.shared.ensurePanelCreated()
        precondition(tipPanel.ignoresMouseEvents && tipPanel.level.rawValue > NSWindow.Level.popUpMenu.rawValue)
        let panel = KeyablePanel(
            contentRect: NSRect(x: 0, y: 0, width: DesignTokens.popoverWidth, height: 340),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        precondition(panel.canBecomeKey && !panel.canBecomeMain)
        return [
            "components": "PopoverView/PreferencesView/RecordEditorView/InfoTip/HoverTooltipController/KeyablePanel"
        ]
    }

    // MARK: 离屏视觉快照渲染

    private static func makePreviewStore() -> AppStore {
        var cfg = AppConfig()
        cfg.boundPeripheralId = "00000000-0000-4000-8000-000000000001"
        cfg.boundName = "GV_BT_WX"
        cfg.monitoringEnabled = true
        cfg.mode = .smart
        cfg.rssiThreshold = -85
        cfg.cooldownSeconds = 40
        cfg.activeActionProfileId = cfg.actionProfiles.first(where: { $0.name == "仅锁屏" })?.id
        cfg.blacklistBundleIds = ["com.apple.Safari", "com.apple.Music"]

        let now = Date()
        let todayKey = TimeHelper.dateKey(now)
        if cfg.rules.count >= 2 {
            cfg.completedByDate[todayKey] = [cfg.rules[1].id.uuidString: "12:08"]
        }
        cfg.recentLogs = [
            TriggerLogItem(timestamp: now.addingTimeInterval(-35), kind: "仅锁屏", summary: "锁屏 (1ms)"),
            TriggerLogItem(timestamp: now.addingTimeInterval(-320), kind: "打卡", summary: "午间休息 → \(todayKey).md"),
            TriggerLogItem(timestamp: now.addingTimeInterval(-1200), kind: "绑定", summary: "已绑定 GV_BT_WX")
        ]

        let store = AppStore(enableServices: false, initialConfig: cfg, persistChanges: false)
        store.bluetoothStateText = "已开启"
        store.lastRSSI = -68
        store.lastSignalDate = now.addingTimeInterval(-12)
        if let first = cfg.rules.first {
            store.missedRuleIds = [first.id.uuidString]
        }
        store.feedback = FeedbackMessage(level: .success, text: "已执行：仅锁屏", detail: "锁屏 · 1 ms")
        store.installedApps = Array(InstalledAppScanner.scan().prefix(12))
        return store
    }

    private static func renderPreviews(to outDir: URL, appearance: String) throws -> [String] {
        let app = NSApplication.shared
        app.setActivationPolicy(.prohibited)

        let fm = FileManager.default
        try fm.createDirectory(at: outDir, withIntermediateDirectories: true)

        let nsAppearance = NSAppearance(named: appearance == "light" ? .aqua : .darkAqua)
        let store = makePreviewStore()

        var rendered: [String] = []

        func capture<V: View>(_ view: V, name: String, width: CGFloat, height: CGFloat?) throws {
            let hosting = NSHostingView(rootView: view.environment(\.colorScheme, appearance == "light" ? .light : .dark))
            hosting.appearance = nsAppearance
            let targetHeight: CGFloat
            if let h = height {
                targetHeight = h
            } else {
                hosting.frame = NSRect(x: 0, y: 0, width: width, height: 600)
                hosting.layoutSubtreeIfNeeded()
                targetHeight = max(240, ceil(hosting.fittingSize.height))
            }
            let size = NSSize(width: width, height: targetHeight)
            let win = NSWindow(
                contentRect: NSRect(origin: NSPoint(x: -4000, y: -4000), size: size),
                styleMask: [.borderless],
                backing: .buffered,
                defer: false
            )
            win.appearance = nsAppearance
            win.isOpaque = true
            win.backgroundColor = (appearance == "light") ? NSColor.windowBackgroundColor : NSColor(white: 0.14, alpha: 1.0)
            hosting.frame = NSRect(origin: .zero, size: size)
            win.contentView = hosting
            win.orderBack(nil)
            RunLoop.main.run(until: Date().addingTimeInterval(0.08))
            hosting.layoutSubtreeIfNeeded()
            hosting.displayIfNeeded()

            guard let rep = hosting.bitmapImageRepForCachingDisplay(in: hosting.bounds) else {
                win.orderOut(nil)
                throw NSError(domain: "ETCPreview", code: 1, userInfo: [NSLocalizedDescriptionKey: "无法创建位图 \(name)"])
            }
            hosting.cacheDisplay(in: hosting.bounds, to: rep)
            guard let png = rep.representation(using: .png, properties: [:]) else {
                win.orderOut(nil)
                throw NSError(domain: "ETCPreview", code: 2, userInfo: [NSLocalizedDescriptionKey: "无法编码 PNG \(name)"])
            }
            let fileURL = outDir.appendingPathComponent("\(name).png")
            try png.write(to: fileURL)
            win.orderOut(nil)
            rendered.append(fileURL.path)
        }

        try capture(
            PopoverView(store: store)
                .background(appearance == "light" ? Color(white: 0.96) : Color(white: 0.16)),
            name: "popover",
            width: DesignTokens.popoverWidth,
            height: nil
        )
        let emptyStore = makePreviewStore()
        emptyStore.config.rules = []
        emptyStore.missedRuleIds = []
        emptyStore.feedback = nil
        emptyStore.config.mode = .shortcut
        try capture(
            PopoverView(store: emptyStore)
                .background(appearance == "light" ? Color(white: 0.96) : Color(white: 0.16)),
            name: "popover-empty",
            width: DesignTokens.popoverWidth,
            height: nil
        )
        try capture(PreferencesView(store: store, initialTab: .device), name: "settings-device", width: 680, height: 700)
        store.feedback = nil
        try capture(PreferencesView(store: store, initialTab: .shortcut), name: "settings-shortcut", width: 680, height: 700)
        try capture(PreferencesView(store: store, initialTab: .note), name: "settings-note", width: 680, height: 700)
        try capture(PreferencesView(store: store, initialTab: .reminder), name: "settings-reminder", width: 680, height: 700)
        try capture(RecordEditorView(store: store), name: "record-editor", width: 560, height: 420)

        return rendered
    }
}
