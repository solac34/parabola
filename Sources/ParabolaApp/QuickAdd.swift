import AppKit
import Carbon
import ParabolaCore
import SwiftUI

struct QuickAddView: View {
    @Environment(AppModel.self) private var model
    var onClose: () -> Void
    @State private var request = ""
    @State private var project = ""
    @State private var priority: Priority = .medium
    @State private var triageNow = false
    @State private var error: String?
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 8) {
                ParabolaMark(size: 18)
                Text("New task").font(.system(size: 15, weight: .semibold, design: .serif))
                Text("in").foregroundStyle(.secondary)
                projectMenu
                Spacer()
                Text("⌥ Space").font(.system(size: 11, design: .rounded)).foregroundStyle(.tertiary)
            }

            ZStack(alignment: .topLeading) {
                if request.isEmpty {
                    Text("What needs doing? Write it the way you'd say it, in any language.")
                        .foregroundStyle(.tertiary)
                        .padding(.leading, 5)
                        .allowsHitTesting(false)
                }
                TextEditor(text: $request)
                    .focused($focused)
                    .scrollContentBackground(.hidden)
                    .scrollIndicators(.never)
                    .onChange(of: request) { error = nil }
            }
            .font(.system(size: 14))
            .padding(10)
            .frame(height: 110)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color(nsColor: .textBackgroundColor)))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color.secondary.opacity(0.25), lineWidth: 0.5))

            // What a good request says. The routing eval showed triage asks far fewer questions
            // when the request names the place and the symptom.
            HStack(spacing: 14) {
                hint("mappin.and.ellipse", "Where", "a page, table or job")
                hint("exclamationmark.bubble", "What", "looks wrong, or is wanted")
                hint("checkmark.seal", "Done when", "how you'd check it")
            }

            HStack(spacing: 10) {
                PriorityPicker(selection: $priority)
                Spacer()
            }

            Divider()

            HStack(spacing: 10) {
                Toggle(isOn: $triageNow) {
                    Text("Triage right away").font(.system(size: 12))
                }
                .toggleStyle(.checkbox)
                .help(model.nextTick.map { "Without this it waits for the next tick at \($0). Triage uses your Claude plan." }
                      ?? "Without this it waits in the inbox until you press Triage now. Triage uses your Claude plan.")
                Spacer()
                Button("Cancel", action: onClose)
                    .keyboardShortcut(.cancelAction)
                    .buttonStyle(SoftButtonStyle())
                Button(action: add) {
                    Label("Add to inbox", systemImage: "tray.and.arrow.down")
                }
                .buttonStyle(PrimaryButtonStyle())
                .keyboardShortcut(.return, modifiers: .command)
            }

            if let error {
                Text(error).font(.system(size: 12)).foregroundStyle(.red)
            } else {
                Text(triageNow
                     ? "Triage starts now and writes a doc for you and a brief for the agent. Up to L3 runs on its own."
                     : model.nextTick.map { "Triage reads it at \($0), writes a doc for you and a brief for the agent, and picks a level. Up to L3 runs on its own." }
                        ?? "It waits in the inbox. The hourly tick is off, so triage starts when you press Triage now.")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(18)
        .frame(width: 560)
        .onAppear {
            project = model.lastProject
            focused = true
        }
    }

    /// Projects grouped by their sidebar section.
    private var projectMenu: some View {
        Menu {
            let unsectioned = model.projectKeys(in: nil)
            if !unsectioned.isEmpty {
                Section("Projects") { ForEach(unsectioned, id: \.self) { item($0) } }
            }
            ForEach(model.sections, id: \.self) { section in
                let keys = model.projectKeys(in: section)
                if !keys.isEmpty { Section(section) { ForEach(keys, id: \.self) { item($0) } } }
            }
        } label: {
            HStack(spacing: 5) {
                Image(systemName: "folder").font(.system(size: 11))
                Text(project.isEmpty ? "Pick a project" : model.projectName(project)).font(.system(size: 13, weight: .medium))
                if let repos = model.project(project)?.repos, repos.count > 1 {
                    Text("\(repos.count) repos").font(.system(size: 11)).foregroundStyle(.secondary)
                }
                Image(systemName: "chevron.down").font(.system(size: 9, weight: .semibold))
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 4)
            .background(Capsule().fill(Color.primary.opacity(0.06)))
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
    }

    private func item(_ key: String) -> some View {
        Button { project = key } label: {
            if key == project { Label(model.projectName(key), systemImage: "checkmark") } else { Text(model.projectName(key)) }
        }
    }

    private func hint(_ icon: String, _ title: String, _ detail: String) -> some View {
        HStack(alignment: .top, spacing: 6) {
            Image(systemName: icon).font(.system(size: 12)).foregroundStyle(.secondary).frame(width: 14)
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.system(size: 11, weight: .semibold))
                Text(detail).font(.system(size: 11)).foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func add() {
        let text = request.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else {
            error = "Write what needs doing first."
            return
        }
        guard !project.isEmpty else {
            error = "Pick a project."
            return
        }
        do {
            try model.quickAdd(request: text, project: project, priority: priority, triageNow: triageNow)
            onClose()
        } catch {
            self.error = "\(error)"
        }
    }
}

/// The quick add window: a floating panel that opens over whatever app is in front.
final class QuickAddPanel {
    static let shared = QuickAddPanel()
    private var panel: NSPanel?

    func show(model: AppModel) {
        let panel = self.panel ?? {
            let p = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 560, height: 330),
                            styleMask: [.titled, .closable, .fullSizeContentView],
                            backing: .buffered, defer: false)
            p.titlebarAppearsTransparent = true
            p.titleVisibility = .hidden
            p.isFloatingPanel = true
            p.level = .floating
            p.hidesOnDeactivate = false
            p.isReleasedWhenClosed = false
            p.isMovableByWindowBackground = true
            return p
        }()
        self.panel = panel
        // A fresh view every time, so the last draft does not come back.
        panel.contentView = NSHostingView(rootView: QuickAddView(onClose: { [weak panel] in panel?.orderOut(nil) })
            .environment(model)
            .tint(Brand.cobalt))
        panel.setContentSize(panel.contentView?.fittingSize ?? NSSize(width: 560, height: 330))
        panel.center()
        NSApp.activate(ignoringOtherApps: true)
        panel.makeKeyAndOrderFront(nil)
    }
}

