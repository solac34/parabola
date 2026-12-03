import ParabolaCore
import SwiftUI

/// Colors and words for statuses, kept in one place so the list, the sidebar and the
/// detail never disagree about what a status looks like.
enum Theme {
    static func color(_ section: BoardSection) -> Color {
        switch section {
        case .needsYou: return .orange
        case .running: return .blue
        case .ready: return .teal
        case .inbox: return .gray
        case .inReview: return .purple
        case .done: return .gray
        }
    }

    static func color(_ status: TaskStatus) -> Color {
        status == .failed ? .red : color(BoardSection.of(status))
    }

    static func label(_ status: TaskStatus) -> String {
        switch status {
        case .inbox: return "Inbox"
        case .triaging: return "Triaging"
        case .needsInput: return "Needs your answers"
        case .triaged: return "Waits for approval"
        case .ready: return "Ready"
        case .running: return "Running"
        case .inReview: return "In review"
        case .done: return "Done"
        case .failed: return "Failed"
        case .cancelled: return "Cancelled"
        }
    }

    static func icon(_ section: BoardSection) -> String {
        switch section {
        case .needsYou: return "hand.raised"
        case .running: return "bolt"
        case .ready: return "clock"
        case .inbox: return "tray"
        case .inReview: return "eye"
        case .done: return "checkmark.circle"
        }
    }

    static func priorityColor(_ priority: String) -> Color? {
        switch priority {
        case "p0": return .red
        case "p1": return .orange
        default: return nil
        }
    }

    /// The model and effort a level runs on, in words.
    static func levelDescription(_ number: Int, config: LevelsConfig?) -> String {
        guard let spec = config?.level(number) else { return "Level \(number)" }
        if let single = spec.claude {
            return "\(spec.name.capitalizedFirst) · \(Board.shortModel(single.model)) at \(single.effort) effort"
                + (spec.planFirst == true ? ", plan first" : "")
        }
        if let lead = spec.orchestrator, let workers = spec.workers {
            return "\(spec.name.capitalizedFirst) · \(Board.shortModel(lead.model)) leads, \(Board.shortModel(workers.model)) workers at \(workers.effort)"
                + (spec.planNeedsApproval == true ? ", you approve the plan" : "")
        }
        return spec.name
    }
}

extension String {
    var capitalizedFirst: String { prefix(1).uppercased() + dropFirst() }
}

struct StatusPill: View {
    let status: TaskStatus

    var body: some View {
        HStack(spacing: 6) {
            Circle().fill(Theme.color(status)).frame(width: 7, height: 7)
            Text(Theme.label(status)).font(.system(size: 12, weight: .medium))
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 4)
        .foregroundStyle(Theme.color(status))
        .background(Capsule().fill(Theme.color(status).opacity(0.13)))
    }
}

struct Tag: View {
    let text: String
    var color: Color = .secondary
    var icon: String?

    var body: some View {
        HStack(spacing: 4) {
            if let icon { Image(systemName: icon).font(.system(size: 10, weight: .semibold)) }
            Text(text).font(.system(size: 12, weight: .medium))
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .foregroundStyle(color)
        .background(Capsule().strokeBorder(color.opacity(0.35), lineWidth: 0.5))
    }
}

/// The one filled button on a screen: the move that takes the task forward.
struct PrimaryButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        PrimaryButton(configuration: configuration)
    }

    private struct PrimaryButton: View {
        let configuration: ButtonStyleConfiguration
        @Environment(\.isEnabled) private var enabled
        @State private var hover = false

        var body: some View {
            configuration.label
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.white)
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
                .background(
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .fill(Brand.cobaltFill.opacity(configuration.isPressed ? 0.75 : hover ? 0.9 : 1))
                )
                .opacity(enabled ? 1 : 0.45)
                .onHover { hover = $0 }
        }
    }
}

/// Everything else: a quiet tinted button that darkens under the pointer.
struct SoftButtonStyle: ButtonStyle {
    var tint: Color = .primary

    func makeBody(configuration: Configuration) -> some View {
        SoftButton(configuration: configuration, tint: tint)
    }

    private struct SoftButton: View {
        let configuration: ButtonStyleConfiguration
        let tint: Color
        @Environment(\.isEnabled) private var enabled
        @State private var hover = false

        var body: some View {
            configuration.label
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(tint == .primary ? Color.primary : tint)
                .padding(.horizontal, 13)
                .padding(.vertical, 8)
                .background(
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .fill(tint.opacity(configuration.isPressed ? 0.16 : hover ? 0.11 : 0.06))
                )
                .opacity(enabled ? 1 : 0.45)
                .onHover { hover = $0 }
        }
    }
}

/// Picks a level by tapping one of seven steps. Under it, what that level runs on, so the
/// choice is about cost and care, not about a number.
struct LevelDial: View {
    @Binding var level: Int
    let config: LevelsConfig?

