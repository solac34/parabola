import XCTest
@testable import ParabolaCore

/// A throwaway world: a small git repo as the target project, an Parabola root that
/// points at it, and two shell scripts standing in for Claude and Codex. Nothing here
/// calls a model or leaves this machine.
final class Sandbox {
    let base: URL
    let root: URL
    let repo: URL
    let store: TaskStore

    init(claude: String = Sandbox.fakeImplementer, codex: String = Sandbox.fakeReviewer) throws {
        let fm = FileManager.default
        base = fm.temporaryDirectory.appendingPathComponent("orch-sandbox-\(UUID().uuidString)").resolvingSymlinksInPath()
        root = base.appendingPathComponent("orchestrator")
        repo = base.appendingPathComponent("project")
        try fm.createDirectory(at: root.appendingPathComponent("config"), withIntermediateDirectories: true)
        try fm.createDirectory(at: repo, withIntermediateDirectories: true)
        try fm.copyItem(at: repoRoot.appendingPathComponent("prompts"), to: root.appendingPathComponent("prompts"))

        let claudeBin = try Sandbox.script(claude, named: "fake-claude", in: base)
        let codexBin = try Sandbox.script(codex, named: "fake-codex", in: base)
        let levels = try String(contentsOf: repoRoot.appendingPathComponent("config/levels.yaml"), encoding: .utf8)
            .replacingOccurrences(of: "/opt/homebrew/bin/claude", with: claudeBin)
            .replacingOccurrences(of: "/Applications/ChatGPT.app/Contents/Resources/codex-cli/bin/codex", with: codexBin)
        try levels.write(to: root.appendingPathComponent("config/levels.yaml"), atomically: true, encoding: .utf8)
        let projects = """
        worktrees_dir: \(base.appendingPathComponent("worktrees").path)
        projects:
          demo:
            path: \(repo.path)
            github: null
            default_branch: main
            docs_path: docs/tasks
            human_doc: README.md
            ai_docs: [CLAUDE.md]
            allowed_commands: [make test]
        """
        try projects.write(to: root.appendingPathComponent("config/projects.yaml"), atomically: true, encoding: .utf8)

        try Shell.run("git", ["init", "--quiet", "-b", "main"], in: repo)
        try Shell.run("git", ["config", "user.email", "test@example.com"], in: repo)
        try Shell.run("git", ["config", "user.name", "Test"], in: repo)
        try "# Demo\n".write(to: repo.appendingPathComponent("README.md"), atomically: true, encoding: .utf8)
        try Shell.run("git", ["add", "."], in: repo)
        try Shell.run("git", ["commit", "--quiet", "-m", "Start"], in: repo)
        store = TaskStore(root: root)
    }

    deinit { try? FileManager.default.removeItem(at: base) }

    static func script(_ body: String, named name: String, in dir: URL) throws -> String {
        let file = dir.appendingPathComponent(name)
        try ("#!/bin/sh\n" + body).write(to: file, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: file.path)
        return file.path
    }

    /// A task that triage has already finished with: docs written, level set, ready to run.
    func readyTask(level: Int = 2, flags: [String] = []) throws -> StoredTask {
        var task = try store.create(project: "demo", title: "Add the missing file", request: "dosya eksik, ekleyelim")
        task.document.front.status = .ready
        task.document.front.level = level
        task.document.front.riskFlags = flags
        task.document.front.selfContained = true
        task.document.body = "\n# Add the missing file\n\nThe file is missing. We add it.\n\n## Outcome\n\n## Request\n\n> dosya eksik, ekleyelim\n"
        try store.save(task)
        try "# Brief\n\nYou are on branch `<branch>`.\n".write(to: task.folder.appendingPathComponent("brief.md"), atomically: true, encoding: .utf8)
        return task
    }

