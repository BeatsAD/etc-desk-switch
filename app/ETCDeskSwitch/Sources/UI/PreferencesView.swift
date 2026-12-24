import AppKit
import SwiftUI
import UniformTypeIdentifiers

enum PreferencesTab: String, CaseIterable, Identifiable {
    case device
    case shortcut
    case note
    case reminder

    var id: String { rawValue }
}

struct PreferencesView: View {
    @ObservedObject var store: AppStore

    init(store: AppStore, initialTab: PreferencesTab? = nil) {
        self.store = store
        if let tab = initialTab {
            store.selectedPreferencesTab = tab
        }
    }

    var body: some View {
        ZStack(alignment: .bottom) {
            TabView(selection: $store.selectedPreferencesTab) {
                DeviceSettingsTab(store: store)
                    .tabItem { Label("设备", systemImage: "dot.radiowaves.left.and.right") }
                    .tag(PreferencesTab.device)

                ShortcutSettingsTab(store: store)
                    .tabItem { Label("快捷键", systemImage: "command") }
                    .tag(PreferencesTab.shortcut)

                NoteSettingsTab(store: store)
                    .tabItem { Label("打卡", systemImage: "note.text") }
                    .tag(PreferencesTab.note)

                ReminderSettingsTab(store: store)
                    .tabItem { Label("提醒", systemImage: "bell.badge") }
                    .tag(PreferencesTab.reminder)
            }
            .accessibilityIdentifier("etc.settings.tabView")

            if let feedback = store.feedback {
                FeedbackToastView(message: feedback)
                    .padding(.bottom, 14)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                    .allowsHitTesting(false)
            }
        }
        .frame(minWidth: DesignTokens.prefsMinSize.width, minHeight: DesignTokens.prefsMinSize.height)
        .frame(width: DesignTokens.prefsDefaultSize.width, height: DesignTokens.prefsDefaultSize.height)
        .animation(.spring(response: 0.24, dampingFraction: 0.86), value: store.feedback)
    }
}

struct DeviceSettingsTab: View {
    @ObservedObject var store: AppStore

    private var btTint: Color {
        store.bluetoothStateText == "已开启" ? .green : .orange
    }

