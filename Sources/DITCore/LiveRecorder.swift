@preconcurrency import AVFoundation
import CoreImage
@preconcurrency import CoreVideo
import Foundation

/// Shared host clock for the 30 Hz program and 48 kHz stereo master. No blocking
/// on capture or audio callbacks, even when a disk stalls or the encoder falls behind.
public final class LiveRecorder: @unchecked Sendable {
    private let queue = DispatchQueue(label:"dit.live.movie",qos:.userInitiated)
    private let videoBudget = DispatchSemaphore(value: 3)
    private let audioBudget = DispatchSemaphore(value: 60)
    private var writer: AVAssetWriter?
    private var video: AVAssetWriterInput?
    private var sound: AVAssetWriterInput?
    private var adaptor: AVAssetWriterInputPixelBufferAdaptor?
    private var format: CMAudioFormatDescription?
    private var origin = 0.0
    private var sample: Int64 = 0
    private var lastVideo = -1.0
    private let poolLock = NSLock()
    private var sharedPool: CVPixelBufferPool?
    private var report: ((Result<URL,Error>) -> Void)?
    public init() {}

    public func start(geometry: LiveVideoGeometry, audio: Bool, folder: URL,
                      completion: @escaping (Result<URL,Error>) -> Void) {
        queue.async { [self] in
            guard writer == nil else { completion(.failure(CocoaError(.fileWriteFileExists))); return }
            report = completion
            do {
                let directory = folder.resolvingSymlinksInPath()
                var ancestor = directory
                while !FileManager.default.fileExists(atPath:ancestor.path) && ancestor.path != "/" {
                    ancestor.deleteLastPathComponent()
                }
                let values = try ancestor.resourceValues(forKeys:[.volumeIsRemovableKey,.volumeIsInternalKey])
                guard values.volumeIsRemovable != true, values.volumeIsInternal != false else {
                    throw CocoaError(.fileWriteNoPermission)
                }
                try FileManager.default.createDirectory(at:directory,withIntermediateDirectories:true)
                let url = directory.appendingPathComponent("DIT-\(Int(Date().timeIntervalSince1970))-\(UUID().uuidString.prefix(5)).mov")
                let w = try AVAssetWriter(outputURL:url,fileType:.mov)
                w.movieFragmentInterval = CMTime(seconds:5,preferredTimescale:600)
                let input = AVAssetWriterInput(mediaType:.video,outputSettings:[
                    AVVideoCodecKey:AVVideoCodecType.h264, AVVideoWidthKey:geometry.pixelWidth, AVVideoHeightKey:geometry.pixelHeight,
                    AVVideoCompressionPropertiesKey:[AVVideoAverageBitRateKey:max(geometry.pixelWidth,geometry.pixelHeight) > 1920 ? 48_000_000 : 14_000_000,AVVideoExpectedSourceFrameRateKey:30],
                    AVVideoColorPropertiesKey:[AVVideoColorPrimariesKey:AVVideoColorPrimaries_ITU_R_709_2,
                        AVVideoTransferFunctionKey:AVVideoTransferFunction_ITU_R_709_2,AVVideoYCbCrMatrixKey:AVVideoYCbCrMatrix_ITU_R_709_2]
                ])
                input.expectsMediaDataInRealTime = true
                guard w.canAdd(input) else { throw CocoaError(.featureUnsupported) }
                w.add(input)
                video = input
                adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput:input,sourcePixelBufferAttributes:[
                    kCVPixelBufferPixelFormatTypeKey as String:kCVPixelFormatType_32BGRA,
                    kCVPixelBufferWidthKey as String:geometry.pixelWidth,kCVPixelBufferHeightKey as String:geometry.pixelHeight,
                    kCVPixelBufferMetalCompatibilityKey as String:true,
                    kCVPixelBufferIOSurfacePropertiesKey as String:[:]
                ])
                if audio {
                    var asbd = AudioStreamBasicDescription(mSampleRate:48000,mFormatID:kAudioFormatLinearPCM,
                        mFormatFlags:kAudioFormatFlagIsSignedInteger | kAudioFormatFlagIsPacked,mBytesPerPacket:4,
                        mFramesPerPacket:1,mBytesPerFrame:4,mChannelsPerFrame:2,mBitsPerChannel:16,mReserved:0)
                    guard CMAudioFormatDescriptionCreate(allocator:kCFAllocatorDefault,asbd:&asbd,layoutSize:0,
                        layout:nil,magicCookieSize:0,magicCookie:nil,extensions:nil,formatDescriptionOut:&format) == noErr,
                          let format else { throw CocoaError(.featureUnsupported) }
                    let a = AVAssetWriterInput(mediaType:.audio,outputSettings:nil,sourceFormatHint:format)
                    a.expectsMediaDataInRealTime = true
                    guard w.canAdd(a) else { throw CocoaError(.featureUnsupported) }
                    w.add(a)
                    sound = a
                }
                guard w.startWriting() else { throw w.error ?? CocoaError(.fileWriteUnknown) }
                w.startSession(atSourceTime:.zero)
                sample = 0
                lastVideo = -1
                origin = ProcessInfo.processInfo.systemUptime
                writer = w
                poolLock.lock()
                sharedPool = adaptor?.pixelBufferPool
                poolLock.unlock()
            } catch { finish(.failure(error)) }
        }
    }

    /// Borrows a Metal/IOSurface-backed `CVPixelBuffer` directly from `AVAssetWriter`'s pool for zero-copy GPU recording.
    public func borrowPixelBuffer() -> CVPixelBuffer? {
        poolLock.lock()
        let pool = sharedPool
        poolLock.unlock()
        guard let pool else { return nil }
        var pb: CVPixelBuffer?
        guard CVPixelBufferPoolCreatePixelBuffer(nil, pool, &pb) == kCVReturnSuccess else { return nil }
        return pb
    }

    /// Zero-copy append of an already-rendered GPU `CVPixelBuffer` (from `borrowPixelBuffer()`) directly to hardware H.264 encoder.
    public func append(pixelBuffer: CVPixelBuffer, time: Double) {
        guard videoBudget.wait(timeout:.now()) == .success else { return }
        queue.async { [self] in
            defer { videoBudget.signal() }
            guard let w = writer, time >= origin, let adaptor, time > lastVideo else { return }
            if w.status == .failed { finish(.failure(w.error ?? CocoaError(.fileWriteUnknown))); return }
            guard video?.isReadyForMoreMediaData == true else { return }
            let pts = CMTime(seconds:time-origin,preferredTimescale:60000)
            if adaptor.append(pixelBuffer,withPresentationTime:pts) { lastVideo = time }
            else { finish(.failure(w.error ?? CocoaError(.fileWriteUnknown))) }
        }
    }

    public func append(_ image: CGImage, time: Double) {
        guard videoBudget.wait(timeout:.now()) == .success else { return }
        queue.async { [self] in
            defer { videoBudget.signal() }
            guard let w = writer, time >= origin, let adaptor, time > lastVideo else { return }
            if w.status == .failed { finish(.failure(w.error ?? CocoaError(.fileWriteUnknown))); return }
            guard video?.isReadyForMoreMediaData == true, let pool = adaptor.pixelBufferPool else { return }
            var buffer: CVPixelBuffer?
            guard CVPixelBufferPoolCreatePixelBuffer(nil,pool,&buffer) == kCVReturnSuccess, let buffer else { return }
            let ci = CIImage(cgImage:image,options:[.colorSpace:NSNull()])
            HardwareAccelerator.shared.metalCIContext.render(ci,to:buffer,bounds:ci.extent,colorSpace:nil)
            let pts = CMTime(seconds:time-origin,preferredTimescale:60000)
            if adaptor.append(buffer,withPresentationTime:pts) { lastVideo = time }
            else { finish(.failure(w.error ?? CocoaError(.fileWriteUnknown))) }
        }
    }

    public func append(_ pcm: [Float], time: Double) {
        guard !pcm.isEmpty, audioBudget.wait(timeout:.now()) == .success else { return }
        queue.async { [self] in
            defer { audioBudget.signal() }
            guard let w = writer, let sound, let format, time >= origin, sound.isReadyForMoreMediaData else { return }
            let frames = pcm.count/2, bytes = frames*4
            let target = Int64((time-origin)*48000)
            if sample == 0 || target-sample > 2400 { sample = target }
            guard target+2400 >= sample else { return }
            var data: CMBlockBuffer?
            guard CMBlockBufferCreateWithMemoryBlock(allocator:kCFAllocatorDefault,memoryBlock:nil,blockLength:bytes,
                blockAllocator:kCFAllocatorDefault,customBlockSource:nil,offsetToData:0,dataLength:bytes,flags:0,
                blockBufferOut:&data) == noErr, let data else { return }
            let ints = pcm.map { Int16(max(-1,min(1,$0))*32767) }
            let status = ints.withUnsafeBytes { CMBlockBufferReplaceDataBytes(with:$0.baseAddress!,blockBuffer:data,
                offsetIntoDestination:0,dataLength:bytes) }
            var output: CMSampleBuffer?
            guard status == noErr, CMAudioSampleBufferCreateReadyWithPacketDescriptions(allocator:kCFAllocatorDefault,
                dataBuffer:data,formatDescription:format,sampleCount:frames,
                presentationTimeStamp:CMTime(value:sample,timescale:48000),packetDescriptions:nil,
                sampleBufferOut:&output) == noErr, let output else { return }
            if !sound.append(output) { finish(.failure(w.error ?? CocoaError(.fileWriteUnknown))); return }
            sample += Int64(frames)
        }
    }

    public func stop() {
        queue.async { [self] in
            guard let w = writer else { return }
            guard lastVideo >= 0 else {
                w.cancelWriting()
                finish(.failure(w.error ?? CocoaError(.fileWriteUnknown)))
                return
            }
            video?.markAsFinished()
            sound?.markAsFinished()
            w.finishWriting {
                self.queue.async {
                    guard let w = self.writer else { return }
                    self.finish(w.status == .completed ? .success(w.outputURL) : .failure(w.error ?? CocoaError(.fileWriteUnknown)))
                }
            }
        }
    }

    private func finish(_ result: Result<URL,Error>) {
        poolLock.lock()
        sharedPool = nil
        poolLock.unlock()
        if writer?.status == .writing { writer?.cancelWriting() }
        writer = nil
        video = nil
        sound = nil
        adaptor = nil
        format = nil
        let callback = report
        report = nil
        callback?(result)
    }
}
