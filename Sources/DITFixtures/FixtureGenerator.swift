import Foundation
import AVFoundation
import CoreMedia
import CoreVideo
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers
import DITCore

public enum FixtureError: Error, LocalizedError {
    case writerFailed(String)
    case durationMismatch(String)

    public var errorDescription: String? {
        switch self {
        case .writerFailed(let m): return "Fixture writer failed: \(m)"
        case .durationMismatch(let m): return "Fixture duration mismatch: \(m)"
        }
    }
}

public enum FixtureGenerator {
    public static func makeA6700(at root: URL) throws {
        let fm = FileManager.default
        let batch1 = root.appendingPathComponent("DCIM/10060924", isDirectory: true)
        let batch2 = root.appendingPathComponent("DCIM/10060925", isDirectory: true)
        let clipDir = root.appendingPathComponent("PRIVATE/M4ROOT/CLIP", isDirectory: true)
        try fm.createDirectory(at: batch1, withIntermediateDirectories: true)
        try fm.createDirectory(at: batch2, withIntermediateDirectories: true)
        try fm.createDirectory(at: clipDir, withIntermediateDirectories: true)

        let date1 = makeDate(2026, 9, 24, 14, 0, 0)
        let date2 = makeDate(2026, 9, 25, 10, 30, 0)

        for i in 1...3 {
            let stem = String(format: "DSC%05d", i)
            try writeRandomFile(at: batch1.appendingPathComponent("\(stem).ARW"), size: 32768 + i * 512, mtime: date1)
            try writeRandomFile(at: batch1.appendingPathComponent("\(stem).JPG"), size: 16384 + i * 256, mtime: date1)
        }
        // Orphan JPG at end
        try writeRandomFile(at: batch1.appendingPathComponent("DSC00004.JPG"), size: 12345, mtime: date1)

        // Second day batch
        try writeRandomFile(at: batch2.appendingPathComponent("DSC00005.ARW"), size: 40000, mtime: date2)
        try writeRandomFile(at: batch2.appendingPathComponent("DSC00005.JPG"), size: 15000, mtime: date2)

        // Hidden files that must be ignored
        try writeRandomFile(at: batch1.appendingPathComponent(".DS_Store"), size: 4096, mtime: date1)
        try writeRandomFile(at: batch1.appendingPathComponent("._DSC00001.ARW"), size: 4096, mtime: date1)

        // Sony M4ROOT CLIP MP4 + XML sidecar
        let mp4URL = clipDir.appendingPathComponent("C0001.MP4")
        try writeSyntheticMP4(
            to: mp4URL,
            fps: 25,
            frameCount: 50, // 2.00s
            audioTrackCount: 1,
            audioDurationSeconds: 1.8,
            portraitTransform: false
        )
        try fm.setAttributes([.modificationDate: date1], ofItemAtPath: mp4URL.path)

        let xmlURL = clipDir.appendingPathComponent("C0001M01.XML")
        let xmlStr = """
        <?xml version="1.0" encoding="UTF-8"?>
        <NonRealTimeMeta xmlns="urn:schemas-professionalDisc:nonRealTimeMeta:ver.2.20">
            <CreationDate value="2026-09-24T14:15:00+08:00"/>
        </NonRealTimeMeta>
        """
        try xmlStr.write(to: xmlURL, atomically: true, encoding: .utf8)
        try fm.setAttributes([.modificationDate: date1], ofItemAtPath: xmlURL.path)
    }

