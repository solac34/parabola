import XCTest
@testable import ParabolaCore

final class ProjectDatabaseTests: XCTestCase {
    func temporaryRoot() throws -> URL {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("parabola-db-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root.appendingPathComponent("config"), withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        return root
    }

    func testTheFirstOpenSeedsTheDatabaseFromTheYAML() throws {
        let root = try temporaryRoot()
        try FileManager.default.copyItem(at: repoRoot.appendingPathComponent("config/projects.example.yaml"),
                                         to: root.appendingPathComponent("config/projects.yaml"))
        try ProjectDatabase.bootstrap(root: root)
        let loaded = try ProjectsConfig.load(root: root)
        let dashboard = try XCTUnwrap(loaded.projects["web-dashboard"])
        XCTAssertEqual(dashboard.name, "Dashboard")
        XCTAssertEqual(dashboard.section, "Work")
        XCTAssertEqual(dashboard.repos.map(\.name), ["web-dashboard"])
        XCTAssertEqual(dashboard.repos[0].github, "your-org/web-dashboard")
        XCTAssertTrue(dashboard.repos[0].allowedCommands.contains("pnpm lint"))
        XCTAssertEqual(loaded.projects["checkout"]?.repos.count, 2)
        XCTAssertEqual(loaded.worktreesDirectory.path, (("~/.parabola/worktrees") as NSString).expandingTildeInPath)
    }

    func testSectionsAndProjectsWithSeveralReposRoundTrip() throws {
        let root = try temporaryRoot()
        let db = try ProjectDatabase(url: ProjectDatabase.location(root: root))
        try db.addSection("Work")
        try db.addSection("Side projects")
        let project = ProjectConfig(key: try db.freeKey(for: "Checkout Flow"), name: "Checkout Flow", section: "Work", repos: [
            RepoConfig(name: "web-dashboard", path: "/tmp/dash", allowedCommands: ["pnpm lint"]),
            RepoConfig(name: "billing-service", path: "/tmp/services", github: "your-org/billing-service"),
        ])
        try db.saveProject(project)
        var loaded = try db.load()
        XCTAssertEqual(loaded.sections, ["Work", "Side projects"])
        XCTAssertEqual(loaded.projects["checkout-flow"], project)

        XCTAssertEqual(try db.freeKey(for: "Checkout Flow"), "checkout-flow-2")

        try db.renameSection("Work", to: "Work")
        loaded = try db.load()
        XCTAssertEqual(loaded.projects["checkout-flow"]?.section, "Work", "renaming a section carries its projects")

        try db.deleteSection("Work")
        loaded = try db.load()
        XCTAssertEqual(loaded.sections, ["Side projects"])
        XCTAssertNil(loaded.projects["checkout-flow"]?.section, "deleting a section keeps its projects")

        var smaller = project
        smaller.repos = [project.repos[1]]
        try db.saveProject(smaller)
        XCTAssertEqual(try db.load().projects["checkout-flow"]?.repos.map(\.name), ["billing-service"])

        try db.deleteProject("checkout-flow")
        XCTAssertNil(try db.load().projects["checkout-flow"])
    }

    func testAProjectNeedsARepoAndUniqueRepoNames() throws {
        let db = try ProjectDatabase(url: ProjectDatabase.location(root: try temporaryRoot()))
        XCTAssertThrowsError(try db.saveProject(ProjectConfig(key: "x", name: "X", repos: [])))
        XCTAssertThrowsError(try db.saveProject(ProjectConfig(key: "x", name: "X", repos: [
            RepoConfig(name: "same", path: "/a"), RepoConfig(name: "same", path: "/b"),
        ])))
    }

    func testTheYAMLTakesAListOfRepos() throws {
        let root = try temporaryRoot()
        try """
        sections: [Work]
        projects:
          ads:
            name: Ads
            section: Work
            repos:
              - repo_name: dashboard
                path: /tmp/dashboard
                allowed_commands: [pnpm lint]
              - repo_name: services
                path: /tmp/services
                default_branch: develop
        """.write(to: root.appendingPathComponent("config/projects.yaml"), atomically: true, encoding: .utf8)
        let ads = try XCTUnwrap(try ProjectsConfig.load(root: root).projects["ads"])
        XCTAssertEqual(ads.section, "Work")
        XCTAssertEqual(ads.repos.map(\.name), ["dashboard", "services"])
        XCTAssertEqual(ads.repos[1].defaultBranch, "develop")
    }

    func testDetectReadsTheRemoteBranchDocsAndCommands() throws {
        let dir = try temporaryRoot().appendingPathComponent("my-service")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try Shell.run("git", ["init", "--quiet", "-b", "main"], in: dir)
        try Shell.run("git", ["remote", "add", "origin", "git@github.com:your-org/my-service.git"], in: dir)
        try #"{"scripts": {"lint": "eslint .", "test": "vitest"}}"#.write(to: dir.appendingPathComponent("package.json"), atomically: true, encoding: .utf8)
        FileManager.default.createFile(atPath: dir.appendingPathComponent("pnpm-lock.yaml").path, contents: Data())
        FileManager.default.createFile(atPath: dir.appendingPathComponent("CLAUDE.md").path, contents: Data())

        let repo = RepoConfig.detect(at: dir)
        XCTAssertEqual(repo.name, "my-service")
        XCTAssertEqual(repo.github, "your-org/my-service")
        XCTAssertEqual(repo.aiDocs, ["CLAUDE.md"])
        XCTAssertEqual(repo.allowedCommands, ["pnpm install", "pnpm lint", "pnpm test"])
    }
}

final class MultiRepoRunTests: XCTestCase {
    /// The sandbox project gets a second repo, `api`, next to the first one.
    func multiRepoBox(implementer: String) throws -> (Sandbox, URL) {
        let box = try Sandbox(claude: implementer)
        let api = box.base.appendingPathComponent("api")
        try FileManager.default.createDirectory(at: api, withIntermediateDirectories: true)
        try Shell.run("git", ["init", "--quiet", "-b", "main"], in: api)
        try Shell.run("git", ["config", "user.email", "test@example.com"], in: api)
        try Shell.run("git", ["config", "user.name", "Test"], in: api)
        try "api\n".write(to: api.appendingPathComponent("README.md"), atomically: true, encoding: .utf8)
        try Shell.run("git", ["add", "."], in: api)
        try Shell.run("git", ["commit", "--quiet", "-m", "Start"], in: api)
        try """
        worktrees_dir: \(box.base.appendingPathComponent("worktrees").path)
        projects:
          demo:
            name: Demo
            repos:
              - repo_name: project
                path: \(box.repo.path)
              - repo_name: api
                path: \(api.path)
                allowed_commands: [pnpm lint]
        """.write(to: box.root.appendingPathComponent("config/projects.yaml"), atomically: true, encoding: .utf8)
        return (box, api)
    }

