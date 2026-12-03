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
        let lock = store.tasksDirectory.appendingPathComponent(".tick.lock")
        let fm = FileManager.default
        if let holder = try? String(contentsOf: lock, encoding: .utf8), let pid = Int32(holder.trimmingCharacters(in: .whitespacesAndNewlines)), kill(pid, 0) == 0 {
            log("another tick is still running (pid \(pid)), leaving it alone")
            return
        }
        if !options.dryRun {
            try fm.createDirectory(at: store.tasksDirectory, withIntermediateDirectories: true)
            try "\(ProcessInfo.processInfo.processIdentifier)".write(to: lock, atomically: true, encoding: .utf8)
        }
        defer { if !options.dryRun { try? fm.removeItem(at: lock) } }

        var (tasks, problems) = store.all()
        problems.forEach { log("skipped \($0)") }

        // 1. Nothing else runs between ticks, so a task still triaging or running was cut off.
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
            log("\(task.front.id): run on \(vendor.rawValue), level \(level)")
            let outcome = try Run.start(id: task.front.id, store: store, options: RunOptions(push: options.push, vendor: vendor), now: now)
            started += 1
            log("\(task.front.id): \(outcome.status.rawValue). \(outcome.note)")
            outcome.lintIssues.forEach { log("\(task.front.id): lint, \($0)") }
            if outcome.status == .inReview {
                do {
                    let review = try Review.start(id: task.front.id, store: store, post: options.push, now: now)
                    log("\(task.front.id): reviewed by \(review.reviewer.rawValue)" + (review.posted ? ", posted on the pull request" : ""))
                } catch {
                    log("\(task.front.id): review failed, \(error)")
                }
            }
        }
    }
}
