import Foundation
import Metal
import CoreImage
import VideoToolbox

public struct HardwareCapabilities: Sendable {
    public let gpuName: String
    public let hasMetalGPU: Bool
    public let isUnifiedMemory: Bool
    public let recommendedVRAMMB: Int
    public let cpuBrand: String
    public let totalCPUCores: Int
    public let performanceCPUCores: Int
    public let supportsHardwareProRes: Bool
    public let supportsHardwareHEVC: Bool
    public let supportsHardwareH264: Bool

    public var shortBadge: String {
        if hasMetalGPU {
            return "Metal · \(gpuName)"
        }
        return "CPU · \(performanceCPUCores)P 核"
    }

    public var detailSummary: String {
        var tags: [String] = []
        tags.append(hasMetalGPU ? "Metal GPU (\(gpuName))" : "CoreImage CPU")
        if supportsHardwareProRes || supportsHardwareHEVC {
            tags.append("VideoToolbox 硬件加速")
        }
        tags.append("vDSP SIMD + \(performanceCPUCores) 性能核")
        return tags.joined(separator: " · ")
    }
}

/// Global hardware detector & shared Metal / Accelerate execution hub.
public final class HardwareAccelerator: @unchecked Sendable {
    public static let shared = HardwareAccelerator()

    public let metalDevice: MTLDevice?
    public let metalCommandQueue: MTLCommandQueue?
    public let metalCIContext: CIContext
    /// Color-managed Metal CIContext used when decoding/normalizing source ICC profiles & RAW into sRGB.
    public let colorManagedMetalCIContext: CIContext
    public let capabilities: HardwareCapabilities

    public var recommendedPhotoConcurrency: Int {
        min(4, max(2, capabilities.performanceCPUCores))
    }

    public var recommendedVerifyConcurrency: Int {
        min(4, max(2, capabilities.performanceCPUCores))
    }

    private init() {
        let device = MTLCreateSystemDefaultDevice()
        let queue = device?.makeCommandQueue()
        self.metalDevice = device
        self.metalCommandQueue = queue

        let baseOpts: [CIContextOption: Any] = [
            .workingColorSpace: NSNull(),
            .outputColorSpace: NSNull(),
            .cacheIntermediates: false,
            .priorityRequestLow: false
        ]
        if let queue = queue {
            self.metalCIContext = CIContext(mtlCommandQueue: queue, options: baseOpts)
            self.colorManagedMetalCIContext = CIContext(mtlCommandQueue: queue, options: [.cacheIntermediates: false])
        } else if let device = device {
            self.metalCIContext = CIContext(mtlDevice: device, options: baseOpts)
            self.colorManagedMetalCIContext = CIContext(mtlDevice: device, options: [.cacheIntermediates: false])
        } else {
            self.metalCIContext = CIContext(options: baseOpts)
            self.colorManagedMetalCIContext = CIContext(options: [.cacheIntermediates: false])
        }

        let gpuName = device?.name ?? "Software Renderer"
        let hasGPU = (device != nil)
        let unified = device?.hasUnifiedMemory ?? false
        let vramBytes = device?.recommendedMaxWorkingSetSize ?? 0
        let vramMB = Int(vramBytes / (1024 * 1024))

        let cpuBrand = Self.sysctlString("machdep.cpu.brand_string") ?? "Apple Silicon"
        let totalCores = ProcessInfo.processInfo.processorCount
        let perfCores = Self.sysctlInt("hw.perflevel0.physicalcpu") ?? max(2, totalCores / 2)

        let encoders = Self.probeHardwareEncoders()
        self.capabilities = HardwareCapabilities(
            gpuName: gpuName,
            hasMetalGPU: hasGPU,
            isUnifiedMemory: unified,
            recommendedVRAMMB: vramMB,
            cpuBrand: cpuBrand,
            totalCPUCores: totalCores,
            performanceCPUCores: perfCores,
            supportsHardwareProRes: encoders.prores,
            supportsHardwareHEVC: encoders.hevc,
            supportsHardwareH264: encoders.h264
        )
    }

    /// Creates a dedicated Metal CIContext for concurrent background video encoding streams.
    public func makeVideoCIContext() -> CIContext {
        let opts: [CIContextOption: Any] = [
            .workingColorSpace: NSNull(),
            .outputColorSpace: NSNull(),
            .cacheIntermediates: false
        ]
        if let device = metalDevice, let q = device.makeCommandQueue() {
            return CIContext(mtlCommandQueue: q, options: opts)
        }
        return metalCIContext
    }

    private static func sysctlString(_ key: String) -> String? {
        var size: size_t = 0
        guard sysctlbyname(key, nil, &size, nil, 0) == 0, size > 0 else { return nil }
        var buf = [CChar](repeating: 0, count: size)
        guard sysctlbyname(key, &buf, &size, nil, 0) == 0 else { return nil }
        let s = String(cString: buf).trimmingCharacters(in: .whitespacesAndNewlines)
        return s.isEmpty ? nil : s
    }

    private static func sysctlInt(_ key: String) -> Int? {
        var value: Int32 = 0
        var size = MemoryLayout<Int32>.size
        guard sysctlbyname(key, &value, &size, nil, 0) == 0, value > 0 else { return nil }
        return Int(value)
    }

    private static func probeHardwareEncoders() -> (prores: Bool, hevc: Bool, h264: Bool) {
        var listRef: CFArray?
        guard VTCopyVideoEncoderList(nil, &listRef) == noErr,
              let list = listRef as? [[String: Any]] else {
            return (true, true, true)
        }
        var hasProRes = false
        var hasHEVC = false
        var hasH264 = false
        for entry in list {
            let codecType = (entry[kVTVideoEncoderList_CodecType as String] as? UInt32) ?? 0
            let name = (entry[kVTVideoEncoderList_EncoderName as String] as? String ?? "").lowercased()
            let isHW = (entry[kVTVideoEncoderList_IsHardwareAccelerated as String] as? Bool) ?? name.contains("apple")
            if codecType == kCMVideoCodecType_AppleProRes422 ||
                codecType == kCMVideoCodecType_AppleProRes422HQ ||
                name.contains("prores") {
                if isHW { hasProRes = true }
            }
            if codecType == kCMVideoCodecType_HEVC && isHW { hasHEVC = true }
            if codecType == kCMVideoCodecType_H264 && isHW { hasH264 = true }
        }
        return (hasProRes, hasHEVC, hasH264)
    }
}
