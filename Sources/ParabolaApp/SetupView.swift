import ParabolaCore
import SwiftUI

enum SetupStep: Int, CaseIterable {
    case welcome, accounts, voice, projects, automation, done
}

/// The first-run setup, shaped like a Mac's own: one question per page, a big title, the
/// choice in the middle, and Back and Continue in the corner. It can be run again from the
/// Parabola menu, and every page shows what is already set.
struct SetupView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismissWindow) private var dismissWindow
    @Environment(\.openWindow) private var openWindow
    @State private var step: SetupStep
    @State private var voice: VoiceSource?
    @State private var voiceDescription = ""
    @State private var runsHourly = false
    @State private var message: String?
    var pollAccounts = true

    init(step: SetupStep = .welcome, pollAccounts: Bool = true) {
        _step = State(initialValue: step)
        self.pollAccounts = pollAccounts
    }

    var body: some View {
        @Bindable var model = model
        VStack(spacing: 0) {
            ZStack {
                page
                    .id(step)
                    .transition(.asymmetric(insertion: .move(edge: .trailing).combined(with: .opacity),
                                            removal: .move(edge: .leading).combined(with: .opacity)))
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .clipped()
            footer
        }
        .frame(width: 780, height: 600)
        .background(Color(nsColor: .windowBackgroundColor))
        .sheet(item: $model.draft) { draft in ProjectEditor(draft: draft) }
        .onAppear {
            let current = model.currentVoice
            voice = voice ?? current.source
            voiceDescription = current.description
            runsHourly = model.automationOn
        }
        .task(id: step) {
            guard step == .accounts, pollAccounts else { return }
            while !Task.isCancelled {
                model.refreshAccounts()
                try? await Task.sleep(for: .seconds(3))
            }
        }
    }

    // MARK: Pages

    @ViewBuilder
    private var page: some View {
        switch step {
        case .welcome: welcome
        case .accounts: accounts.frame(maxHeight: .infinity, alignment: .top)
        case .voice: voicePage.frame(maxHeight: .infinity, alignment: .top)
        case .projects: projectsPage.frame(maxHeight: .infinity, alignment: .top)
        case .automation: automationPage.frame(maxHeight: .infinity, alignment: .top)
        case .done: donePage
        }
    }

    private func header<Icon: View>(_ title: String, _ subtitle: String, @ViewBuilder icon: () -> Icon) -> some View {
        VStack(spacing: 12) {
            icon()
            Text(title).font(.system(size: 30, weight: .semibold, design: .serif))
            Text(subtitle)
                .font(.system(size: 14))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 540)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func symbol(_ name: String) -> some View {
        Image(systemName: name)
            .font(.system(size: 30, weight: .regular))
            .foregroundStyle(Brand.cobalt)
            .frame(width: 64, height: 64)
            .background(Circle().fill(Brand.cobalt.opacity(0.1)))
    }

    private var welcome: some View {
        VStack(spacing: 34) {
            Spacer(minLength: 0)
            header("Welcome to Parabola",
                   "Write a task the way you'd say it. Parabola reads your repos, writes a doc for you and a brief for the agent, and hands the work to Claude or Codex. Small tasks come back as pull requests.") {
                ParabolaMark(size: 92).padding(.bottom, 8)
            }
            HStack(spacing: 14) {
                loopStep("square.and.pencil", "You write it", "A line or two, any language.")
                arrow
                loopStep("text.magnifyingglass", "Triage plans it", "Reads the code, sets a level from 1 to 7.")
                arrow
                loopStep("arrow.triangle.pull", "Agents ship it", "In a branch of its own, ending in a PR.")
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 48)
    }

    private var arrow: some View {
        Image(systemName: "chevron.right").font(.system(size: 12, weight: .semibold)).foregroundStyle(.tertiary)
    }

    private func loopStep(_ icon: String, _ title: String, _ detail: String) -> some View {
        VStack(spacing: 8) {
            Image(systemName: icon).font(.system(size: 20)).foregroundStyle(Brand.cobalt)
            Text(title).font(.system(size: 13, weight: .semibold))
            Text(detail).font(.system(size: 12)).foregroundStyle(.secondary).multilineTextAlignment(.center)
        }
        .frame(width: 170)
    }

    private var accounts: some View {
        VStack(spacing: 26) {
            header("Connect your tools",
                   "Parabola works through the command line tools you already use. It never sees a password: each tool signs in in its own window, and Parabola checks again every few seconds.") {
                symbol("link")
            }
            VStack(spacing: 10) {
                ForEach(Account.allCases) { account in AccountRow(account: account) }
            }
            .frame(maxWidth: 620)
        }
        .padding(.top, 34)
        .padding(.horizontal, 48)
    }

    private var voicePage: some View {
        let options = model.voiceOptions
        let selected = options.first { $0.source == voice } ?? options.first
        return VStack(spacing: 20) {
            header("How should it sound?",
                   "Task docs, pull requests and reviews are written in one voice. Pick the closest one, then say in your own words what you want.") {
                symbol("text.quote")
            }
            HStack(spacing: 10) {
                ForEach(options) { option in
                    VoiceCard(option: option, selected: option.source == selected?.source) { voice = option.source }
                }
            }
            .frame(maxWidth: 680)
            HStack(alignment: .top, spacing: 14) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("A task in this voice reads like").font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
                    Text(inline(selected?.sample ?? "No example yet."))
                        .font(.system(size: 13, design: .serif))
                        .lineSpacing(2)
                        .lineLimit(6)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .topLeading)
                .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color(nsColor: .textBackgroundColor)))
                VStack(alignment: .leading, spacing: 6) {
                    Text("In your own words, optional").font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
                    ZStack(alignment: .topLeading) {
                        if voiceDescription.isEmpty {
                            Text("Short sentences. A number always comes with its window. No marketing words.")
                                .font(.system(size: 13))
                                .foregroundStyle(.tertiary)
                                .padding(.leading, 5)
                                .allowsHitTesting(false)
                        }
                        TextEditor(text: $voiceDescription)
                            .font(.system(size: 13))
                            .scrollContentBackground(.hidden)
                    }
                    .padding(8)
                    .frame(height: 104)
                    .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color(nsColor: .textBackgroundColor)))
                    .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color.secondary.opacity(0.25), lineWidth: 0.5))
                }
                .frame(maxWidth: .infinity)
            }
            .frame(maxWidth: 680)
        }
        .padding(.top, 26)
        .padding(.horizontal, 48)
    }

    private var projectsPage: some View {
        VStack(spacing: 24) {
            header("Add your projects",
                   "A project is the repos that change together, a dashboard and the service behind it for example. Add one now, or later with the + in the sidebar.") {
                symbol("square.stack.3d.up")
            }
            VStack(spacing: 8) {
                if model.projectKeys.isEmpty {
                    Text("No projects yet").font(.system(size: 13, weight: .medium)).foregroundStyle(.secondary).padding(.vertical, 10)
                }
                ForEach(model.projectKeys, id: \.self) { key in
                    if let project = model.project(key) {
                        HStack(spacing: 12) {
                            Image(systemName: project.repos.count > 1 ? "square.stack.3d.up" : "folder")
                                .foregroundStyle(Brand.cobalt).frame(width: 20)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(project.name).font(.system(size: 13, weight: .semibold))
                                Text(project.repos.map(\.name).joined(separator: ", ")).font(.system(size: 12)).foregroundStyle(.secondary)
                            }
                            Spacer()
                            if let section = project.section { Tag(text: section) }
                            Button("Edit") { model.edit(project: key) }.buttonStyle(SoftButtonStyle())
                        }
                        .padding(12)
                        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.primary.opacity(0.04)))
                    }
                }
                Button { model.newProject(in: nil) } label: { Label("Add a project", systemImage: "plus") }
                    .buttonStyle(SoftButtonStyle(tint: Brand.cobalt))
                    .padding(.top, 4)
            }
            .frame(maxWidth: 560)
        }
        .padding(.top, 34)
        .padding(.horizontal, 48)
    }

    private var automationPage: some View {
        VStack(spacing: 26) {
            header("Run it every hour?",
                   "Once an hour Parabola triages what is new and runs what is ready. Tasks up to level 3 start on their own and open pull requests. Bigger ones always wait for you.") {
                symbol("clock.arrow.circlepath")
            }
            HStack(spacing: 12) {
                ChoiceCard(icon: "hand.tap", title: "When I ask",
                           detail: "Nothing runs on its own. You press Triage now, and run the rest from the terminal.",
                           selected: !runsHourly) { runsHourly = false }
                ChoiceCard(icon: "clock", title: "Every hour",
                           detail: "A launchd job runs at the top of each hour while this Mac is awake. Turn it off here any time.",
                           selected: runsHourly) { runsHourly = true }
            }
            .frame(maxWidth: 600)
            .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.top, 34)
        .padding(.horizontal, 48)
    }

    private var donePage: some View {
        VStack(spacing: 30) {
            Spacer(minLength: 0)
            header("You're all set", "Parabola is in your menu bar from now on.") {
                ParabolaMark(size: 80).padding(.bottom, 6)
            }
            VStack(alignment: .leading, spacing: 12) {
                tip("command", "Option Space opens a new task from any app.")
                tip("menubar.rectangle", "The arc in the menu bar shows how many tasks wait on you.")
                tip("arrow.counterclockwise", "Run this setup again from the Parabola menu.")
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 48)
    }

    private func tip(_ icon: String, _ text: String) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon).font(.system(size: 15)).foregroundStyle(Brand.cobalt).frame(width: 22)
            Text(text).font(.system(size: 14))
        }
    }

    // MARK: Footer

    private var footer: some View {
        HStack(spacing: 10) {
            HStack(spacing: 7) {
                ForEach(SetupStep.allCases, id: \.self) { s in
                    Capsule()
                        .fill(s == step ? Brand.cobalt : Color.secondary.opacity(0.3))
                        .frame(width: s == step ? 18 : 7, height: 7)
                }
            }
            .animation(.easeOut(duration: 0.2), value: step)
            if let message {
                Text(message).font(.system(size: 12)).foregroundStyle(.red).lineLimit(2).padding(.leading, 8)
            }
            Spacer()
            if step != .welcome && step != .done {
                Button("Back") { go(-1) }.buttonStyle(SoftButtonStyle()).keyboardShortcut(.cancelAction)
            }
            Button(continueTitle) { advance() }
                .buttonStyle(PrimaryButtonStyle())
                .keyboardShortcut(.defaultAction)
                .disabled(step == .accounts && model.accounts[.claude]?.isReady != true)
                .help(step == .accounts && model.accounts[.claude]?.isReady != true ? "Claude has to be signed in to go on." : "")
        }
        .padding(.horizontal, 28)
        .padding(.vertical, 18)
        .background(Color.primary.opacity(0.03))
        .overlay(alignment: .top) { Divider() }
    }

    private var continueTitle: String {
        switch step {
        case .welcome: return "Get started"
        case .done: return "Start using Parabola"
        case .projects where model.projectKeys.isEmpty: return "Skip for now"
        default: return "Continue"
        }
    }

    private func go(_ delta: Int) {
        message = nil
        guard let next = SetupStep(rawValue: step.rawValue + delta) else { return }
        withAnimation(.easeInOut(duration: 0.28)) { step = next }
    }

    /// Each page saves its own choice on the way out, so going back shows what was saved.
    private func advance() {
        switch step {
        case .accounts:
            model.saveAccountChoices()
        case .voice:
            if let voice, let error = model.applyVoice(voice, description: voiceDescription) {
                message = error
                return
            }
        case .automation:
            if runsHourly != model.automationOn, let error = model.setAutomation(runsHourly) {
                message = error
                return
            }
        case .done:
            model.completeSetup()
            openWindow(id: "main")
            dismissWindow(id: "setup")
            return
        default:
            break
        }
        go(1)
    }
}

