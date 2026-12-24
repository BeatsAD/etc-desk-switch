import AppKit
import SwiftUI

struct PopoverView: View {
    @ObservedObject var store: AppStore
    @State private var logsExpanded = false

    private var deviceStatusColor: Color {
        switch store.deviceState {
        case .listening: return .green
        case .cooldown: return .blue
        case .paused: return .secondary
        case .unbound, .bluetoothUnavailable: return .orange
        }
    }

    private var deviceTip: String {
        let idShort = store.config.boundPeripheralId.map { String($0.suffix(8)) } ?? "无"
        let rssiInfo = store.lastRSSI.map { "\($0) dBm" } ?? "暂无"
        return "UUID 尾号：\(idShort)\n蓝牙状态：\(store.bluetoothStateText)\n最近信号：\(rssiInfo)\n距离门槛：\(store.config.rssiThreshold) dBm\n防抖冷却：\(store.config.cooldownSeconds) 秒"
    }

    private var modeTip: String {
        "快捷键：仅执行当前快捷键方案\n智能：窗口期打卡，期外执行快捷键\n打卡：仅写入 Markdown 记录"
    }

    private var activeProfileStyle: (symbol: String, tint: Color) {
        let p = store.config.activeProfile
        if p.lockScreen { return ("lock.fill", .blue) }
        if p.sleepDisplay { return ("moon.fill", .indigo) }
        if p.hideBlacklistApps || p.muteAudio { return ("eye.slash.fill", .purple) }
        return ("bolt.fill", .green)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 11) {
            // 1. 顶部设备状态栏
            HStack(spacing: 8) {
                Circle()
                    .fill(deviceStatusColor)
                    .frame(width: 8, height: 8)

                Text(store.config.boundPeripheralId == nil ? "未绑定设备" : store.config.boundName)
                    .font(.system(size: 14, weight: .semibold))
                    .lineLimit(1)
                    .accessibilityIdentifier("etc.popover.deviceName")

                StatusPill(
                    text: {
                        if case .listening = store.deviceState, let rssi = store.lastRSSI {
                            return "\(rssi) dBm"
                        }
                        return store.deviceState.badgeText
                    }(),
                    tint: deviceStatusColor
                )

                InfoTip(text: deviceTip)

                Spacer(minLength: 4)

                Button {
                    store.onOpenPreferences?(.device)
                } label: {
                    Image(systemName: "gearshape")
                        .font(.system(size: 13.5))
                        .foregroundStyle(.secondary)
                        .frame(width: 26, height: 26)
                        .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                }
                .buttonStyle(.plain)
                .help("偏好设置")
                .accessibilityLabel("偏好设置")
                .accessibilityIdentifier("etc.popover.settingsButton")
            }

            // 2. 冷却条（仅冷却中显示）
            if store.cooldownRemaining > 0 {
                CardContainer(padding: 8) {
                    HStack(spacing: 8) {
                        ProgressView(
                            value: Double(store.cooldownRemaining),
                            total: Double(max(1, store.config.cooldownSeconds))
                        )
                        .progressViewStyle(.linear)
                        Text("\(store.cooldownRemaining)s")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                            .frame(width: 28, alignment: .trailing)
                        Button("跳过") { store.skipCooldown() }
                            .buttonStyle(.link)
                            .font(.caption)
                            .accessibilityIdentifier("etc.popover.skipCooldownButton")
                    }
                }
            }

            // 3. 隐私模式恢复条
            if store.isPrivacyActive {
                HStack(spacing: 8) {
                    Image(systemName: "eye.slash.fill")
                        .font(.caption)
                        .foregroundStyle(Color.accentColor)
                    Text("隐私模式已生效")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.primary)
                    Spacer()
                    Button("恢复现场") { store.restoreScene() }
                        .controlSize(.small)
                        .buttonStyle(.borderedProminent)
                        .accessibilityIdentifier("etc.popover.restoreButton")
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .background(Color.accentColor.opacity(0.14), in: RoundedRectangle(cornerRadius: DesignTokens.smallCorner, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: DesignTokens.smallCorner, style: .continuous)
                        .strokeBorder(Color.accentColor.opacity(0.28), lineWidth: 0.6)
                )
            }

            // 4. 触发模式区块（分段器 100% 铺满宽度）
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 5) {
                    Text("触发模式")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(.secondary)
                    InfoTip(text: modeTip)
                    Spacer(minLength: 8)
                    Text(store.config.mode.summary)
                        .font(.system(size: 11))
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                }
                .padding(.horizontal, 2)

