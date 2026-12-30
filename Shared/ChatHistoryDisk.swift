import Foundation

// Append-only journal avoids rewriting a large history and avoids the watchOS
// UserDefaults size limit. Each line is a complete, independently decodable turn.
struct ChatHistoryDisk {
    private var file: URL {
        get throws {
            var root = try FileManager.default.url(for: .applicationSupportDirectory,
                in: .userDomainMask, appropriateFor: nil, create: true)
            root.appendPathComponent("StarTalk", isDirectory: true)
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            try? root.setResourceValues(values)
            return root.appendingPathComponent("history-v3.jsonl")
        }
    }

    func load() throws -> [ChatTurn]? {
        let url = try file
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        let data = try Data(contentsOf: url)
        let decoder = JSONDecoder()
        return data.split(separator: 10).compactMap { try? decoder.decode(ChatTurn.self, from: Data($0)) }
    }

    func replace(with turns: [ChatTurn]) throws {
        let encoder = JSONEncoder()
        var data = Data()
        for turn in turns {
            data.append(try encoder.encode(turn))
            data.append(10)
        }
        try data.write(to: file, options: .atomic)
    }

    func append(_ turn: ChatTurn) throws {
        let url = try file
        var data = try JSONEncoder().encode(turn)
        data.append(10)
        if !FileManager.default.fileExists(atPath: url.path) {
            try data.write(to: url, options: .atomic)
            return
        }
        let handle = try FileHandle(forWritingTo: url)
        defer { try? handle.close() }
        try handle.seekToEnd()
        try handle.write(contentsOf: data)
    }

    func clear() throws {
        let url = try file
        if FileManager.default.fileExists(atPath: url.path) { try FileManager.default.removeItem(at: url) }
    }
}
