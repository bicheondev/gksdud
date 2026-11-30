import Foundation
import IOKit

protocol KeyboardDevice: AnyObject {
    var registryID: String { get }
    func readMappings() throws -> [Mapping]
    func writeMappings(_ mappings: [Mapping]) throws
}

final class HIDKeyboardDevice: KeyboardDevice {
    // A service must not outlive the client that created it.
    private let client: IOHIDEventSystemClient
    private let service: IOHIDServiceClient
    let registryID: String
    init(client: IOHIDEventSystemClient, service: IOHIDServiceClient) {
        self.client = client; self.service = service
        registryID = String(describing: IOHIDServiceClientGetRegistryID(service))
    }
    func readMappings() throws -> [Mapping] {
        guard let value = IOHIDServiceClientCopyProperty(service, "UserKeyMapping" as CFString) else { return [] }
        guard let mappings = value as? [Mapping] else { throw KeyboardError.read }
        return mappings
    }
    func writeMappings(_ mappings: [Mapping]) throws {
        guard IOHIDServiceClientSetProperty(service, "UserKeyMapping" as CFString, mappings as CFArray) else { throw KeyboardError.write }
    }
    // Creating a client takes about a millisecond, and discovery runs every second. A client lists its services only
    // when it is created, so it is kept only while its keyboards are the ones the kernel has now, which is cheap to read.
    // Names and identifiers are read again each time; they can arrive or change after the keyboard does.
    private static var cache: (keyboards: Set<UInt64>, client: IOHIDEventSystemClient, services: [IOHIDServiceClient])?
    // A client that lost the HID system can still list the same keyboards; after a failure, list them on a new one.
    static func invalidate() { cache = nil }
    static func discover() throws -> [KeyboardDevice] {
        let kernel = kernelKeyboards()
        if cache == nil || cache?.keyboards != kernel {
            let client = IOHIDEventSystemClientCreateSimpleClient(kCFAllocatorDefault)
            guard let services = IOHIDEventSystemClientCopyServices(client) as? [IOHIDServiceClient] else { cache = nil; throw KeyboardError.enumeration }
            let keyboards = services.filter { IOHIDServiceClientConformsTo($0, 1, 6) != 0 }
                .map { ($0, (IOHIDServiceClientGetRegistryID($0) as? NSNumber)?.uint64Value) }.filter { local($0.1, kernel: kernel) }
            // A keyboard the HID system has not added or removed yet leaves the sets different, so the next call looks again.
            cache = (Set(keyboards.compactMap(\.1)), client, keyboards.map(\.0))
        }
        let current = cache!
        return current.services.map { HIDKeyboardDevice(client: current.client, service: $0) }
    }
    // Universal Control brings another Mac's keyboards as services hidd keeps, outside the kernel. Their keys are that
    // Mac's to map, macOS 27 refuses mappings on them, and listed they would never match the kernel's set.
    static func local(_ id: UInt64?, kernel: Set<UInt64>?) -> Bool {
        guard let kernel else { return true }
        return id.map(kernel.contains) ?? false
    }
    // Nil when the kernel cannot be asked; then the cached client is not trusted either.
    private static func kernelKeyboards() -> Set<UInt64>? {
        let matching = IOServiceMatching("IOHIDEventService") as NSMutableDictionary
        matching["DeviceUsagePairs"] = [["DeviceUsagePage": 1, "DeviceUsage": 6]]
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, matching as CFDictionary, &iterator) == KERN_SUCCESS else { return nil }
        defer { IOObjectRelease(iterator) }
        var keyboards: Set<UInt64> = []
        while case let service = IOIteratorNext(iterator), service != 0 {
            var id: UInt64 = 0
            if IORegistryEntryGetRegistryEntryID(service, &id) == KERN_SUCCESS { keyboards.insert(id) }
            IOObjectRelease(service)
        }
        return keyboards
    }
}
