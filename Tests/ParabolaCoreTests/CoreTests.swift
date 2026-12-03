import XCTest
@testable import ParabolaCore

/// The repo root, found from this file's location. The tests read the real config,
/// templates and voice examples, so a change there that breaks the contract fails here.
let repoRoot = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

/// Every example case of every preset voice. They ship with the repo, so they are the standard.
func presetExampleFolders() throws -> [URL] {
    let fm = FileManager.default
    let presets = try fm.contentsOfDirectory(at: repoRoot.appendingPathComponent("voice/presets"), includingPropertiesForKeys: nil)
        .filter(\.hasDirectoryPath)
    return try presets.flatMap { preset in
        try fm.contentsOfDirectory(at: preset.appendingPathComponent("examples"), includingPropertiesForKeys: nil).filter(\.hasDirectoryPath)
    }.sorted { $0.path < $1.path }
}

/// A throwaway root with the example projects file standing in for a real one.
func exampleProjectsRoot(_ test: XCTestCase) throws -> URL {
    let fm = FileManager.default
    let root = fm.temporaryDirectory.appendingPathComponent("parabola-example-\(UUID().uuidString)")
    try fm.createDirectory(at: root.appendingPathComponent("config"), withIntermediateDirectories: true)
    try fm.copyItem(at: repoRoot.appendingPathComponent("config/projects.example.yaml"), to: root.appendingPathComponent("config/projects.yaml"))
    test.addTeardownBlock { try? fm.removeItem(at: root) }
    return root
}

final class TaskDocumentTests: XCTestCase {
    func testEveryExampleParsesAndSurvivesARoundTrip() throws {
        let folders = try presetExampleFolders()
        XCTAssertGreaterThanOrEqual(folders.count, 6, "two presets with three cases each")
        for folder in folders {
            let text = try String(contentsOf: folder.appendingPathComponent("task.md"), encoding: .utf8)
            let parsed = try TaskDocument.parse(text)
            let again = try TaskDocument.parse(parsed.render())
            XCTAssertEqual(parsed, again, folder.lastPathComponent)
            XCTAssertNotNil(parsed.front.level, folder.lastPathComponent)
        }
    }

    func testFieldsAreReadAsWritten() throws {
        let text = """
        ---
        id: T-0006
        title: "Billing: Gross / Net switch on every money page"
        project: checkout
        status: done
        priority: p1
        created: 2026-03-01T07:00:00Z
        updated: 2026-03-01T18:30:00Z

        level: 6
        provisional_level: null
        level_reason: One rule that has to reach every page at once.
        risk_flags: [money, production_data]
        self_contained: false
        repos: [web-dashboard, billing-service]
        implementer: claude
        reviewer: codex

        plan_status: null
        branch: task/T-0006-switch
        pr: null
        prs: []
        questions: []
        ---

        # Billing
        """
        let front = try TaskDocument.parse(text).front
        XCTAssertEqual(front.id, "T-0006")
        XCTAssertEqual(front.status, .done)
        XCTAssertEqual(front.level, 6)
        XCTAssertEqual(front.riskFlags, ["money", "production_data"])
        XCTAssertEqual(front.repos, ["web-dashboard", "billing-service"])
        XCTAssertEqual(front.selfContained, false)
        XCTAssertNil(front.pr)
        XCTAssertTrue(front.title.contains("Gross / Net"))
    }

    func testQuestionsRoundTripWithAndWithoutAnswers() throws {
        var front = TaskFrontmatter(id: "T-0042", title: "Net: or gross?", project: "p", created: "2026-12-03T10:00:00Z", updated: "2026-12-03T10:00:00Z")
        front.questions = [Question(q: "Is revenue net or gross?"), Question(q: "Which timezone is \"day\"?", a: "UTC")]
        let again = try TaskDocument.parse(TaskDocument(front: front, body: "\n# x\n").render())
        XCTAssertEqual(again.front, front)
        XCTAssertTrue(again.front.hasOpenQuestions)
    }