/// One tool on the accounts page: what it does, where it stands, and the one thing to do next.
struct AccountRow: View {
    @Environment(AppModel.self) private var model
    let account: Account

    private var status: AccountStatus? { model.accounts[account] }

    private var icon: String {
        switch account {
        case .claude: return "pencil.and.scribble"
        case .codex: return "checkmark.seal"
        case .github: return "arrow.triangle.pull"
        }
    }

    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: icon)
                .font(.system(size: 17, weight: .medium))
                .foregroundStyle(Brand.cobalt)
                .frame(width: 40, height: 40)
                .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Brand.cobalt.opacity(0.1)))
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(account.title).font(.system(size: 14, weight: .semibold))
                    Text(account.required ? "Required" : "Optional").font(.system(size: 11)).foregroundStyle(.tertiary)
                }
                Text(account.role).font(.system(size: 12)).foregroundStyle(.secondary)
                statusLine
            }
            Spacer(minLength: 8)
            action
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color(nsColor: .textBackgroundColor)))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color.secondary.opacity(0.18), lineWidth: 0.5))
    }

    @ViewBuilder
    private var statusLine: some View {
        if let status {
            HStack(spacing: 5) {
                Circle().fill(color(status)).frame(width: 6, height: 6)
                Text(status.isReady || account.required ? status.detail : "\(status.detail) \(account.withoutIt)")
                    .font(.system(size: 12))
                    .foregroundStyle(status.isReady ? Color.primary : color(status))
                    .lineLimit(2)
            }
        } else {
            HStack(spacing: 6) {
                ProgressView().controlSize(.mini)
                Text("Checking").font(.system(size: 12)).foregroundStyle(.secondary)
            }
        }
    }

    private func color(_ status: AccountStatus) -> Color {
        switch status.state {
        case .ready: return .green
        case .signedOut, .outdated: return .orange
        case .missing: return account.required ? .red : .secondary
        }
    }

    @ViewBuilder
    private var action: some View {
        switch status?.state {
        case .ready?:
            Label("Connected", systemImage: "checkmark.circle.fill")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.green)
        case .signedOut?:
            Button("Sign in") { model.signIn(account) }.buttonStyle(PrimaryButtonStyle())
        case .outdated?:
            Button("Update") { model.updateClaude() }.buttonStyle(PrimaryButtonStyle())
        case .missing?:
            Button("Get \(account.title)") { model.getTool(account) }.buttonStyle(SoftButtonStyle(tint: Brand.cobalt))
        case nil:
            EmptyView()
        }
    }
}

