import Foundation

/// The three accounts Parabola works through. Each is a command line tool with its own
/// sign-in. Parabola never sees a password or a token: it checks the tool's own status
/// command and, to sign in, opens the tool's own login in Terminal.
public enum Account: String, CaseIterable, Identifiable {
    case claude
    case codex
    case github

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .claude: return "Claude"
        case .codex: return "Codex"
        case .github: return "GitHub"
        }
    }

    /// What it does in Parabola, in one line.
    public var role: String {
        switch self {
        case .claude: return "Triages tasks, writes the docs and does most of the work."
        case .codex: return "Reviews what Claude wrote and takes small tasks when Claude is busy."
        case .github: return "Pushes task branches and opens the pull requests."
        }
    }

    /// Without it, what changes.
    public var withoutIt: String {
        switch self {
        case .claude: return "Parabola can't run without Claude."
        case .codex: return "Without Codex, Claude reviews its own work in a separate session."
        case .github: return "Without GitHub, runs stay on this Mac and nothing is pushed."
        }
    }

    public var required: Bool { self == .claude }

    /// The oldest Claude Code that can call the models in config/levels.yaml.
    public static let minimumClaude = "2.1.280"

    /// Where to look, most likely first. A GUI app starts with a short PATH, so the usual
    /// install folders are listed by hand.
    func candidates() -> [String] {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        switch self {
        case .claude:
            return ["/opt/homebrew/bin/claude", "/usr/local/bin/claude", "\(home)/.local/bin/claude", "\(home)/.claude/local/claude"]
        case .codex:
            return ["/opt/homebrew/bin/codex", "/usr/local/bin/codex", "\(home)/.local/bin/codex",
                    "/Applications/ChatGPT.app/Contents/Resources/codex-cli/bin/codex",
                    "/Applications/Codex.app/Contents/Resources/codex-cli/bin/codex"]
        case .github:
            return ["/opt/homebrew/bin/gh", "/usr/local/bin/gh", "\(home)/.local/bin/gh"]
        }
    }

    var command: String {
        switch self {
        case .claude: return "claude"
        case .codex: return "codex"
        case .github: return "gh"
        }
    }

    /// The tool's path: a saved one first, then the usual folders, then the login shell's PATH.
    public func locate(saved: String? = nil) -> String? {
        let fm = FileManager.default
        if let saved, fm.isExecutableFile(atPath: saved) { return saved }
        if let found = candidates().first(where: fm.isExecutableFile(atPath:)) { return found }
        let shell = try? runProcess("/bin/zsh", ["-lc", "command -v \(command)"], cwd: fm.homeDirectoryForCurrentUser, timeout: 10)
        let path = shell?.stdout.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return path.hasPrefix("/") && fm.isExecutableFile(atPath: path) ? path : nil
    }

    /// The command that signs in, run in Terminal so the tool can ask its own questions.
    public func signInCommand(bin: String) -> String {
        switch self {
        case .claude: return "\"\(bin)\" auth login"
        case .codex: return "\"\(bin)\" login"
        case .github: return "\"\(bin)\" auth login --hostname github.com --git-protocol https --web"
        }
    }

    /// Where to get the tool when it is not installed.
    public var installPage: URL {
        switch self {
        case .claude: return URL(string: "https://docs.anthropic.com/en/docs/claude-code/setup")!
        case .codex: return URL(string: "https://developers.openai.com/codex/cli")!
        case .github: return URL(string: "https://cli.github.com")!
        }
    }
}

public struct AccountStatus: Equatable {
    public enum State: Equatable {
        case missing
        case outdated(String)
        case signedOut
        case ready
    }

    public var state: State
    public var path: String?
    public var version: String?
    /// Who it is signed in as, or what is wrong, in one line.
    public var detail: String

    public var isReady: Bool { state == .ready }

    public init(state: State, path: String?, version: String?, detail: String) {
        self.state = state
        self.path = path
        self.version = version
        self.detail = detail
    }
}

