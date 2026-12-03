import AppKit
import Foundation
import Observation
import ParabolaCore

enum SidebarItem: Hashable {
    case all
    case project(String)
    case section(BoardSection)
}

/// A project being created or edited in the sheet. Nothing is saved until Save.
struct ProjectDraft: Identifiable {
    let id = UUID()
    /// Nil for a new project. The key of an existing one never changes.
    var key: String?
    var name: String
    var section: String?
    var repos: [RepoConfig]

    var isNew: Bool { key == nil }
}

/// Everything the app shows and every change it makes. The views only read this and call
/// its methods. Each method is a thin call into ParabolaCore, the same code the CLI uses.
@Observable
final class AppModel {
    static let shared = AppModel()

    var root: URL?
    var tasks: [StoredTask] = []
    var problems: [String] = []
    var config: LevelsConfig?
    var projects: ProjectsConfig?
    var filter: SidebarItem? = .all
    var selection: String?
    var lastError: String?
    var busy: String?
    /// Tasks triaged from the app right now, so their buttons can show it.
    var triagingNow: Set<String> = []
    /// Tasks started with Run now whose process has not exited yet.
    var runningNow: Set<String> = []
    /// When the next hourly tick runs, or nil when the tick is off. Every label that shows the
    /// time reads it from here, and reload moves it on when the hour turns, so they all change together.
    var nextTick: String?
    /// The project sheet, when it is open.
    var draft: ProjectDraft?
    /// Settings from the local database: tool paths, the voice, whether setup is done.
    var settings: [String: String] = [:]
    /// What setup found for each tool, refreshed while the accounts step is open.
    var accounts: [Account: AccountStatus] = [:]
    var checkingAccounts = false

    @ObservationIgnored private var timer: Timer?

    init(root: URL? = nil, autoRefresh: Bool = true) {
        LaunchEnvironment.extendPath()
        self.root = root ?? AppModel.findRoot()
        if let root = self.root {
            // The first start seeds the local database from config/projects.yaml.
            do { try ProjectDatabase.bootstrap(root: root) } catch { lastError = "\(error)" }
        }
        reload()
        if autoRefresh {
            // The hourly tick and the CLI write the same files. Reading them again every few
            // seconds keeps the window honest without any server in between.
            timer = Timer.scheduledTimer(withTimeInterval: 4, repeats: true) { [weak self] _ in self?.reload() }
        }
    }

    /// Where the Parabola repo is: chosen before, set in the app bundle, or found from here.
    static func findRoot() -> URL? {
        if let saved = UserDefaults.standard.string(forKey: "parabolaRoot"),
           FileManager.default.fileExists(atPath: saved + "/config/levels.yaml") {
            return URL(fileURLWithPath: saved)
        }
        if let bundled = Bundle.main.object(forInfoDictionaryKey: "ParabolaRoot") as? String,
           FileManager.default.fileExists(atPath: bundled + "/config/levels.yaml") {
            return URL(fileURLWithPath: bundled)
        }
        return TaskStore.locateRoot()
    }

    func setRoot(_ url: URL) {
        UserDefaults.standard.set(url.path, forKey: "parabolaRoot")
        root = url
        try? ProjectDatabase.bootstrap(root: url)
        reload()
    }

    var store: TaskStore? { root.map(TaskStore.init) }

    func reload() {
        guard let store else { return }
        let (tasks, problems) = store.all()
        self.tasks = tasks
        self.problems = problems
        config = try? LevelsConfig.load(root: store.root)
        projects = try? ProjectsConfig.load(root: store.root)
        settings = ProjectDatabase.settings(root: store.root)
        let tick = Automation.isInstalled ? Board.nextTick(after: Date()) : nil
        if tick != nextTick { nextTick = tick }
    }

    // MARK: Setup

    var setupNeeded: Bool { root != nil && settings["setup_completed"] != "1" }

    private func setSetting(_ key: String, _ value: String?) {
        withDatabase { try $0.setSetting(key, value) }
    }

    /// Checks the three tools off the main thread and remembers where they are.
    func refreshAccounts() {
        guard !checkingAccounts else { return }
        checkingAccounts = true
        let saved = settings
        DispatchQueue.global().async {
            var found: [Account: AccountStatus] = [:]
            for account in Account.allCases {
                found[account] = Accounts.check(account, saved: saved["\(account.rawValue)_bin"])
            }
            DispatchQueue.main.async {
                self.accounts = found
                self.checkingAccounts = false
                for (account, status) in found {
                    if let path = status.path, saved["\(account.rawValue)_bin"] != path { self.setSetting("\(account.rawValue)_bin", path) }
                }
            }
        }
    }