    /// Acts like an implementer: one commit, an Outcome, a pr.md in the task folder, a JSON report.
    static let fakeImplementer = """
    task_folder=$(printf '%s\\n' "$2" | sed -n 's/^Task folder: //p')
    docs_folder=$(printf '%s\\n' "$2" | sed -n 's/^Docs folder: //p')
    echo "now it exists" > missing.txt
    sed -i '' 's/^## Outcome$/## Outcome\\
    \\
    The file is there now. Nothing else changed./' "$docs_folder/task.md"
    git add -A && git commit --quiet -m "Add the missing file"
    printf '# Add the missing file\\n\\nThe file was missing, so the page had nothing to read. It is there now.\\n\\nChecked by listing the folder. Nothing else was checked.\\n' > "$task_folder/pr.md"
    printf '{"result":"Added one file. Listed the folder. Checked nothing else.","is_error":false}'
    """

    /// Acts like a reviewer: writes its last message to the file named after -o.
    static let fakeReviewer = """
    while [ $# -gt 0 ]; do [ "$1" = "-o" ] && out="$2"; shift; done
    printf 'Merge.\\n\\nOne file was added and nothing else moved. I read the diff, I did not run anything.\\n' > "$out"
    """
}

final class WorkspaceTests: XCTestCase {
    func testTheWorktreeGetsItsOwnBranchAndTheDocsAsFirstCommit() throws {
        let box = try Sandbox()
        let task = try box.readyTask()
        let projects = try ProjectsConfig.load(root: box.root)
        let workspace = try Workspace.prepareAll(task: task, projects: projects)[0]
        try workspace.publishDocs(of: task)

        XCTAssertEqual(workspace.branch, "task/T-0001-add-the-missing-file")
        XCTAssertEqual(try workspace.commitCount(), 1)
        let published = try String(contentsOf: workspace.docsFolder.appendingPathComponent("task.md"), encoding: .utf8)
        XCTAssertTrue(published.hasPrefix("---\nid: T-0001\n"))
        XCTAssertFalse(published.contains("status:"), "the published copy carries no state")
        XCTAssertTrue(published.contains("> dosya eksik, ekleyelim"))
        let brief = try String(contentsOf: workspace.docsFolder.appendingPathComponent("brief.md"), encoding: .utf8)
        XCTAssertTrue(brief.contains("`task/T-0001-add-the-missing-file`"))

        // The project's own checkout is untouched.
        XCTAssertEqual(try Shell.run("git", ["rev-parse", "--abbrev-ref", "HEAD"], in: box.repo).trimmingCharacters(in: .whitespacesAndNewlines), "main")
        XCTAssertFalse(FileManager.default.fileExists(atPath: box.repo.appendingPathComponent("docs").path))

        // Preparing again picks up the same worktree instead of failing.
        XCTAssertEqual(try Workspace.prepareAll(task: task, projects: projects)[0].directory.path, workspace.directory.path)
    }
}

final class ReadingCheckoutTests: XCTestCase {
    func testTriageReadsTheDefaultBranchEvenWhenTheMainCheckoutIsElsewhere() throws {
        let box = try Sandbox()
        try Shell.run("git", ["checkout", "--quiet", "-b", "feature/half-done"], in: box.repo)
        try "wip\n".write(to: box.repo.appendingPathComponent("wip.txt"), atomically: true, encoding: .utf8)
        try Shell.run("git", ["add", "."], in: box.repo)
        try Shell.run("git", ["commit", "--quiet", "-m", "Half done"], in: box.repo)

        let projects = try ProjectsConfig.load(root: box.root)
        let checkout = Workspace.readingCheckout(projectKey: "demo", repo: projects.projects["demo"]!.repos[0], projects: projects)
        XCTAssertNotEqual(checkout.path, box.repo.path)
        XCTAssertTrue(FileManager.default.fileExists(atPath: checkout.appendingPathComponent("README.md").path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: checkout.appendingPathComponent("wip.txt").path))
        // Asking again reuses it.
        XCTAssertEqual(Workspace.readingCheckout(projectKey: "demo", repo: projects.projects["demo"]!.repos[0], projects: projects).path, checkout.path)
    }
}

