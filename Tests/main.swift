import AppKit
import Carbon

var checks = 0
func expect(_ condition: @autoclosure () -> Bool, _ message: String) {
    guard condition() else { fatalError(message) }
    checks += 1
}
final class Device: KeyboardDevice {
    let registryID = "keyboard"
    var mappings: [Mapping] = []
    var fail = false
    func readMappings() throws -> [Mapping] { mappings }
    func writeMappings(_ value: [Mapping]) throws {
        if fail { throw KeyboardError.write }
        mappings = value
    }
}
let suite = "io.gksdud.tests.\(UUID().uuidString)"
let defaults = UserDefaults(suiteName: suite)!
defer { defaults.removePersistentDomain(forName: suite) }
let device = Device()
let unrelated: Mapping = [sourceField: 123, targetField: 456]
device.mappings = [unrelated]
let mappings = KeyboardMapping(defaults: defaults, bootID: "boot", discover: { [device] })
try mappings.reconcile(enabled: true)
expect(destination(device.mappings, source: SwitchKey.capsLock) == SwitchKey.function, "Caps remaps to F19")
expect(device.mappings.contains(unrelated), "Unrelated mapping is preserved")
try mappings.reconcile(enabled: true)
expect(device.mappings.count == 2, "Repair is idempotent")
let restarted = KeyboardMapping(defaults: defaults, bootID: "boot", discover: { [device] })
try restarted.reconcile(enabled: false)
expect(device.mappings == [unrelated], "Relaunch can restore the previous process's mapping")
try mappings.reconcile(enabled: true)
device.mappings = replacingCapsLock(in: device.mappings, with: 999)
try mappings.reconcile(enabled: false)
expect(destination(device.mappings, source: SwitchKey.capsLock) == 999, "Quit preserves an external edit")
do { try mappings.reconcile(enabled: true); fatalError("Conflict must be refused") } catch { checks += 1 }
device.mappings = [unrelated]
device.fail = true
do { try mappings.reconcile(enabled: true); fatalError("Write failure must surface") } catch { checks += 1 }
device.fail = false
try mappings.reconcile(enabled: false)
expect(device.mappings == [unrelated], "A failed write is safely restored")
device.mappings = [[sourceField: NSNumber(value: SwitchKey.capsLock), targetField: NSNumber(value: SwitchKey.capsLock)]]
try mappings.reconcile(enabled: true)
try mappings.reconcile(enabled: false)
expect(destination(device.mappings, source: SwitchKey.capsLock) == SwitchKey.capsLock, "An explicit original identity mapping is restored")

let initial: [String: Any] = ["enabled": true, "value": ["type": "standard", "parameters": [49, 49, 262144]]]
var shortcuts: [String: Any] = ["60": initial]
var activations = 0
var failActivation = false
let store = ShortcutStore(read: { shortcuts }, write: { shortcuts = $0 }, activate: {
    activations += 1
    if failActivation { throw SetupError.shortcut }
})
let shortcut = InputShortcut(defaults: defaults, store: store)
try shortcut.apply()
expect(InputShortcut.owns(shortcuts["60"]), "Native F19 shortcut is installed before a physical key changes")
try shortcut.apply()
expect(activations == 1, "A running app does not continually write system preferences")
try shortcut.restore()
expect(NSDictionary(dictionary: shortcuts["60"] as! [String: Any]).isEqual(to: initial), "The native shortcut is restored on exit")
try shortcut.apply()
shortcuts["60"] = ["enabled": false]
try shortcut.restore()
expect((shortcuts["60"] as? [String: Any])?["enabled"] as? Bool == false, "User shortcut edits survive quit")
shortcuts = [:]
failActivation = true
do { try shortcut.apply(); fatalError("Activation failure must surface") } catch { checks += 1 }
failActivation = false
try shortcut.apply()
try shortcut.restore()
expect(shortcuts["60"] == nil, "Retry restores a missing original shortcut")