                FullWidthModeSegment(selected: $store.config.mode)
                    .accessibilityIdentifier("etc.popover.modePicker")
            }

            // 5. 融合「当前快捷键」控制卡片
            CardContainer(padding: 11) {
                HStack(spacing: 11) {
                    let style = activeProfileStyle
                    Image(systemName: style.symbol)
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(style.tint)
                        .frame(width: 34, height: 34)
                        .background(style.tint.opacity(0.16), in: Circle())

                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 6) {
                            Text(store.config.activeProfile.name)
                                .font(.system(size: 13.5, weight: .semibold))
                                .lineLimit(1)

                            ProfileMenuButton(
                                profiles: store.config.actionProfiles,
                                activeId: store.config.activeProfile.id,
                                onSelect: { store.selectActionProfile($0) },
                                onManage: { store.onOpenPreferences?(.shortcut) }
                            )
                            .accessibilityLabel("切换快捷键方案")
                            .accessibilityIdentifier("etc.popover.profileMenu")
                        }

                        Text(store.config.activeProfile.enabledActionSummary)
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)

                    Button {
                        store.performShortcut()
                    } label: {
                        Text("执行")
                            .font(.system(size: 12, weight: .semibold))
                            .padding(.horizontal, 4)
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.regular)
                    .fixedSize()
                    .accessibilityLabel("执行当前快捷键 \(store.config.activeProfile.name)")
                    .accessibilityIdentifier("etc.popover.primaryActionButton")
                }
            }

            // 6. 自适应「今日打卡」区块（空规则自动收起为单行入口）
            let todayRules = store.todayActiveRules
            if todayRules.isEmpty {
                Button {
                    store.onOpenPreferences?(.reminder)
                } label: {
                    CardContainer(padding: 10) {
                        HStack(spacing: 8) {
                            Text("今日打卡")
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(.secondary)
                            Text("未配置规则")
                                .font(.system(size: 11.5))
                                .foregroundStyle(.tertiary)
                            Spacer()
                            HStack(spacing: 3) {
                                Text("去添加")
                                    .font(.system(size: 11.5))
                                Image(systemName: "chevron.right")
                                    .font(.system(size: 10, weight: .semibold))
                            }
                            .foregroundStyle(.secondary)
                        }
                    }
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("etc.popover.emptyRulesButton")
            } else {
                CardContainer(padding: 10) {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 6) {
                            Text("今日打卡")
                                .font(.system(size: 11.5, weight: .semibold))
                                .foregroundStyle(.secondary)
                            Text("\(store.todayCompletedCount)/\(todayRules.count)")
                                .font(.system(size: 11).monospacedDigit())
                                .foregroundStyle(.tertiary)
                            Spacer()
                            if !store.missedRuleIds.isEmpty {
                                StatusPill(text: "漏卡 \(store.missedRuleIds.count)", tint: .red, dot: true)
                                    .accessibilityIdentifier("etc.popover.missedBadge")
                            } else if store.todayCompletedCount == todayRules.count {
                                StatusPill(text: "已完成", tint: .green)
                            }
                        }

                        VStack(spacing: 3) {
                            ForEach(todayRules.prefix(5)) { rule in
                                CheckinRuleRow(
                                    rule: rule,
                                    doneAt: store.doneTimeToday(for: rule),
                                    isMissed: store.missedRuleIds.contains(rule.id.uuidString)
                                ) {
                                    store.toggleRuleDoneToday(rule)
                                }
                            }
                        }
                    }
                }
            }

            // 7. 双列轻盈辅助磁贴
            HStack(spacing: 8) {
                ActionTileButton(
                    symbol: "checkmark",
                    tint: .green,
                    title: "补卡",
                    subtitle: "手动记一条"
                ) {
                    store.performCheckin(rule: store.nextUndoneRule(), rssi: nil, customNote: "手动补卡")
                }
                .accessibilityIdentifier("etc.popover.makeupButton")

                ActionTileButton(
                    symbol: "square.and.pencil",
                    tint: .orange,
                    title: "记录",
                    subtitle: "编辑笔记"
                ) {
                    store.onOpenRecordEditor?()
                }
                .accessibilityIdentifier("etc.popover.editorButton")
            }

            // 8. 单行可折叠「最近动态」（替代终端刷屏日志）
            if let latest = store.config.recentLogs.first {
                CardContainer(padding: 0) {
                    VStack(spacing: 0) {
                        Button {
                            withAnimation(.easeInOut(duration: 0.16)) {
                                logsExpanded.toggle()
                            }
                            store.onLayoutChanged?()
                        } label: {
                            HStack(spacing: 8) {
                                Circle()
                                    .fill(latest.kind == "失败" || latest.kind == "错误" ? Color.red : Color.green)
                                    .frame(width: 6, height: 6)

                                Text("\(TimeHelper.timeHM(latest.timestamp)) · \(cleanLogSummary(latest))")
                                    .font(.system(size: 11.5))
                                    .foregroundStyle(.primary.opacity(0.9))
                                    .lineLimit(1)

                                Spacer(minLength: 6)

                                HStack(spacing: 3) {
                                    Text(logsExpanded ? "收起" : "动态")
                                        .font(.system(size: 11))
                                    Image(systemName: logsExpanded ? "chevron.up" : "chevron.down")
                                        .font(.system(size: 9, weight: .semibold))
                                }
                                .foregroundStyle(.secondary)
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 8)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("etc.popover.logsToggle")

                        if logsExpanded {
                            Divider().opacity(0.55)
                            VStack(spacing: 5) {
                                ForEach(store.config.recentLogs.prefix(3)) { item in
                                    HStack(spacing: 8) {
                                        Text(TimeHelper.timeHM(item.timestamp))
                                            .font(.system(size: 11).monospacedDigit())
                                            .foregroundStyle(.tertiary)
                                        Spacer()
                                        Text(cleanLogSummary(item))
                                            .font(.system(size: 11))
                                            .foregroundStyle(.secondary)
                                            .lineLimit(1)
                                    }
                                }
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 8)
                        }
                    }
                }
            }

            // 9. 即时操作反馈条
            if let feedback = store.feedback {
                FeedbackToastView(message: feedback, compact: true)
                    .frame(maxWidth: .infinity, alignment: .center)
                    .transition(.opacity.combined(with: .scale(scale: 0.96)))
            }

            Divider()
                .opacity(0.55)

            // 10. 底栏
            HStack {
                Toggle("后台监听", isOn: $store.config.monitoringEnabled)
                    .toggleStyle(.switch)
                    .controlSize(.mini)
                    .onChange(of: store.config.monitoringEnabled) {
                        store.updateScanState()
                        store.showFeedback(
                            store.config.monitoringEnabled ? "后台监听已开启" : "后台监听已暂停",
                            level: .info,
                            duration: 1.8
                        )
                    }
                    .accessibilityIdentifier("etc.popover.monitoringToggle")

                Spacer()

                Button("退出") {
                    store.flushConfig()
                    NSApp.terminate(nil)
                }
                .buttonStyle(.borderless)
                .font(.caption)
                .foregroundStyle(.secondary)
                .accessibilityIdentifier("etc.popover.quitButton")
            }
        }
        .padding(14)
        .frame(width: DesignTokens.popoverWidth)
        .animation(.easeInOut(duration: 0.16), value: store.feedback)
    }

    private func cleanLogSummary(_ item: TriggerLogItem) -> String {
        let normalized = item.summary.replacingOccurrences(of: "ms)", with: " ms)")
        if item.kind == "仅锁屏" && normalized.hasPrefix("锁屏") {
            return normalized.replacingOccurrences(of: "锁屏", with: "仅锁屏")
        }
        if normalized.contains(item.kind) {
            return normalized
        }
        return "\(item.kind) · \(normalized)"
    }
}