    public static func makePocket4(at root: URL) throws {
        let fm = FileManager.default
        let djiDir = root.appendingPathComponent("DCIM/DJI_001", isDirectory: true)
        try fm.createDirectory(at: djiDir, withIntermediateDirectories: true)

        let mtime = makeDate(2026, 4, 4, 15, 30, 0)

        // 1. Live photo candidate: 3.04s exact (76 frames @ 25fps), 1 audio track (2.7s so mvhd uses video duration 3.04s)
        let liveName = "DJI_20260404153000_0001_D"
        let liveMP4 = djiDir.appendingPathComponent("\(liveName).MP4")
        try writeSyntheticMP4(
            to: liveMP4,
            fps: 25,
            frameCount: 76, // 76 / 25 = 3.04s
            audioTrackCount: 1,
            audioDurationSeconds: 2.70,
            portraitTransform: true
        )
        try fm.setAttributes([.modificationDate: mtime], ofItemAtPath: liveMP4.path)
        try writeRandomFile(at: djiDir.appendingPathComponent("\(liveName).LRF"), size: 8192, mtime: mtime)

        let p1 = try MP4Probe.probe(url: liveMP4)
        guard p1.soundTracks == 1 && abs(p1.durationSeconds - 3.04) <= 0.005 else {
            throw FixtureError.durationMismatch("live MP4 probe=\(p1)")
        }

        // 2. False-trigger short clip: 1.98s (99 frames @ 50fps), 1 audio track -> must go to dlog
        let shortName = "DJI_20260404153500_0002_D"
        let shortMP4 = djiDir.appendingPathComponent("\(shortName).MP4")
        try writeSyntheticMP4(
            to: shortMP4,
            fps: 50,
            frameCount: 99, // 99 / 50 = 1.98s
            audioTrackCount: 1,
            audioDurationSeconds: 1.70,
            portraitTransform: false
        )
        try fm.setAttributes([.modificationDate: mtime], ofItemAtPath: shortMP4.path)
        try writeRandomFile(at: djiDir.appendingPathComponent("\(shortName).LRF"), size: 6144, mtime: mtime)

        let p2 = try MP4Probe.probe(url: shortMP4)
        guard p2.soundTracks == 1 && abs(p2.durationSeconds - 1.98) <= 0.01 else {
            throw FixtureError.durationMismatch("short MP4 probe=\(p2)")
        }

        // 3. Regular video: 5.00s (125 frames @ 25fps), 2 audio tracks -> dlog
        let regName = "DJI_20260404154000_0003_D"
        let regMP4 = djiDir.appendingPathComponent("\(regName).MP4")
        try writeSyntheticMP4(
            to: regMP4,
            fps: 25,
            frameCount: 125, // 5.00s
            audioTrackCount: 2,
            audioDurationSeconds: 4.70,
            portraitTransform: false
        )
        try fm.setAttributes([.modificationDate: mtime], ofItemAtPath: regMP4.path)

        let p3 = try MP4Probe.probe(url: regMP4)
        guard p3.soundTracks == 2 && p3.durationSeconds >= 4.9 else {
            throw FixtureError.durationMismatch("regular MP4 probe=\(p3)")
        }

        // Hidden file ignored
        try writeRandomFile(at: djiDir.appendingPathComponent(".DS_Store"), size: 2048, mtime: mtime)
    }

    public static func makeSonyFX3(at root: URL) throws {
        let fm = FileManager.default
        let msdcf = root.appendingPathComponent("DCIM/100MSDCF", isDirectory: true)
        let clipDir = root.appendingPathComponent("PRIVATE/M4ROOT/CLIP", isDirectory: true)
        try fm.createDirectory(at: msdcf, withIntermediateDirectories: true)
        try fm.createDirectory(at: clipDir, withIntermediateDirectories: true)

        let date = makeDate(2026, 10, 5, 11, 20, 0)
        try writeEXIFJPEG(at: msdcf.appendingPathComponent("DSC00101.JPG"), make: "SONY", model: "ILME-FX3", exifDate: "2026:10:05 11:20:00", mtime: date)
        try writeRandomFile(at: msdcf.appendingPathComponent("DSC00101.ARW"), size: 20480, mtime: date)

        let mp4URL = clipDir.appendingPathComponent("C0001.MP4")
        try writeSyntheticMP4(to: mp4URL, fps: 25, frameCount: 50, audioTrackCount: 2, audioDurationSeconds: 1.8, portraitTransform: false, creationDate: date)
        try fm.setAttributes([.modificationDate: date], ofItemAtPath: mp4URL.path)

        let xmlURL = clipDir.appendingPathComponent("C0001M01.XML")
        let xmlStr = """
        <?xml version="1.0" encoding="UTF-8"?>
        <NonRealTimeMeta xmlns="urn:schemas-professionalDisc:nonRealTimeMeta:ver.2.20">
            <Device manufacturer="Sony" modelName="ILME-FX3" serialNo="0001"/>
            <CreationDate value="2026-10-05T11:22:00+08:00"/>
        </NonRealTimeMeta>
        """
        try xmlStr.write(to: xmlURL, atomically: true, encoding: .utf8)
        try fm.setAttributes([.modificationDate: date], ofItemAtPath: xmlURL.path)
    }

