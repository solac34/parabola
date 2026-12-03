import Foundation

public enum AnswerError: Error, CustomStringConvertible, Equatable {
    case noSuchQuestion(Int)
    case noSuchOption(Int)
    case empty

    public var description: String {
        switch self {
        case .noSuchQuestion(let n): return "there is no question \(n)"
        case .noSuchOption(let n): return "that question has no option \(n)"
        case .empty: return "an answer needs an option or some text"
        }
    }
}

/// How the user answers a question: one of the options triage offered, or their own words.
public enum Answer: Equatable {
    case option(Int)
    case other(String)
}

/// Answering questions, shared by the app's question cards and the CLI.
public enum Answers {
    /// Records one answer. Numbers are 1-based, the way a person counts them.
    /// When it was the last open question, the task goes back to the inbox so the
    /// next triage run reads the answers.
    public static func apply(_ answer: Answer, toQuestion number: Int, of front: inout TaskFrontmatter, now: Date = Date()) throws {
        guard front.questions.indices.contains(number - 1) else { throw AnswerError.noSuchQuestion(number) }
        let text: String
        switch answer {
        case .option(let pick):
            let options = front.questions[number - 1].options
            guard options.indices.contains(pick - 1) else { throw AnswerError.noSuchOption(pick) }
            text = options[pick - 1].label
        case .other(let words):
            text = words.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { throw AnswerError.empty }
        }
        front.questions[number - 1].a = text
        front.updated = Timestamp.string(now)
        if !front.hasOpenQuestions, front.status == .needsInput {
            try StatusFlow.move(&front, to: .inbox, by: .app, now: now)
        }
    }

    /// Accepts triage's suggestion for every question that is still open.
    public static func acceptSuggestions(of front: inout TaskFrontmatter, now: Date = Date()) throws {
        for (index, question) in front.questions.enumerated() where question.isOpen && question.suggested != nil {
            try apply(.option(1), toQuestion: index + 1, of: &front, now: now)
        }
    }
}
