import XCTest
@testable import LidGuardHelperCore

final class PrivilegedSleepServiceTests: XCTestCase {
    func testCommandAllowlistHasOnlyAbsolutePMSetAndFixedArguments() {
        XCTAssertEqual(PMSetCommand.readEffectiveSettings.invocation.executable, "/usr/bin/pmset")
        XCTAssertEqual(PMSetCommand.readEffectiveSettings.invocation.arguments, ["-g"])
        XCTAssertEqual(PMSetCommand.disableSleep.invocation.executable, "/usr/bin/pmset")
        XCTAssertEqual(PMSetCommand.disableSleep.invocation.arguments, ["-a", "disablesleep", "1"])
        XCTAssertEqual(PMSetCommand.restoreNormalSleep.invocation.executable, "/usr/bin/pmset")
        XCTAssertEqual(PMSetCommand.restoreNormalSleep.invocation.arguments, ["-a", "disablesleep", "0"])
    }

    func testParserReadsOnlyWholeSleepDisabledValue() throws {
        XCTAssertTrue(try SleepDisabledParser.parse("Battery Power:\n SleepDisabled 1\n"))
        XCTAssertFalse(try SleepDisabledParser.parse("AC Power:\n SleepDisabled 0\n"))
        XCTAssertThrowsError(try SleepDisabledParser.parse("NotSleepDisabled 1"))
        XCTAssertThrowsError(try SleepDisabledParser.parse("SleepDisabled 2"))
        XCTAssertThrowsError(try SleepDisabledParser.parse("SleepDisabled 1\nSleepDisabled 0"))
    }

    func testKernelSleepStateRequiresAnExplicitBoolean() throws {
        XCTAssertTrue(try KernelSleepState.parse(kCFBooleanTrue))
        XCTAssertFalse(try KernelSleepState.parse(kCFBooleanFalse))
        XCTAssertThrowsError(try KernelSleepState.parse(nil))
        XCTAssertThrowsError(try KernelSleepState.parse("false" as CFString))
        XCTAssertThrowsError(try KernelSleepState.parse(NSNumber(value: 0)))
        XCTAssertThrowsError(try KernelSleepState.parse(NSNumber(value: 1)))
    }

    func testAdapterReadsKernelStateAndPropagatesReadFailure() throws {
        XCTAssertFalse(try PMSetAdapter(readSleepDisabled: { false }).isSleepDisabled())
        XCTAssertTrue(try PMSetAdapter(readSleepDisabled: { true }).isSleepDisabled())
        XCTAssertThrowsError(try PMSetAdapter(readSleepDisabled: {
            throw HelperOperationError.unreadableSleepDisabledState
        }).isSleepDisabled())
    }

    func testExternalDisabledStateIsNotClaimedOrChanged() throws {
        let adapter = FakeAdapter(disabled: true)
        let store = InMemoryHelperSessionRecordStore()
        let service = PrivilegedSleepService(adapter: adapter, store: store, activeConsoleUserUID: { 501 })
        let result = try service.beginAppOwnedSession(id: UUID(), callerUID: 501)
        XCTAssertTrue(result.sleepDisabled)
        XCTAssertNil(result.activeAppOwnedSessionID)
        XCTAssertTrue(adapter.transitions.isEmpty)
        XCTAssertNil(try store.load())
    }

    func testOwnershipMismatchDoesNotRestoreOrClearCurrentOwner() throws {
        let owner = UUID(); let store = InMemoryHelperSessionRecordStore(record: HelperSessionRecord(id: owner, ownerUID: 501))
        let adapter = FakeAdapter(disabled: true)
        let service = PrivilegedSleepService(adapter: adapter, store: store, activeConsoleUserUID: { 501 })
        XCTAssertThrowsError(try service.restoreAppOwnedSession(id: UUID(), callerUID: 501)) { XCTAssertEqual($0 as? HelperOperationError, .ownershipMismatch) }
        XCTAssertTrue(adapter.transitions.isEmpty)
        XCTAssertEqual(try store.load()?.id, owner)
    }

