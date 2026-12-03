import ParabolaCore
import SwiftUI

/// The four views of a task. The task doc is for people, the brief is for the agent,
/// and the two are never shown in the same place.
enum DetailTab: String, CaseIterable, Identifiable {
    case task, brief, review, history
    var id: String { rawValue }
}

struct TaskDetailView: View {
    @Environment(AppModel.self) private var model
    let task: StoredTask
    @State private var tab: DetailTab?

    init(task: StoredTask, initialTab: DetailTab? = nil) {
        self.task = task
        _tab = State(initialValue: initialTab)
    }

    private var front: TaskFrontmatter { task.front }
    private var brief: String? { model.text(task, "brief.md") }
    private var plan: String? { model.text(task, "plan.md") }
    private var review: String? { model.text(task, "review.md") }

    private var items: [DetailTabItem] {
        var items = [DetailTabItem(tab: .task, title: "Task", subtitle: "For you", icon: "person")]
        if brief != nil || plan != nil {
            let subtitle = front.planStatus == "pending" ? "Plan to approve" : "For the agent"
            items.append(DetailTabItem(tab: .brief, title: "Agent brief", subtitle: subtitle, icon: "cpu"))
        }
        if review != nil {
            let by = front.reviewer == "claude" ? "Claude" : "Codex"
            items.append(DetailTabItem(tab: .review, title: "Review", subtitle: "By \(by)", icon: "checkmark.seal"))
        }
        let steps = model.history(task).count
        items.append(DetailTabItem(tab: .history, title: "History",
                                   subtitle: steps == 0 ? "Nothing yet" : (steps == 1 ? "1 step" : "\(steps) steps"),
                                   icon: "clock.arrow.circlepath"))
        return items
    }

    private var defaultTab: DetailTab {
        if front.status == .inReview, review != nil { return .review }
        if front.planStatus == "pending", plan != nil { return .brief }
        return .task
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                header
                ActionPanel(task: task)
                if front.status == .needsInput, let index = front.questions.firstIndex(where: \.isOpen) {
                    QuestionCard(task: task, index: index)
                }
                DetailTabBar(items: items, selection: Binding(get: { tab ?? defaultTab }, set: { tab = $0 }))
                content(tab ?? defaultTab)
            }
            .padding(.horizontal, 32)
            .padding(.vertical, 26)
            .frame(maxWidth: 820, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Text(model.projectName(front.project))
                Text("·").foregroundStyle(.tertiary)
                Text(front.id).monospacedDigit()
                Spacer()
                Button { model.openLinear(task) } label: {
                    Label("Linear card", systemImage: "rectangle.portrait.and.arrow.right")
                }
                .buttonStyle(SoftButtonStyle())
                .help("Opens Linear's new issue screen with this task filled in. You save it there.")
                Menu {
                    Button("Open as a Linear card") { model.openLinear(task) }
                    Button("Show in Finder") { model.reveal(task) }
                    if front.status.isOpen {
                        Divider()
                        Button("Cancel task", role: .destructive) { model.cancel(front.id) }
                    }
                } label: {
                    Image(systemName: "ellipsis.circle").font(.system(size: 16))
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .help("More")
            }
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(.secondary)

            Text(front.title)
                .font(.system(size: 27, weight: .semibold, design: .serif))
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)