public enum Accounts {
    /// "2.1.335 (Claude Code)" and "codex-cli 0.169.0" both give their first dotted number.
    static func version(in text: String) -> String? {
        text.range(of: #"\d+\.\d+\.\d+"#, options: .regularExpression).map { String(text[$0]) }
    }

    /// True when `version` is the same as or newer than `minimum`, compared part by part.
    public static func isAtLeast(_ version: String, _ minimum: String) -> Bool {
        let a = version.split(separator: ".").map { Int($0) ?? 0 }
        let b = minimum.split(separator: ".").map { Int($0) ?? 0 }
        for i in 0..<max(a.count, b.count) {
            let x = i < a.count ? a[i] : 0
            let y = i < b.count ? b[i] : 0
            if x != y { return x > y }
        }
        return true
    }

    static func run(_ bin: String, _ args: [String]) -> ProcessResult? {
        try? runProcess(bin, args, cwd: FileManager.default.homeDirectoryForCurrentUser, timeout: 20)
    }

    /// Checks one account. Takes a few seconds at most, so call it off the main thread.
    public static func check(_ account: Account, saved: String? = nil) -> AccountStatus {
        guard let bin = account.locate(saved: saved) else {
            return AccountStatus(state: .missing, path: nil, version: nil, detail: "Not installed on this Mac.")
        }
        let version = run(bin, ["--version"]).flatMap { version(in: $0.stdout + $0.stderr) }
        switch account {
        case .claude:
            if let version, !isAtLeast(version, Account.minimumClaude) {
                return AccountStatus(state: .outdated(version), path: bin, version: version,
                                     detail: "Version \(version). Parabola needs \(Account.minimumClaude) or newer.")
            }
            guard let out = run(bin, ["auth", "status"]),
                  let json = try? JSONSerialization.jsonObject(with: Data(out.stdout.utf8)) as? [String: Any],
                  json["loggedIn"] as? Bool == true else {
                return AccountStatus(state: .signedOut, path: bin, version: version, detail: "Not signed in.")
            }
            let who = [json["email"] as? String, (json["orgName"] as? String).map { "\($0)" }]
                .compactMap { $0 }.joined(separator: ", ")
            let plan = (json["subscriptionType"] as? String).map { ", \($0) plan" } ?? ""
            return AccountStatus(state: .ready, path: bin, version: version,
                                 detail: who.isEmpty ? "Signed in\(plan)." : "Signed in as \(who)\(plan).")
        case .codex:
            guard let out = run(bin, ["login", "status"]), out.status == 0 else {
                return AccountStatus(state: .signedOut, path: bin, version: version, detail: "Not signed in.")
            }
            let line = (out.stdout + out.stderr).trimmingCharacters(in: .whitespacesAndNewlines)
            return AccountStatus(state: .ready, path: bin, version: version, detail: line.isEmpty ? "Signed in." : line + ".")
        case .github:
            guard let out = run(bin, ["api", "user", "--jq", ".login"]), out.status == 0 else {
                return AccountStatus(state: .signedOut, path: bin, version: version, detail: "Not signed in.")
            }
            let login = out.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
            return AccountStatus(state: .ready, path: bin, version: version, detail: "Signed in as \(login).")
        }
    }

    /// A small script Terminal can open: it runs the command and says what to do next.
    /// Written to a temporary folder, never into the repo.
    public static func terminalScript(title: String, command: String) throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("parabola-setup")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let file = dir.appendingPathComponent("\(title.lowercased().replacingOccurrences(of: " ", with: "-")).command")
        let script = """
        #!/bin/zsh -l
        clear
        echo "Parabola: \(title)"
        echo
        \(command)
        echo
        echo "Done. You can close this window, Parabola picks it up on its own."
        """
        try script.write(to: file, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: file.path)
        return file
    }
}

/// A GUI app on macOS starts with a PATH that has no Homebrew in it, so `git` works and
/// `gh` does not. The app calls this once at launch.
public enum LaunchEnvironment {
    public static func extendPath() {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let current = ProcessInfo.processInfo.environment["PATH"] ?? "/usr/bin:/bin:/usr/sbin:/sbin"
        let wanted = ["/opt/homebrew/bin", "/usr/local/bin", "\(home)/.local/bin"]
        let missing = wanted.filter { !current.split(separator: ":").map(String.init).contains($0) }
        guard !missing.isEmpty else { return }
        setenv("PATH", (missing + [current]).joined(separator: ":"), 1)
    }
}