    func testBeginAndConditionalRestoreOwnsAndRestoresExactlyOneSession() throws {
        let id = UUID(); let adapter = FakeAdapter(disabled: false); let store = InMemoryHelperSessionRecordStore()
        let service = PrivilegedSleepService(adapter: adapter, store: store, activeConsoleUserUID: { 501 })
        XCTAssertEqual(try service.beginAppOwnedSession(id: id, callerUID: 501).activeAppOwnedSessionID, id)
        XCTAssertEqual(adapter.transitions, [true])
        XCTAssertEqual(try service.restoreAppOwnedSession(id: id, callerUID: 501).sleepDisabled, false)
        XCTAssertEqual(adapter.transitions, [true, false])
        XCTAssertNil(try store.load())
    }

    func testExpiredDurableDeadlineRestoresAtHelperStartupWithoutUISnapshot() throws {
        let clock = DateBox(Date(timeIntervalSinceReferenceDate: 1_000))
        let id = UUID(); let adapter = FakeAdapter(disabled: true)
        let store = InMemoryHelperSessionRecordStore(record: HelperSessionRecord(id: id, ownerUID: 501, deadline: clock.value.addingTimeInterval(-1)))
        // A fresh service models the helper surviving a UI/app crash. Startup,
        // not a later UI snapshot, must restore the expired owned session.
        let restarted = PrivilegedSleepService(adapter: adapter, store: store, activeConsoleUserUID: { 501 }, now: { clock.value })
        restarted.startExpiryMonitoring()
        XCTAssertEqual(adapter.transitions, [false])
        XCTAssertNil(store.record)
    }

    func testFutureDeadlinePersistsWithoutPrematureRestore() throws {
        let clock = DateBox(Date(timeIntervalSinceReferenceDate: 1_000))
        let id = UUID(); let adapter = FakeAdapter(disabled: false); let store = InMemoryHelperSessionRecordStore()
        let service = PrivilegedSleepService(adapter: adapter, store: store, activeConsoleUserUID: { 501 }, now: { clock.value })
        let deadline = clock.value.addingTimeInterval(60)
        XCTAssertEqual(try service.beginAppOwnedSession(id: id, deadline: deadline, callerUID: 501).activeAppOwnedSessionID, id)
        XCTAssertEqual(store.record?.deadline, deadline)
        XCTAssertTrue(try service.snapshot(callerUID: 501).sleepDisabled)
        XCTAssertEqual(adapter.transitions, [true])
    }

    func testExpiredDeadlineRestoreFailureRearmsTimerAndRetries() throws {
        let clock = DateBox(Date(timeIntervalSinceReferenceDate: 1_000))
        let id = UUID(); let adapter = ScriptedAdapter(disabled: true); adapter.failRestore = true
        let store = InMemoryHelperSessionRecordStore(record: HelperSessionRecord(id: id, ownerUID: 501, deadline: clock.value.addingTimeInterval(-1)))
        let service = PrivilegedSleepService(adapter: adapter, store: store, activeConsoleUserUID: { 501 }, now: { clock.value }, expiryRetryInterval: 0.05)
        service.startExpiryMonitoring()
        XCTAssertEqual(adapter.transitions, [false])
        XCTAssertEqual(store.record?.id, id)

        let retried = expectation(description: "expired helper record retried")
        DispatchQueue.global().asyncAfter(deadline: .now() + 0.08) { adapter.failRestore = false }
        DispatchQueue.global().asyncAfter(deadline: .now() + 0.20) {
            XCTAssertFalse(adapter.disabled)
            XCTAssertNil(store.record)
            retried.fulfill()
        }
        wait(for: [retried], timeout: 1)
    }

    func testOutOfBandNormalStateClearsStaleOwnershipBeforeExpiryCanRestore() throws {
        let id = UUID(); let adapter = FakeAdapter(disabled: false)
        let store = InMemoryHelperSessionRecordStore(record: HelperSessionRecord(id: id, ownerUID: 501))
        let service = PrivilegedSleepService(adapter: adapter, store: store, activeConsoleUserUID: { 501 })
        XCTAssertEqual(try service.snapshot(callerUID: 501), HelperSleepSnapshot(sleepDisabled: false, activeAppOwnedSessionID: nil))
        XCTAssertNil(try store.load())
        XCTAssertFalse(try service.restoreAppOwnedSession(id: id, callerUID: 501).sleepDisabled)
        XCTAssertTrue(adapter.transitions.isEmpty)
    }

