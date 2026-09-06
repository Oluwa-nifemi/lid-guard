import Foundation
import ServiceManagement

protocol LaunchAtLoginControlling: AnyObject {
    func setEnabled(_ enabled: Bool) throws
}

final class ServiceManagementLaunchAtLoginController: LaunchAtLoginControlling {
    func setEnabled(_ enabled: Bool) throws {
        if enabled { try SMAppService.mainApp.register() }
        else { try SMAppService.mainApp.unregister() }
    }
}

final class FakeLaunchAtLoginController: LaunchAtLoginControlling {
    var error: Error?
    private(set) var requested: [Bool] = []
    func setEnabled(_ enabled: Bool) throws { requested.append(enabled); if let error { throw error } }
}
