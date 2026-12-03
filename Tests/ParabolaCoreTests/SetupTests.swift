import XCTest
@testable import ParabolaCore

final class VoiceTests: XCTestCase {
    func root() throws -> URL {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("parabola-voice-\(UUID().uuidString)")
        try fm.createDirectory(at: root.appendingPathComponent("voice"), withIntermediateDirectories: true)
        try fm.copyItem(at: repoRoot.appendingPathComponent("voice/style-guide.md"), to: root.appendingPathComponent("voice/style-guide.md"))
        try fm.copyItem(at: repoRoot.appendingPathComponent("voice/presets"), to: root.appendingPathComponent("voice/presets"))
        addTeardownBlock { try? fm.removeItem(at: root) }
        return root
    }

    func testBothPresetsShipWithAProfileAndExamples() throws {
        let options = Voice.options(root: repoRoot).filter { if case .preset = $0.source { return true } else { return false } }
        XCTAssertEqual(Set(options.map(\.source)), [.preset("data"), .preset("backend")])
        for option in options {
            XCTAssertFalse(option.summary.isEmpty, option.name)
            XCTAssertFalse(option.profile.isEmpty, option.name)
            XCTAssertNotNil(option.sample, "\(option.name) has an example to preview")
        }
    }

    func testTheGuideTakesTheChosenProfileAndTheOwnDescription() throws {
        let base = "# Voice\n\n## Who is talking\n\nA colleague.\n\n## The order\n\n1. What.\n"
        let option = VoiceOption(source: .preset("x"), name: "X", summary: "", profile: "A backend engineer.", examples: URL(fileURLWithPath: "/tmp"))
        let guide = Voice.styleGuide(base: base, option: option, description: "Short.\nNo jargon.")
        XCTAssertTrue(guide.contains("## Who is talking\n\nA backend engineer."))
        XCTAssertTrue(guide.contains("> Short.\n> No jargon."))
        XCTAssertFalse(guide.contains("A colleague."), "the base paragraph is replaced")
        XCTAssertTrue(guide.contains("## The order\n\n1. What."), "the rest of the guide stays")
    }

    func testApplyingAVoiceBuildsTheFolderAndRemembersTheChoice() throws {
        let root = try root()
        try Voice.apply(source: .preset("backend"), description: "Write like a postmortem.", root: root)
        let folder = Voice.folder(root: root)
        let guide = try String(contentsOf: folder.appendingPathComponent("style-guide.md"), encoding: .utf8)
        XCTAssertTrue(guide.contains("> Write like a postmortem."))
        let examples = try FileManager.default.contentsOfDirectory(atPath: folder.appendingPathComponent("examples").path)
        XCTAssertFalse(examples.isEmpty)
        XCTAssertEqual(Voice.current(root: root).source, .preset("backend"))

        // Switching replaces the folder instead of mixing two voices.
        try Voice.apply(source: .preset("data"), description: "", root: root)
        XCTAssertEqual(Voice.current(root: root).description, "")
        let again = try String(contentsOf: folder.appendingPathComponent("style-guide.md"), encoding: .utf8)
        XCTAssertFalse(again.contains("postmortem"))
    }

    func testPrepareBuildsTheDefaultOnceAndKeepsItAfter() throws {
        let root = try root()
        try Voice.prepare(root: root)
        XCTAssertEqual(Voice.current(root: root).source, Voice.defaultSource)
        try "edited by hand".write(to: Voice.folder(root: root).appendingPathComponent("style-guide.md"), atomically: true, encoding: .utf8)
        try Voice.prepare(root: root)
        XCTAssertEqual(try String(contentsOf: Voice.folder(root: root).appendingPathComponent("style-guide.md"), encoding: .utf8), "edited by hand")
    }

    func testSourcesRoundTripThroughText() {
        XCTAssertEqual(VoiceSource(raw: "preset:data"), .preset("data"))
        XCTAssertEqual(VoiceSource(raw: "library:my-team"), .library("my-team"))
        XCTAssertNil(VoiceSource(raw: "nonsense"))
    }
}

