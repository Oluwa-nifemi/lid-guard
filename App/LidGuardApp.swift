import SwiftUI
import AppKit
import Combine
import UniformTypeIdentifiers
import OSLog

@main
struct LidGuardApp: App {
    @NSApplicationDelegateAdaptor(LidGuardAppDelegate.self) private var appDelegate

    var body: some Scene {
        MenuBarExtra {
            LidGuardMenu(model: appDelegate.model, helperSetup: appDelegate.helperSetup, openSetup: { appDelegate.showSetupWindow() })
                .task {
                    await appDelegate.model.refresh()
                    appDelegate.helperSetup.refreshStatus(using: appDelegate.model)
                }
        } label: {
            LidGuardMenuBarLabel(model: appDelegate.model)
        }
        .menuBarExtraStyle(.window)

        Settings {
            LidGuardSettingsView(model: appDelegate.model)
                .frame(width: 480)
        }
    }
}

@MainActor
private final class LidGuardAppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    let model = LidGuardMenuModel(
        client: PrivilegedHelperClient(),
        idleAwake: IdleAwakeAssertion(),
        batteryStatus: MacBatteryStatusSource(),
        notifier: NativeSessionEndNotifier(),
        launchAtLogin: ServiceManagementLaunchAtLoginController()
    )
    let helperSetup = HelperSetupController()
    private var setupWindow: NSWindow?
    private var setupWindowIsFirstRun = false
    private let oneMinuteTestRequested = ProcessInfo.processInfo.arguments.contains("--test-one-minute")
    func applicationDidFinishLaunching(_ notification: Notification) {
        if oneMinuteTestRequested {
            runOneMinuteTest()
            return
        }
        helperSetup.refreshStatus(using: model) { [weak self] reachable in
            guard let self else { return }
            if reachable {
                self.closeFirstRunSetupWindow()
            } else {
                self.showSetupWindow(firstRun: true)
            }
        }
    }

    func showSetupWindow(firstRun: Bool = false) {
        if let setupWindow {
            if !firstRun { setupWindowIsFirstRun = false }
            setupWindow.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }
        let rootView = HelperSetupWindow(model: model, helperSetup: helperSetup, close: closeFirstRunSetupWindow)
            .frame(width: 380, alignment: .topLeading)
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 420, height: 240),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        window.title = "LidGuard Setup"
        window.contentViewController = NSHostingController(rootView: rootView)
        window.contentMinSize = NSSize(width: 400, height: 220)
        window.contentMaxSize = NSSize(width: 520, height: 320)
        window.setContentSize(NSSize(width: 420, height: 240))
        window.isRestorable = false
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.center()
        setupWindow = window
        setupWindowIsFirstRun = firstRun
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    private func closeFirstRunSetupWindow() {
        guard setupWindowIsFirstRun else { return }
        let window = setupWindow
        setupWindow = nil
        setupWindowIsFirstRun = false
        window?.close()
    }

    func windowWillClose(_ notification: Notification) {
        guard let window = notification.object as? NSWindow, window === setupWindow else { return }
        setupWindow = nil
        setupWindowIsFirstRun = false
    }

    private func runOneMinuteTest() {
        Task { [model] in
            let logger = Logger(subsystem: "com.lidguard.app", category: "one-minute-test")
            logger.notice("Beginning explicit one-minute helper test")
            await model.restoreNormalSleep()
            if case .inactive = model.state {
                await model.start(.custom(seconds: 60), idleAwakeRequested: false)
                if case .active = model.state {
                    logger.notice("One-minute helper session started")
                    try? await Task.sleep(for: .seconds(65))
                    await model.refresh()
                    if case .inactive = model.state {
                        logger.notice("Natural helper deadline was observed before explicit cleanup")
                    } else {
                        logger.error("Natural helper deadline was not observed before explicit cleanup; state \(model.state.title, privacy: .public)")
                    }
                } else {
                    logger.error("Could not confirm one-minute helper session start")
                }
            } else {
                logger.error("Could not establish normal baseline through helper")
            }

            // This explicit, fixed test is authorized to finish in normal-sleep
            // state even if the begin reply was ambiguous and the model never
            // reached .active. Do not quit until the helper proves that state.
            logger.notice("Restoring normal sleep after explicit one-minute test")
            await model.restoreNormalSleep()
            await model.refresh()
            if case .inactive = model.state {
                logger.notice("One-minute helper test cleanup confirmed normal sleep")
                NSApp.terminate(nil)
            } else {
                logger.error("One-minute helper test could not confirm normal sleep; leaving app running")
            }
        }
    }
}

private struct LidGuardMenuBarLabel: View {
    @ObservedObject var model: LidGuardMenuModel

