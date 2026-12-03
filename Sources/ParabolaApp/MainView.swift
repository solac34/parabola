import AppKit
import ParabolaCore
import SwiftUI

struct MainView: View {
    @Environment(AppModel.self) private var model

    @Environment(\.openWindow) private var openWindow

    var body: some View {
        @Bindable var model = model
        content
            .sheet(item: $model.draft) { draft in ProjectEditor(draft: draft) }
            .onAppear {
                // The first start goes through setup before anything else.
                if model.setupNeeded { openWindow(id: "setup") }
            }
    }

    @ViewBuilder
    private var content: some View {
        if model.root == nil {
            ChooseRootView()
        } else {
            NavigationSplitView {
                SidebarView()
                    .navigationSplitViewColumnWidth(min: 180, ideal: 200, max: 260)
            } content: {
                TaskListView()
                    .navigationSplitViewColumnWidth(min: 290, ideal: 330, max: 440)
            } detail: {
                if let task = model.selectedTask {
                    TaskDetailView(task: task).id(task.front.id)
                } else {
                    EmptyDetailView()
                }
            }
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Button { QuickAddPanel.shared.show(model: model) } label: {
                        Label("Quick add", systemImage: "plus")
                    }
                    .help("Quick add, ⌥ Space from anywhere")
                }
            }
        }
    }
}

struct SidebarView: View {
    @Environment(AppModel.self) private var model
    @State private var newSection = ""
    @State private var addingSection = false
    @State private var renaming: String?
    @State private var renameText = ""

    private let views: [(SidebarItem, String, String, Color)] = [
        (.all, "All tasks", "tray.full", .secondary),
        (.section(.needsYou), "Needs you", Theme.icon(.needsYou), Theme.color(BoardSection.needsYou)),
        (.section(.running), "Running", Theme.icon(.running), Theme.color(BoardSection.running)),
        (.section(.ready), "Ready", Theme.icon(.ready), Theme.color(BoardSection.ready)),
        (.section(.inReview), "In review", Theme.icon(.inReview), Theme.color(BoardSection.inReview)),
        (.section(.done), "Done", Theme.icon(.done), .secondary),
    ]

    var body: some View {
        @Bindable var model = model
        // Tags must be the plain SidebarItem, the list's selection type without the Optional.
        // An Optional tag never matches, and then no row can be selected.
        List(selection: $model.filter) {
            Section("Views") {
                ForEach(views, id: \.0) { item, title, icon, color in
                    row(title: title, icon: icon, color: color, count: count(item)).tag(item)
                }
            }
            Section {
                projects(in: nil)
            } header: {
                header("Projects", section: nil)
            }
            ForEach(model.sections, id: \.self) { section in
                Section {
                    projects(in: section)
                } header: {
                    header(section, section: section)
                }
            }
        }
        .listStyle(.sidebar)
        .safeAreaInset(edge: .bottom) {
            HStack {
                Button { addingSection = true } label: {
                    Label("New section", systemImage: "plus.rectangle.on.folder").font(.system(size: 12))
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .popover(isPresented: $addingSection, arrowEdge: .top) {
                    nameField(title: "New section", text: $newSection, action: "Add") {
                        model.addSection(newSection)
                        newSection = ""
                        addingSection = false
                    }
                }
                Spacer()
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
        }
    }

    @ViewBuilder
    private func projects(in section: String?) -> some View {
        let keys = model.projectKeys(in: section)
        if keys.isEmpty {
            Button { model.newProject(in: section) } label: {
                Text("Add a project").font(.system(size: 12)).foregroundStyle(.tertiary)
            }
            .buttonStyle(.plain)
            .padding(.leading, 26)
        }
        ForEach(keys.map { SidebarItem.project($0) }, id: \.self) { item in
            if case .project(let key) = item {
                let project = model.project(key)
                row(title: model.projectName(key), icon: (project?.repos.count ?? 0) > 1 ? "square.stack.3d.up" : "folder",
                    color: .secondary, count: model.openCount(project: key))
                    .tag(item)
                    .help(project?.repos.map(\.name).joined(separator: ", ") ?? "")
                    .contextMenu {
                        Button("Edit project") { model.edit(project: key) }
                        Menu("Move to") {
                            Button("Projects") { move(key, to: nil) }
                            ForEach(model.sections, id: \.self) { s in Button(s) { move(key, to: s) } }
                        }
                        Divider()
                        Button("Delete project", role: .destructive) { model.delete(project: key) }
                            .disabled(!model.canDelete(project: key))
                    }
            }
        }
    }

    private func move(_ key: String, to section: String?) {
        guard let project = model.project(key) else { return }
        _ = model.saveDraft(ProjectDraft(key: project.key, name: project.name, section: section, repos: project.repos))
    }

    private func header(_ title: String, section: String?) -> some View {
        HStack(spacing: 4) {
            if renaming == title, section != nil {
                TextField("Section", text: $renameText)
                    .textFieldStyle(.plain)
                    .onSubmit {
                        model.renameSection(title, to: renameText)
                        renaming = nil
                    }
            } else {
                Text(title)
            }
            Spacer()
            Button { model.newProject(in: section) } label: {
                Image(systemName: "plus").font(.system(size: 11, weight: .semibold))
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
            .help(section == nil ? "New project" : "New project in \(title)")
        }
        .contextMenu {
            if let section {
                Button("Rename section") {
                    renaming = section
                    renameText = section
                }
                Button("Delete section", role: .destructive) { model.deleteSection(section) }
            }
        }
    }

    private func nameField(title: String, text: Binding<String>, action: String, submit: @escaping () -> Void) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title).font(.system(size: 13, weight: .semibold))
            TextField("Work, Side projects", text: text)
                .textFieldStyle(.roundedBorder)
                .frame(width: 220)
                .onSubmit(submit)
            HStack {
                Spacer()
                Button(action, action: submit)
                    .buttonStyle(PrimaryButtonStyle())
                    .disabled(text.wrappedValue.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .padding(14)
    }

    private func count(_ item: SidebarItem) -> Int {
        switch item {
        case .all: return model.tasks.filter { $0.front.status.isOpen }.count
        case .section(.done): return 0
        case .section(let section): return model.count(section)
        case .project(let key): return model.openCount(project: key)
        }
    }

    private func row(title: String, icon: String, color: Color, count: Int) -> some View {
        HStack(spacing: 8) {
            Image(systemName: icon)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(color)
                .frame(width: 18)
            Text(title)
            Spacer()
            if count > 0 {
                Text("\(count)")
                    .font(.system(size: 11, weight: .semibold, design: .rounded))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 1)
                    .background(Capsule().fill(Color.primary.opacity(0.07)))
            }
        }
    }
}

struct TaskListView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        List(selection: $model.selection) {
            ForEach(model.sectionsOfTasks, id: \.section) { group in
                Section {
                    ForEach(group.tasks, id: \.front.id) { task in
                        TaskRow(task: task).tag(task.front.id)
                    }
                } header: {
                    HStack(spacing: 6) {
                        Circle().fill(Theme.color(group.section)).frame(width: 6, height: 6)
                        Text(group.section.rawValue)
                        Text("\(group.tasks.count)").foregroundStyle(.tertiary)
                    }
                }
            }
        }
        .overlay {
            if model.visibleTasks.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "tray").font(.system(size: 26)).foregroundStyle(.tertiary)
                    Text("Nothing here").font(.system(size: 14, weight: .semibold))
                    Text("Press ⌥ Space anywhere to add a task.").font(.system(size: 12)).foregroundStyle(.secondary)
                }
            }
        }
        .safeAreaInset(edge: .bottom) {
            if let error = model.lastError {
                Text(error)
                    .font(.caption)
                    .foregroundStyle(.red)
                    .lineLimit(3)
                    .padding(8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(.bar)
            }
        }
    }
}