final class AgentCommandTests: XCTestCase {
    func invocation(level: Int, vendor: Vendor, planStatus: String? = nil) throws -> AgentInvocation {
        let box = try Sandbox()
        var task = try box.readyTask(level: level)
        task.document.front.planStatus = planStatus
        let workspace = try Workspace.prepareAll(task: task, projects: try ProjectsConfig.load(root: box.root))[0]
        // The real config decides models, so the test fails if a level is rewired by accident.
        let config = try LevelsConfig.load(root: repoRoot)
        return try AgentCommand.implement(task: task, workspaces: [workspace], root: box.root, config: config,
                                          vendor: vendor, scratch: box.base)
    }

    func value(after flag: String, in args: [String]) -> String? {
        args.firstIndex(of: flag).flatMap { args.indices.contains($0 + 1) ? args[$0 + 1] : nil }
    }

    func testEachLevelGetsTheModelAndEffortTheConfigSays() throws {
        let two = try invocation(level: 2, vendor: .claude).args
        XCTAssertEqual(value(after: "--model", in: two), "claude-sonnet-5-5")
        XCTAssertEqual(value(after: "--effort", in: two), "high")
        let five = try invocation(level: 5, vendor: .claude).args
        XCTAssertEqual(value(after: "--model", in: five), "claude-opus-5-5")
        XCTAssertEqual(value(after: "--effort", in: five), "xhigh")
        XCTAssertTrue(five.first { $0.contains("Level: 5") }?.contains("plan first") ?? false)
    }

    func testAnImplementerCanCommitButCannotPush() throws {
        let args = try invocation(level: 2, vendor: .claude).args
        XCTAssertTrue(args.contains("Bash(git commit:*)"))
        XCTAssertTrue(args.contains { $0.hasPrefix("Bash(git -C ") && $0.hasSuffix(" commit:*)") }, "the -C form agents reach for is allowed too")
        XCTAssertTrue(args.contains("Bash(make test:*)"), "the project's own commands are allowed")
        // Look at the permission patterns only. The prompt is an argument too, and it talks about pushing.
        let patterns = args.filter { $0 == "Bash" || $0.hasPrefix("Bash(") }
        let forbidden = ["push", "fetch", "pull", "checkout", "switch", "reset", "rebase", "merge", "remote"]
        XCTAssertFalse(patterns.contains { p in forbidden.contains { p.contains(" \($0):") } }, "no pattern lets git leave the branch or the machine")
        XCTAssertFalse(patterns.contains { $0.contains("gh ") || $0 == "Bash" || $0 == "Bash(git:*)" || $0.contains("curl") })
        XCTAssertEqual(value(after: "--permission-mode", in: args), "acceptEdits")
    }

    func testLevelSixRunsAnOrchestratorWithWorkersOnTheirOwnModel() throws {
        let args = try invocation(level: 6, vendor: .claude).args
        XCTAssertEqual(value(after: "--model", in: args), "claude-fable-5-2")
        let agents = try XCTUnwrap(value(after: "--agents", in: args))
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(agents.utf8)) as? [String: [String: String]])
        XCTAssertEqual(json["worker"]?["model"], "claude-opus-5-5")
        XCTAssertEqual(json["worker"]?["effort"], "high")
        XCTAssertNil(json["verifier"], "only level 7 has a verifier")
        XCTAssertTrue(args.contains("Agent"))
    }

    func testLevelSevenIsToldWhetherItsPlanIsApproved() throws {
        let first = try invocation(level: 7, vendor: .claude).args
        XCTAssertTrue(first.contains { $0.contains("not approved yet") })
        let second = try invocation(level: 7, vendor: .claude, planStatus: "approved").args
        XCTAssertTrue(second.contains { $0.contains("is approved, do the work") })
        XCTAssertNotNil(try XCTUnwrap(value(after: "--agents", in: second)).range(of: "verifier"))
    }

    func testCodexUsesItsFixedModelAndStopsAtItsCeiling() throws {
        let args = try invocation(level: 4, vendor: .codex).args
        XCTAssertEqual(value(after: "-m", in: args), "gpt-6.2-sol")
        XCTAssertTrue(args.contains("model_reasoning_effort=\"ultra\""))
        XCTAssertEqual(value(after: "-s", in: args), "workspace-write")
        XCTAssertThrowsError(try invocation(level: 5, vendor: .codex))
    }
}