    var body: some View {
        Image(systemName: symbol)
            .accessibilityLabel("LidGuard: \(model.state.title)")
    }

    private var symbol: String {
        switch model.state {
        case .active: "lock.laptopcomputer"
        case .external, .untrackedAppOwned: "exclamationmark.laptopcomputer"
        case .helperUnavailable, .error: "laptopcomputer.slash"
        case .inactive, .working: "laptopcomputer"
        }
    }
}

private struct LidGuardMenu: View {
    @ObservedObject var model: LidGuardMenuModel
    @ObservedObject var helperSetup: HelperSetupController
    let openSetup: () -> Void
    @State private var showingCustomDuration = false
    @State private var showingUntilTime = false
    @State private var showingRestoreConfirmation = false
    @State private var showingAwakeChoice = false
    @State private var pendingDuration: SessionDuration?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            statusHeader
            Divider().padding(.vertical, 10)
            if model.state.permitsNewSession {
                Text("Start a session").font(.subheadline.weight(.semibold)).foregroundStyle(.secondary).padding(.horizontal, 14).padding(.bottom, 5)
                sessionActions
                Divider().padding(.vertical, 10)
            }
            actionRows
        }
        .frame(width: 330).padding(.vertical, 12)
        .sheet(isPresented: $showingCustomDuration) { CustomDurationSheet { seconds in startWithAwakeChoice(.custom(seconds: seconds)) } }
        .sheet(isPresented: $showingUntilTime) { UntilTimeSheet { date in startWithAwakeChoice(.until(date)) } }
        .task { helperSetup.refreshStatus(using: model) }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            helperSetup.refreshStatus(using: model)
        }
        .alert("Keep LidGuard awake during this session?", isPresented: $showingAwakeChoice) { Button("Keep automatic locking") { startPending(false) }; Button("Use best-effort keep-awake") { startPending(true) } } message: { Text("Best effort prevents automatic idle sleep only. It cannot bypass Lock Screen, FileVault, MDM, or lid password policy.") }
        .alert("Restore normal sleep?", isPresented: $showingRestoreConfirmation) {
            Button("Restore Normal Sleep", role: .destructive) { Task { await model.restoreNormalSleep() } }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This immediately ends any LidGuard-owned session. LidGuard will not change an external sleep setting unless the helper confirms the reset.")
        }
    }

    private var statusHeader: some View {
        HStack(alignment: .top, spacing: 11) {
            Image(systemName: sealSymbol).font(.system(size: 18, weight: .semibold)).foregroundStyle(sealColor).frame(width: 27, height: 27).background(sealColor.opacity(0.14), in: Circle()).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(model.state.title).font(.headline)
                Text(statusDetail).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 14).accessibilityElement(children: .combine).accessibilityLabel("LidGuard status. \(model.state.title). \(statusDetail)")
    }

    private var sessionActions: some View {
        VStack(spacing: 5) {
            HStack(spacing: 5) { preset("15 min", .fifteenMinutes); preset("30 min", .thirtyMinutes); preset("1 hour", .oneHour); preset("2 hours", .twoHours) }
            HStack(spacing: 4) {
                Button("Custom duration…") { showingCustomDuration = true }; Spacer(); Button("Until time…") { showingUntilTime = true }
            }.buttonStyle(.plain).font(.subheadline).padding(.horizontal, 14)
            Button("Keep awake until ended") { startWithAwakeChoice(.indefinite) }.buttonStyle(.plain).font(.subheadline).padding(.horizontal, 14).frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var actionRows: some View {
        VStack(spacing: 3) {
            helperSetupAction
            actionButton("Open Helper Setup…") { openSetup() }
            if case .active = model.state { actionButton("End Session") { Task { await model.endSession() } }.keyboardShortcut(".", modifiers: .command) }
            actionButton("Restore Normal Sleep", tint: .red) { showingRestoreConfirmation = true }
            actionButton("Settings…") { NSApp.sendAction(Selector(("showSettingsWindow:")), to: nil, from: nil) }.keyboardShortcut(",", modifiers: .command)
            Divider().padding(.vertical, 3)
            actionButton("Quit LidGuard") { NSApplication.shared.terminate(nil) }.keyboardShortcut("q", modifiers: .command)
        }
    }

    @ViewBuilder
    private var helperSetupAction: some View {
        if helperSetup.localHelperReachable {
            helperSetupDetail("LidGuard Helper is enabled.")
        } else {
            actionButton("Open Local Helper Installer…") { helperSetup.openLocalInstaller() }
            helperSetupDetail("No reachable local helper is installed.")
        }
        if let message = helperSetup.message { helperSetupDetail(message, tint: .red) }
    }

    private func preset(_ title: String, _ duration: SessionDuration) -> some View {
        Button(title) { startWithAwakeChoice(duration) }.buttonStyle(.bordered).controlSize(.small).frame(maxWidth: .infinity).accessibilityLabel("Keep awake for \(title)")
    }

    private func actionButton(_ title: String, tint: Color? = nil, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack { Text(title); Spacer() }.padding(.horizontal, 14).padding(.vertical, 4).foregroundStyle(tint ?? .primary)
        }.buttonStyle(.plain).accessibilityLabel(title)
    }

    private func helperSetupDetail(_ message: String, tint: Color = .secondary) -> some View {
        Text(message)
            .font(.caption)
            .foregroundStyle(tint)
            .padding(.horizontal, 14)
            .padding(.vertical, 2)
            .fixedSize(horizontal: false, vertical: true)
    }

    private var statusDetail: String {
        if case let .active(session) = model.state, let expiry = session.expiresAt { return activeDetail("Until \(expiry.formatted(date: .omitted, time: .shortened)) · \(expiry.formatted(.relative(presentation: .named))) remaining · \(model.idleAwakeEnabled ? "Best-effort keep-awake — does not bypass Lock Screen" : "Automatic locking allowed")") }
        if case .active = model.state { return activeDetail(model.idleAwakeEnabled ? "Best-effort keep-awake enabled — does not bypass Lock Screen." : "Until you end it · Automatic locking allowed") }
        return model.state.detail
    }
    private var sealSymbol: String { switch model.state { case .active: "lock.fill"; case .external, .untrackedAppOwned: "exclamationmark"; case .helperUnavailable, .error: "xmark"; case .inactive: "checkmark"; case .working: "ellipsis" } }
    private var sealColor: Color { switch model.state { case .active: .mint; case .external, .untrackedAppOwned: .orange; case .helperUnavailable, .error: .red; case .inactive, .working: .secondary } }
    private func startWithAwakeChoice(_ duration: SessionDuration) {
        switch model.settings.idleAwakePreference.startBehavior {
        case .askBeforeStarting:
            pendingDuration = duration
            showingAwakeChoice = true
        case .startWithoutPrompt:
            Task { await model.start(duration) }
        }
    }
    private func activeDetail(_ base: String) -> String { model.idleAwakeRecoveryNotice.map { "\(base) \($0)" } ?? base }
    private func startPending(_ requested: Bool) { guard let duration = pendingDuration else { return }; pendingDuration = nil; Task { await model.start(duration, idleAwakeRequested: requested) } }

}

