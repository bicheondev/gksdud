import Carbon
import Foundation

struct InputSource: Equatable {
    let id: String
    let language: String
    let mode: String?
    let bundle: String?
    let layout: Bool
    var korean: Bool { language.hasPrefix("ko") }
    var english: Bool { language.hasPrefix("en") }
}

func alternateSource(current: InputSource, available: [InputSource], history: [String]) -> InputSource? {
    let candidates = available.filter { current.english ? $0.korean : $0.english }
    return history.compactMap { id in candidates.first { $0.id == id } }.first ?? candidates.first
}

final class InputSources {
    private(set) var available: [InputSource] = []
    init() { reload() }
    func reload() {
        let filter = [kTISPropertyInputSourceIsEnabled as String: true,
                      kTISPropertyInputSourceIsSelectCapable as String: true,
                      kTISPropertyInputSourceCategory as String: kTISCategoryKeyboardInputSource as String] as CFDictionary
        available = (TISCreateInputSourceList(filter, false)?.takeRetainedValue() as? [TISInputSource] ?? []).compactMap(Self.identity)
    }
    var ready: Bool { available.contains(where: \.korean) && available.contains(where: \.english) }
    var current: InputSource? { TISCopyCurrentKeyboardInputSource().flatMap { Self.identity($0.takeRetainedValue()) } }
    static func identity(_ source: TISInputSource) -> InputSource? {
        func text(_ key: CFString) -> String? {
            TISGetInputSourceProperty(source, key).map { Unmanaged<CFString>.fromOpaque($0).takeUnretainedValue() as String }
        }
        guard let id = text(kTISPropertyInputSourceID),
              let pointer = TISGetInputSourceProperty(source, kTISPropertyInputSourceLanguages),
              let language = (Unmanaged<CFArray>.fromOpaque(pointer).takeUnretainedValue() as? [String])?.first else { return nil }
        return InputSource(id: id, language: language, mode: text(kTISPropertyInputModeID), bundle: text(kTISPropertyBundleID),
                           layout: text(kTISPropertyInputSourceType) == kTISTypeKeyboardLayout as String)
    }
    func history() -> [String] {
        let domain = "com.apple.HIToolbox" as CFString
        CFPreferencesAppSynchronize(domain)
        let entries = CFPreferencesCopyAppValue("AppleInputSourceHistory" as CFString, domain) as? [[String: Any]] ?? []
        var result: [String] = []
        for entry in entries {
            let source: InputSource?
            if let mode = entry["Input Mode"] as? String {
                source = available.first { $0.mode == mode && $0.bundle == entry["Bundle ID"] as? String }
            } else if let name = entry["KeyboardLayout Name"] as? String {
                func normalized(_ value: String) -> String { value.filter { $0.isLetter || $0.isNumber } }
                source = available.first { $0.layout && normalized(String($0.id.split(separator: ".").last ?? "")) == normalized(name) }
            } else {
                source = available.first { !$0.layout && $0.mode == nil && $0.bundle == entry["Bundle ID"] as? String }
            }
            guard let source else { break }
            result.append(source.id)
        }
        return result
    }
    func selectAlternate() throws {
        guard let current, let target = alternateSource(current: current, available: available,
                                                        history: available.count > 2 ? history() : []) else {
            throw SetupError.inputSources
        }
        let filter = [kTISPropertyInputSourceID as String: target.id] as CFDictionary
        guard let list = TISCreateInputSourceList(filter, false)?.takeRetainedValue() as? [TISInputSource],
              let source = list.first, TISSelectInputSource(source) == noErr else { throw SetupError.selection }
    }
    func prepareSwitch(canContinue: () -> Bool) throws {
        guard let current, let target = alternateSource(current: current, available: available, history: history()) else {
            throw SetupError.inputSources
        }
        // With exactly Korean and English, macOS already owns the alternation and composition.
        if available.count == 2 { return }
        let recent = history()
        if recent.first == current.id, recent.dropFirst().first == target.id { return }
        // Seed only the previous-source pair. The native shortcut still commits the actual switch.
        guard selectSourcesInHelpers([target.id, current.id], canContinue: canContinue) else { throw SetupError.selection }
    }
}