/// ⌥ Space from any app opens quick add. Carbon's hot key API needs no accessibility permission.
final class HotKey {
    private static var action: (() -> Void)?
    private var reference: EventHotKeyRef?

    init(action: @escaping () -> Void) {
        HotKey.action = action
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, _, _ in
            DispatchQueue.main.async { HotKey.action?() }
            return noErr
        }, 1, &spec, nil, nil)
        let id = EventHotKeyID(signature: OSType(0x4F52_4348), id: 1)
        let status = RegisterEventHotKey(UInt32(kVK_Space), UInt32(optionKey), id, GetApplicationEventTarget(), 0, &reference)
        if status != noErr {
            NSLog("Parabola: could not register ⌥ Space (status \(status)). Another app may own it.")
        }
    }
}

struct MenuBarContent: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        if model.needsYou.isEmpty {
            Text("Nothing waits on you")
        } else {
            Section("Needs you") {
                ForEach(model.needsYou.prefix(10), id: \.front.id) { task in
                    Button("\(task.front.title)  ·  \(model.subtitle(task))") {
                        model.filter = .all
                        model.selection = task.front.id
                        openMain()
                    }
                }
            }
        }
        Divider()
        Button("Quick add  ⌥ Space") { QuickAddPanel.shared.show(model: model) }
        Button("Open Parabola") { openMain() }
        Divider()
        Button("Quit Parabola") { NSApp.terminate(nil) }
    }

    private func openMain() {
        openWindow(id: "main")
        NSApp.activate(ignoringOtherApps: true)
    }
}
