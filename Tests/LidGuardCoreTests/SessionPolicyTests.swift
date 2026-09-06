import XCTest
@testable import LidGuardCore

final class SessionPolicyTests: XCTestCase {
    private let start = Date(timeIntervalSinceReferenceDate: 1_000_000)

    func testPresetAndCustomDurationsResolveToExpectedExpiry() throws {
        XCTAssertEqual(try SessionDuration.fifteenMinutes.expiry(startingAt: start), start.addingTimeInterval(900))
        XCTAssertEqual(try SessionDuration.twoHours.expiry(startingAt: start), start.addingTimeInterval(7200))
        XCTAssertEqual(try SessionDuration.custom(seconds: 42).expiry(startingAt: start), start.addingTimeInterval(42))
    }

    func testInvalidDurationAndPastUntilAreRejected() {
        XCTAssertThrowsError(try SessionDuration.custom(seconds: 0).expiry(startingAt: start))
        XCTAssertThrowsError(try SessionDuration.until(start).expiry(startingAt: start))
    }

    func testFutureUntilSessionUsesChosenExpiryAndRemainsRecoverableUntilThen() throws {
        let end = start.addingTimeInterval(4_321)
        let session = try LidSession(startedAt: start, duration: .until(end))
        XCTAssertEqual(session.expiresAt, end)
        let snapshot = try SleepSnapshot(state: .sleepDisabled, activeAppOwnedSessionID: session.id)
        let decision = SessionRecoveryPolicy.decide(session: session, snapshot: snapshot, now: end.addingTimeInterval(-1))
        XCTAssertEqual(decision.activity, .activeAppOwned(session))
        XCTAssertEqual(decision.action, .none)
    }

    func testIndefiniteSessionNeverExpires() throws {
        let session = try LidSession(startedAt: start, duration: .indefinite)
        XCTAssertNil(session.expiresAt)
        XCTAssertFalse(session.isExpired(at: start.addingTimeInterval(10_000_000)))
    }

    func testExpiredOwnedDisabledSessionIsRestoredAfterRelaunch() throws {
        let session = try LidSession(id: UUID(uuidString: "AAAAAAAA-AAAA-AAAA-AAAA-AAAAAAAAAAAA")!, startedAt: start, duration: .fifteenMinutes)
        let decision = SessionRecoveryPolicy.decide(session: session, snapshot: try .init(state: .sleepDisabled, activeAppOwnedSessionID: session.id), now: start.addingTimeInterval(901))
        XCTAssertEqual(decision.activity, .inactive)
        XCTAssertEqual(decision.action, .restoreNormalSleepIfOwned(bySessionID: session.id))
    }

    func testRecoveryNeverRestoresExternalDisabledState() throws {
        let session = try LidSession(startedAt: start, duration: .fifteenMinutes)
        let decision = SessionRecoveryPolicy.decide(session: session, snapshot: try .init(state: .sleepDisabled), now: start.addingTimeInterval(901))
        XCTAssertEqual(decision.activity, .activeExternal)
        XCTAssertEqual(decision.action, .clearPersistedSession)
    }

    func testExistingExternalDisabledStateIsAccuratelyLabeled() throws {
        let decision = SessionRecoveryPolicy.decide(session: nil, snapshot: try .init(state: .sleepDisabled), now: start)
        XCTAssertEqual(decision.activity, .activeExternal)
        XCTAssertEqual(decision.action, .none)
    }

    func testBatteryCutoffDefaultsToTenAndRejectsOutOfRangeConfiguration() throws {
        let session = try LidSession(startedAt: start, duration: .indefinite)
        XCTAssertTrue(BatteryCutoff.default.shouldEnd(session: session, batteryPercent: 10))
        XCTAssertFalse(BatteryCutoff.default.shouldEnd(session: session, batteryPercent: 11))
        XCTAssertFalse(BatteryCutoff.default.shouldEnd(session: session, batteryPercent: nil))
        XCTAssertThrowsError(try BatteryCutoff(percent: 0))
        XCTAssertThrowsError(try BatteryCutoff(percent: 101))
    }

    func testSessionRoundTripsThroughFakePersistence() throws {
        let original = try LidSession(startedAt: start, duration: .thirtyMinutes, idleAwakeRequested: true)
        let store = InMemorySessionStore()
        try store.save(original)
        XCTAssertEqual(try store.load(), original)
        try store.clear()
        XCTAssertNil(try store.load())
    }

