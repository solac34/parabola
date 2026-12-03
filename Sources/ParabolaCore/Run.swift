import Foundation

public struct RunOptions {
    /// Push the branch and open the pull request. Off for a dry run that stays on this machine.
    public var push = true
    /// Force a vendor. Nil means what the task says, with the Codex swap rule applied by the caller.
    public var vendor: Vendor?
    public var timeout: TimeInterval = 2 * 60 * 60

    public init(push: Bool = true, vendor: Vendor? = nil) {
        self.push = push
        self.vendor = vendor
    }
}

public struct RunOutcome {
    public let status: TaskStatus
    public let note: String
    public let pullRequest: String?
    public let lintIssues: [String]
}

public enum RunError: Error, CustomStringConvertible {
    case wrongStatus(expected: TaskStatus, actual: TaskStatus)

    public var description: String {
        switch self {
        case .wrongStatus(let expected, let actual): return "this step starts from \(expected.rawValue), the task is \(actual.rawValue)"
        }
    }
}

enum RunLog {
    /// Keeps what an agent printed, next to the task. The folder is not committed.
    static func save(_ result: ProcessResult, kind: String, task: StoredTask, now: Date) throws -> URL {
        let runs = task.folder.appendingPathComponent("runs")
        try FileManager.default.createDirectory(at: runs, withIntermediateDirectories: true)
        let stamp = Timestamp.string(now).replacingOccurrences(of: ":", with: "")
        let file = runs.appendingPathComponent("\(stamp)-\(kind).json")
        try result.stdout.write(to: file, atomically: true, encoding: .utf8)
        if !result.stderr.isEmpty {
            try result.stderr.write(to: runs.appendingPathComponent("\(stamp)-\(kind).stderr.txt"), atomically: true, encoding: .utf8)
        }
        return file
    }

