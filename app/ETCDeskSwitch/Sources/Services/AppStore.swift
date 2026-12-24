import AppKit
import CoreBluetooth
import Foundation
import os
import UserNotifications

struct DiscoveredCandidate: Identifiable, Equatable {
    let id: String
    var name: String
    var rssi: Int
    var services: Set<String>
    var lastSeen: Date
}

enum MenuBarIconState: Equatable {
    case listening
    case cooldown
    case missed
    case paused
}

enum DeviceConnectionState: Equatable {
    case listening
    case cooldown(Int)
    case paused
    case unbound
    case bluetoothUnavailable(String)

    var badgeText: String {
        switch self {
        case .listening: return "监听中"
        case .cooldown(let sec): return "冷却 \(sec)s"
        case .paused: return "已暂停"
        case .unbound: return "未绑定"
        case .bluetoothUnavailable(let reason): return reason
        }
    }
}

final class AppStore: NSObject, ObservableObject, CBCentralManagerDelegate, UNUserNotificationCenterDelegate {
    private static let logger = Logger(subsystem: "local.etc.obu.deskswitch", category: "store")

    @Published var config: AppConfig {
        didSet {
            if persistChanges && !suppressSaveOnConfigChange {
                configWriter.scheduleSave(config)
            }
            let statusRelevantChanged =
                oldValue.monitoringEnabled != config.monitoringEnabled
                || oldValue.boundPeripheralId != config.boundPeripheralId
                || oldValue.boundName != config.boundName
                || oldValue.mode != config.mode
                || oldValue.activeActionProfileId != config.activeActionProfileId
                || oldValue.completedByDate != config.completedByDate
                || oldValue.rules != config.rules
                || oldValue.recentLogs.count != config.recentLogs.count

            if statusRelevantChanged {
                refreshMissedBadge()
                onStatusChanged?()
            }
        }
    }

    @Published var installedApps: [InstalledAppInfo] = []
    @Published var isScanningForBind = false
    @Published var bindCandidates: [DiscoveredCandidate] = []
    @Published var bluetoothStateText: String = "未初始化"
    @Published var lastRSSI: Int? = nil
    @Published var lastSignalDate: Date? = nil
    @Published var cooldownRemaining: Int = 0
    @Published var isPrivacyActive: Bool = false
    @Published var missedRuleIds: Set<String> = []
    @Published var feedback: FeedbackMessage? = nil
    @Published var isRefreshingApps: Bool = false
    @Published var isTestingWebhook: Bool = false
    @Published var isRunningAction: Bool = false
    @Published var selectedPreferencesTab: PreferencesTab = .device

    var onStatusChanged: (() -> Void)?
    var onLayoutChanged: (() -> Void)?
    var onOpenPreferences: ((PreferencesTab) -> Void)?
    var onOpenRecordEditor: (() -> Void)?

    private var central: CBCentralManager?
    private let system = SystemController()
    private var lastTriggerDate: Date? = nil
    private var lastWeakSignalLogDate: Date? = nil
    private var wakeObservers: [NSObjectProtocol] = []
    private var distributedObservers: [NSObjectProtocol] = []
    private var cooldownTimer: Timer?
    private var scheduleTimer: Timer?
    private var feedbackDismissWorkItem: DispatchWorkItem?
    private var notifiedToday: Set<String> = []
    private var lastCheckDateKey: String = TimeHelper.dateKey(Date())
    private var snoozedUntil: [String: Date] = [:]
    private let isAppBundle: Bool
    private let senderToken = UUID().uuidString
    private lazy var configWriter = DebouncedConfigWriter(senderToken: senderToken)
    private var suppressSaveOnConfigChange = false
    private let servicesEnabled: Bool
    private let persistChanges: Bool

