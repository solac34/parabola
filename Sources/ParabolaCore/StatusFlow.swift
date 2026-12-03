import Foundation

/// Every status a task can be in. The meaning of each is in spec/status-flow.md.
public enum TaskStatus: String, CaseIterable, Equatable {
    case inbox
    case triaging
    case needsInput = "needs_input"
    case triaged
    case ready
    case running
    case inReview = "in_review"
    case done
    case failed
    case cancelled

    /// Closed tasks never move again.
    public var isOpen: Bool { self != .done && self != .cancelled }
}

/// Who is asking for a move. The app acts for the user, the runner for the automation.
public enum Actor: String, Equatable {
    case app
    case runner
}

public struct StatusFlowError: Error, CustomStringConvertible, Equatable {
    public let from: TaskStatus
    public let to: TaskStatus
    public let actor: Actor

    public var description: String {
        "the \(actor.rawValue) may not move a task from \(from.rawValue) to \(to.rawValue)"
    }
}

/// The only moves allowed, one line per row of the table in spec/status-flow.md.
/// The app and the runner both go through here, so neither can put a task into
/// a state the other does not expect.
public enum StatusFlow {
    private static let moves: [(TaskStatus, TaskStatus, Actor)] = [
        (.inbox, .triaging, .runner),
        (.triaging, .needsInput, .runner),
        (.triaging, .triaged, .runner),
        (.triaging, .ready, .runner),
        (.triaging, .failed, .runner),
        (.needsInput, .inbox, .app),
        (.triaged, .ready, .app),
        (.triaged, .inbox, .app),
        (.ready, .running, .runner),
        (.running, .triaged, .runner),
        (.running, .needsInput, .runner),
        (.running, .inReview, .runner),
        (.running, .failed, .runner),
        (.inReview, .done, .runner),
        (.inReview, .ready, .app),
        (.failed, .ready, .app),
    ]

    public static func canMove(from: TaskStatus, to: TaskStatus, by actor: Actor) -> Bool {
        if to == .cancelled { return actor == .app && from.isOpen }
        return moves.contains { $0.0 == from && $0.1 == to && $0.2 == actor }
    }

    /// Moves the task and stamps `updated`, or throws without touching it.
    public static func move(_ front: inout TaskFrontmatter, to: TaskStatus, by actor: Actor, now: Date = Date()) throws {
        guard canMove(from: front.status, to: to, by: actor) else {
            throw StatusFlowError(from: front.status, to: to, actor: actor)
        }
        front.status = to
        front.updated = Timestamp.string(now)
    }

    /// What the actor can do with a task in this status. The app uses it to decide which buttons to show.
    public static func nextStatuses(from: TaskStatus, by actor: Actor) -> [TaskStatus] {
        TaskStatus.allCases.filter { canMove(from: from, to: $0, by: actor) }
    }
}

/// Timestamps in task files are UTC, ISO 8601, to the second.
public enum Timestamp {
    public static func string(_ date: Date) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        formatter.timeZone = TimeZone(identifier: "UTC")
        return formatter.string(from: date)
    }
}
