import Foundation

public struct BatteryCutoff: Codable, Equatable, Sendable {
    public static let `default` = try! BatteryCutoff(percent: 10)
    public let percent: Int

    public init(percent: Int) throws {
        guard (1...100).contains(percent) else { throw BatteryCutoffError.outOfRange }
        self.percent = percent
    }

    public func shouldEnd(session: LidSession?, batteryPercent: Int?) -> Bool {
        guard session != nil, let batteryPercent else { return false }
        return batteryPercent <= percent
    }
}

public enum BatteryCutoffError: Error, Equatable, Sendable { case outOfRange }
