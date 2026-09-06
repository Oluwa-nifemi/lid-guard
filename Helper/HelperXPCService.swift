import Foundation
import OSLog

final class HelperXPCService: NSObject, LidGuardHelperXPCProtocol {
    private let service: PrivilegedSleepService
    private let callerUID: uid_t
    init(service: PrivilegedSleepService, callerUID: uid_t) { self.service = service; self.callerUID = callerUID }

    func snapshot(withReply reply: @escaping (LGHelperReply) -> Void) {
        reply(result("snapshot") { try service.snapshot(callerUID: callerUID) })
    }
    func beginAppOwnedSession(_ sessionID: NSUUID, deadline: NSDate?, withReply reply: @escaping (LGHelperReply) -> Void) {
        reply(result("begin") { try service.beginAppOwnedSession(id: sessionID as UUID, deadline: deadline as Date?, callerUID: callerUID) })
    }
    func restoreAppOwnedSession(_ sessionID: NSUUID, withReply reply: @escaping (LGHelperReply) -> Void) {
        reply(result("restore-owned") { try service.restoreAppOwnedSession(id: sessionID as UUID, callerUID: callerUID) })
    }
    func emergencyRestoreNormalSleep(withReply reply: @escaping (LGHelperReply) -> Void) {
        reply(result("emergency-restore") { try service.emergencyRestoreNormalSleep(callerUID: callerUID) })
    }
    func prepareForRetirement(withReply reply: @escaping (LGHelperReply) -> Void) {
        reply(result("prepare-retirement") { try service.prepareForRetirement(callerUID: callerUID) })
    }

    private func result(_ operationName: String, _ operation: () throws -> HelperSleepSnapshot) -> LGHelperReply {
        do {
            let snapshot = try operation()
            return LGHelperReply(sleepDisabled: snapshot.sleepDisabled, activeSessionID: snapshot.activeAppOwnedSessionID.map { NSUUID(uuidString: $0.uuidString)! })
        } catch {
            let code = closedErrorCode(error)
            Logger(subsystem: "com.lidguard.helper", category: "xpc").error("Helper operation=\(operationName, privacy: .public) failed category=\(code, privacy: .public) caller=\(self.callerUID, privacy: .public)")
            // Closed categories are actionable without leaking paths, command
            // output, signing material, ownership IDs, or other user data.
            return LGHelperReply(sleepDisabled: false, errorCode: code)
        }
    }
    private func closedErrorCode(_ error: Error) -> String {
        switch error as? HelperOperationError {
        case .callerNotAllowed?, .ownershipMismatch?, .helperRetiring?: "denied"
        case .corruptedOwnershipRecord?: "storageCorrupt"
        case .restoreNotConfirmed?, .transactionIndeterminate?: "restoreUnconfirmed"
        case .normalStateCleanupFailed?: "normalCleanupNeeded"
        default: "unavailable"
        }
    }
}

final class HelperXPCListenerDelegate: NSObject, NSXPCListenerDelegate {
    private let service: PrivilegedSleepService
    init(service: PrivilegedSleepService) { self.service = service }

    func listener(_ listener: NSXPCListener, shouldAcceptNewConnection connection: NSXPCConnection) -> Bool {
        connection.exportedInterface = NSXPCInterface(with: LidGuardHelperXPCProtocol.self)
        connection.exportedObject = HelperXPCService(service: service, callerUID: connection.effectiveUserIdentifier)
        connection.resume()
        return true
    }
}
