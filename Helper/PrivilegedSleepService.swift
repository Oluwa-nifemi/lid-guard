import Foundation

public struct HelperSleepSnapshot: Equatable, Sendable { public let sleepDisabled: Bool; public let activeAppOwnedSessionID: UUID? }

/// Serialized state machine. A record is committed before an enable attempt and
/// remains committed until a postcondition proves normal sleep.
public final class PrivilegedSleepService: @unchecked Sendable {
    private let adapter: any PMSetAdapting; private let store: any HelperSessionRecordStoring
    private let activeConsoleUserUID: @Sendable () -> uid_t?; private let lock = NSLock()
    private let now: @Sendable () -> Date
    private let expiryRetryInterval: TimeInterval
    private let expiryQueue = DispatchQueue(label: "com.lidguard.helper.expiry")
    private var expiryTimer: DispatchSourceTimer?
    private var isQuiescing = false
    public init(adapter: any PMSetAdapting, store: any HelperSessionRecordStoring, activeConsoleUserUID: @escaping @Sendable () -> uid_t? = { nil }, now: @escaping @Sendable () -> Date = Date.init, expiryRetryInterval: TimeInterval = 30) { self.adapter = adapter; self.store = store; self.activeConsoleUserUID = activeConsoleUserUID; self.now = now; self.expiryRetryInterval = max(0.05, expiryRetryInterval) }

