import Foundation

/// Where the voice of the docs comes from. Presets ship in the repo with made-up examples.
/// A library is someone's own cases, kept under the ignored state/ folder.
public enum VoiceSource: Equatable, Hashable, Identifiable {
    case preset(String)
    case library(String)

    public var id: String { raw }

    public var raw: String {
        switch self {
        case .preset(let name): return "preset:\(name)"
        case .library(let name): return "library:\(name)"
        }
    }

    public init?(raw: String) {
        let parts = raw.split(separator: ":", maxSplits: 1).map(String.init)
        guard parts.count == 2 else { return nil }
        switch parts[0] {
        case "preset": self = .preset(parts[1])
        case "library": self = .library(parts[1])
        default: return nil
        }
    }
}

/// One choice on the setup's voice step.
public struct VoiceOption: Identifiable, Equatable {
    public let source: VoiceSource
    public let name: String
    public let summary: String
    /// Who is talking, in the voice itself. It replaces that section of the base guide.
    public let profile: String
    public let examples: URL
    public var id: String { source.raw }

    /// The opening paragraph of the first example's task doc, to show how a task will read.
    public var sample: String? {
        let fm = FileManager.default
        guard let first = (try? fm.contentsOfDirectory(at: examples, includingPropertiesForKeys: nil))?
            .filter(\.hasDirectoryPath).sorted(by: { $0.lastPathComponent < $1.lastPathComponent }).first,
            let text = try? String(contentsOf: first.appendingPathComponent("task.md"), encoding: .utf8),
            let doc = try? TaskDocument.parse(text) else { return nil }
        return MarkdownBlock.parse(doc.body).lazy.compactMap { block -> String? in
            if case .paragraph(let p) = block { return p }
            return nil
        }.first
    }
}

/// The voice the agents write in. Setup picks a source and a description, both kept in the
/// local database. `state/voice/` is built from them: the base style guide with the chosen
/// "who is talking", and the chosen examples. Every prompt is pointed at that folder.
public enum Voice {
    public static let defaultSource = VoiceSource.preset("data")

    public static func folder(root: URL) -> URL { root.appendingPathComponent("state/voice") }

    /// Presets from voice/presets, then libraries from state/voice-library.
    public static func options(root: URL) -> [VoiceOption] {
        func read(_ dir: URL, source: VoiceSource) -> VoiceOption? {
            let fm = FileManager.default
            let examples = dir.appendingPathComponent("examples")
            guard fm.fileExists(atPath: examples.path) else { return nil }
            var name = dir.lastPathComponent.capitalizedFirstLetter
            var summary = ""
            var body = ""
            if let text = try? String(contentsOf: dir.appendingPathComponent("profile.md"), encoding: .utf8) {
                (name, summary, body) = parseProfile(text, fallbackName: name)
            }
            return VoiceOption(source: source, name: name, summary: summary, profile: body, examples: examples)
        }
        let fm = FileManager.default
        func children(_ path: String) -> [URL] {
            ((try? fm.contentsOfDirectory(at: root.appendingPathComponent(path), includingPropertiesForKeys: nil)) ?? [])
                .filter(\.hasDirectoryPath).sorted { $0.lastPathComponent < $1.lastPathComponent }
        }
        let presets = children("voice/presets").compactMap { read($0, source: .preset($0.lastPathComponent)) }
        let libraries = children("state/voice-library").compactMap { read($0, source: .library($0.lastPathComponent)) }
        return presets + libraries
    }

    static func parseProfile(_ text: String, fallbackName: String) -> (name: String, summary: String, body: String) {
        guard text.hasPrefix("---\n"), let end = text.range(of: "\n---\n") else {
            return (fallbackName, "", text.trimmingCharacters(in: .whitespacesAndNewlines))
        }
        var name = fallbackName
        var summary = ""
        for line in text[text.index(text.startIndex, offsetBy: 4)..<end.lowerBound].split(separator: "\n") {
            let parts = line.split(separator: ":", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
            guard parts.count == 2 else { continue }
            if parts[0] == "name" { name = parts[1] }
            if parts[0] == "summary" { summary = parts[1] }
        }
        return (name, summary, String(text[end.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines))
    }

    /// The style guide for one choice: the base guide with its "Who is talking" section
    /// replaced by the choice's profile, and the person's own description after it.
    public static func styleGuide(base: String, option: VoiceOption?, description: String) -> String {
        var talking = option?.profile ?? ""
        let own = description.trimmingCharacters(in: .whitespacesAndNewlines)
        if !own.isEmpty {
            talking += (talking.isEmpty ? "" : "\n\n") + "In the team's own words, this is how the docs should sound:\n\n"
                + own.components(separatedBy: "\n").map { "> \($0)" }.joined(separator: "\n")
        }
        guard !talking.isEmpty, let start = base.range(of: "\n## Who is talking\n") else { return base }
        let rest = base[start.upperBound...]
        let next = rest.range(of: "\n## ").map { $0.lowerBound } ?? rest.endIndex
        return String(base[..<start.upperBound]) + "\n" + talking + "\n" + String(rest[next...])
    }

    /// Builds state/voice for a choice and remembers the choice in the database.
    public static func apply(source: VoiceSource, description: String, root: URL) throws {
        let option = options(root: root).first { $0.source == source }
        let base = try String(contentsOf: root.appendingPathComponent("voice/style-guide.md"), encoding: .utf8)
        let fm = FileManager.default
        let target = folder(root: root)
        let staging = target.deletingLastPathComponent().appendingPathComponent("voice.new")
        try? fm.removeItem(at: staging)
        try fm.createDirectory(at: staging, withIntermediateDirectories: true)
        try styleGuide(base: base, option: option, description: description)
            .write(to: staging.appendingPathComponent("style-guide.md"), atomically: true, encoding: .utf8)
        if let option {
            try fm.copyItem(at: option.examples, to: staging.appendingPathComponent("examples"))
        }
        try? fm.removeItem(at: target)
        try fm.moveItem(at: staging, to: target)

        let db = try ProjectDatabase.bootstrap(root: root)
        try db.setSetting("voice_source", source.raw)
        try db.setSetting("voice_description", description.isEmpty ? nil : description)
    }

    /// The voice folder, built from the default preset the first time it is needed.
    @discardableResult
    public static func prepare(root: URL) throws -> URL {
        let target = folder(root: root)
        if !FileManager.default.fileExists(atPath: target.appendingPathComponent("style-guide.md").path) {
            let settings = ProjectDatabase.settings(root: root)
            let source = settings["voice_source"].flatMap(VoiceSource.init(raw:)) ?? defaultSource
            try apply(source: source, description: settings["voice_description"] ?? "", root: root)
        }
        return target
    }

    public static func current(root: URL) -> (source: VoiceSource, description: String) {
        let settings = ProjectDatabase.settings(root: root)
        return (settings["voice_source"].flatMap(VoiceSource.init(raw:)) ?? defaultSource, settings["voice_description"] ?? "")
    }
}

extension String {
    var capitalizedFirstLetter: String { prefix(1).uppercased() + dropFirst() }
}