final class RunTests: XCTestCase {
    func testARunEndsInReviewWithOneCommitTheOutcomeAndAPrDescription() throws {
        let box = try Sandbox()
        let task = try box.readyTask()
        let outcome = try Run.start(id: task.front.id, store: box.store, options: RunOptions(push: false))

        XCTAssertEqual(outcome.status, .inReview, outcome.note)
        XCTAssertEqual(outcome.lintIssues, [])
        let after = try box.store.find(id: task.front.id)
        XCTAssertEqual(after.front.branch, "task/T-0001-add-the-missing-file")
        XCTAssertEqual(after.front.implementer, "claude")
        XCTAssertEqual(after.front.reviewer, "codex")
        XCTAssertTrue(after.document.body.contains("The file is there now."), "the Outcome came back to the working copy")
        XCTAssertTrue(FileManager.default.fileExists(atPath: after.folder.appendingPathComponent("pr.md").path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: after.folder.appendingPathComponent("report.md").path))

        let workspace = try Workspace.prepareAll(task: after, projects: try ProjectsConfig.load(root: box.root))[0]
        XCTAssertEqual(try workspace.commitCount(), 2)
        XCTAssertFalse(FileManager.default.fileExists(atPath: box.repo.appendingPathComponent("missing.txt").path), "the main checkout never sees the work")

        let review = try Review.start(id: task.front.id, store: box.store, post: false)
        XCTAssertEqual(review.reviewer, .codex)
        XCTAssertFalse(review.posted)
        XCTAssertTrue(try String(contentsOf: review.file, encoding: .utf8).hasPrefix("Merge."))
        XCTAssertEqual(review.lintIssues, [])
    }

    func testSendingATaskBackPutsTheReviewInTheBriefAndTheSecondPassBuildsOnTheFirst() throws {
        let box = try Sandbox()
        let task = try box.readyTask()
        _ = try Run.start(id: task.front.id, store: box.store, options: RunOptions(push: false))
        _ = try Review.start(id: task.front.id, store: box.store, post: false)

        try Review.sendBack(id: task.front.id, store: box.store, note: "also rename it")
        var after = try box.store.find(id: task.front.id)
        XCTAssertEqual(after.front.status, .ready)
        func brief() throws -> String { try String(contentsOf: after.folder.appendingPathComponent("brief.md"), encoding: .utf8) }
        XCTAssertTrue(try brief().contains("> Merge."))
        XCTAssertTrue(try brief().contains("From the user: also rename it"))
        XCTAssertThrowsError(try Review.sendBack(id: task.front.id, store: box.store), "only a task in review can be sent back")

        let second = try Run.start(id: task.front.id, store: box.store, options: RunOptions(push: false))
        XCTAssertEqual(second.status, .inReview, second.note)
        // Sending it back a second time replaces the section instead of stacking another one.
        try Review.sendBack(id: task.front.id, store: box.store)
        XCTAssertEqual(try brief().components(separatedBy: "## Review to address").count, 2, "exactly one section")
        XCTAssertFalse(try brief().contains("From the user"), "the old note went with the old section")
        after = try box.store.find(id: task.front.id)
        let workspace = try Workspace.prepareAll(task: after, projects: try ProjectsConfig.load(root: box.root))[0]
        let log = try Shell.run("git", ["log", "--format=%s", "\(workspace.base)..HEAD"], in: workspace.directory)
        XCTAssertTrue(log.contains("Update task docs for T-0001"), log)
        XCTAssertTrue(log.contains("Add task docs for T-0001"), "the first pass is still there: \(log)")
    }

