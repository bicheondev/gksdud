import AppKit
import Carbon

struct PressGate {
    private(set) var held = false
    mutating func press(repeated: Bool) -> Bool {
        guard !held, !repeated else { return false }
        held = true; return true
    }
    mutating func release() { held = false }
}

func switchPulse(from event: CGEvent, marker: Int64) -> (CGEvent, CGEvent)? {
    guard event.type == .keyDown, event.getIntegerValueField(.keyboardEventKeycode) == SwitchKey.keyCode,
          let down = event.copy(), let up = event.copy() else { return nil }
    down.type = .keyDown; up.type = .keyUp
    for pulse in [down, up] {
        pulse.flags = event.flags.intersection([.maskSecondaryFn, .maskNumericPad])
        pulse.setIntegerValueField(.keyboardEventAutorepeat, value: 0)
        pulse.setIntegerValueField(.eventSourceUserData, value: marker)
    }
    return (down, up)
}

final class SwitchEngine {
    private let mappings: KeyboardMapping
    private let shortcut: InputShortcut
    let sources = InputSources()
    private var tap: CFMachPort?
    private var runLoopSource: CFRunLoopSource?
    private var gate = PressGate()
    private let marker = Int64.random(in: 1...Int64.max)
    private var busy = false
    private var running = false
    var onError: ((Error) -> Void)?
    private let hotKey = InputHotKey()
    var ready: Bool { running && (hotKey.active || tap.map { CGEvent.tapIsEnabled(tap: $0) } == true) }

    init(mappings: KeyboardMapping = KeyboardMapping(), shortcut: InputShortcut = InputShortcut()) {
        self.mappings = mappings; self.shortcut = shortcut
    }
    func start(canPost: Bool) throws {
        guard !busy else { return }
        sources.reload()
        let useHotKey = !canPost
        if running && (useHotKey != hotKey.active || !sources.ready) { try stop() }
        busy = true; defer { busy = false }
        guard sources.ready else { throw SetupError.inputSources }
        if ready { _ = try mappings.reconcile(enabled: true); return }
        do {
            if canPost {
                try createTap()
                try shortcut.apply()
            } else {
                // Keep the user's system shortcut intact when we cannot send events.
                try shortcut.restore()
                try hotKey.register { [weak self] in
                    guard let self, self.running else { return }
                    do { try self.sources.selectAlternate() }
                    catch { self.onError?(error) }
                }
            }
            let count = try mappings.reconcile(enabled: true)
            running = true
            if count == 0 { throw KeyboardError.enumeration }
        } catch {
            // Restore keys before the shortcut, so a partially configured keyboard never loses Caps Lock.
            running = false
            do {
                try mappings.reconcile(enabled: false)
                try shortcut.restore()
            } catch {
                // Leave F19's native shortcut intact if a device could not be restored.
                onError?(error)
            }
            removeHandlers()
            throw error
        }
    }
    func stop() throws {
        guard !busy else { return }
        busy = true; defer { busy = false }
        running = false
        try mappings.reconcile(enabled: false)
        try shortcut.restore()
        removeHandlers()
    }
    private func removeHandlers() {
        hotKey.unregister()
        if let runLoopSource { CFRunLoopRemoveSource(CFRunLoopGetMain(), runLoopSource, .commonModes) }
        if let tap { CFMachPortInvalidate(tap) }
        tap = nil; runLoopSource = nil; gate.release()
    }
    private func createTap() throws {
        if let tap { CGEvent.tapEnable(tap: tap, enable: true); return }
        let events = (CGEventMask(1) << CGEventType.keyDown.rawValue) | (CGEventMask(1) << CGEventType.keyUp.rawValue)
        guard let port = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
                                          eventsOfInterest: events, callback: { _, type, event, context in
            guard let context else { return Unmanaged.passUnretained(event) }
            return Unmanaged<SwitchEngine>.fromOpaque(context).takeUnretainedValue().handle(type, event)
        }, userInfo: Unmanaged.passUnretained(self).toOpaque()), let source = CFMachPortCreateRunLoopSource(nil, port, 0) else {
            throw SetupError.eventTap
        }
        tap = port; runLoopSource = source
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: port, enable: true)
    }
    private func handle(_ type: CGEventType, _ event: CGEvent) -> Unmanaged<CGEvent>? {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            gate.release()
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
            return Unmanaged.passUnretained(event)
        }
        guard running, event.getIntegerValueField(.eventSourceUserData) != marker,
              event.getIntegerValueField(.keyboardEventKeycode) == SwitchKey.keyCode else { return Unmanaged.passUnretained(event) }
        if type == .keyUp { gate.release(); return nil }
        guard type == .keyDown else { return Unmanaged.passUnretained(event) }
        guard gate.press(repeated: event.getIntegerValueField(.keyboardEventAutorepeat) != 0) else { return nil }
        guard let pulse = switchPulse(from: event, marker: marker) else { return Unmanaged.passUnretained(event) }
        let owner = NSWorkspace.shared.frontmostApplication?.processIdentifier
        do {
            try sources.prepareSwitch {
                NSWorkspace.shared.frontmostApplication?.processIdentifier == owner
            }
            pulse.0.post(tap: .cghidEventTap)
            pulse.1.post(tap: .cghidEventTap)
        } catch {
            DispatchQueue.main.async { [weak self] in self?.onError?(error) }
        }
        return nil
    }
}