    public static func makeCanon(at root: URL) throws {
        let fm = FileManager.default
        let dir = root.appendingPathComponent("DCIM/100CANON", isDirectory: true)
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)

        let date = makeDate(2026, 8, 12, 9, 15, 0)
        try writeEXIFJPEG(at: dir.appendingPathComponent("IMG_0001.JPG"), make: "Canon", model: "Canon EOS R5", exifDate: "2026:08:12 09:15:00", mtime: date)
        try writeRandomFile(at: dir.appendingPathComponent("IMG_0001.CR3"), size: 24576, mtime: date)
        let mp4 = dir.appendingPathComponent("MVI_0002.MP4")
        try writeSyntheticMP4(to: mp4, fps: 25, frameCount: 50, audioTrackCount: 2, audioDurationSeconds: 1.8, portraitTransform: false, creationDate: date)
        try fm.setAttributes([.modificationDate: date], ofItemAtPath: mp4.path)
        try writeRandomFile(at: dir.appendingPathComponent("MVI_0002.THM"), size: 1024, mtime: date)
    }

    public static func makeFujifilm(at root: URL) throws {
        let fm = FileManager.default
        let dir = root.appendingPathComponent("DCIM/100_FUJI", isDirectory: true)
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)

        let date = makeDate(2026, 7, 19, 17, 40, 0)
        try writeEXIFJPEG(at: dir.appendingPathComponent("DSCF0001.JPG"), make: "FUJIFILM", model: "X-T5", exifDate: "2026:07:19 17:40:00", mtime: date)
        try writeRandomFile(at: dir.appendingPathComponent("DSCF0001.RAF"), size: 22000, mtime: date)
        let mov = dir.appendingPathComponent("DSCF0002.MOV")
        try writeSyntheticMP4(to: mov, fps: 25, frameCount: 50, audioTrackCount: 2, audioDurationSeconds: 1.8, portraitTransform: false, creationDate: date)
        try fm.setAttributes([.modificationDate: date], ofItemAtPath: mov.path)
    }

    public static func makePanasonic(at root: URL) throws {
        let fm = FileManager.default
        let dir = root.appendingPathComponent("DCIM/100_PANA", isDirectory: true)
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)

        let date = makeDate(2026, 6, 3, 16, 5, 0)
        try writeEXIFJPEG(at: dir.appendingPathComponent("P1000001.JPG"), make: "Panasonic", model: "DC-GH7", exifDate: "2026:06:03 16:05:00", mtime: date)
        try writeRandomFile(at: dir.appendingPathComponent("P1000001.RW2"), size: 21000, mtime: date)
        let mov = dir.appendingPathComponent("P1000002.MOV")
        try writeSyntheticMP4(to: mov, fps: 25, frameCount: 50, audioTrackCount: 2, audioDurationSeconds: 1.8, portraitTransform: false, creationDate: date)
        try fm.setAttributes([.modificationDate: date], ofItemAtPath: mov.path)
    }

    public static func makeDJIDrone(at root: URL) throws {
        let fm = FileManager.default
        let dir = root.appendingPathComponent("DCIM/100MEDIA", isDirectory: true)
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)

        let date = makeDate(2026, 5, 10, 12, 0, 0)
        try writeEXIFJPEG(at: dir.appendingPathComponent("DJI_0001.JPG"), make: "DJI", model: "DJI Mini 4 Pro", exifDate: "2026:05:10 12:00:00", mtime: date)
        try writeRandomFile(at: dir.appendingPathComponent("DJI_0001.DNG"), size: 18000, mtime: date)
        let mp4 = dir.appendingPathComponent("DJI_0002.MP4")
        try writeSyntheticMP4(to: mp4, fps: 25, frameCount: 50, audioTrackCount: 0, audioDurationSeconds: 0, portraitTransform: false)
        try fm.setAttributes([.modificationDate: date], ofItemAtPath: mp4.path)
        try writeRandomFile(at: dir.appendingPathComponent("DJI_0002.SRT"), size: 512, mtime: date)
    }

    public static func writeEXIFJPEG(at url: URL, make: String, model: String, exifDate: String, mtime: Date) throws {
        let cs = CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(data: nil, width: 32, height: 32, bitsPerComponent: 8, bytesPerRow: 0, space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
              let img = ctx.makeImage(),
              let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.jpeg.identifier as CFString, 1, nil) else {
            throw FixtureError.writerFailed("Failed to create EXIF JPEG at \(url.path)")
        }
        let props: [CFString: Any] = [
            kCGImagePropertyTIFFDictionary: [
                kCGImagePropertyTIFFMake: make,
                kCGImagePropertyTIFFModel: model,
                kCGImagePropertyTIFFDateTime: exifDate
            ],
            kCGImagePropertyExifDictionary: [
                kCGImagePropertyExifDateTimeOriginal: exifDate,
                kCGImagePropertyExifDateTimeDigitized: exifDate
            ]
        ]
        CGImageDestinationAddImage(dest, img, props as CFDictionary)
        guard CGImageDestinationFinalize(dest) else {
            throw FixtureError.writerFailed("CGImageDestinationFinalize failed at \(url.path)")
        }
        try FileManager.default.setAttributes([.modificationDate: mtime], ofItemAtPath: url.path)
    }

    public static func writeRandomFile(at url: URL, size: Int, mtime: Date) throws {
        var bytes = [UInt8](repeating: 0, count: size)
        for i in 0..<size {
            bytes[i] = UInt8((i * 131 + 17) & 0xFF)
        }
        try Data(bytes).write(to: url)
        try FileManager.default.setAttributes([.modificationDate: mtime], ofItemAtPath: url.path)
    }

    private static func makeDate(_ y: Int, _ m: Int, _ d: Int, _ h: Int, _ min: Int, _ s: Int) -> Date {
        var comps = DateComponents()
        comps.calendar = Calendar(identifier: .gregorian)
        comps.timeZone = TimeZone.current
        comps.year = y; comps.month = m; comps.day = d
        comps.hour = h; comps.minute = min; comps.second = s
        return comps.date ?? Date()
    }

    public static func writeSyntheticMP4(
        to url: URL,
        fps: Int32,
        frameCount: Int,
        audioTrackCount: Int,
        audioDurationSeconds: Double,
        portraitTransform: Bool,
        creationDate: Date? = nil
    ) throws {
        try? FileManager.default.removeItem(at: url)
        let ext = url.pathExtension.uppercased()
        let fileType: AVFileType = (ext == "MOV") ? .mov : .mp4
        let writer = try AVAssetWriter(outputURL: url, fileType: fileType)
        writer.movieTimeScale = 600
        if let cd = creationDate {
            let item = AVMutableMetadataItem()
            item.keySpace = .common
            item.key = AVMetadataKey.commonKeyCreationDate as (NSCopying & NSObjectProtocol)
            item.value = ISO8601DateFormatter().string(from: cd) as NSString
            writer.metadata = [item]
        }

        let width = 640
        let height = 360
        let videoSettings: [String: Any] = [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: width,
            AVVideoHeightKey: height
        ]
        let videoInput = AVAssetWriterInput(mediaType: .video, outputSettings: videoSettings)
        videoInput.expectsMediaDataInRealTime = false
        if portraitTransform {
            videoInput.transform = CGAffineTransform(rotationAngle: .pi / 2)
        }

        let adaptor = AVAssetWriterInputPixelBufferAdaptor(
            assetWriterInput: videoInput,
            sourcePixelBufferAttributes: [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
                kCVPixelBufferWidthKey as String: width,
                kCVPixelBufferHeightKey as String: height
            ]
        )
        writer.add(videoInput)

        var audioInputs: [AVAssetWriterInput] = []
        let audioSettings: [String: Any] = [
            AVFormatIDKey: kAudioFormatMPEG4AAC,
            AVSampleRateKey: 44100,
            AVNumberOfChannelsKey: 1,
            AVEncoderBitRateKey: 64000
        ]
        for _ in 0..<audioTrackCount {
            let aInput = AVAssetWriterInput(mediaType: .audio, outputSettings: audioSettings)
            aInput.expectsMediaDataInRealTime = false
            writer.add(aInput)
            audioInputs.append(aInput)
        }

        guard writer.startWriting() else {
            throw FixtureError.writerFailed(writer.error?.localizedDescription ?? "startWriting failed")
        }
        writer.startSession(atSourceTime: .zero)

        let totalVideoSeconds = Double(frameCount) / Double(fps)
        let timescale: Int32 = 600
        let frameTicks = CMTimeValue(Int(timescale) / Int(fps))

        // Write video frames synchronously on feed loop
        let videoQueue = DispatchQueue(label: "fixture.video")
        let audioGroup = DispatchGroup()

        audioGroup.enter()
        var frameIdx = 0
        videoInput.requestMediaDataWhenReady(on: videoQueue) {
            while videoInput.isReadyForMoreMediaData {
                if frameIdx >= frameCount {
                    videoInput.markAsFinished()
                    audioGroup.leave()
                    return
                }
                let pts = CMTime(value: CMTimeValue(frameIdx) * frameTicks, timescale: timescale)
                if let pb = makePatternPixelBuffer(width: width, height: height, frameIndex: frameIdx) {
                    adaptor.append(pb, withPresentationTime: pts)
                }
                frameIdx += 1
            }
        }

        for (idx, aInput) in audioInputs.enumerated() {
            audioGroup.enter()
            let aQueue = DispatchQueue(label: "fixture.audio.\(idx)")
            let sampleRate = 44100
            let totalSamples = Int(audioDurationSeconds * Double(sampleRate))
            let chunkSamples = 1024
            var writtenSamples = 0
            aInput.requestMediaDataWhenReady(on: aQueue) {
                while aInput.isReadyForMoreMediaData {
                    if writtenSamples >= totalSamples {
                        aInput.markAsFinished()
                        audioGroup.leave()
                        return
                    }
                    let count = min(chunkSamples, totalSamples - writtenSamples)
                    if let sb = makeSilentAudioBuffer(sampleCount: count, sampleRate: sampleRate, startSample: writtenSamples) {
                        aInput.append(sb)
                    }
                    writtenSamples += count
                }
            }
        }

        audioGroup.wait()

        let sem = DispatchSemaphore(value: 0)
        writer.endSession(atSourceTime: CMTime(seconds: totalVideoSeconds, preferredTimescale: timescale))
        writer.finishWriting {
            sem.signal()
        }
        sem.wait()

        if writer.status != .completed {
            throw FixtureError.writerFailed(writer.error?.localizedDescription ?? "finishWriting status=\(writer.status.rawValue)")
        }
    }

    private static func makePatternPixelBuffer(width: Int, height: Int, frameIndex: Int) -> CVPixelBuffer? {
        var pb: CVPixelBuffer?
        let status = CVPixelBufferCreate(
            kCFAllocatorDefault,
            width,
            height,
            kCVPixelFormatType_32BGRA,
            [
                kCVPixelBufferCGImageCompatibilityKey as String: true,
                kCVPixelBufferCGBitmapContextCompatibilityKey as String: true
            ] as CFDictionary,
            &pb
        )
        guard status == kCVReturnSuccess, let buffer = pb else { return nil }
        CVPixelBufferLockBaseAddress(buffer, [])
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
        if let base = CVPixelBufferGetBaseAddress(buffer) {
            let bytesPerRow = CVPixelBufferGetBytesPerRow(buffer)
            let cs = CGColorSpaceCreateDeviceRGB()
            if let ctx = CGContext(
                data: base,
                width: width,
                height: height,
                bitsPerComponent: 8,
                bytesPerRow: bytesPerRow,
                space: cs,
                bitmapInfo: CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue
            ) {
                ctx.setFillColor(red: 0.12, green: 0.2, blue: 0.35, alpha: 1.0)
                ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))

                // Draw sharp moving rectangles so Laplacian variance picks distinct crisp frames
                let x = CGFloat((frameIndex * 7) % (width - 80))
                let y = CGFloat((frameIndex * 5) % (height - 80))
                ctx.setFillColor(red: 0.95, green: 0.85, blue: 0.25, alpha: 1.0)
                ctx.fill(CGRect(x: x, y: y, width: 64, height: 64))
                ctx.setStrokeColor(red: 1, green: 1, blue: 1, alpha: 1)
                ctx.setLineWidth(3)
                ctx.stroke(CGRect(x: x + 8, y: y + 8, width: 48, height: 48))
            }
        }
        return buffer
    }

    private static func makeSilentAudioBuffer(sampleCount: Int, sampleRate: Int, startSample: Int) -> CMSampleBuffer? {
        var asbd = AudioStreamBasicDescription(
            mSampleRate: Float64(sampleRate),
            mFormatID: kAudioFormatLinearPCM,
            mFormatFlags: kAudioFormatFlagIsSignedInteger | kAudioFormatFlagIsPacked,
            mBytesPerPacket: 2,
            mFramesPerPacket: 1,
            mBytesPerFrame: 2,
            mChannelsPerFrame: 1,
            mBitsPerChannel: 16,
            mReserved: 0
        )
        var formatDesc: CMAudioFormatDescription?
        CMAudioFormatDescriptionCreate(
            allocator: kCFAllocatorDefault,
            asbd: &asbd,
            layoutSize: 0,
            layout: nil,
            magicCookieSize: 0,
            magicCookie: nil,
            extensions: nil,
            formatDescriptionOut: &formatDesc
        )
        guard let fmt = formatDesc else { return nil }

        let byteCount = sampleCount * 2
        var blockBuf: CMBlockBuffer?
        CMBlockBufferCreateWithMemoryBlock(
            allocator: kCFAllocatorDefault,
            memoryBlock: nil,
            blockLength: byteCount,
            blockAllocator: kCFAllocatorDefault,
            customBlockSource: nil,
            offsetToData: 0,
            dataLength: byteCount,
            flags: 0,
            blockBufferOut: &blockBuf
        )
        guard let block = blockBuf else { return nil }
        CMBlockBufferFillDataBytes(with: 0, blockBuffer: block, offsetIntoDestination: 0, dataLength: byteCount)

        var timing = CMSampleTimingInfo(
            duration: CMTime(value: 1, timescale: CMTimeScale(sampleRate)),
            presentationTimeStamp: CMTime(value: CMTimeValue(startSample), timescale: CMTimeScale(sampleRate)),
            decodeTimeStamp: .invalid
        )
        var sampleBuffer: CMSampleBuffer?
        CMSampleBufferCreateReady(
            allocator: kCFAllocatorDefault,
            dataBuffer: block,
            formatDescription: fmt,
            sampleCount: sampleCount,
            sampleTimingEntryCount: 1,
            sampleTimingArray: &timing,
            sampleSizeEntryCount: 0,
            sampleSizeArray: nil,
            sampleBufferOut: &sampleBuffer
        )
        return sampleBuffer
    }
}
