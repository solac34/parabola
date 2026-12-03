import ParabolaCore
import SwiftUI

/// Inline markdown (code spans, links, emphasis) for one line of text.
func inline(_ text: String) -> AttributedString {
    (try? AttributedString(markdown: text, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)))
        ?? AttributedString(text)
}

/// Renders the docs this system writes. Prose written by a model is set in a serif face,
/// so it never reads as the app's own interface text.
struct MarkdownView: View {
    /// `paper` is prose for people, set in a serif. `brief` is instructions for an agent,
    /// set smaller in the interface face so the two never look alike.
    enum Style { case paper, brief }

    let text: String
    var style: Style = .paper
    /// The detail header already shows the title, so a doc's own `# Title` would repeat it.
    var dropTitle = false

    private var bodyFont: Font {
        style == .paper ? .system(size: 15, design: .serif) : .system(size: 13)
    }

    private func headingFont(_ level: Int) -> Font {
        switch style {
        case .paper: return level <= 1 ? .system(size: 19, weight: .semibold, design: .serif) : .system(size: 14, weight: .semibold)
        case .brief: return .system(size: level <= 1 ? 14 : 12, weight: .semibold)
        }
    }

    private var blocks: [MarkdownBlock] {
        let all = MarkdownBlock.parse(text)
        if dropTitle, case .heading(1, _)? = all.first { return Array(all.dropFirst()) }
        return all
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(Array(blocks.enumerated()), id: \.offset) { _, block in
                view(for: block)
            }
        }
        .textSelection(.enabled)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private func view(for block: MarkdownBlock) -> some View {
        switch block {
        case .heading(let level, let text):
            Text(inline(text))
                .font(headingFont(level))
                .foregroundStyle(style == .brief ? Color.secondary : Color.primary)
                .padding(.top, level <= 2 ? 8 : 2)
        case .paragraph(let text):
            Text(inline(text)).font(bodyFont).lineSpacing(style == .paper ? 4 : 2).fixedSize(horizontal: false, vertical: true)
        case .quote(let text):
            Text(inline(text))
                .font(bodyFont)
                .foregroundStyle(.secondary)
                .padding(.leading, 10)
                .overlay(alignment: .leading) { Rectangle().fill(Color.secondary.opacity(0.35)).frame(width: 2) }
                .fixedSize(horizontal: false, vertical: true)
        case .list(let ordered, let items):
            VStack(alignment: .leading, spacing: 5) {
                ForEach(Array(items.enumerated()), id: \.offset) { offset, item in
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text(ordered ? "\(offset + 1)." : "•").font(bodyFont).foregroundStyle(.secondary)
                        Text(inline(item)).font(bodyFont).fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        case .code(let text):
            Text(text)
                .font(.system(size: 12, design: .monospaced))
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 6).fill(Color.secondary.opacity(0.08)))
        case .table(let rows):
            VStack(alignment: .leading, spacing: 4) {
                ForEach(Array(rows.enumerated()), id: \.offset) { offset, row in
                    Text(inline(row.trimmingCharacters(in: CharacterSet(charactersIn: "| "))
                        .replacingOccurrences(of: " | ", with: "   ")))
                        .font(.system(size: 12, weight: offset == 0 ? .medium : .regular))
                }
            }
        case .rule:
            Divider()
        }
    }
}

struct HistoryList: View {
    let entries: [HistoryEntry]

    var body: some View {
        if entries.isEmpty {
            Text("Nothing has happened to this task yet.").foregroundStyle(.secondary)
        } else {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(Array(entries.enumerated()), id: \.offset) { _, entry in
                    HStack(alignment: .firstTextBaseline, spacing: 12) {
                        Text(time(entry.at))
                            .font(.system(size: 12, design: .monospaced))
                            .foregroundStyle(.secondary)
                            .frame(width: 44, alignment: .leading)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(title(entry)).foregroundStyle(entry.ok ? .primary : Color.red)
                            if !entry.note.isEmpty {
                                Text(entry.note).font(.callout).foregroundStyle(.secondary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                    }
                    .padding(.vertical, 7)
                    Divider()
                }
            }
        }
    }

    private func title(_ entry: HistoryEntry) -> String {
        let names = ["pr": "Pull request opened", "posted": "Review posted on the PR", "sent back": "Sent back with the review"]
        var parts = [names[entry.step] ?? (entry.step.prefix(1).uppercased() + entry.step.dropFirst())]
        if let model = entry.model { parts.append(Board.shortModel(model)) } else if let vendor = entry.vendor { parts.append(vendor.capitalized) }
        if let seconds = entry.seconds { parts.append(seconds < 90 ? "\(seconds)s" : "\(seconds / 60) min") }
        if !entry.ok { parts.append("failed") }
        return parts.joined(separator: " · ")
    }

    private func time(_ iso: String) -> String {
        let parser = ISO8601DateFormatter()
        guard let date = parser.date(from: iso) else { return "" }
        let formatter = DateFormatter()
        formatter.dateFormat = Calendar.current.isDateInToday(date) ? "HH:mm" : "d MMM"
        return formatter.string(from: date)
    }
}