    var body: some View {
        Form {
            Section("设备绑定") {
                LabeledContent {
                    HStack(spacing: 8) {
                        if store.isScanningForBind {
                            ProgressView().controlSize(.small)
                            Button("停止") { store.stopBindScan() }
                                .accessibilityIdentifier("etc.settings.device.stopScanButton")
                        } else {
                            Button("扫描绑定") { store.startBindScan() }
                                .accessibilityIdentifier("etc.settings.device.scanButton")
                        }
                        if store.config.boundPeripheralId != nil {
                            Button("解绑") { store.unbind() }
                                .accessibilityIdentifier("etc.settings.device.unbindButton")
                        }
                    }
                } label: {
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 6) {
                            Text(store.config.boundPeripheralId == nil ? "未绑定设备" : store.config.boundName)
                                .font(.body.weight(.medium))
                            StatusPill(text: "蓝牙\(store.bluetoothStateText)", tint: btTint, dot: true)
                            InfoTip(text: "触发按法由 ETC 原板固件决定：压紧防拆开关后 1 秒内双击侧键 2 下即可唤醒蓝牙广播；单按仅查电量不发蓝牙。")
                        }
                        if let bid = store.config.boundPeripheralId {
                            HStack(spacing: 8) {
                                Text("UUID 尾号 \(String(bid.suffix(12)))")
                                    .font(.caption.monospaced())
                                    .foregroundStyle(.secondary)
                                if let sigDate = store.lastSignalDate {
                                    Text("最近信号 \(TimeHelper.timeHMS(sigDate))\(store.lastRSSI.map { " · \($0) dBm" } ?? "")")
                                        .font(.caption.monospacedDigit())
                                        .foregroundStyle(.green)
                                }
                            }
                        }
                    }
                }

                if store.isScanningForBind || !store.bindCandidates.isEmpty {
                    if store.bindCandidates.isEmpty {
                        HStack(spacing: 8) {
                            ProgressView().controlSize(.small)
                            Text("请双击 ETC 侧键唤醒蓝牙信号…")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        .padding(.vertical, 6)
                    } else {
                        VStack(spacing: 0) {
                            ForEach(Array(store.bindCandidates.enumerated()), id: \.element.id) { idx, cand in
                                HStack(spacing: 8) {
                                    Text(cand.name)
                                        .font(.body)
                                    if cand.services.contains("FEE7") {
                                        StatusPill(text: "FEE7", tint: .green)
                                    }
                                    Spacer()
                                    Text("\(cand.rssi) dBm")
                                        .font(.caption.monospacedDigit())
                                        .foregroundStyle(.secondary)
                                    Button("绑定") { store.bind(candidate: cand) }
                                        .controlSize(.small)
                                }
                                .padding(.horizontal, 8)
                                .padding(.vertical, 6)
                                if idx < store.bindCandidates.count - 1 {
                                    Divider().padding(.leading, 8)
                                }
                            }
                        }
                        .background(Color.primary.opacity(0.03), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .strokeBorder(DesignTokens.cardBorder, lineWidth: 0.6)
                        )
                    }
                }

                LabeledContent {
                    Button("执行测试") {
                        store.handleTrigger(rssi: -54, isManualTest: true)
                    }
                    .accessibilityIdentifier("etc.settings.device.simulateTriggerButton")
                } label: {
                    SettingLabel(
                        title: "模拟触发",
                        tip: "按当前路由模式立即模拟一次设备信号触发（若当前方案勾选了立即锁屏，将直接锁屏）。"
                    )
                }
            }

            Section("触发参数") {
                LabeledContent {
                    HStack(spacing: 10) {
                        Slider(
                            value: Binding(
                                get: { Double(store.config.rssiThreshold) },
                                set: { store.config.rssiThreshold = Int($0) }
                            ),
                            in: -95 ... -45,
                            step: 1
                        )
                        .frame(width: 220)
                        .accessibilityIdentifier("etc.settings.device.rssiSlider")

                        Text("\(store.config.rssiThreshold) dBm")
                            .font(.body.monospacedDigit())
                            .foregroundStyle(.secondary)
                            .frame(width: 66, alignment: .trailing)
                    }
                } label: {
                    SettingLabel(
                        title: "RSSI 门槛",
                        tip: "只响应不弱于此值的信号，避免远处同类设备误触发。桌边/桌底一般建议 -85 至 -65 dBm。"
                    )
                }

                LabeledContent {
                    HStack(spacing: 10) {
                        Slider(
                            value: Binding(
                                get: { Double(store.config.cooldownSeconds) },
                                set: { store.config.cooldownSeconds = Int($0) }
                            ),
                            in: 15 ... 120,
                            step: 5
                        )
                        .frame(width: 220)
                        .accessibilityIdentifier("etc.settings.device.cooldownSlider")

                        Text("\(store.config.cooldownSeconds) s")
                            .font(.body.monospacedDigit())
                            .foregroundStyle(.secondary)
                            .frame(width: 66, alignment: .trailing)
                    }
                } label: {
                    SettingLabel(
                        title: "防抖冷却",
                        tip: "ETC 唤醒后会持续广播约 30 秒，冷却时间 ≥ 35 秒可确保单次双击只触发 1 次。"
                    )
                }

                Toggle(isOn: $store.config.monitoringEnabled) {
                    Text("后台监听")
                }
                .onChange(of: store.config.monitoringEnabled) {
                    store.updateScanState()
                    store.showFeedback(
                        store.config.monitoringEnabled ? "后台监听已开启" : "后台监听已暂停",
                        level: .info,
                        duration: 1.8
                    )
                }
                .accessibilityIdentifier("etc.settings.device.monitoringToggle")

                Toggle(isOn: $store.config.checkinSoundEnabled) {
                    Text("打卡提示音")
                }
                .accessibilityIdentifier("etc.settings.device.soundToggle")
            }
        }
        .formStyle(.grouped)
        .onDisappear {
            if store.isScanningForBind { store.stopBindScan() }
        }
    }
}

