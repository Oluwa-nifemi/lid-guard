import Foundation

public protocol SessionPersisting {
    func load() throws -> LidSession?
    func save(_ session: LidSession) throws
    func clear() throws
}

public enum SessionStoreError: Error, Equatable, Sendable {
    case corruptedData
}

public final class UserDefaultsSessionStore: SessionPersisting {
    private let defaults: UserDefaults
    private let key: String

    public init(defaults: UserDefaults = .standard, key: String = "activeLidSession") {
        self.defaults = defaults
        self.key = key
    }

    public func load() throws -> LidSession? {
        guard let data = defaults.data(forKey: key) else { return nil }
        do { return try JSONDecoder().decode(LidSession.self, from: data) }
        catch { throw SessionStoreError.corruptedData }
    }

    public func save(_ session: LidSession) throws {
        defaults.set(try JSONEncoder().encode(session), forKey: key)
    }

    public func clear() throws { defaults.removeObject(forKey: key) }
}

public final class InMemorySessionStore: SessionPersisting {
    private var session: LidSession?
    public init(session: LidSession? = nil) { self.session = session }
    public func load() throws -> LidSession? { session }
    public func save(_ session: LidSession) throws { self.session = session }
    public func clear() throws { session = nil }
}
