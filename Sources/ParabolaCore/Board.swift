import Foundation

/// The groups the app's task list is split into. They follow who has to act, not the
/// raw status: everything that waits on the user sits together at the top.
public enum BoardSection: String, CaseIterable, Identifiable {
    case needsYou = "Needs you"
    case running = "Running"
    case ready = "Ready"
    case inbox = "Inbox"
    case inReview = "In review"
    case done = "Done"

    public var id: String { rawValue }

    public static func of(_ status: TaskStatus) -> BoardSection {
        switch status {
        case .needsInput, .triaged, .failed: return .needsYou
        case .running: return .running
        case .ready: return .ready
        case .inbox, .triaging: return .inbox
        case .inReview: return .inReview
        case .done, .cancelled: return .done
        }
    }
}

/// What the app shows about tasks. Kept here, away from SwiftUI, so it can be tested.
public enum Board {
    /// Priority first, then the oldest. The same order the hourly tick picks tasks in.
    public static func ordered(_ tasks: [StoredTask]) -> [StoredTask] {
        tasks.sorted { ($0.front.priority, $0.front.created) < ($1.front.priority, $1.front.created) }
    }

    public static func sections(_ tasks: [StoredTask]) -> [(section: BoardSection, tasks: [StoredTask])] {
        BoardSection.allCases.compactMap { section in
            let members = ordered(tasks.filter { BoardSection.of($0.front.status) == section })
            if section == .done {
                // Done grows forever. Newest first, and only the last twenty.
                let recent = members.sorted { $0.front.updated > $1.front.updated }.prefix(20)
                return recent.isEmpty ? nil : (section, Array(recent))
            }
            return members.isEmpty ? nil : (section, members)
        }
    }

    public static func needsYou(_ tasks: [StoredTask]) -> [StoredTask] {
        ordered(tasks.filter { BoardSection.of($0.front.status) == .needsYou })
    }

    /// "claude-sonnet-5-5" reads as Sonnet, "gpt-6.2-sol" as Codex.
    public static func shortModel(_ id: String) -> String {
        let lower = id.lowercased()
        for name in ["fable", "opus", "sonnet", "haiku"] where lower.contains(name) { return name.capitalized }
        if lower.hasPrefix("gpt") || lower.contains("codex") { return "Codex" }
        return id
    }

    /// The model a task runs on, from its implementer and level.
    public static func model(for front: TaskFrontmatter, config: LevelsConfig?) -> String? {
        guard let config, let number = front.level, let level = config.level(number) else { return nil }
        if front.implementer == "codex" { return config.runtimes["codex"]?.model }
        return level.claude?.model ?? level.orchestrator?.model
    }

    /// The top of the next hour, in local time, when the next tick runs.
    public static func nextTick(after date: Date, calendar: Calendar = .current) -> String {
        let next = calendar.nextDate(after: date, matching: DateComponents(minute: 0), matchingPolicy: .nextTime) ?? date
        let formatter = DateFormatter()
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        formatter.dateFormat = "HH:mm"
        return formatter.string(from: next)
    }

    static func levelText(_ front: TaskFrontmatter) -> String? {
        guard let level = front.level else { return nil }
        let flags = front.riskFlags.filter { $0 == "money" || $0 == "production_data" }
        return (["L\(level)"] + flags).joined(separator: " ")
    }

    /// The one line under a task's title: what you need to know about it right now.
    /// `nextTick` is the time of the next hourly tick, or nil when the tick is off.
    public static func subtitle(for task: StoredTask, config: LevelsConfig?, nextTick: String? = nextTick(after: Date())) -> String {
        let f = task.front
        var parts = [f.id, Priority(f.priority).label]
        let open = f.questions.filter(\.isOpen).count
        switch f.status {
        case .needsInput:
            parts.append(open == 1 ? "1 question" : "\(open) questions")
            if let p = f.provisionalLevel { parts.append("probably L\(p)") }
        case .triaged:
            parts.append(levelText(f) ?? "no level")
            parts.append(f.planStatus == "pending" ? "plan to approve" : "approve")
        case .failed:
            parts.append(levelText(f) ?? "no level")
            parts.append("failed")
        case .running:
            parts.append(levelText(f) ?? "")
            if let model = model(for: f, config: config) { parts.append(shortModel(model)) }
        case .ready:
            parts.append(levelText(f) ?? "")
            parts.append(nextTick.map { "next tick \($0)" } ?? "tick off")
        case .inbox:
            parts.append(nextTick.map { "triage at \($0)" } ?? "tick off")
        case .triaging:
            parts.append("triage running")
        case .inReview:
            parts.append(levelText(f) ?? "")
            let prs = f.prs.isEmpty ? [f.pr].compactMap { $0 } : f.prs
            if prs.count > 1 {
                parts.append("\(prs.count) PRs")
            } else if let pr = prs.first, let number = pr.split(separator: "/").last {
                parts.append("PR \(number)")
            } else {
                parts.append("local branch")
            }
        case .done:
            parts.append("done")
        case .cancelled:
            parts.append("cancelled")
        }
        return parts.filter { !$0.isEmpty }.joined(separator: " · ")
    }

    /// A task title from what the user typed in quick add. Triage rewrites it anyway.
    public static func title(fromRequest request: String) -> String {
        let firstLine = request.split(separator: "\n").first.map(String.init) ?? request
        let words = firstLine.split(whereSeparator: \.isWhitespace).prefix(10).joined(separator: " ")
        let trimmed = words.count > 72 ? String(words.prefix(72)) : words
        return trimmed.isEmpty ? "Untitled" : trimmed
    }
}
