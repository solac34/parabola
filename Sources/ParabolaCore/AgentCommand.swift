import Foundation

public enum Vendor: String, Equatable {
    case claude
    case codex

    public var other: Vendor { self == .claude ? .codex : .claude }
}

/// A command line ready to run, and where its final message will be.
public struct AgentInvocation: Equatable {
    public let bin: String
    public let args: [String]
    /// Codex writes its last message to a file. Claude prints JSON with a `result` field.
    public let lastMessageFile: URL?

    /// The agent's final message, from the file or from Claude's JSON.
    public func finalMessage(stdout: String) -> (text: String, isError: Bool) {
        if let file = lastMessageFile {
            let text = (try? String(contentsOf: file, encoding: .utf8)) ?? ""
            return (text, text.isEmpty)
        }
        guard let data = stdout.data(using: .utf8),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return (stdout, true)
        }
        return (json["result"] as? String ?? "", json["is_error"] as? Bool ?? false)
    }
}

public enum AgentCommandError: Error, CustomStringConvertible {
    case noRuntime(String)
    case noLevel
    case codexAboveCeiling(Int)

    public var description: String {
        switch self {
        case .noRuntime(let name): return "config/levels.yaml has no usable runtime called \(name)"
        case .noLevel: return "the task has no level, or config/levels.yaml does not define it"
        case .codexAboveCeiling(let level): return "Codex does not implement level \(level)"
        }
    }
}

/// Builds the command lines for implementing and reviewing. Pure, so the choice of
/// model, effort and permissions for every level can be tested without running anything.
public enum AgentCommand {
    /// Local git an implementer needs. It can commit. It cannot push, fetch or switch branches.
    static let localGit = ["status", "diff", "log", "show", "add", "commit"]
    static let readOnlyGit = ["status", "diff", "log", "show"]
    static let readOnlyShell = ["ls", "grep", "wc"]

    static func bash(_ commands: [String]) -> [String] { commands.map { "Bash(\($0):*)" } }

    /// Each git subcommand in the two forms agents actually type: plain, from inside the
    /// worktree, and `git -C <worktree>`. The first real run was denied on the second form.
    /// Nothing here matches push, fetch, checkout or switch.
    static func git(_ subcommands: [String], in worktree: URL) -> [String] {
        bash(subcommands.flatMap { ["git \($0)", "git -C \(worktree.path) \($0)"] })
    }

    /// The lines that tell an agent where each repo's worktree is. The first one is where it starts.
    static func worktreeLines(_ workspaces: [Workspace], docs: Bool) -> String {
        workspaces.enumerated().map { index, w in
            var line = "- \(w.repo.name): \(w.directory.path) (branch \(w.branch), cut from \(w.base))"
            if docs { line += ", docs in \(w.docsFolder.path)" }
            if index == 0 { line += ". You start here." }
            return line
        }.joined(separator: "\n")
    }

    /// Commands from a repo's allowed list, rewritten so they run in another worktree without
    /// a `cd`. Only tools with a flag for that are carried over.
    static func commands(for workspace: Workspace, primary: Bool) -> [String] {
        workspace.repo.allowedCommands.compactMap { command in
            if primary { return command }
            let path = workspace.directory.path
            for runner in ["pnpm", "yarn"] where command.hasPrefix("\(runner) ") {
                return "\(runner) --dir \(path) " + command.dropFirst(runner.count + 1)
            }
            if command.hasPrefix("npm ") { return "npm --prefix \(path) " + command.dropFirst(4) }
            if command.hasPrefix("swift ") { return command + " --package-path \(path)" }
            return nil
        }
    }

    static func prompt(_ name: String, root: URL) throws -> String {
        try String(contentsOf: root.appendingPathComponent("prompts/\(name)"), encoding: .utf8)
    }