    /// Changes only the api repo, the way the dashboard task needed a services change.
    static let apiOnlyImplementer = """
    task_folder=$(printf '%s\\n' "$2" | sed -n 's/^Task folder: //p')
    docs_folder=$(printf '%s\\n' "$2" | sed -n 's/^Docs folder: //p')
    api=$(printf '%s\\n' "$2" | sed -n 's/^- api: \\([^ ]*\\) (branch.*/\\1/p')
    echo "handler" > "$api/handler.txt"
    git -C "$api" add handler.txt
    git -C "$api" commit --quiet -m "Add the handler"
    sed -i '' 's/^## Outcome$/## Outcome\\
    \\
    The handler lives in the api repo. The first repo needed nothing./' "$docs_folder/task.md"
    printf '# Add the handler\\n\\nThe handler was missing in the api repo. It is there now.\\n\\nChecked by listing the folder. Nothing else was checked.\\n' > "$task_folder/pr.md"
    printf '{"result":"Added the handler in api.","is_error":false}'
    """

    func testEveryRepoGetsAWorktreeAndOnlyTheOneWithWorkCounts() throws {
        let (box, api) = try multiRepoBox(implementer: Self.apiOnlyImplementer)
        let task = try box.readyTask()
        let outcome = try Run.start(id: task.front.id, store: box.store, options: RunOptions(push: false))
        XCTAssertEqual(outcome.status, .inReview, outcome.note)
        XCTAssertTrue(outcome.note.contains("in api"), outcome.note)

        let after = try box.store.find(id: task.front.id)
        XCTAssertEqual(after.front.repos, ["api"], "the repos the work landed in")
        XCTAssertTrue(after.document.body.contains("The handler lives in the api repo."))

        let projects = try ProjectsConfig.load(root: box.root)
        let workspaces = try Workspace.prepareAll(task: after, projects: projects)
        XCTAssertEqual(workspaces.map(\.repo.name), ["api", "project"], "the repo with work comes first now")
        XCTAssertTrue(try workspaces[0].hasWork())
        XCTAssertFalse(try workspaces[1].hasWork())
        let publishedInApi = try String(contentsOf: workspaces[0].docsFolder.appendingPathComponent("task.md"), encoding: .utf8)
        XCTAssertTrue(publishedInApi.contains("The handler lives in the api repo."), "the repo with work carries the finished doc")
        XCTAssertFalse(FileManager.default.fileExists(atPath: api.appendingPathComponent("handler.txt").path), "the main checkout never sees the work")
    }

    func testTheAgentIsToldWhereEveryWorktreeIsAndMayCommitInEach() throws {
        let (box, _) = try multiRepoBox(implementer: Self.apiOnlyImplementer)
        let task = try box.readyTask()
        let projects = try ProjectsConfig.load(root: box.root)
        let workspaces = try Workspace.prepareAll(task: task, projects: projects)
        let config = try LevelsConfig.load(root: repoRoot)
        let args = try AgentCommand.implement(task: task, workspaces: workspaces, root: box.root, config: config,
                                              vendor: .claude, scratch: box.base).args
        let apiPath = workspaces[1].directory.path
        XCTAssertTrue(args.contains { $0.contains("- api: \(apiPath)") })
        XCTAssertTrue(args.contains("Bash(git -C \(apiPath) commit:*)"))
        XCTAssertTrue(args.contains("Bash(pnpm --dir \(apiPath) lint:*)"), "the second repo's commands run without a cd")
        XCTAssertFalse(args.contains { $0.contains("\(apiPath) push") })
        let addDirs = args.indices.filter { args[$0] == "--add-dir" }.map { args[$0 + 1] }
        XCTAssertTrue(addDirs.contains(apiPath))
    }

    func testTriageCanReadEveryRepo() throws {
        let (box, api) = try multiRepoBox(implementer: Self.apiOnlyImplementer)
        let task = try box.store.create(project: "demo", title: "t", request: "x")
        let config = try LevelsConfig.load(root: repoRoot)
        let projects = try ProjectsConfig.load(root: box.root)
        let checkouts = projects.projects["demo"]!.repos.map { (repo: $0, url: URL(fileURLWithPath: $0.path)) }
        let args = try Triage.command(task: task, root: box.root, config: config, today: "2026-12-03", checkouts: checkouts).args
        XCTAssertTrue(args.contains { $0.contains("- api: \(api.path)") })
        XCTAssertTrue(args.contains(api.path), "the second repo is an added directory")
        XCTAssertTrue(args.contains("Bash(git -C \(api.path) log:*)"))
    }
}