    private var autoRunMax: Int { config?.autoRunMaxLevel ?? 3 }

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 4) {
                ForEach(1...7, id: \.self) { n in
                    Button { level = n } label: {
                        Text("L\(n)")
                            .font(.system(size: 12, weight: .semibold, design: .rounded))
                            .frame(width: 34, height: 26)
                            .foregroundStyle(n == level ? Color.white : (n < level ? Brand.cobalt : Color.secondary))
                            .background(
                                RoundedRectangle(cornerRadius: 7, style: .continuous)
                                    .fill(n == level ? Brand.cobaltFill : Brand.cobalt.opacity(n < level ? 0.14 : 0.0))
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 7, style: .continuous)
                                    .strokeBorder(Color.secondary.opacity(n == level ? 0 : 0.25), lineWidth: 0.5)
                            )
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help(Theme.levelDescription(n, config: config))
                    if n == autoRunMax {
                        // The auto-run line: levels left of it start without asking.
                        Rectangle().fill(Color.secondary.opacity(0.4)).frame(width: 1, height: 18).padding(.horizontal, 3)
                    }
                }
            }
            Text(Theme.levelDescription(level, config: config))
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
        }
    }
}

struct DetailTabItem: Identifiable {
    let tab: DetailTab
    let title: String
    let subtitle: String
    let icon: String
    var id: DetailTab { tab }
}

/// Four large tabs, each saying whose text it is. Big enough that "for you" and
/// "for the agent" never get mixed up.
struct DetailTabBar: View {
    let items: [DetailTabItem]
    @Binding var selection: DetailTab

    var body: some View {
        HStack(spacing: 8) {
            ForEach(items) { item in
                let selected = item.tab == selection
                Button { selection = item.tab } label: {
                    HStack(spacing: 9) {
                        Image(systemName: item.icon)
                            .font(.system(size: 15, weight: .medium))
                            .frame(width: 20)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(item.title).font(.system(size: 13, weight: .semibold))
                            Text(item.subtitle)
                                .font(.system(size: 11))
                                .foregroundStyle(selected ? Brand.cobalt.opacity(0.8) : Color.secondary)
                                .lineLimit(1)
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 9)
                    .frame(minWidth: 128, maxWidth: 190, alignment: .leading)
                    .foregroundStyle(selected ? Brand.cobalt : Color.primary)
                    .background(
                        RoundedRectangle(cornerRadius: 11, style: .continuous)
                            .fill(selected ? Brand.cobalt.opacity(0.11) : Color.primary.opacity(0.035))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 11, style: .continuous)
                            .strokeBorder(selected ? Brand.cobalt.opacity(0.55) : Color.clear, lineWidth: 1)
                    )
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
    }
}

/// A rounded panel for a block of content. `paper` is the readable white sheet the task
/// doc sits on, `tinted` the grey sheet for text written for the agent.
struct Panel<Content: View>: View {
    enum Kind { case paper, tinted, plain }
    var kind: Kind = .plain
    var padding: CGFloat = 16
    @ViewBuilder var content: Content

    var body: some View {
        content
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(fill))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color.secondary.opacity(0.2), lineWidth: 0.5))
    }

    private var fill: Color {
        switch kind {
        case .paper: return Color(nsColor: .textBackgroundColor)
        case .tinted: return Color.primary.opacity(0.035)
        case .plain: return Color.primary.opacity(0.025)
        }
    }
}

/// A small mark for a priority: bars that fill up for low, medium and high, and a filled
/// square with an exclamation mark for urgent.
struct PriorityIcon: View {
    let priority: Priority
    var size: CGFloat = 13

    static func color(_ priority: Priority) -> Color {
        switch priority {
        case .urgent: return .red
        case .high: return .orange
        case .medium: return Brand.cobalt
        case .low: return .secondary
        }
    }

    var body: some View {
        Group {
            if priority == .urgent {
                RoundedRectangle(cornerRadius: size * 0.25, style: .continuous)
                    .fill(Color.red)
                    .overlay(
                        Text("!")
                            .font(.system(size: size * 0.78, weight: .heavy, design: .rounded))
                            .foregroundStyle(.white)
                    )
            } else {
                let filled = priority == .high ? 3 : priority == .medium ? 2 : 1
                HStack(alignment: .bottom, spacing: size * 0.12) {
                    ForEach(0..<3, id: \.self) { i in
                        RoundedRectangle(cornerRadius: size * 0.08, style: .continuous)
                            .fill(i < filled ? Self.color(priority) : Color.secondary.opacity(0.3))
                            .frame(width: size * 0.22, height: size * (0.42 + 0.29 * CGFloat(i)))
                    }
                }
            }
        }
        .frame(width: size, height: size)
        .accessibilityLabel(priority.label)
    }
}

/// Four choices with their marks, the selected one tinted. Hover says what each one means.
struct PriorityPicker: View {
    @Binding var selection: Priority

    var body: some View {
        HStack(spacing: 4) {
            ForEach(Priority.allCases) { priority in
                let selected = priority == selection
                Button { selection = priority } label: {
                    HStack(spacing: 6) {
                        PriorityIcon(priority: priority, size: 12)
                        Text(priority.label).font(.system(size: 12, weight: selected ? .semibold : .regular))
                    }
                    .padding(.horizontal, 9)
                    .padding(.vertical, 6)
                    .foregroundStyle(selected ? Color.primary : Color.secondary)
                    .background(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(selected ? PriorityIcon.color(priority).opacity(0.14) : Color.primary.opacity(0.04))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .strokeBorder(selected ? PriorityIcon.color(priority).opacity(0.5) : .clear, lineWidth: 1)
                    )
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(priority.meaning)
            }
        }
    }
}