    func testConfiguredTeamIDGeneratesOnlyFixedRequirement() throws {
        XCTAssertThrowsError(try HelperClientRequirement.makeClientCodeRequirement(teamID: nil))
        XCTAssertThrowsError(try HelperClientRequirement.makeClientCodeRequirement(teamID: "BAD"))
        XCTAssertTrue(try HelperClientRequirement.makeClientCodeRequirement(teamID: "ABCDE12345").contains("ABCDE12345"))
    }

    func testSaveFailureOccursBeforeAnyGlobalEnable() {
        let adapter = FakeAdapter(disabled: false); let store = InMemoryHelperSessionRecordStore(); store.saveError = TestError.failed
        let service = PrivilegedSleepService(adapter: adapter, store: store, activeConsoleUserUID: { 501 })
        XCTAssertThrowsError(try service.beginAppOwnedSession(id: UUID(), callerUID: 501))
        XCTAssertTrue(adapter.transitions.isEmpty)
    }

    func testDifferentUserCannotSeeOrRestoreOwnerSession() throws {
        let id = UUID(); let adapter = FakeAdapter(disabled: true); let store = InMemoryHelperSessionRecordStore(record: HelperSessionRecord(id: id, ownerUID: 501))
        let service = PrivilegedSleepService(adapter: adapter, store: store, activeConsoleUserUID: { 501 })
        XCTAssertNil(try service.snapshot(callerUID: 502).activeAppOwnedSessionID)
        XCTAssertThrowsError(try service.restoreAppOwnedSession(id: id, callerUID: 502))
        XCTAssertTrue(adapter.transitions.isEmpty)
    }

    func testActiveConsoleUserCannotEmergencyRestoreAnotherUsersRecord() throws {
        let owner = UUID(); let adapter = ScriptedAdapter(disabled: true)
        let store = InMemoryHelperSessionRecordStore(record: HelperSessionRecord(id: owner, ownerUID: 502))
        let service = PrivilegedSleepService(adapter: adapter, store: store, activeConsoleUserUID: { 501 })
        XCTAssertThrowsError(try service.emergencyRestoreNormalSleep(callerUID: 501)) { XCTAssertEqual($0 as? HelperOperationError, .callerNotAllowed) }
        XCTAssertEqual(adapter.transitions, [])
        XCTAssertTrue(adapter.disabled)
        XCTAssertEqual(store.record, HelperSessionRecord(id: owner, ownerUID: 502))
    }

    func testEnableFailureRollsBackAndClearsProposedOwnership() {
        let adapter = FakeAdapter(disabled: false); adapter.failEnable = true
        let store = InMemoryHelperSessionRecordStore(); let service = PrivilegedSleepService(adapter: adapter, store: store, activeConsoleUserUID: { 501 })
        XCTAssertThrowsError(try service.beginAppOwnedSession(id: UUID(), callerUID: 501))
        XCTAssertEqual(adapter.transitions, [true])
        XCTAssertNil(store.record)
    }

    func testRestoreReadbackFailureRetainsOwnership() {
        let id = UUID(); let adapter = ScriptedAdapter(disabled: true); adapter.readErrorAfter = 1
        let store = InMemoryHelperSessionRecordStore(record: HelperSessionRecord(id: id, ownerUID: 501))
        let service = PrivilegedSleepService(adapter: adapter, store: store, activeConsoleUserUID: { 501 })
        XCTAssertThrowsError(try service.restoreAppOwnedSession(id: id, callerUID: 501)) { XCTAssertEqual($0 as? HelperOperationError, .restoreNotConfirmed) }
        XCTAssertEqual(adapter.transitions, [false])
        XCTAssertEqual(adapter.observations, [true, nil])
        XCTAssertEqual(store.record, HelperSessionRecord(id: id, ownerUID: 501))
    }

