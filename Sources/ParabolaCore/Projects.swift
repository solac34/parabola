import Foundation
import Yams

/// One git repository inside a project.
public struct RepoConfig: Equatable, Codable, Identifiable {
    /// Unique inside its project. The folder name unless someone changed it.
    public var name: String
    public var path: String
    public var github: String?
    public var defaultBranch: String
    /// Where a task's docs are published inside the repo.
    public var docsPath: String
    /// The project-level docs agents read before working.
    public var aiDocs: [String]
    /// Shell commands an implementing agent may run in this repo's worktree. Prefix match.
    public var allowedCommands: [String]

    public var id: String { name }

    public init(name: String, path: String, github: String? = nil, defaultBranch: String = "main",
                docsPath: String = "docs/tasks", aiDocs: [String] = ["CLAUDE.md", "AGENTS.md"],
                allowedCommands: [String] = []) {
        self.name = name
        self.path = path
        self.github = github
        self.defaultBranch = defaultBranch
        self.docsPath = docsPath
        self.aiDocs = aiDocs
        self.allowedCommands = allowedCommands
    }

    /// Reads what can be read from a checkout: name, GitHub remote, default branch, the AI
    /// docs it has, and the commands its own tooling uses for lint and tests.
    public static func detect(at url: URL) -> RepoConfig {
        let fm = FileManager.default
        func has(_ file: String) -> Bool { fm.fileExists(atPath: url.appendingPathComponent(file).path) }
        func git(_ args: [String]) -> String? {
            (try? Shell.run("git", args, in: url))?.trimmingCharacters(in: .whitespacesAndNewlines)
        }

        var github: String?
        if let remote = git(["remote", "get-url", "origin"]),
           let match = remote.range(of: #"github\.com[:/](.+?)(\.git)?$"#, options: .regularExpression) {
            github = String(remote[match]).replacingOccurrences(of: #"^github\.com[:/]"#, with: "", options: .regularExpression)
                .replacingOccurrences(of: ".git", with: "")
        }
        let branch = git(["symbolic-ref", "--short", "refs/remotes/origin/HEAD"])?
            .replacingOccurrences(of: "origin/", with: "") ?? "main"

        let aiDocs = ["CLAUDE.md", "AGENTS.md"].filter(has)
        var commands: [String] = []
        if has("package.json") {
            let runner = has("pnpm-lock.yaml") ? "pnpm" : has("yarn.lock") ? "yarn" : "npm"
            commands.append("\(runner) install")
            let scripts = (try? Data(contentsOf: url.appendingPathComponent("package.json")))
                .flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }?["scripts"] as? [String: Any] ?? [:]
            for script in ["lint", "test", "typecheck", "build"] where scripts[script] != nil {
                commands.append(runner == "npm" ? "npm run \(script)" : "\(runner) \(script)")
            }
            if has("tsconfig.json") { commands.append(runner == "npm" ? "npx tsc" : "\(runner) exec tsc") }
        }
        if has("Package.swift") { commands += ["swift build", "swift test"] }
        if has("pyproject.toml") || has("requirements.txt") { commands.append("pytest") }

        return RepoConfig(name: url.lastPathComponent, path: url.path, github: github, defaultBranch: branch,
                          aiDocs: aiDocs.isEmpty ? ["CLAUDE.md"] : aiDocs, allowedCommands: commands)
    }
}

/// A project is what the user thinks of as one piece of work: one or more repos that change together.
public struct ProjectConfig: Equatable, Identifiable {
    /// Fixed at creation. It names the folder under tasks/, so it never changes.
    public var key: String
    public var name: String
    /// The sidebar section it sits in. Nil means the default Projects section.
    public var section: String?
    public var repos: [RepoConfig]

    public var id: String { key }

    public init(key: String, name: String, section: String? = nil, repos: [RepoConfig]) {
        self.key = key
        self.name = name
        self.section = section
        self.repos = repos
    }

    public func repo(named name: String) -> RepoConfig? { repos.first { $0.name == name } }

