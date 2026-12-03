import Foundation

public struct CommandError: Error, CustomStringConvertible {
    public let command: String
    public let output: String

    public var description: String { "\(command) failed: \(output.trimmingCharacters(in: .whitespacesAndNewlines))" }
}

/// Small wrappers around the command line tools the runner drives itself.
/// Agents never push and never open pull requests. Only this code does.
public enum Shell {
    @discardableResult
    public static func run(_ tool: String, _ args: [String], in dir: URL, timeout: TimeInterval = 300) throws -> String {
        let result = try runProcess("/usr/bin/env", [tool] + args, cwd: dir, timeout: timeout)
        guard result.status == 0, !result.timedOut else {
            throw CommandError(command: "\(tool) \(args.prefix(3).joined(separator: " "))", output: result.stderr + result.stdout)
        }
        return result.stdout
    }

    public static func succeeds(_ tool: String, _ args: [String], in dir: URL) -> Bool {
        (try? run(tool, args, in: dir)) != nil
    }
}

/// The git worktree one task uses in one repo: its own folder, its own branch, cut from
/// the repo's default branch. Nothing here touches the repo's main checkout. A task in a
/// project with several repos gets one of these per repo.
public struct Workspace {
    public let projectKey: String
    public let repo: RepoConfig
    public let folderName: String
    public let directory: URL
    public let branch: String
    /// The ref the branch was cut from. Reviews diff against it.
    public let base: String

    public var repoURL: URL { URL(fileURLWithPath: repo.path) }
    public var docsFolder: URL {
        directory.appendingPathComponent(repo.docsPath).appendingPathComponent(folderName)
    }

    static func fetchBase(_ repo: RepoConfig) -> String {
        let url = URL(fileURLWithPath: repo.path)
        if Shell.succeeds("git", ["remote", "get-url", "origin"], in: url) {
            _ = try? Shell.run("git", ["fetch", "--quiet", "origin", repo.defaultBranch], in: url)
        }
        let remoteRef = "origin/\(repo.defaultBranch)"
        return Shell.succeeds("git", ["rev-parse", "--verify", "--quiet", remoteRef], in: url) ? remoteRef : repo.defaultBranch
    }

    /// Where the worktree of `repo` for `task` lives. A task made before projects could hold
    /// several repos has its single worktree one level up, and that one is still used.
    static func location(task: StoredTask, repo: RepoConfig, projects: ProjectsConfig) -> URL {
        let taskDir = projects.worktreesDirectory
            .appendingPathComponent(task.front.project)
            .appendingPathComponent(task.folder.lastPathComponent)
        if FileManager.default.fileExists(atPath: taskDir.appendingPathComponent(".git").path) { return taskDir }
        return taskDir.appendingPathComponent(repo.name)
    }

    /// One worktree per repo of the task's project, the primary repo first. The agent may
    /// change any of them. Only the ones it commits to become pull requests.
    public static func prepareAll(task: StoredTask, projects: ProjectsConfig) throws -> [Workspace] {
        guard let project = projects.projects[task.front.project] else {
            throw TaskStoreError.unknownProject(task.front.project)
        }
        // Repos triage named come first, in its order. The first of them is where the agent starts.
        let named = task.front.repos.compactMap(project.repo(named:))
        let ordered = named + project.repos.filter { r in !named.contains { $0.name == r.name } }
        return try ordered.map { try prepare(task: task, repo: $0, projects: projects) }
    }

    /// Creates the worktree and the branch, or picks up the ones a previous run left.
    public static func prepare(task: StoredTask, repo: RepoConfig, projects: ProjectsConfig) throws -> Workspace {
        let url = URL(fileURLWithPath: repo.path)
        let name = task.folder.lastPathComponent
        let directory = location(task: task, repo: repo, projects: projects)
        let branch = "task/\(name)"
        let base = fetchBase(repo)

        let fm = FileManager.default
        if !fm.fileExists(atPath: directory.appendingPathComponent(".git").path) {
            try fm.createDirectory(at: directory.deletingLastPathComponent(), withIntermediateDirectories: true)
            if Shell.succeeds("git", ["rev-parse", "--verify", "--quiet", "refs/heads/\(branch)"], in: url) {
                try Shell.run("git", ["worktree", "add", directory.path, branch], in: url)
            } else {
                try Shell.run("git", ["worktree", "add", "-b", branch, directory.path, base], in: url)
            }
        }
        return Workspace(projectKey: task.front.project, repo: repo, folderName: name,
                         directory: directory, branch: branch, base: base)
    }

    /// A detached checkout of a repo's default branch, for triage to read. The main checkout
    /// may sit on a feature branch with half-finished work, and triage should describe what
    /// is on the default branch. Falls back to the main checkout when that fails.
    public static func readingCheckout(projectKey: String, repo: RepoConfig, projects: ProjectsConfig) -> URL {
        let url = URL(fileURLWithPath: repo.path)
        let directory = projects.worktreesDirectory
            .appendingPathComponent(projectKey).appendingPathComponent("_main").appendingPathComponent(repo.name)
        do {
            let ref = fetchBase(repo)
            let fm = FileManager.default
            if fm.fileExists(atPath: directory.appendingPathComponent(".git").path) {
                try Shell.run("git", ["checkout", "--quiet", "--detach", ref], in: directory)
            } else {
                try fm.createDirectory(at: directory.deletingLastPathComponent(), withIntermediateDirectories: true)
                try Shell.run("git", ["worktree", "add", "--quiet", "--detach", directory.path, ref], in: url)
            }
            return directory
        } catch {
            return url
        }
    }

