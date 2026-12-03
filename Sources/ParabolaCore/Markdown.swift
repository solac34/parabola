import Foundation

/// The block structure of the markdown this system writes: headings, paragraphs, quotes,
/// lists, code and tables. Inline formatting is left to the renderer.
public enum MarkdownBlock: Equatable {
    case heading(level: Int, text: String)
    case paragraph(String)
    case quote(String)
    case list(ordered: Bool, items: [String])
    case code(String)
    case table([String])
    case rule

    public static func parse(_ text: String) -> [MarkdownBlock] {
        var blocks: [MarkdownBlock] = []
        var paragraph: [String] = []
        var quote: [String] = []
        var list: (ordered: Bool, items: [String])?
        var table: [String] = []
        var code: [String]?

        func flush() {
            if !paragraph.isEmpty { blocks.append(.paragraph(paragraph.joined(separator: " "))); paragraph = [] }
            if !quote.isEmpty { blocks.append(.quote(quote.joined(separator: "\n"))); quote = [] }
            if let l = list { blocks.append(.list(ordered: l.ordered, items: l.items)); list = nil }
            if !table.isEmpty { blocks.append(.table(table)); table = [] }
        }

        for raw in text.components(separatedBy: "\n") {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("```") {
                if let open = code { blocks.append(.code(open.joined(separator: "\n"))); code = nil } else { flush(); code = [] }
                continue
            }
            if code != nil { code?.append(raw); continue }
            if line.isEmpty { flush(); continue }

            if line.hasPrefix("#") {
                flush()
                let level = line.prefix { $0 == "#" }.count
                blocks.append(.heading(level: level, text: line.dropFirst(level).trimmingCharacters(in: .whitespaces)))
            } else if line == "---" {
                flush()
                blocks.append(.rule)
            } else if line.hasPrefix(">") {
                if quote.isEmpty { flush() }
                quote.append(line.dropFirst().trimmingCharacters(in: .whitespaces))
            } else if line.hasPrefix("|") {
                if table.isEmpty { flush() }
                if line.range(of: #"^\|[\s:|-]+\|$"#, options: .regularExpression) == nil { table.append(line) }
            } else if let match = line.range(of: #"^([-*]|\d+\.)\s+"#, options: .regularExpression) {
                let ordered = line.first?.isNumber ?? false
                if list == nil || list?.ordered != ordered { flush(); list = (ordered, []) }
                list?.items.append(String(line[match.upperBound...]))
            } else if list != nil, raw.hasPrefix("  ") {
                // A wrapped list item continues the previous one.
                if let last = list?.items.popLast() { list?.items.append(last + " " + line) }
            } else {
                if !quote.isEmpty || list != nil || !table.isEmpty { flush() }
                paragraph.append(line)
            }
        }
        if let open = code { blocks.append(.code(open.joined(separator: "\n"))) }
        flush()
        return blocks
    }
}
