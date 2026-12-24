import AppKit
import AudioToolbox
import CoreAudio
import Darwin
import Foundation

struct ActionExecutionResult: Codable, Equatable {
    let profileName: String
    let actions: [String]
    let hiddenCount: Int
    let changedPrivacyScene: Bool
    let durationMs: Int
    let warnings: [String]
    let dryRun: Bool
}

enum CoreAudioVolumeControl {
    static func defaultOutputDevice() -> AudioDeviceID? {
        var deviceId = AudioDeviceID(0)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        let status = AudioObjectGetPropertyData(
            AudioObjectID(kAudioObjectSystemObject),
            &address,
            0,
            nil,
            &size,
            &deviceId
        )
        guard status == noErr, deviceId != kAudioObjectUnknown else { return nil }
        return deviceId
    }

    static func hasDefaultOutputDevice() -> Bool {
        defaultOutputDevice() != nil
    }

    static func supportsMute(device: AudioDeviceID) -> Bool {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyMute,
            mScope: kAudioObjectPropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )
        guard AudioObjectHasProperty(device, &address) else { return false }
        var settable: DarwinBoolean = false
        let status = AudioObjectIsPropertySettable(device, &address, &settable)
        return status == noErr && settable.boolValue
    }

    static func getMute(device: AudioDeviceID) -> Bool? {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyMute,
            mScope: kAudioObjectPropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )
        var mute: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        let status = AudioObjectGetPropertyData(device, &address, 0, nil, &size, &mute)
        guard status == noErr else { return nil }
        return mute != 0
    }

    static func setMute(_ muted: Bool, device: AudioDeviceID) -> Bool {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyMute,
            mScope: kAudioObjectPropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )
        var value: UInt32 = muted ? 1 : 0
        let size = UInt32(MemoryLayout<UInt32>.size)
        return AudioObjectSetPropertyData(device, &address, 0, nil, size, &value) == noErr
    }

    static func getVolume(device: AudioDeviceID) -> Float32? {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwareServiceDeviceProperty_VirtualMainVolume,
            mScope: kAudioDevicePropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )
        guard AudioObjectHasProperty(device, &address) else { return nil }
        var vol: Float32 = 0
        var size = UInt32(MemoryLayout<Float32>.size)
        let status = AudioObjectGetPropertyData(device, &address, 0, nil, &size, &vol)
        guard status == noErr else { return nil }
        return vol
    }

    static func setVolume(_ volume: Float32, device: AudioDeviceID) -> Bool {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwareServiceDeviceProperty_VirtualMainVolume,
            mScope: kAudioDevicePropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )
        var vol = max(0, min(1, volume))
        let size = UInt32(MemoryLayout<Float32>.size)
        return AudioObjectSetPropertyData(device, &address, 0, nil, size, &vol) == noErr
    }
}

final class SystemController {
    typealias AsyncTaskCompletion = (_ label: String, _ success: Bool, _ detail: String?, _ durationMs: Int) -> Void

    private var savedVolume: Float32? = nil
    private var savedMuted: Bool? = nil
    private var savedOsascriptVolume: Int? = nil
    private(set) var hiddenBundleIds: [String] = []
    private let audioQueue = DispatchQueue(label: "local.etc.deskswitch.audio")

    static func isLockScreenAPIAvailable() -> Bool {
        let path = "/System/Library/PrivateFrameworks/login.framework/Versions/Current/login"
        guard let handle = dlopen(path, RTLD_LAZY) else { return false }
        return dlsym(handle, "SACLockScreenImmediate") != nil
    }