    static func scratch() throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("parabola-run-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }
}

/// The run step: one ready task, done by one agent in its own worktree, ending in a
/// pull request. The agent edits and commits. Pushing and opening the PR happen here.
public enum Run {
    public static func start(id: String, store: TaskStore, options: RunOptions = RunOptions(), now: Date = Date()) throws -> RunOutcome {
        let config = try LevelsConfig.load(root: store.root)
        let projects = try ProjectsConfig.load(root: store.root)
        var task = try store.find(id: id)
        guard task.front.status == .ready else { throw RunError.wrongStatus(expected: .ready, actual: task.front.status) }
        guard let number = task.front.level, let level = config.level(number) else { throw AgentCommandError.noLevel }

        let vendor = options.vendor ?? Vendor(rawValue: task.front.implementer ?? "claude") ?? .claude
        task.document.front.implementer = vendor.rawValue
        // Without Codex there is no second vendor. Claude reviews in a session of its own.
        task.document.front.reviewer = (config.codexEnabled ? vendor.other : .claude).rawValue
        try StatusFlow.move(&task.document.front, to: .running, by: .runner, now: now)
        try store.save(task)
        try? Voice.prepare(root: store.root)

        let started = Date()
        func finish(_ status: TaskStatus, _ note: String, pr: String? = nil, lint: [String] = []) throws -> RunOutcome {
            try StatusFlow.move(&task.document.front, to: status, by: .runner)
            try store.save(task)
            History.append(HistoryEntry(step: "run", vendor: vendor.rawValue, model: modelName(vendor: vendor, level: level, config: config),
                                        seconds: Int(Date().timeIntervalSince(started)), ok: status != .failed, note: note), to: task)
            return RunOutcome(status: status, note: note, pullRequest: pr, lintIssues: lint)
        }

        do {
            let workspaces = try Workspace.prepareAll(task: task, projects: projects)
            guard let primary = workspaces.first else { return try finish(.failed, "the project has no repos") }
            task.document.front.branch = primary.branch
            for workspace in workspaces { try workspace.publishDocs(of: task) }
            try store.save(task)

            let scratch = try RunLog.scratch()
            defer { try? FileManager.default.removeItem(at: scratch) }
            let prFile = task.folder.appendingPathComponent("pr.md")
            try? FileManager.default.removeItem(at: prFile)

            let invocation = try AgentCommand.implement(task: task, workspaces: workspaces, root: store.root,
                                                        config: config, vendor: vendor, scratch: scratch)
            let result = try runProcess(invocation.bin, invocation.args, cwd: primary.directory, timeout: options.timeout)
            _ = try RunLog.save(result, kind: "run-\(vendor.rawValue)", task: task, now: now)
            let (message, isError) = invocation.finalMessage(stdout: result.stdout)
            try message.write(to: task.folder.appendingPathComponent("report.md"), atomically: true, encoding: .utf8)

            if result.timedOut { return try finish(.failed, "the agent ran out of time") }
            if result.status != 0 || isError { return try finish(.failed, "the agent exited with an error, see runs/") }

            // The agent stopped on a question instead of guessing. Hand it to the user.
            if message.trimmingCharacters(in: .whitespacesAndNewlines).hasPrefix("QUESTION:") {
                let question = message.trimmingCharacters(in: .whitespacesAndNewlines)
                    .dropFirst("QUESTION:".count).trimmingCharacters(in: .whitespacesAndNewlines)
                task.document.front.questions.append(Question(q: String(question.prefix(600))))
                return try finish(.needsInput, "the agent stopped on a question")
            }

            try primary.syncDocsBack(into: &task)

            // Level 7: the first run only writes the plan.
            if level.planNeedsApproval == true, task.front.planStatus != "approved" {
                guard FileManager.default.fileExists(atPath: primary.docsFolder.appendingPathComponent("plan.md").path) else {
                    return try finish(.failed, "the plan run did not write plan.md")
                }
                task.document.front.planStatus = "pending"
                return try finish(.triaged, "plan.md is written and waits for approval")
            }

            for workspace in workspaces where try workspace.hasUncommittedChanges() {
                return try finish(.failed, "the agent left uncommitted changes in \(workspace.repo.name)")
            }
            let worked = try workspaces.filter { try $0.hasWork() }
            if worked.isEmpty { return try finish(.failed, "the agent committed nothing besides the task docs") }
            guard let prText = try? String(contentsOf: prFile, encoding: .utf8), prText.hasPrefix("# ") else {
                return try finish(.failed, "the agent did not write pr.md")
            }
            // Every repo that got work carries the same, finished task doc, committed by the runner.
            for workspace in worked { try workspace.publishDocs(of: task) }
            task.document.front.repos = worked.map(\.repo.name)

            let lint = (VoiceLint.check(task.document.body, level: task.front.level).map { "task.md, \($0)" })
                + (VoiceLint.check(prText).map { "pr.md, \($0)" })
            let repoList = worked.map(\.repo.name).joined(separator: ", ")

            guard options.push else {
                return try finish(.inReview, "done locally on \(primary.branch) in \(repoList), not pushed", lint: lint)
            }
            let urls = try pushAndOpen(prText: prText, workspaces: worked, vendor: vendor, level: level, config: config, scratch: scratch)
            task.document.front.pr = urls.first
            task.document.front.prs = urls
            return try finish(.inReview, urls.count == 1 ? "pull request opened" : "\(urls.count) pull requests opened, in \(repoList)",
                              pr: urls.first, lint: lint)
        } catch {
            return try finish(.failed, "\(error)")
        }
    }
}

extension Run {
    /// The only place a branch leaves this machine. The first line of pr.md is the title,
    /// the rest is the body, and the footer is added here so no agent can leave it out.
    static func pushAndOpen(prText: String, workspaces: [Workspace], vendor: Vendor, level: LevelSpec,
                            config: LevelsConfig, scratch: URL) throws -> [String] {
        let lines = prText.components(separatedBy: "\n")
        let title = String(lines[0].dropFirst(2))
        let body = lines.dropFirst().joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        let foot = footer(vendor: vendor, level: level, config: config)
        let bodyFile = scratch.appendingPathComponent("pr-body.md")
        try (body + "\n\n" + foot).write(to: bodyFile, atomically: true, encoding: .utf8)

        var urls: [String] = []
        for workspace in workspaces {
            try workspace.push()
            urls.append(try workspace.openPullRequest(title: title, bodyFile: bodyFile))
        }
        // One task, several repos: each pull request says where the rest of the change is.
        if urls.count > 1 {
            for (index, workspace) in workspaces.enumerated() {
                let others = workspaces.indices.filter { $0 != index }.map { "- \(workspaces[$0].repo.name): \(urls[$0])" }
                let file = scratch.appendingPathComponent("pr-body-\(index).md")
                try (body + "\n\nThe same task also changed:\n\n" + others.joined(separator: "\n") + "\n\n" + foot)
                    .write(to: file, atomically: true, encoding: .utf8)
                try Shell.run("gh", ["pr", "edit", urls[index], "--body-file", file.path], in: workspace.directory)
            }
        }
        return urls
    }

