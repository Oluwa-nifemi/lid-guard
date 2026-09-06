import Foundation
import ServiceManagement

public enum PrivilegedHelperRegistrationStatus: Equatable, Sendable { case notRegistered, enabled, requiresApproval, notFound }

@MainActor
public final class PrivilegedHelperRegistration {
    public static let daemonPlistName = "com.lidguard.privileged-helper.plist"
    private let service = SMAppService.daemon(plistName: daemonPlistName)
    public init() {}
    public var status: PrivilegedHelperRegistrationStatus {
        switch service.status {
        case .notRegistered: .notRegistered
        case .enabled: .enabled
        case .requiresApproval: .requiresApproval
        case .notFound: .notFound
        @unknown default: .notFound
        }
    }
    /// Only UI code should call this after a deliberate user action. No build or
    /// test invokes registration.
    public func register() throws { try service.register() }
    /// Retirement begins in the helper so no later app instance can start a
    /// session between normal-state proof and daemon unregistration.
    public func prepareAndUnregisterHelper(using client: PrivilegedHelperClient) async throws {
        let snapshot = try await client.prepareForRetirement()
        guard snapshot.state == .normal else { throw PrivilegedHelperClientError.helperFailure }
        try await service.unregister()
    }
    public func openSystemSettings() { SMAppService.openSystemSettingsLoginItems() }
}