    func runAction(
        profile: ActionProfile,
        blacklist: [String],
        whitelist: String?,
        dryRun: Bool = false,
        onAsyncComplete: AsyncTaskCompletion? = nil
    ) -> ActionExecutionResult {
        let start = CFAbsoluteTimeGetCurrent()
        var parts: [String] = []
        var warnings: [String] = []
        var hiddenCount = 0
        var changedPrivacy = false

        if !profile.hasAnyAction {
            warnings.append("当前方案未启用任何动作")
        }

        if profile.muteAudio {
            if !dryRun {
                muteAndSaveVolume()
            }
            parts.append("静音")
            changedPrivacy = true
        }

        if profile.hideBlacklistApps {
            if blacklist.isEmpty {
                warnings.append("隐藏应用名单为空")
            } else if dryRun {
                parts.append("隐藏已选应用(\(blacklist.count))")
                changedPrivacy = true
            } else {
                let targets = Set(blacklist)
                let running = NSWorkspace.shared.runningApplications
                var newlyHidden: [String] = []
                for app in running where app.activationPolicy == .regular {
                    guard let bid = app.bundleIdentifier, targets.contains(bid) else { continue }
                    if !app.isHidden && app.hide() {
                        newlyHidden.append(bid)
                    }
                }
                for bid in newlyHidden where !hiddenBundleIds.contains(bid) {
                    hiddenBundleIds.append(bid)
                }
                hiddenCount = newlyHidden.count
                parts.append("隐藏\(newlyHidden.count)应用")
                changedPrivacy = true
            }
        }

        if profile.activateWhitelistApp {
            if let wId = whitelist, !wId.isEmpty {
                if dryRun {
                    parts.append("置顶工作应用")
                } else if let app = NSWorkspace.shared.runningApplications.first(where: { $0.bundleIdentifier == wId }) {
                    app.unhide()
                    app.activate()
                    parts.append("置顶\(app.localizedName ?? "应用")")
                } else {
                    warnings.append("目标工作应用未运行")
                }
            } else {
                warnings.append("未选择目标工作应用")
            }
        }

        let shortcut = profile.shortcutName.trimmingCharacters(in: .whitespacesAndNewlines)
        if !shortcut.isEmpty {
            parts.append("指令:\(shortcut)")
            if !dryRun {
                runProcess(
                    label: "快捷指令「\(shortcut)」",
                    executable: "/usr/bin/shortcuts",
                    arguments: ["run", shortcut],
                    onComplete: onAsyncComplete
                )
            }
        }

        let cmd = profile.shellCommand.trimmingCharacters(in: .whitespacesAndNewlines)
        if !cmd.isEmpty {
            parts.append("Shell命令")
            if !dryRun {
                runProcess(
                    label: "Shell 命令",
                    executable: "/bin/zsh",
                    arguments: ["-c", cmd],
                    onComplete: onAsyncComplete
                )
            }
        }

        if profile.sleepDisplay && !profile.lockScreen {
            parts.append("息屏")
            if !dryRun {
                sleepMacDisplay()
            }
        }

        if profile.lockScreen {
            parts.append("锁屏")
            if !dryRun {
                lockMacScreen()
            }
        }

        let elapsedMs = max(0, Int(((CFAbsoluteTimeGetCurrent() - start) * 1000.0).rounded()))
        return ActionExecutionResult(
            profileName: profile.name,
            actions: parts,
            hiddenCount: hiddenCount,
            changedPrivacyScene: changedPrivacy && !profile.lockScreen,
            durationMs: elapsedMs,
            warnings: warnings,
            dryRun: dryRun
        )
    }

    func restoreScene() -> (restoredApps: Int, durationMs: Int) {
        let start = CFAbsoluteTimeGetCurrent()
        restoreVolume()
        let ids = Set(hiddenBundleIds)
        var restored = 0
        if !ids.isEmpty {
            for app in NSWorkspace.shared.runningApplications {
                guard let bid = app.bundleIdentifier, ids.contains(bid) else { continue }
                if app.unhide() { restored += 1 }
            }
        }
        hiddenBundleIds.removeAll()
        let elapsedMs = max(0, Int(((CFAbsoluteTimeGetCurrent() - start) * 1000.0).rounded()))
        return (restored, elapsedMs)
    }

