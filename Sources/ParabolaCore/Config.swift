import Foundation
import Yams

/// A model and the effort it runs at.
public struct ModelSpec: Decodable, Equatable {
    public let model: String
    public let effort: String
}

public struct RiskFloor: Decodable, Equatable {
    public let flags: [String]
    public let minLevel: Int

    enum CodingKeys: String, CodingKey {
        case flags
        case minLevel = "min_level"
    }
}

public struct LevelSpec: Decodable, Equatable {
    public let name: String
    public let fits: String
    /// Levels 1 to 5 run as one agent.
    public let claude: ModelSpec?
    /// Levels 6 and 7 run as an orchestrator with workers.
    public let orchestrator: ModelSpec?
    public let workers: ModelSpec?
    public let verifier: ModelSpec?
    public let planFirst: Bool?
    public let planNeedsApproval: Bool?

    enum CodingKeys: String, CodingKey {
        case name, fits, claude, orchestrator, workers, verifier
        case planFirst = "plan_first"
        case planNeedsApproval = "plan_needs_approval"
    }
}

/// config/levels.yaml.
public struct LevelsConfig: Decodable, Equatable {
    public struct Limits: Decodable, Equatable {
        public let maxConcurrentRuns: Int
        public let maxAutoRunsPerDay: Int

        enum CodingKeys: String, CodingKey {
            case maxConcurrentRuns = "max_concurrent_runs"
            case maxAutoRunsPerDay = "max_auto_runs_per_day"
        }
    }

    public struct Runtime: Decodable, Equatable {
        public var bin: String
        public let model: String?
        public let effort: String?
    }

    public struct CodexRoles: Decodable, Equatable {
        public let productPassMinLevel: Int
        public let review: Bool
        public let implementWhenClaudeIsBusy: Bool

        enum CodingKeys: String, CodingKey {
            case productPassMinLevel = "product_pass_min_level"
            case review
            case implementWhenClaudeIsBusy = "implement_when_claude_is_busy"
        }
    }

    public let autoRunMaxLevel: Int
    public let codexMaxLevel: Int
    public let riskFloors: [RiskFloor]
    public let limits: Limits
    public var runtimes: [String: Runtime]
    /// False when setup found no Codex sign-in. Claude then reviews its own work in a fresh session.
    public var codexEnabled = true
    public let codexRoles: CodexRoles
    public let triage: ModelSpec
    private let levelsByKey: [String: LevelSpec]

    enum CodingKeys: String, CodingKey {
        case autoRunMaxLevel = "auto_run_max_level"
        case codexMaxLevel = "codex_max_level"
        case riskFloors = "risk_floors"
        case limits, runtimes, triage
        case codexRoles = "codex_roles"
        case levelsByKey = "levels"
    }

    public func level(_ number: Int) -> LevelSpec? { levelsByKey[String(number)] }
    public var levelNumbers: [Int] { levelsByKey.keys.compactMap(Int.init).sorted() }

    /// config/levels.yaml, with what setup found on this Mac laid over it: where the Claude
    /// and Codex CLIs are, and whether Codex is signed in at all.
    public static func load(root: URL) throws -> LevelsConfig {
        let text = try String(contentsOf: root.appendingPathComponent("config/levels.yaml"), encoding: .utf8)
        var config = try YAMLDecoder().decode(LevelsConfig.self, from: text)
        let settings = ProjectDatabase.settings(root: root)
        if let bin = settings["claude_bin"], !bin.isEmpty { config.runtimes["claude"]?.bin = bin }
        if let bin = settings["codex_bin"], !bin.isEmpty { config.runtimes["codex"]?.bin = bin }
        if settings["codex_enabled"] == "0" { config.codexEnabled = false }
        return config
    }

    /// The level after the risk floors. A flag can raise a level, never lower it.
    public func effectiveLevel(_ level: Int, flags: [String]) -> Int {
        riskFloors.reduce(level) { current, floor in
            floor.flags.contains(where: flags.contains) ? max(current, floor.minLevel) : current
        }
    }

    /// Whether a freshly triaged task starts without approval.
    public func autoRuns(level: Int, flags: [String]) -> Bool {
        effectiveLevel(level, flags: flags) <= autoRunMaxLevel
    }

    /// Whether Codex is allowed to implement this task at all.
    public func codexMayImplement(level: Int, flags: [String], selfContained: Bool) -> Bool {
        codexEnabled && selfContained && effectiveLevel(level, flags: flags) <= codexMaxLevel
    }
}