    func testAlreadyNormalConditionalRestoreReconcilesMatchingRecord() throws {
        let id = UUID(); let store = InMemoryHelperSessionRecordStore(record: HelperSessionRecord(id: id, ownerUID: 501))
        let service = PrivilegedSleepService(adapter: FakeAdapter(disabled: false), store: store, activeConsoleUserUID: { 501 })
        XCTAssertFalse(try service.restoreAppOwnedSession(id: id, callerUID: 501).sleepDisabled)
        XCTAssertNil(store.record)
    }

    func testEffectThenThrowEnableRollsBackAndClearsOnlyAfterNormalReadback() {
        let id = UUID(); let adapter = ScriptedAdapter(disabled: false)
        adapter.enableEffectsThenThrows = true
        let store = InMemoryHelperSessionRecordStore()
        let service = PrivilegedSleepService(adapter: adapter, store: store, activeConsoleUserUID: { 501 })
        XCTAssertThrowsError(try service.beginAppOwnedSession(id: id, callerUID: 501)) { XCTAssertEqual($0 as? HelperOperationError, .enableNotConfirmed) }
        XCTAssertEqual(adapter.transitions, [true, false])
        XCTAssertEqual(adapter.observations, [false, true, false])
        XCTAssertNil(store.record)
    }

    func testFailedRollbackReadbackRetainsRecoveryRecord() {
        let id = UUID(); let adapter = ScriptedAdapter(disabled: false)
        adapter.enableEffectsThenThrows = true; adapter.reads = [false, true, true]
        let store = InMemoryHelperSessionRecordStore()
        let service = PrivilegedSleepService(adapter: adapter, store: store, activeConsoleUserUID: { 501 })
        XCTAssertThrowsError(try service.beginAppOwnedSession(id: id, callerUID: 501)) { XCTAssertEqual($0 as? HelperOperationError, .transactionIndeterminate) }
        XCTAssertEqual(adapter.transitions, [true, false])
        XCTAssertEqual(adapter.observations, [false, true, true])
        XCTAssertEqual(store.record, HelperSessionRecord(id: id, ownerUID: 501))
    }

    func testRestoreEffectThenThrowRetainsRecord() {
        let id = UUID(); let adapter = ScriptedAdapter(disabled: true); adapter.restoreEffectsThenThrows = true
        let store = InMemoryHelperSessionRecordStore(record: HelperSessionRecord(id: id, ownerUID: 501))
        let service = PrivilegedSleepService(adapter: adapter, store: store, activeConsoleUserUID: { 501 })
        XCTAssertThrowsError(try service.restoreAppOwnedSession(id: id, callerUID: 501)) { XCTAssertEqual($0 as? HelperOperationError, .restoreNotConfirmed) }
        XCTAssertEqual(adapter.transitions, [false])
        XCTAssertEqual(adapter.observations, [true])
        XCTAssertFalse(adapter.disabled)
        XCTAssertEqual(store.record, HelperSessionRecord(id: id, ownerUID: 501))
    }

    func testClearFailureAfterConfirmedNormalRetainsStaleRecordForReconciliation() {
        let id = UUID(); let adapter = ScriptedAdapter(disabled: true)
        let store = InMemoryHelperSessionRecordStore(record: HelperSessionRecord(id: id, ownerUID: 501)); store.clearError = TestError.failed
        let service = PrivilegedSleepService(adapter: adapter, store: store, activeConsoleUserUID: { 501 })
        XCTAssertThrowsError(try service.restoreAppOwnedSession(id: id, callerUID: 501)) { XCTAssertEqual($0 as? HelperOperationError, .normalStateCleanupFailed) }
        XCTAssertEqual(adapter.transitions, [false])
        XCTAssertEqual(adapter.observations, [true, false])
        XCTAssertFalse(adapter.disabled)
        XCTAssertEqual(store.record, HelperSessionRecord(id: id, ownerUID: 501))
    }

