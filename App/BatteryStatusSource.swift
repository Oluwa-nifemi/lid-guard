import Foundation
import IOKit.ps

/// Small read-only boundary for the Mac's current battery capacity. `nil` means no
/// internal battery or no usable current capacity; it never infers AC/disconnection.
protocol BatteryStatusProviding: AnyObject {
    func currentBatteryPercent() -> Int?
}

final class MacBatteryStatusSource: BatteryStatusProviding {
    func currentBatteryPercent() -> Int? {
        guard let blob = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let sources = IOPSCopyPowerSourcesList(blob)?.takeRetainedValue() as? [CFTypeRef] else { return nil }
        for source in sources {
            guard let description = IOPSGetPowerSourceDescription(blob, source)?.takeUnretainedValue() as? [String: Any],
                  (description[kIOPSTransportTypeKey] as? String) == kIOPSInternalType,
                  let capacity = description[kIOPSCurrentCapacityKey] as? Int else { continue }
            return min(100, max(0, capacity))
        }
        return nil
    }
}

final class UnavailableBatteryStatusSource: BatteryStatusProviding {
    func currentBatteryPercent() -> Int? { nil }
}