    private func runProcess(
        label: String,
        executable: String,
        arguments: [String],
        onComplete: AsyncTaskCompletion?
    ) {
        DispatchQueue.global(qos: .userInitiated).async {
            let start = CFAbsoluteTimeGetCurrent()
            let proc = Process()
            proc.executableURL = URL(fileURLWithPath: executable)
            proc.arguments = arguments
            let errPipe = Pipe()
            proc.standardOutput = Pipe()
            proc.standardError = errPipe
            do {
                try proc.run()
                proc.waitUntilExit()
                let elapsedMs = max(0, Int(((CFAbsoluteTimeGetCurrent() - start) * 1000.0).rounded()))
                let errData = errPipe.fileHandleForReading.readDataToEndOfFile()
                let firstErr = String(data: errData, encoding: .utf8)?
                    .split(separator: "\n")
                    .first
                    .map(String.init)?
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                let ok = proc.terminationStatus == 0
                let detail = ok ? nil : (firstErr?.isEmpty == false ? firstErr : "退出码 \(proc.terminationStatus)")
                DispatchQueue.main.async {
                    onComplete?(label, ok, detail, elapsedMs)
                }
            } catch {
                let elapsedMs = max(0, Int(((CFAbsoluteTimeGetCurrent() - start) * 1000.0).rounded()))
                DispatchQueue.main.async {
                    onComplete?(label, false, error.localizedDescription, elapsedMs)
                }
            }
        }
    }

    private func sleepMacDisplay() {
        DispatchQueue.global(qos: .userInitiated).async {
            let proc = Process()
            proc.executableURL = URL(fileURLWithPath: "/usr/bin/pmset")
            proc.arguments = ["displaysleepnow"]
            try? proc.run()
        }
    }

    private func muteAndSaveVolume() {
        if let device = CoreAudioVolumeControl.defaultOutputDevice(),
           CoreAudioVolumeControl.supportsMute(device: device) {
            savedMuted = CoreAudioVolumeControl.getMute(device: device)
            savedVolume = CoreAudioVolumeControl.getVolume(device: device)
            if CoreAudioVolumeControl.setMute(true, device: device) {
                return
            }
        }

        // CoreAudio 不可写时回退 osascript
        audioQueue.async { [weak self] in
            guard let self = self else { return }
            if let out = self.runOsascript("output volume of (get volume settings) & \",\" & output muted of (get volume settings)") {
                let parts = out.split(separator: ",")
                if parts.count == 2 {
                    if let v = Int(parts[0].trimmingCharacters(in: .whitespaces)) {
                        self.savedOsascriptVolume = v
                    }
                    self.savedMuted = (parts[1].trimmingCharacters(in: .whitespaces) == "true")
                }
            }
            _ = self.runOsascript("set volume with output muted")
        }
    }

    private func restoreVolume() {
        let wasMuted = savedMuted ?? false
        if let device = CoreAudioVolumeControl.defaultOutputDevice(),
           CoreAudioVolumeControl.supportsMute(device: device) {
            if !wasMuted {
                _ = CoreAudioVolumeControl.setMute(false, device: device)
                if let vol = savedVolume {
                    _ = CoreAudioVolumeControl.setVolume(vol, device: device)
                }
            }
            savedVolume = nil
            savedMuted = nil
            savedOsascriptVolume = nil
            return
        }

        let fallbackVol = savedOsascriptVolume
        savedVolume = nil
        savedMuted = nil
        savedOsascriptVolume = nil
        audioQueue.async { [weak self] in
            guard let self = self else { return }
            if let v = fallbackVol, !wasMuted {
                _ = self.runOsascript("set volume output volume \(v) without output muted")
            } else if !wasMuted {
                _ = self.runOsascript("set volume without output muted")
            }
        }
    }

    private func runOsascript(_ script: String) -> String? {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        proc.arguments = ["-e", script]
        let pipe = Pipe()
        proc.standardOutput = pipe
        proc.standardError = Pipe()
        do {
            try proc.run()
            proc.waitUntilExit()
            guard proc.terminationStatus == 0 else { return nil }
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            return String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines)
        } catch {
            return nil
        }
    }

    private func lockMacScreen() {
        let path = "/System/Library/PrivateFrameworks/login.framework/Versions/Current/login"
        if let handle = dlopen(path, RTLD_LAZY),
           let sym = dlsym(handle, "SACLockScreenImmediate") {
            typealias LockFn = @convention(c) () -> Void
            let fn = unsafeBitCast(sym, to: LockFn.self)
            fn()
            return
        }
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/pmset")
        proc.arguments = ["displaysleepnow"]
        try? proc.run()
    }
}