    public static func implement(task: StoredTask, workspaces: [Workspace], root: URL, config: LevelsConfig,
                                 vendor: Vendor, scratch: URL) throws -> AgentInvocation {
        guard let number = task.front.level, let level = config.level(number) else { throw AgentCommandError.noLevel }
        guard let workspace = workspaces.first else { throw AgentCommandError.noLevel }
        let others = workspaces.dropFirst()
        var notes = "Level: \(number)."
        if level.planFirst == true { notes += " This level is plan first." }
        if level.planNeedsApproval == true {
            notes += task.front.planStatus == "approved"
                ? " The plan in plan.md is approved, do the work."
                : " The plan is not approved yet. Write plan.md, commit it, and stop."
        }
        let message = """
        Parabola root: \(root.path)
        Voice folder: \(Voice.folder(root: root).path)
        Task folder: \(task.folder.path)
        Docs folder: \(workspace.docsFolder.path)
        Worktrees, one per repo of the project:
        \(worktreeLines(workspaces, docs: true))
        \(notes)
        """

        switch vendor {
        case .codex:
            guard config.codexMayImplement(level: number, flags: task.front.riskFlags, selfContained: task.front.selfContained ?? false) else {
                throw AgentCommandError.codexAboveCeiling(number)
            }
            guard let codex = config.runtimes["codex"], let model = codex.model, let effort = codex.effort else {
                throw AgentCommandError.noRuntime("codex")
            }
            let last = scratch.appendingPathComponent("last-message.txt")
            return AgentInvocation(bin: codex.bin, args: [
                "exec", "-m", model, "-c", "model_reasoning_effort=\"\(effort)\"",
                "-s", "workspace-write",
                // pr.md is written to the task folder, which is outside the worktree.
                "-c", "sandbox_workspace_write.writable_roots=[\"\(task.folder.path)\"]",
                "-C", workspace.directory.path, "-o", last.path,
            ] + others.flatMap { ["--add-dir", $0.directory.path] } + [
                try prompt("implement.md", root: root) + "\n\n" + message,
            ], lastMessageFile: last)

        case .claude:
            guard let claude = config.runtimes["claude"] else { throw AgentCommandError.noRuntime("claude") }
            var tools = ["Read", "Grep", "Glob", "Write", "Edit"] + bash(readOnlyShell)
            for (index, w) in workspaces.enumerated() {
                tools += (index == 0 ? git(localGit, in: w.directory) : bash(localGit.map { "git -C \(w.directory.path) \($0)" }))
                tools += bash(commands(for: w, primary: index == 0))
            }
            var args = ["-p", message]
            if let single = level.claude {
                args += ["--model", single.model, "--effort", single.effort,
                         "--append-system-prompt", try prompt("implement.md", root: root)]
            } else if let lead = level.orchestrator, let workers = level.workers {
                // Levels 6 and 7: the main session is the orchestrator, the rest are passed inline
                // because the target repo's own .claude/agents is what Claude Code would find here.
                var agents: [String: [String: String]] = [
                    "worker": [
                        "description": "Does one part of the task. Give it the files it owns and its acceptance criteria.",
                        "prompt": try prompt("agents/worker.md", root: root),
                        "model": workers.model, "effort": workers.effort,
                    ],
                ]
                if let verifier = level.verifier {
                    agents["verifier"] = [
                        "description": "Checks the finished work against brief.md. Give it the brief and the diff, not your conclusions.",
                        "prompt": try prompt("agents/verifier.md", root: root),
                        "model": verifier.model, "effort": verifier.effort,
                    ]
                }
                let json = String(data: try JSONSerialization.data(withJSONObject: agents, options: [.sortedKeys]), encoding: .utf8) ?? "{}"
                args += ["--model", lead.model, "--effort", lead.effort,
                         "--append-system-prompt", try prompt("agents/orchestrator.md", root: root),
                         "--agents", json]
                tools.append("Agent")
            } else {
                throw AgentCommandError.noLevel
            }
            args += ["--add-dir", root.path] + others.flatMap { ["--add-dir", $0.directory.path] }
            args += ["--permission-mode", "acceptEdits", "--allowedTools"] + tools
            args += ["--output-format", "json"]
            return AgentInvocation(bin: claude.bin, args: args, lastMessageFile: nil)
        }
    }

    /// `workspaces` are the repos that got work, the first is where the reviewer starts.
    public static func review(task: StoredTask, workspaces: [Workspace], root: URL, config: LevelsConfig,
                              vendor: Vendor, scratch: URL) throws -> AgentInvocation {
        guard let workspace = workspaces.first else { throw AgentCommandError.noLevel }
        let message = """
        Parabola root: \(root.path)
        Voice folder: \(Voice.folder(root: root).path)
        Docs folder: \(workspace.docsFolder.path)
        Base: \(workspace.base)
        Changed repos. Review the diff of each, `git -C <path> diff <base>...HEAD`:
        \(worktreeLines(workspaces, docs: false))
        """
        switch vendor {
        case .codex:
            guard let codex = config.runtimes["codex"], let model = codex.model, let effort = codex.effort else {
                throw AgentCommandError.noRuntime("codex")
            }
            let last = scratch.appendingPathComponent("last-message.txt")
            return AgentInvocation(bin: codex.bin, args: [
                "exec", "-m", model, "-c", "model_reasoning_effort=\"\(effort)\"",
                "-s", "read-only", "-C", workspace.directory.path, "-o", last.path,
                try prompt("review.md", root: root) + "\n\n" + message,
            ], lastMessageFile: last)
        case .claude:
            guard let claude = config.runtimes["claude"] else { throw AgentCommandError.noRuntime("claude") }
            // A review by Claude runs on the model triage uses. It only happens when Codex wrote the code.
            return AgentInvocation(bin: claude.bin, args: [
                "-p", message, "--model", config.triage.model, "--effort", config.triage.effort,
                "--append-system-prompt", try prompt("review.md", root: root),
                "--add-dir", root.path, "--permission-mode", "default",
                "--allowedTools",
            ] + ["Read", "Grep", "Glob"] + git(readOnlyGit, in: workspace.directory) + bash(readOnlyShell)
              + bash(workspaces.dropFirst().flatMap { w in readOnlyGit.map { "git -C \(w.directory.path) \($0)" } })
              + workspaces.dropFirst().flatMap { ["--add-dir", $0.directory.path] }
              + ["--output-format", "json"], lastMessageFile: nil)
        }
    }
}
