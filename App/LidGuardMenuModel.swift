import Foundation
import Combine
#if SWIFT_PACKAGE
import LidGuardCore
#endif

enum LidGuardMenuState: Equatable {
    case inactive
    case active(LidSession)
    case external
    case untrackedAppOwned
    case helperUnavailable
    case error(String)
    case working

    var title: String {
        switch self {
        case .inactive: "Normal sleep is on"
        case .active: "Keeping sleep awake"
        case .external: "Sleep is disabled outside LidGuard"
        case .untrackedAppOwned: "A LidGuard session needs attention"
        case .helperUnavailable: "LidGuard needs helper approval"
        case let .error(message): message
        case .working: "Updating sleep settings"
        }
    }

    var detail: String {
        switch self {
        case .inactive: "Start a session when you need to close the lid."
        case .active: "LidGuard will restore normal sleep when the session ends."
        case .external: "LidGuard did not start this state and will leave it unchanged."
        case .untrackedAppOwned: "LidGuard cannot prove this session belongs to this copy. Use Restore Normal Sleep only if you intend to end it."
        case .helperUnavailable: "Approve the helper in System Settings before starting a session."
        case .error: "Try again, or restore normal sleep if you need to stop now."
        case .working: "This usually takes a moment."
        }
    }

    var permitsNewSession: Bool {
        if case .inactive = self { return true }
        return false
    }
}

struct LidGuardSettings: Equatable {
    var batteryCutoff: Int = BatteryCutoff.default.percent
    var notifyWhenSessionEnds = false
    var launchAtLogin = false
    var idleAwakePreference: IdleAwakePreference = .askEveryTime
}

enum IdleAwakePreference: String, CaseIterable, Equatable {
    case askEveryTime, alwaysBestEffort, allowLocking

    var startBehavior: IdleAwakeStartBehavior {
        switch self {
        case .askEveryTime: .askBeforeStarting
        case .alwaysBestEffort: .startWithoutPrompt(idleAwakeRequested: true)
        case .allowLocking: .startWithoutPrompt(idleAwakeRequested: false)
        }
    }
}

enum IdleAwakeStartBehavior: Equatable {
    case askBeforeStarting
    case startWithoutPrompt(idleAwakeRequested: Bool)
}
protocol IdleAwakeControlling: AnyObject { var isEnabled: Bool { get }; func begin(until: Date?) -> Bool; func end() }
final class FakeIdleAwakeController: IdleAwakeControlling { private(set) var isEnabled = false; func begin(until: Date?) -> Bool { isEnabled = true; return true }; func end() { isEnabled = false } }

@MainActor
final class LidGuardMenuModel: ObservableObject {
    @Published private(set) var state: LidGuardMenuState = .inactive
    @Published private(set) var settings: LidGuardSettings
    /// Incremented once per successful app-owned end; the app layer may issue one optional notification.
    @Published private(set) var sessionEndEvent = 0
    @Published private(set) var idleAwakeEnabled = false
    @Published private(set) var remainingNow = Date()
    @Published private(set) var idleAwakeRecoveryNotice: String?
    @Published private(set) var platformMessage: String?

    private let client: any SleepControlClient
    private let store: any SessionPersisting
    private let now: () -> Date
    private let defaults: UserDefaults
    private let idleAwake: IdleAwakeControlling
    private let batteryStatus: BatteryStatusProviding
    private let notifier: SessionEndNotifying
    private let launchAtLogin: LaunchAtLoginControlling
    private var scheduler: Task<Void, Never>?
    private var lastBatteryPoll = Date.distantPast

