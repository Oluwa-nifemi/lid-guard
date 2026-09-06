import Foundation

public enum HelperOperationError: Error, Equatable, Sendable {
    case commandFailed(Int32)
    case unreadableSleepDisabledState
    case ownershipMismatch
    case callerNotAllowed
    case helperRetiring
    case enableNotConfirmed
    case normalStateCleanupFailed
    case transactionIndeterminate
    case restoreNotConfirmed
    case corruptedOwnershipRecord
    case invalidDeadline
}

/// Closed capability list for the only subprocess boundary.
public enum PMSetCommand: Equatable, Sendable {
    case readEffectiveSettings
    case disableSleep
    case restoreNormalSleep

    /// Immutable executable/argument mapping. It is intentionally visible to
    /// tests, but callers still pass only this closed enum to the executor.
    var invocation: (executable: String, arguments: [String]) {
        switch self {
        case .readEffectiveSettings: ("/usr/bin/pmset", ["-g"])
        // `-a` makes the intended global scope explicit. This exact target-OS
        // contract remains a manual-release gate; tests never execute it.
        case .disableSleep: ("/usr/bin/pmset", ["-a", "disablesleep", "1"])
        case .restoreNormalSleep: ("/usr/bin/pmset", ["-a", "disablesleep", "0"])
        }
    }
}

public protocol PMSetCommandExecuting: Sendable { func run(_ command: PMSetCommand) throws -> String }

public struct ProcessPMSetExecutor: PMSetCommandExecuting {
    public init() {}
    public func run(_ command: PMSetCommand) throws -> String {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: command.invocation.executable)
        process.arguments = command.invocation.arguments
        let output = Pipe()
        process.standardOutput = output
        process.standardError = Pipe()
        try process.run()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { throw HelperOperationError.commandFailed(process.terminationStatus) }
        return String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
    }
}

public protocol PMSetAdapting: Sendable {
    func isSleepDisabled() throws -> Bool
    func setSleepDisabled(_ disabled: Bool) throws
}

public struct PMSetAdapter: PMSetAdapting {
    private let executor: any PMSetCommandExecuting
    public init(executor: any PMSetCommandExecuting = ProcessPMSetExecutor()) { self.executor = executor }
    public func isSleepDisabled() throws -> Bool {
        try SleepDisabledParser.parse(executor.run(.readEffectiveSettings))
    }
    public func setSleepDisabled(_ disabled: Bool) throws {
        _ = try executor.run(disabled ? .disableSleep : .restoreNormalSleep)
    }
}

public enum SleepDisabledParser {
    /// Effective `pmset -g` state must be unambiguous; never select a profile
    /// by accepting the first value from `-g custom`.
    public static func parse(_ output: String) throws -> Bool {
        let pattern = #"(?mi)^\s*SleepDisabled\s+(0|1)\s*$"#
        let matches = try NSRegularExpression(pattern: pattern).matches(in: output, range: NSRange(output.startIndex..., in: output))
        guard matches.count == 1, let range = Range(matches[0].range(at: 1), in: output) else {
            throw HelperOperationError.unreadableSleepDisabledState
        }
        return output[range] == "1"
    }
}
