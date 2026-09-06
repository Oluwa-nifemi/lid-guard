import Foundation

/// Boundary implemented later by the authenticated privileged helper client.
/// Domain tests inject a fake; this package contains no pmset invocation.
public protocol SleepControlClient: Sendable {
    func snapshot() async throws -> SleepSnapshot
    func beginAppOwnedSession(id: UUID, deadline: Date?) async throws -> SleepSnapshot
    func restoreNormalSleepIfOwned(bySessionID id: UUID) async throws -> SleepSnapshot
    func emergencyRestoreNormalSleepAfterConfirmation() async throws -> SleepSnapshot
}

public actor FakeSleepControlClient: SleepControlClient {
    public private(set) var current: SleepSnapshot
    public private(set) var restoredIDs: [UUID] = []

    public init(snapshot: SleepSnapshot = .normal) { current = snapshot }
    public func snapshot() async throws -> SleepSnapshot { current }
    public func beginAppOwnedSession(id: UUID, deadline: Date? = nil) async throws -> SleepSnapshot {
        current = try! SleepSnapshot(state: .sleepDisabled, activeAppOwnedSessionID: id)
        return current
    }
    public func restoreNormalSleepIfOwned(bySessionID id: UUID) async throws -> SleepSnapshot {
        guard current.activeAppOwnedSessionID == id else { return current }
        restoredIDs.append(id)
        current = .normal
        return current
    }
    public func emergencyRestoreNormalSleepAfterConfirmation() async throws -> SleepSnapshot {
        current = .normal
        return current
    }
}
