import Foundation

public enum PrivilegedHelperClientError: Error, Equatable, Sendable { case unavailable, timedOut, denied, storageCorrupt, restoreUnconfirmed, normalCleanupNeeded, helperFailure }

/// App-side transport only; it cannot execute a process or manufacture helper
/// arguments. The daemon authenticates this process using its audit token.
public final class PrivilegedHelperClient: SleepControlClient, @unchecked Sendable {
    private let machServiceName: String
    private let requestTimeout: TimeInterval
    public init(machServiceName: String = "com.lidguard.privileged-helper", requestTimeout: TimeInterval = 10) {
        self.machServiceName = machServiceName
        self.requestTimeout = requestTimeout
    }

    public func snapshot() async throws -> SleepSnapshot { try await request { $0.snapshot(withReply: $1) } }
    public func beginAppOwnedSession(id: UUID, deadline: Date?) async throws -> SleepSnapshot { try await request { $0.beginAppOwnedSession(id as NSUUID, deadline: deadline as NSDate?, withReply: $1) } }
    public func restoreNormalSleepIfOwned(bySessionID id: UUID) async throws -> SleepSnapshot { try await request { $0.restoreAppOwnedSession(id as NSUUID, withReply: $1) } }
    /// Call only after an explicit emergency confirmation in the UI.
    public func emergencyRestoreNormalSleepAfterConfirmation() async throws -> SleepSnapshot { try await request { $0.emergencyRestoreNormalSleep(withReply: $1) } }
    public func prepareForRetirement() async throws -> SleepSnapshot { try await request { $0.prepareForRetirement(withReply: $1) } }

    private func request(_ operation: @escaping (LidGuardHelperXPCProtocol, @escaping (LGHelperReply) -> Void) -> Void) async throws -> SleepSnapshot {
        let connection = NSXPCConnection(machServiceName: machServiceName, options: .privileged)
        connection.remoteObjectInterface = NSXPCInterface(with: LidGuardHelperXPCProtocol.self)
        return try await withCheckedThrowingContinuation { continuation in
            let completion = XPCRequestCompletion(continuation: continuation, connection: connection)
            connection.interruptionHandler = { completion.finish(.failure(PrivilegedHelperClientError.unavailable)) }
            connection.invalidationHandler = { completion.finish(.failure(PrivilegedHelperClientError.unavailable)) }
            connection.resume()
            DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + requestTimeout) {
                completion.finish(.failure(PrivilegedHelperClientError.timedOut))
            }
            guard let proxy = connection.remoteObjectProxyWithErrorHandler({ _ in completion.finish(.failure(PrivilegedHelperClientError.unavailable)) }) as? LidGuardHelperXPCProtocol else {
                completion.finish(.failure(PrivilegedHelperClientError.unavailable)); return
            }
            operation(proxy) { reply in
                guard reply.errorCode == nil else { completion.finish(.failure(self.clientError(for: reply.errorCode!))); return }
                do {
                    let snapshot = try SleepSnapshot(state: reply.sleepDisabled ? .sleepDisabled : .normal, activeAppOwnedSessionID: reply.activeSessionID as UUID?)
                    completion.finish(.success(snapshot))
                } catch { completion.finish(.failure(error)) }
            }
        }
    }
    private func clientError(for code: String) -> PrivilegedHelperClientError {
        switch code {
        case "denied": .denied
        case "storageCorrupt": .storageCorrupt
        case "restoreUnconfirmed": .restoreUnconfirmed
        case "normalCleanupNeeded": .normalCleanupNeeded
        case "unavailable": .unavailable
        default: .helperFailure
        }
    }
}

private final class XPCRequestCompletion: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<SleepSnapshot, Error>?
    private let connection: NSXPCConnection
    init(continuation: CheckedContinuation<SleepSnapshot, Error>, connection: NSXPCConnection) {
        self.continuation = continuation
        self.connection = connection
    }
    func finish(_ result: Result<SleepSnapshot, Error>) {
        lock.lock()
        let pending = continuation
        continuation = nil
        lock.unlock()
        guard let pending else { return }
        connection.invalidate()
        pending.resume(with: result)
    }
}
