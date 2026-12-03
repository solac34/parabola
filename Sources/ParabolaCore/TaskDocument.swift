import Foundation
import Yams

/// One way to answer a question: a short label and what happens if the user picks it.
public struct QuestionOption: Equatable {
    public var label: String
    public var detail: String?

    public init(label: String, detail: String? = nil) {
        self.label = label
        self.detail = detail
    }
}

/// One question triage could not answer from the repo. The first option is the one
/// triage would go with. `a` is nil until the user answers, then it holds the label he
/// picked or their own words.
public struct Question: Equatable {
    public var q: String
    public var options: [QuestionOption]
    public var a: String?

    public init(q: String, options: [QuestionOption] = [], a: String? = nil) {
        self.q = q
        self.options = options
        self.a = a
    }

    public var isOpen: Bool { (a ?? "").isEmpty }
    public var suggested: QuestionOption? { options.first }
}

/// The frontmatter of a task.md, as described in spec/task-schema.md.
public struct TaskFrontmatter: Equatable {
    public var id: String
    public var title: String
    public var project: String
    public var status: TaskStatus
    public var priority: String
    public var created: String
    public var updated: String
    public var level: Int?
    /// Set only while questions are open: the level if every suggested answer is picked.
    public var provisionalLevel: Int?
    public var levelReason: String?
    public var riskFlags: [String]
    public var selfContained: Bool?
    /// Repos of the project the work is expected to touch, primary first. Set by triage.
    /// A run can still change another repo of the project if it finds it has to.
    public var repos: [String]
    public var implementer: String?
    public var reviewer: String?
    public var planStatus: String?
    public var branch: String?
    public var pr: String?
    /// Every pull request of the task, one per repo that got work. `pr` is the first of them.
    public var prs: [String]
    public var questions: [Question]

    public init(id: String, title: String, project: String, status: TaskStatus = .inbox,
                priority: String = "p2", created: String, updated: String) {
        self.id = id
        self.title = title
        self.project = project
        self.status = status
        self.priority = priority
        self.created = created
        self.updated = updated
        self.riskFlags = []
        self.repos = []
        self.prs = []
        self.questions = []
    }

    public var hasOpenQuestions: Bool { questions.contains { $0.isOpen } }
}

public enum TaskDocumentError: Error, CustomStringConvertible {
    case noFrontmatter
    case badFrontmatter(String)

    public var description: String {
        switch self {
        case .noFrontmatter: return "the file does not start with a --- frontmatter block"
        case .badFrontmatter(let why): return "frontmatter: \(why)"
        }
    }
}

/// A task.md split into its frontmatter and its markdown body.
public struct TaskDocument: Equatable {
    public var front: TaskFrontmatter
    public var body: String

    public init(front: TaskFrontmatter, body: String) {
        self.front = front
        self.body = body
    }

