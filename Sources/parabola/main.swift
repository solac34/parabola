import ArgumentParser
import Foundation
import ParabolaCore

struct RootOption: ParsableArguments {
    @Option(name: .long, help: "Path of the Parabola repo. Default: PARABOLA_ROOT, then the nearest parent with config/levels.yaml.")
    var root: String?

    func store() throws -> TaskStore {
        guard let url = TaskStore.locateRoot(explicit: root) else {
            throw ValidationError("cannot find the Parabola root, pass --root")
        }
        return TaskStore(root: url)
    }
}

struct Parabola: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "parabola",
        abstract: "Task files, triage and runs for Parabola.",
        subcommands: [
            List.self, New.self, Lint.self, TriageCommand.self, Questions.self, AnswerCommand.self,
            Approve.self, RunCommand.self, ReviewCommand.self, Revise.self, Publish.self, TickCommand.self, Projects.self, AutomationCommand.self, VoiceCommand.self,
        ]
    )
}

struct List: ParsableCommand {
    static let configuration = CommandConfiguration(abstract: "Show every task and where it stands.")
    @OptionGroup var rootOption: RootOption

    func run() throws {
        let (tasks, problems) = try rootOption.store().all()
        for task in tasks {
            let f = task.front
            let level = f.level.map { "L\($0)" } ?? f.provisionalLevel.map { "L\($0)?" } ?? "--"
            let status = f.status.rawValue.padding(toLength: 11, withPad: " ", startingAt: 0)
            print("\(f.id)  \(f.priority)  \(level)  \(status)  \(f.project)  \(f.title)")
        }
        if tasks.isEmpty { print("No tasks yet.") }
        for problem in problems { FileHandle.standardError.write(Data("skipped \(problem)\n".utf8)) }
    }
}

struct New: ParsableCommand {
    static let configuration = CommandConfiguration(abstract: "Create a task in the inbox, the way the app will.")
    @OptionGroup var rootOption: RootOption
    @Option(help: "Project key from config/projects.yaml.") var project: String
    @Option(help: "Short title. Triage may rewrite it.") var title: String
    @Option(help: "The request, in your own words. Kept untouched.") var request: String
    @Option(help: "p0 to p3.") var priority: String = "p2"

    func run() throws {
        let task = try rootOption.store().create(project: project, title: title, request: request, priority: priority)
        print("\(task.front.id) created at \(task.folder.path)")
    }
}

struct Lint: ParsableCommand {
    static let configuration = CommandConfiguration(abstract: "Check a doc written for people against the voice rules.")
    @Argument(help: "Markdown files to check.") var files: [String]
    @Option(help: "Task level, for the level 1 heading rule. Read from the frontmatter when the file has one.") var level: Int?

    func run() throws {
        var total = 0
        for path in files {
            let text = try String(contentsOfFile: path, encoding: .utf8)
            let fromFile = (try? TaskDocument.parse(text))?.front.level
            let issues = VoiceLint.check(text, level: level ?? fromFile)
            for issue in issues { print("\(path): \(issue)") }
            total += issues.count
        }
        if total > 0 { throw ExitCode(1) }
        print("clean")
    }
}

struct TriageCommand: ParsableCommand {
    static let configuration = CommandConfiguration(commandName: "triage", abstract: "Triage one inbox task: write its docs and set its level.")
    @OptionGroup var rootOption: RootOption
    @Argument(help: "Task id, for example T-0007.") var id: String

    func run() throws {
        let outcome = try Triage.run(id: id, store: rootOption.store())
        print("\(id): \(outcome.status.rawValue). \(outcome.note)")
        if let raw = outcome.rawLevel, let level = outcome.level, raw != level {
            print("triage said level \(raw), a risk floor raised it to \(level)")
        }
        for issue in outcome.lintIssues { print("lint, \(issue)") }
    }
}

struct Questions: ParsableCommand {
    static let configuration = CommandConfiguration(abstract: "Show what triage asked about a task, with the answers it suggests.")
    @OptionGroup var rootOption: RootOption
    @Argument(help: "Task id.") var id: String

