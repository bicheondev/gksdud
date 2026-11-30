import Foundation
import Darwin

typealias Mapping = [String: NSNumber]
let sourceField = "HIDKeyboardModifierMappingSrc"
let targetField = "HIDKeyboardModifierMappingDst"

enum SwitchKey {
    static let capsLock: UInt64 = 0x700000039
    static let function: UInt64 = 0x70000006e // F19 bypasses the hardware Caps Lock delay.
    static let keyCode: Int64 = 80
}

enum KeyboardError: LocalizedError {
    case enumeration, read, write, verification, conflict
    var errorDescription: String? {
        switch self {
        case .enumeration: return "키보드를 확인하지 못했습니다"
        case .read: return "키보드 매핑을 읽지 못했습니다"
        case .write, .verification: return "키보드 매핑을 적용하지 못했습니다"
        case .conflict: return "Caps Lock 또는 F19를 다른 앱이 사용 중입니다"
        }
    }
}

struct MappingBackup: Codable {
    let original: UInt64?
}

func destination(_ mappings: [Mapping], source: UInt64) -> UInt64? {
    mappings.first { $0[sourceField]?.uint64Value == source }?[targetField]?.uint64Value
}

func replacingCapsLock(in mappings: [Mapping], with target: UInt64?) -> [Mapping] {
    var result = mappings.filter { $0[sourceField]?.uint64Value != SwitchKey.capsLock }
    if let target { result.append([sourceField: NSNumber(value: SwitchKey.capsLock), targetField: NSNumber(value: target)]) }
    return result
}

final class KeyboardMapping {
    private let defaults: UserDefaults
    private let discover: () throws -> [KeyboardDevice]
    private var backups: [String: MappingBackup]
    private var busy = false

    init(defaults: UserDefaults = .standard, bootID: String? = KeyboardMapping.bootID(),
         discover: @escaping () throws -> [KeyboardDevice] = HIDKeyboardDevice.discover) {
        self.defaults = defaults
        self.discover = discover
        let sameBoot = bootID != nil && defaults.string(forKey: "mapping.boot") == bootID
        backups = sameBoot ? defaults.data(forKey: "mapping.undo").flatMap {
            try? JSONDecoder().decode([String: MappingBackup].self, from: $0)
        } ?? [:] : [:]
        if let bootID { defaults.set(bootID, forKey: "mapping.boot") }
        save()
    }

    private func save() { defaults.set(try? JSONEncoder().encode(backups), forKey: "mapping.undo") }

    @discardableResult func reconcile(enabled: Bool) throws -> Int {
        guard !busy else { return 0 }
        busy = true
        defer { busy = false }
        let devices = try discover()
        var firstError: Error?
        var applied = 0
        for device in devices {
            do {
                let current = try device.readMappings()
                let value = destination(current, source: SwitchKey.capsLock)
                if enabled {
                    if value == SwitchKey.function, backups[device.registryID] != nil { applied += 1; continue }
                    // An external edit becomes the new baseline only when Caps Lock is still free.
                    guard value == nil || value == SwitchKey.capsLock else { throw KeyboardError.conflict }
                    guard !current.contains(where: {
                        $0[sourceField]?.uint64Value != SwitchKey.capsLock && $0[targetField]?.uint64Value == SwitchKey.function
                    }) else { throw KeyboardError.conflict }
                    backups[device.registryID] = MappingBackup(original: value)
                    save() // Persist undo before writing to the device.
                    let desired = replacingCapsLock(in: current, with: SwitchKey.function)
                    try device.writeMappings(desired)
                    guard destination(try device.readMappings(), source: SwitchKey.capsLock) == SwitchKey.function else {
                        throw KeyboardError.verification
                    }
                    applied += 1
                } else if let backup = backups[device.registryID] {
                    if value == SwitchKey.function {
                        try device.writeMappings(replacingCapsLock(in: current, with: backup.original))
                        guard destination(try device.readMappings(), source: SwitchKey.capsLock) == backup.original else {
                            throw KeyboardError.verification
                        }
                    }
                    backups.removeValue(forKey: device.registryID)
                    save()
                }
            } catch { if firstError == nil { firstError = error } }
        }
        if let firstError { throw firstError }
        return applied
    }

    static func bootID() -> String? {
        var size = 0
        guard sysctlbyname("kern.bootsessionuuid", nil, &size, nil, 0) == 0 else { return nil }
        var bytes = [CChar](repeating: 0, count: size)
        guard sysctlbyname("kern.bootsessionuuid", &bytes, &size, nil, 0) == 0 else { return nil }
        return String(cString: bytes)
    }
}
