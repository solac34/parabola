import Foundation

/// A task on disk: where its folder is and what its task.md says.
public struct StoredTask {
    public let folder: URL
    public var document: TaskDocument

    public init(folder: URL, document: TaskDocument) {
        self.folder = folder
        self.document = document
    }

    public var file: URL { folder.appendingPathComponent("task.md") }
    public var front: TaskFrontmatter { document.front }
}

public enum TaskStoreError: Error, CustomStringConvertible {
    case notFound(String)
    case unknownProject(String)

    public var description: String {
        switch self {
        case .notFound(let id): return "no task with id \(id)"
        case .unknownProject(let key): return "project \(key) is not in config/projects.yaml"
        }
    }
}

/// Reads and writes the working copies under tasks/<project>/<id>-<slug>/.
public struct TaskStore {
    public let root: URL

    public init(root: URL) {
        self.root = root
    }

    public var tasksDirectory: URL { root.appendingPathComponent("tasks") }

    /// Finds the Parabola root: an explicit path, then PARABOLA_ROOT, then the
    /// nearest parent of the current directory that has config/levels.yaml.
    public static func locateRoot(explicit: String? = nil) -> URL? {
        let fm = FileManager.default
        if let path = explicit ?? ProcessInfo.processInfo.environment["PARABOLA_ROOT"] {
            return URL(fileURLWithPath: path).standardizedFileURL
        }
        var dir = URL(fileURLWithPath: fm.currentDirectoryPath).standardizedFileURL
        while true {
            if fm.fileExists(atPath: dir.appendingPathComponent("config/levels.yaml").path) { return dir }
            let parent = dir.deletingLastPathComponent()
            if parent.path == dir.path { return nil }
            dir = parent
        }
    }

    /// Every task that parses. A folder with a broken task.md is skipped and reported, not fatal.
    public func all() -> (tasks: [StoredTask], problems: [String]) {
        let fm = FileManager.default
        var tasks: [StoredTask] = []
        var problems: [String] = []
        let projects = (try? fm.contentsOfDirectory(at: tasksDirectory, includingPropertiesForKeys: nil)) ?? []
        for project in projects where project.hasDirectoryPath {
            let folders = (try? fm.contentsOfDirectory(at: project, includingPropertiesForKeys: nil)) ?? []
            for folder in folders where folder.hasDirectoryPath {
                let file = folder.appendingPathComponent("task.md")
                guard fm.fileExists(atPath: file.path) else { continue }
                do {
                    let text = try String(contentsOf: file, encoding: .utf8)
                    tasks.append(StoredTask(folder: folder, document: try TaskDocument.parse(text)))
                } catch {
                    problems.append("\(folder.lastPathComponent): \(error)")
                }
            }
        }
        return (tasks.sorted { $0.front.id < $1.front.id }, problems)
    }

    public func find(id: String) throws -> StoredTask {
        guard let task = all().tasks.first(where: { $0.front.id.caseInsensitiveCompare(id) == .orderedSame }) else {
            throw TaskStoreError.notFound(id)
        }
        return task
    }

    public func save(_ task: StoredTask) throws {
        try task.document.render().write(to: task.file, atomically: true, encoding: .utf8)
    }

    /// The next free id: the highest existing number plus one, counted across all projects.
    public func nextID() -> String {
        let highest = all().tasks.compactMap { Int($0.front.id.dropFirst(2)) }.max() ?? 0
        return String(format: "T-%04d", highest + 1)
    }

    /// Creates a task the way the app does: status inbox, the request kept word for word.
    public func create(project: String, title: String, request: String, priority: String = "p2",
                       now: Date = Date()) throws -> StoredTask {
        guard try ProjectsConfig.load(root: root).projects[project] != nil else {
            throw TaskStoreError.unknownProject(project)
        }
        let id = nextID()
        let folder = tasksDirectory
            .appendingPathComponent(project)
            .appendingPathComponent("\(id)-\(Self.slug(title))")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let stamp = Timestamp.string(now)
        let front = TaskFrontmatter(id: id, title: title, project: project, priority: priority, created: stamp, updated: stamp)
        let quoted = request
            .split(separator: "\n", omittingEmptySubsequences: false)
            .map { "> \($0)" }
            .joined(separator: "\n")
        let body = "\n# \(title)\n\n## Request\n\n\(quoted)\n"
        let task = StoredTask(folder: folder, document: TaskDocument(front: front, body: body))
        try save(task)
        return task
    }

    /// A few lowercase words joined with hyphens. Set once, never renamed.
    static func slug(_ title: String) -> String {
        let words = title.lowercased()
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { !$0.isEmpty && $0.unicodeScalars.allSatisfy { $0.isASCII } }
        let slug = words.prefix(5).joined(separator: "-")
        return slug.isEmpty ? "task" : slug
    }
}