struct ShortcutSettingsTab: View {
    @ObservedObject var store: AppStore
    @State private var searchText = ""
    @State private var onlySelected = false

    private var activeProfile: ActionProfile {
        store.config.activeProfile
    }

    private func profileBinding<T>(_ keyPath: WritableKeyPath<ActionProfile, T>) -> Binding<T> {
        Binding(
            get: { store.config.activeProfile[keyPath: keyPath] },
            set: { val in store.updateActiveProfile { $0[keyPath: keyPath] = val } }
        )
    }

    private var filteredApps: [InstalledAppInfo] {
        let selectedSet = Set(store.config.blacklistBundleIds)
        return store.installedApps.filter { app in
            if onlySelected && !selectedSet.contains(app.bundleId) { return false }
            let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
            if q.isEmpty { return true }
            return app.name.localizedCaseInsensitiveContains(q) || app.bundleId.localizedCaseInsensitiveContains(q)
        }
    }

    var body: some View {
        Form {
            Section("动作方案") {
                LabeledContent("当前方案") {
                    HStack(spacing: 8) {
                        Picker("", selection: Binding(
                            get: { activeProfile.id },
                            set: { store.selectActionProfile($0) }
                        )) {
                            ForEach(store.config.actionProfiles) { p in
                                Text(p.name).tag(p.id)
                            }
                        }
                        .labelsHidden()
                        .frame(width: 170)
                        .accessibilityIdentifier("etc.settings.boss.profilePicker")

                        Button {
                            store.addActionProfile()
                        } label: {
                            Image(systemName: "plus")
                                .frame(width: 16, height: 16)
                        }
                        .help("新建方案")
                        .accessibilityLabel("新建方案")
                        .accessibilityIdentifier("etc.settings.boss.addProfileButton")

                        Button {
                            store.deleteActiveProfile()
                        } label: {
                            Image(systemName: "trash")
                                .frame(width: 16, height: 16)
                        }
                        .disabled(store.config.actionProfiles.count <= 1)
                        .help("删除当前方案")
                        .accessibilityLabel("删除当前方案")
                        .accessibilityIdentifier("etc.settings.boss.deleteProfileButton")

                        Divider()
                            .frame(height: 16)

                        Button("测试执行") {
                            store.performShortcut()
                        }
                        .accessibilityIdentifier("etc.settings.boss.testRunButton")

                        InfoTip(text: "点击立即执行当前方案（若勾选「立即锁屏」将直接锁定屏幕）。")
                    }
                }

                LabeledContent("方案名称") {
                    TextField("", text: profileBinding(\.name), prompt: Text("输入方案名称"))
                        .labelsHidden()
                        .textFieldStyle(.roundedBorder)
                        .multilineTextAlignment(.leading)
                        .frame(width: DesignTokens.fieldWidth)
                        .accessibilityIdentifier("etc.settings.boss.profileNameField")
                }
            }

            Section("动作组合") {
                ActionToggleGrid(
                    lockScreen: profileBinding(\.lockScreen),
                    sleepDisplay: profileBinding(\.sleepDisplay),
                    muteAudio: profileBinding(\.muteAudio),
                    hideApps: profileBinding(\.hideBlacklistApps),
                    activateWhitelist: profileBinding(\.activateWhitelistApp)
                )

                LabeledContent("目标工作应用") {
                    Picker("", selection: Binding(
                        get: { store.config.whitelistBundleId ?? "" },
                        set: { store.config.whitelistBundleId = $0.isEmpty ? nil : $0 }
                    )) {
                        Text("未选择").tag("")
                        ForEach(store.installedApps) { app in
                            Text(app.name).tag(app.bundleId)
                        }
                    }
                    .labelsHidden()
                    .frame(width: DesignTokens.fieldWidth)
                    .disabled(!activeProfile.activateWhitelistApp)
                    .accessibilityIdentifier("etc.settings.boss.whitelistPicker")
                }

                LabeledContent {
                    TextField("", text: profileBinding(\.shortcutName), prompt: Text("可选，快捷指令名称"))
                        .labelsHidden()
                        .textFieldStyle(.roundedBorder)
                        .multilineTextAlignment(.leading)
                        .frame(width: DesignTokens.fieldWidth)
                        .accessibilityIdentifier("etc.settings.boss.shortcutField")
                } label: {
                    SettingLabel(title: "快捷指令", tip: "填写 macOS「快捷指令」App 中的指令名称，后台异步执行并回报结果。")
                }

                LabeledContent {
                    TextField("", text: profileBinding(\.shellCommand), prompt: Text("可选，/bin/zsh -c 执行"))
                        .labelsHidden()
                        .textFieldStyle(.roundedBorder)
                        .multilineTextAlignment(.leading)
                        .font(.body.monospaced())
                        .frame(width: DesignTokens.fieldWidth)
                        .accessibilityIdentifier("etc.settings.boss.shellField")
                } label: {
                    SettingLabel(title: "Shell 命令", tip: "通过 /bin/zsh -c 在后台执行自定义命令，完成后回报耗时与错误。")
                }
            }

            Section {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 10) {
                        HStack(spacing: 6) {
                            Image(systemName: "magnifyingglass")
                                .font(.system(size: 12))
                                .foregroundStyle(.secondary)
                            TextField("", text: $searchText, prompt: Text("搜索应用名称或 Bundle ID"))
                                .labelsHidden()
                                .textFieldStyle(.plain)
                                .lineLimit(1)
                                .multilineTextAlignment(.leading)
                                .frame(maxWidth: .infinity)
                                .accessibilityIdentifier("etc.settings.boss.appSearchField")
                            if !searchText.isEmpty {
                                Button {
                                    searchText = ""
                                } label: {
                                    Image(systemName: "xmark.circle.fill")
                                        .font(.system(size: 12))
                                        .foregroundStyle(.tertiary)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 5)
                        .frame(maxWidth: .infinity)
                        .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .strokeBorder(DesignTokens.cardBorder, lineWidth: 0.6)
                        )

                        HStack(spacing: 6) {
                            Text("仅已选")
                                .font(.callout)
                                .foregroundStyle(.secondary)
                            Toggle("", isOn: $onlySelected)
                                .labelsHidden()
                                .toggleStyle(.switch)
                                .controlSize(.small)
                                .accessibilityIdentifier("etc.settings.boss.onlySelectedToggle")
                        }
                        .fixedSize()

                        Button {
                            store.refreshInstalledApps(userInitiated: true)
                        } label: {
                            if store.isRefreshingApps {
                                ProgressView().controlSize(.small)
                                    .frame(width: 16, height: 16)
                            } else {
                                Image(systemName: "arrow.clockwise")
                                    .frame(width: 16, height: 16)
                            }
                        }
                        .fixedSize()
                        .disabled(store.isRefreshingApps)
                        .help("重新扫描本机应用")
                        .accessibilityLabel("重新扫描本机应用")
                        .accessibilityIdentifier("etc.settings.boss.refreshAppsButton")
                    }

                    ScrollView {
                        LazyVStack(spacing: 0) {
                            if filteredApps.isEmpty {
                                Text(onlySelected ? "尚未勾选任何隐藏应用" : "未找到匹配的应用")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 28)
                            } else {
                                ForEach(Array(filteredApps.enumerated()), id: \.element.id) { idx, app in
                                    let isChecked = store.config.blacklistBundleIds.contains(app.bundleId)
                                    AppChecklistRow(app: app, isChecked: isChecked) {
                                        var list = store.config.blacklistBundleIds
                                        if isChecked {
                                            list.removeAll { $0 == app.bundleId }
                                        } else if !list.contains(app.bundleId) {
                                            list.append(app.bundleId)
                                        }
                                        store.config.blacklistBundleIds = list
                                    }
                                    if idx < filteredApps.count - 1 {
                                        Divider().padding(.leading, 56)
                                    }
                                }
                            }
                        }
                    }
                    .frame(height: 170)
                    .background(Color.primary.opacity(0.025), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .strokeBorder(DesignTokens.cardBorder, lineWidth: 0.6)
                    )
                }
                .padding(.vertical, 2)
            } header: {
                HStack {
                    SettingLabel(
                        title: "隐藏应用",
                        tip: "自动读取 /Applications、~/Applications 与 /System/Applications 中的本机应用。"
                    )
                    Spacer()
                    Text("已选 \(store.config.blacklistBundleIds.count) / \(store.installedApps.count)")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            }
        }
        .formStyle(.grouped)
    }
}