var gate = PressGate()
expect(gate.press(repeated: false), "First key-down switches immediately")
expect(!gate.press(repeated: true), "Holding Caps Lock does not repeatedly switch")
expect(!gate.press(repeated: false), "Duplicate down is suppressed")
gate.release()
expect(gate.press(repeated: false), "Next press switches again")
let event = CGEvent(keyboardEventSource: nil, virtualKey: CGKeyCode(SwitchKey.keyCode), keyDown: true)!
event.flags = [.maskCommand, .maskAlternate, .maskSecondaryFn]
let pulse = switchPulse(from: event, marker: 900)!
expect(pulse.0.type == .keyDown && pulse.1.type == .keyUp, "Both native events are sent at key-down")
expect(!pulse.0.flags.contains(.maskCommand) && !pulse.0.flags.contains(.maskAlternate), "Held modifiers do not alter the shortcut")
expect(pulse.0.getIntegerValueField(.eventSourceUserData) == 900, "Synthetic events cannot recurse")
let textEvent = CGEvent(keyboardEventSource: nil, virtualKey: 0, keyDown: true)!
expect(switchPulse(from: textEvent, marker: 900) == nil, "Text keys are not intercepted or buffered")
let ko = InputSource(id: "ko", language: "ko", mode: nil, bundle: nil, layout: false)
let en = InputSource(id: "en", language: "en", mode: nil, bundle: nil, layout: true)
let ja = InputSource(id: "ja", language: "ja", mode: nil, bundle: nil, layout: false)
expect(alternateSource(current: en, available: [ja, en, ko], history: [ja.id]) == ko, "English switches only to Korean")
expect(alternateSource(current: ko, available: [ja, en, ko], history: [ja.id]) == en, "Korean switches only to English")
expect(alternateSource(current: ko, available: [ja, ko], history: []) == nil, "A missing input source does not switch to another language")
expect(!selectSourcesInHelpers(["invalid"], executable: URL(fileURLWithPath: "/does-not-exist"), canContinue: { true }), "A missing helper fails explicitly")
let helper = URL(fileURLWithPath: CommandLine.arguments[1])
expect(!selectSourcesInHelpers(["invalid-source"], executable: helper, canContinue: { true }), "The packaged helper rejects an unavailable source")
let app = NSApplication.shared
app.setActivationPolicy(.accessory)
app.finishLaunching()
if ProcessInfo.processInfo.environment["GKSDUD_TEST_HOTKEY"] == "1" {
    let hotKey = InputHotKey()
    var presses = 0
    try hotKey.register { presses += 1 }
    func sendHotKey(_ kind: Int) {
        var event: EventRef?
        var id = InputHotKey.id
        precondition(CreateEvent(nil, OSType(kEventClassKeyboard), UInt32(kind), 0, 0, &event) == noErr)
        defer { ReleaseEvent(event) }
        precondition(SetEventParameter(event, EventParamName(kEventParamDirectObject),
                     EventParamType(typeEventHotKeyID), MemoryLayout<EventHotKeyID>.size, &id) == noErr)
        _ = SendEventToEventTarget(event, GetApplicationEventTarget())
    }
    sendHotKey(kEventHotKeyPressed)
    sendHotKey(kEventHotKeyPressed)
    expect(presses == 1, "Hotkey suppresses repeated keydown")
    sendHotKey(kEventHotKeyReleased)
    sendHotKey(kEventHotKeyPressed)
    expect(presses == 2, "Hotkey switches on the next press")
    hotKey.unregister()
    sendHotKey(kEventHotKeyPressed)
    expect(presses == 2 && !hotKey.active, "No callback after stopping")
    try hotKey.register { presses += 1 }
    sendHotKey(kEventHotKeyPressed)
    expect(presses == 3, "Hotkey works again after wake")
    hotKey.unregister()
}
let ui = PermissionWindow()
ui.update(.permission)
expect(ui.window.contentView!.bounds.size == NSSize(width: 320, height: 240), "Compact setup window")
ui.update(.ready)
expect(ui.state == .ready, "Ready follows actual engine startup")
let column = ui.window.contentView!.subviews.compactMap { $0 as? NSStackView }.first!
let login = column.arrangedSubviews.compactMap { $0 as? NSButton }.first { $0.title == "로그인 시 자동 실행" }!
var requestedLogin: Bool?
ui.onLoginChange = { requestedLogin = $0 }
ui.updateLoginItem(enabled: false, requiresApproval: false)
expect(login.state == .off && requestedLogin == nil, "Reading system login status does not register a login item")
login.performClick(nil)
expect(requestedLogin == true, "Checking the login option requests registration")
ui.updateLoginItem(enabled: true, requiresApproval: true)
expect(login.state == .on && login.title.contains("승인 필요"), "Pending system approval is visible")
login.performClick(nil)
expect(requestedLogin == false, "Unchecking the login option requests removal")
ui.updateLoginItem(enabled: false, requiresApproval: false)
expect(login.state == .off, "External login item changes are reflected")

if CommandLine.arguments.count > 2 {
    let output = URL(fileURLWithPath: CommandLine.arguments[2])
    try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
    for (name, appearance) in [("light", NSAppearance.Name.aqua), ("dark", NSAppearance.Name.darkAqua)] {
        ui.window.appearance = NSAppearance(named: appearance)
        ui.update(.permission)
        let view = ui.window.contentView!
        ui.window.orderFront(nil)
        RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.1))
        view.layoutSubtreeIfNeeded()
        view.wantsLayer = true
        view.effectiveAppearance.performAsCurrentDrawingAppearance {
            view.layer?.backgroundColor = NSColor.windowBackgroundColor.cgColor
        }
        view.displayIfNeeded()
        if let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) {
            view.cacheDisplay(in: view.bounds, to: rep)
            try rep.representation(using: .png, properties: [:])!.write(to: output.appendingPathComponent("setup-\(name).png"))
        }
    }
}
print("PASS: \(checks) checks — restore, conflicts, restart, failed writes, native pulse, Korean/English-only switching, packaged helper, setup states")
