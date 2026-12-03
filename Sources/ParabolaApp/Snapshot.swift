import AppKit
import ParabolaCore
import SwiftUI

/// Renders the main screens to PNG files, in light and dark, from a throwaway copy of the
/// Parabola repo with sample tasks next to the real ones. Nothing in the real folder changes.
enum Snapshot {
    static func run(into dir: URL) {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

        guard let realRoot = TaskStore.locateRoot() else {
            FileHandle.standardError.write(Data("run it from inside the Parabola repo\n".utf8))
            exit(1)
        }
        let root = Fixtures.make(from: realRoot)
        defer { try? FileManager.default.removeItem(at: root) }
        let model = AppModel(root: root, autoRefresh: false)
        Fixtures.addProjects(root: root)
        try? Voice.apply(source: .preset("data"), description: "", root: root)
        model.reload()
        model.accounts = [
            .claude: AccountStatus(state: .ready, path: "/opt/homebrew/bin/claude", version: "2.1.335", detail: "Signed in as you@example.com, Team plan."),
            .codex: AccountStatus(state: .signedOut, path: "/usr/local/bin/codex", version: "0.169.0", detail: "Not signed in."),
            .github: AccountStatus(state: .ready, path: "/opt/homebrew/bin/gh", version: "2.98.0", detail: "Signed in as your-login."),
        ]

        for (name, appearance) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
            model.selection = "T-0007"
            render(MainView().environment(model), size: NSSize(width: 1180, height: 760), appearance: appearance,
                   to: dir.appendingPathComponent("main-question-\(name).png"))
            model.selection = "T-0001"
            render(MainView().environment(model), size: NSSize(width: 1180, height: 760), appearance: appearance,
                   to: dir.appendingPathComponent("main-review-\(name).png"))
            model.selection = "T-0006"
            render(MainView().environment(model), size: NSSize(width: 1180, height: 760), appearance: appearance,
                   to: dir.appendingPathComponent("main-approve-\(name).png"))
            model.selection = "T-0005"
            render(MainView().environment(model), size: NSSize(width: 1180, height: 760), appearance: appearance,
                   to: dir.appendingPathComponent("main-ready-\(name).png"))
            render(QuickAddView(onClose: {}).environment(model), size: NSSize(width: 560, height: 360), appearance: appearance,
                   to: dir.appendingPathComponent("quick-add-\(name).png"))
            if let ads = model.project("checkout") {
                let draft = ProjectDraft(key: ads.key, name: ads.name, section: ads.section, repos: ads.repos)
                render(ProjectEditor(draft: draft).environment(model), size: NSSize(width: 600, height: 560), appearance: appearance,
                       to: dir.appendingPathComponent("project-editor-\(name).png"))
            }
            if let review = model.tasks.first(where: { $0.front.id == "T-0001" }) {
                render(TaskDetailView(task: review, initialTab: .history).environment(model), size: NSSize(width: 820, height: 760),
                       appearance: appearance, to: dir.appendingPathComponent("history-\(name).png"))
                render(TaskDetailView(task: review, initialTab: .brief).environment(model), size: NSSize(width: 820, height: 900),
                       appearance: appearance, to: dir.appendingPathComponent("brief-\(name).png"))
                render(TaskDetailView(task: review, initialTab: .task).environment(model), size: NSSize(width: 820, height: 760),
                       appearance: appearance, to: dir.appendingPathComponent("task-\(name).png"))
            }
        }
        model.selection = nil
        model.filter = .section(.needsYou)
        model.tasks.removeAll { BoardSection.of($0.front.status) == .needsYou }
        render(EmptyDetailView().environment(model), size: NSSize(width: 600, height: 360), appearance: .aqua,
               to: dir.appendingPathComponent("empty-light.png"))
        if let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 72, pixelsHigh: 72, bitsPerSample: 8, samplesPerPixel: 4,
                                      hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) {
            rep.size = NSSize(width: 72, height: 72)
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
            NSColor.white.setFill()
            NSRect(x: 0, y: 0, width: 72, height: 72).fill()
            Brand.menuBarImage().draw(in: NSRect(x: 0, y: 0, width: 72, height: 72))
            NSGraphicsContext.restoreGraphicsState()
            try? rep.representation(using: .png, properties: [:])?.write(to: dir.appendingPathComponent("menubar.png"))
        }
        for step in SetupStep.allCases {
            render(SetupView(step: step, pollAccounts: false).environment(model), size: NSSize(width: 780, height: 600),
                   appearance: step == .voice ? .darkAqua : .aqua, to: dir.appendingPathComponent("setup-\(step.rawValue)-\(step).png"))
        }
        print("snapshots in \(dir.path)")
        exit(0)
    }

    static func render<V: View>(_ view: V, size: NSSize, appearance: NSAppearance.Name, to url: URL) {
        // The window frame paints the background in the real app. A cached view has none,
        // so dark mode would come out as light text on a transparent image.
        let host = NSHostingView(rootView: view.background(Color(nsColor: .windowBackgroundColor)))
        host.appearance = NSAppearance(named: appearance)
        let window = NSWindow(contentRect: NSRect(origin: NSPoint(x: -4000, y: -4000), size: size),
                              styleMask: [.titled, .fullSizeContentView], backing: .buffered, defer: false)
        window.appearance = NSAppearance(named: appearance)
        window.contentView = host
        window.orderFrontRegardless()
        // SwiftUI lays out on the next turns of the run loop, AppKit lists a little later.
        for _ in 0..<6 {
            host.layoutSubtreeIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(0.15))
        }
        guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return }
        host.cacheDisplay(in: host.bounds, to: rep)
        try? rep.representation(using: .png, properties: [:])?.write(to: url)
        window.orderOut(nil)
    }
}