private struct ActionToggleGrid: View {
    @Binding var lockScreen: Bool
    @Binding var sleepDisplay: Bool
    @Binding var muteAudio: Bool
    @Binding var hideApps: Bool
    @Binding var activateWhitelist: Bool

    var body: some View {
        VStack(spacing: 10) {
            HStack(spacing: 24) {
                ActionToggleCell(
                    title: "立即锁屏",
                    tip: "按下触发时立即锁定 macOS 屏幕。",
                    isOn: $lockScreen,
                    identifier: "etc.settings.boss.lockScreenToggle"
                )
                ActionToggleCell(
                    title: "仅息屏",
                    tip: "仅关闭显示器背光；勾选「立即锁屏」时优先锁屏。",
                    isOn: $sleepDisplay,
                    disabled: lockScreen,
                    identifier: "etc.settings.boss.sleepDisplayToggle"
                )
            }
            Divider().opacity(0.45)
            HStack(spacing: 24) {
                ActionToggleCell(
                    title: "系统静音",
                    tip: "使用 CoreAudio 原生接口毫秒级静音，恢复现场时自动还原原音量。",
                    isOn: $muteAudio,
                    identifier: "etc.settings.boss.muteToggle"
                )
                ActionToggleCell(
                    title: "隐藏已选应用",
                    tip: "隐藏下方勾选的本机应用窗口，恢复现场时一键显示。",
                    isOn: $hideApps,
                    identifier: "etc.settings.boss.hideAppsToggle"
                )
            }
            Divider().opacity(0.45)
            HStack(spacing: 24) {
                ActionToggleCell(
                    title: "置顶工作应用",
                    tip: "触发时自动唤起并置顶下方指定的工作应用。",
                    isOn: $activateWhitelist,
                    identifier: "etc.settings.boss.activateWhitelistToggle"
                )
                Spacer().frame(maxWidth: .infinity)
            }
        }
        .padding(.vertical, 4)
    }
}

