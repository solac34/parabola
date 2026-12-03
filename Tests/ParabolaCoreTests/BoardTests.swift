import XCTest
@testable import ParabolaCore

final class BoardTests: XCTestCase {
    func task(_ id: String, _ status: TaskStatus, priority: String = "p2", created: String = "2026-12-03T10:00:00Z",
              edit: (inout TaskFrontmatter) -> Void = { _ in }) -> StoredTask {
        var front = TaskFrontmatter(id: id, title: id, project: "p", status: status, priority: priority, created: created, updated: created)
        edit(&front)
        return StoredTask(folder: URL(fileURLWithPath: "/tmp/\(id)"), document: TaskDocument(front: front, body: ""))
    }

    func testEverythingThatWaitsOnAtaIsOneGroupAtTheTop() {
        let tasks = [
            task("A", .inReview), task("B", .failed), task("C", .needsInput, priority: "p1"),
            task("D", .ready), task("E", .triaged, priority: "p0"), task("F", .done), task("G", .triaging),
        ]
        let sections = Board.sections(tasks)
        XCTAssertEqual(sections.map(\.section), [.needsYou, .ready, .inbox, .inReview, .done])
        XCTAssertEqual(sections[0].tasks.map(\.front.id), ["E", "C", "B"], "priority first")
        XCTAssertEqual(Board.needsYou(tasks).count, 3)
    }

    func testTheSubtitleSaysWhatMattersForEachStatus() throws {
        let config = try LevelsConfig.load(root: repoRoot)
        let asking = task("T-0007", .needsInput, priority: "p1") {
            $0.provisionalLevel = 4
            $0.questions = [Question(q: "a"), Question(q: "b", a: "done"), Question(q: "c")]
        }
        XCTAssertEqual(Board.subtitle(for: asking, config: config), "T-0007 · High · 2 questions · probably L4")

        let approve = task("T-0006", .triaged) { $0.level = 5; $0.riskFlags = ["money", "external_api"] }
        XCTAssertEqual(Board.subtitle(for: approve, config: config), "T-0006 · Medium · L5 money · approve")

        let running = task("T-0004", .running) { $0.level = 1; $0.implementer = "claude" }
        XCTAssertEqual(Board.subtitle(for: running, config: config), "T-0004 · Medium · L1 · Sonnet")
        let byCodex = task("T-0008", .running) { $0.level = 3; $0.implementer = "codex" }
        XCTAssertEqual(Board.subtitle(for: byCodex, config: config), "T-0008 · Medium · L3 · Codex")

        let review = task("T-0001", .inReview) { $0.level = 1; $0.pr = "https://github.com/o/r/pull/531" }
        XCTAssertEqual(Board.subtitle(for: review, config: config), "T-0001 · Medium · L1 · PR 531")
    }

    func testTheSubtitleOnlyPromisesATickWhenTheTickIsOn() throws {
        let config = try LevelsConfig.load(root: repoRoot)
        let ready = task("T-0002", .ready, priority: "p1") { $0.level = 2 }
        XCTAssertEqual(Board.subtitle(for: ready, config: config, nextTick: "00:00"), "T-0002 · High · L2 · next tick 00:00")
        XCTAssertEqual(Board.subtitle(for: ready, config: config, nextTick: nil), "T-0002 · High · L2 · tick off")
        let inbox = task("T-0009", .inbox)
        XCTAssertEqual(Board.subtitle(for: inbox, config: config, nextTick: "00:00"), "T-0009 · Medium · triage at 00:00")
        XCTAssertEqual(Board.subtitle(for: inbox, config: config, nextTick: nil), "T-0009 · Medium · tick off")
    }

    func testRightAfterTheHourTheNextTickIsTheHourAfter() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Istanbul")!
        let date = ISO8601DateFormatter().date(from: "2026-12-03T20:00:09Z")!   // 23:00:09 in Istanbul
        XCTAssertEqual(Board.nextTick(after: date, calendar: calendar), "00:00")
    }

    func testTheNextTickIsTheTopOfTheNextHour() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Istanbul")!
        let date = ISO8601DateFormatter().date(from: "2026-12-03T13:41:00Z")!   // 16:41 in Istanbul
        XCTAssertEqual(Board.nextTick(after: date, calendar: calendar), "17:00")
    }

    func testAQuickAddTitleIsTheFirstLineCutShort() {
        XCTAssertEqual(Board.title(fromRequest: "tiktok cpa düşük\nbakalım"), "tiktok cpa düşük")
        let long = Board.title(fromRequest: String(repeating: "kelime ", count: 30))
        XCTAssertEqual(long.split(separator: " ").count, 10)
        XCTAssertEqual(Board.title(fromRequest: "   "), "Untitled")
    }

    func testModelNamesReadShort() {
        XCTAssertEqual(Board.shortModel("claude-fable-5-2"), "Fable")
        XCTAssertEqual(Board.shortModel("claude-opus-5-5"), "Opus")
        XCTAssertEqual(Board.shortModel("gpt-6.2-sol"), "Codex")
    }
}

