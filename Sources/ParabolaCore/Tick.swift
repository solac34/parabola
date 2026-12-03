import Foundation

public struct TickOptions {
    /// Push branches, open pull requests and post reviews. Off keeps everything on this machine.
    public var push = true
    /// Only report what would happen. No model is called and nothing is written.
    public var dryRun = false

    public init(push: Bool = true, dryRun: Bool = false) {
        self.push = push
        self.dryRun = dryRun
    }
}

/// What the hourly job does, in order. It exits without calling a model when there is nothing to do.
public enum Tick {
    /// Tasks in the order they should be picked up: priority first, then the oldest.
    public static func queue(_ tasks: [StoredTask], status: TaskStatus) -> [StoredTask] {
        tasks.filter { $0.front.status == status }
            .sorted { ($0.front.priority, $0.front.created) < ($1.front.priority, $1.front.created) }
    }

    /// Runs that started today, counted from the run logs. This is the daily auto-run budget's meter.
    public static func runsStarted(on day: String, in tasks: [StoredTask]) -> Int {
        let fm = FileManager.default
        return tasks.reduce(0) { total, task in
            let names = (try? fm.contentsOfDirectory(atPath: task.folder.appendingPathComponent("runs").path)) ?? []
            return total + names.filter { $0.hasPrefix(day) && $0.contains("-run-") && $0.hasSuffix(".json") }.count
        }
    }

    /// Codex takes a run when Claude's daily budget is used up and the task is one Codex may implement.
    public static func vendor(for task: StoredTask, config: LevelsConfig, claudeBudgetLeft: Bool) -> Vendor {
        guard !claudeBudgetLeft, config.codexRoles.implementWhenClaudeIsBusy, let level = task.front.level,
              config.codexMayImplement(level: level, flags: task.front.riskFlags, selfContained: task.front.selfContained ?? false)
        else { return .claude }
        return .codex
    }

    public static func run(store: TaskStore, options: TickOptions = TickOptions(), now: Date = Date(),
                           log: (String) -> Void = { print($0) }) throws {
        let config = try LevelsConfig.load(root: store.root)
        if let pid = TickLock.holder(store) {
            log("another tick is still running (pid \(pid)), leaving it alone")
            return
        }
        if !options.dryRun { try TickLock.take(store) }
        defer { if !options.dryRun { TickLock.release(store) } }

        var (tasks, problems) = store.all()
        problems.forEach { log("skipped \($0)") }

        // 1. Runs between ticks hold the lock, so a task still triaging or running was cut off.
        for var task in tasks where task.front.status == .triaging || task.front.status == .running {
            log("\(task.front.id): was \(task.front.status.rawValue) when the last tick ended, marking failed")
            guard !options.dryRun else { continue }
            try StatusFlow.move(&task.document.front, to: .failed, by: .runner, now: now)
            try store.save(task)
        }

        // 2. A task is done when every one of its pull requests is merged.
        for var task in queue(tasks, status: .inReview) {
            let prs = task.front.prs.isEmpty ? [task.front.pr].compactMap { $0 }.filter { !$0.isEmpty } : task.front.prs
            guard !prs.isEmpty else { continue }
            let states = prs.compactMap { pr in
                (try? Shell.run("gh", ["pr", "view", pr, "--json", "state", "--jq", ".state"], in: store.root))?
                    .trimmingCharacters(in: .whitespacesAndNewlines)
            }
            guard states.count == prs.count, states.allSatisfy({ $0 == "MERGED" }) else { continue }
            log("\(task.front.id): \(prs.count == 1 ? "pull request" : "all \(prs.count) pull requests") merged, done")
            guard !options.dryRun else { continue }
            try StatusFlow.move(&task.document.front, to: .done, by: .runner, now: now)
            try store.save(task)
            if let projects = try? ProjectsConfig.load(root: store.root) { Workspace.removeAll(task: task, projects: projects) }
        }

        // 3. Triage what is new.
        for task in queue(tasks, status: .inbox) {
            guard !options.dryRun else { log("\(task.front.id): would triage"); continue }
            log("\(task.front.id): triage")
            do {
                let outcome = try Triage.run(id: task.front.id, store: store, now: now)
                log("\(task.front.id): \(outcome.status.rawValue). \(outcome.note)")
            } catch {
                log("\(task.front.id): triage did not start, \(error)")
            }
        }

        // 4. Run what is ready, one at a time. A task the user approved by hand always runs.
        //    One that reached ready on its own needs room in the daily budget.
        tasks = store.all().tasks
        let today = String(Timestamp.string(now).prefix(10))
        var started = runsStarted(on: today, in: tasks)
        for task in queue(tasks, status: .ready) {
            guard let level = task.front.level else { continue }
            let auto = config.autoRuns(level: level, flags: task.front.riskFlags)
            let budgetLeft = started < config.limits.maxAutoRunsPerDay
            let vendor = vendor(for: task, config: config, claudeBudgetLeft: budgetLeft)
            if auto, !budgetLeft, vendor == .claude {
                log("\(task.front.id): waits, today's \(config.limits.maxAutoRunsPerDay) auto-runs are used")
                continue
            }
            guard !options.dryRun else { log("\(task.front.id): would run on \(vendor.rawValue)"); continue }
            try runAndReview(id: task.front.id, level: level, vendor: vendor, store: store, options: options, now: now, log: log)
            started += 1
        }
    }

