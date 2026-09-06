import Foundation
import Security
public enum HelperAuthorizationError: Error, Equatable, Sendable { case invalidTeamID, invalidRequirement }

/// NSXPCListener's public macOS 13 API validates a connecting process against
/// this requirement using XPC's kernel-supplied audit credentials.  It is safer
/// and more portable than reaching for NSXPC private audit-token properties.
public enum HelperClientRequirement {
    public static func makeClientCodeRequirement(teamID: String?) throws -> String {
        guard let teamID, teamID.range(of: #"^[A-Z0-9]{10}$"#, options: .regularExpression) != nil else { throw HelperAuthorizationError.invalidTeamID }
        let requirement = "anchor apple generic and identifier \"com.lidguard.app\" and certificate leaf[subject.OU] = \"\(teamID)\""
        var parsed: SecRequirement?
        guard SecRequirementCreateWithString(requirement as CFString, [], &parsed) == errSecSuccess else { throw HelperAuthorizationError.invalidRequirement }
        return requirement
    }
}

/// Development builds with CODE_SIGNING_ALLOWED=NO have no stable designated
/// requirement, so they cannot authenticate to the installed daemon. This is
/// intentional: use fake/in-process tests until a signed development app is
/// available. There is no unsigned bypass in the daemon.