    var deviceState: DeviceConnectionState {
        if (config.boundPeripheralId ?? "").isEmpty { return .unbound }
        if !config.monitoringEnabled { return .paused }
        if cooldownRemaining > 0 { return .cooldown(cooldownRemaining) }
        if servicesEnabled && bluetoothStateText != "已开启" && bluetoothStateText != "未初始化" {
            return .bluetoothUnavailable("蓝牙\(bluetoothStateText)")
        }
        return .listening
    }

    var iconState: MenuBarIconState {
        if !missedRuleIds.isEmpty { return .missed }
        if cooldownRemaining > 0 { return .cooldown }
        if !config.monitoringEnabled || (config.boundPeripheralId ?? "").isEmpty { return .paused }
        return .listening
    }

    var todayActiveRules: [CheckinRule] {
        config.rules.filter { $0.enabled }
    }

    var todayCompletedCount: Int {
        let done = config.completedByDate[TimeHelper.dateKey(Date())] ?? [:]
        return todayActiveRules.filter { done[$0.id.uuidString] != nil }.count
    }

    init(enableServices: Bool = true, initialConfig: AppConfig? = nil, persistChanges: Bool? = nil) {
        self.servicesEnabled = enableServices
        self.persistChanges = persistChanges ?? enableServices
        self.config = initialConfig ?? ConfigStore.load()
        self.isAppBundle = Bundle.main.bundleURL.pathExtension == "app"
        super.init()
        refreshMissedBadge()
        if enableServices {
            refreshInstalledApps(userInitiated: false)
            setupNotifications()
            setupScheduler()
            setupWakeObservers()
            setupExternalConfigObserver()
            initBluetooth()
        }
    }

    deinit {
        cooldownTimer?.invalidate()
        scheduleTimer?.invalidate()
        feedbackDismissWorkItem?.cancel()
        let wsCenter = NSWorkspace.shared.notificationCenter
        for obs in wakeObservers { wsCenter.removeObserver(obs) }
        for dObs in distributedObservers {
            DistributedNotificationCenter.default().removeObserver(dObs)
        }
    }

    func flushConfig() {
        guard persistChanges else { return }
        configWriter.flush()
    }