    func run() throws {
        let front = try rootOption.store().find(id: id).front
        if front.questions.isEmpty { print("No questions on \(front.id)."); return }
        if let level = front.provisionalLevel { print("Probably level \(level) if the suggested answers hold.\n") }
        for (index, question) in front.questions.enumerated() {
            print("\(index + 1). \(question.q)")
            for (n, option) in question.options.enumerated() {
                let mark = n == 0 ? " (suggested)" : ""
                print("   \(n + 1)) \(option.label)\(mark)" + (option.detail.map { ". \($0)" } ?? ""))
            }
            print("   answer: \(question.a ?? "open")\n")
        }
    }
}

struct AnswerCommand: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "answer",
        abstract: "Answer a question on a task. When the last one is answered the task goes back to the inbox."
    )
    @OptionGroup var rootOption: RootOption
    @Argument(help: "Task id.") var id: String
    @Argument(help: "Question number, as shown by `questions`.") var question: Int?
    @Option(help: "Pick one of the offered options by its number.") var pick: Int?
    @Option(help: "Answer in your own words instead.") var other: String?
    @Flag(help: "Take the suggested answer for every question still open.") var acceptSuggested = false

    func run() throws {
        let store = try rootOption.store()
        var task = try store.find(id: id)
        if acceptSuggested {
            try Answers.acceptSuggestions(of: &task.document.front)
        } else {
            guard let number = question else { throw ValidationError("give a question number, or --accept-suggested") }
            let answer: Answer
            if let pick { answer = .option(pick) } else if let other { answer = .other(other) } else {
                throw ValidationError("give --pick or --other")
            }
            try Answers.apply(answer, toQuestion: number, of: &task.document.front)
        }
        try store.save(task)
        let open = task.front.questions.filter(\.isOpen).count
        print(open == 0 ? "\(task.front.id): all answered, status is \(task.front.status.rawValue)" : "\(task.front.id): \(open) still open")
    }
}

struct Approve: ParsableCommand {
    static let configuration = CommandConfiguration(abstract: "Approve a triaged task so it can run. For a level 7 task with a pending plan, this approves the plan.")
    @OptionGroup var rootOption: RootOption
    @Argument(help: "Task id.") var id: String
    @Option(help: "Change the level before approving.") var level: Int?

    func run() throws {
        let store = try rootOption.store()
        var task = try store.find(id: id)
        if let level { task.document.front.level = level }
        if task.front.planStatus == "pending" { task.document.front.planStatus = "approved" }
        try StatusFlow.move(&task.document.front, to: .ready, by: .app)
        try store.save(task)
        print("\(task.front.id): ready, level \(task.front.level.map(String.init) ?? "?")")
    }
}

struct RunCommand: ParsableCommand {
    static let configuration = CommandConfiguration(commandName: "run", abstract: "Run one ready task in its own worktree and open a pull request.")
    @OptionGroup var rootOption: RootOption
    @Argument(help: "Task id.") var id: String
    @Flag(help: "Stay on this machine: no push, no pull request.") var noPush = false
    @Option(help: "claude or codex. Default: what the task says.") var vendor: String?

    func run() throws {
        let options = RunOptions(push: !noPush, vendor: vendor.flatMap(Vendor.init(rawValue:)))
        let outcome = try Run.start(id: id, store: rootOption.store(), options: options)
        print("\(id): \(outcome.status.rawValue). \(outcome.note)")
        if let pr = outcome.pullRequest { print(pr) }
        outcome.lintIssues.forEach { print("lint, \($0)") }
    }
}

struct ReviewCommand: ParsableCommand {
    static let configuration = CommandConfiguration(commandName: "review", abstract: "Have the other vendor review a task that is in review.")
    @OptionGroup var rootOption: RootOption
    @Argument(help: "Task id.") var id: String
    @Flag(help: "Write review.md only, do not comment on the pull request.") var noPost = false

    func run() throws {
        let outcome = try Review.start(id: id, store: rootOption.store(), post: !noPost)
        print("\(id): reviewed by \(outcome.reviewer.rawValue), \(outcome.file.path)" + (outcome.posted ? ", posted" : ""))
        outcome.lintIssues.forEach { print("lint, \($0)") }
    }
}

