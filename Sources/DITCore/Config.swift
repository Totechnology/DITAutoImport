import Foundation

/// Centralized constants and rules per spec §3, §5, §7, §9 + multi-vendor expansion.
public struct DITConfig {
    public static let a6700Prefix = "A6700"
    public static let pocket4Prefix = "Pocket4"

    public static let tokenJPG = "jpg"
    public static let tokenRAW = "raw"
    public static let tokenSLog3 = "slog3"
    public static let tokenDLog = "dlog"
    public static let tokenLivePhoto = "livephoto"
    public static let tokenCLog = "clog"
    public static let tokenFLog = "flog"
    public static let tokenVLog = "vlog"
    public static let token709 = "709"

    public static let liveTargetDurationSeconds: Double = 3.04
    public static let liveDurationToleranceSeconds: Double = 0.005
    public static let movValidMinDurationSeconds: Double = 2.5
    public static let movValidMaxDurationSeconds: Double = 3.6

    public static let safetyMarginBytes: Int64 = 10 * 1024 * 1024 * 1024 // 10 GiB
    public static let volumePollIntervalSeconds: TimeInterval = 2.0
    public static let mountDebounceSeconds: TimeInterval = 3.0
    public static let usbMountTimeoutSeconds: TimeInterval = 10.0

    public static let noteMaxLength: Int = 20
    public static let noteForbiddenChars: Set<Character> = Set(["/", ":", "*", "?", "\"", "<", ">", "|"])

    // USB Vendor IDs for major camera manufacturers
    public static let djiUSBVendorID: Int = 0x2CA3
    public static let sonyUSBVendorID: Int = 0x054C
    public static let canonUSBVendorID: Int = 0x04A9
    public static let fujifilmUSBVendorID: Int = 0x04CB
    public static let panasonicUSBVendorID: Int = 0x04DA

    public static let copyChunkSize: Int = 8 * 1024 * 1024 // 8 MiB
    public static let maxMoovSizeBytes: UInt64 = 64 * 1024 * 1024 // 64 MiB

    public static let appSupportFolderName = "DITAutoImport"
    public static let logFolderName = "DITAutoImport"
}