    /// Opens the tool's own sign-in in Terminal. Parabola never handles the credentials.
    func signIn(_ account: Account) {
        guard let bin = accounts[account]?.path else { return }
        run(title: "Sign in to \(account.title)", command: account.signInCommand(bin: bin))
    }

    func updateClaude() {
        guard let bin = accounts[.claude]?.path else { return }
        run(title: "Update Claude Code", command: "\"\(bin)\" update")
    }

    func getTool(_ account: Account) { NSWorkspace.shared.open(account.installPage) }

    private func run(title: String, command: String) {
        do {
            NSWorkspace.shared.open(try Accounts.terminalScript(title: title, command: command))
        } catch {
            lastError = "\(error)"
        }
    }

    /// Without a Codex sign-in, reviews go to Claude in a separate session.
    func saveAccountChoices() {
        setSetting("codex_enabled", accounts[.codex]?.isReady == true ? nil : "0")
    }

    var voiceOptions: [VoiceOption] { root.map(Voice.options) ?? [] }
    var currentVoice: (source: VoiceSource, description: String) {
        root.map(Voice.current) ?? (Voice.defaultSource, "")
    }

    func applyVoice(_ source: VoiceSource, description: String) -> String? {
        guard let root else { return "No Parabola folder is open." }
        do {
            try Voice.apply(source: source, description: description, root: root)
            reload()
            return nil
        } catch {
            return "\(error)"
        }
    }

    var automationOn: Bool { Automation.isInstalled }

    /// The CLI the hourly job runs: the one inside the app, or a build in the repo.
    var cliPath: String? {
        let candidates = [
            Bundle.main.bundleURL.appendingPathComponent("Contents/Resources/bin/parabola").path,
            root?.appendingPathComponent(".build/release/parabola").path,
            root?.appendingPathComponent(".build/debug/parabola").path,
        ].compactMap { $0 }
        return candidates.first(where: FileManager.default.isExecutableFile(atPath:))
    }

    func setAutomation(_ on: Bool) -> String? {
        guard let root else { return "No Parabola folder is open." }
        defer { reload() }
        if !on {
            Automation.uninstall()
            return nil
        }
        guard let cli = cliPath else { return "The parabola command isn't built yet. Run scripts/build-app.sh first." }
        do {
            try Automation.install(cli: cli, root: root)
            return nil
        } catch {
            return "\(error)"
        }
    }

    func completeSetup() {
        setSetting("setup_completed", "1")
    }

    // MARK: Reading

    var sections: [String] { projects?.sections ?? [] }

