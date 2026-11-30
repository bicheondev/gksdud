import Foundation

struct ShortcutStore {
    var read: () -> [String: Any]
    var write: ([String: Any]) throws -> Void
    var activate: () throws -> Void

    static let system = ShortcutStore(read: {
        let domain = "com.apple.symbolichotkeys" as CFString
        CFPreferencesAppSynchronize(domain)
        return CFPreferencesCopyAppValue("AppleSymbolicHotKeys" as CFString, domain) as? [String: Any] ?? [:]
    }, write: { shortcuts in
        let domain = "com.apple.symbolichotkeys" as CFString
        CFPreferencesSetAppValue("AppleSymbolicHotKeys" as CFString, shortcuts as CFDictionary, domain)
        guard CFPreferencesAppSynchronize(domain) else { throw SetupError.shortcut }
    }, activate: {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/System/Library/PrivateFrameworks/SystemAdministration.framework/Resources/activateSettings")
        process.arguments = ["-u", "-virtualSession"]
        try process.run()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { throw SetupError.shortcut }
    })
}

enum SetupError: LocalizedError {
    case shortcut, shortcutConflict, inputSources, eventTap, selection, login
    var errorDescription: String? {
        switch self {
        case .shortcut: return "입력 소스 단축키를 적용하지 못했습니다"
        case .shortcutConflict: return "시스템 단축키에서 F19 사용을 해제해 주세요"
        case .inputSources: return "시스템 설정에서 한국어와 영어 입력 소스를 추가해 주세요"
        case .eventTap: return "키보드 권한을 반영하려면 앱을 다시 실행해 주세요"
        case .selection: return "입력 소스를 전환하지 못했습니다"
        case .login: return "로그인 항목에서 gksdud를 허용해 주세요"
        }
    }
}

final class InputShortcut {
    private let defaults: UserDefaults
    private let store: ShortcutStore
    private var busy = false
    init(defaults: UserDefaults = .standard, store: ShortcutStore = .system) {
        self.defaults = defaults; self.store = store
    }
    static func owns(_ value: Any?) -> Bool {
        guard let entry = value as? [String: Any], (entry["enabled"] as? NSNumber)?.boolValue == true,
              let body = entry["value"] as? [String: Any], body["type"] as? String == "standard",
              let values = body["parameters"] as? [NSNumber], values.count == 3 else { return false }
        return values[0] == 65535 && values[1].int64Value == SwitchKey.keyCode
            && [0, 0x800000].contains(values[2].intValue)
    }
    func apply() throws {
        guard !busy else { return }
        busy = true; defer { busy = false }
        var shortcuts = store.read()
        if Self.owns(shortcuts["60"]), defaults.bool(forKey: "shortcut.owned") {
            if defaults.bool(forKey: "shortcut.pending") { try store.activate(); defaults.set(false, forKey: "shortcut.pending") }
            return
        }
        for (key, value) in shortcuts where key != "60" {
            guard let entry = value as? [String: Any], (entry["enabled"] as? NSNumber)?.boolValue == true,
                  let body = entry["value"] as? [String: Any], let values = body["parameters"] as? [NSNumber], values.count == 3 else { continue }
            if values[1].int64Value == SwitchKey.keyCode && [0, 0x800000].contains(values[2].intValue) {
                throw SetupError.shortcutConflict
            }
        }
        if !defaults.bool(forKey: "shortcut.owned") || !Self.owns(shortcuts["60"]) {
            defaults.set(shortcuts["60"], forKey: "shortcut.undo")
            defaults.set(true, forKey: "shortcut.owned")
        }
        shortcuts["60"] = ["enabled": true, "value": ["type": "standard", "parameters": [65535, SwitchKey.keyCode, 0]]] as [String: Any]
        defaults.set(true, forKey: "shortcut.pending")
        try store.write(shortcuts)
        try store.activate()
        defaults.set(false, forKey: "shortcut.pending")
    }
    func restore() throws {
        guard !busy, defaults.bool(forKey: "shortcut.owned") else { return }
        busy = true; defer { busy = false }
        var shortcuts = store.read()
        if Self.owns(shortcuts["60"]) {
            shortcuts["60"] = defaults.object(forKey: "shortcut.undo")
            defaults.set(true, forKey: "shortcut.restoring")
            try store.write(shortcuts)
            try store.activate()
        } else if defaults.bool(forKey: "shortcut.restoring") { try store.activate() }
        for key in ["shortcut.owned", "shortcut.undo", "shortcut.pending", "shortcut.restoring"] { defaults.removeObject(forKey: key) }
    }
}