    func testOlderPersistedSessionWithoutIdleAwakeRequestDecodesAsFalse() throws {
        struct OlderSession: Codable { let id: UUID; let startedAt: Date; let expiresAt: Date?; let duration: SessionDuration }
        let legacy = OlderSession(id: UUID(), startedAt: start, expiresAt: start.addingTimeInterval(900), duration: .fifteenMinutes)
        let decoded = try JSONDecoder().decode(LidSession.self, from: JSONEncoder().encode(legacy))
        XCTAssertFalse(decoded.idleAwakeRequested)
    }

    func testActiveMatchingSessionContinuesAfterRelaunch() throws {
        let session = try LidSession(startedAt: start, duration: .oneHour)
        let decision = SessionRecoveryPolicy.decide(session: session, snapshot: try .init(state: .sleepDisabled, activeAppOwnedSessionID: session.id), now: start.addingTimeInterval(30))
        XCTAssertEqual(decision.activity, .activeAppOwned(session))
        XCTAssertEqual(decision.action, .none)
    }

    func testNormalSleepSnapshotClearsNonExpiredPersistedSession() throws {
        let session = try LidSession(startedAt: start, duration: .oneHour)
        let decision = SessionRecoveryPolicy.decide(session: session, snapshot: .normal, now: start.addingTimeInterval(30))
        XCTAssertEqual(decision.activity, .inactive)
        XCTAssertEqual(decision.action, .clearPersistedSession)
    }

    func testExpiredStaleSessionCannotRestoreNewerOwnedSession() throws {
        let stale = try LidSession(id: UUID(uuidString: "AAAAAAAA-AAAA-AAAA-AAAA-AAAAAAAAAAAA")!, startedAt: start, duration: .fifteenMinutes)
        let currentID = UUID(uuidString: "BBBBBBBB-BBBB-BBBB-BBBB-BBBBBBBBBBBB")!
        let decision = SessionRecoveryPolicy.decide(session: stale, snapshot: try .init(state: .sleepDisabled, activeAppOwnedSessionID: currentID), now: start.addingTimeInterval(901))
        XCTAssertEqual(decision.activity, .activeUntrackedAppOwned(currentID))
        XCTAssertEqual(decision.action, .clearPersistedSession)
    }

    func testFakeClientDoesNotRestoreForMismatchedSessionID() async throws {
        let fake = FakeSleepControlClient()
        let owner = UUID()
        _ = try await fake.beginAppOwnedSession(id: owner)
        let result = try await fake.restoreNormalSleepIfOwned(bySessionID: UUID())
        XCTAssertEqual(result.activeAppOwnedSessionID, owner)
        XCTAssertEqual(result.state, .sleepDisabled)
        let restoredIDs = await fake.restoredIDs
        XCTAssertTrue(restoredIDs.isEmpty)
    }

    func testNormalSleepSnapshotCannotCarryAnActiveHelperSessionID() {
        XCTAssertThrowsError(try SleepSnapshot(state: .normal, activeAppOwnedSessionID: UUID())) { error in
            XCTAssertEqual(error as? SleepSnapshotError, .normalSleepCannotHaveActiveSession)
        }
    }

    func testSessionDecodeRejectsExpiryInconsistentWithDuration() throws {
        let session = try LidSession(startedAt: start, duration: .fifteenMinutes)
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(session)) as? [String: Any])
        object["expiresAt"] = start.addingTimeInterval(3_600).timeIntervalSinceReferenceDate
        let malformed = try JSONSerialization.data(withJSONObject: object)
        XCTAssertThrowsError(try JSONDecoder().decode(LidSession.self, from: malformed)) { error in
            XCTAssertEqual(error as? LidSessionError, .inconsistentExpiry)
        }
    }

    func testSessionDecodeRejectsInvalidCustomDuration() throws {
        struct StoredSession: Codable {
            let id: UUID
            let startedAt: Date
            let expiresAt: Date?
            let duration: SessionDuration
        }
        let malformed = StoredSession(id: UUID(), startedAt: start, expiresAt: start, duration: .custom(seconds: 0))
        XCTAssertThrowsError(try JSONDecoder().decode(LidSession.self, from: JSONEncoder().encode(malformed)))
    }
}
