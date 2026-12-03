import ParabolaCore
import SwiftUI

/// The sheet for a new project or an existing one: a name, a section, and the repos that
/// change together. Repos come from folders on disk, with what can be read about them filled in.
struct ProjectEditor: View {
    @Environment(AppModel.self) private var model
    /// The sheet edits its own copy. Writing back only on Save means closing the sheet never
    /// leaves a view reading a draft that is already gone.
    @State private var working: ProjectDraft
    @State private var error: String?
    @State private var note: String?

    init(draft: ProjectDraft) {
        _working = State(initialValue: draft)
    }

    var body: some View {
        editor($working)
    }

    private func editor(_ draft: Binding<ProjectDraft>) -> some View {
        VStack(alignment: .leading, spacing: 18) {
            VStack(alignment: .leading, spacing: 4) {
                Text(draft.wrappedValue.isNew ? "New project" : "Edit project")
                    .font(.system(size: 22, weight: .semibold, design: .serif))
                Text("A project is the repos that change together. The agent works across all of them and opens a pull request in each one it changes.")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            HStack(alignment: .top, spacing: 14) {
                field("Name") {
                    TextField("Apple Search Ads", text: draft.name)
                        .textFieldStyle(.roundedBorder)
                }
                field("Section") {
                    Picker("", selection: draft.section) {
                        Text("Projects").tag(String?.none)
                        ForEach(model.sections, id: \.self) { Text($0).tag(String?.some($0)) }
                    }
                    .labelsHidden()
                    .frame(width: 170)
                }
            }

            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("Repos").font(.system(size: 12, weight: .semibold)).foregroundStyle(.secondary)
                    Spacer()
                    Button {
                        var copy = draft.wrappedValue
                        note = model.pickRepos(into: &copy)
                        draft.wrappedValue = copy
                        error = nil
                    } label: {
                        Label("Add repos", systemImage: "plus")
                    }
                    .buttonStyle(SoftButtonStyle(tint: Brand.cobalt))
                }
                if draft.wrappedValue.repos.isEmpty {
                    Panel(kind: .tinted, padding: 18) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("No repos yet").font(.system(size: 13, weight: .medium))
                            Text("Add repos picks folders from ~/Documents/GitHub. Pick several at once for a project like the dashboard and its services.")
                                .font(.system(size: 12))
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                } else {
                    VStack(spacing: 6) {
                        ForEach(Array(draft.wrappedValue.repos.enumerated()), id: \.element.path) { index, repo in
                            RepoRow(repo: repo, primary: index == 0) {
                                draft.wrappedValue.repos.removeAll { $0.path == repo.path }
                            }
                        }
                    }
                }
                if let note { Text(note).font(.system(size: 11)).foregroundStyle(.orange) }
            }

            if let error { Text(error).font(.system(size: 12)).foregroundStyle(.red) }

            HStack {
                if !draft.wrappedValue.isNew, let key = draft.wrappedValue.key {
                    Text("Tasks of this project live under tasks/\(key)/").font(.system(size: 11)).foregroundStyle(.tertiary)
                }
                Spacer()
                Button("Cancel") { model.draft = nil }
                    .buttonStyle(SoftButtonStyle())
                    .keyboardShortcut(.cancelAction)
                Button(draft.wrappedValue.isNew ? "Create project" : "Save") { error = model.saveDraft(working) }
                    .buttonStyle(PrimaryButtonStyle())
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(24)
        .frame(width: 600)
    }

    private func field<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.system(size: 12, weight: .semibold)).foregroundStyle(.secondary)
            content()
        }
    }
}

struct RepoRow: View {
    let repo: RepoConfig
    let primary: Bool
    let remove: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "arrow.triangle.branch")
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(Brand.cobalt)
                .frame(width: 20)
                .padding(.top, 2)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(repo.name).font(.system(size: 13, weight: .semibold))
                    if primary { Tag(text: "first", icon: nil).help("Triage and the agent start here when the task does not say otherwise") }
                    if let github = repo.github { Text(github).font(.system(size: 11)).foregroundStyle(.secondary) }
                }
                Text(repo.path).font(.system(size: 11)).foregroundStyle(.tertiary).lineLimit(1).truncationMode(.middle)
                HStack(spacing: 10) {
                    Label(repo.defaultBranch, systemImage: "point.topleft.down.to.point.bottomright.curvepath")
                    Label(repo.aiDocs.joined(separator: ", "), systemImage: "doc.text")
                    if !repo.allowedCommands.isEmpty {
                        Label(repo.allowedCommands.joined(separator: " · "), systemImage: "terminal").lineLimit(1)
                    }
                }
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            Button(action: remove) { Image(systemName: "xmark").font(.system(size: 11, weight: .semibold)) }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .help("Remove from this project")
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.primary.opacity(0.035)))
    }
}
