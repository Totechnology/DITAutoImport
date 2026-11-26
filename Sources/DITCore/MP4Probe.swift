import Foundation

public struct MP4ProbeResult: Sendable {
    public let soundTracks: Int
    public let durationSeconds: Double
    public let timescale: UInt32
    public let rawDuration: UInt64

    public init(soundTracks: Int, durationSeconds: Double, timescale: UInt32, rawDuration: UInt64) {
        self.soundTracks = soundTracks
        self.durationSeconds = durationSeconds
        self.timescale = timescale
        self.rawDuration = rawDuration
    }
}

public enum MP4ProbeError: Error, LocalizedError {
    case cannotOpenFile
    case moovNotFound
    case moovTooLarge(UInt64)
    case invalidBoxStructure
    case mvhdNotFound

    public var errorDescription: String? {
        switch self {
        case .cannotOpenFile: return "无法打开 MP4 文件"
        case .moovNotFound: return "未找到 moov box"
        case .moovTooLarge(let sz): return "moov box 过大: \(sz) 字节"
        case .invalidBoxStructure: return "MP4 box 结构无效"
        case .mvhdNotFound: return "未找到 mvhd box"
        }
    }
}

public enum MP4Probe {
    /// Probes an MP4 file on disk without reading `mdat`.
    public static func probe(url: URL) throws -> MP4ProbeResult {
        let fh: FileHandle
        do {
            fh = try FileHandle(forReadingFrom: url)
        } catch {
            throw MP4ProbeError.cannotOpenFile
        }
        defer { try? fh.close() }

        let fileSize = try fh.seekToEnd()
        var offset: UInt64 = 0

        while offset + 8 <= fileSize {
            try fh.seek(toOffset: offset)
            let header = fh.readData(ofLength: 8)
            if header.count < 8 { break }

            let size32 = readUInt32BE(header, at: 0)
            let boxType = readFourCC(header, at: 4)

            var headerLen: UInt64 = 8
            var boxSize: UInt64 = UInt64(size32)

            if size32 == 1 {
                let ext = fh.readData(ofLength: 8)
                if ext.count < 8 { throw MP4ProbeError.invalidBoxStructure }
                boxSize = readUInt64BE(ext, at: 0)
                headerLen = 16
            } else if size32 == 0 {
                boxSize = fileSize - offset
            }

            if boxSize < headerLen || offset + boxSize > fileSize {
                throw MP4ProbeError.invalidBoxStructure
            }

            if boxType == "moov" {
                let payloadSize = boxSize - headerLen
                if payloadSize > DITConfig.maxMoovSizeBytes {
                    throw MP4ProbeError.moovTooLarge(payloadSize)
                }
                let moovPayload = fh.readData(ofLength: Int(payloadSize))
                if UInt64(moovPayload.count) < payloadSize {
                    throw MP4ProbeError.invalidBoxStructure
                }
                return try parseMoovPayload(moovPayload)
            }

            offset += boxSize
        }

        throw MP4ProbeError.moovNotFound
    }

    /// Parses a full MP4 byte buffer (useful for unit tests).
    public static func probe(data: Data) throws -> MP4ProbeResult {
        var offset = 0
        let total = data.count
        while offset + 8 <= total {
            let size32 = readUInt32BE(data, at: offset)
            let boxType = readFourCC(data, at: offset + 4)

            var headerLen = 8
            var boxSize = Int(size32)
            if size32 == 1 {
                guard offset + 16 <= total else { throw MP4ProbeError.invalidBoxStructure }
                let large = readUInt64BE(data, at: offset + 8)
                guard large <= UInt64(Int.max) else { throw MP4ProbeError.moovTooLarge(large) }
                boxSize = Int(large)
                headerLen = 16
            } else if size32 == 0 {
                boxSize = total - offset
            }

            guard boxSize >= headerLen, offset + boxSize <= total else {
                throw MP4ProbeError.invalidBoxStructure
            }

            if boxType == "moov" {
                let payload = data.subdata(in: (offset + headerLen)..<(offset + boxSize))
                return try parseMoovPayload(payload)
            }
            offset += boxSize
        }
        throw MP4ProbeError.moovNotFound
    }

