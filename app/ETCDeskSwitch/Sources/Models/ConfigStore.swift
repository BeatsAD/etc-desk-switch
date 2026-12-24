import Foundation

enum ConfigStore {
    static let configDidChangeNotification = Notification.Name("local.etc.obu.deskswitch.configDidChange")

    static var configURL: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
        return base.appendingPathComponent("ETCDeskSwitch", isDirectory: true)
            .appendingPathComponent("config.json")
    }

    static func load(from url: URL = configURL) -> AppConfig {
        guard let data = try? Data(contentsOf: url) else { return AppConfig() }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return (try? decoder.decode(AppConfig.self, from: data)) ?? AppConfig()
    }

    static func loadStrict(from url: URL = configURL) throws -> AppConfig {
        let data = try Data(contentsOf: url)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode(AppConfig.self, from: data)
    }

    static func save(_ config: AppConfig, to url: URL = configURL) {
        saveSync(config, to: url, notifyObservers: false)
    }

    static func saveSync(
        _ config: AppConfig,
        to url: URL = configURL,
        notifyObservers: Bool = false,
        senderToken: String? = nil
    ) {
        let fm = FileManager.default
        let dir = url.deletingLastPathComponent()
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        guard let data = try? encoder.encode(config) else { return }
        try? data.write(to: url, options: .atomic)
        if notifyObservers {
            DistributedNotificationCenter.default().postNotificationName(
                configDidChangeNotification,
                object: senderToken,
                userInfo: nil,
                deliverImmediately: true
            )
        }
    }
}

final class DebouncedConfigWriter {
    private let queue = DispatchQueue(label: "local.etc.deskswitch.config-writer")
    private let url: URL
    private let debounceInterval: TimeInterval
    private var pendingWorkItem: DispatchWorkItem?
    private var latestConfig: AppConfig?
    private let senderToken: String

    init(url: URL = ConfigStore.configURL, debounceInterval: TimeInterval = 0.15, senderToken: String) {
        self.url = url
        self.debounceInterval = debounceInterval
        self.senderToken = senderToken
    }

    func scheduleSave(_ config: AppConfig) {
        queue.async { [weak self] in
            guard let self = self else { return }
            self.latestConfig = config
            self.pendingWorkItem?.cancel()
            let item = DispatchWorkItem { [weak self] in
                guard let self = self, let snapshot = self.latestConfig else { return }
                self.latestConfig = nil
                self.pendingWorkItem = nil
                ConfigStore.saveSync(snapshot, to: self.url, notifyObservers: false, senderToken: self.senderToken)
            }
            self.pendingWorkItem = item
            self.queue.asyncAfter(deadline: .now() + self.debounceInterval, execute: item)
        }
    }

    func flush() {
        queue.sync {
            pendingWorkItem?.cancel()
            pendingWorkItem = nil
            if let snapshot = latestConfig {
                latestConfig = nil
                ConfigStore.saveSync(snapshot, to: url, notifyObservers: false, senderToken: senderToken)
            }
        }
    }
}