    func testOptionsRoundTripAndTheFirstOneIsTheSuggestion() throws {
        var front = TaskFrontmatter(id: "T-0043", title: "t", project: "p", created: "2026-12-03T10:00:00Z", updated: "2026-12-03T10:00:00Z")
        front.provisionalLevel = 4
        front.questions = [Question(q: "Should the Web tab move to Net too?", options: [
            QuestionOption(label: "Only the report", detail: "The tab keeps Gross, as its columns say."),
            QuestionOption(label: "Both"),
        ])]
        let again = try TaskDocument.parse(TaskDocument(front: front, body: "\n# x\n").render())
        XCTAssertEqual(again.front, front)
        XCTAssertEqual(again.front.questions[0].suggested?.label, "Only the report")
        XCTAssertNil(again.front.questions[0].options[1].detail)
    }

    func testAFileWithoutFrontmatterIsRefused() {
        XCTAssertThrowsError(try TaskDocument.parse("# just a doc\n"))
    }
}

final class StatusFlowTests: XCTestCase {
    func testOnlyTheRunnerStartsTriageAndOnlyTheAppApproves() {
        XCTAssertTrue(StatusFlow.canMove(from: .inbox, to: .triaging, by: .runner))
        XCTAssertFalse(StatusFlow.canMove(from: .inbox, to: .triaging, by: .app))
        XCTAssertTrue(StatusFlow.canMove(from: .triaged, to: .ready, by: .app))
        XCTAssertFalse(StatusFlow.canMove(from: .triaged, to: .ready, by: .runner))
    }

    func testNothingSkipsReview() {
        XCTAssertFalse(StatusFlow.canMove(from: .running, to: .done, by: .runner))
        XCTAssertFalse(StatusFlow.canMove(from: .ready, to: .done, by: .app))
    }

    func testAtaCanCancelAnythingOpenAndNothingClosed() {
        for status in TaskStatus.allCases {
            XCTAssertEqual(StatusFlow.canMove(from: status, to: .cancelled, by: .app), status.isOpen, status.rawValue)
            XCTAssertFalse(StatusFlow.canMove(from: status, to: .cancelled, by: .runner))
        }
    }

    func testARefusedMoveLeavesTheTaskAlone() {
        var front = TaskFrontmatter(id: "T-0001", title: "t", project: "p", created: "c", updated: "u")
        XCTAssertThrowsError(try StatusFlow.move(&front, to: .done, by: .runner))
        XCTAssertEqual(front.status, .inbox)
        XCTAssertEqual(front.updated, "u")
    }
}

final class AnswersTests: XCTestCase {
    func waitingTask() -> TaskFrontmatter {
        var front = TaskFrontmatter(id: "T-0044", title: "t", project: "p", status: .needsInput, created: "c", updated: "u")
        front.questions = [
            Question(q: "Net or gross?", options: [QuestionOption(label: "Net"), QuestionOption(label: "Gross")]),
            Question(q: "Which channel?", options: [QuestionOption(label: "The digest channel")]),
        ]
        return front
    }

    func testPickingAnOptionStoresItsLabelAndTheTaskWaitsForTheRest() throws {
        var front = waitingTask()
        try Answers.apply(.option(2), toQuestion: 1, of: &front)
        XCTAssertEqual(front.questions[0].a, "Gross")
        XCTAssertEqual(front.status, .needsInput)
    }

    func testTheLastAnswerSendsTheTaskBackToTheInbox() throws {
        var front = waitingTask()
        try Answers.apply(.option(1), toQuestion: 1, of: &front)
        try Answers.apply(.other("  a new channel, #creative-daily "), toQuestion: 2, of: &front)
        XCTAssertEqual(front.questions[1].a, "a new channel, #creative-daily")
        XCTAssertEqual(front.status, .inbox)
    }