    public static func parseMoovPayload(_ moovPayload: Data) throws -> MP4ProbeResult {
        var timescale: UInt32 = 0
        var rawDuration: UInt64 = 0
        var foundMvhd = false
        var soundTracks = 0

        for box in iterBoxes(in: moovPayload) {
            if box.type == "mvhd" {
                if let parsed = parseMvhd(box.payload) {
                    timescale = parsed.timescale
                    rawDuration = parsed.duration
                    foundMvhd = true
                }
            } else if box.type == "trak" {
                if isSoundTrack(trakPayload: box.payload) {
                    soundTracks += 1
                }
            }
        }

        guard foundMvhd, timescale > 0 else {
            throw MP4ProbeError.mvhdNotFound
        }

        let durationSeconds = Double(rawDuration) / Double(timescale)
        return MP4ProbeResult(
            soundTracks: soundTracks,
            durationSeconds: durationSeconds,
            timescale: timescale,
            rawDuration: rawDuration
        )
    }

    private static func isSoundTrack(trakPayload: Data) -> Bool {
        for box in iterBoxes(in: trakPayload) where box.type == "mdia" {
            for sub in iterBoxes(in: box.payload) where sub.type == "hdlr" {
                // FullBox: 4 bytes (version + flags), 4 bytes (pre_defined), then 4 bytes component_subtype (handler_type)
                if sub.payload.count >= 12 {
                    let handler = readFourCC(sub.payload, at: 8)
                    if handler == "soun" {
                        return true
                    }
                }
            }
        }
        return false
    }

    private static func parseMvhd(_ payload: Data) -> (timescale: UInt32, duration: UInt64)? {
        guard payload.count >= 4 else { return nil }
        let version = payload[payload.startIndex]
        if version == 0 {
            guard payload.count >= 20 else { return nil }
            let ts = readUInt32BE(payload, at: 12)
            let dur = UInt64(readUInt32BE(payload, at: 16))
            return (ts, dur)
        } else if version == 1 {
            guard payload.count >= 32 else { return nil }
            let ts = readUInt32BE(payload, at: 20)
            let dur = readUInt64BE(payload, at: 24)
            return (ts, dur)
        }
        return nil
    }

    private struct BoxSlice {
        let type: String
        let payload: Data
    }

    private static func iterBoxes(in data: Data) -> [BoxSlice] {
        var result: [BoxSlice] = []
        var offset = 0
        let total = data.count
        while offset + 8 <= total {
            let size32 = readUInt32BE(data, at: offset)
            let boxType = readFourCC(data, at: offset + 4)
            var headerLen = 8
            var boxSize = Int(size32)
            if size32 == 1 {
                guard offset + 16 <= total else { break }
                let large = readUInt64BE(data, at: offset + 8)
                guard large <= UInt64(total - offset) else { break }
                boxSize = Int(large)
                headerLen = 16
            } else if size32 == 0 {
                boxSize = total - offset
            }
            guard boxSize >= headerLen, offset + boxSize <= total else { break }
            let payload = data.subdata(in: (offset + headerLen)..<(offset + boxSize))
            result.append(BoxSlice(type: boxType, payload: payload))
            offset += boxSize
        }
        return result
    }

    private static func readUInt32BE(_ data: Data, at offset: Int) -> UInt32 {
        let i = data.startIndex + offset
        return (UInt32(data[i]) << 24)
            | (UInt32(data[i + 1]) << 16)
            | (UInt32(data[i + 2]) << 8)
            | UInt32(data[i + 3])
    }

    private static func readUInt64BE(_ data: Data, at offset: Int) -> UInt64 {
        let hi = UInt64(readUInt32BE(data, at: offset))
        let lo = UInt64(readUInt32BE(data, at: offset + 4))
        return (hi << 32) | lo
    }

    private static func readFourCC(_ data: Data, at offset: Int) -> String {
        let i = data.startIndex + offset
        let bytes = [data[i], data[i + 1], data[i + 2], data[i + 3]]
        return String(bytes: bytes, encoding: .isoLatin1) ?? "????"
    }
}