    /// Publishes a task that was run with `push` off: pushes its branch and opens the pull
    /// request from the pr.md the agent left. For looking at a run before anyone else sees it.
    public static func publish(id: String, store: TaskStore, now: Date = Date()) throws -> String {
        let config = try LevelsConfig.load(root: store.root)
        let projects = try ProjectsConfig.load(root: store.root)
        var task = try store.find(id: id)
        guard task.front.status == .inReview else { throw RunError.wrongStatus(expected: .inReview, actual: task.front.status) }
        if let existing = task.front.pr, !existing.isEmpty { return existing }
        guard let number = task.front.level, let level = config.level(number) else { throw AgentCommandError.noLevel }
        let workspaces = try Workspace.prepareAll(task: task, projects: projects)
        for workspace in workspaces where try workspace.hasUncommittedChanges() {
            throw CommandError(command: "publish", output: "the worktree of \(workspace.repo.name) has uncommitted changes")
        }
        let worked = try workspaces.filter { try $0.hasWork() }
        guard !worked.isEmpty else { throw CommandError(command: "publish", output: "no repo has work beyond the task docs") }
        let prText = try String(contentsOf: task.folder.appendingPathComponent("pr.md"), encoding: .utf8)
        guard prText.hasPrefix("# ") else { throw CommandError(command: "publish", output: "pr.md has no title line") }
        let scratch = try RunLog.scratch()
        defer { try? FileManager.default.removeItem(at: scratch) }
        let vendor = Vendor(rawValue: task.front.implementer ?? "claude") ?? .claude
        let urls = try pushAndOpen(prText: prText, workspaces: worked, vendor: vendor, level: level, config: config, scratch: scratch)
        task.document.front.pr = urls.first
        task.document.front.prs = urls
        task.document.front.updated = Timestamp.string(now)
        try store.save(task)
        History.append(HistoryEntry(step: "pr", note: urls.joined(separator: " ")), to: task)
        return urls.joined(separator: "\n")
    }

    /// Which model an implementer ran on, for the lines that tell teammates who wrote what.
    static func modelName(vendor: Vendor, level: LevelSpec, config: LevelsConfig) -> String {
        switch vendor {
        case .codex: return config.runtimes["codex"]?.model ?? "codex"
        case .claude: return level.claude?.model ?? level.orchestrator?.model ?? "claude"
        }
    }

    /// The last lines of every pull request the runner opens. A teammate reading the PR
    /// should not have to guess that an agent wrote it, or wonder whether it merges itself.
    static func footer(vendor: Vendor, level: LevelSpec, config: LevelsConfig) -> String {
        var text = "---\n\nWritten by \(vendor == .claude ? "Claude" : "Codex") (`\(modelName(vendor: vendor, level: level, config: config))`) "
            + "through Parabola, reviewed by \(vendor.other == .claude ? "Claude" : "Codex"). A person merges it, nothing here merges itself."
        if vendor == .claude { text += "\n\n🤖 Generated with [Claude Code](https://claude.com/claude-code)" }
        return text
    }
}

public struct ReviewOutcome {
    public let reviewer: Vendor
    public let file: URL
    public let posted: Bool
    public let lintIssues: [String]
}

/// The review step: whoever did not write the code reads the diff and writes one comment.
public enum Review {
    static let sendBackHeading = "## Review to address"