    /// One ready task now, the way step 4 runs it, without waiting for the top of the hour.
    /// It holds the tick's lock while it works, so an hourly tick that comes round in the
    /// meantime leaves everything alone instead of marking this task failed. The user asked
    /// for it, so the daily auto-run budget does not hold it back, the same as a task
    /// approved by hand. The run still counts toward the day's total.
    public static func runNow(id: String, store: TaskStore, options: TickOptions = TickOptions(), now: Date = Date(),
                              log: (String) -> Void = { print($0) }) throws {
        if let pid = TickLock.holder(store) {
            throw CommandError(command: "run now", output: "a tick is running right now (pid \(pid)), try again when it's done")
        }
        if !options.dryRun { try TickLock.take(store) }
        defer { if !options.dryRun { TickLock.release(store) } }

        let task = try store.find(id: id)
        guard task.front.status == .ready else { throw RunError.wrongStatus(expected: .ready, actual: task.front.status) }
        guard let level = task.front.level else { throw AgentCommandError.noLevel }
        let vendor = Vendor(rawValue: task.front.implementer ?? "claude") ?? .claude
        guard !options.dryRun else { log("\(id): would run now on \(vendor.rawValue)"); return }
        log("\(id): run now, asked for by hand")
        try runAndReview(id: id, level: level, vendor: vendor, store: store, options: options, now: now, log: log)
    }

    /// The run, then the other vendor's review when the run opened a pull request.
    static func runAndReview(id: String, level: Int, vendor: Vendor, store: TaskStore, options: TickOptions, now: Date,
                             log: (String) -> Void) throws {
        log("\(id): run on \(vendor.rawValue), level \(level)")
        let outcome = try Run.start(id: id, store: store, options: RunOptions(push: options.push, vendor: vendor), now: now)
        log("\(id): \(outcome.status.rawValue). \(outcome.note)")
        outcome.lintIssues.forEach { log("\(id): lint, \($0)") }
        guard outcome.status == .inReview else { return }
        do {
            let review = try Review.start(id: id, store: store, post: options.push, now: now)
            log("\(id): reviewed by \(review.reviewer.rawValue)" + (review.posted ? ", posted on the pull request" : ""))
        } catch {
            log("\(id): review failed, \(error)")
        }
    }
}

/// The file that says a process is working on tasks: the pid of the hourly tick or of a
/// Run now. Both take it, so two of them never run tasks at the same time, and a task
/// left running or triaging while nobody holds it really was cut off.
public enum TickLock {
    static func file(_ store: TaskStore) -> URL { store.tasksDirectory.appendingPathComponent(".tick.lock") }

    /// The pid holding the lock, when that process is still alive. A lock left by a process
    /// that died does not count.
    public static func holder(_ store: TaskStore) -> Int32? {
        guard let text = try? String(contentsOf: file(store), encoding: .utf8),
              let pid = Int32(text.trimmingCharacters(in: .whitespacesAndNewlines)), kill(pid, 0) == 0 else { return nil }
        return pid
    }

    static func take(_ store: TaskStore) throws {
        try FileManager.default.createDirectory(at: store.tasksDirectory, withIntermediateDirectories: true)
        try "\(ProcessInfo.processInfo.processIdentifier)".write(to: file(store), atomically: true, encoding: .utf8)
    }

    static func release(_ store: TaskStore) {
        try? FileManager.default.removeItem(at: file(store))
    }
}
