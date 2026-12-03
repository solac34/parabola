import Foundation
import SQLite3

public enum DatabaseError: Error, CustomStringConvertible {
    case sqlite(String)
    case invalid(String)

    public var description: String {
        switch self {
        case .sqlite(let message): return "database: \(message)"
        case .invalid(let message): return message
        }
    }
}

/// Projects, sections and repos in a local SQLite file, `state/parabola.sqlite` under the
/// Parabola root. It is not committed: it lists folders on this machine. The app writes it,
/// the CLI and the hourly tick read it.
public final class ProjectDatabase {
    private var db: OpaquePointer?
    public let url: URL

    public static func location(root: URL) -> URL {
        root.appendingPathComponent("state/parabola.sqlite")
    }

    /// Opens the database, creating it from config/projects.yaml the first time.
    /// An empty database is seeded too, not only a new file, so a first start that failed
    /// halfway does not leave every project hidden behind an empty table.
    @discardableResult
    public static func bootstrap(root: URL) throws -> ProjectDatabase {
        let database = try ProjectDatabase(url: location(root: root))
        if try database.isEmpty, FileManager.default.fileExists(atPath: root.appendingPathComponent("config/projects.yaml").path) {
            try database.importConfig(try ProjectsConfig.loadYAML(root: root))
        }
        return database
    }

    public var isEmpty: Bool {
        get throws { try query("SELECT COUNT(*) FROM projects") { $0.int(0) }.first == 0 }
    }

    public init(url: URL) throws {
        self.url = url
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        guard sqlite3_open(url.path, &db) == SQLITE_OK else { throw DatabaseError.sqlite("cannot open \(url.path)") }
        try execute("PRAGMA foreign_keys = ON")
        try execute("""
        CREATE TABLE IF NOT EXISTS settings (key TEXT PRIMARY KEY, value TEXT NOT NULL);
        CREATE TABLE IF NOT EXISTS sections (
            name TEXT PRIMARY KEY,
            position INTEGER NOT NULL
        );
        CREATE TABLE IF NOT EXISTS projects (
            key TEXT PRIMARY KEY,
            name TEXT NOT NULL,
            section TEXT REFERENCES sections(name) ON DELETE SET NULL ON UPDATE CASCADE,
            position INTEGER NOT NULL,
            created TEXT NOT NULL
        );
        CREATE TABLE IF NOT EXISTS repos (
            project_key TEXT NOT NULL REFERENCES projects(key) ON DELETE CASCADE,
            name TEXT NOT NULL,
            path TEXT NOT NULL,
            github TEXT,
            default_branch TEXT NOT NULL,
            docs_path TEXT NOT NULL,
            ai_docs TEXT NOT NULL,
            allowed_commands TEXT NOT NULL,
            position INTEGER NOT NULL,
            PRIMARY KEY (project_key, name)
        );
        """)
    }

    deinit { sqlite3_close(db) }

    // MARK: Reading

    public func load() throws -> ProjectsConfig {
        let sections = try query("SELECT name FROM sections ORDER BY position, name") { row in row.text(0) ?? "" }
        var repos: [String: [RepoConfig]] = [:]
        try query("SELECT project_key, name, path, github, default_branch, docs_path, ai_docs, allowed_commands FROM repos ORDER BY position") { row in
            let repo = RepoConfig(name: row.text(1) ?? "", path: row.text(2) ?? "", github: row.text(3),
                                  defaultBranch: row.text(4) ?? "main", docsPath: row.text(5) ?? "docs/tasks",
                                  aiDocs: Self.decodeList(row.text(6)), allowedCommands: Self.decodeList(row.text(7)))
            repos[row.text(0) ?? "", default: []].append(repo)
        }
        var projects: [String: ProjectConfig] = [:]
        try query("SELECT key, name, section FROM projects ORDER BY position, name") { row in
            let key = row.text(0) ?? ""
            projects[key] = ProjectConfig(key: key, name: row.text(1) ?? key, section: row.text(2), repos: repos[key] ?? [])
        }
        let worktrees = try setting("worktrees_dir").map { URL(fileURLWithPath: ($0 as NSString).expandingTildeInPath) }
        return ProjectsConfig(projects: projects, sections: sections, worktreesDirectory: worktrees)
    }

    public func setting(_ key: String) throws -> String? {
        try query("SELECT value FROM settings WHERE key = ?", [key]) { $0.text(0) }.first ?? nil
    }

    /// Every setting at once. Setup writes them, the runner and the app read them.
    public func settings() throws -> [String: String] {
        var all: [String: String] = [:]
        try query("SELECT key, value FROM settings") { row in all[row.text(0) ?? ""] = row.text(1) ?? "" }
        return all
    }

    /// Writes a setting, or removes it when the value is nil.
    public func setSetting(_ key: String, _ value: String?) throws {
        if let value {
            try execute("INSERT OR REPLACE INTO settings (key, value) VALUES (?, ?)", [key, value])
        } else {
            try execute("DELETE FROM settings WHERE key = ?", [key])
        }
    }

    /// Settings without opening a database that does not exist yet. Empty before setup.
    public static func settings(root: URL) -> [String: String] {
        let url = location(root: root)
        guard FileManager.default.fileExists(atPath: url.path), let db = try? ProjectDatabase(url: url) else { return [:] }
        return (try? db.settings()) ?? [:]
    }

    // MARK: Writing

    public func importConfig(_ config: ProjectsConfig) throws {
        try transaction {
            for section in config.sections { try addSection(section) }
            for project in config.projects.values.sorted(by: { $0.name < $1.name }) { try saveProject(project) }
            try execute("INSERT OR REPLACE INTO settings (key, value) VALUES ('worktrees_dir', ?)", [config.worktreesDirectory.path])
        }
    }

