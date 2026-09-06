import Foundation
import SystemConfiguration
import OSLog
import Darwin

@main
struct LidGuardPrivilegedHelperMain {
    static func main() {
        let service = PrivilegedSleepService(adapter: PMSetAdapter(), store: FileHelperSessionRecordStore(), activeConsoleUserUID: ConsoleUserProvider.currentUID)
        service.startExpiryMonitoring()
        // This is baked into the signed helper's generated Info.plist from the
        // app's DEVELOPMENT_TEAM. Missing/unsigned Debug configuration exits;
        // there is intentionally no environment-variable or unsigned bypass.
        guard let requirement = try? HelperClientRequirement.makeClientCodeRequirement(teamID: Bundle.main.object(forInfoDictionaryKey: "LidGuardClientTeamID") as? String) else {
            Logger(subsystem: "com.lidguard.helper", category: "startup").error("Signing metadata is unavailable; helper not started")
            exit(EXIT_FAILURE)
        }
        let delegate = HelperXPCListenerDelegate(service: service)
        let listener = NSXPCListener(machServiceName: "com.lidguard.privileged-helper")
        listener.setConnectionCodeSigningRequirement(requirement)
        listener.delegate = delegate
        listener.resume()
        RunLoop.current.run()
    }
}

enum ConsoleUserProvider {
    static func currentUID() -> uid_t? {
        var uid: uid_t = 0; var gid: gid_t = 0
        guard let name = SCDynamicStoreCopyConsoleUser(nil, &uid, &gid) as String?, !name.isEmpty, name != "loginwindow", uid != 0 else { return nil }
        return uid
    }
}