private struct ActionToggleCell: View {
    let title: String
    let tip: String
    @Binding var isOn: Bool
    var disabled: Bool = false
    let identifier: String

    var body: some View {
        HStack(spacing: 6) {
            SettingLabel(title: title, tip: tip)
                .font(.system(size: 13))
            Spacer(minLength: 8)
            Toggle("", isOn: $isOn)
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.small)
                .accessibilityIdentifier(identifier)
        }
        .frame(maxWidth: .infinity)
        .disabled(disabled)
        .opacity(disabled ? 0.5 : 1.0)
    }
}

private struct AppChecklistRow: View {
    let app: InstalledAppInfo
    let isChecked: Bool
    let onToggle: () -> Void
    @State private var isHovered = false

    var body: some View {
        Button(action: onToggle) {
            HStack(spacing: 10) {
                Image(systemName: isChecked ? "checkmark.square.fill" : "square")
                    .font(.system(size: 14))
                    .foregroundStyle(isChecked ? Color.accentColor : Color.secondary.opacity(0.75))
                    .frame(width: 16)

                Image(nsImage: AppIconCache.shared.icon(for: app.path))
                    .resizable()
                    .frame(width: 18, height: 18)

                Text(app.name)
                    .font(.system(size: 12.5))
                    .foregroundStyle(.primary)
                    .lineLimit(1)

                Spacer()

                Text(app.bundleId)
                    .font(.system(size: 10.5, design: .monospaced))
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(isHovered ? DesignTokens.subtleHover : Color.clear)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
    }
}

struct NoteSettingsTab: View {
    @ObservedObject var store: AppStore

    private var previewLine: String {
        NoteStore.formatLine(
            template: store.config.lineTemplate,
            date: Date(),
            ruleName: store.config.rules.first?.name ?? "早间打卡",
            modeName: store.config.mode.title,
            rssi: -54,
            note: store.config.rules.first?.defaultNote ?? "ETC开关"
        )
    }

    var body: some View {
        Form {
            Section("文件存储") {
                LabeledContent("存储方式") {
                    Picker("", selection: $store.config.noteMode) {
                        ForEach(NoteStorageMode.allCases) { m in
                            Text(m.title).tag(m)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.segmented)
                    .fixedSize()
                    .accessibilityIdentifier("etc.settings.note.modePicker")
                }

                LabeledContent(store.config.noteMode == .daily ? "保存目录" : "目标文件") {
                    HStack(spacing: 6) {
                        if store.config.noteMode == .daily {
                            TextField("", text: $store.config.noteDirectory, prompt: Text("~/Documents/ETC桌面开关"))
                                .labelsHidden()
                                .textFieldStyle(.roundedBorder)
                                .multilineTextAlignment(.leading)
                                .font(.body.monospaced())
                                .frame(width: DesignTokens.fieldWidth)
                                .accessibilityIdentifier("etc.settings.note.directoryField")
                        } else {
                            TextField("", text: $store.config.singleFilePath, prompt: Text("~/Documents/ETC桌面开关/打卡记录.md"))
                                .labelsHidden()
                                .textFieldStyle(.roundedBorder)
                                .multilineTextAlignment(.leading)
                                .font(.body.monospaced())
                                .frame(width: DesignTokens.fieldWidth)
                                .accessibilityIdentifier("etc.settings.note.filePathField")
                        }

                        Button("选择…") { choosePath() }
                        Button {
                            let url = NoteStore.resolveFileURL(config: store.config)
                            let target = FileManager.default.fileExists(atPath: url.path) ? url : url.deletingLastPathComponent()
                            NSWorkspace.shared.activateFileViewerSelecting([target])
                            store.showFeedback("已在访达中定位", level: .info, detail: target.lastPathComponent, duration: 1.8)
                        } label: {
                            Image(systemName: "folder")
                        }
                        .help("在访达中显示")
                    }
                }

                LabeledContent {
                    TextField("", text: $store.config.anchorHeading, prompt: Text("## 打卡记录"))
                        .labelsHidden()
                        .textFieldStyle(.roundedBorder)
                        .multilineTextAlignment(.leading)
                        .font(.body.monospaced())
                        .frame(width: DesignTokens.fieldWidth)
                        .accessibilityIdentifier("etc.settings.note.anchorField")
                } label: {
                    SettingLabel(title: "标题锚点", tip: "新记录追加到该 Markdown 标题段末尾；不存在时自动创建该标题。")
                }
            }

            Section("记录格式") {
                LabeledContent {
                    TextField("", text: $store.config.lineTemplate, prompt: Text("- [x] {TIME}｜{RULE}｜{NOTE}"))
                        .labelsHidden()
                        .textFieldStyle(.roundedBorder)
                        .multilineTextAlignment(.leading)
                        .font(.body.monospaced())
                        .frame(width: DesignTokens.fieldWidth)
                        .accessibilityIdentifier("etc.settings.note.templateField")
                } label: {
                    SettingLabel(title: "行模板", tip: "可用变量：{DATE} {TIME} {RULE} {MODE} {RSSI} {NOTE}")
                }

                LabeledContent("效果预览") {
                    Text(previewLine)
                        .font(.system(size: 11.5, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 5)
                        .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                        .lineLimit(1)
                }
            }

            Section("快捷编辑") {
                LabeledContent("当前记录文件") {
                    Button {
                        store.onOpenRecordEditor?()
                    } label: {
                        Label("自定义编辑记录", systemImage: "square.and.pencil")
                    }
                    .accessibilityIdentifier("etc.settings.note.openEditorButton")
                }
            }
        }
        .formStyle(.grouped)
    }

    private func choosePath() {
        let panel = NSOpenPanel()
        if store.config.noteMode == .daily {
            panel.canChooseDirectories = true
            panel.canChooseFiles = false
            panel.canCreateDirectories = true
            if panel.runModal() == .OK, let url = panel.url {
                store.config.noteDirectory = url.path
                store.showFeedback("已更新保存目录", level: .success, detail: url.lastPathComponent)
            }
        } else {
            panel.canChooseDirectories = false
            panel.canChooseFiles = true
            panel.allowedContentTypes = [.plainText, UTType(filenameExtension: "md") ?? .plainText]
            if panel.runModal() == .OK, let url = panel.url {
                store.config.singleFilePath = url.path
                store.showFeedback("已更新目标文件", level: .success, detail: url.lastPathComponent)
            }
        }
    }
}

struct ReminderSettingsTab: View {
    @ObservedObject var store: AppStore
    @State private var editingRule: CheckinRule? = nil
    @State private var isNewRule = false

    var body: some View {
        Form {
            Section {
                VStack(alignment: .leading, spacing: 10) {
                    VStack(spacing: 0) {
                        if store.config.rules.isEmpty {
                            Text("暂无打卡规则，点击下方按钮新增")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 24)
                        } else {
                            ForEach(Array($store.config.rules.enumerated()), id: \.element.id) { idx, $rule in
                                HStack(spacing: 10) {
                                    Toggle("", isOn: $rule.enabled)
                                        .labelsHidden()
                                        .toggleStyle(.switch)
                                        .controlSize(.small)

                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(rule.name)
                                            .font(.system(size: 13, weight: .medium))
                                        Text("\(rule.windowText) · \(rule.cycle.title) · 备注：\(rule.defaultNote.isEmpty ? "无" : rule.defaultNote)")
                                            .font(.caption.monospacedDigit())
                                            .foregroundStyle(.secondary)
                                    }

                                    Spacer()

                                    Button {
                                        isNewRule = false
                                        editingRule = rule
                                    } label: {
                                        Image(systemName: "pencil")
                                            .frame(width: 24, height: 24)
                                    }
                                    .buttonStyle(.borderless)
                                    .help("编辑规则")

                                    Button {
                                        let removed = rule.name
                                        store.config.rules.removeAll { $0.id == rule.id }
                                        store.showFeedback("已删除规则「\(removed)」", level: .info)
                                    } label: {
                                        Image(systemName: "trash")
                                            .foregroundStyle(.red)
                                            .frame(width: 24, height: 24)
                                    }
                                    .buttonStyle(.borderless)
                                    .help("删除规则")
                                }
                                .padding(.horizontal, 10)
                                .padding(.vertical, 7)

                                if idx < store.config.rules.count - 1 {
                                    Divider().padding(.leading, 48)
                                }
                            }
                        }
                    }
                    .background(Color.primary.opacity(0.025), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .strokeBorder(DesignTokens.cardBorder, lineWidth: 0.6)
                    )

                    HStack {
                        Button {
                            isNewRule = true
                            editingRule = CheckinRule(
                                name: "新打卡项",
                                startMinute: 9 * 60,
                                endMinute: 9 * 60 + 30,
                                cycle: .daily,
                                enabled: true,
                                defaultNote: "ETC开关"
                            )
                        } label: {
                            Label("新增规则", systemImage: "plus")
                        }
                        .accessibilityIdentifier("etc.settings.reminder.addRuleButton")
                        Spacer()
                    }
                }
                .padding(.vertical, 2)
            } header: {
                SettingLabel(
                    title: "打卡规则",
                    tip: "超出截止时间仍未打卡时触发漏卡提醒，并在菜单栏图标显示红点。"
                )
            }

            Section("漏卡提醒") {
                Toggle(isOn: $store.config.missedNotifyEnabled) {
                    Text("macOS 系统通知")
                }
                .accessibilityIdentifier("etc.settings.reminder.notifyToggle")

                LabeledContent {
                    HStack(spacing: 8) {
                        TextField("", text: $store.config.webhookURL, prompt: Text("https://…"))
                            .labelsHidden()
                            .textFieldStyle(.roundedBorder)
                            .multilineTextAlignment(.leading)
                            .font(.body.monospaced())
                            .frame(width: DesignTokens.fieldWidth)
                            .accessibilityIdentifier("etc.settings.reminder.webhookField")

                        Button {
                            store.sendWebhookIfNeeded(
                                title: "ETC 桌面开关",
                                body: "Webhook 连通测试",
                                userInitiated: true
                            )
                        } label: {
                            if store.isTestingWebhook {
                                ProgressView().controlSize(.small)
                            } else {
                                Text("测试")
                            }
                        }
                        .disabled(store.isTestingWebhook)
                        .frame(width: 52)
                        .accessibilityIdentifier("etc.settings.reminder.testWebhookButton")
                    }
                } label: {
                    SettingLabel(title: "Webhook", tip: "支持 Bark GET 地址或通用 JSON POST 地址（飞书/企业微信/Server酱）。")
                }
            }
        }
        .formStyle(.grouped)
        .sheet(item: $editingRule) { draft in
            RuleEditorSheet(rule: draft, isNew: isNewRule) { updated in
                if let idx = store.config.rules.firstIndex(where: { $0.id == updated.id }) {
                    store.config.rules[idx] = updated
                    store.showFeedback("已更新规则「\(updated.name)」", level: .success)
                } else {
                    store.config.rules.append(updated)
                    store.showFeedback("已新增规则「\(updated.name)」", level: .success)
                }
            }
        }
    }
}

struct RuleEditorSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var name: String
    @State private var startDate: Date
    @State private var endDate: Date
    @State private var cycle: RepeatCycle
    @State private var enabled: Bool
    @State private var defaultNote: String
    let ruleId: UUID
    let isNew: Bool
    let onSave: (CheckinRule) -> Void

    init(rule: CheckinRule, isNew: Bool, onSave: @escaping (CheckinRule) -> Void) {
        self.ruleId = rule.id
        self.isNew = isNew
        self.onSave = onSave
        _name = State(initialValue: rule.name)
        _startDate = State(initialValue: TimeHelper.dateFromMinute(rule.startMinute))
        _endDate = State(initialValue: TimeHelper.dateFromMinute(rule.endMinute))
        _cycle = State(initialValue: rule.cycle)
        _enabled = State(initialValue: rule.enabled)
        _defaultNote = State(initialValue: rule.defaultNote)
    }

    var body: some View {
        Form {
            LabeledContent("名称") {
                TextField("", text: $name)
                    .labelsHidden()
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 210)
            }
            DatePicker("开始时间", selection: $startDate, displayedComponents: .hourAndMinute)
            DatePicker("截止时间", selection: $endDate, displayedComponents: .hourAndMinute)
            LabeledContent("周期") {
                Picker("", selection: $cycle) {
                    ForEach(RepeatCycle.allCases) { c in Text(c.title).tag(c) }
                }
                .labelsHidden()
                .pickerStyle(.segmented)
                .frame(width: 170)
            }
            LabeledContent("默认备注") {
                TextField("", text: $defaultNote)
                    .labelsHidden()
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 210)
            }
            Toggle("启用规则", isOn: $enabled)
        }
        .formStyle(.grouped)
        .frame(width: 390, height: 320)
        .safeAreaInset(edge: .bottom) {
            HStack {
                Spacer()
                Button("取消") { dismiss() }
                Button("保存") {
                    let s = TimeHelper.minuteOfDay(startDate)
                    let e = max(s, TimeHelper.minuteOfDay(endDate))
                    onSave(CheckinRule(
                        id: ruleId,
                        name: name.trimmingCharacters(in: .whitespaces).isEmpty ? "打卡项" : name,
                        startMinute: s,
                        endMinute: e,
                        cycle: cycle,
                        enabled: enabled,
                        defaultNote: defaultNote
                    ))
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
            }
            .padding()
        }
    }
}
