import SwiftUI
import AppKit
import Combine
import OSLog

@main
struct LidGuardApp: App {
    @NSApplicationDelegateAdaptor(LidGuardAppDelegate.self) private var appDelegate

    var body: some Scene {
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
    private var settingsWindow: NSWindow?
    private var statusItem: NSStatusItem?
    private let menuPopover = NSPopover()
    private var statusSubscription: AnyCancellable?
    private var setupWindowIsFirstRun = false
    private let oneMinuteTestRequested = ProcessInfo.processInfo.arguments.contains("--test-one-minute")
    func applicationDidFinishLaunching(_ notification: Notification) {
        installStatusItem()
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

    private func installStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.autosaveName = "LidGuardStatusItem"
        item.isVisible = true
        item.button?.target = self
        item.button?.action = #selector(showMenu)
        statusItem = item
        menuPopover.behavior = .transient
        menuPopover.contentViewController = NSHostingController(rootView: LidGuardMenu(
            model: model,
            helperSetup: helperSetup,
            openSetup: { [weak self] in self?.showSetupWindow() },
            openSettings: { [weak self] in self?.showSettingsWindow() }
        ))
        statusSubscription = model.$state.sink { [weak self] state in
            let symbol: String
            switch state {
            case .active: symbol = "cup.and.saucer.fill"
            case .external, .untrackedAppOwned: symbol = "exclamationmark.triangle"
            case .helperUnavailable, .error: symbol = "exclamationmark.triangle.fill"
            case .inactive, .working: symbol = "cup.and.saucer"
            }
            let image = NSImage(systemSymbolName: symbol, accessibilityDescription: "LidGuard")
                ?? NSImage(systemSymbolName: "cup.and.saucer", accessibilityDescription: "LidGuard")
            image?.isTemplate = true
            self?.statusItem?.button?.image = image
            self?.statusItem?.button?.title = image == nil ? "LG" : ""
            self?.statusItem?.button?.toolTip = "LidGuard: \(state.title)"
        }
    }

    @objc private func showMenu() {
        guard let button = statusItem?.button else { return }
        if menuPopover.isShown { menuPopover.performClose(nil); return }
        NSApp.activate(ignoringOtherApps: true)
        menuPopover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        statusItem?.isVisible = true
        showSettingsWindow()
        return true
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        guard urls.contains(where: { $0.scheme == "lidguard" && $0.host == "toggle" }) else { return }
        Task { [model] in await model.toggleIndefiniteSession() }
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

    func showSettingsWindow() {
        if let settingsWindow {
            settingsWindow.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 480, height: 430),
            styleMask: [.titled, .closable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.title = "LidGuard Settings"
        window.contentViewController = NSHostingController(
            rootView: LidGuardSettingsView(model: model)
                .frame(minWidth: 480, minHeight: 430)
        )
        window.contentMinSize = NSSize(width: 480, height: 360)
        window.setContentSize(NSSize(width: 480, height: 430))
        window.isRestorable = false
        window.isReleasedWhenClosed = false
        window.center()
        settingsWindow = window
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
            .fontWeight(isActive ? .semibold : .regular)
            .accessibilityLabel("LidGuard: \(model.state.title)")
    }

    private var isActive: Bool {
        if case .active = model.state { return true }
        return false
    }

    private var symbol: String {
        switch model.state {
        case .active: "cup.and.saucer.fill"
        case .external, .untrackedAppOwned: "exclamationmark.laptopcomputer"
        case .helperUnavailable, .error: "laptopcomputer.slash"
        case .inactive, .working: "cup.and.saucer"
        }
    }
}

private struct LidGuardMenu: View {
    @ObservedObject var model: LidGuardMenuModel
    @ObservedObject var helperSetup: HelperSetupController
    let openSetup: () -> Void
    let openSettings: () -> Void
    @State private var showingCustomDuration = false
    @State private var showingUntilTime = false
    @State private var showingRestoreConfirmation = false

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
        .sheet(isPresented: $showingCustomDuration) { CustomDurationSheet { seconds in start(.custom(seconds: seconds)) } }
        .sheet(isPresented: $showingUntilTime) { UntilTimeSheet { date in start(.until(date)) } }
        .task { helperSetup.refreshStatus(using: model) }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            helperSetup.refreshStatus(using: model)
        }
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
            Button("Keep awake until ended") { start(.indefinite) }.buttonStyle(.plain).font(.subheadline).padding(.horizontal, 14).frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var actionRows: some View {
        VStack(spacing: 3) {
            helperSetupAction
            if case .active = model.state {
                actionButton("End Session") { Task { await model.endSession() } }.keyboardShortcut(".", modifiers: .command)
            } else if model.state.offersRestoreNormalSleep {
                actionButton("Restore Normal Sleep", tint: .red) { showingRestoreConfirmation = true }
            }
            actionButton("Settings…") {
                openSettings()
            }.keyboardShortcut(",", modifiers: .command)
            Divider().padding(.vertical, 3)
            actionButton("Quit LidGuard") { NSApplication.shared.terminate(nil) }.keyboardShortcut("q", modifiers: .command)
        }
    }

    @ViewBuilder
    private var helperSetupAction: some View {
        if helperSetup.localHelperReachable {
            helperSetupDetail("LidGuard Helper is enabled.")
        } else {
            actionButton(helperSetup.status == .requiresApproval ? "Approve LidGuard…" : "Enable LidGuard…") { openSetup() }
            helperSetupDetail(helperSetup.status == .requiresApproval ? "macOS is waiting for approval." : "One-time helper setup is required.")
        }
        if let message = helperSetup.message { helperSetupDetail(message, tint: .red) }
    }

    private func preset(_ title: String, _ duration: SessionDuration) -> some View {
        Button(title) { start(duration) }.buttonStyle(.bordered).controlSize(.small).frame(maxWidth: .infinity).accessibilityLabel("Keep awake for \(title)")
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
    private func start(_ duration: SessionDuration) { Task { await model.start(duration) } }
    private func activeDetail(_ base: String) -> String { model.idleAwakeRecoveryNotice.map { "\(base) \($0)" } ?? base }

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
            localHelperReachable = await model.refresh()
            if localHelperReachable {
                status = .enabled
                message = nil
            }
            completion?(localHelperReachable)
        }
    }

    func enable(using model: LidGuardMenuModel) {
        let registration = PrivilegedHelperRegistration()
        message = nil
        do {
            switch registration.status {
            case .notRegistered:
                try registration.register()
            case .requiresApproval:
                registration.openSystemSettings()
            case .enabled:
                break
            case .notFound:
                message = "This copy of LidGuard does not contain its helper. Rebuild the signed Release app."
                return
            }
            status = registration.status
            if status == .requiresApproval {
                message = "Approve LidGuard in Login Items, then return here."
                registration.openSystemSettings()
            }
            refreshStatus(using: model)
        } catch {
            message = "LidGuard could not enable its helper. Build and open the signed Release app, then try again."
            status = registration.status
        }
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
                        Button(helperSetup.status == .requiresApproval ? "Open Approval Settings" : "Enable LidGuard") {
                            helperSetup.enable(using: model)
                        }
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
        case .requiresApproval:
            "Approve LidGuard in Login Items. macOS requires this one-time confirmation."
        case .notFound:
            "This app does not contain its helper. Build and open the signed Release app."
        default:
            "Enable the helper included inside LidGuard. macOS may ask for administrator approval."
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
                Text("During a session, LidGuard prevents lid sleep and automatic idle sleep. macOS can still lock because of FileVault, device management, manual Lock Screen, or password policy.").font(.caption).foregroundStyle(.secondary)
                if let message = model.platformMessage { Text(message).font(.caption).foregroundStyle(.red) }
                if let notice = model.idleAwakeRecoveryNotice { Text(notice).font(.caption).foregroundStyle(.orange) }
                LabeledContent("Global shortcut") { Text("Not configured — no third-party shortcut service is used.").foregroundStyle(.secondary) }
            }
            Section("Helper") { Text("The helper changes lid sleep only after you deliberately approve it in System Settings.").font(.caption).foregroundStyle(.secondary); Button("Open Login Items Settings") { PrivilegedHelperRegistration().openSystemSettings() } }
        }.formStyle(.grouped).padding()
    }
}