struct TaskRow: View {
    @Environment(AppModel.self) private var model
    let task: StoredTask

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Circle()
                .fill(Theme.color(task.front.status))
                .frame(width: 8, height: 8)
                .padding(.top, 5)
            VStack(alignment: .leading, spacing: 3) {
                Text(task.front.title)
                    .font(.system(size: 13, weight: .medium))
                    .lineLimit(2)
                    .foregroundStyle(task.front.status.isOpen ? .primary : .secondary)
                Text(model.subtitle(task))
                    .font(.system(size: 11))
                    .foregroundStyle(task.front.status == .failed ? .red : .secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 4)
            PriorityIcon(priority: Priority(task.front.priority), size: 12)
                .padding(.top, 3)
                .help(Priority(task.front.priority).label)
        }
        .padding(.vertical, 4)
    }
}

struct EmptyDetailView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(spacing: 10) {
            if model.needsYou.isEmpty {
                ParabolaMark(size: 54).opacity(0.85).padding(.bottom, 6)
            } else {
                Image(systemName: "hand.raised").font(.system(size: 30)).foregroundStyle(.tertiary)
            }
            if model.needsYou.isEmpty {
                Text("Nothing waits on you").font(.system(size: 20, weight: .semibold, design: .serif))
                Text("Tasks that need an answer or an approval show up here first.")
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
            } else {
                Text(model.needsYou.count == 1 ? "1 task waits on you" : "\(model.needsYou.count) tasks wait on you")
                    .font(.system(size: 20, weight: .semibold, design: .serif))
                Button("Open the first one") { model.selection = model.needsYou.first?.front.id }
                    .buttonStyle(PrimaryButtonStyle())
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

struct ChooseRootView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(spacing: 12) {
            Text("Where is the Parabola folder?").font(.system(size: 20, weight: .semibold, design: .serif))
            Text("Pick the folder that holds config/levels.yaml.").foregroundStyle(.secondary)
            Button("Choose folder") {
                let panel = NSOpenPanel()
                panel.canChooseDirectories = true
                panel.canChooseFiles = false
                if panel.runModal() == .OK, let url = panel.url { model.setRoot(url) }
            }
            .buttonStyle(PrimaryButtonStyle())
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