@MainActor
private final class HelperSetupController: ObservableObject {
    @Published private(set) var status = PrivilegedHelperRegistration().status
    @Published private(set) var message: String?
    @Published private(set) var localHelperReachable = false

    var needsSetup: Bool { !localHelperReachable }

    func refreshStatus(using model: LidGuardMenuModel, completion: ((Bool) -> Void)? = nil) {
        status = PrivilegedHelperRegistration().status
        Task {
            localHelperReachable = await model.helperIsReachable()
            if localHelperReachable {
                status = .enabled
                message = nil
                await model.refresh()
            }
            completion?(localHelperReachable)
        }
    }

    func openLocalInstaller() {
        let panel = NSOpenPanel()
        panel.title = "Choose LidGuard Local Installer"
        panel.message = "Choose the reviewed LidGuard local installer package. macOS will ask for administrator approval."
        panel.allowedContentTypes = [UTType(filenameExtension: "pkg")!]
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        NSWorkspace.shared.open(url)
    }

}

private struct HelperSetupWindow: View {
    @ObservedObject var model: LidGuardMenuModel
    @ObservedObject var helperSetup: HelperSetupController
    let close: () -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Label("Set up LidGuard Helper", systemImage: "laptopcomputer.badge.gearshape")
                    .font(.title3.weight(.semibold))
                Text(detail)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                if let message = helperSetup.message {
                    Text(message).font(.caption).foregroundStyle(.red)
                }
                HStack {
                    Spacer()
                    if helperSetup.localHelperReachable {
                        Text("Helper enabled").foregroundStyle(.green)
                    } else {
                        Button("Open Local Installer…") { helperSetup.openLocalInstaller() }
                    }
                }
            }
            .padding(24)
            .frame(maxWidth: .infinity, alignment: .topLeading)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .task { helperSetup.refreshStatus(using: model) }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            helperSetup.refreshStatus(using: model)
        }
        .onChange(of: helperSetup.status) { status in
            if status == .enabled { close() }
        }
    }

    private var detail: String {
        switch helperSetup.status {
        case .enabled where helperSetup.localHelperReachable:
            "LidGuard Helper is enabled."
        default:
            "No local helper is reachable. Choose the reviewed local installer package to install it with macOS administrator approval."
        }
    }
}

