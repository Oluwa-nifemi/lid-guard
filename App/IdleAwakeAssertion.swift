import Foundation
import IOKit.pwr_mgt

/// Process-owned, best-effort idle-awake aid. It does not and cannot bypass Lock Screen, FileVault, MDM, or lid password policy.
final class IdleAwakeAssertion: IdleAwakeControlling {
    private var assertionIDs: [IOPMAssertionID] = []
    var isEnabled: Bool { !assertionIDs.isEmpty }
    func begin(until: Date?) -> Bool {
        end()
        for type in [kIOPMAssertPreventUserIdleSystemSleep, kIOPMAssertPreventUserIdleDisplaySleep] {
            var id: IOPMAssertionID = 0
            let result = IOPMAssertionCreateWithName(type as CFString, IOPMAssertionLevel(kIOPMAssertionLevelOn), "LidGuard session" as CFString, &id)
            if result == kIOReturnSuccess { assertionIDs.append(id) }
        }
        return !assertionIDs.isEmpty
    }
    func end() { assertionIDs.forEach { _ = IOPMAssertionRelease($0) }; assertionIDs.removeAll() }
    deinit { end() }
}