    /// Copies task.md and brief.md into the repo's docs folder and commits them first, so the
    /// docs travel with the pull request. The published task.md carries no state.
    public func publishDocs(of task: StoredTask) throws {
        let fm = FileManager.default
        try fm.createDirectory(at: docsFolder, withIntermediateDirectories: true)
        let f = task.front
        let header = [
            "---",
            "id: \(TaskDocument.scalar(f.id))",
            "title: \(TaskDocument.scalar(f.title))",
            "project: \(TaskDocument.scalar(f.project))",
            "level: \(f.level.map(String.init) ?? "null")",
            "created: \(TaskDocument.scalar(f.created))",
            "---",
        ].joined(separator: "\n")
        try (header + "\n" + task.document.body).write(to: docsFolder.appendingPathComponent("task.md"), atomically: true, encoding: .utf8)

        let brief = task.folder.appendingPathComponent("brief.md")
        if fm.fileExists(atPath: brief.path) {
            let text = try String(contentsOf: brief, encoding: .utf8).replacingOccurrences(of: "<branch>", with: branch)
            try text.write(to: docsFolder.appendingPathComponent("brief.md"), atomically: true, encoding: .utf8)
        }

        // On a second pass the docs are already on the branch, and only what changed is committed.
        let known = Shell.succeeds("git", ["cat-file", "-e", "HEAD:\(repo.docsPath)/\(folderName)/task.md"], in: directory)
        try Shell.run("git", ["add", "--", docsFolder.path], in: directory)
        if !Shell.succeeds("git", ["diff", "--cached", "--quiet"], in: directory) {
            let verb = known ? "Update" : "Add"
            try Shell.run("git", ["commit", "--quiet", "-m", "\(verb) task docs for \(f.id): \(f.title)"], in: directory)
        }
    }

    /// Commits on the branch since it was cut, the docs commits included.
    public func commitCount() throws -> Int {
        Int(try Shell.run("git", ["rev-list", "--count", "\(base)..HEAD"], in: directory).trimmingCharacters(in: .whitespacesAndNewlines)) ?? 0
    }

    /// Whether the branch holds work beyond the task docs: a commit that touches a file
    /// outside the docs folder.
    public func hasWork() throws -> Bool {
        let changed = try Shell.run("git", ["diff", "--name-only", "\(base)...HEAD"], in: directory)
        let docs = "\(repo.docsPath)/\(folderName)/"
        return changed.split(separator: "\n").contains { !$0.hasPrefix(docs) }
    }

    /// Whether the agent left changes it did not commit. Edits to the task docs do not count:
    /// the runner reads them from disk and commits them itself where they belong.
    public func hasUncommittedChanges() throws -> Bool {
        let docs = "\(repo.docsPath)/\(folderName)/"
        return try Shell.run("git", ["status", "--porcelain"], in: directory)
            .split(separator: "\n")
            .map { String($0.dropFirst(3)) }
            .contains { !$0.hasPrefix(docs) && !docs.hasPrefix($0) }
    }

    /// After the run the published docs are the source. Bring their text back to the working copy.
    public func syncDocsBack(into task: inout StoredTask) throws {
        let published = try String(contentsOf: docsFolder.appendingPathComponent("task.md"), encoding: .utf8)
        if let end = published.range(of: "\n---\n") {
            task.document.body = String(published[end.upperBound...])
        }
        let fm = FileManager.default
        for name in ["brief.md", "plan.md"] {
            let source = docsFolder.appendingPathComponent(name)
            guard fm.fileExists(atPath: source.path) else { continue }
            let target = task.folder.appendingPathComponent(name)
            try? fm.removeItem(at: target)
            try fm.copyItem(at: source, to: target)
        }
    }

    public func push() throws {
        try Shell.run("git", ["push", "--quiet", "-u", "origin", branch], in: directory, timeout: 600)
    }

    /// Opens the pull request and returns its URL. Never merges.
    public func openPullRequest(title: String, bodyFile: URL) throws -> String {
        let out = try Shell.run("gh", [
            "pr", "create", "--base", repo.defaultBranch, "--head", branch,
            "--title", title, "--body-file", bodyFile.path,
        ], in: directory, timeout: 600)
        return out.split(separator: "\n").last.map(String.init)?.trimmingCharacters(in: .whitespaces) ?? ""
    }

    /// Removes every worktree a task has, without creating any that are missing.
    public static func removeAll(task: StoredTask, projects: ProjectsConfig) {
        guard let project = projects.projects[task.front.project] else { return }
        for repo in project.repos {
            let directory = location(task: task, repo: repo, projects: projects)
            guard FileManager.default.fileExists(atPath: directory.path) else { continue }
            _ = try? Shell.run("git", ["worktree", "remove", "--force", directory.path], in: URL(fileURLWithPath: repo.path))
        }
    }

    /// Removes the worktree folder. The branch stays, it is the pull request.
    public func remove() {
        _ = try? Shell.run("git", ["worktree", "remove", "--force", directory.path], in: repoURL)
    }
}