    /// Sends a reviewed task back for another pass. The review goes into the brief, so the
    /// agent that picks the task up again reads it as part of its instructions.
    public static func sendBack(id: String, store: TaskStore, note: String? = nil, now: Date = Date()) throws {
        var task = try store.find(id: id)
        guard task.front.status == .inReview else { throw RunError.wrongStatus(expected: .inReview, actual: task.front.status) }
        let briefFile = task.folder.appendingPathComponent("brief.md")
        var brief = (try? String(contentsOf: briefFile, encoding: .utf8)) ?? ""
        // A second send-back replaces the first. Only the newest review is open work.
        if let old = brief.range(of: "\n\(sendBackHeading)\n") { brief = String(brief[..<old.lowerBound]) }
        let review = ((try? String(contentsOf: task.folder.appendingPathComponent("review.md"), encoding: .utf8)) ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        var section = "\n\(sendBackHeading)\n\nThis task has been through one pass. The commits on the branch are that pass. "
            + "Address each point below, or say in your report why you did not. Then rewrite `pr.md` so it describes the branch as it is now.\n"
        if let note, !note.isEmpty { section += "\nFrom the user: \(note)\n" }
        if !review.isEmpty {
            section += "\nThe review, by \(task.front.reviewer ?? "the reviewer"):\n\n"
                + review.components(separatedBy: "\n").map { $0.isEmpty ? ">" : "> \($0)" }.joined(separator: "\n") + "\n"
        }
        try (brief.trimmingCharacters(in: .newlines) + "\n" + section).write(to: briefFile, atomically: true, encoding: .utf8)
        try StatusFlow.move(&task.document.front, to: .ready, by: .app, now: now)
        try store.save(task)
        History.append(HistoryEntry(step: "sent back", note: note.map { "review and a note added to the brief: \($0)" } ?? "review added to the brief"), to: task)
    }

    /// Posts review.md on the task's pull request. It goes out under the user's GitHub login,
    /// so the first line says which model wrote it. Returns false when there is no PR.
    @discardableResult
    public static func post(id: String, store: TaskStore) throws -> Bool {
        let config = try LevelsConfig.load(root: store.root)
        let task = try store.find(id: id)
        let prs = task.front.prs.isEmpty ? [task.front.pr].compactMap { $0 }.filter { !$0.isEmpty } : task.front.prs
        guard !prs.isEmpty else { return false }
        let message = try String(contentsOf: task.folder.appendingPathComponent("review.md"), encoding: .utf8)
        let reviewer = Vendor(rawValue: task.front.reviewer ?? "codex") ?? .codex
        let model = reviewer == .codex ? (config.runtimes["codex"]?.model ?? "codex") : config.triage.model
        let scratch = try RunLog.scratch()
        defer { try? FileManager.default.removeItem(at: scratch) }
        let comment = scratch.appendingPathComponent("comment.md")
        try ("Review by \(reviewer == .codex ? "Codex" : "Claude") (`\(model)`), through Parabola.\n\n"
            + message.trimmingCharacters(in: .whitespacesAndNewlines) + "\n").write(to: comment, atomically: true, encoding: .utf8)
        for pr in prs { try Shell.run("gh", ["pr", "comment", pr, "--body-file", comment.path], in: store.root) }
        History.append(HistoryEntry(step: "posted", vendor: reviewer.rawValue, note: "review posted on the pull request"), to: task)
        return true
    }

    public static func start(id: String, store: TaskStore, post: Bool = true, timeout: TimeInterval = 60 * 60, now: Date = Date()) throws -> ReviewOutcome {
        let config = try LevelsConfig.load(root: store.root)
        let projects = try ProjectsConfig.load(root: store.root)
        let task = try store.find(id: id)
        guard task.front.status == .inReview else { throw RunError.wrongStatus(expected: .inReview, actual: task.front.status) }
        let reviewer = Vendor(rawValue: task.front.reviewer ?? "codex") ?? .codex
        try? Voice.prepare(root: store.root)
        let all = try Workspace.prepareAll(task: task, projects: projects)
        let worked = try all.filter { try $0.hasWork() }
        let workspaces = worked.isEmpty ? Array(all.prefix(1)) : worked
        let started = Date()

        let scratch = try RunLog.scratch()
        defer { try? FileManager.default.removeItem(at: scratch) }
        let invocation = try AgentCommand.review(task: task, workspaces: workspaces, root: store.root,
                                                 config: config, vendor: reviewer, scratch: scratch)
        let result = try runProcess(invocation.bin, invocation.args, cwd: workspaces[0].directory, timeout: timeout)
        _ = try RunLog.save(result, kind: "review-\(reviewer.rawValue)", task: task, now: now)
        let (message, isError) = invocation.finalMessage(stdout: result.stdout)
        guard result.status == 0, !isError, !message.isEmpty else {
            throw CommandError(command: "review by \(reviewer.rawValue)", output: result.stderr.isEmpty ? "no review came back" : result.stderr)
        }

        let file = task.folder.appendingPathComponent("review.md")
        let text = message.trimmingCharacters(in: .whitespacesAndNewlines)
        try (text + "\n").write(to: file, atomically: true, encoding: .utf8)
        let model = reviewer == .codex ? (config.runtimes["codex"]?.model ?? "codex") : config.triage.model
        History.append(HistoryEntry(step: "review", vendor: reviewer.rawValue, model: model,
                                    seconds: Int(Date().timeIntervalSince(started)),
                                    note: text.components(separatedBy: "\n").first ?? ""), to: task)
        let posted = post ? try Self.post(id: id, store: store) : false
        return ReviewOutcome(reviewer: reviewer, file: file, posted: posted,
                             lintIssues: VoiceLint.check(message).map(\.description))
    }
}
