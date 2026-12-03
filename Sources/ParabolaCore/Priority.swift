import Foundation

/// How urgent a task is. Stored as p0 to p3 in the task file, shown as words everywhere a
/// person reads it.
public enum Priority: String, CaseIterable, Identifiable {
    case urgent = "p0"
    case high = "p1"
    case medium = "p2"
    case low = "p3"

    public var id: String { rawValue }

    public init(_ raw: String) {
        self = Priority(rawValue: raw) ?? .medium
    }

    public var label: String {
        switch self {
        case .urgent: return "Urgent"
        case .high: return "High"
        case .medium: return "Medium"
        case .low: return "Low"
        }
    }

    /// What picking it means, for the tooltip.
    public var meaning: String {
        switch self {
        case .urgent: return "Drop everything. Goes first at the next tick."
        case .high: return "This week. Goes before medium and low."
        case .medium: return "The normal case."
        case .low: return "When there is room."
        }
    }
}

/// A task as a Linear card. Linear opens its new-issue screen with fields filled in from the
/// URL, so no API key is needed: The user looks at the card and saves it in Linear.
public enum LinearCard {
    static let maxDescription = 6000

    /// The task doc, cleaned for Linear: no repeated title, no empty sections, and a last line
    /// that says where it came from.
    public static func description(for task: StoredTask, projectName: String) -> String {
        var blocks: [String] = []
        var current: [String] = []
        for line in task.document.body.components(separatedBy: "\n") {
            if line.hasPrefix("## ") || line.hasPrefix("# ") {
                blocks.append(current.joined(separator: "\n"))
                current = [line]
            } else {
                current.append(line)
            }
        }
        blocks.append(current.joined(separator: "\n"))

        let kept = blocks.compactMap { block -> String? in
            let trimmed = block.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty || trimmed.hasPrefix("# ") && !trimmed.hasPrefix("## ") && !trimmed.contains("\n") { return nil }
            // A heading with nothing under it, an empty Outcome before the run for example.
            if trimmed.hasPrefix("## "), !trimmed.contains("\n") { return nil }
            if trimmed.hasPrefix("# ") { return String(trimmed.drop { $0 != "\n" }).trimmingCharacters(in: .whitespacesAndNewlines) }
            return trimmed
        }

        let f = task.front
        var origin = "From Parabola, \(f.id) in \(projectName)"
        if let level = f.level { origin += ", level \(level)" }
        if !f.repos.isEmpty { origin += ", repos: \(f.repos.joined(separator: ", "))" }
        var text = kept.joined(separator: "\n\n")
        if text.count > maxDescription {
            text = String(text.prefix(maxDescription)) + "\n\n(cut short, the full doc is in Parabola)"
        }
        let prs = f.prs.isEmpty ? [f.pr].compactMap { $0 } : f.prs
        let links = prs.isEmpty ? "" : "\n\n" + prs.map { "Pull request: \($0)" }.joined(separator: "\n")
        return text + links + "\n\n---\n\n" + origin + "."
    }

    public static func url(for task: StoredTask, projectName: String) -> URL? {
        var components = URLComponents(string: "https://linear.new")
        components?.queryItems = [
            URLQueryItem(name: "title", value: task.front.title),
            URLQueryItem(name: "description", value: description(for: task, projectName: projectName)),
            URLQueryItem(name: "priority", value: Priority(task.front.priority).label),
        ]
        // URLComponents leaves "+" alone, and Linear reads a bare "+" as a space.
        let query = components?.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        components?.percentEncodedQuery = query
        return components?.url
    }
}