    func testConsoleUserChangeRejectsBeginAndEmergencyRestore() throws {
        let console = ConsoleBox(501)
        let adapter = ScriptedAdapter(disabled: false); let store = InMemoryHelperSessionRecordStore()
        let service = PrivilegedSleepService(adapter: adapter, store: store, activeConsoleUserUID: { console.value })
        console.value = 502
        XCTAssertThrowsError(try service.beginAppOwnedSession(id: UUID(), callerUID: 501)) { XCTAssertEqual($0 as? HelperOperationError, .callerNotAllowed) }
        XCTAssertThrowsError(try service.emergencyRestoreNormalSleep(callerUID: 501)) { XCTAssertEqual($0 as? HelperOperationError, .callerNotAllowed) }
    }

    func testRetirementQuiescesNewBeginsAndProvesNormalBeforeUnregister() throws {
        let id = UUID(); let adapter = ScriptedAdapter(disabled: true)
        let store = InMemoryHelperSessionRecordStore(record: HelperSessionRecord(id: id, ownerUID: 501))
        let service = PrivilegedSleepService(adapter: adapter, store: store, activeConsoleUserUID: { 501 })
        XCTAssertFalse(try service.prepareForRetirement(callerUID: 501).sleepDisabled)
        XCTAssertThrowsError(try service.beginAppOwnedSession(id: UUID(), callerUID: 501)) { XCTAssertEqual($0 as? HelperOperationError, .helperRetiring) }
        XCTAssertNil(store.record)
    }

    func testCorruptOwnershipRecordIsRejectedByDescriptorValidatedStore() throws {
        let directory = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("lidguard-store-\(UUID().uuidString)", isDirectory: true)
        let file = directory.appendingPathComponent("active-session.json")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        defer { try? FileManager.default.removeItem(at: directory) }
        try Data("not-json".utf8).write(to: file)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
        let store = FileHelperSessionRecordStore(url: file, expectedOwnerUID: getuid())
        XCTAssertThrowsError(try store.load()) { XCTAssertEqual($0 as? HelperOperationError, .corruptedOwnershipRecord) }
    }

    func testFreshDirectorySnapshotFirstSaveReloadAndClear() throws {
        let directory = temporaryDirectory(); defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("active-session.json")
        let store = FileHelperSessionRecordStore(url: file, expectedOwnerUID: getuid())
        XCTAssertNil(try store.load())
        let record = HelperSessionRecord(id: UUID(), ownerUID: getuid())
        try store.save(record)
        XCTAssertEqual(try store.load(), record)
        try store.clear()
        XCTAssertNil(try store.load())
    }

