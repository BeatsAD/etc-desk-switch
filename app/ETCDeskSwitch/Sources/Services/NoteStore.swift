import Foundation

enum NoteStore {
    static func expandPath(_ raw: String) -> String {
        (raw as NSString).expandingTildeInPath
    }

    static func resolveFileURL(config: AppConfig, date: Date = Date()) -> URL {
        switch config.noteMode {
        case .daily:
            let dir = expandPath(config.noteDirectory.trimmingCharacters(in: .whitespacesAndNewlines))
            let base = dir.isEmpty ? expandPath("~/Documents/ETC桌面开关") : dir
            let name = "\(TimeHelper.dateKey(date)).md"
            return URL(fileURLWithPath: base, isDirectory: true).appendingPathComponent(name)
        case .single:
            let path = expandPath(config.singleFilePath.trimmingCharacters(in: .whitespacesAndNewlines))
            let finalPath = path.isEmpty ? expandPath("~/Documents/ETC桌面开关/打卡记录.md") : path
            return URL(fileURLWithPath: finalPath)
        }
    }

    static func formatLine(
        template: String,
        date: Date,
        ruleName: String,
        modeName: String,
        rssi: Int?,
        note: String
    ) -> String {
        let rssiText = rssi.map { "\($0) dBm" } ?? "手动"
        return template
            .replacingOccurrences(of: "{DATE}", with: TimeHelper.dateKey(date))
            .replacingOccurrences(of: "{TIME}", with: TimeHelper.timeHMS(date))
            .replacingOccurrences(of: "{RULE}", with: ruleName)
            .replacingOccurrences(of: "{MODE}", with: modeName)
            .replacingOccurrences(of: "{RSSI}", with: rssiText)
            .replacingOccurrences(of: "{NOTE}", with: note)
    }

    static func insertLine(into content: String, anchor: String, line: String) -> String {
        let trimmedAnchor = anchor.trimmingCharacters(in: .whitespacesAndNewlines)
        if content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            if trimmedAnchor.isEmpty {
                return "\(line)\n"
            }
            return "\(trimmedAnchor)\n\(line)\n"
        }

        guard !trimmedAnchor.isEmpty else {
            let suffix = content.hasSuffix("\n") ? "" : "\n"
            return content + suffix + line + "\n"
        }

        var lines = content.components(separatedBy: "\n")
        if let headingIdx = lines.firstIndex(where: { $0.trimmingCharacters(in: .whitespaces) == trimmedAnchor }) {
            let anchorLevel = trimmedAnchor.prefix(while: { $0 == "#" }).count
            var sectionEnd = lines.count
            if anchorLevel > 0 {
                for i in (headingIdx + 1)..<lines.count {
                    let t = lines[i].trimmingCharacters(in: .whitespaces)
                    if t.hasPrefix("#") {
                        let lvl = t.prefix(while: { $0 == "#" }).count
                        if lvl > 0 && lvl <= anchorLevel && (t.dropFirst(lvl).first == " " || t.dropFirst(lvl).isEmpty) {
                            sectionEnd = i
                            break
                        }
                    }
                }
            }
            var insertAt = headingIdx + 1
            for i in stride(from: sectionEnd - 1, through: headingIdx + 1, by: -1) {
                if !lines[i].trimmingCharacters(in: .whitespaces).isEmpty {
                    insertAt = i + 1
                    break
                }
            }
            lines.insert(line, at: insertAt)
            let joined = lines.joined(separator: "\n")
            return joined.hasSuffix("\n") ? joined : joined + "\n"
        }

        let suffix = content.hasSuffix("\n\n") ? "" : (content.hasSuffix("\n") ? "\n" : "\n\n")
        return content + suffix + trimmedAnchor + "\n" + line + "\n"
    }

    static func readText(url: URL) -> String {
        (try? String(contentsOf: url, encoding: .utf8)) ?? ""
    }

    static func writeText(_ text: String, to url: URL) throws {
        let fm = FileManager.default
        try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try text.write(to: url, atomically: true, encoding: .utf8)
    }

    @discardableResult
    static func appendEntry(
        config: AppConfig,
        date: Date,
        ruleName: String,
        rssi: Int?,
        note: String
    ) throws -> (url: URL, line: String) {
        let url = resolveFileURL(config: config, date: date)
        let existing = readText(url: url)
        let line = formatLine(
            template: config.lineTemplate,
            date: date,
            ruleName: ruleName,
            modeName: config.mode.title,
            rssi: rssi,
            note: note
        )
        let updated = insertLine(into: existing, anchor: config.anchorHeading, line: line)
        try writeText(updated, to: url)
        return (url, line)
    }
}