    init(
        client: any SleepControlClient,
        store: any SessionPersisting = UserDefaultsSessionStore(),
        defaults: UserDefaults = .standard,
        now: @escaping () -> Date = Date.init,
        idleAwake: IdleAwakeControlling = FakeIdleAwakeController(),
        batteryStatus: BatteryStatusProviding = UnavailableBatteryStatusSource(),
        notifier: SessionEndNotifying = NoopSessionEndNotifier(),
        launchAtLogin: LaunchAtLoginControlling = FakeLaunchAtLoginController()
    ) {
        self.client = client
        self.store = store
        self.defaults = defaults
        self.now = now
        self.idleAwake = idleAwake
        self.batteryStatus = batteryStatus
        self.notifier = notifier
        self.launchAtLogin = launchAtLogin
        settings = LidGuardSettings(
            batteryCutoff: defaults.object(forKey: "batteryCutoff") as? Int ?? BatteryCutoff.default.percent,
            notifyWhenSessionEnds: defaults.bool(forKey: "notifyWhenSessionEnds"),
            launchAtLogin: defaults.bool(forKey: "launchAtLogin"),
            idleAwakePreference: IdleAwakePreference(rawValue: defaults.string(forKey: "idleAwakePreference") ?? "") ?? .askEveryTime
        )
    }

    static func preview() -> LidGuardMenuModel {
        LidGuardMenuModel(client: FakeSleepControlClient())
    }

    deinit { scheduler?.cancel() }

    func helperIsReachable() async -> Bool {
        do {
            _ = try await client.snapshot()
            return true
        } catch {
            return false
        }
    }

    func refresh() async {
        state = .working
        do {
            let snapshot = try await client.snapshot()
            let session = try store.load()
            let decision = SessionRecoveryPolicy.decide(session: session, snapshot: snapshot, now: now())
            switch decision.action {
            case let .restoreNormalSleepIfOwned(bySessionID: id):
                let restored = try await client.restoreNormalSleepIfOwned(bySessionID: id)
                try finishAfterRestore(restored, session: session, notify: true)
            case .clearPersistedSession:
                try store.clear()
                releaseIdleAwake()
                state = mappedState(for: decision.activity)
            case .none:
                state = mappedState(for: decision.activity)
                if case let .activeAppOwned(active) = decision.activity {
                    restoreRequestedIdleAwake(for: active)
                    resumeScheduler(for: active)
                }
            }
        } catch is SessionStoreError {
            state = .error("LidGuard could not read its saved session")
        } catch {
            state = .helperUnavailable
        }
    }

    func start(_ duration: SessionDuration, idleAwakeRequested: Bool? = nil) async {
        guard state.permitsNewSession else { return }
        state = .working
        do {
            let requested = idleAwakeRequested ?? {
                if case let .startWithoutPrompt(value) = settings.idleAwakePreference.startBehavior { return value }
                return false
            }()
            let session = try LidSession(startedAt: now(), duration: duration, idleAwakeRequested: requested)
            let snapshot = try await client.beginAppOwnedSession(id: session.id, deadline: session.expiresAt)
            guard snapshot.state == .sleepDisabled, snapshot.activeAppOwnedSessionID == session.id else {
                state = .error("LidGuard could not confirm the session")
                return
            }
            try store.save(session)
            state = .active(session)
            if requested { idleAwakeEnabled = idleAwake.begin(until: session.expiresAt) }
            if requested, !idleAwakeEnabled { idleAwakeRecoveryNotice = "Best-effort keep-awake could not be enabled. Automatic locking is allowed." }
            resumeScheduler(for: session)
        } catch {
            state = .error("LidGuard could not start the session")
        }
    }

    func endSession() async {
        guard case let .active(session) = state else { return }
        state = .working
        do {
            let snapshot = try await client.restoreNormalSleepIfOwned(bySessionID: session.id)
            try finishAfterRestore(snapshot, session: session, notify: true)
        } catch {
            state = .error("LidGuard could not end this session")
        }
    }

    func restoreNormalSleep() async {
        state = .working
        do {
            let persisted = try store.load()
            let snapshot = try await client.emergencyRestoreNormalSleepAfterConfirmation()
            guard snapshot.state == .normal else { state = mappedSnapshot(snapshot); return }
            try finishAfterRestore(snapshot, session: persisted, notify: persisted != nil)
        } catch {
            state = .error("LidGuard could not restore normal sleep")
        }
    }