    func testRealStoreRejectsUnsafeModeSymlinkHardLinkAndSize() throws {
        let directory = temporaryDirectory(); defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("active-session.json")
        let store = FileHelperSessionRecordStore(url: file, expectedOwnerUID: getuid())
        try store.save(HelperSessionRecord(id: UUID(), ownerUID: getuid()))
        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: file.path)
        XCTAssertThrowsError(try store.load())
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
        let link = directory.appendingPathComponent("second-link")
        try FileManager.default.linkItem(at: file, to: link)
        XCTAssertThrowsError(try store.load())
        try FileManager.default.removeItem(at: link)
        try FileManager.default.removeItem(at: file)
        try FileManager.default.createSymbolicLink(atPath: file.path, withDestinationPath: "/dev/null")
        XCTAssertThrowsError(try store.load())
        try FileManager.default.removeItem(at: file)
        try Data(repeating: 0x41, count: 4097).write(to: file)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
        XCTAssertThrowsError(try store.load())
    }

    func testEnableVerificationErrorRetainsRecordAndReportsIndeterminate() {
        let id = UUID(); let adapter = ScriptedAdapter(disabled: false); adapter.readErrorAfter = 1
        let store = InMemoryHelperSessionRecordStore(); let service = PrivilegedSleepService(adapter: adapter, store: store, activeConsoleUserUID: { 501 })
        XCTAssertThrowsError(try service.beginAppOwnedSession(id: id, callerUID: 501)) { XCTAssertEqual($0 as? HelperOperationError, .transactionIndeterminate) }
        XCTAssertEqual(adapter.transitions, [true])
        XCTAssertEqual(adapter.observations, [false, nil, nil])
        XCTAssertEqual(store.record, HelperSessionRecord(id: id, ownerUID: 501))
    }

    func testEnableVerificationFalseRollsBackToKnownNormal() {
        let id = UUID(); let adapter = ScriptedAdapter(disabled: false); adapter.reads = [false, false, true, false]
        let store = InMemoryHelperSessionRecordStore(); let service = PrivilegedSleepService(adapter: adapter, store: store, activeConsoleUserUID: { 501 })
        XCTAssertThrowsError(try service.beginAppOwnedSession(id: id, callerUID: 501)) { XCTAssertEqual($0 as? HelperOperationError, .enableNotConfirmed) }
        XCTAssertEqual(adapter.transitions, [true, false])
        XCTAssertFalse(adapter.disabled)
        XCTAssertNil(store.record)
    }

    func testTransientEnableVerificationErrorThenRollbackClearsRecord() {
        let id = UUID(); let adapter = ScriptedAdapter(disabled: false); adapter.oneShotReadErrorAt = 2
        let store = InMemoryHelperSessionRecordStore(); let service = PrivilegedSleepService(adapter: adapter, store: store, activeConsoleUserUID: { 501 })
        XCTAssertThrowsError(try service.beginAppOwnedSession(id: id, callerUID: 501)) { XCTAssertEqual($0 as? HelperOperationError, .enableNotConfirmed) }
        XCTAssertEqual(adapter.transitions, [true, false])
        XCTAssertFalse(adapter.disabled)
        XCTAssertNil(store.record)
    }

    func testKnownNormalRollbackClearFailureIsNotIndeterminate() {
        let id = UUID(); let adapter = ScriptedAdapter(disabled: false); adapter.enableEffectsThenThrows = true
        let store = InMemoryHelperSessionRecordStore(); store.clearError = TestError.failed
        let service = PrivilegedSleepService(adapter: adapter, store: store, activeConsoleUserUID: { 501 })
        XCTAssertThrowsError(try service.beginAppOwnedSession(id: id, callerUID: 501)) { XCTAssertEqual($0 as? HelperOperationError, .normalStateCleanupFailed) }
        XCTAssertEqual(adapter.transitions, [true, false])
        XCTAssertFalse(adapter.disabled)
        XCTAssertEqual(store.record, HelperSessionRecord(id: id, ownerUID: 501))
    }

    func testRealStoreRejectsUnsafeParentModeSymlinkAndOwner() throws {
        let directory = temporaryDirectory(); defer { try? FileManager.default.removeItem(at: directory) }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o755])
        XCTAssertThrowsError(try FileHelperSessionRecordStore(url: directory.appendingPathComponent("active-session.json"), expectedOwnerUID: getuid()).load())
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: directory.path)
        XCTAssertThrowsError(try FileHelperSessionRecordStore(url: directory.appendingPathComponent("active-session.json"), expectedOwnerUID: getuid() &+ 1).load())
        let actual = temporaryDirectory(); try FileManager.default.createDirectory(at: actual, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        defer { try? FileManager.default.removeItem(at: actual) }
        let symlinkParent = temporaryDirectory()
        try FileManager.default.createSymbolicLink(atPath: symlinkParent.path, withDestinationPath: actual.path)
        defer { try? FileManager.default.removeItem(at: symlinkParent) }
        XCTAssertThrowsError(try FileHelperSessionRecordStore(url: symlinkParent.appendingPathComponent("active-session.json"), expectedOwnerUID: getuid()).load())
    }

    func testRollbackCommandFailureRetainsRecord() {
        let id = UUID(); let adapter = ScriptedAdapter(disabled: false); adapter.enableEffectsThenThrows = true; adapter.failRestore = true
        let store = InMemoryHelperSessionRecordStore(); let service = PrivilegedSleepService(adapter: adapter, store: store, activeConsoleUserUID: { 501 })
        XCTAssertThrowsError(try service.beginAppOwnedSession(id: id, callerUID: 501)) { XCTAssertEqual($0 as? HelperOperationError, .transactionIndeterminate) }
        XCTAssertEqual(adapter.transitions, [true, false])
        XCTAssertEqual(adapter.observations, [false, true])
        XCTAssertEqual(store.record, HelperSessionRecord(id: id, ownerUID: 501))
    }

    func testRestoreReadbackStillDisabledRetainsRecord() {
        let id = UUID(); let adapter = ScriptedAdapter(disabled: true); adapter.reads = [true, true]
        let store = InMemoryHelperSessionRecordStore(record: HelperSessionRecord(id: id, ownerUID: 501)); let service = PrivilegedSleepService(adapter: adapter, store: store, activeConsoleUserUID: { 501 })
        XCTAssertThrowsError(try service.restoreAppOwnedSession(id: id, callerUID: 501)) { XCTAssertEqual($0 as? HelperOperationError, .restoreNotConfirmed) }
        XCTAssertEqual(adapter.transitions, [false])
        XCTAssertEqual(adapter.observations, [true, true])
        XCTAssertEqual(store.record, HelperSessionRecord(id: id, ownerUID: 501))
    }

    func testFailedRetirementRemainsQuiescedAndRetainsRecord() {
        let id = UUID(); let adapter = ScriptedAdapter(disabled: true); adapter.restoreEffectsThenThrows = true
        let store = InMemoryHelperSessionRecordStore(record: HelperSessionRecord(id: id, ownerUID: 501)); let service = PrivilegedSleepService(adapter: adapter, store: store, activeConsoleUserUID: { 501 })
        XCTAssertThrowsError(try service.prepareForRetirement(callerUID: 501)) { XCTAssertEqual($0 as? HelperOperationError, .restoreNotConfirmed) }
        XCTAssertEqual(adapter.transitions, [false])
        XCTAssertEqual(adapter.observations, [true])
        XCTAssertEqual(store.record, HelperSessionRecord(id: id, ownerUID: 501))
        XCTAssertThrowsError(try service.beginAppOwnedSession(id: UUID(), callerUID: 501)) { XCTAssertEqual($0 as? HelperOperationError, .helperRetiring) }
    }

    private func temporaryDirectory() -> URL {
        URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("lidguard-store-\(UUID().uuidString)", isDirectory: true)
    }
}