    var projectKeys: [String] {
        (projects?.projects.values.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending })?.map(\.key) ?? []
    }

    /// Projects of one sidebar section. Nil is the default Projects section.
    func projectKeys(in section: String?) -> [String] {
        projectKeys.filter { projects?.projects[$0]?.section == section }
    }

    func project(_ key: String) -> ProjectConfig? { projects?.projects[key] }

    func projectName(_ key: String) -> String { projects?.projects[key]?.name ?? key }

    var visibleTasks: [StoredTask] {
        switch filter ?? .all {
        case .all: return tasks
        case .project(let key): return tasks.filter { $0.front.project == key }
        case .section(let section): return tasks.filter { BoardSection.of($0.front.status) == section }
        }
    }

    var sectionsOfTasks: [(section: BoardSection, tasks: [StoredTask])] { Board.sections(visibleTasks) }
    var needsYou: [StoredTask] { Board.needsYou(tasks) }
    var selectedTask: StoredTask? { tasks.first { $0.front.id == selection } }

    func openCount(project key: String) -> Int {
        tasks.filter { $0.front.project == key && $0.front.status.isOpen }.count
    }

    func count(_ section: BoardSection) -> Int {
        tasks.filter { BoardSection.of($0.front.status) == section }.count
    }

    func subtitle(_ task: StoredTask) -> String { Board.subtitle(for: task, config: config, nextTick: nextTick) }

    func text(_ task: StoredTask, _ name: String) -> String? {
        try? String(contentsOf: task.folder.appendingPathComponent(name), encoding: .utf8)
    }

    func history(_ task: StoredTask) -> [HistoryEntry] { History.read(task) }

    // MARK: Projects and sections

    private func withDatabase(_ work: (ProjectDatabase) throws -> Void) {
        guard let root else { return }
        do {
            try work(try ProjectDatabase.bootstrap(root: root))
            lastError = nil
        } catch {
            lastError = "\(error)"
        }
        reload()
    }

    func newProject(in section: String?) {
        draft = ProjectDraft(key: nil, name: "", section: section, repos: [])
    }

    func edit(project key: String) {
        guard let project = project(key) else { return }
        draft = ProjectDraft(key: project.key, name: project.name, section: project.section, repos: project.repos)
    }

    /// Saves a draft. Returns an error to show in the sheet, or nil when it was saved.
    func saveDraft(_ draft: ProjectDraft) -> String? {
        guard let root else { return "No Parabola folder is open." }
        let name = draft.name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return "Give the project a name." }
        guard !draft.repos.isEmpty else { return "Add at least one repo." }
        do {
            let db = try ProjectDatabase.bootstrap(root: root)
            let key = try draft.key ?? db.freeKey(for: name)
            try db.saveProject(ProjectConfig(key: key, name: name, section: draft.section, repos: draft.repos))
            self.draft = nil
            reload()
            filter = .project(key)
            return nil
        } catch {
            return "\(error)"
        }
    }

    /// A project with tasks keeps its task files, so it can't be deleted until they are gone.
    func canDelete(project key: String) -> Bool { !tasks.contains { $0.front.project == key } }

    func delete(project key: String) {
        guard canDelete(project: key) else {
            lastError = "\(projectName(key)) still has tasks. Their files stay under tasks/, so the project stays too."
            return
        }
        withDatabase { try $0.deleteProject(key) }
        if filter == .project(key) { filter = .all }
    }

    func addSection(_ name: String) { withDatabase { try $0.addSection(name) } }
    func renameSection(_ old: String, to new: String) { withDatabase { try $0.renameSection(old, to: new) } }
    func deleteSection(_ name: String) { withDatabase { try $0.deleteSection(name) } }

    /// Lets the user pick one or more repo folders, starting in ~/Documents/GitHub. Folders that are
    /// not git repos, or are already in the draft, are skipped and named in the result.
    func pickRepos(into draft: inout ProjectDraft) -> String? {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = true
        panel.prompt = "Add"
        panel.message = "Pick the repos this project changes. Cmd-click to pick more than one."
        let github = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Documents/GitHub")
        if FileManager.default.fileExists(atPath: github.path) { panel.directoryURL = github }
        guard panel.runModal() == .OK else { return nil }

        var skipped: [String] = []
        for url in panel.urls {
            guard FileManager.default.fileExists(atPath: url.appendingPathComponent(".git").path) else {
                skipped.append("\(url.lastPathComponent) is not a git repo")
                continue
            }
            guard !draft.repos.contains(where: { $0.path == url.path }) else { continue }
            var repo = RepoConfig.detect(at: url)
            if draft.repos.contains(where: { $0.name == repo.name }) { repo.name += "-2" }
            draft.repos.append(repo)
        }
        if draft.name.isEmpty, let first = draft.repos.first { draft.name = first.name }
        return skipped.isEmpty ? nil : skipped.joined(separator: ", ") + "."
    }

    // MARK: Tasks

    /// Loads the task fresh from disk, changes it, saves it. A tick may have written it since.
    private func update(_ id: String, step: String, note: String = "", _ change: (inout TaskFrontmatter) throws -> Void) {
        guard let store else { return }
        do {
            var task = try store.find(id: id)
            try change(&task.document.front)
            try store.save(task)
            History.append(HistoryEntry(step: step, note: note), to: task)
            lastError = nil
        } catch {
            lastError = "\(error)"
        }
        reload()
    }

    func answer(_ id: String, question: Int, _ answer: Answer) {
        update(id, step: "answered", note: "question \(question)") { try Answers.apply(answer, toQuestion: question, of: &$0) }
    }

    func acceptSuggestions(_ id: String) {
        update(id, step: "answered", note: "took every suggested answer") { try Answers.acceptSuggestions(of: &$0) }
    }

    func approve(_ id: String, level: Int?) {
        update(id, step: "approved", note: level.map { "at level \($0)" } ?? "") { front in
            if let level { front.level = level }
            if front.planStatus == "pending" { front.planStatus = "approved" }
            try StatusFlow.move(&front, to: .ready, by: .app)
        }
    }

    func retry(_ id: String, level: Int?) {
        update(id, step: "retried", note: level.map { "at level \($0)" } ?? "") { front in
            if let level { front.level = level }
            try StatusFlow.move(&front, to: .ready, by: .app)
        }
    }

    func setPriority(_ id: String, _ priority: Priority) {
        update(id, step: "priority", note: priority.label) { $0.priority = priority.rawValue }
    }

    func cancel(_ id: String) {
        update(id, step: "cancelled") { try StatusFlow.move(&$0, to: .cancelled, by: .app) }
    }

    func sendBack(_ id: String, note: String?) {
        guard let store else { return }
        do {
            try Review.sendBack(id: id, store: store, note: note)
            lastError = nil
        } catch {
            lastError = "\(error)"
        }
        reload()
    }

    /// Triage without waiting for the hourly tick. It calls the model, so it only happens
    /// when the user asks for it, and it runs off the main thread.
    func triageNow(_ id: String) {
        guard let store, !triagingNow.contains(id) else { return }
        triagingNow.insert(id)
        DispatchQueue.global().async {
            let error: String?
            do { _ = try Triage.run(id: id, store: store); error = nil } catch let e { error = "\(e)" }
            DispatchQueue.main.async {
                self.triagingNow.remove(id)
                self.lastError = error
                self.reload()
            }
        }
    }

    /// Runs a ready task now instead of at the next tick. The run is `parabola tick --task` in a
    /// process of its own, not inside the app, so quitting the app does not stop it. It holds the
    /// tick's lock, and what it prints goes to the tick log.
    func runNow(_ id: String) {
        guard let root, let store, !runningNow.contains(id) else { return }
        guard let cli = cliPath else {
            lastError = "The parabola command isn't built yet. Run scripts/build-app.sh first."
            return
        }
        if let pid = TickLock.holder(store) {
            lastError = "A tick is running right now (pid \(pid)). Try again when it's done."
            return
        }
        let pid: pid_t
        do { pid = try Automation.runNow(cli: cli, root: root, id: id) } catch {
            lastError = "\(error)"
            return
        }
        runningNow.insert(id)
        lastError = nil
        DispatchQueue.global().async {
            var status: Int32 = 0
            waitpid(pid, &status, 0)
            let exited = status & 0x7f == 0 ? (status >> 8) & 0xff : -1
            DispatchQueue.main.async {
                self.runningNow.remove(id)
                if exited != 0 {
                    self.lastError = "Run now for \(id) stopped with an error. The log is \(Automation.logURL.path)."
                }
                self.reload()
            }
        }
    }

    /// Posting calls `gh`, which takes a second or two. It runs off the main thread.
    func postReview(_ id: String) {
        guard let store, busy == nil else { return }
        busy = "Posting the review"
        DispatchQueue.global().async {
            let error: String?
            do { try Review.post(id: id, store: store); error = nil } catch let e { error = "\(e)" }
            DispatchQueue.main.async {
                self.busy = nil
                self.lastError = error
                self.reload()
            }
        }
    }

    func openLinear(_ task: StoredTask) {
        if let url = LinearCard.url(for: task, projectName: projectName(task.front.project)) {
            NSWorkspace.shared.open(url)
            History.append(HistoryEntry(step: "linear", note: "opened as a Linear card to save"), to: task)
        }
    }

    func open(_ urlString: String) {
        if let url = URL(string: urlString) { NSWorkspace.shared.open(url) }
    }

    func reveal(_ task: StoredTask) {
        NSWorkspace.shared.activateFileViewerSelecting([task.file])
    }

    @discardableResult
    func quickAdd(request: String, project: String, priority: Priority, triageNow now: Bool = false) throws -> String {
        guard let store else { throw TaskStoreError.notFound("Parabola root") }
        let task = try store.create(project: project, title: Board.title(fromRequest: request),
                                    request: request, priority: priority.rawValue)
        History.append(HistoryEntry(step: "created", note: "from quick add"), to: task)
        UserDefaults.standard.set(project, forKey: "lastProject")
        reload()
        selection = task.front.id
        if now { triageNow(task.front.id) }
        return task.front.id
    }

    var lastProject: String {
        let saved = UserDefaults.standard.string(forKey: "lastProject") ?? ""
        if projectKeys.contains(saved) { return saved }
        // No pick yet: the project with the most tasks is the likeliest one.
        return projectKeys.max { a, b in
            tasks.filter { $0.front.project == a }.count < tasks.filter { $0.front.project == b }.count
        } ?? ""
    }
}