struct VoiceCard: View {
    let option: VoiceOption
    let selected: Bool
    let pick: () -> Void

    var body: some View {
        Button(action: pick) {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text(option.name).font(.system(size: 14, weight: .semibold))
                    Spacer()
                    if selected { Image(systemName: "checkmark.circle.fill").foregroundStyle(Brand.cobalt) }
                }
                Text(option.summary).font(.system(size: 12)).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                Text(isLibrary ? "Your own cases" : "Preset")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(isLibrary ? Brand.cobalt : Color.secondary)
            }
            .padding(14)
            .frame(maxWidth: .infinity, minHeight: 112, alignment: .topLeading)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(selected ? Brand.cobalt.opacity(0.08) : Color(nsColor: .textBackgroundColor)))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(selected ? Brand.cobalt : Color.secondary.opacity(0.2), lineWidth: selected ? 1.5 : 0.5))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var isLibrary: Bool { if case .library = option.source { return true } else { return false } }
}

struct ChoiceCard: View {
    let icon: String
    let title: String
    let detail: String
    let selected: Bool
    let pick: () -> Void

    var body: some View {
        Button(action: pick) {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Image(systemName: icon).font(.system(size: 20)).foregroundStyle(Brand.cobalt)
                    Spacer()
                    Image(systemName: selected ? "largecircle.fill.circle" : "circle")
                        .foregroundStyle(selected ? Brand.cobalt : Color.secondary)
                }
                Text(title).font(.system(size: 15, weight: .semibold))
                Text(detail).font(.system(size: 12)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
            .padding(16)
            .frame(maxWidth: .infinity, minHeight: 150, alignment: .topLeading)
            .fixedSize(horizontal: false, vertical: true)
            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(selected ? Brand.cobalt.opacity(0.08) : Color(nsColor: .textBackgroundColor)))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(selected ? Brand.cobalt : Color.secondary.opacity(0.2), lineWidth: selected ? 1.5 : 0.5))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// "Set Up Parabola…" in the app menu.
struct SetupMenuItem: View {
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Button("Set Up Parabola…") { openWindow(id: "setup") }
    }
}