final class HistoryTests: XCTestCase {
    func testTheJournalAppendsAndReadsBack() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("history-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let front = TaskFrontmatter(id: "T-0001", title: "t", project: "p", created: "c", updated: "u")
        let task = StoredTask(folder: folder, document: TaskDocument(front: front, body: ""))
        History.append(HistoryEntry(step: "triage", vendor: "claude", model: "claude-opus-5-5", seconds: 54, note: "level 1"), to: task)
        History.append(HistoryEntry(step: "run", vendor: "claude", seconds: 37, ok: false, note: "committed nothing"), to: task)
        let entries = History.read(task)
        XCTAssertEqual(entries.map(\.step), ["triage", "run"])
        XCTAssertEqual(entries[1].ok, false)
    }

    func testAnOlderTaskGetsItsStepsFromTheRunLogNames() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("history-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let runs = folder.appendingPathComponent("runs")
        try FileManager.default.createDirectory(at: runs, withIntermediateDirectories: true)
        for name in ["2026-12-03T150714Z-triage.json", "2026-12-03T150814Z-run-claude.json", "2026-12-03T151043Z-review-codex.stderr.txt"] {
            FileManager.default.createFile(atPath: runs.appendingPathComponent(name).path, contents: Data())
        }
        let front = TaskFrontmatter(id: "T-0001", title: "t", project: "p", created: "c", updated: "u")
        let entries = History.read(StoredTask(folder: folder, document: TaskDocument(front: front, body: "")))
        XCTAssertEqual(entries.map(\.step), ["triage", "run"])
        XCTAssertEqual(entries[0].at, "2026-12-03T15:07:14Z")
        XCTAssertEqual(entries[1].vendor, "claude")
    }
}

final class MarkdownTests: XCTestCase {
    func testTheBlocksOfATaskDocAreRecognised() {
        let text = """
        # Title

        First line
        of a paragraph.

        ## What changes

        1. Creative Analysis
        2. Creative Overview

        > quoted request

        ```
        pnpm lint
        ```

        | Case | Level |
        | --- | --- |
        | R01 | 2 |
        """
        XCTAssertEqual(MarkdownBlock.parse(text), [
            .heading(level: 1, text: "Title"),
            .paragraph("First line of a paragraph."),
            .heading(level: 2, text: "What changes"),
            .list(ordered: true, items: ["Creative Analysis", "Creative Overview"]),
            .quote("quoted request"),
            .code("pnpm lint"),
            .table(["| Case | Level |", "| R01 | 2 |"]),
        ])
    }

    func testEveryExampleDocParsesIntoSomething() throws {
        for folder in try presetExampleFolders() {
            for name in ["task.md", "brief.md", "pr.md", "review.md"] {
                let text = try String(contentsOf: folder.appendingPathComponent(name), encoding: .utf8)
                XCTAssertFalse(MarkdownBlock.parse(text).isEmpty, "\(folder.lastPathComponent)/\(name)")
            }
        }
    }
}

final class LinearCardTests: XCTestCase {
    func testTheCardIsTheTaskDocCleanedForLinear() throws {
        var front = TaskFrontmatter(id: "T-0009", title: "Fix the ARPU note", project: "dash", priority: "p1", created: "c", updated: "u")
        front.level = 2
        front.repos = ["web-dashboard"]
        front.pr = "https://github.com/o/r/pull/7"
        let body = "\n# Fix the ARPU note\n\nThe card says Gross + tax on a Net number.\n\n## Done when\n\nIt says Net.\n\n## Outcome\n\n## Request\n\n> arpu kartı yanlış\n"
        let task = StoredTask(folder: URL(fileURLWithPath: "/tmp/x"), document: TaskDocument(front: front, body: body))

        let text = LinearCard.description(for: task, projectName: "Dashboard")
        XCTAssertFalse(text.contains("# Fix the ARPU note"), "the title is not repeated")
        XCTAssertFalse(text.contains("## Outcome"), "an empty section is dropped")
        XCTAssertTrue(text.hasPrefix("The card says Gross + tax"))
        XCTAssertTrue(text.contains("## Request\n\n> arpu kartı yanlış"))
        XCTAssertTrue(text.contains("Pull request: https://github.com/o/r/pull/7"))
        XCTAssertTrue(text.hasSuffix("From Parabola, T-0009 in Dashboard, level 2, repos: web-dashboard."))

        let url = try XCTUnwrap(LinearCard.url(for: task, projectName: "Dashboard"))
        XCTAssertEqual(url.host, "linear.new")
        let query = try XCTUnwrap(url.query)
        XCTAssertTrue(query.contains("priority=High"))
        XCTAssertTrue(query.contains("Gross%20%2B%20tax"), "a plus sign survives as a plus, not a space")
    }
}
