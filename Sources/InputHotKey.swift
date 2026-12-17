import Carbon

// Register only F19. This route needs neither an event tap nor synthetic events.
final class InputHotKey {
    private var handler: EventHandlerRef?
    private var key: EventHotKeyRef?
    private var gate = PressGate()
    private var action: (() -> Void)?
    static let id = EventHotKeyID(signature: 0x474B5344, id: 1) // GKSD
    var active: Bool { key != nil }

    func register(_ action: @escaping () -> Void) throws {
        guard !active else { return }
        let types = [kEventHotKeyPressed, kEventHotKeyReleased].map {
            EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32($0))
        }
        let target = GetApplicationEventTarget()
        let status = InstallEventHandler(target, { _, event, context in
            guard let event, let context else { return OSStatus(eventNotHandledErr) }
            return Unmanaged<InputHotKey>.fromOpaque(context).takeUnretainedValue().handle(event)
        }, types.count, types, Unmanaged.passUnretained(self).toOpaque(), &handler)
        guard status == noErr else { throw SetupError.eventTap }
        guard RegisterEventHotKey(UInt32(SwitchKey.keyCode), 0, Self.id, target, 0, &key) == noErr else {
            unregister()
            throw SetupError.shortcutConflict
        }
        self.action = action
    }

    private func handle(_ event: EventRef) -> OSStatus {
        var id = EventHotKeyID()
        guard GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                                nil, MemoryLayout<EventHotKeyID>.size, nil, &id) == noErr,
              id.signature == Self.id.signature, id.id == Self.id.id else { return OSStatus(eventNotHandledErr) }
        if GetEventKind(event) == kEventHotKeyReleased { gate.release() }
        else if gate.press(repeated: false) { action?() }
        return noErr
    }

    func unregister() {
        if let key { UnregisterEventHotKey(key) }
        if let handler { RemoveEventHandler(handler) }
        key = nil
        handler = nil
        gate.release()
        action = nil
    }

    deinit { unregister() }
}