    public static func parse(_ text: String) throws -> TaskDocument {
        guard text.hasPrefix("---\n"), let end = text.range(of: "\n---\n", range: text.index(text.startIndex, offsetBy: 3)..<text.endIndex) else {
            throw TaskDocumentError.noFrontmatter
        }
        let yaml = String(text[text.index(text.startIndex, offsetBy: 4)..<end.lowerBound])
        let body = String(text[end.upperBound...])
        guard let map = try Yams.compose(yaml: yaml)?.mapping else {
            throw TaskDocumentError.badFrontmatter("not a mapping")
        }

        func node(_ key: String) -> Node? { map[Node(key)] }
        func optionalText(_ key: String) -> String? {
            guard let n = node(key), n.null == nil else { return nil }
            return n.string
        }
        func required(_ key: String) throws -> String {
            guard let value = node(key)?.string, !value.isEmpty else {
                throw TaskDocumentError.badFrontmatter("missing \(key)")
            }
            return value
        }

        let statusText = try required("status")
        guard let status = TaskStatus(rawValue: statusText) else {
            throw TaskDocumentError.badFrontmatter("unknown status \(statusText)")
        }
        var front = TaskFrontmatter(
            id: try required("id"), title: node("title")?.string ?? "", project: try required("project"),
            status: status, priority: optionalText("priority") ?? "p2",
            created: try required("created"), updated: optionalText("updated") ?? ""
        )
        front.level = node("level")?.int
        front.provisionalLevel = node("provisional_level")?.int
        front.levelReason = optionalText("level_reason")
        front.riskFlags = node("risk_flags")?.sequence?.compactMap { $0.string } ?? []
        front.selfContained = node("self_contained")?.bool
        front.repos = node("repos")?.sequence?.compactMap { $0.string } ?? []
        front.implementer = optionalText("implementer")
        front.reviewer = optionalText("reviewer")
        front.planStatus = optionalText("plan_status")
        front.branch = optionalText("branch")
        front.pr = optionalText("pr")
        front.prs = node("prs")?.sequence?.compactMap { $0.string } ?? []
        front.questions = node("questions")?.sequence?.compactMap { item in
            guard let q = item.mapping?[Node("q")]?.string else { return nil }
            let answer = item.mapping?[Node("a")]
            // An option is a {label, detail} mapping. A bare string is read as a label.
            let options: [QuestionOption] = item.mapping?[Node("options")]?.sequence?.compactMap { option in
                if let label = option.mapping?[Node("label")]?.string {
                    let detail = option.mapping?[Node("detail")]
                    return QuestionOption(label: label, detail: detail?.null == nil ? detail?.string : nil)
                }
                return option.string.map { QuestionOption(label: $0) }
            } ?? []
            return Question(q: q, options: options, a: answer?.null == nil ? answer?.string : nil)
        } ?? []
        return TaskDocument(front: front, body: body)
    }

    /// Writes the frontmatter in the order of the spec, so diffs stay small.
    public func render() -> String {
        let f = front
        var lines: [String] = ["---"]
        func add(_ key: String, _ value: String) { lines.append("\(key): \(value)") }
        func optional(_ value: String?) -> String { value.map(Self.scalar) ?? "null" }

        add("id", Self.scalar(f.id))
        add("title", Self.scalar(f.title))
        add("project", Self.scalar(f.project))
        add("status", f.status.rawValue)
        add("priority", Self.scalar(f.priority))
        add("created", Self.scalar(f.created))
        add("updated", Self.scalar(f.updated))
        lines.append("")
        add("level", f.level.map(String.init) ?? "null")
        add("provisional_level", f.provisionalLevel.map(String.init) ?? "null")
        add("level_reason", optional(f.levelReason))
        add("risk_flags", "[" + f.riskFlags.map(Self.scalar).joined(separator: ", ") + "]")
        add("self_contained", f.selfContained.map { $0 ? "true" : "false" } ?? "null")
        add("repos", "[" + f.repos.map(Self.scalar).joined(separator: ", ") + "]")
        add("implementer", optional(f.implementer))
        add("reviewer", optional(f.reviewer))
        lines.append("")
        add("plan_status", optional(f.planStatus))
        add("branch", optional(f.branch))
        add("pr", optional(f.pr))
        add("prs", "[" + f.prs.map(Self.scalar).joined(separator: ", ") + "]")
        if f.questions.isEmpty {
            add("questions", "[]")
        } else {
            lines.append("questions:")
            for question in f.questions {
                lines.append("  - q: \(Self.scalar(question.q))")
                if !question.options.isEmpty {
                    lines.append("    options:")
                    for option in question.options {
                        lines.append("      - label: \(Self.scalar(option.label))")
                        lines.append("        detail: \(optional(option.detail))")
                    }
                }
                lines.append("    a: \(optional(question.a))")
            }
        }
        lines.append("---")
        return lines.joined(separator: "\n") + "\n" + body
    }

    /// A YAML scalar for a string. Plain when that is unambiguous, double-quoted otherwise.
    static func scalar(_ value: String) -> String {
        let plain = value.range(of: #"^[A-Za-z0-9][A-Za-z0-9 _./()+-]*$"#, options: .regularExpression) != nil
        let reserved = ["null", "true", "false", "yes", "no", "on", "off"]
        if plain, !value.hasSuffix(" "), !reserved.contains(value.lowercased()), Double(value) == nil {
            return value
        }
        let escaped = value
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
            .replacingOccurrences(of: "\n", with: "\\n")
        return "\"\(escaped)\""
    }
}