enum Fixtures {
    /// A Work section and a project made of two repos, all made up.
    static func addProjects(root: URL) {
        guard let db = try? ProjectDatabase.bootstrap(root: root) else { return }
        try? db.addSection("Work")
        try? db.addSection("Side projects")
        let home = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Documents/GitHub")
        func repo(_ name: String, _ commands: [String]) -> RepoConfig {
            RepoConfig(name: name, path: home.appendingPathComponent(name).path, github: "your-org/\(name)", allowedCommands: commands)
        }
        try? db.saveProject(ProjectConfig(key: "web-dashboard", name: "Dashboard", section: "Work",
                                          repos: [repo("web-dashboard", ["pnpm install", "pnpm lint", "pnpm test"])]))
        try? db.saveProject(ProjectConfig(key: "checkout", name: "Checkout", section: "Work",
                                          repos: [repo("web-dashboard", ["pnpm lint"]), repo("billing-service", ["go test ./..."])]))
    }

    /// Sample tasks for the snapshots, all made up.
    static func make(from realRoot: URL) -> URL {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("parabola-snapshot-\(UUID().uuidString)")
        try? fm.createDirectory(at: root.appendingPathComponent("tasks"), withIntermediateDirectories: true)
        for name in ["config", "voice"] {
            try? fm.copyItem(at: realRoot.appendingPathComponent(name), to: root.appendingPathComponent(name))
        }
        try? fm.removeItem(at: root.appendingPathComponent("config/projects.yaml"))
        let store = TaskStore(root: root)
        let project = "web-dashboard"

        func add(_ id: String, _ title: String, status: TaskStatus, priority: String = "p2", level: Int? = nil,
                 flags: [String] = [], created: String, body: String, edit: (inout TaskFrontmatter) -> Void = { _ in }) {
            var front = TaskFrontmatter(id: id, title: title, project: project, status: status, priority: priority,
                                        created: created, updated: created)
            front.level = level
            front.riskFlags = flags
            front.implementer = "claude"
            front.reviewer = "codex"
            edit(&front)
            let folder = store.tasksDirectory.appendingPathComponent(project).appendingPathComponent("\(id)-sample")
            try? fm.createDirectory(at: folder, withIntermediateDirectories: true)
            try? store.save(StoredTask(folder: folder, document: TaskDocument(front: front, body: "\n# \(title)\n\n\(body)\n")))
            if id == "T-0001" {
                try? "Merge after clarifying the last sentence.\n\n1. `routes/revenue.ts:28`. The comment says the two numbers agree. They use the same definition, but the weekly one leaves out trials, so the values can differ. I'd say they share a definition.\n\nI read the diff, I didn't run the queries.\n"
                    .write(to: folder.appendingPathComponent("review.md"), atomically: true, encoding: .utf8)
                try? "# Brief: T-0001\n\n## Goal\n\nThe comment says what is true today.\n\n## Read first\n\n- `routes/revenue.ts`, lines 20 to 30.\n"
                    .write(to: folder.appendingPathComponent("brief.md"), atomically: true, encoding: .utf8)
                History.append(HistoryEntry(step: "triage", vendor: "claude", model: "claude-opus-5-5", seconds: 54, note: "level 1, starts without approval"), to: StoredTask(folder: folder, document: TaskDocument(front: front, body: "")))
                History.append(HistoryEntry(step: "run", vendor: "claude", model: "claude-sonnet-5-5", seconds: 25, note: "pull request opened"), to: StoredTask(folder: folder, document: TaskDocument(front: front, body: "")))
            }
        }

        add("T-0007", "Send the weekly churn summary to Slack", status: .needsInput, priority: "p1",
            flags: ["external_api"], created: "2026-03-03T08:10:00Z",
            body: """
            The growth team asked for a Monday summary of last week's churn. The warehouse already has the cancellations by plan. What's missing is a job that builds the summary and posts it.

            ## Open questions

            Two things decide the shape of it, see the questions above.

            ## Request

            > growth ekibi her pazartesi geçen haftanın churn özetini Slack'te istiyor
            """) { front in
            front.provisionalLevel = 4
            front.questions = [
                Question(q: "The warehouse loads cancellations at 06:00 UTC, so at 09:00 Monday Sunday's are in. Which week should the summary cover?", options: [
                    QuestionOption(label: "Monday to Sunday", detail: "The calendar week that just ended, complete by 06:00 UTC."),
                    QuestionOption(label: "Last seven days", detail: "A rolling window, the same any day it runs."),
                ]),
                Question(q: "Which channel gets it?", options: [
                    QuestionOption(label: "#growth", detail: "Where the team already talks about churn."),
                    QuestionOption(label: "A new channel", detail: "Quieter, but one more place to look."),
                ]),
            ]
        }

        add("T-0006", "Refunds page counts declined payments as refunds", status: .triaged, level: 5, flags: ["money"],
            created: "2026-03-03T09:30:00Z",
            body: """
            The Refunds page shows 412 refunds for February. 97 of them are payments that were declined and never charged.

            The query reads every payment with a negative adjustment, and a declined payment gets one too. Finance reconciles against this page, so February's refund rate reads 4.1% where it is 3.2%.

            ## Request

            > refunds sayfası decline olanları da refund sayıyor
            """) { $0.levelReason = "Finance reconciles against this number." }

        add("T-0004", "Plan name missing on the invoice email", status: .running, level: 1,
            created: "2026-03-03T10:05:00Z", body: "The invoice email says Your plan with no plan name after it.\n\n## Request\n\n> faturada plan adı yok")

        add("T-0005", "Revenue tooltip says store fee", status: .ready, priority: "p3", level: 1,
            created: "2026-03-03T10:20:00Z", body: "The tooltip says store fee. Web payments have no store, the fee is the payment provider's.\n\n## Request\n\n> tooltip'te store fee yazıyor")

        add("T-0001", "Fix the comment that says weekly and daily revenue agree", status: .inReview, priority: "p3", level: 1,
            created: "2026-03-02T07:40:00Z", body: "The comment above `RevenueCell` says the two numbers agree. They share a definition, not a value.\n\n## Request\n\n> yorum yanlış kalmış") { front in
            front.pr = "https://github.com/your-org/web-dashboard/pull/531"
            front.prs = [front.pr!]
        }

        add("T-0002", "Pin the image library so the build passes", status: .done, priority: "p0", level: 1,
            created: "2026-03-01T07:40:00Z", body: "Nothing deployed while the audit step failed.\n\n## Request\n\n> deploy patlıyor")
        return root
    }
}
