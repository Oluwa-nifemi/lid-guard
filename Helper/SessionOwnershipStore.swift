import Foundation
import Darwin

public struct HelperSessionRecord: Codable, Equatable, Sendable {
    public let id: UUID
    public let ownerUID: uid_t
    /// Missing in v1 records means an indefinite session.
    public let deadline: Date?

    public init(id: UUID, ownerUID: uid_t, deadline: Date? = nil) {
        self.id = id
        self.ownerUID = ownerUID
        self.deadline = deadline
    }
}

public protocol HelperSessionRecordStoring: Sendable {
    func load() throws -> HelperSessionRecord?
    func save(_ record: HelperSessionRecord) throws
    func clear() throws
}

/// Root helper storage.  This file is never read or written by the unprivileged app.
public final class FileHelperSessionRecordStore: HelperSessionRecordStoring, @unchecked Sendable {
    private let directoryPath: String
    private let recordName: String
    private let expectedOwnerUID: uid_t
    private static let maximumRecordBytes = 4096

    /// `expectedOwnerUID` is injectable only for non-root file-store tests. The
    /// installed helper always uses root and rejects any legacy/user-owned path.
    public init(url: URL = URL(fileURLWithPath: "/Library/Application Support/LidGuard/active-session.json"), expectedOwnerUID: uid_t = 0) {
        directoryPath = url.deletingLastPathComponent().path
        recordName = url.lastPathComponent
        self.expectedOwnerUID = expectedOwnerUID
    }
    public func load() throws -> HelperSessionRecord? {
        // A fresh install has no record directory yet; creating and validating
        // it here makes snapshot/reconciliation correctly observe an empty store.
        let directory = try openValidatedDirectory(createIfNeeded: true)
        defer { close(directory) }
        let descriptor = openat(directory, recordName, O_RDONLY | O_NOFOLLOW)
        if descriptor == -1 && errno == ENOENT { return nil }
        guard descriptor >= 0 else { throw HelperOperationError.corruptedOwnershipRecord }
        defer { close(descriptor) }
        let size = try validateRecord(descriptor)
        var buffer = [UInt8](repeating: 0, count: Int(size))
        var offset = 0
        let totalCount = buffer.count
        while offset < totalCount {
            let count = buffer.withUnsafeMutableBytes { bytes in
                read(descriptor, bytes.baseAddress!.advanced(by: offset), totalCount - offset)
            }
            guard count > 0 else { throw HelperOperationError.corruptedOwnershipRecord }
            offset += count
        }
        let data = Data(buffer)
        do { return try JSONDecoder().decode(HelperSessionRecord.self, from: data) }
        catch { throw HelperOperationError.corruptedOwnershipRecord }
    }
    public func save(_ record: HelperSessionRecord) throws {
        let data = try JSONEncoder().encode(record)
        guard !data.isEmpty, data.count <= Self.maximumRecordBytes else { throw HelperOperationError.corruptedOwnershipRecord }
        let directory = try openValidatedDirectory(createIfNeeded: true)
        defer { close(directory) }
        let temporaryName = ".active-session-\(UUID().uuidString).tmp"
        let descriptor = openat(directory, temporaryName, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW, 0o600)
        guard descriptor >= 0 else { throw HelperOperationError.corruptedOwnershipRecord }
        defer { close(descriptor); _ = unlinkat(directory, temporaryName, 0) }
        guard fchmod(descriptor, 0o600) == 0 else { throw HelperOperationError.corruptedOwnershipRecord }
        try writeAll(data, descriptor: descriptor)
        guard fsync(descriptor) == 0 else { throw HelperOperationError.corruptedOwnershipRecord }
        _ = try validateRecord(descriptor)
        guard renameat(directory, temporaryName, directory, recordName) == 0, fsync(directory) == 0 else { throw HelperOperationError.corruptedOwnershipRecord }
    }
    public func clear() throws {
        let directory = try openValidatedDirectory(createIfNeeded: true)
        defer { close(directory) }
        let descriptor = openat(directory, recordName, O_RDONLY | O_NOFOLLOW)
        if descriptor == -1 && errno == ENOENT { return }
        guard descriptor >= 0 else { throw HelperOperationError.corruptedOwnershipRecord }
        defer { close(descriptor) }
        _ = try validateRecord(descriptor)
        guard unlinkat(directory, recordName, 0) == 0, fsync(directory) == 0 else { throw HelperOperationError.corruptedOwnershipRecord }
    }

    private func openValidatedDirectory(createIfNeeded: Bool) throws -> Int32 {
        if createIfNeeded, mkdir(directoryPath, 0o700) != 0, errno != EEXIST { throw HelperOperationError.corruptedOwnershipRecord }
        let descriptor = open(directoryPath, O_RDONLY | O_DIRECTORY | O_NOFOLLOW)
        guard descriptor >= 0 else { throw HelperOperationError.corruptedOwnershipRecord }
        var info = stat()
        guard fstat(descriptor, &info) == 0,
              (info.st_mode & S_IFMT) == S_IFDIR,
              info.st_uid == expectedOwnerUID,
              (info.st_mode & 0o777) == 0o700 else { close(descriptor); throw HelperOperationError.corruptedOwnershipRecord }
        return descriptor
    }

    private func validateRecord(_ descriptor: Int32) throws -> off_t {
        var info = stat()
        guard fstat(descriptor, &info) == 0,
              (info.st_mode & S_IFMT) == S_IFREG,
              info.st_uid == expectedOwnerUID,
              (info.st_mode & 0o777) == 0o600,
              info.st_nlink == 1,
              info.st_size > 0, info.st_size <= Self.maximumRecordBytes else { throw HelperOperationError.corruptedOwnershipRecord }
        return info.st_size
    }

    private func writeAll(_ data: Data, descriptor: Int32) throws {
        try data.withUnsafeBytes { bytes in
            guard let base = bytes.baseAddress else { throw HelperOperationError.corruptedOwnershipRecord }
            var offset = 0
            while offset < data.count {
                let count = write(descriptor, base.advanced(by: offset), data.count - offset)
                guard count > 0 else { throw HelperOperationError.corruptedOwnershipRecord }
                offset += count
            }
        }
    }
}

public final class InMemoryHelperSessionRecordStore: HelperSessionRecordStoring, @unchecked Sendable {
    public var record: HelperSessionRecord?
    public var loadError: Error?; public var saveError: Error?; public var clearError: Error?
    public init(record: HelperSessionRecord? = nil) { self.record = record }
    public func load() throws -> HelperSessionRecord? { if let loadError { throw loadError }; return record }
    public func save(_ record: HelperSessionRecord) throws { if let saveError { throw saveError }; self.record = record }
    public func clear() throws { if let clearError { throw clearError }; record = nil }
}