            HStack(spacing: 7) {
                StatusPill(status: front.status)
                if let level = front.level {
                    Tag(text: "L\(level)" + (Board.model(for: front, config: model.config).map { " · \(Board.shortModel($0))" } ?? ""),
                        icon: "dial.medium")
                } else if let level = front.provisionalLevel {
                    Tag(text: "Probably L\(level)", icon: "dial.medium")
                }
                priorityMenu
                ForEach(front.riskFlags, id: \.self) { flag in
                    Tag(text: flag.replacingOccurrences(of: "_", with: " "), color: .orange, icon: "exclamationmark.triangle")
                }
            }
            if let project = model.project(front.project), project.repos.count > 1 {
                HStack(spacing: 6) {
                    Text(front.repos.isEmpty ? "Repos" : "Touches").font(.system(size: 12)).foregroundStyle(.secondary)
                    ForEach(front.repos.isEmpty ? project.repos.map(\.name) : front.repos, id: \.self) { name in
                        Tag(text: name, icon: "arrow.triangle.branch")
                    }
                }
            }
        }
    }

    private var priorityMenu: some View {
        let current = Priority(front.priority)
        return Menu {
            ForEach(Priority.allCases) { priority in
                Button {
                    model.setPriority(front.id, priority)
                } label: {
                    if priority == current { Label(priority.label, systemImage: "checkmark") } else { Text(priority.label) }
                }
            }
        } label: {
            HStack(spacing: 6) {
                PriorityIcon(priority: current, size: 11)
                Text(current.label).font(.system(size: 12, weight: .medium))
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .foregroundStyle(current == .urgent || current == .high ? PriorityIcon.color(current) : Color.secondary)
            .background(Capsule().strokeBorder(Color.secondary.opacity(0.35), lineWidth: 0.5))
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .help(current.meaning)
    }

    @ViewBuilder
    private func content(_ tab: DetailTab) -> some View {
        switch tab {
        case .task:
            Panel(kind: .paper, padding: 28) {
                VStack(alignment: .leading, spacing: 16) {
                    caption("person", "Written for people. It goes into the repo with the pull request.")
                    MarkdownView(text: task.document.body, style: .paper, dropTitle: true)
                }
            }
        case .brief:
            VStack(alignment: .leading, spacing: 14) {
                if let plan {
                    Panel(kind: .tinted, padding: 22) {
                        VStack(alignment: .leading, spacing: 12) {
                            caption("list.number", front.planStatus == "pending"
                                    ? "The plan the orchestrator wrote. Approving it lets the next run do the work."
                                    : "The plan the orchestrator works from.")
                            MarkdownView(text: plan, style: .brief, dropTitle: true)
                        }
                    }
                }
                if let brief {
                    Panel(kind: .tinted, padding: 22) {
                        VStack(alignment: .leading, spacing: 12) {
                            caption("cpu", "Instructions for the agent. Exact on purpose, not written to be read like prose.")
                            MarkdownView(text: brief, style: .brief, dropTitle: true)
                        }
                    }
                }
            }
        case .review:
            if let review { ReviewPanel(text: review, reviewer: front.reviewer, config: model.config) }
        case .history:
            VStack(alignment: .leading, spacing: 16) {
                Panel {
                    HistoryList(entries: model.history(task))
                }
                if let report = model.text(task, "report.md") {
                    Disclosure(title: "The agent's last report", icon: "text.bubble") {
                        MarkdownView(text: report, style: .brief)
                    }
                }
                if let pr = model.text(task, "pr.md") {
                    Disclosure(title: "Pull request description", icon: "arrow.triangle.pull") {
                        MarkdownView(text: pr, style: .paper)
                    }
                }
            }
        }
    }

    private func caption(_ icon: String, _ text: String) -> some View {
        Label(text, systemImage: icon)
            .font(.system(size: 12))
            .foregroundStyle(.secondary)
    }
}

/// A section that starts closed. Used for the things worth having but rarely read.
struct Disclosure<Content: View>: View {
    let title: String
    let icon: String
    @ViewBuilder var content: Content
    @State private var open = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Button { withAnimation(.easeOut(duration: 0.15)) { open.toggle() } } label: {
                HStack(spacing: 8) {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 11, weight: .semibold))
                        .rotationEffect(.degrees(open ? 90 : 0))
                    Label(title, systemImage: icon).font(.system(size: 13, weight: .medium))
                    Spacer()
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
            if open {
                Panel(kind: .tinted, padding: 18) { content }
            }
        }
    }
}

