import Foundation

public enum SessionDuration: Codable, Equatable, Sendable {
    case fifteenMinutes
    case thirtyMinutes
    case oneHour
    case twoHours
    case custom(seconds: TimeInterval)
    case until(Date)
    case indefinite

    public func expiry(startingAt start: Date) throws -> Date? {
        switch self {
        case .fifteenMinutes: return start.addingTimeInterval(15 * 60)
        case .thirtyMinutes: return start.addingTimeInterval(30 * 60)
        case .oneHour: return start.addingTimeInterval(60 * 60)
        case .twoHours: return start.addingTimeInterval(2 * 60 * 60)
        case let .custom(seconds):
            guard seconds > 0 else { throw SessionDurationError.nonPositiveCustomDuration }
            return start.addingTimeInterval(seconds)
        case let .until(date):
            guard date > start else { throw SessionDurationError.untilDateIsNotFuture }
            return date
        case .indefinite: return nil
        }
    }
}

public enum SessionDurationError: Error, Equatable, Sendable {
    case nonPositiveCustomDuration
    case untilDateIsNotFuture
}

public enum SleepState: String, Codable, Equatable, Sendable {
    case normal
    case sleepDisabled
}

public struct SleepSnapshot: Codable, Equatable, Sendable {
    public let state: SleepState
    /// Durable identity supplied by the helper. `nil` means normal sleep or an
    /// externally-disabled state; it is never inferred from a persisted record.
    public let activeAppOwnedSessionID: UUID?

    public init(state: SleepState, activeAppOwnedSessionID: UUID? = nil) throws {
        guard state == .sleepDisabled || activeAppOwnedSessionID == nil else {
            throw SleepSnapshotError.normalSleepCannotHaveActiveSession
        }
        self.state = state
        self.activeAppOwnedSessionID = activeAppOwnedSessionID
    }

    public static let normal = try! SleepSnapshot(state: .normal)

    private enum CodingKeys: String, CodingKey { case state, activeAppOwnedSessionID }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(
            state: container.decode(SleepState.self, forKey: .state),
            activeAppOwnedSessionID: container.decodeIfPresent(UUID.self, forKey: .activeAppOwnedSessionID)
        )
    }
}

public enum SleepSnapshotError: Error, Equatable, Sendable {
    case normalSleepCannotHaveActiveSession
}

public struct LidSession: Codable, Equatable, Sendable, Identifiable {
    public let id: UUID
    public let startedAt: Date
    public let expiresAt: Date?
    public let duration: SessionDuration
    /// This is a non-sensitive request for a process-owned idle assertion, never a
    /// record of a password or a system lock-policy setting.
    public let idleAwakeRequested: Bool

    /// Persisted sessions are always app-owned. External state never has a session record.
    public init(id: UUID = UUID(), startedAt: Date, duration: SessionDuration, idleAwakeRequested: Bool = false) throws {
        self.id = id
        self.startedAt = startedAt
        self.duration = duration
        self.expiresAt = try duration.expiry(startingAt: startedAt)
        self.idleAwakeRequested = idleAwakeRequested
    }

    public var isIndefinite: Bool { expiresAt == nil }
    public func isExpired(at date: Date) -> Bool { expiresAt.map { $0 <= date } ?? false }

    private enum CodingKeys: String, CodingKey { case id, startedAt, expiresAt, duration, idleAwakeRequested }

    /// Recovery data is untrusted until its derived expiry agrees with the selected duration.
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let id = try container.decode(UUID.self, forKey: .id)
        let startedAt = try container.decode(Date.self, forKey: .startedAt)
        let duration = try container.decode(SessionDuration.self, forKey: .duration)
        let storedExpiry = try container.decodeIfPresent(Date.self, forKey: .expiresAt)
        // Earlier v1 records predate the non-sensitive awake request; they mean false.
        let idleAwakeRequested = try container.decodeIfPresent(Bool.self, forKey: .idleAwakeRequested) ?? false
        let validated = try LidSession(id: id, startedAt: startedAt, duration: duration, idleAwakeRequested: idleAwakeRequested)
        guard storedExpiry == validated.expiresAt else { throw LidSessionError.inconsistentExpiry }
        self = validated
    }
}

public enum LidSessionError: Error, Equatable, Sendable {
    case inconsistentExpiry
}