    func testAcceptingSuggestionsAnswersOnlyWhatIsStillOpen() throws {
        var front = waitingTask()
        try Answers.apply(.option(2), toQuestion: 1, of: &front)
        try Answers.acceptSuggestions(of: &front)
        XCTAssertEqual(front.questions.map(\.a), ["Gross", "The digest channel"])
        XCTAssertEqual(front.status, .inbox)
    }

    func testBadNumbersAndEmptyTextAreRefused() {
        var front = waitingTask()
        XCTAssertThrowsError(try Answers.apply(.option(3), toQuestion: 1, of: &front))
        XCTAssertThrowsError(try Answers.apply(.option(1), toQuestion: 5, of: &front))
        XCTAssertThrowsError(try Answers.apply(.other("   "), toQuestion: 1, of: &front))
        XCTAssertTrue(front.hasOpenQuestions)
    }
}

final class ConfigTests: XCTestCase {
    func testTheRealConfigLoads() throws {
        let config = try LevelsConfig.load(root: repoRoot)
        XCTAssertEqual(config.levelNumbers, [1, 2, 3, 4, 5, 6, 7])
        XCTAssertNotNil(config.level(1)?.claude)
        XCTAssertNotNil(config.level(6)?.orchestrator)
        XCTAssertEqual(config.level(7)?.planNeedsApproval, true)
        let projects = try ProjectsConfig.load(root: try exampleProjectsRoot(self))
        XCTAssertEqual(projects.projects["checkout"]?.repos.map(\.name), ["web-dashboard", "billing-service"])
        XCTAssertFalse(projects.projects["checkout"]?.repos[0].path.hasPrefix("~") ?? true, "a ~ in a path is expanded")
    }

    func testAFlagRaisesTheLevelAndNeverLowersIt() throws {
        let config = try LevelsConfig.load(root: repoRoot)
        XCTAssertEqual(config.effectiveLevel(2, flags: ["money"]), 5)
        XCTAssertEqual(config.effectiveLevel(2, flags: ["external_api"]), 4)
        XCTAssertEqual(config.effectiveLevel(6, flags: ["money"]), 6)
        XCTAssertEqual(config.effectiveLevel(3, flags: []), 3)
    }

    func testAFlaggedTaskNeverStartsOnItsOwn() throws {
        let config = try LevelsConfig.load(root: repoRoot)
        XCTAssertTrue(config.autoRuns(level: 3, flags: []))
        XCTAssertFalse(config.autoRuns(level: 4, flags: []))
        for flag in ["money", "production_data", "irreversible", "external_api"] {
            XCTAssertFalse(config.autoRuns(level: 1, flags: [flag]), flag)
        }
    }

    func testCodexOnlyTakesSelfContainedWorkUpToItsCeiling() throws {
        let config = try LevelsConfig.load(root: repoRoot)
        XCTAssertTrue(config.codexMayImplement(level: 4, flags: [], selfContained: true))
        XCTAssertFalse(config.codexMayImplement(level: 4, flags: [], selfContained: false))
        XCTAssertFalse(config.codexMayImplement(level: 2, flags: ["money"], selfContained: true))
    }
}

final class VoiceLintTests: XCTestCase {
    func testTheExamplesAreTheStandardSoTheyMustBeClean() throws {
        for folder in try presetExampleFolders() {
            let taskText = try String(contentsOf: folder.appendingPathComponent("task.md"), encoding: .utf8)
            let level = try TaskDocument.parse(taskText).front.level
            for name in ["task.md", "pr.md", "review.md"] {
                let text = try String(contentsOf: folder.appendingPathComponent(name), encoding: .utf8)
                let issues = VoiceLint.check(text, level: name == "task.md" ? level : nil)
                XCTAssertEqual(issues, [], "\(folder.lastPathComponent)/\(name)")
            }
        }
    }