private enum TestError: Error { case failed }

private final class FakeAdapter: PMSetAdapting, @unchecked Sendable {
    var disabled: Bool; var transitions: [Bool] = []
    var failEnable = false; var failReadsAfter: Int?; private var reads = 0
    init(disabled: Bool) { self.disabled = disabled }
    func isSleepDisabled() throws -> Bool { reads += 1; if let failReadsAfter, reads > failReadsAfter { throw TestError.failed }; return disabled }
    func setSleepDisabled(_ disabled: Bool) throws { transitions.append(disabled); if disabled && failEnable { throw TestError.failed }; self.disabled = disabled }
}

private final class ScriptedAdapter: PMSetAdapting, @unchecked Sendable {
    var disabled: Bool; var transitions: [Bool] = []; var reads: [Bool] = []
    var observations: [Bool?] = []
    var enableEffectsThenThrows = false; var restoreEffectsThenThrows = false
    var failRestore = false; var readErrorAfter: Int?; var oneShotReadErrorAt: Int?; private var readCount = 0
    init(disabled: Bool) { self.disabled = disabled }
    func isSleepDisabled() throws -> Bool {
        readCount += 1
        if oneShotReadErrorAt == readCount { observations.append(nil); throw TestError.failed }
        if let readErrorAfter, readCount > readErrorAfter { observations.append(nil); throw TestError.failed }
        let observed = reads.isEmpty ? disabled : reads.removeFirst()
        observations.append(observed)
        return observed
    }
    func setSleepDisabled(_ value: Bool) throws {
        transitions.append(value); disabled = value
        if value && enableEffectsThenThrows { enableEffectsThenThrows = false; throw TestError.failed }
        if !value && failRestore { throw TestError.failed }
        if !value && restoreEffectsThenThrows { restoreEffectsThenThrows = false; throw TestError.failed }
    }
}

private final class ConsoleBox: @unchecked Sendable {
    var value: uid_t?
    init(_ value: uid_t?) { self.value = value }
}

private final class DateBox: @unchecked Sendable {
    var value: Date
    init(_ value: Date) { self.value = value }
}
