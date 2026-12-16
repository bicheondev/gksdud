import AppKit
import ServiceManagement
import Carbon
import OSLog

final class AppDelegate: NSObject, NSApplicationDelegate {
    private let engine = SwitchEngine()
    private let setup = PermissionWindow()
    private let log = Logger(subsystem: "io.gksdud.inputswitch", category: "lifecycle")
    private var timer: Timer?
    private var observers: [NSObjectProtocol] = []
    private var signals: [DispatchSourceSignal] = []
    private var busy = false
    private var away = false
    private var lastProblem: String?
    private var lastSetupState: SetupState?

    func applicationDidFinishLaunching(_ notification: Notification) {
        let menu = NSMenu(), appItem = NSMenuItem(), appMenu = NSMenu()
        appMenu.addItem(withTitle: "gksdud 종료", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appItem.submenu = appMenu; menu.addItem(appItem); NSApp.mainMenu = menu
        setup.onLoginChange = { [weak self] enabled in
            do {
                if enabled { try SMAppService.mainApp.register() }
                else { try SMAppService.mainApp.unregister() }
                self?.refreshLoginItem()
                if SMAppService.mainApp.status == .requiresApproval {
                    SMAppService.openSystemSettingsLoginItems()
                }
            } catch {
                self?.refreshLoginItem()
                self?.show(error)
            }
        }
        refreshLoginItem()
        setup.onAction = { [weak self] in self?.performSetupAction() }
        engine.onError = { [weak self] error in self?.show(error) }
        for name in ["com.apple.screenIsLocked", "com.apple.screenIsUnlocked"] {
            observers.append(DistributedNotificationCenter.default().addObserver(forName: Notification.Name(name), object: nil, queue: .main) { [weak self] note in
                self?.away = note.name.rawValue == "com.apple.screenIsLocked"
                self?.reconcile()
            })
        }
        let workspace = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.willSleepNotification, NSWorkspace.sessionDidResignActiveNotification] {
            observers.append(workspace.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in self?.away = true; self?.reconcile() })
        }
        for name in [NSWorkspace.didWakeNotification, NSWorkspace.sessionDidBecomeActiveNotification] {
            observers.append(workspace.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in self?.away = false; self?.reconcile() })
        }
        observers.append(DistributedNotificationCenter.default().addObserver(forName: Notification.Name(kTISNotifyEnabledKeyboardInputSourcesChanged as String), object: nil, queue: .main) { [weak self] _ in self?.engine.sources.reload(); self?.reconcile() })
        for number in [SIGTERM, SIGINT] {
            signal(number, SIG_IGN)
            let source = DispatchSource.makeSignalSource(signal: number, queue: .main)
            source.setEventHandler { NSApp.terminate(nil) }
            source.resume(); signals.append(source)
        }
        timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in self?.reconcile() }
        timer?.tolerance = 0.2
        RunLoop.main.add(timer!, forMode: .common)
        reconcile()
    }
    private func refreshLoginItem() {
        let status = SMAppService.mainApp.status
        setup.updateLoginItem(enabled: status == .enabled || status == .requiresApproval,
                              requiresApproval: status == .requiresApproval)
    }
    private func reconcile() {
        guard !busy else { return }
        busy = true; defer { busy = false }
        let trusted = AXIsProcessTrusted()
        let canPost = CGPreflightPostEventAccess()
        guard trusted && canPost && !away else {
            do { try engine.stop() } catch { show(error); return }
            if away { return }
            let state: SetupState = trusted ? .eventAccess : .permission
            setup.update(state)
            if lastSetupState != state { setup.show() }
            lastSetupState = state
            return
        }
        do {
            try restorePreviousBuild()
            try engine.start()
            if engine.ready {
                lastProblem = nil
                setup.update(.ready)
                if lastSetupState != .ready { setup.hide() }
                lastSetupState = .ready
            }
        } catch { show(error) }
    }
    private func show(_ error: Error) {
        let message = error.localizedDescription
        log.error("Setup: \(message, privacy: .public)")
        setup.update(.problem(message))
        if lastProblem != message { setup.show(); lastProblem = message }
    }
    private func performSetupAction() {
        switch setup.state {
        case .permission, .eventAccess:
            _ = AXIsProcessTrustedWithOptions([kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary)
            if AXIsProcessTrusted(), !CGPreflightPostEventAccess() { _ = CGRequestPostEventAccess() }
            NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!)
        case .ready: setup.hide()
        default: lastProblem = nil; reconcile()
        }
    }
    func applicationDidBecomeActive(_ notification: Notification) { refreshLoginItem(); reconcile() }
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        reconcile()
        refreshLoginItem()
        setup.show()
        return false
    }
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard !busy else { return .terminateCancel }
        busy = true; defer { busy = false }
        do {
            try engine.stop()
            timer?.invalidate()
            return .terminateNow
        } catch {
            show(error)
            return .terminateCancel
        }
    }
}