    func updateBatteryCutoff(_ percent: Int) {
        guard (try? BatteryCutoff(percent: percent)) != nil else { return }
        settings.batteryCutoff = percent
        defaults.set(percent, forKey: "batteryCutoff")
    }

    func updateEndNotification(_ enabled: Bool) {
        settings.notifyWhenSessionEnds = enabled
        defaults.set(enabled, forKey: "notifyWhenSessionEnds")
    }

    func updateLaunchAtLogin(_ enabled: Bool) {
        do {
            try launchAtLogin.setEnabled(enabled)
            settings.launchAtLogin = enabled
            defaults.set(enabled, forKey: "launchAtLogin")
            platformMessage = nil
        } catch {
            platformMessage = enabled
                ? "Couldn’t turn on Launch at Login. Try again or check Login Items in System Settings."
                : "Couldn’t turn off Launch at Login. Try again or check Login Items in System Settings."
        }
    }

    func updateIdleAwakePreference(_ preference: IdleAwakePreference) { settings.idleAwakePreference = preference; defaults.set(preference.rawValue, forKey: "idleAwakePreference") }
    func enableBestEffortAwakeForCurrentSession() { guard case let .active(session) = state else { return }; idleAwakeEnabled = idleAwake.begin(until: session.expiresAt) }
    func allowAutomaticLockingForCurrentSession() { idleAwake.end(); idleAwakeEnabled = false }
    func applyBatteryPercent(_ percent: Int?) async {
        guard case .active = state, (try? BatteryCutoff(percent: settings.batteryCutoff))?.shouldEnd(session: activeSession, batteryPercent: percent) == true else { return }
        await endSession()
    }
    private var activeSession: LidSession? { if case let .active(session) = state { return session }; return nil }

    private func finishAfterRestore(_ snapshot: SleepSnapshot, session: LidSession?, notify: Bool) throws {
        guard snapshot.state == .normal else { state = mappedSnapshot(snapshot); return }
        try store.clear(); releaseIdleAwake(); state = .inactive
        if notify, session != nil {
            sessionEndEvent += 1
            if settings.notifyWhenSessionEnds {
                Task { [weak self] in
                    guard let self, let message = await self.notifier.notifySessionEnded() else { return }
                    self.platformMessage = message
                }
            }
        }
    }
    private func mappedSnapshot(_ snapshot: SleepSnapshot) -> LidGuardMenuState { snapshot.activeAppOwnedSessionID == nil ? (snapshot.state == .normal ? .inactive : .external) : .untrackedAppOwned }
    private func resumeScheduler(for session: LidSession) {
        scheduler?.cancel()
        scheduler = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1)); guard let self else { return }
                self.remainingNow = self.now()
                if session.isExpired(at: self.now()) { await self.refresh(); return }
                if self.now().timeIntervalSince(self.lastBatteryPoll) >= 30 {
                    self.lastBatteryPoll = self.now()
                    await self.applyBatteryPercent(self.batteryStatus.currentBatteryPercent())
                    if !self.state.permitsNewSession { continue }
                    return
                }
            }
        }
    }

    private func restoreRequestedIdleAwake(for session: LidSession) {
        guard session.idleAwakeRequested, !idleAwake.isEnabled else { return }
        idleAwakeEnabled = idleAwake.begin(until: session.expiresAt)
        idleAwakeRecoveryNotice = idleAwakeEnabled
            ? "Best-effort keep-awake was released while LidGuard was not running and is enabled again."
            : "Best-effort keep-awake was released while LidGuard was not running and could not be restored. Automatic locking is allowed."
    }

    private func releaseIdleAwake() {
        idleAwake.end()
        idleAwakeEnabled = false
        idleAwakeRecoveryNotice = nil
        scheduler?.cancel()
    }

    private func mappedState(for activity: SessionActivity) -> LidGuardMenuState {
        switch activity {
        case .inactive: .inactive
        case let .activeAppOwned(session): .active(session)
        case .activeExternal: .external
        case .activeUntrackedAppOwned: .untrackedAppOwned
        }
    }
}