    private func setupExternalConfigObserver() {
        let obs = DistributedNotificationCenter.default().addObserver(
            forName: ConfigStore.configDidChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] note in
            guard let self = self else { return }
            if let sender = note.object as? String, sender == self.senderToken { return }
            self.reloadConfigFromDisk()
        }
        distributedObservers.append(obs)
    }

    func reloadConfigFromDisk() {
        let reloaded = ConfigStore.load()
        suppressSaveOnConfigChange = true
        config = reloaded
        suppressSaveOnConfigChange = false
        updateScanState()
        refreshMissedBadge()
        onStatusChanged?()
        showFeedback("已同步外部配置更新", level: .info, duration: 2.2)
        Self.logger.info("Reloaded config from disk after external notification")
    }

    private func setupWakeObservers() {
        let wsCenter = NSWorkspace.shared.notificationCenter
        let scheduleRestart: () -> Void = { [weak self] in
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                self?.updateScanState()
            }
        }
        wakeObservers.append(wsCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { _ in
            scheduleRestart()
        })
        wakeObservers.append(wsCenter.addObserver(forName: NSWorkspace.screensDidWakeNotification, object: nil, queue: .main) { _ in
            scheduleRestart()
        })
        let unlockObs = DistributedNotificationCenter.default().addObserver(
            forName: Notification.Name("com.apple.screenIsUnlocked"),
            object: nil,
            queue: .main
        ) { _ in
            scheduleRestart()
        }
        distributedObservers.append(unlockObs)
    }

    func refreshInstalledApps(userInitiated: Bool = false) {
        if isRefreshingApps { return }
        isRefreshingApps = true
        let start = CFAbsoluteTimeGetCurrent()
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let apps = InstalledAppScanner.scan()
            AppIconCache.shared.prewarm(apps: apps)
            let elapsedMs = max(1, Int(((CFAbsoluteTimeGetCurrent() - start) * 1000.0).rounded()))
            DispatchQueue.main.async {
                guard let self = self else { return }
                self.installedApps = apps
                self.isRefreshingApps = false
                if userInitiated {
                    self.showFeedback("已刷新本机应用", level: .success, detail: "\(apps.count) 个 · \(elapsedMs) ms")
                }
            }
        }
    }

    func appName(for bundleId: String?) -> String {
        guard let bid = bundleId else { return "未选择" }
        return installedApps.first(where: { $0.bundleId == bid })?.name ?? bid
    }

    func initBluetooth() {
        if central == nil {
            central = CBCentralManager(delegate: self, queue: .main, options: [CBCentralManagerOptionShowPowerAlertKey: true])
        } else {
            updateScanState()
        }
    }

    func updateScanState() {
        guard let c = central, c.state == .poweredOn else { return }
        if c.isScanning { c.stopScan() }
        if isScanningForBind {
            c.scanForPeripherals(withServices: nil, options: [CBCentralManagerScanOptionAllowDuplicatesKey: true])
        } else if config.monitoringEnabled && !(config.boundPeripheralId ?? "").isEmpty {
            // 不使用硬件 service UUID 过滤，避免漏掉未将 FEE7 放入首包的 GV_BT_WX 广播帧
            c.scanForPeripherals(withServices: nil, options: [CBCentralManagerScanOptionAllowDuplicatesKey: true])
        }
    }

    func startBindScan() {
        bindCandidates.removeAll()
        isScanningForBind = true
        showFeedback("正在扫描附近蓝牙设备", level: .info, detail: "双击 ETC 侧键唤醒广播")
        if central == nil {
            initBluetooth()
        } else {
            updateScanState()
        }
    }

    func stopBindScan() {
        isScanningForBind = false
        updateScanState()
        showFeedback("已停止扫描", level: .info, duration: 1.6)
    }

    func bind(candidate: DiscoveredCandidate) {
        config.boundPeripheralId = candidate.id
        config.boundName = candidate.name.isEmpty ? "GV_BT_WX" : candidate.name
        lastRSSI = candidate.rssi
        lastSignalDate = Date()
        isScanningForBind = false
        updateScanState()
        appendLog(kind: "绑定", summary: "已绑定 \(config.boundName)")
        showFeedback("已绑定 \(config.boundName)", level: .success, detail: "\(candidate.rssi) dBm")
    }

    func unbind() {
        config.boundPeripheralId = nil
        lastRSSI = nil
        lastSignalDate = nil
        updateScanState()
        appendLog(kind: "解绑", summary: "已解除设备绑定")
        showFeedback("已解除设备绑定", level: .info)
    }

    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        switch central.state {
        case .poweredOn:
            bluetoothStateText = "已开启"
            updateScanState()
        case .unauthorized:
            bluetoothStateText = "未授权"
        case .poweredOff:
            bluetoothStateText = "已关闭"
        case .unsupported:
            bluetoothStateText = "不支持"
        default:
            bluetoothStateText = "初始化中"
        }
        onStatusChanged?()
    }

    func centralManager(_ central: CBCentralManager, didDiscover peripheral: CBPeripheral,
                        advertisementData ad: [String: Any], rssi RSSI: NSNumber) {
        let rssiVal = RSSI.intValue
        guard (-127 ... -1).contains(rssiVal) else { return }
        let name = (ad[CBAdvertisementDataLocalNameKey] as? String) ?? peripheral.name ?? ""
        var svcs = Set<String>()
        for key in [CBAdvertisementDataServiceUUIDsKey, CBAdvertisementDataOverflowServiceUUIDsKey] {
            for u in ad[key] as? [CBUUID] ?? [] { svcs.insert(u.uuidString.uppercased()) }
        }
        let devId = peripheral.identifier.uuidString

        if isScanningForBind {
            let isCandidate = name.uppercased().contains("GV_BT_WX") || svcs.contains("FEE7") || rssiVal >= -70
            if isCandidate {
                let item = DiscoveredCandidate(id: devId, name: name.isEmpty ? "(无名称)" : name, rssi: rssiVal, services: svcs, lastSeen: Date())
                if let idx = bindCandidates.firstIndex(where: { $0.id == devId }) {
                    bindCandidates[idx] = item
                } else {
                    bindCandidates.append(item)
                }
                bindCandidates.sort {
                    let aMatch = $0.name.uppercased().contains("GV_BT_WX") || $0.services.contains("FEE7")
                    let bMatch = $1.name.uppercased().contains("GV_BT_WX") || $1.services.contains("FEE7")
                    if aMatch != bMatch { return aMatch }
                    return $0.rssi > $1.rssi
                }
            }
        }

        if let boundId = config.boundPeripheralId, boundId.caseInsensitiveCompare(devId) == .orderedSame {
            lastRSSI = rssiVal
            lastSignalDate = Date()
            if config.monitoringEnabled && rssiVal < config.rssiThreshold {
                let now = Date()
                if lastWeakSignalLogDate == nil || now.timeIntervalSince(lastWeakSignalLogDate!) >= 8 {
                    lastWeakSignalLogDate = now
                    appendLog(kind: "信号弱", summary: "\(rssiVal) dBm < 门槛 \(config.rssiThreshold)")
                }
            }
        }

        if TriggerEvaluator.shouldTrigger(
            deviceId: devId,
            name: name,
            services: svcs,
            rssi: rssiVal,
            now: Date(),
            lastTrigger: lastTriggerDate,
            config: config
        ) {
            handleTrigger(rssi: rssiVal)
        }
    }

    // MARK: 触发与动作

    func handleTrigger(rssi: Int?, isManualTest: Bool = false) {
        let now = Date()
        lastTriggerDate = now
        let resolution = TriggerEvaluator.resolveAction(config: config, now: now)
        if resolution.runShortcut {
            performShortcut()
        }
        if resolution.runCheckin {
            performCheckin(rule: resolution.matchedRule, rssi: rssi, customNote: isManualTest ? "模拟测试" : nil)
        }
        if isManualTest && !resolution.runShortcut && !resolution.runCheckin {
            showFeedback("模拟触发完成", level: .info, detail: "当前模式无可执行动作")
        }
        startCooldown()
    }

    func selectActionProfile(_ id: UUID) {
        guard let target = config.actionProfiles.first(where: { $0.id == id }) else { return }
        config.activeActionProfileId = id
        showFeedback("已切换方案：\(target.name)", level: .info, detail: target.enabledActionSummary, duration: 2.0)
    }

    func updateActiveProfile(_ transform: (inout ActionProfile) -> Void) {
        let activeId = config.activeProfile.id
        if let idx = config.actionProfiles.firstIndex(where: { $0.id == activeId }) {
            transform(&config.actionProfiles[idx])
        }
    }

    func addActionProfile(name: String = "新方案") {
        let profile = ActionProfile(name: name)
        config.actionProfiles.append(profile)
        config.activeActionProfileId = profile.id
        showFeedback("已新建方案「\(name)」", level: .success, detail: "请在下方勾选动作")
    }

    func deleteActiveProfile() {
        guard config.actionProfiles.count > 1 else {
            showFeedback("至少保留一个方案", level: .warning)
            return
        }
        let removedName = config.activeProfile.name
        let removeId = config.activeProfile.id
        config.actionProfiles.removeAll { $0.id == removeId }
        config.activeActionProfileId = config.actionProfiles.first?.id
        showFeedback("已删除方案「\(removedName)」", level: .info)
    }

    func performShortcut(profile override: ActionProfile? = nil) {
        let profile = override ?? config.activeProfile
        isRunningAction = true
        let result = system.runAction(
            profile: profile,
            blacklist: config.blacklistBundleIds,
            whitelist: config.whitelistBundleId,
            dryRun: false
        ) { [weak self] label, ok, detail, durationMs in
            guard let self = self else { return }
            if ok {
                self.appendLog(kind: "完成", summary: "\(label) (\(durationMs) ms)")
                self.showFeedback("\(label)已完成", level: .success, detail: "\(durationMs) ms")
            } else {
                self.appendLog(kind: "失败", summary: "\(label)：\(detail ?? "未知错误")")
                self.showFeedback("\(label)失败", level: .error, detail: detail, duration: 3.5)
            }
        }
        isRunningAction = false

        if result.changedPrivacyScene {
            isPrivacyActive = true
        }

        if !profile.hasAnyAction {
            appendLog(kind: profile.name, summary: "空方案（未启用动作）")
            showFeedback("当前方案未启用任何动作", level: .warning, detail: "请在动作组合中勾选至少一项")
            return
        }

        let summary = result.actions.isEmpty ? profile.name : result.actions.joined(separator: "·")
        appendLog(kind: profile.name, summary: "\(summary) (\(result.durationMs)ms)")
        let detailText = result.warnings.isEmpty
            ? "\(summary) · \(result.durationMs) ms"
            : result.warnings.joined(separator: "；")
        showFeedback(
            "已执行：\(profile.name)",
            level: result.warnings.isEmpty ? .success : .warning,
            detail: detailText
        )
    }

    func restoreScene() {
        let res = system.restoreScene()
        isPrivacyActive = false
        appendLog(kind: "恢复", summary: "已还原音轨与\(res.restoredApps)应用")
        showFeedback("已恢复现场", level: .success, detail: "还原音量与 \(res.restoredApps) 个应用 · \(res.durationMs) ms")
    }

    func performCheckin(rule: CheckinRule?, rssi: Int?, customNote: String? = nil) {
        let now = Date()
        let key = TimeHelper.dateKey(now)
        let targetRule = rule ?? nextUndoneRule(for: now)
        let ruleName = targetRule?.name ?? "自定义打卡"
        let noteText = customNote ?? targetRule?.defaultNote ?? config.mode.title

        if let r = targetRule {
            var dayMap = config.completedByDate[key] ?? [:]
            dayMap[r.id.uuidString] = TimeHelper.timeHM(now)
            config.completedByDate[key] = dayMap
            missedRuleIds.remove(r.id.uuidString)
            snoozedUntil.removeValue(forKey: r.id.uuidString)
        }

        do {
            let result = try NoteStore.appendEntry(config: config, date: now, ruleName: ruleName, rssi: rssi, note: noteText)
            appendLog(kind: "打卡", summary: "\(ruleName) → \(result.url.lastPathComponent)")
            if config.checkinSoundEnabled {
                NSSound(named: NSSound.Name("Glass"))?.play()
            }
            showFeedback("已打卡：\(ruleName)", level: .success, detail: result.url.lastPathComponent)
        } catch {
            appendLog(kind: "错误", summary: "写入失败：\(error.localizedDescription)")
            showFeedback("打卡写入失败", level: .error, detail: error.localizedDescription, duration: 3.5)
        }
        refreshMissedBadge()
    }

    func toggleRuleDoneToday(_ rule: CheckinRule) {
        let now = Date()
        let key = TimeHelper.dateKey(now)
        var dayMap = config.completedByDate[key] ?? [:]
        if dayMap[rule.id.uuidString] != nil {
            dayMap.removeValue(forKey: rule.id.uuidString)
            config.completedByDate[key] = dayMap
            appendLog(kind: "撤回", summary: "已取消 \(rule.name)")
            showFeedback("已撤销今日打卡：\(rule.name)", level: .info)
        } else {
            performCheckin(rule: rule, rssi: nil, customNote: "手动补卡")
        }
        refreshMissedBadge()
    }

    func nextUndoneRule(for date: Date = Date()) -> CheckinRule? {
        let key = TimeHelper.dateKey(date)
        let done = config.completedByDate[key] ?? [:]
        return config.rules.first { TimeHelper.ruleAppliesToday($0, date: date) && done[$0.id.uuidString] == nil }
    }

    func doneTimeToday(for rule: CheckinRule) -> String? {
        config.completedByDate[TimeHelper.dateKey(Date())]?[rule.id.uuidString]
    }

    func startCooldown() {
        cooldownTimer?.invalidate()
        cooldownRemaining = max(1, config.cooldownSeconds)
        onStatusChanged?()
        cooldownTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            guard let self = self else { return }
            if self.cooldownRemaining <= 1 {
                self.skipCooldown(silent: true)
            } else {
                self.cooldownRemaining -= 1
                self.onStatusChanged?()
            }
        }
    }

    func skipCooldown(silent: Bool = false) {
        cooldownTimer?.invalidate()
        cooldownTimer = nil
        cooldownRemaining = 0
        lastTriggerDate = nil
        onStatusChanged?()
        if !silent {
            showFeedback("已跳过冷却", level: .info, duration: 1.6)
        }
    }

    func appendLog(kind: String, summary: String) {
        config.recentLogs.insert(TriggerLogItem(timestamp: Date(), kind: kind, summary: summary), at: 0)
        if config.recentLogs.count > 20 {
            config.recentLogs = Array(config.recentLogs.prefix(20))
        }
    }

    func showFeedback(_ text: String, level: FeedbackLevel = .success, detail: String? = nil, duration: TimeInterval = 2.6) {
        feedbackDismissWorkItem?.cancel()
        let msg = FeedbackMessage(level: level, text: text, detail: detail)
        feedback = msg
        let item = DispatchWorkItem { [weak self] in
            if self?.feedback?.id == msg.id {
                self?.feedback = nil
            }
        }
        feedbackDismissWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + duration, execute: item)
    }

    // MARK: 定时漏卡检测与通知

    private func setupNotifications() {
        guard isAppBundle else { return }
        let center = UNUserNotificationCenter.current()
        center.delegate = self
        let snooze = UNNotificationAction(identifier: "SNOOZE_15", title: "延迟 15 分钟", options: [])
        let makeup = UNNotificationAction(identifier: "MAKEUP_NOW", title: "手动补卡", options: [])
        let category = UNNotificationCategory(
            identifier: "MISSED_CHECKIN",
            actions: [snooze, makeup],
            intentIdentifiers: [],
            options: []
        )
        center.setNotificationCategories([category])
        center.requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }

    private func setupScheduler() {
        scheduleTimer?.invalidate()
        scheduleTimer = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { [weak self] _ in
            self?.checkMissedRules()
        }
        checkMissedRules()
    }

    func refreshMissedBadge() {
        let now = Date()
        let minute = TimeHelper.minuteOfDay(now)
        let key = TimeHelper.dateKey(now)
        let done = config.completedByDate[key] ?? [:]
        let missed = config.rules.filter {
            TimeHelper.ruleAppliesToday($0, date: now) && done[$0.id.uuidString] == nil && minute > $0.endMinute
        }
        missedRuleIds = Set(missed.map { $0.id.uuidString })
    }

    private func checkMissedRules() {
        let now = Date()
        let today = TimeHelper.dateKey(now)
        if today != lastCheckDateKey {
            lastCheckDateKey = today
            notifiedToday.removeAll()
            snoozedUntil.removeAll()
        }
        refreshMissedBadge()
        let newlyMissed = TriggerEvaluator.findMissedRules(
            config: config,
            now: now,
            notifiedToday: notifiedToday,
            snoozedUntil: snoozedUntil
        )
        for rule in newlyMissed {
            notifiedToday.insert(rule.id.uuidString)
            sendMissedNotification(for: rule)
            sendWebhookIfNeeded(title: "漏卡提醒", body: "\(rule.name)（截止 \(TimeHelper.formatMinute(rule.endMinute))）")
        }
    }

    private func sendMissedNotification(for rule: CheckinRule) {
        guard isAppBundle else { return }
        let content = UNMutableNotificationContent()
        content.title = "漏卡提醒"
        content.body = "\(rule.name)（截止 \(TimeHelper.formatMinute(rule.endMinute))）"
        content.sound = .default
        content.categoryIdentifier = "MISSED_CHECKIN"
        content.userInfo = ["ruleId": rule.id.uuidString]
        let req = UNNotificationRequest(identifier: "missed-\(rule.id.uuidString)", content: content, trigger: nil)
        UNUserNotificationCenter.current().add(req)
    }

    func sendWebhookIfNeeded(title: String, body: String, userInitiated: Bool = false, completion: ((Bool, String) -> Void)? = nil) {
        let raw = config.webhookURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty else {
            if userInitiated {
                showFeedback("请先填写 Webhook 地址", level: .warning)
            }
            completion?(false, "未配置地址")
            return
        }
        guard let baseURL = URL(string: raw), let scheme = baseURL.scheme?.lowercased(), scheme == "http" || scheme == "https" else {
            if userInitiated {
                showFeedback("Webhook 地址格式无效", level: .error)
            }
            completion?(false, "地址格式无效")
            return
        }

        if userInitiated { isTestingWebhook = true }
        let start = CFAbsoluteTimeGetCurrent()
        var request = URLRequest(url: baseURL)
        request.timeoutInterval = 8
        if raw.contains("day.app") {
            let encodedTitle = title.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? title
            let encodedBody = body.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? body
            let trimmed = raw.hasSuffix("/") ? String(raw.dropLast()) : raw
            if let barkURL = URL(string: "\(trimmed)/\(encodedTitle)/\(encodedBody)") {
                request.url = barkURL
                request.httpMethod = "GET"
            }
        } else {
            request.httpMethod = "POST"
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            let payload: [String: Any] = ["title": title, "body": body, "text": "\(title)：\(body)"]
            request.httpBody = try? JSONSerialization.data(withJSONObject: payload)
        }

        URLSession.shared.dataTask(with: request) { [weak self] _, resp, err in
            let elapsedMs = max(1, Int(((CFAbsoluteTimeGetCurrent() - start) * 1000.0).rounded()))
            let statusCode = (resp as? HTTPURLResponse)?.statusCode
            let ok = err == nil && (statusCode ?? 500) < 400
            let info: String
            if let err = err {
                info = err.localizedDescription
            } else if let code = statusCode {
                info = "HTTP \(code) · \(elapsedMs) ms"
            } else {
                info = "\(elapsedMs) ms"
            }
            DispatchQueue.main.async {
                if userInitiated {
                    self?.isTestingWebhook = false
                    self?.showFeedback(
                        ok ? "Webhook 测试成功" : "Webhook 测试失败",
                        level: ok ? .success : .error,
                        detail: info,
                        duration: ok ? 2.4 : 3.5
                    )
                }
                completion?(ok, info)
            }
        }.resume()
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse, withCompletionHandler completionHandler: @escaping () -> Void) {
        if let rid = response.notification.request.content.userInfo["ruleId"] as? String,
           let rule = config.rules.first(where: { $0.id.uuidString == rid }) {
            if response.actionIdentifier == "SNOOZE_15" {
                notifiedToday.remove(rid)
                snoozedUntil[rid] = Date().addingTimeInterval(15 * 60)
                appendLog(kind: "延迟", summary: "\(rule.name) +15m")
                showFeedback("已延迟 15 分钟：\(rule.name)", level: .info)
            } else if response.actionIdentifier == "MAKEUP_NOW" {
                performCheckin(rule: rule, rssi: nil, customNote: "通知补卡")
            }
        }
        completionHandler()
    }
}
