import Foundation

public struct LintIssue: Equatable, CustomStringConvertible {
    public let line: Int
    public let rule: String
    public let excerpt: String

    public var description: String { "line \(line): \(rule): \(excerpt)" }
}

/// The mechanical part of voice/style-guide.md, the section "What the lint checks".
/// It catches what a script can catch, so no model has to remember it.
///
/// Code spans, code blocks, block quotes and frontmatter are not linted. A quote keeps
/// someone else's words, and the Request section is always a quote.
public enum VoiceLint {
    static let claimWords = #"\b(comprehensive|robust|seamless(ly)?|enhanc\w*|streamlin\w*|leverag\w*|ensur\w*|crucial)\b"#
    static let openers = ["This PR", "This task aims to", "In this document", "In summary", "Overall,"]
    static let level1Headings: Set<String> = ["Outcome", "Request"]
    /// Sections that may be short or empty by design.
    static let thinExempt: Set<String> = ["Outcome", "Request", "Open questions"]

    public static func check(_ markdown: String, level: Int? = nil) -> [LintIssue] {
        var issues: [LintIssue] = []
        let lines = markdown.components(separatedBy: "\n")

        var inFrontmatter = lines.first == "---"
        var inCode = false
        var previousBlank = true
        var section: (title: String, line: Int, sentences: Int, hasText: Bool)?

        func closeSection() {
            if let s = section, s.hasText, s.sentences < 2, !thinExempt.contains(s.title) {
                issues.append(LintIssue(line: s.line, rule: "thin-section", excerpt: "## \(s.title) holds less than two sentences"))
            }
            section = nil
        }

        for (index, raw) in lines.enumerated() {
            let number = index + 1
            if inFrontmatter {
                if index > 0 && raw == "---" { inFrontmatter = false }
                continue
            }
            let trimmed = raw.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("```") {
                inCode.toggle()
                continue
            }
            if inCode { continue }
            if trimmed.isEmpty {
                previousBlank = true
                continue
            }
            defer { previousBlank = false }
            if trimmed.hasPrefix(">") { continue }

            if trimmed.hasPrefix("#") {
                let title = trimmed.drop { $0 == "#" }.trimmingCharacters(in: .whitespaces)
                if trimmed.hasPrefix("## ") || trimmed.hasPrefix("### ") {
                    closeSection()
                    section = (title, number, 0, false)
                    if level == 1, !level1Headings.contains(title) {
                        issues.append(LintIssue(line: number, rule: "l1-heading", excerpt: trimmed))
                    }
                }
                if title.caseInsensitiveCompare("Overview") == .orderedSame {
                    issues.append(LintIssue(line: number, rule: "opener", excerpt: trimmed))
                }
                continue
            }

            let text = trimmed.replacingOccurrences(of: #"`[^`]*`"#, with: "", options: .regularExpression)
            let excerpt = String(trimmed.prefix(80))
            func flag(_ rule: String) { issues.append(LintIssue(line: number, rule: rule, excerpt: excerpt)) }

            if text.contains("—") || text.contains("–") { flag("dash") }
            if text.contains(";") { flag("semicolon") }
            if text.contains("**") { flag("bold") }
            if text.contains("!") { flag("exclamation") }
            if text.unicodeScalars.contains(where: { $0.properties.isEmojiPresentation }) { flag("emoji") }
            if text.range(of: claimWords, options: [.regularExpression, .caseInsensitive]) != nil { flag("claim-word") }
            if previousBlank, openers.contains(where: { text.hasPrefix($0) }) { flag("opener") }

            if section != nil, !trimmed.hasPrefix("|") {
                section?.hasText = true
                let isListItem = trimmed.range(of: #"^([-*]|\d+\.)\s"#, options: .regularExpression) != nil
                let ends = text.components(separatedBy: CharacterSet(charactersIn: ".?:")).count - 1
                section?.sentences += max(ends, isListItem ? 1 : 0)
            }
        }
        closeSection()
        return issues
    }
}