    func testTheSlopParagraphFromTheStyleGuideIsCaught() {
        let slop = """
        ## Overview

        This task aims to enhance the accuracy of creative reporting. This comprehensive fix ensures data integrity.

        ### Key Changes

        - **Filtering logic**: Implemented robust filtering — fast!
        """
        let rules = Set(VoiceLint.check(slop).map(\.rule))
        XCTAssertTrue(rules.isSuperset(of: ["opener", "claim-word", "bold", "dash", "exclamation", "thin-section"]), "\(rules)")
    }

    func testQuotesAndCodeAreLeftAlone() {
        let text = """
        The old query read `HAVING spend > 0; -- robust`.

        > ensure this is comprehensive!

        ```
        a; b — c
        ```
        """
        XCTAssertEqual(VoiceLint.check(text), [])
    }

    func testALevelOneDocKeepsOnlyOutcomeAndRequest() {
        let text = "# Title\n\nOne paragraph. Two sentences.\n\n## How\n\nA section. It has two.\n\n## Outcome\n\n## Request\n\n> x\n"
        XCTAssertEqual(VoiceLint.check(text, level: 1).map(\.rule), ["l1-heading"])
        XCTAssertEqual(VoiceLint.check(text, level: 3), [])
    }
}

final class TaskStoreTests: XCTestCase {
    /// A throwaway Parabola root with the real config and prompts copied in.
    func makeRoot() throws -> URL {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("orch-test-\(UUID().uuidString)")
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        try fm.copyItem(at: repoRoot.appendingPathComponent("config"), to: root.appendingPathComponent("config"))
        // The tests never read the projects of the Mac they run on, only the example.
        try? fm.removeItem(at: root.appendingPathComponent("config/projects.yaml"))
        try fm.copyItem(at: root.appendingPathComponent("config/projects.example.yaml"), to: root.appendingPathComponent("config/projects.yaml"))
        addTeardownBlock { try? fm.removeItem(at: root) }
        return root
    }

    func testCreateWritesAnInboxTaskAndIdsCountUp() throws {
        let store = TaskStore(root: try makeRoot())
        let first = try store.create(project: "web-dashboard", title: "TikTok CPA looks too low", request: "tiktok cpa saçma düşük\nbakalım")
        let second = try store.create(project: "checkout", title: "Second", request: "x")
        XCTAssertEqual(first.front.id, "T-0001")
        XCTAssertEqual(second.front.id, "T-0002")
        XCTAssertEqual(first.folder.lastPathComponent, "T-0001-tiktok-cpa-looks-too-low")
        let loaded = try store.find(id: "t-0001")
        XCTAssertEqual(loaded.front.status, .inbox)
        XCTAssertTrue(loaded.document.body.contains("> tiktok cpa saçma düşük\n> bakalım"))
        XCTAssertThrowsError(try store.create(project: "nope", title: "x", request: "y"))
    }

    func testSettleAppliesFloorsAndTheAutoRunLine() throws {
        let store = TaskStore(root: try makeRoot())
        let config = try LevelsConfig.load(root: repoRoot)

        func triaged(level: Int?, flags: [String] = [], questions: [Question] = []) throws -> TriageOutcome {
            var task = try store.create(project: "checkout", title: "case", request: "x")
            task.document.front.status = .triaging
            task.document.front.level = level
            task.document.front.riskFlags = flags
            task.document.front.questions = questions
            return try Triage.settle(task: task, store: store, config: config)
        }

        XCTAssertEqual(try triaged(level: 2).status, .ready)
        XCTAssertEqual(try triaged(level: 4).status, .triaged)
        let floored = try triaged(level: 2, flags: ["money"])
        XCTAssertEqual(floored.status, .triaged)
        XCTAssertEqual(floored.level, 5)
        XCTAssertEqual(try triaged(level: nil, questions: [Question(q: "Net or gross?")]).status, .needsInput)
        XCTAssertEqual(try triaged(level: nil).status, .failed)
        XCTAssertEqual(try triaged(level: 9).status, .failed)
    }
}