    func testThePullRequestFooterSaysWhoWroteItAndThatNothingMergesItself() throws {
        let config = try LevelsConfig.load(root: repoRoot)
        let footer = Run.footer(vendor: .claude, level: try XCTUnwrap(config.level(1)), config: config)
        XCTAssertTrue(footer.contains("Claude (`claude-sonnet-5-5`)"))
        XCTAssertTrue(footer.contains("reviewed by Codex"))
        XCTAssertTrue(footer.contains("nothing here merges itself"))
        XCTAssertTrue(Run.footer(vendor: .codex, level: try XCTUnwrap(config.level(2)), config: config).contains("`gpt-6.2-sol`"))
    }

    func testAnAgentThatCommitsNothingFailsTheRun() throws {
        let box = try Sandbox(claude: "printf '{\"result\":\"Looked around. Changed nothing.\",\"is_error\":false}'")
        let task = try box.readyTask()
        let outcome = try Run.start(id: task.front.id, store: box.store, options: RunOptions(push: false))
        XCTAssertEqual(outcome.status, .failed)
        XCTAssertTrue(outcome.note.contains("committed nothing"), outcome.note)
    }

    func testAnAgentThatStopsOnAQuestionHandsItToAta() throws {
        let box = try Sandbox(claude: "printf '{\"result\":\"QUESTION: Is the file meant to be empty?\",\"is_error\":false}'")
        let task = try box.readyTask()
        let outcome = try Run.start(id: task.front.id, store: box.store, options: RunOptions(push: false))
        XCTAssertEqual(outcome.status, .needsInput)
        XCTAssertEqual(try box.store.find(id: task.front.id).front.questions.last?.q, "Is the file meant to be empty?")
    }

    func testALevelSevenFirstRunStopsAtThePlan() throws {
        let planner = """
        docs_folder=$(printf '%s\\n' "$2" | sed -n 's/^Docs folder: //p')
        printf '# Plan\\n\\nPart one. Part two.\\n' > "$docs_folder/plan.md"
        git add -A && git commit --quiet -m "Add the plan"
        printf '{"result":"The plan is waiting for approval.","is_error":false}'
        """
        let box = try Sandbox(claude: planner)
        let task = try box.readyTask(level: 7)
        let outcome = try Run.start(id: task.front.id, store: box.store, options: RunOptions(push: false))
        XCTAssertEqual(outcome.status, .triaged, outcome.note)
        let after = try box.store.find(id: task.front.id)
        XCTAssertEqual(after.front.planStatus, "pending")
        XCTAssertTrue(FileManager.default.fileExists(atPath: after.folder.appendingPathComponent("plan.md").path))
    }
}

final class TickTests: XCTestCase {
    func testTheQueueIsPriorityFirstThenOldest() throws {
        let box = try Sandbox()
        func add(_ title: String, _ priority: String, _ created: String) throws {
            var task = try box.store.create(project: "demo", title: title, request: "x", priority: priority)
            task.document.front.created = created
            try box.store.save(task)
        }
        try add("late p2", "p2", "2026-12-03T10:00:00Z")
        try add("early p2", "p2", "2026-12-01T10:00:00Z")
        try add("p0", "p0", "2026-12-03T12:00:00Z")
        XCTAssertEqual(Tick.queue(box.store.all().tasks, status: .inbox).map(\.front.title), ["p0", "early p2", "late p2"])
    }

    func testCodexOnlyStepsInWhenClaudesBudgetIsGone() throws {
        let box = try Sandbox()
        let config = try LevelsConfig.load(root: repoRoot)
        let small = try box.readyTask(level: 3)
        XCTAssertEqual(Tick.vendor(for: small, config: config, claudeBudgetLeft: true), .claude)
        XCTAssertEqual(Tick.vendor(for: small, config: config, claudeBudgetLeft: false), .codex)
        let risky = try box.readyTask(level: 3, flags: ["money"])
        XCTAssertEqual(Tick.vendor(for: risky, config: config, claudeBudgetLeft: false), .claude)
    }