    /// A key from a name: lowercase words joined with hyphens.
    public static func key(from name: String) -> String {
        let words = name.lowercased()
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { !$0.isEmpty && $0.unicodeScalars.allSatisfy(\.isASCII) }
        return words.isEmpty ? "project" : words.joined(separator: "-")
    }
}

/// All projects and sections. Read from the local SQLite file when there is one, otherwise
/// from config/projects.yaml, which is also how the database is seeded the first time.
public struct ProjectsConfig: Equatable {
    public var projects: [String: ProjectConfig]
    /// Sidebar sections in their order. Projects with no section go under Projects.
    public var sections: [String]
    public var worktreesDirectory: URL

    public init(projects: [String: ProjectConfig], sections: [String] = [], worktreesDirectory: URL? = nil) {
        self.projects = projects
        self.sections = sections
        self.worktreesDirectory = worktreesDirectory ?? ProjectsConfig.defaultWorktrees
    }

    public static let defaultWorktrees = URL(fileURLWithPath: ("~/.parabola/worktrees" as NSString).expandingTildeInPath)

    public static func load(root: URL) throws -> ProjectsConfig {
        let database = ProjectDatabase.location(root: root)
        if FileManager.default.fileExists(atPath: database.path) {
            let db = try ProjectDatabase(url: database)
            // An empty database means it was never seeded. The YAML is still the truth then.
            if try !db.isEmpty { return try db.load() }
        }
        return try loadYAML(root: root)
    }

    /// config/projects.yaml. A project there is either one repo written inline, the original
    /// format, or a `repos:` list.
    public static func loadYAML(root: URL) throws -> ProjectsConfig {
        // A fresh clone has only config/projects.example.yaml. No projects until setup adds them.
        let file = root.appendingPathComponent("config/projects.yaml")
        guard FileManager.default.fileExists(atPath: file.path) else { return ProjectsConfig(projects: [:]) }
        let text = try String(contentsOf: file, encoding: .utf8)
        guard let map = try Yams.compose(yaml: text)?.mapping else { return ProjectsConfig(projects: [:]) }
        func string(_ node: Node?, _ key: String) -> String? {
            guard let value = node?.mapping?[Node(key)], value.null == nil else { return nil }
            return value.string
        }
        func strings(_ node: Node?, _ key: String) -> [String] {
            node?.mapping?[Node(key)]?.sequence?.compactMap(\.string) ?? []
        }
        func repo(_ node: Node, fallbackName: String) -> RepoConfig? {
            guard let raw = string(node, "path") else { return nil }
            let path = (raw as NSString).expandingTildeInPath
            let docs = strings(node, "ai_docs")
            return RepoConfig(name: string(node, "repo_name") ?? string(node, "name") ?? fallbackName, path: path,
                              github: string(node, "github"), defaultBranch: string(node, "default_branch") ?? "main",
                              docsPath: string(node, "docs_path") ?? "docs/tasks",
                              aiDocs: docs.isEmpty ? ["CLAUDE.md", "AGENTS.md"] : docs,
                              allowedCommands: strings(node, "allowed_commands"))
        }

        var projects: [String: ProjectConfig] = [:]
        for (keyNode, node) in map[Node("projects")]?.mapping ?? [:] {
            guard let key = keyNode.string else { continue }
            let repos: [RepoConfig]
            if let list = node.mapping?[Node("repos")]?.sequence {
                repos = list.compactMap { repo($0, fallbackName: key) }
            } else {
                // The inline form: the project is one repo, named after the folder.
                let path = ((string(node, "path") ?? "") as NSString).expandingTildeInPath
                repos = repo(node, fallbackName: key).map { r in
                    var r = r
                    r.name = URL(fileURLWithPath: path).lastPathComponent
                    return r
                }.map { [$0] } ?? []
            }
            projects[key] = ProjectConfig(key: key, name: string(node, "name") ?? key, section: string(node, "section"), repos: repos)
        }
        let worktrees = map[Node("worktrees_dir")]?.string.map { URL(fileURLWithPath: ($0 as NSString).expandingTildeInPath) }
        let sections = map[Node("sections")]?.sequence?.compactMap(\.string) ?? []
        return ProjectsConfig(projects: projects, sections: sections, worktreesDirectory: worktrees)
    }
}
