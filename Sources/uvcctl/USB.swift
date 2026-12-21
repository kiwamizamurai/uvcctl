import Foundation
import IOKit
import IOKit.usb
import IOKit.usb.IOUSBLib

private func makeUUID(_ b: [UInt8]) -> CFUUID {
    CFUUIDCreateWithBytes(nil, b[0], b[1], b[2], b[3], b[4], b[5], b[6], b[7],
                          b[8], b[9], b[10], b[11], b[12], b[13], b[14], b[15])
}

private let kDeviceUserClientType = makeUUID([0x9d, 0xc7, 0xb7, 0x80, 0x9e, 0xc0, 0x11, 0xD4,
                                               0xa5, 0x4f, 0x00, 0x0a, 0x27, 0x05, 0x28, 0x61])
private let kCFPlugInInterface = makeUUID([0xC2, 0x44, 0xE8, 0x58, 0x10, 0x9C, 0x11, 0xD4,
                                            0x91, 0xD4, 0x00, 0x50, 0xE4, 0xC6, 0x42, 0x6F])
private let kDeviceInterface100 = makeUUID([0x5c, 0x81, 0x87, 0xd0, 0x9e, 0xf3, 0x11, 0xD4,
                                             0x8b, 0x45, 0x00, 0x0a, 0x27, 0x05, 0x28, 0x61])

private let kIOReturnNotOpenCode: Int32 = Int32(bitPattern: 0xe000_02cd)
private let kIOUSBPipeStalledCode: UInt32 = 0xe000_404f

struct USBError: Error, CustomStringConvertible {
    let message: String
    let code: Int32?

    var isStall: Bool { code.map { UInt32(bitPattern: $0) == kIOUSBPipeStalledCode } ?? false }

    var description: String {
        if let code { return "\(message) (IOReturn 0x\(String(UInt32(bitPattern: code), radix: 16)))" }
        return message
    }
}

final class USBDevice {
    typealias DevPtr = UnsafeMutablePointer<UnsafeMutablePointer<IOUSBDeviceInterface>?>

    let iface: DevPtr
    private var opened = false

    let vendorID: Int
    let productID: Int
    let name: String
    let vendorName: String
    let serial: String
    let locationID: Int

    init?(service: io_service_t) {
        func prop<T>(_ key: String) -> T? {
            IORegistryEntryCreateCFProperty(service, key as CFString, kCFAllocatorDefault, 0)?
                .takeRetainedValue() as? T
        }
        vendorID = prop("idVendor") ?? 0
        productID = prop("idProduct") ?? 0
        name = prop("USB Product Name") ?? prop("kUSBProductString") ?? "(unknown)"
        vendorName = prop("USB Vendor Name") ?? prop("kUSBVendorString") ?? ""
        serial = prop("USB Serial Number") ?? prop("kUSBSerialNumberString") ?? ""
        locationID = prop("locationID") ?? 0

        var plug: UnsafeMutablePointer<UnsafeMutablePointer<IOCFPlugInInterface>?>?
        var score: Int32 = 0
        let kr = IOCreatePlugInInterfaceForService(service, kDeviceUserClientType, kCFPlugInInterface, &plug, &score)
        guard kr == KERN_SUCCESS, let plug else { return nil }
        defer { _ = IODestroyPlugInInterface(plug) }

        var raw: LPVOID? = nil
        let res = plug.pointee!.pointee.QueryInterface(plug, CFUUIDGetUUIDBytes(kDeviceInterface100), &raw)
        guard res == 0, let raw else { return nil }
        iface = raw.assumingMemoryBound(to: UnsafeMutablePointer<IOUSBDeviceInterface>?.self)
    }

    deinit {
        if opened { _ = iface.pointee!.pointee.USBDeviceClose(iface) }
        _ = iface.pointee!.pointee.Release(iface)
    }

    private func rawRequest(_ req: inout IOUSBDevRequest) -> IOReturn {
        iface.pointee!.pointee.DeviceRequest(iface, &req)
    }

    func controlTransfer(requestType: UInt8, request: UInt8, value: UInt16, index: UInt16,
                         data: inout [UInt8]) throws {
        func attempt() -> IOReturn {
            data.withUnsafeMutableBytes { buf in
                var req = IOUSBDevRequest(
                    bmRequestType: requestType, bRequest: request,
                    wValue: value, wIndex: index, wLength: UInt16(buf.count),
                    pData: buf.baseAddress, wLenDone: 0)
                return rawRequest(&req)
            }
        }
        var kr = attempt()
        if kr == kIOReturnNotOpenCode && !opened {
            if iface.pointee!.pointee.USBDeviceOpen(iface) == KERN_SUCCESS {
                opened = true
                kr = attempt()
            }
        }
        if kr != KERN_SUCCESS { throw USBError(message: "USB control transfer failed", code: kr) }
    }

    func configurationDescriptor(index: UInt8 = 0) throws -> [UInt8] {
        var head = [UInt8](repeating: 0, count: 9)
        try controlTransfer(requestType: 0x80, request: 0x06, value: 0x0200 | UInt16(index), index: 0, data: &head)
        let total = Int(head[2]) | (Int(head[3]) << 8)
        var full = [UInt8](repeating: 0, count: max(total, 9))
        try controlTransfer(requestType: 0x80, request: 0x06, value: 0x0200 | UInt16(index), index: 0, data: &full)
        return full
    }

    static func all() -> [USBDevice] {
        guard let matching = IOServiceMatching("IOUSBHostDevice") else { return [] }
        var iter: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, matching, &iter) == KERN_SUCCESS else { return [] }
        defer { IOObjectRelease(iter) }
        var result: [USBDevice] = []
        while case let svc = IOIteratorNext(iter), svc != 0 {
            if let d = USBDevice(service: svc) { result.append(d) }
            IOObjectRelease(svc)
        }
        return result
    }
}