final class SettingsTests: XCTestCase {
    func testSettingsOverRideWhereTheToolsAreAndTurnCodexOff() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("parabola-settings-\(UUID().uuidString)")
        try fm.createDirectory(at: root.appendingPathComponent("config"), withIntermediateDirectories: true)
        try fm.copyItem(at: repoRoot.appendingPathComponent("config/levels.yaml"), to: root.appendingPathComponent("config/levels.yaml"))
        addTeardownBlock { try? fm.removeItem(at: root) }

        XCTAssertTrue(try LevelsConfig.load(root: root).codexEnabled)
        let db = try ProjectDatabase.bootstrap(root: root)
        try db.setSetting("claude_bin", "/somewhere/claude")
        try db.setSetting("codex_enabled", "0")
        let config = try LevelsConfig.load(root: root)
        XCTAssertEqual(config.runtimes["claude"]?.bin, "/somewhere/claude")
        XCTAssertFalse(config.codexEnabled)
        XCTAssertFalse(config.codexMayImplement(level: 1, flags: [], selfContained: true), "no Codex, no Codex runs")
        try db.setSetting("codex_enabled", nil)
        XCTAssertTrue(try LevelsConfig.load(root: root).codexEnabled)
    }
}

final class AccountsTests: XCTestCase {
    func testVersionsCompareByNumberNotByText() {
        XCTAssertTrue(Accounts.isAtLeast("2.1.335", "2.1.280"))
        XCTAssertTrue(Accounts.isAtLeast("2.1.280", "2.1.280"))
        XCTAssertFalse(Accounts.isAtLeast("2.1.191", "2.1.280"))
        XCTAssertTrue(Accounts.isAtLeast("2.10.0", "2.9.9"))
        XCTAssertEqual(Accounts.version(in: "2.1.335 (Claude Code)"), "2.1.335")
        XCTAssertEqual(Accounts.version(in: "codex-cli 0.169.0-alpha.11.1"), "0.169.0")
    }

    func testSignInRunsTheToolsOwnLoginInTerminal() throws {
        XCTAssertEqual(Account.claude.signInCommand(bin: "/x/claude"), "\"/x/claude\" auth login")
        XCTAssertTrue(Account.github.signInCommand(bin: "/x/gh").contains("auth login --hostname github.com"))
        let script = try Accounts.terminalScript(title: "Sign in to Codex", command: "\"/x/codex\" login")
        XCTAssertEqual(script.pathExtension, "command")
        XCTAssertTrue(FileManager.default.isExecutableFile(atPath: script.path))
        XCTAssertTrue(try String(contentsOf: script, encoding: .utf8).contains("\"/x/codex\" login"))
    }

    func testOnlyClaudeIsRequired() {
        XCTAssertEqual(Account.allCases.filter(\.required), [.claude])
    }
}

final class AutomationTests: XCTestCase {
    func testThePlistRunsTheTickHourlyWithThisMachinesPaths() throws {
        let plist = Automation.plist(cli: "/Apps/Parabola.app/Contents/Resources/bin/parabola", root: URL(fileURLWithPath: "/Users/me/parabola"))
        // A plist that does not parse would be refused by launchd without a word, so read it back.
        let parsed = try XCTUnwrap(try PropertyListSerialization.propertyList(from: Data(plist.utf8), format: nil) as? [String: Any])
        XCTAssertEqual(parsed["Label"] as? String, "com.parabola.tick")
        XCTAssertEqual(parsed["ProgramArguments"] as? [String], ["/Apps/Parabola.app/Contents/Resources/bin/parabola", "tick", "--root", "/Users/me/parabola"])
        XCTAssertEqual((parsed["StartCalendarInterval"] as? [String: Int])?["Minute"], 0)
        XCTAssertEqual(parsed["RunAtLoad"] as? Bool, false)
    }
}
