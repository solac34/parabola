import Foundation

public struct ProcessResult {
    public let status: Int32
    public let stdout: String
    public let stderr: String
    public let timedOut: Bool
}

/// Runs a command to the end and returns what it printed. Output goes through files,
/// not pipes, so a long run cannot fill a pipe buffer and hang.
public func runProcess(_ executable: String, _ arguments: [String], cwd: URL, timeout: TimeInterval) throws -> ProcessResult {
    let fm = FileManager.default
    let scratch = fm.temporaryDirectory.appendingPathComponent("parabola-\(UUID().uuidString)")
    try fm.createDirectory(at: scratch, withIntermediateDirectories: true)
    defer { try? fm.removeItem(at: scratch) }
    let outFile = scratch.appendingPathComponent("stdout")
    let errFile = scratch.appendingPathComponent("stderr")
    fm.createFile(atPath: outFile.path, contents: nil)
    fm.createFile(atPath: errFile.path, contents: nil)

    let process = Process()
    process.executableURL = URL(fileURLWithPath: executable)
    process.arguments = arguments
    process.currentDirectoryURL = cwd
    process.standardInput = FileHandle.nullDevice
    process.standardOutput = try FileHandle(forWritingTo: outFile)
    process.standardError = try FileHandle(forWritingTo: errFile)

    var timedOut = false
    let killer = DispatchWorkItem {
        if process.isRunning {
            timedOut = true
            process.terminate()
        }
    }
    try process.run()
    DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: killer)
    process.waitUntilExit()
    killer.cancel()

    return ProcessResult(
        status: process.terminationStatus,
        stdout: (try? String(contentsOf: outFile, encoding: .utf8)) ?? "",
        stderr: (try? String(contentsOf: errFile, encoding: .utf8)) ?? "",
        timedOut: timedOut
    )
}

public struct TriageOutcome {
    public let status: TaskStatus
    public let level: Int?
    public let rawLevel: Int?
    public let lintIssues: [LintIssue]
    public let note: String
}

public enum TriageError: Error, CustomStringConvertible {
    case wrongStatus(TaskStatus)
    case noRuntime(String)

    public var description: String {
        switch self {
        case .wrongStatus(let status): return "triage starts from inbox, this task is \(status.rawValue)"
        case .noRuntime(let name): return "config/levels.yaml has no runtime called \(name)"
        }
    }
}

/// The triage step: hand one inbox task to Claude with prompts/triage.md, then decide
/// in code what its status becomes. The model writes the docs and proposes a level.
/// The floors, the auto-run line and the status are applied here, not by the model.
public enum Triage {
    /// What triage may do. It reads the target repo and writes the task folder.
    static let allowedTools = [
        "Read", "Grep", "Glob", "Write", "Edit",
        "Bash(git log:*)", "Bash(git show:*)", "Bash(git diff:*)", "Bash(ls:*)", "Bash(wc:*)",
    ]

    /// `checkouts` are the project's repos, each as a read-only checkout of its default branch.
    /// Triage starts in the first and can read all of them.
    public static func command(task: StoredTask, root: URL, config: LevelsConfig, today: String,
                               checkouts: [(repo: RepoConfig, url: URL)] = []) throws -> (bin: String, args: [String]) {
        guard let claude = config.runtimes["claude"] else { throw TriageError.noRuntime("claude") }
        let prompt = try String(contentsOf: root.appendingPathComponent("prompts/triage.md"), encoding: .utf8)
        let repoLines = checkouts.map { "- \($0.repo.name): \($0.url.path) (default branch \($0.repo.defaultBranch), docs it keeps for agents: \($0.repo.aiDocs.joined(separator: ", ")))" }
        let message = """
        Parabola root: \(root.path)
        Voice folder: \(Voice.folder(root: root).path)
        Task folder: \(task.folder.path)
        Project: \(task.front.project)
        Repos in this project, read-only checkouts of their default branch:
        \(repoLines.isEmpty ? "- only the folder you start in" : repoLines.joined(separator: "\n"))
        Today is \(today).
        """
        let args = [
            "-p", message,
            "--model", config.triage.model, "--effort", config.triage.effort,
            "--append-system-prompt", prompt,
            "--add-dir", root.path,
        ] + checkouts.dropFirst().flatMap { ["--add-dir", $0.url.path] } + [
            "--permission-mode", "acceptEdits",
            "--allowedTools",
        ] + allowedTools + checkouts.dropFirst().flatMap { c in
            ["log", "show", "diff"].map { "Bash(git -C \(c.url.path) \($0):*)" }
        } + ["--output-format", "json"]
        return (claude.bin, args)
    }

