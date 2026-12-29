import CoreGraphics
import Foundation
import IOKit

// Only the dimmer process loads these optional macOS interfaces. A missing
// symbol, unsupported monitor or invalid reply leaves the black overlay intact.
private func symbol<T>(_ handle: UnsafeMutableRawPointer?, _ name: String, _: T.Type) -> T? {
    guard let handle, let address = dlsym(handle, name) else { return nil }
    return unsafeBitCast(address, to: T.self)
}

struct Backlight {
    let id: String
    let read: () -> Float?
    let write: (Float) -> Bool

    var minimum: Float { id == "internal" || id.hasPrefix("native-") ? 0.01 : 0 }

    static func online(_ group: BacklightWorker.Group) -> [CGDirectDisplayID] {
        var ids = [CGDirectDisplayID](repeating: 0, count: 32)
        var count: UInt32 = 0
        guard CGGetOnlineDisplayList(UInt32(ids.count), &ids, &count) == .success else { return [] }
        return ids.prefix(Int(count)).filter { (CGDisplayIsBuiltin($0) != 0) == (group == .builtin) }
    }

    static func connected(_ group: BacklightWorker.Group) -> [Self] {
        var lights = [Self]()
        var external = [CGDirectDisplayID]()
        for id in online(group) {
            if let native = native(id), native.read() != nil { lights.append(native) }
            else if group == .external { external.append(id) }
        }
        if !external.isEmpty { lights += DDC.connected(external) }
        // Identical displays without distinct serials cannot safely share a snapshot.
        return lights.filter { light in lights.count(where: { $0.id == light.id }) == 1 }
    }

    private static func native(_ id: CGDirectDisplayID) -> Self? {
        typealias CanChange = @convention(c) (UInt32) -> Bool
        typealias Get = @convention(c) (UInt32, UnsafeMutablePointer<Float>) -> Int32
        typealias Set = @convention(c) (UInt32, Float) -> Int32
        let service = dlopen("/System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices", RTLD_LAZY)
        guard let get = symbol(service, "DisplayServicesGetBrightness", Get.self),
              let set = symbol(service, "DisplayServicesSetBrightness", Set.self) else { return nil }
        let identity: String
        if CGDisplayIsBuiltin(id) != 0 {
            identity = "internal"
        } else {
            guard let canChange = symbol(service, "DisplayServicesCanChangeBrightness", CanChange.self),
                  canChange(id) else { return nil }
            identity = "native-\(CGDisplayVendorNumber(id))-\(CGDisplayModelNumber(id))-\(CGDisplaySerialNumber(id))"
        }
        return Self(id: identity, read: {
            var level: Float = 0
            return get(id, &level) == 0 && (0...1).contains(level) ? level : nil
        }, write: { (0...1).contains($0) && set(id, $0) == 0 })
    }
}

// Apple Silicon DDC/CI. Only VCP 0x10 (luminance) is used, never display power.
struct DDC {
    typealias Create = @convention(c) (CFAllocator?, io_service_t) -> Unmanaged<CFTypeRef>?
    typealias Transfer = @convention(c) (CFTypeRef, UInt32, UInt32, UnsafeMutableRawPointer, UInt32) -> IOReturn
    let service: CFTypeRef
    let chip: UInt32
    let receive: Transfer
    let send: Transfer

    static func connected(_ external: [CGDirectDisplayID]) -> [Backlight] {
        let kit = dlopen("/System/Library/Frameworks/IOKit.framework/IOKit", RTLD_LAZY)
        guard let create = symbol(kit, "IOAVServiceCreateWithService", Create.self),
              let receive = symbol(kit, "IOAVServiceReadI2C", Transfer.self),
              let send = symbol(kit, "IOAVServiceWriteI2C", Transfer.self) else { return [] }
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("DCPAVServiceProxy"),
                                           &iterator) == KERN_SUCCESS else { return [] }
        defer { IOObjectRelease(iterator) }
        var result = [Backlight]()
        while true {
            let node = IOIteratorNext(iterator)
            guard node != 0 else { break }
            defer { IOObjectRelease(node) }
            guard IORegistryEntryCreateCFProperty(node, "Location" as CFString, nil, 0)?
                .takeRetainedValue() as? String == "External",
                  let service = create(nil, node)?.takeRetainedValue() else { continue }
            var parent: io_registry_entry_t = 0
            guard IORegistryEntryGetParentEntry(node, kIOServicePlane, &parent) == KERN_SUCCESS else { continue }
            defer { IOObjectRelease(parent) }
            let bridge = IORegistryEntryCreateCFProperty(parent, "EPICProviderClass" as CFString, nil, 0)?
                .takeRetainedValue() as? String
            let ddc = Self(service: service, chip: bridge == "AppleDCPMCDP29XX" ? 0xb7 : 0x37,
                           receive: receive, send: send)
            guard let screen = ddc.screen(matching: external) else { continue }
            result.append(screen)
        }
        return result
    }

    func screen(matching external: [CGDirectDisplayID]) -> Backlight? {
        var edid = [UInt8](repeating: 0, count: 128)
        guard receive(service, 0x50, 0, &edid, 128) == 0,
              edid.prefix(8).elementsEqual([0,255,255,255,255,255,255,0]),
              edid.reduce(0, &+) == 0 else { return nil }
        let vendor = UInt32(edid[8]) << 8 | UInt32(edid[9])
        let product = UInt32(edid[11]) << 8 | UInt32(edid[10])
        let serial = edid[12...15].reversed().reduce(UInt32(0)) { $0 << 8 | UInt32($1) }
        guard external.contains(where: { CGDisplayVendorNumber($0) == vendor &&
            CGDisplayModelNumber($0) == product && CGDisplaySerialNumber($0) == serial }) else { return nil }
        let identity = "external-\(vendor)-\(product)-\(serial)"
        return Backlight(id: identity, read: { brightness().map(Float.init) }, write: { value in
            guard (0...65535).contains(value) else { return false }
            let level = UInt16(value)
            return request([0x84, 3, 0x10, UInt8(level >> 8), UInt8(level & 255)])
        })
    }

    private func request(_ body: [UInt8]) -> Bool {
        var frame = body + [body.reduce(0x6e ^ 0x51, ^)]
        let size = UInt32(frame.count)
        usleep(15_000)
        return send(service, chip, 0x51, &frame, size) == 0
    }

    func brightness() -> UInt16? {
        for pause: useconds_t in [55_000, 100_000, 160_000] {
            guard request([0x82, 1, 0x10]) else { return nil }
            usleep(pause)
            var reply = [UInt8](repeating: 0, count: 12)
            if receive(service, chip, 0x51, &reply, 12) == 0, let value = Self.parse(reply) { return value }
        }
        return nil
    }

    static func parse(_ frame: [UInt8]) -> UInt16? {
        guard frame.count >= 11, frame[0] == 0x6e, [0x88, 0x51].contains(frame[1]),
              frame[2...4].elementsEqual([2, 0, 0x10]),
              frame[2...10].reduce(0x50 ^ 0x6e ^ 0x88, ^) == 0 else { return nil }
        let limit = UInt16(frame[6]) << 8 | UInt16(frame[7])
        let value = UInt16(frame[8]) << 8 | UInt16(frame[9])
        return limit > 0 && value <= limit ? value : nil
    }
}
