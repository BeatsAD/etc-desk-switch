import AppKit
import Foundation

struct InstalledAppInfo: Identifiable, Hashable {
    var id: String { bundleId }
    let bundleId: String
    let name: String
    let path: String
}

enum InstalledAppScanner {
    static let excludedBundleId = "local.etc.obu.deskswitch"

    static func scan() -> [InstalledAppInfo] {
        var map: [String: InstalledAppInfo] = [:]
        let fm = FileManager.default
        let roots: [URL] = [
            URL(fileURLWithPath: "/Applications", isDirectory: true),
            URL(fileURLWithPath: NSHomeDirectory(), isDirectory: true).appendingPathComponent("Applications", isDirectory: true),
            URL(fileURLWithPath: "/System/Applications", isDirectory: true)
        ]

        func registerApp(at url: URL) {
            guard url.pathExtension.lowercased() == "app" else { return }
            guard let bundle = Bundle(url: url),
                  let bid = bundle.bundleIdentifier,
                  bid != excludedBundleId else { return }
            if map[bid] != nil { return }
            let displayName = (bundle.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String)
                ?? (bundle.object(forInfoDictionaryKey: "CFBundleName") as? String)
                ?? url.deletingPathExtension().lastPathComponent
            let trimmed = displayName.trimmingCharacters(in: .whitespacesAndNewlines)
            map[bid] = InstalledAppInfo(
                bundleId: bid,
                name: trimmed.isEmpty ? url.deletingPathExtension().lastPathComponent : trimmed,
                path: url.path
            )
        }

        for root in roots {
            guard let entries = try? fm.contentsOfDirectory(
                at: root,
                includingPropertiesForKeys: [.isDirectoryKey],
                options: [.skipsHiddenFiles]
            ) else { continue }
            for entry in entries {
                if entry.pathExtension.lowercased() == "app" {
                    registerApp(at: entry)
                } else {
                    var isDir: ObjCBool = false
                    if fm.fileExists(atPath: entry.path, isDirectory: &isDir), isDir.boolValue {
                        if let subEntries = try? fm.contentsOfDirectory(
                            at: entry,
                            includingPropertiesForKeys: nil,
                            options: [.skipsHiddenFiles]
                        ) {
                            for sub in subEntries where sub.pathExtension.lowercased() == "app" {
                                registerApp(at: sub)
                            }
                        }
                    }
                }
            }
        }

        for running in NSWorkspace.shared.runningApplications where running.activationPolicy == .regular {
            guard let bid = running.bundleIdentifier,
                  bid != excludedBundleId,
                  let url = running.bundleURL,
                  map[bid] == nil else { continue }
            let name = running.localizedName ?? url.deletingPathExtension().lastPathComponent
            map[bid] = InstalledAppInfo(bundleId: bid, name: name, path: url.path)
        }

        return map.values.sorted {
            $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
        }
    }
}

final class AppIconCache {
    static let shared = AppIconCache()
    private let cache = NSCache<NSString, NSImage>()
    private let prewarmQueue = DispatchQueue(label: "local.etc.deskswitch.icon-cache", qos: .utility)

    init() {
        cache.countLimit = 256
    }

    func icon(for path: String) -> NSImage {
        let key = path as NSString
        if let img = cache.object(forKey: key) {
            return img
        }
        let img = NSWorkspace.shared.icon(forFile: path)
        img.size = NSSize(width: 18, height: 18)
        cache.setObject(img, forKey: key)
        return img
    }

    func prewarm(apps: [InstalledAppInfo]) {
        prewarmQueue.async { [weak self] in
            guard let self = self else { return }
            for app in apps {
                let key = app.path as NSString
                if self.cache.object(forKey: key) == nil {
                    let img = NSWorkspace.shared.icon(forFile: app.path)
                    img.size = NSSize(width: 18, height: 18)
                    self.cache.setObject(img, forKey: key)
                }
            }
        }
    }
}