    public func startExpiryMonitoring() { locked { armExpiryMonitoring() } }
    public func snapshot(callerUID: uid_t) throws -> HelperSleepSnapshot { try locked { try reconcileExpiredDeadline(); return try reconcileSnapshot(callerUID: callerUID) } }
    public func beginAppOwnedSession(id: UUID, deadline: Date? = nil, callerUID: uid_t) throws -> HelperSleepSnapshot { try locked {
        guard !isQuiescing else { throw HelperOperationError.helperRetiring }
        guard activeConsoleUserUID() == callerUID else { throw HelperOperationError.callerNotAllowed }
        if let deadline { guard deadline.timeIntervalSinceReferenceDate.isFinite, deadline > now() else { throw HelperOperationError.invalidDeadline } }
        try reconcileExpiredDeadline()
        let current = try reconcileSnapshot(callerUID: callerUID); guard !current.sleepDisabled else { return current }
        // Persist first: a crash before mutation is reconciled as normal later.
        try store.save(HelperSessionRecord(id: id, ownerUID: callerUID, deadline: deadline))
        scheduleExpiryTimer()
        do { try adapter.setSleepDisabled(true); guard try adapter.isSleepDisabled() else { throw HelperOperationError.transactionIndeterminate }; return HelperSleepSnapshot(sleepDisabled: true, activeAppOwnedSessionID: id) }
        catch { throw rollbackBeginResult() }
    } }
    public func restoreAppOwnedSession(id: UUID, callerUID: uid_t) throws -> HelperSleepSnapshot { try locked {
        let disabled = try adapter.isSleepDisabled()
        guard disabled else {
            if let record = try store.load(), record.id == id, record.ownerUID == callerUID { try store.clear(); scheduleExpiryTimer() }
            return HelperSleepSnapshot(sleepDisabled: false, activeAppOwnedSessionID: nil)
        }
        guard let record = try store.load(), record.id == id, record.ownerUID == callerUID else { throw HelperOperationError.ownershipMismatch }
        let result = try restoreAndConfirm(); scheduleExpiryTimer(); return result
    } }
    /// Explicit emergency operation. Policy permits only the active console user;
    /// it never crosses macOS-user ownership.
    public func emergencyRestoreNormalSleep(callerUID: uid_t) throws -> HelperSleepSnapshot { try locked {
        guard activeConsoleUserUID() == callerUID else { throw HelperOperationError.callerNotAllowed }
        if let record = try store.load(), record.ownerUID != callerUID { throw HelperOperationError.callerNotAllowed }
        let result = try restoreAndConfirm(); scheduleExpiryTimer(); return result
    } }
    /// Once called, this daemon accepts no more begins. A failed restore leaves
    /// it quiesced with its durable record intact, so it remains the restorer.
    public func prepareForRetirement(callerUID: uid_t) throws -> HelperSleepSnapshot { try locked {
        guard activeConsoleUserUID() == callerUID else { throw HelperOperationError.callerNotAllowed }
        isQuiescing = true
        let disabled = try adapter.isSleepDisabled()
        guard disabled else {
            if let record = try store.load(), record.ownerUID == callerUID { try store.clear(); scheduleExpiryTimer() }
            return HelperSleepSnapshot(sleepDisabled: false, activeAppOwnedSessionID: nil)
        }
        guard let record = try store.load(), record.ownerUID == callerUID else { throw HelperOperationError.ownershipMismatch }
        let result = try restoreAndConfirm(); scheduleExpiryTimer(); return result
    } }
    private func confirmRestoreAndClear() throws -> HelperSleepSnapshot {
        do { guard try !adapter.isSleepDisabled() else { throw HelperOperationError.restoreNotConfirmed } } catch { throw HelperOperationError.restoreNotConfirmed }
        // A clear failure leaves harmless stale authority; next normal snapshot
        // reconciles it. Never synthesize normal before the read-back above.
        do { try store.clear() }
        catch { throw HelperOperationError.normalStateCleanupFailed }
        return HelperSleepSnapshot(sleepDisabled: false, activeAppOwnedSessionID: nil)
    }
    private func restoreAndConfirm() throws -> HelperSleepSnapshot {
        do { try adapter.setSleepDisabled(false) }
        catch { throw HelperOperationError.restoreNotConfirmed }
        return try confirmRestoreAndClear()
    }
    /// A known-normal cleanup failure remains recoverable but is not an unknown
    /// power state. `transactionIndeterminate` is reserved for unproved state.
    private func rollbackBeginResult() -> HelperOperationError {
        do {
            if try adapter.isSleepDisabled() {
                try adapter.setSleepDisabled(false)
                guard try !adapter.isSleepDisabled() else { return .transactionIndeterminate }
            }
            do { try store.clear(); scheduleExpiryTimer() }
            catch { return .normalStateCleanupFailed }
            return .enableNotConfirmed
        } catch { return .transactionIndeterminate }
    }
    private func reconcileSnapshot(callerUID: uid_t) throws -> HelperSleepSnapshot {
        let disabled = try adapter.isSleepDisabled(); let record = try store.load()
        guard disabled else { if record != nil { try store.clear(); scheduleExpiryTimer() }; return HelperSleepSnapshot(sleepDisabled: false, activeAppOwnedSessionID: nil) }
        // Other signed users learn only the global state, never owner UUID.
        return HelperSleepSnapshot(sleepDisabled: true, activeAppOwnedSessionID: record?.ownerUID == callerUID ? record?.id : nil)
    }
    /// Deadline restoration belongs to the root helper, not the UI process. A
    /// failed restore deliberately retains the record and retries shortly.
    private func reconcileExpiredDeadline() throws {
        guard let record = try store.load(), let deadline = record.deadline else { scheduleExpiryTimer(); return }
        guard deadline <= now() else { scheduleExpiryTimer(); return }
        let disabled = try adapter.isSleepDisabled()
        if disabled { _ = try restoreAndConfirm() }
        else { try store.clear() }
        scheduleExpiryTimer()
    }
    private func armExpiryMonitoring() {
        do { try reconcileExpiredDeadline() }
        catch { scheduleExpiryTimer(retryAfter: expiryRetryInterval) }
    }
    private func scheduleExpiryTimer(retryAfter: TimeInterval? = nil) {
        expiryTimer?.cancel(); expiryTimer = nil
        guard let deadline = try? store.load()?.deadline else { return }
        let delay = retryAfter ?? max(0, deadline.timeIntervalSince(now()))
        let timer = DispatchSource.makeTimerSource(queue: expiryQueue)
        timer.schedule(deadline: .now() + delay)
        timer.setEventHandler { [weak self] in
            guard let self else { return }
            self.locked { self.armExpiryMonitoring() }
        }
        expiryTimer = timer
        timer.resume()
    }
    private func locked<T>(_ body: () throws -> T) rethrows -> T { lock.lock(); defer { lock.unlock() }; return try body() }
}