    public static func run(id: String, store: TaskStore, timeout: TimeInterval = 30 * 60, now: Date = Date()) throws -> TriageOutcome {
        let config = try LevelsConfig.load(root: store.root)
        let projects = try ProjectsConfig.load(root: store.root)
        var task = try store.find(id: id)
        guard task.front.status == .inbox else { throw TriageError.wrongStatus(task.front.status) }
        guard let project = projects.projects[task.front.project], !project.repos.isEmpty else {
            throw TaskStoreError.unknownProject(task.front.project)
        }
        let checkouts = project.repos.map { repo in
            (repo: repo, url: Workspace.readingCheckout(projectKey: project.key, repo: repo, projects: projects))
        }
        let started = Date()

        try StatusFlow.move(&task.document.front, to: .triaging, by: .runner, now: now)
        try store.save(task)
        try? Voice.prepare(root: store.root)

        let today = String(Timestamp.string(now).prefix(10))
        let (bin, args) = try command(task: task, root: store.root, config: config, today: today, checkouts: checkouts)
        let result = try runProcess(bin, args, cwd: checkouts[0].url, timeout: timeout)

        let runs = task.folder.appendingPathComponent("runs")
        try FileManager.default.createDirectory(at: runs, withIntermediateDirectories: true)
        let stamp = Timestamp.string(now).replacingOccurrences(of: ":", with: "")
        try result.stdout.write(to: runs.appendingPathComponent("\(stamp)-triage.json"), atomically: true, encoding: .utf8)
        if !result.stderr.isEmpty {
            try result.stderr.write(to: runs.appendingPathComponent("\(stamp)-triage.stderr.txt"), atomically: true, encoding: .utf8)
        }

        // Read back what triage wrote. The file is the result, not the process output.
        task = try store.find(id: id)
        let outcome = try settle(task: task, store: store, config: config, processFailed: result.status != 0 || result.timedOut,
                                 failureNote: result.timedOut ? "triage timed out" : "triage exited with \(result.status)")
        History.append(HistoryEntry(step: "triage", vendor: "claude", model: config.triage.model,
                                    seconds: Int(Date().timeIntervalSince(started)), ok: outcome.status != .failed,
                                    note: outcome.note), to: task)
        return outcome
    }

    /// Turns what triage left in task.md into a status. Separate from `run` so it can be tested without a model.
    public static func settle(task: StoredTask, store: TaskStore, config: LevelsConfig,
                              processFailed: Bool = false, failureNote: String = "") throws -> TriageOutcome {
        var task = task
        // The model is told not to touch status. If it did anyway, put it back.
        task.document.front.status = .triaging
        let front = task.front
        let lint = VoiceLint.check(task.document.body, level: front.level)

        let target: TaskStatus
        let note: String
        var effective: Int?
        if processFailed {
            (target, note) = (.failed, failureNote)
        } else if front.hasOpenQuestions {
            (target, note) = (.needsInput, "\(front.questions.filter { ($0.a ?? "").isEmpty }.count) open questions")
        } else if let raw = front.level, config.level(raw) != nil {
            let level = config.effectiveLevel(raw, flags: front.riskFlags)
            effective = level
            task.document.front.level = level
            if config.autoRuns(level: raw, flags: front.riskFlags) {
                (target, note) = (.ready, "level \(level), starts without approval")
            } else {
                (target, note) = (.triaged, "level \(level), waits for approval")
            }
        } else {
            (target, note) = (.failed, "triage set neither a level nor a question")
        }

        try StatusFlow.move(&task.document.front, to: target, by: .runner)
        try store.save(task)
        return TriageOutcome(status: target, level: effective, rawLevel: front.level, lintIssues: lint, note: note)
    }
}