private struct FullWidthModeSegment: View {
    @Binding var selected: TriggerMode
    @Namespace private var ns

    var body: some View {
        HStack(spacing: 2) {
            ForEach(TriggerMode.allCases) { mode in
                let isSelected = mode == selected
                Button {
                    withAnimation(.easeInOut(duration: 0.16)) {
                        selected = mode
                    }
                } label: {
                    Text(mode.title)
                        .font(.system(size: 12, weight: isSelected ? .semibold : .medium))
                        .foregroundStyle(isSelected ? .white : .secondary)
                        .frame(maxWidth: .infinity)
                        .frame(height: 26)
                        .background {
                            if isSelected {
                                RoundedRectangle(cornerRadius: 6, style: .continuous)
                                    .fill(Color.accentColor)
                                    .matchedGeometryEffect(id: "modeActivePill", in: ns)
                            }
                        }
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("etc.popover.mode.\(mode.rawValue)")
            }
        }
        .padding(2.5)
        .frame(maxWidth: .infinity)
        .background(Color.primary.opacity(0.08), in: RoundedRectangle(cornerRadius: 8.5, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 8.5, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.06), lineWidth: 0.5)
        )
    }
}

private struct ProfileMenuButton: View {
    let profiles: [ActionProfile]
    let activeId: UUID
    let onSelect: (UUID) -> Void
    let onManage: () -> Void
    @State private var isHovered = false
    @State private var anchorView: NSView?

