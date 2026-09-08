import XCTest
@testable import LidGuardMenuModel
import LidGuardCore

@MainActor
final class LidGuardMenuModelTests: XCTestCase {
    private final class Battery: BatteryStatusProviding { var percent: Int?; init(_ percent: Int?) { self.percent = percent }; func currentBatteryPercent() -> Int? { percent } }
    private final class Notifier: SessionEndNotifying { private(set) var calls = 0; func notifySessionEnded() async -> String? { calls += 1; return nil } }
    func testRefreshMapsNormalAndExternalStates() async throws {
        let normal = LidGuardMenuModel(client: FakeSleepControlClient(), store: InMemorySessionStore())
        await normal.refresh()
        XCTAssertEqual(normal.state, .inactive)

        let externalClient = FakeSleepControlClient(snapshot: try SleepSnapshot(state: .sleepDisabled))
        let external = LidGuardMenuModel(client: externalClient, store: InMemorySessionStore())
        await external.refresh()
        XCTAssertEqual(external.state, .external)
    }

    func testStartAndEndOnlyActOnAppOwnedSession() async throws {
        let store = InMemorySessionStore()
        let model = LidGuardMenuModel(client: FakeSleepControlClient(), store: store, now: { Date(timeIntervalSinceReferenceDate: 10) })
        await model.refresh()
        await model.start(.thirtyMinutes)
        guard case let .active(session) = model.state else { return XCTFail("Expected active app-owned session") }
        XCTAssertEqual(try store.load(), session)
        await model.endSession()
        XCTAssertEqual(model.state, .inactive)
        XCTAssertNil(try store.load())
    }

    func testStartAcceptsFutureUntilTimeAndPersistsChosenExpiry() async throws {
        let start = Date(timeIntervalSinceReferenceDate: 1_000)
        let end = start.addingTimeInterval(1_800)
        let store = InMemorySessionStore()
        let model = LidGuardMenuModel(client: FakeSleepControlClient(), store: store, now: { start })
        await model.refresh()
        await model.start(.until(end), idleAwakeRequested: false)
        let session = try XCTUnwrap(try store.load())
        XCTAssertEqual(session.expiresAt, end)
        XCTAssertEqual(model.state, .active(session))
    }

    func testSettingsPersistValidatedValues() {
        let defaults = UserDefaults(suiteName: "LidGuardMenuModelTests.\(UUID().uuidString)")!
        let model = LidGuardMenuModel(client: FakeSleepControlClient(), store: InMemorySessionStore(), defaults: defaults)
        model.updateBatteryCutoff(25)
        model.updateBatteryCutoff(0)
        model.updateEndNotification(true)
        model.updateLaunchAtLogin(true)
        XCTAssertEqual(model.settings.batteryCutoff, 25)
        XCTAssertTrue(model.settings.notifyWhenSessionEnds)
        XCTAssertTrue(model.settings.launchAtLogin)
    }

    func testBatteryCutoffEndsAppOwnedSessionExactlyOnce() async throws {
        let store = InMemorySessionStore()
        let notifier = Notifier()
        let model = LidGuardMenuModel(client: FakeSleepControlClient(), store: store, notifier: notifier)
        await model.refresh()
        await model.start(.indefinite)
        model.updateEndNotification(true)
        await model.applyBatteryPercent(10)
        await Task.yield()
        XCTAssertEqual(model.state, .inactive)
        XCTAssertEqual(model.sessionEndEvent, 1)
        XCTAssertEqual(notifier.calls, 1)
        await model.applyBatteryPercent(1)
        XCTAssertEqual(model.sessionEndEvent, 1)
        XCTAssertEqual(notifier.calls, 1)
    }

    func testRelaunchRecreatesRequestedIdleAwakeAndDisclosesGap() async throws {
        let session = try LidSession(startedAt: Date(), duration: .indefinite, idleAwakeRequested: true)
        let store = InMemorySessionStore(session: session)
        let client = FakeSleepControlClient(snapshot: try SleepSnapshot(state: .sleepDisabled, activeAppOwnedSessionID: session.id))
        let awake = FakeIdleAwakeController()
        let model = LidGuardMenuModel(client: client, store: store, idleAwake: awake)
        await model.refresh()
        XCTAssertTrue(model.idleAwakeEnabled)
        XCTAssertNotNil(model.idleAwakeRecoveryNotice)
    }

    func testLaunchAtLoginOnlyPersistsAfterServiceSuccess() {
        struct Failure: Error {}
        let defaults = UserDefaults(suiteName: "LidGuardLaunchAtLogin.\(UUID().uuidString)")!
        let launcher = FakeLaunchAtLoginController()
        launcher.error = Failure()
        let model = LidGuardMenuModel(client: FakeSleepControlClient(), store: InMemorySessionStore(), defaults: defaults, launchAtLogin: launcher)
        model.updateLaunchAtLogin(true)
        XCTAssertFalse(model.settings.launchAtLogin)
        XCTAssertNotNil(model.platformMessage)
    }

    func testSessionAutomaticallyRequestsIdleAwake() async throws {
        let model = LidGuardMenuModel(client: FakeSleepControlClient(), store: InMemorySessionStore())
        await model.refresh()
        await model.start(.indefinite)
        XCTAssertTrue(try XCTUnwrap(try activeSession(model)).idleAwakeRequested)
        XCTAssertTrue(model.idleAwakeEnabled)
    }

    func testToggleStartsIndefiniteSessionThenEndsIt() async throws {
        let store = InMemorySessionStore()
        let model = LidGuardMenuModel(client: FakeSleepControlClient(), store: store)

        await model.toggleIndefiniteSession()
        XCTAssertTrue(try XCTUnwrap(try activeSession(model)).idleAwakeRequested)

        await model.toggleIndefiniteSession()
        XCTAssertEqual(model.state, .inactive)
        XCTAssertNil(try store.load())
    }

    func testToggleDoesNotChangeExternalSleepState() async throws {
        let client = FakeSleepControlClient(snapshot: try SleepSnapshot(state: .sleepDisabled))
        let model = LidGuardMenuModel(client: client, store: InMemorySessionStore())

        await model.toggleIndefiniteSession()

        XCTAssertEqual(model.state, .external)
        let snapshot = await client.current
        XCTAssertEqual(snapshot.state, .sleepDisabled)
    }

    func testRestoreActionOnlyAppearsForDisabledSleepWithoutTrackedSession() throws {
        XCTAssertFalse(LidGuardMenuState.inactive.offersRestoreNormalSleep)
        XCTAssertFalse(LidGuardMenuState.active(try LidSession(startedAt: Date(), duration: .indefinite)).offersRestoreNormalSleep)
        XCTAssertTrue(LidGuardMenuState.external.offersRestoreNormalSleep)
        XCTAssertTrue(LidGuardMenuState.untrackedAppOwned.offersRestoreNormalSleep)
        XCTAssertFalse(LidGuardMenuState.helperUnavailable.offersRestoreNormalSleep)
        XCTAssertFalse(LidGuardMenuState.working.offersRestoreNormalSleep)
    }

    private func activeSession(_ model: LidGuardMenuModel) throws -> LidSession? {
        guard case let .active(session) = model.state else { return nil }
        return session
    }

}