struct Revise: ParsableCommand {
    static let configuration = CommandConfiguration(abstract: "Send a reviewed task back for another pass. The review goes into the brief.")
    @OptionGroup var rootOption: RootOption
    @Argument(help: "Task id.") var id: String
    @Option(help: "Something of your own to add for the agent.") var note: String?

    func run() throws {
        try Review.sendBack(id: id, store: rootOption.store(), note: note)
        print("\(id): ready for another pass")
    }
}

struct Publish: ParsableCommand {
    static let configuration = CommandConfiguration(abstract: "Push the branch of a task that ran with --no-push and open its pull request.")
    @OptionGroup var rootOption: RootOption
    @Argument(help: "Task id.") var id: String

    func run() throws {
        print(try Run.publish(id: id, store: rootOption.store()))
    }
}

struct Projects: ParsableCommand {
    static let configuration = CommandConfiguration(abstract: "List projects, their sections and repos. Seeds state/parabola.sqlite from config/projects.yaml when it is missing or empty.")
    @OptionGroup var rootOption: RootOption

    func run() throws {
        let store = try rootOption.store()
        try ProjectDatabase.bootstrap(root: store.root)
        let config = try ProjectsConfig.load(root: store.root)
        let groups = [String?.none] + config.sections.map(Optional.some)
        for section in groups {
            let projects = config.projects.values.filter { $0.section == section }.sorted { $0.name < $1.name }
            guard !projects.isEmpty else { continue }
            print(section ?? "Projects")
            for project in projects {
                print("  \(project.name) (\(project.key))")
                for repo in project.repos { print("    \(repo.name)  \(repo.path)  \(repo.defaultBranch)") }
            }
        }
        print("worktrees: \(config.worktreesDirectory.path)")
    }
}

struct AutomationCommand: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "automation",
        abstract: "Turn the hourly tick on or off, or see whether it is on."
    )
    @OptionGroup var rootOption: RootOption
    @Argument(help: "on, off or status.") var action: String = "status"

    func run() throws {
        let store = try rootOption.store()
        switch action {
        case "on":
            let me = URL(fileURLWithPath: CommandLine.arguments[0]).resolvingSymlinksInPath().path
            try Automation.install(cli: me, root: store.root)
            print("on. Ticks run at the top of every hour, the log is \(Automation.logURL.path)")
        case "off":
            Automation.uninstall()
            print("off")
        default:
            print(Automation.isInstalled ? "on, \(Automation.plistURL.path)" : "off")
        }
    }
}

struct VoiceCommand: ParsableCommand {
    static let configuration = CommandConfiguration(commandName: "voice", abstract: "List the voices, or switch to one.")
    @OptionGroup var rootOption: RootOption
    @Argument(help: "A voice to use, for example preset:data or library:my-team. Leave out to list them.") var source: String?
    @Option(help: "How the docs should sound, in your own words.") var describe: String?

    func run() throws {
        let store = try rootOption.store()
        let current = Voice.current(root: store.root)
        guard let source else {
            for option in Voice.options(root: store.root) {
                print("\(option.source == current.source ? "*" : " ") \(option.source.raw)  \(option.name)  \(option.summary)")
            }
            return
        }
        guard let parsed = VoiceSource(raw: source), Voice.options(root: store.root).contains(where: { $0.source == parsed }) else {
            throw ValidationError("no voice called \(source)")
        }
        try Voice.apply(source: parsed, description: describe ?? current.description, root: store.root)
        print("using \(parsed.raw), written to \(Voice.folder(root: store.root).path)")
    }
}

struct TickCommand: ParsableCommand {
    static let configuration = CommandConfiguration(commandName: "tick", abstract: "What the hourly job runs: close merged tasks, triage the inbox, run what is ready.")
    @OptionGroup var rootOption: RootOption
    @Flag(help: "Stay on this machine: no push, no pull request, no review comment.") var noPush = false
    @Flag(help: "Only print what would happen. No model is called.") var dryRun = false
    @Option(help: "Run only this ready task, now, with its review, under the tick's lock. What the app's Run now starts.") var task: String?

    func run() throws {
        let options = TickOptions(push: !noPush, dryRun: dryRun)
        if let task {
            try Tick.runNow(id: task, store: rootOption.store(), options: options)
        } else {
            try Tick.run(store: rootOption.store(), options: options)
        }
    }
}

Parabola.main()