private struct CustomDurationSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var minutes = 45.0
    let start: (TimeInterval) -> Void
    private var valid: Bool { minutes.isFinite && minutes > 0 }
    var body: some View { VStack(alignment: .leading, spacing: 16) { Text("Custom duration").font(.title3.weight(.semibold)); Text("Keep normal lid sleep off for this long.").foregroundStyle(.secondary); HStack { TextField("Minutes", value: $minutes, format: .number).frame(width: 90); Text("minutes") }; if !valid { Text("Enter a duration greater than zero minutes.").font(.caption).foregroundStyle(.red).accessibilityLabel("Invalid duration. Enter a duration greater than zero minutes.") }; HStack { Spacer(); Button("Cancel") { dismiss() }; Button("Start Session") { start(minutes * 60); dismiss() }.keyboardShortcut(.defaultAction).disabled(!valid) } }.padding(22).frame(width: 330) }
}

private struct UntilTimeSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var date = Date().addingTimeInterval(3600)
    let start: (Date) -> Void
    var body: some View { VStack(alignment: .leading, spacing: 16) { Text("Keep awake until").font(.title3.weight(.semibold)); DatePicker("End time", selection: $date, in: Date()..., displayedComponents: [.date, .hourAndMinute]); HStack { Spacer(); Button("Cancel") { dismiss() }; Button("Start Session") { start(date); dismiss() }.keyboardShortcut(.defaultAction) } }.padding(22).frame(width: 360) }
}

private struct LidGuardSettingsView: View {
    @ObservedObject var model: LidGuardMenuModel
    @State private var showingAlwaysAcknowledgement = false
    var body: some View {
        Form {
            Section("Session safety") {
                HStack { Text("Battery cutoff preference: \(model.settings.batteryCutoff)%"); Spacer(); Button("−") { model.updateBatteryCutoff(model.settings.batteryCutoff - 1) }; Button("+") { model.updateBatteryCutoff(model.settings.batteryCutoff + 1) } }
                Text("Ends an active LidGuard session once battery is at or below this level. It does not require AC power and does not react to disconnection.").font(.caption).foregroundStyle(.secondary)
                Toggle("Notify when a session ends", isOn: Binding(get: { model.settings.notifyWhenSessionEnds }, set: { model.updateEndNotification($0) }))
                Text("LidGuard asks for notification permission only when a session ends and notifications are enabled.").font(.caption).foregroundStyle(.secondary)
            }
            Section("LidGuard") {
                Button(model.settings.launchAtLogin ? "Turn off Launch at Login" : "Turn on Launch at Login") { model.updateLaunchAtLogin(!model.settings.launchAtLogin) }
                Picker("Automatic idle behavior", selection: Binding(get: { model.settings.idleAwakePreference }, set: { selection in
                    if selection == .alwaysBestEffort { showingAlwaysAcknowledgement = true }
                    else { model.updateIdleAwakePreference(selection) }
                })) { Text("Ask every time").tag(IdleAwakePreference.askEveryTime); Text("Always use best-effort keep-awake").tag(IdleAwakePreference.alwaysBestEffort); Text("Allow locking").tag(IdleAwakePreference.allowLocking) }
                Text("Best effort prevents automatic idle sleep only; it cannot override FileVault, MDM, manual Lock Screen, or lid password policy.").font(.caption).foregroundStyle(.secondary)
                if let message = model.platformMessage { Text(message).font(.caption).foregroundStyle(.red) }
                if let notice = model.idleAwakeRecoveryNotice { Text(notice).font(.caption).foregroundStyle(.orange) }
                LabeledContent("Global shortcut") { Text("Not configured — no third-party shortcut service is used.").foregroundStyle(.secondary) }
            }
            Section("Helper") { Text("The helper changes lid sleep only after you deliberately approve it in System Settings.").font(.caption).foregroundStyle(.secondary); Button("Open Login Items Settings") { PrivilegedHelperRegistration().openSystemSettings() } }
        }.formStyle(.grouped).padding()
        .alert("Use best-effort keep-awake by default?", isPresented: $showingAlwaysAcknowledgement) {
            Button("Use Best-Effort Keep-Awake") { model.updateIdleAwakePreference(.alwaysBestEffort) }
            Button("Cancel", role: .cancel) {}
        } message: { Text("This only helps with automatic idle sleep. Closing the lid can still lock this Mac, and manual Lock Screen always remains available.") }
    }
}
