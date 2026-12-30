import Foundation

struct HistoryBackup: Codable {
    let formatVersion: Int
    let id: UUID
    let created: Date
    let endpoint: String
    let model: String
    let turns: [ChatTurn]

    init(config: RelayConfig, turns: [ChatTurn]) throws {
        formatVersion = 1
        id = UUID()
        created = Date()
        endpoint = try config.endpoint().absoluteString
        model = config.model
        self.turns = turns
        try validate()
    }

    func validate() throws {
        guard formatVersion == 1, !turns.isEmpty, !model.isEmpty,
              URLComponents(string: endpoint)?.scheme == "https",
              URLComponents(string: endpoint)?.user == nil,
              URLComponents(string: endpoint)?.password == nil,
              URLComponents(string: endpoint)?.query == nil,
              URLComponents(string: endpoint)?.fragment == nil,
              turns.allSatisfy({ ["user", "assistant"].contains($0.role) }),
              Set(turns.map(\.id)).count == turns.count else {
            throw BackupError.invalid
        }
    }

    func mayRestore(to config: RelayConfig) -> Bool {
        (try? config.endpoint().absoluteString) == endpoint && config.model == model
    }
}

struct HistoryBackupInfo: Equatable {
    let id: UUID
    let created: Date
    let count: Int

    init(_ backup: HistoryBackup) {
        id = backup.id
        created = backup.created
        count = backup.turns.count
    }
}

enum BackupError: LocalizedError {
    case invalid, tooLarge, noBackup, differentAPI
    var errorDescription: String? {
        switch self {
        case .invalid: return "备份格式不正确或没有聊天记录。"
        case .tooLarge: return "备份超过本地传输安全上限（64MB）。原聊天历史不受影响。"
        case .noBackup: return "还没有可恢复的聊天备份。"
        case .differentAPI: return "请先配置与备份相同的 API 地址和模型，避免将旧记录发送到不同服务。"
        }
    }
}

// A separate private file in the app's sandbox. Only chat records and the
// configured endpoint/model are included: never the API key or memory settings.
struct HistoryBackupStore {
    static let maxBytes = 64 * 1024 * 1024

    private var directory: URL {
        get throws {
            var url = try FileManager.default.url(for: .applicationSupportDirectory,
                in: .userDomainMask, appropriateFor: nil, create: true)
            url.appendPathComponent("StarTalkBackups", isDirectory: true)
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            try? url.setResourceValues(values)
            return url
        }
    }

    func currentURL() throws -> URL { try directory.appendingPathComponent("latest.json") }
    func outgoingURL(id: UUID) throws -> URL { try directory.appendingPathComponent("outgoing-\(id.uuidString).json") }

    static func read(from url: URL) throws -> HistoryBackup {
        let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
        guard size <= maxBytes else { throw BackupError.tooLarge }
        let data = try Data(contentsOf: url)
        guard data.count <= maxBytes else { throw BackupError.tooLarge }
        let result = try JSONDecoder().decode(HistoryBackup.self, from: data)
        try result.validate()
        return result
    }

    func current() throws -> HistoryBackup? {
        let url = try currentURL()
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        return try Self.read(from: url)
    }

    func stage(_ backup: HistoryBackup) throws -> URL {
        try backup.validate()
        let data = try JSONEncoder().encode(backup)
        guard data.count <= Self.maxBytes else { throw BackupError.tooLarge }
        let url = try outgoingURL(id: backup.id)
        try data.write(to: url, options: .atomic)
        return url
    }

    // Call synchronously in WCSession's file delegate before the temporary
    // received file disappears; older queued backups cannot overwrite newer ones.
    func accept(file: URL) throws -> HistoryBackupInfo {
        let backup = try Self.read(from: file)
        if let existing = try? current(), existing.created > backup.created {
            return HistoryBackupInfo(existing)
        }
        let data = try JSONEncoder().encode(backup)
        try data.write(to: currentURL(), options: .atomic)
        return HistoryBackupInfo(backup)
    }

    func removeCurrent() throws {
        let url = try currentURL()
        if FileManager.default.fileExists(atPath: url.path) { try FileManager.default.removeItem(at: url) }
    }

    func cleanupOutgoing(id: UUID) {
        if let url = try? outgoingURL(id: id) { try? FileManager.default.removeItem(at: url) }
    }
}