    func testADryTickRunsTheWholeLoopLocallyAndCountsTheRun() throws {
        let box = try Sandbox()
        let task = try box.readyTask()
        var lines: [String] = []
        try Tick.run(store: box.store, options: TickOptions(push: false), log: { lines.append($0) })
        let after = try box.store.find(id: task.front.id)
        XCTAssertEqual(after.front.status, .inReview, lines.joined(separator: "\n"))
        XCTAssertTrue(lines.contains { $0.contains("reviewed by codex") }, lines.joined(separator: "\n"))
        let today = String(Timestamp.string(Date()).prefix(10))
        XCTAssertEqual(Tick.runsStarted(on: today, in: box.store.all().tasks), 1)
    }

    func testRunNowRunsOneTaskWithItsReviewAndLeavesTheRest() throws {
        let box = try Sandbox()
        let task = try box.readyTask()
        let other = try box.readyTask()
        let inbox = try box.store.create(project: "demo", title: "Later", request: "sonra")
        var lines: [String] = []
        try Tick.runNow(id: task.front.id, store: box.store, options: TickOptions(push: false), log: { lines.append($0) })
        XCTAssertEqual(try box.store.find(id: task.front.id).front.status, .inReview, lines.joined(separator: "\n"))
        XCTAssertTrue(lines.contains { $0.contains("reviewed by codex") }, lines.joined(separator: "\n"))
        XCTAssertEqual(try box.store.find(id: other.front.id).front.status, .ready)
        XCTAssertEqual(try box.store.find(id: inbox.front.id).front.status, .inbox)
        XCTAssertNil(TickLock.holder(box.store), "the lock is let go when the run is over")
    }

    func testRunNowWaitsWhileATickHoldsTheLock() throws {
        let box = try Sandbox()
        let task = try box.readyTask()
        try TickLock.take(box.store)
        defer { TickLock.release(box.store) }
        XCTAssertThrowsError(try Tick.runNow(id: task.front.id, store: box.store, options: TickOptions(push: false), log: { _ in }))
        XCTAssertEqual(try box.store.find(id: task.front.id).front.status, .ready)
    }

    func testAnHourlyTickLeavesARunNowAlone() throws {
        let box = try Sandbox()
        var task = try box.readyTask()
        // What a Run now in the middle of its work looks like to the tick: the task is running and the lock is held.
        try StatusFlow.move(&task.document.front, to: .running, by: .runner)
        try box.store.save(task)
        try TickLock.take(box.store)
        defer { TickLock.release(box.store) }
        var lines: [String] = []
        try Tick.run(store: box.store, options: TickOptions(push: false), log: { lines.append($0) })
        XCTAssertEqual(try box.store.find(id: task.front.id).front.status, .running, lines.joined(separator: "\n"))
    }

    func testADetachedProcessGetsItsOwnSessionAndWritesToTheLog() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("parabola-spawn-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let log = dir.appendingPathComponent("tick.log")
        try "before\n".write(to: log, atomically: true, encoding: .utf8)
        let pid = try spawnDetached("/bin/sh", ["-c", "echo out; echo err >&2; ps -o sess= -p $$ > sid; pwd > where"], cwd: dir, log: log)
        var status: Int32 = 0
        waitpid(pid, &status, 0)
        XCTAssertEqual(status, 0)
        XCTAssertEqual(try String(contentsOf: log, encoding: .utf8), "before\nout\nerr\n", "appended, stdout and stderr together")
        let cwd = try String(contentsOf: dir.appendingPathComponent("where"), encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines)
        XCTAssertTrue(cwd.hasSuffix(dir.lastPathComponent), cwd)
        XCTAssertNotEqual(getsid(pid), getsid(0), "a session of its own, so the app quitting does not take it down")
    }

    func testRunNowOnlyStartsReadyTasks() throws {
        let box = try Sandbox()
        let inbox = try box.store.create(project: "demo", title: "Not yet", request: "daha degil")
        XCTAssertThrowsError(try Tick.runNow(id: inbox.front.id, store: box.store, options: TickOptions(push: false), log: { _ in }))
        XCTAssertNil(TickLock.holder(box.store))
    }
}
