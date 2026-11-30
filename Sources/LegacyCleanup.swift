import Foundation

// Retire the undo journal from the earlier settings-based build before taking new ownership.
// Only mappings that still match that journal may be touched.
func restorePreviousBuild(defaults: UserDefaults = .standard, store: ShortcutStore = .system,
                          devices: () throws -> [KeyboardDevice] = HIDKeyboardDevice.discover) throws {
    guard let records = defaults.dictionary(forKey: "records") as? [String: [String: String]] else { return }
    var remaining = records
    for device in try devices() {
        guard let record = records[device.registryID], let source = record["source"].flatMap(UInt64.init),
              let target = record["target"].flatMap(UInt64.init) else { continue }
        let mappings = try device.readMappings()
        if destination(mappings, source: source) == target {
            var restored = mappings.filter { $0[sourceField]?.uint64Value != source }
            if let original = record["original"].flatMap(UInt64.init) {
                restored.append([sourceField: NSNumber(value: source), targetField: NSNumber(value: original)])
            }
            try device.writeMappings(restored)
            guard destination(try device.readMappings(), source: source) == record["original"].flatMap(UInt64.init) else {
                throw KeyboardError.verification
            }
        }
        remaining.removeValue(forKey: device.registryID)
        defaults.set(remaining, forKey: "records")
    }
    // Disconnected services keep their journal until they reconnect. Never retire the shortcut first.
    guard remaining.isEmpty else { return }
    if defaults.bool(forKey: "shortcutBackedUp") {
        var shortcuts = store.read()
        if InputShortcut.owns(shortcuts["60"]) {
            shortcuts["60"] = defaults.object(forKey: "originalShortcut")
            try store.write(shortcuts)
            try store.activate()
        }
    }
    for key in ["records", "shortcutBackedUp", "originalShortcut", "managedShortcutKeyCode", "shortcutRestorePending"] {
        defaults.removeObject(forKey: key)
    }
}