    var body: some View {
        Button {
            showNativeMenu()
        } label: {
            HStack(spacing: 3) {
                Text("切换")
                    .font(.system(size: 10.5, weight: .medium))
                Image(systemName: "chevron.down")
                    .font(.system(size: 8.5, weight: .bold))
            }
            .foregroundStyle(isHovered ? .primary : .secondary)
            .padding(.horizontal, 7)
            .padding(.vertical, 2.5)
            .background(Color.primary.opacity(isHovered ? 0.14 : 0.08), in: Capsule())
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .background(MenuAnchorBridge(anchorView: $anchorView))
        .fixedSize()
    }

    private func showNativeMenu() {
        let menu = NSMenu()
        for profile in profiles {
            let item = MenuActionItem(title: profile.name) {
                onSelect(profile.id)
            }
            item.state = (profile.id == activeId) ? .on : .off
            menu.addItem(item)
        }
        menu.addItem(.separator())
        menu.addItem(MenuActionItem(title: "管理快捷键…") {
            onManage()
        })

        if let view = anchorView {
            menu.popUp(positioning: nil, at: NSPoint(x: 0, y: view.bounds.maxY + 4), in: view)
        } else {
            menu.popUp(positioning: nil, at: NSEvent.mouseLocation, in: nil)
        }
    }
}

private final class MenuActionItem: NSMenuItem {
    private let handler: () -> Void

    init(title: String, handler: @escaping () -> Void) {
        self.handler = handler
        super.init(title: title, action: #selector(trigger), keyEquivalent: "")
        self.target = self
    }

    required init(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    @objc private func trigger() {
        handler()
    }
}

private struct MenuAnchorBridge: NSViewRepresentable {
    @Binding var anchorView: NSView?

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        DispatchQueue.main.async { anchorView = view }
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        if anchorView !== nsView {
            DispatchQueue.main.async { anchorView = nsView }
        }
    }
}

private struct ActionTileButton: View {
    let symbol: String
    let tint: Color
    let title: String
    let subtitle: String
    let action: () -> Void
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 9) {
                Image(systemName: symbol)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(tint)
                    .frame(width: 28, height: 28)
                    .background(tint.opacity(0.16), in: RoundedRectangle(cornerRadius: 8, style: .continuous))

                VStack(alignment: .leading, spacing: 1) {
                    Text(title)
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    Text(subtitle)
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(
                (isHovered ? Color.primary.opacity(0.095) : DesignTokens.cardBackground),
                in: RoundedRectangle(cornerRadius: DesignTokens.cardCorner, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: DesignTokens.cardCorner, style: .continuous)
                    .strokeBorder(DesignTokens.cardBorder, lineWidth: 0.6)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
    }
}

private struct CheckinRuleRow: View {
    let rule: CheckinRule
    let doneAt: String?
    let isMissed: Bool
    let onTap: () -> Void
    @State private var isHovered = false

    var body: some View {
        Button(action: onTap) {
            HStack(spacing: 8) {
                Image(systemName: doneAt != nil ? "checkmark.circle.fill" : (isMissed ? "exclamationmark.circle.fill" : "circle"))
                    .font(.system(size: 13))
                    .foregroundStyle(doneAt != nil ? Color.green : (isMissed ? Color.red : Color.secondary))

                Text(rule.name)
                    .font(.system(size: 12.5))
                    .foregroundStyle(doneAt != nil ? .secondary : .primary)
                    .lineLimit(1)

                Spacer()

                if let doneAt = doneAt {
                    Text(doneAt)
                        .font(.system(size: 11.5).monospacedDigit())
                        .foregroundStyle(.green)
                } else {
                    Text(rule.windowText)
                        .font(.system(size: 11.5).monospacedDigit())
                        .foregroundStyle(isMissed ? .red : .secondary)
                }
            }
            .padding(.horizontal, 6)
            .padding(.vertical, 5)
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(isHovered ? DesignTokens.subtleHover : Color.clear)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .accessibilityLabel("\(rule.name)，\(doneAt != nil ? "已完成于 \(doneAt!)" : (isMissed ? "已漏卡" : "待打卡"))")
        .accessibilityIdentifier("etc.popover.rule.\(rule.name)")
    }
}
