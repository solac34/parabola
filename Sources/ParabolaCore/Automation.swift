import Foundation

/// The hourly tick as a launchd job. The plist is written from code with this Mac's paths,
/// so nothing personal has to live in the repo.
public enum Automation {
    public static let label = "com.parabola.tick"

    public static var plistURL: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/LaunchAgents/\(label).plist")
    }

    public static var logURL: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs/Parabola/tick.log")
    }

    public static var isInstalled: Bool { FileManager.default.fileExists(atPath: plistURL.path) }

    /// The plist for running `cli tick --root root` at the top of every hour.
    public static func plist(cli: String, root: URL) -> String {
        func escape(_ s: String) -> String {
            s.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: ">", with: "&gt;")
        }
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        return """
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
        <!-- Written by Parabola. Runs the hourly tick while this Mac is awake. -->
        <plist version="1.0">
        <dict>
            <key>Label</key>
            <string>\(label)</string>
            <key>ProgramArguments</key>
            <array>
                <string>\(escape(cli))</string>
                <string>tick</string>
                <string>--root</string>
                <string>\(escape(root.path))</string>
            </array>
            <key>StartCalendarInterval</key>
            <dict>
                <key>Minute</key>
                <integer>0</integer>
            </dict>
            <key>EnvironmentVariables</key>
            <dict>
                <key>PATH</key>
                <string>/opt/homebrew/bin:/usr/local/bin:\(escape(home))/.local/bin:/usr/bin:/bin</string>
            </dict>
            <key>StandardOutPath</key>
            <string>\(escape(logURL.path))</string>
            <key>StandardErrorPath</key>
            <string>\(escape(logURL.path))</string>
            <key>RunAtLoad</key>
            <false/>
        </dict>
        </plist>
        """
    }

    /// Turns the hourly tick on. From this moment tasks up to the auto-run level start on
    /// their own, push branches and open pull requests.
    public static func install(cli: String, root: URL) throws {
        let fm = FileManager.default
        guard fm.isExecutableFile(atPath: cli) else { throw CommandError(command: "automation", output: "no parabola CLI at \(cli)") }
        try fm.createDirectory(at: logURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try fm.createDirectory(at: plistURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        if isInstalled { uninstall() }
        try plist(cli: cli, root: root).write(to: plistURL, atomically: true, encoding: .utf8)
        _ = try runProcess("/bin/launchctl", ["bootstrap", "gui/\(getuid())", plistURL.path], cwd: root, timeout: 20)
    }

    public static func uninstall() {
        _ = try? runProcess("/bin/launchctl", ["bootout", "gui/\(getuid())/\(label)"], cwd: URL(fileURLWithPath: "/"), timeout: 20)
        try? FileManager.default.removeItem(at: plistURL)
    }

    /// Starts `cli tick --task id` for Run now and returns its pid. It runs in a session of its
    /// own, so quitting the app that started it does not stop it, and it writes to the tick log
    /// like the hourly job does.
    public static func runNow(cli: String, root: URL, id: String) throws -> pid_t {
        try FileManager.default.createDirectory(at: logURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        return try spawnDetached(cli, ["tick", "--task", id, "--root", root.path], cwd: root, log: logURL)
    }
}

/// Starts a process that outlives its parent: a new session, stdin from /dev/null, stdout
/// and stderr appended to `log`, and none of the parent's other open files. The parent may
/// wait on the returned pid, but does not have to.
public func spawnDetached(_ executable: String, _ arguments: [String], cwd: URL, log: URL) throws -> pid_t {
    var actions: posix_spawn_file_actions_t?
    posix_spawn_file_actions_init(&actions)
    defer { posix_spawn_file_actions_destroy(&actions) }
    posix_spawn_file_actions_addopen(&actions, 0, "/dev/null", O_RDONLY, 0)
    posix_spawn_file_actions_addopen(&actions, 1, log.path, O_WRONLY | O_CREAT | O_APPEND, 0o644)
    posix_spawn_file_actions_adddup2(&actions, 1, 2)
    posix_spawn_file_actions_addchdir_np(&actions, cwd.path)

    var attributes: posix_spawnattr_t?
    posix_spawnattr_init(&attributes)
    defer { posix_spawnattr_destroy(&attributes) }
    posix_spawnattr_setflags(&attributes, Int16(POSIX_SPAWN_SETSID | POSIX_SPAWN_CLOEXEC_DEFAULT))

    let argv: [UnsafeMutablePointer<CChar>?] = ([executable] + arguments).map { strdup($0) } + [nil]
    defer { argv.forEach { free($0) } }
    var pid: pid_t = 0
    let code = posix_spawn(&pid, executable, &actions, &attributes, argv, environ)
    guard code == 0 else { throw CommandError(command: executable, output: String(cString: strerror(code))) }
    return pid
}
