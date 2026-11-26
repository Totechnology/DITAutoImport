import Foundation
import IOKit
import IOKit.usb
import DITCore

final class USBWatcher {
    var onHintChanged: ((String?) -> Void)?

    private var timer: Timer?
    private var djiFirstSeenAt: Date?
    private var hasMountedDJI: () -> Bool
    private let lock = NSLock()
    private var latestProductsByVendor: [CameraVendor: [String]] = [:]

    init(hasMountedDJI: @escaping () -> Bool) {
        self.hasMountedDJI = hasMountedDJI
    }

    func start() {
        checkUSB()
        timer = Timer.scheduledTimer(withTimeInterval: DITConfig.volumePollIntervalSeconds, repeats: true) { [weak self] _ in
            self?.checkUSB()
        }
    }

    func stop() {
        timer?.invalidate()
        timer = nil
    }

    func connectedCameraProducts() -> [CameraVendor: [String]] {
        lock.lock()
        defer { lock.unlock() }
        return latestProductsByVendor
    }

    private func checkUSB() {
        let products = scanUSBDevices()
        lock.lock()
        latestProductsByVendor = products
        lock.unlock()

        guard let djiNames = products[.dji], !djiNames.isEmpty else {
            if djiFirstSeenAt != nil {
                djiFirstSeenAt = nil
                onHintChanged?(nil)
            }
            return
        }

        if hasMountedDJI() {
            djiFirstSeenAt = nil
            onHintChanged?(nil)
            return
        }

        let productLabel = djiNames.first ?? "DJI 设备"
        let now = Date()
        if djiFirstSeenAt == nil {
            djiFirstSeenAt = now
        } else if let first = djiFirstSeenAt, now.timeIntervalSince(first) >= DITConfig.usbMountTimeoutSeconds {
            onHintChanged?("检测到 \(productLabel) 未以磁盘模式挂载，请切换 U 盘模式或手动打开 DJI Mimo")
        }
    }

    private func scanUSBDevices() -> [CameraVendor: [String]] {
        var result: [CameraVendor: [String]] = [:]
        for className in ["IOUSBHostDevice", "IOUSBDevice"] {
            guard let matching = IOServiceMatching(className) else { continue }
            var iterator: io_iterator_t = 0
            let kr = IOServiceGetMatchingServices(kIOMainPortDefault, matching, &iterator)
            guard kr == KERN_SUCCESS else { continue }
            defer { IOObjectRelease(iterator) }

            while case let service = IOIteratorNext(iterator), service != 0 {
                defer { IOObjectRelease(service) }
                guard let vidNum = IORegistryEntryCreateCFProperty(service, "idVendor" as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? NSNumber,
                      let vendor = CameraVendor.fromUSBVendorID(vidNum.intValue) else {
                    continue
                }

                let productName = (IORegistryEntryCreateCFProperty(service, "USB Product Name" as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? String)
                    ?? (IORegistryEntryCreateCFProperty(service, "kUSBProductString" as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? String)
                    ?? vendor.displayName
                let trimmed = productName.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty {
                    var list = result[vendor, default: []]
                    if !list.contains(trimmed) {
                        list.append(trimmed)
                    }
                    result[vendor] = list
                }
            }
        }
        return result
    }
}