/// The review, verdict first. The first line of every review is the verdict, so it gets
/// its own banner and the findings follow underneath.
struct ReviewPanel: View {
    let text: String
    let reviewer: String?
    let config: LevelsConfig?

    private var lines: [String] { text.trimmingCharacters(in: .whitespacesAndNewlines).components(separatedBy: "\n") }
    private var verdict: String { lines.first ?? "" }
    private var rest: String { lines.dropFirst().joined(separator: "\n") }

    private var tone: (color: Color, icon: String) {
        let v = verdict.lowercased()
        if v.hasPrefix("do not merge") { return (.red, "xmark.octagon") }
        if v.hasPrefix("merge after") { return (.orange, "exclamationmark.circle") }
        if v.hasPrefix("merge") { return (.green, "checkmark.circle") }
        return (.secondary, "text.bubble")
    }

    private var byline: String {
        let codex = reviewer != "claude"
        let model = codex ? (config?.runtimes["codex"]?.model ?? "codex") : (config?.triage.model ?? "claude")
        return "By \(codex ? "Codex" : "Claude") (\(model)), the vendor that did not write the code"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Image(systemName: tone.icon).font(.system(size: 17, weight: .semibold))
                Text(verdict).font(.system(size: 17, weight: .semibold, design: .serif))
                Spacer(minLength: 0)
            }
            .foregroundStyle(tone.color)
            .padding(.horizontal, 18)
            .padding(.vertical, 14)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(tone.color.opacity(0.1)))

            Panel(kind: .paper, padding: 24) {
                VStack(alignment: .leading, spacing: 14) {
                    Label(byline, systemImage: "checkmark.seal").font(.system(size: 12)).foregroundStyle(.secondary)
                    MarkdownView(text: rest, style: .paper)
                }
            }
        }
    }
}

/// What can be done with the task now. Only the moves the status flow allows show up,
/// and the move that takes the task forward is the one filled button.
struct ActionPanel: View {
    @Environment(AppModel.self) private var model
    let task: StoredTask
    @State private var level: Int?
    @State private var sendBackNote = ""
    @State private var askingForNote = false

