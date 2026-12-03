import ParabolaCore
import SwiftUI

/// One open question, answered with one tap. The first option is triage's suggestion.
/// Every question also takes an answer in the user's own words.
struct QuestionCard: View {
    @Environment(AppModel.self) private var model
    let task: StoredTask
    let index: Int
    @State private var other = ""
    @State private var otherError: String?

    private var front: TaskFrontmatter { task.front }
    private var question: Question { front.questions[index] }
    private var remaining: Int { front.questions.filter(\.isOpen).count - 1 }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Question \(index + 1) of \(front.questions.count)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                if let level = front.provisionalLevel {
                    Text("Probably level \(level) with the suggested answers")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            Text(inline(question.q))
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)

            ForEach(Array(question.options.enumerated()), id: \.offset) { offset, option in
                Button { model.answer(front.id, question: index + 1, .option(offset + 1)) } label: {
                    OptionLabel(option: option, suggested: offset == 0)
                }
                .buttonStyle(OptionButtonStyle(suggested: offset == 0))
            }

            HStack(spacing: 8) {
                TextField(question.options.isEmpty ? "Your answer" : "Other: write your own answer", text: $other)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit(submitOther)
                    .onChange(of: other) { otherError = nil }
                Button("Answer", action: submitOther).buttonStyle(SoftButtonStyle())
            }
            if let otherError {
                Text(otherError).font(.caption).foregroundStyle(.red)
            }

            if front.questions.contains(where: { $0.isOpen && !$0.options.isEmpty }) {
                HStack(spacing: 10) {
                    Button { model.acceptSuggestions(front.id) } label: { Label("Accept all suggestions", systemImage: "checkmark.circle") }
                        .buttonStyle(SoftButtonStyle(tint: Brand.cobalt))
                    if remaining > 0 {
                        Text(remaining == 1 ? "1 more after this one" : "\(remaining) more after this one")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 10).fill(Color.secondary.opacity(0.07)))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Color.secondary.opacity(0.2), lineWidth: 0.5))
    }

    private func submitOther() {
        let text = other.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else {
            otherError = "Write an answer first, or pick one of the options."
            return
        }
        model.answer(front.id, question: index + 1, .other(text))
        other = ""
    }
}

struct OptionLabel: View {
    let option: QuestionOption
    let suggested: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 6) {
                Text(option.label).fontWeight(.medium)
                if suggested {
                    Text("Suggested")
                        .font(.caption)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .foregroundStyle(Brand.cobalt)
                        .background(RoundedRectangle(cornerRadius: 4).fill(Brand.cobalt.opacity(0.12)))
                }
            }
            if let detail = option.detail {
                Text(inline(detail))
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
    }
}

struct OptionButtonStyle: ButtonStyle {
    let suggested: Bool

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(
                RoundedRectangle(cornerRadius: 7)
                    .fill(configuration.isPressed ? Color.secondary.opacity(0.15) : Color.clear)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 7)
                    .strokeBorder(suggested ? Brand.cobalt : Color.secondary.opacity(0.35),
                                  lineWidth: suggested ? 1.5 : 0.5)
            )
    }
}