    public func addSection(_ name: String) throws {
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { throw DatabaseError.invalid("A section needs a name.") }
        let next = try query("SELECT COALESCE(MAX(position), -1) + 1 FROM sections") { $0.int(0) }.first ?? 0
        try execute("INSERT OR IGNORE INTO sections (name, position) VALUES (?, ?)", [clean, next])
    }

    public func renameSection(_ old: String, to new: String) throws {
        let clean = new.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { throw DatabaseError.invalid("A section needs a name.") }
        try execute("UPDATE sections SET name = ? WHERE name = ?", [clean, old])
    }

    /// Deleting a section keeps its projects. They move back under Projects.
    public func deleteSection(_ name: String) throws {
        try execute("DELETE FROM sections WHERE name = ?", [name])
    }

    /// Creates or updates a project and replaces its repos with the ones given.
    public func saveProject(_ project: ProjectConfig) throws {
        guard !project.repos.isEmpty else { throw DatabaseError.invalid("A project needs at least one repo.") }
        let names = project.repos.map(\.name)
        guard Set(names).count == names.count else { throw DatabaseError.invalid("Two repos in a project can't have the same name.") }
        if let section = project.section { try addSection(section) }
        try transaction {
            let exists = try query("SELECT 1 FROM projects WHERE key = ?", [project.key]) { $0.int(0) }.isEmpty == false
            if exists {
                try execute("UPDATE projects SET name = ?, section = ? WHERE key = ?", [project.name, project.section, project.key])
            } else {
                let next = try query("SELECT COALESCE(MAX(position), -1) + 1 FROM projects") { $0.int(0) }.first ?? 0
                try execute("INSERT INTO projects (key, name, section, position, created) VALUES (?, ?, ?, ?, ?)",
                            [project.key, project.name, project.section, next, Timestamp.string(Date())])
            }
            try execute("DELETE FROM repos WHERE project_key = ?", [project.key])
            for (position, repo) in project.repos.enumerated() {
                try execute("""
                INSERT INTO repos (project_key, name, path, github, default_branch, docs_path, ai_docs, allowed_commands, position)
                VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)
                """, [project.key, repo.name, repo.path, repo.github, repo.defaultBranch, repo.docsPath,
                      Self.encodeList(repo.aiDocs), Self.encodeList(repo.allowedCommands), position])
            }
        }
    }

    public func deleteProject(_ key: String) throws {
        try execute("DELETE FROM projects WHERE key = ?", [key])
    }

    /// A key no other project uses yet, made from the name.
    public func freeKey(for name: String) throws -> String {
        let base = ProjectConfig.key(from: name)
        var candidate = base
        var n = 2
        while try !query("SELECT 1 FROM projects WHERE key = ?", [candidate]) { $0.int(0) }.isEmpty {
            candidate = "\(base)-\(n)"
            n += 1
        }
        return candidate
    }

    // MARK: SQLite plumbing

    struct Row {
        let statement: OpaquePointer?
        func text(_ i: Int32) -> String? {
            guard sqlite3_column_type(statement, i) != SQLITE_NULL, let c = sqlite3_column_text(statement, i) else { return nil }
            return String(cString: c)
        }
        func int(_ i: Int32) -> Int { Int(sqlite3_column_int64(statement, i)) }
    }

    private static let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

    private func prepare(_ sql: String, _ values: [Any?]) throws -> OpaquePointer? {
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK else { throw DatabaseError.sqlite(message) }
        for (index, value) in values.enumerated() {
            let i = Int32(index + 1)
            switch value {
            case nil: sqlite3_bind_null(statement, i)
            case let int as Int: sqlite3_bind_int64(statement, i, Int64(int))
            case let text as String: sqlite3_bind_text(statement, i, text, -1, Self.transient)
            default: sqlite3_bind_text(statement, i, "\(value!)", -1, Self.transient)
            }
        }
        return statement
    }

    private var message: String { String(cString: sqlite3_errmsg(db)) }

    func execute(_ sql: String, _ values: [Any?] = []) throws {
        if values.isEmpty {
            guard sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK else { throw DatabaseError.sqlite(message) }
            return
        }
        let statement = try prepare(sql, values)
        defer { sqlite3_finalize(statement) }
        guard sqlite3_step(statement) == SQLITE_DONE else { throw DatabaseError.sqlite(message) }
    }

    @discardableResult
    func query<T>(_ sql: String, _ values: [Any?] = [], _ map: (Row) throws -> T) throws -> [T] {
        let statement = try prepare(sql, values)
        defer { sqlite3_finalize(statement) }
        var rows: [T] = []
        while true {
            let step = sqlite3_step(statement)
            if step == SQLITE_DONE { break }
            guard step == SQLITE_ROW else { throw DatabaseError.sqlite(message) }
            rows.append(try map(Row(statement: statement)))
        }
        return rows
    }

    private var depth = 0

    /// Nested calls join the outer transaction, so importConfig can call saveProject.
    private func transaction(_ work: () throws -> Void) throws {
        if depth > 0 {
            try work()
            return
        }
        depth += 1
        defer { depth -= 1 }
        try execute("BEGIN")
        do {
            try work()
            try execute("COMMIT")
        } catch {
            try? execute("ROLLBACK")
            throw error
        }
    }

    private static func encodeList(_ list: [String]) -> String {
        (try? String(data: JSONEncoder().encode(list), encoding: .utf8)) ?? "[]"
    }

    private static func decodeList(_ text: String?) -> [String] {
        guard let data = text?.data(using: .utf8) else { return [] }
        return (try? JSONDecoder().decode([String].self, from: data)) ?? []
    }
}
