import Foundation

public enum SessionActivity: Equatable, Sendable {
    case inactive
    case activeAppOwned(LidSession)
    /// A helper says another app-owned session is active, but this process has no matching record.
    case activeUntrackedAppOwned(UUID)
    case activeExternal
}

public enum RecoveryAction: Equatable, Sendable {
    case none
    /// The helper must atomically verify this exact session ID before restoring normal sleep.
    case restoreNormalSleepIfOwned(bySessionID: UUID)
    case clearPersistedSession
}

public struct RecoveryDecision: Equatable, Sendable {
    public let activity: SessionActivity
    public let action: RecoveryAction

    public init(activity: SessionActivity, action: RecoveryAction) {
        self.activity = activity
        self.action = action
    }
}

/// Pure policy for startup, relaunch, and reboot recovery. It never changes sleep settings itself.
public enum SessionRecoveryPolicy {
    public static func decide(session: LidSession?, snapshot: SleepSnapshot, now: Date) -> RecoveryDecision {
        guard let session else {
            return observedActivity(snapshot: snapshot, action: .none)
        }

        if session.isExpired(at: now) {
            guard snapshot.state == .sleepDisabled, snapshot.activeAppOwnedSessionID == session.id else {
                return observedActivity(snapshot: snapshot, action: .clearPersistedSession)
            }
            return RecoveryDecision(activity: .inactive, action: .restoreNormalSleepIfOwned(bySessionID: session.id))
        }

        guard snapshot.state == .sleepDisabled, snapshot.activeAppOwnedSessionID == session.id else {
            return observedActivity(snapshot: snapshot, action: .clearPersistedSession)
        }
        return RecoveryDecision(activity: .activeAppOwned(session), action: .none)
    }

    private static func observedActivity(snapshot: SleepSnapshot, action: RecoveryAction) -> RecoveryDecision {
        guard snapshot.state == .sleepDisabled else {
            return RecoveryDecision(activity: .inactive, action: action)
        }
        if let id = snapshot.activeAppOwnedSessionID {
            return RecoveryDecision(activity: .activeUntrackedAppOwned(id), action: action)
        }
        return RecoveryDecision(activity: .activeExternal, action: action)
    }
}