    private var front: TaskFrontmatter { task.front }
    private var id: String { front.id }
    var body: some View {
        switch front.status {
        case .triaged:
            Panel(padding: 18) {
                VStack(alignment: .leading, spacing: 14) {
                    title(front.planStatus == "pending" ? "The plan waits for your approval" : "This task waits for your approval",
                          detail: front.levelReason)
                    LevelDial(level: levelBinding, config: model.config)
                    HStack(spacing: 10) {
                        Button { model.approve(id, level: level) } label: {
                            Label(front.planStatus == "pending" ? "Approve the plan" : "Approve", systemImage: "checkmark")
                        }
                        .buttonStyle(PrimaryButtonStyle())
                        .keyboardShortcut(.return, modifiers: .command)
                        Text(model.nextTick.map { "It starts at the next tick, \($0)." } ?? "The hourly tick is off, so it waits for Run now.")
                            .font(.system(size: 12)).foregroundStyle(.secondary)
                    }
                }
            }
        case .failed:
            Panel(padding: 18) {
                VStack(alignment: .leading, spacing: 14) {
                    title("The last run failed", detail: model.history(task).last(where: { !$0.ok })?.note)
                    LevelDial(level: levelBinding, config: model.config)
                    HStack(spacing: 10) {
                        Button { model.retry(id, level: level) } label: { Label("Try again", systemImage: "arrow.clockwise") }
                            .buttonStyle(PrimaryButtonStyle())
                        Text("A higher level gives it a stronger model.").font(.system(size: 12)).foregroundStyle(.secondary)
                    }
                }
            }
        case .inReview:
            HStack(spacing: 8) {
                if let pr = front.pr {
                    Button { model.open(pr) } label: { Label("Open pull request", systemImage: "arrow.up.right") }
                        .buttonStyle(PrimaryButtonStyle())
                }
                Button { askingForNote = true } label: { Label("Send back with the review", systemImage: "arrow.uturn.backward") }
                    .buttonStyle(SoftButtonStyle())
                    .popover(isPresented: $askingForNote, arrowEdge: .bottom) { sendBackPopover }
                if front.pr != nil, model.text(task, "review.md") != nil {
                    Button { model.postReview(id) } label: { Label("Post review on the PR", systemImage: "text.bubble") }
                        .buttonStyle(SoftButtonStyle())
                        .disabled(model.busy != nil)
                        .help("Goes out under your GitHub login, marked as written by the reviewing model")
                }
                if let busy = model.busy {
                    ProgressView().controlSize(.small)
                    Text(busy).font(.system(size: 12)).foregroundStyle(.secondary)
                }
                if front.pr == nil {
                    status("arrow.triangle.branch", "On the local branch \(front.branch ?? ""), not pushed yet.")
                }
            }
        case .ready:
            HStack(spacing: 10) {
                let starting = model.runningNow.contains(id)
                Button { model.runNow(id) } label: {
                    Label(starting ? "Starting" : "Run now", systemImage: "play.fill")
                }
                .buttonStyle(PrimaryButtonStyle())
                .disabled(starting)
                .help("Runs it now, with its review, the way the tick would. It pushes a branch and opens a pull request.")
                if starting { ProgressView().controlSize(.small) }
                status(nil, model.nextTick.map { "Or it starts at the next tick, \($0)." } ?? "The hourly tick is off, so it waits for this button.")
            }
        case .running:
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                status(nil, "Running" + (Board.model(for: front, config: model.config).map { " on \(Board.shortModel($0))" } ?? "")
                       + ". The window updates when it's done.")
            }
        case .inbox:
            HStack(spacing: 10) {
                let running = model.triagingNow.contains(id)
                Button { model.triageNow(id) } label: {
                    Label(running ? "Triaging" : "Triage now", systemImage: "text.magnifyingglass")
                }
                .buttonStyle(PrimaryButtonStyle())
                .disabled(running)
                if running { ProgressView().controlSize(.small) }
                status(nil, running ? "Reading the repos. This takes a minute or two."
                       : model.nextTick.map { "Or it waits for the tick at \($0)." } ?? "The hourly tick is off, so it waits for this button.")
            }
        case .triaging:
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                status(nil, "Triage is reading the repo.")
            }
        case .needsInput:
            status("hand.raised", front.questions.filter(\.isOpen).count == 1
                   ? "One answer and it goes back to triage."
                   : "Answer below. When the last one is in, it goes back to triage.")
        case .done, .cancelled:
            EmptyView()
        }
    }

    private var levelBinding: Binding<Int> {
        Binding(get: { level ?? front.level ?? 3 }, set: { level = $0 })
    }

    private func title(_ text: String, detail: String?) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(text).font(.system(size: 15, weight: .semibold))
            if let detail, !detail.isEmpty {
                Text(detail).font(.system(size: 13)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func status(_ icon: String?, _ text: String) -> some View {
        HStack(spacing: 7) {
            if let icon { Image(systemName: icon) }
            Text(text)
        }
        .font(.system(size: 13))
        .foregroundStyle(.secondary)
    }

    private var sendBackPopover: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("The review goes into the brief and the task runs again.").font(.system(size: 13, weight: .medium))
            TextField("Anything to add, optional", text: $sendBackNote, axis: .vertical)
                .textFieldStyle(.roundedBorder)
                .lineLimit(2...4)
                .frame(width: 340)
            HStack {
                Spacer()
                Button("Cancel") { askingForNote = false }.buttonStyle(SoftButtonStyle())
                Button("Send back") {
                    let note = sendBackNote.trimmingCharacters(in: .whitespacesAndNewlines)
                    model.sendBack(id, note: note.isEmpty ? nil : note)
                    askingForNote = false
                }
                .buttonStyle(PrimaryButtonStyle())
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(16)
    }
}
