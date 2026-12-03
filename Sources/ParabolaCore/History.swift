import Foundation

/// One step in a task's life, as the app's history list shows it.
public struct HistoryEntry: Codable, Equatable {
    public var at: String
    /// triage, run, review, pr, posted, sent back, approved, answered, retried, cancelled
    public var step: String
    public var vendor: String?
    public var model: String?
    public var seconds: Int?
    public var ok: Bool
    public var note: String

    public init(at: Date = Date(), step: String, vendor: String? = nil, model: String? = nil,
                seconds: Int? = nil, ok: Bool = true, note: String = "") {
        self.at = Timestamp.string(at)
        self.step = step
        self.vendor = vendor
        self.model = model
        self.seconds = seconds
        self.ok = ok
        self.note = note
    }
}

/// An append-only journal in runs/history.jsonl. It sits next to the run logs, so it
/// stays on this machine like them.
public enum History {
    static func file(_ task: StoredTask) -> URL { task.folder.appendingPathComponent("runs/history.jsonl") }

    public static func append(_ entry: HistoryEntry, to task: StoredTask) {
        let runs = task.folder.appendingPathComponent("runs")
        try? FileManager.default.createDirectory(at: runs, withIntermediateDirectories: true)
        guard let data = try? JSONEncoder().encode(entry), let json = String(data: data, encoding: .utf8) else { return }
        let line = Data((json + "\n").utf8)
        let url = file(task)
        if let handle = try? FileHandle(forWritingTo: url) {
            handle.seekToEndOfFile()
            handle.write(line)
            try? handle.close()
        } else {
            try? line.write(to: url)
        }
    }

    public static func read(_ task: StoredTask) -> [HistoryEntry] {
        if let text = try? String(contentsOf: file(task), encoding: .utf8) {
            return text.split(separator: "\n").compactMap { try? JSONDecoder().decode(HistoryEntry.self, from: Data($0.utf8)) }
        }
        // A task from before the journal: rebuild the steps from the run log names.
        // Whether each step went well is not in a file name, so it is left as ok.
        let names = (try? FileManager.default.contentsOfDirectory(atPath: task.folder.appendingPathComponent("runs").path)) ?? []
        return names.filter { $0.hasSuffix(".json") }.sorted().compactMap { name in
            let parts = name.dropLast(5).split(separator: "-")
            guard parts.count >= 4 else { return nil }
            let clock = parts[2].dropFirst(3)   // "03T150714Z" -> "150714Z"
            guard clock.count >= 6 else { return nil }
            let c = Array(clock)
            var entry = HistoryEntry(step: String(parts[3]), vendor: parts.count > 4 ? String(parts[4]) : nil)
            entry.at = "\(parts[0])-\(parts[1])-\(parts[2].prefix(2))T\(c[0])\(c[1]):\(c[2])\(c[3]):\(c[4])\(c[5])Z"
            return entry
        }
    }
}
