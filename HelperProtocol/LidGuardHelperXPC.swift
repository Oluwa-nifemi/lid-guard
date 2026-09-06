import Foundation

/// The complete privileged surface.  Deliberately no command, argument, path,
/// or arbitrary setting is accepted from the app process.
@objc public protocol LidGuardHelperXPCProtocol {
    func snapshot(withReply reply: @escaping (LGHelperReply) -> Void)
    func beginAppOwnedSession(_ sessionID: NSUUID, deadline: NSDate?, withReply reply: @escaping (LGHelperReply) -> Void)
    func restoreAppOwnedSession(_ sessionID: NSUUID, withReply reply: @escaping (LGHelperReply) -> Void)
    /// Emergency action. The UI must obtain explicit user confirmation before calling it.
    func emergencyRestoreNormalSleep(withReply reply: @escaping (LGHelperReply) -> Void)
    /// Quiesces the daemon, restores only the caller's owned session, and
    /// returns normal state only when it is safe for the app to unregister.
    func prepareForRetirement(withReply reply: @escaping (LGHelperReply) -> Void)
}

/// Objective-C/XPC-safe result object.  The string state is closed by the
/// service; clients cannot construct a command from it.
@objc(LGHelperReply) public final class LGHelperReply: NSObject, NSSecureCoding {
    public static var supportsSecureCoding: Bool { true }
    public let sleepDisabled: Bool
    public let activeSessionID: NSUUID?
    public let errorCode: String?

    public init(sleepDisabled: Bool, activeSessionID: NSUUID? = nil, errorCode: String? = nil) {
        self.sleepDisabled = sleepDisabled
        self.activeSessionID = activeSessionID
        self.errorCode = errorCode
    }

    public required init?(coder: NSCoder) {
        sleepDisabled = coder.decodeBool(forKey: "sleepDisabled")
        activeSessionID = coder.decodeObject(of: NSUUID.self, forKey: "activeSessionID")
        errorCode = coder.decodeObject(of: NSString.self, forKey: "errorCode") as String?
    }

    public func encode(with coder: NSCoder) {
        coder.encode(sleepDisabled, forKey: "sleepDisabled")
        coder.encode(activeSessionID, forKey: "activeSessionID")
        coder.encode(errorCode, forKey: "errorCode")
    }
}
