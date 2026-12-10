import Foundation
import AVFoundation
import CoreImage
import CoreMedia
import CoreVideo
import VideoToolbox

public final class ProResLogTranscoder {
    private let lock = NSLock()
    private var cancelled = false

    public init() {}

    public func cancel() {
        lock.lock()
        cancelled = true
        lock.unlock()
    }

    private func isCancelled() -> Bool {
        lock.lock()
        let v = cancelled
        lock.unlock()
        return v
    }

    public func transcode(
        sourceURL: URL,
        outputPartialURL: URL,
        codecPreset: TranscodeCodecPreset,
        container: TranscodeContainer,
        grading: ColorGradingConfig,
        lutLibrary: LUTLibrary = .shared,
        maxResolution: TranscodeResolutionCap,
        qualityRF: Int,
        targetBitrateMbps: Int? = nil,
        progress: ((TranscodeProgress) -> Void)? = nil
    ) throws {
        lock.lock()
        cancelled = false
        lock.unlock()

        let colorFilters = try ColorPipeline.makeFilters(grading: grading, lutLibrary: lutLibrary)

        let asset = AVURLAsset(url: sourceURL, options: [AVURLAssetPreferPreciseDurationAndTimingKey: true])
        let sem = DispatchSemaphore(value: 0)
        var loadedVideoTracks: [AVAssetTrack] = []
        var loadedAudioTracks: [AVAssetTrack] = []
        var loadedDuration: CMTime = .zero
        var loadError: Error?

        Task {
            do {
                loadedDuration = try await asset.load(.duration)
                loadedVideoTracks = try await asset.loadTracks(withMediaType: .video)
                loadedAudioTracks = try await asset.loadTracks(withMediaType: .audio)
            } catch {
                loadError = error
            }
            sem.signal()
        }
        sem.wait()

        if let err = loadError {
            throw TranscodeError.processFailed(-1, err.localizedDescription)
        }
        guard let videoTrack = loadedVideoTracks.first else {
            throw TranscodeError.outputVerificationFailed("源文件中不包含视频轨道")
        }

        let naturalSize: CGSize
        let preferredTransform: CGAffineTransform
        let nominalFPS: Float
        let trackSem = DispatchSemaphore(value: 0)
        var nsSize: CGSize = .zero
        var pTransform: CGAffineTransform = .identity
        var fpsVal: Float = 30.0

        Task {
            nsSize = (try? await videoTrack.load(.naturalSize)) ?? .zero
            pTransform = (try? await videoTrack.load(.preferredTransform)) ?? .identity
            if let fps = try? await videoTrack.load(.nominalFrameRate), fps > 0 {
                fpsVal = fps
            }
            trackSem.signal()
        }
        trackSem.wait()

        naturalSize = nsSize
        preferredTransform = pTransform
        nominalFPS = fpsVal

        let transformedRect = CGRect(origin: .zero, size: naturalSize).applying(preferredTransform)
        let orientedWidth = abs(transformedRect.width) > 0 ? abs(transformedRect.width) : naturalSize.width
        let orientedHeight = abs(transformedRect.height) > 0 ? abs(transformedRect.height) : naturalSize.height
        let targetSize = computeEvenTargetSize(
            sourceWidth: orientedWidth,
            sourceHeight: orientedHeight,
            cap: maxResolution
        )

        let isUnrotated = abs(preferredTransform.a - 1.0) < 1e-4 &&
                          abs(preferredTransform.d - 1.0) < 1e-4 &&
                          abs(preferredTransform.b) < 1e-4 &&
                          abs(preferredTransform.c) < 1e-4
        let needScale = abs(orientedWidth - targetSize.width) > 0.5 || abs(orientedHeight - targetSize.height) > 0.5
        let useZeroCopyDirectBuffer = colorFilters.isEmpty && !needScale && isUnrotated

        // Match pixel format precision to target bit depth (avoids 64-bit half-float bandwidth waste on 8-bit/Proxy/LT)
        let useHighBitDepth = (codecPreset == .prores422 ||
                               codecPreset == .prores422HQ ||
                               codecPreset == .prores4444 ||
                               codecPreset == .prores4444XQ ||
                               codecPreset == .vtH265_10bit)

        let pixelFormat: OSType = {
            if useZeroCopyDirectBuffer {
                return useHighBitDepth
                    ? kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange
                    : kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
            }
            return useHighBitDepth ? kCVPixelFormatType_64RGBAHalf : kCVPixelFormatType_32BGRA
        }()

        let reader = try AVAssetReader(asset: asset)
        let videoOutputSettings: [String: Any] = [
            kCVPixelBufferPixelFormatTypeKey as String: pixelFormat,
            kCVPixelBufferIOSurfacePropertiesKey as String: [:]
        ]

        let videoReaderOutput: AVAssetReaderOutput
        if isUnrotated {
            // Fast hardware-direct track decode (bypasses slow AVMutableVideoComposition compositor!)
            let trackOut = AVAssetReaderTrackOutput(track: videoTrack, outputSettings: videoOutputSettings)
            trackOut.alwaysCopiesSampleData = false
            videoReaderOutput = trackOut
        } else {
            let compOut = AVAssetReaderVideoCompositionOutput(
                videoTracks: [videoTrack],
                videoSettings: videoOutputSettings
            )
            compOut.alwaysCopiesSampleData = false
            let comp = AVMutableVideoComposition()
            comp.renderSize = CGSize(width: orientedWidth, height: orientedHeight)
            comp.frameDuration = CMTime(value: 1, timescale: CMTimeScale(max(1, Int32(round(nominalFPS)))))
            let instruction = AVMutableVideoCompositionInstruction()
            instruction.timeRange = CMTimeRange(start: .zero, duration: loadedDuration.isValid ? loadedDuration : CMTime(seconds: 36000, preferredTimescale: 600))
            let layerInst = AVMutableVideoCompositionLayerInstruction(assetTrack: videoTrack)
            let tx = -transformedRect.minX
            let ty = -transformedRect.minY
            let fixedTransform = preferredTransform.concatenating(CGAffineTransform(translationX: tx, y: ty))
            layerInst.setTransform(fixedTransform, at: .zero)
            instruction.layerInstructions = [layerInst]
            comp.instructions = [instruction]
            compOut.videoComposition = comp
            videoReaderOutput = compOut
        }

        guard reader.canAdd(videoReaderOutput) else {
            throw TranscodeError.processFailed(-1, "无法配置 AVAssetReader 视频解码器")
        }
        reader.add(videoReaderOutput)

        var audioReaderOutput: AVAssetReaderAudioMixOutput?
        if !loadedAudioTracks.isEmpty {
            let pcmSettings: [String: Any] = [
                AVFormatIDKey: kAudioFormatLinearPCM,
                AVLinearPCMIsBigEndianKey: false,
                AVLinearPCMIsFloatKey: false,
                AVLinearPCMBitDepthKey: 16,
                AVLinearPCMIsNonInterleaved: false
            ]
            let aOut = AVAssetReaderAudioMixOutput(audioTracks: loadedAudioTracks, audioSettings: pcmSettings)
            aOut.alwaysCopiesSampleData = false
            if reader.canAdd(aOut) {
                reader.add(aOut)
                audioReaderOutput = aOut
            }
        }

        let fileType: AVFileType = (container == .mp4) ? .mp4 : .mov
        let fm = FileManager.default
        try? fm.removeItem(at: outputPartialURL)
        let writer = try AVAssetWriter(outputURL: outputPartialURL, fileType: fileType)

        let avCodec = try mapAVVideoCodec(codecPreset)
        var videoSettings: [String: Any] = [
            AVVideoCodecKey: avCodec,
            AVVideoWidthKey: Int(targetSize.width),
            AVVideoHeightKey: Int(targetSize.height)
        ]

        var compressionProps: [String: Any] = [
            AVVideoExpectedSourceFrameRateKey: Double(max(1, round(nominalFPS)))
        ]
        if !codecPreset.isProRes {
            let bps: Int
            if let explicitMbps = targetBitrateMbps, explicitMbps > 0 {
                bps = explicitMbps * 1_000_000
            } else {
                let pixelCount = Double(targetSize.width * targetSize.height)
                let base4KBitrate = 42_000_000.0
                let scale = max(0.15, pixelCount / (3840.0 * 2160.0))
                let rfFactor = pow(2.0, Double(22 - qualityRF) / 4.0)
                bps = Int(base4KBitrate * scale * rfFactor)
            }
            compressionProps[AVVideoAverageBitRateKey] = max(1_500_000, bps)
            if codecPreset == .vtH265_10bit {
                compressionProps[AVVideoProfileLevelKey] = kVTProfileLevel_HEVC_Main10_AutoLevel as String
            }
        }
        videoSettings[AVVideoCompressionPropertiesKey] = compressionProps

        // Tag output color properties appropriately
        let outSpace = grading.effectiveOutputSpace
        if !grading.isActive || outSpace == .rec709 {
            videoSettings[AVVideoColorPropertiesKey] = [
                AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2,
                AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2,
                AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2
            ]
        } else if outSpace == .displayP3 {
            videoSettings[AVVideoColorPropertiesKey] = [
                AVVideoColorPrimariesKey: AVVideoColorPrimaries_P3_D65,
                AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2,
                AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2
            ]
        } else {
            videoSettings[AVVideoColorPropertiesKey] = [
                AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_2020,
                AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2,
                AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2
            ]
        }

        let videoInput = AVAssetWriterInput(mediaType: .video, outputSettings: videoSettings)
        videoInput.expectsMediaDataInRealTime = false

        let sourcePixelAttrs: [String: Any] = [
            kCVPixelBufferPixelFormatTypeKey as String: pixelFormat,
            kCVPixelBufferWidthKey as String: Int(targetSize.width),
            kCVPixelBufferHeightKey as String: Int(targetSize.height),
            kCVPixelBufferIOSurfacePropertiesKey as String: [:]
        ]
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(
            assetWriterInput: videoInput,
            sourcePixelBufferAttributes: sourcePixelAttrs
        )

        guard writer.canAdd(videoInput) else {
            throw TranscodeError.processFailed(-1, "AVAssetWriter 不支持所选编码参数：\(codecPreset.displayName)")
        }
        writer.add(videoInput)

        var audioInput: AVAssetWriterInput?
        if audioReaderOutput != nil {
            let audioSettings: [String: Any]
            if container == .mp4 {
                audioSettings = [
                    AVFormatIDKey: kAudioFormatMPEG4AAC,
                    AVSampleRateKey: 48000,
                    AVNumberOfChannelsKey: 2,
                    AVEncoderBitRateKey: 256_000
                ]
            } else {
                audioSettings = [
                    AVFormatIDKey: kAudioFormatLinearPCM,
                    AVSampleRateKey: 48000,
                    AVNumberOfChannelsKey: 2,
                    AVLinearPCMBitDepthKey: 16,
                    AVLinearPCMIsBigEndianKey: false,
                    AVLinearPCMIsFloatKey: false,
                    AVLinearPCMIsNonInterleaved: false
                ]
            }
            let aIn = AVAssetWriterInput(mediaType: .audio, outputSettings: audioSettings)
            aIn.expectsMediaDataInRealTime = false
            if writer.canAdd(aIn) {
                writer.add(aIn)
                audioInput = aIn
            }
        }

        guard reader.startReading() else {
            throw TranscodeError.processFailed(-1, reader.error?.localizedDescription ?? "无法读取源视频")
        }
        guard writer.startWriting() else {
            reader.cancelReading()
            throw TranscodeError.processFailed(-1, writer.error?.localizedDescription ?? "无法创建输出文件")
        }
        writer.startSession(atSourceTime: .zero)

        let ciContext = HardwareAccelerator.shared.makeVideoCIContext()
        let rawCIOpts: [CIImageOption: Any] = [.colorSpace: NSNull()]

        let totalSeconds = max(0.01, CMTimeGetSeconds(loadedDuration))
        let startWall = Date()
        let scaleX = targetSize.width / max(1, orientedWidth)
        let scaleY = targetSize.height / max(1, orientedHeight)
        let targetBounds = CGRect(origin: .zero, size: targetSize)

        let group = DispatchGroup()
        let videoQueue = DispatchQueue(label: "io.github.ditautoimport.prores.video", qos: .userInitiated)
        let audioQueue = DispatchQueue(label: "io.github.ditautoimport.prores.audio", qos: .userInitiated)
        var pipelineError: Error?
        let errLock = NSLock()
        var frameCount = 0
        var lastProgressEmit = Date.distantPast

        group.enter()
        videoInput.requestMediaDataWhenReady(on: videoQueue) {
            while videoInput.isReadyForMoreMediaData {
                var shouldStop = false
                autoreleasepool {
                    if self.isCancelled() {
                        reader.cancelReading()
                        videoInput.markAsFinished()
                        group.leave()
                        shouldStop = true
                        return
                    }

                    guard let sample = videoReaderOutput.copyNextSampleBuffer() else {
                        videoInput.markAsFinished()
                        group.leave()
                        shouldStop = true
                        return
                    }

                    guard let srcBuffer = CMSampleBufferGetImageBuffer(sample) else { return }
                    let pts = CMSampleBufferGetPresentationTimeStamp(sample)

                    if useZeroCopyDirectBuffer {
                        if !adaptor.append(srcBuffer, withPresentationTime: pts) {
                            errLock.lock()
                            pipelineError = TranscodeError.processFailed(-1, writer.error?.localizedDescription ?? "直通写入视频帧失败")
                            errLock.unlock()
                            videoInput.markAsFinished()
                            group.leave()
                            shouldStop = true
                            return
                        }
                    } else {
                        var ciImg = CIImage(cvPixelBuffer: srcBuffer, options: rawCIOpts)
                        if needScale {
                            ciImg = ciImg.transformed(by: CGAffineTransform(scaleX: scaleX, y: scaleY))
                                .cropped(to: targetBounds)
                        }
                        if !colorFilters.isEmpty {
                            ciImg = ColorPipeline.apply(filters: colorFilters, to: ciImg)
                        }

                        guard let pool = adaptor.pixelBufferPool else {
                            errLock.lock()
                            pipelineError = TranscodeError.processFailed(-1, "无法分配像素缓冲池")
                            errLock.unlock()
                            videoInput.markAsFinished()
                            group.leave()
                            shouldStop = true
                            return
                        }

                        var outBuf: CVPixelBuffer?
                        let cvStatus = CVPixelBufferPoolCreatePixelBuffer(nil, pool, &outBuf)
                        guard cvStatus == kCVReturnSuccess, let dstBuffer = outBuf else {
                            errLock.lock()
                            pipelineError = TranscodeError.processFailed(-1, "像素缓冲创建失败: \(cvStatus)")
                            errLock.unlock()
                            videoInput.markAsFinished()
                            group.leave()
                            shouldStop = true
                            return
                        }

                        ciContext.render(ciImg, to: dstBuffer, bounds: targetBounds, colorSpace: nil)

                        if !adaptor.append(dstBuffer, withPresentationTime: pts) {
                            errLock.lock()
                            pipelineError = TranscodeError.processFailed(-1, writer.error?.localizedDescription ?? "写入视频帧失败")
                            errLock.unlock()
                            videoInput.markAsFinished()
                            group.leave()
                            shouldStop = true
                            return
                        }
                    }

                    frameCount += 1
                    let now = Date()
                    if now.timeIntervalSince(lastProgressEmit) >= 0.15 {
                        lastProgressEmit = now
                        let currentSec = max(0, CMTimeGetSeconds(pts))
                        let frac = min(0.99, max(0.0, currentSec / totalSeconds))
                        let elapsed = max(0.01, now.timeIntervalSince(startWall))
                        let fps = Double(frameCount) / elapsed
                        let etaStr: String? = frac > 0.02
                            ? Self.formatETA(elapsed * (1.0 - frac) / frac)
                            : nil
                        progress?(TranscodeProgress(
                            fraction: frac,
                            fps: fps,
                            eta: etaStr,
                            rawLine: "AVFoundation \(codecPreset.shortBadge) frame \(frameCount)"
                        ))
                    }
                }
                if shouldStop { return }
            }
        }

        if let aOut = audioReaderOutput, let aIn = audioInput {
            group.enter()
            aIn.requestMediaDataWhenReady(on: audioQueue) {
                while aIn.isReadyForMoreMediaData {
                    var stopAudio = false
                    autoreleasepool {
                        if self.isCancelled() {
                            aIn.markAsFinished()
                            group.leave()
                            stopAudio = true
                            return
                        }
                        guard let sample = aOut.copyNextSampleBuffer() else {
                            aIn.markAsFinished()
                            group.leave()
                            stopAudio = true
                            return
                        }
                        if !aIn.append(sample) {
                            aIn.markAsFinished()
                            group.leave()
                            stopAudio = true
                            return
                        }
                    }
                    if stopAudio { return }
                }
            }
        }

        group.wait()

        if isCancelled() {
            writer.cancelWriting()
            try? fm.removeItem(at: outputPartialURL)
            throw TranscodeError.cancelled
        }

        if let err = pipelineError {
            writer.cancelWriting()
            try? fm.removeItem(at: outputPartialURL)
            throw err
        }

        if reader.status == .failed {
            writer.cancelWriting()
            try? fm.removeItem(at: outputPartialURL)
            throw TranscodeError.processFailed(-1, reader.error?.localizedDescription ?? "解码异常中断")
        }

        let finishSem = DispatchSemaphore(value: 0)
        writer.finishWriting {
            finishSem.signal()
        }
        finishSem.wait()

        guard writer.status == .completed else {
            try? fm.removeItem(at: outputPartialURL)
            throw TranscodeError.processFailed(-1, writer.error?.localizedDescription ?? "封装写入未完成")
        }

        progress?(TranscodeProgress(fraction: 1.0, fps: nil, eta: "00m00s", rawLine: "Completed"))
    }

    private func mapAVVideoCodec(_ preset: TranscodeCodecPreset) throws -> AVVideoCodecType {
        switch preset {
        case .prores422Proxy: return .proRes422Proxy
        case .prores422LT: return .proRes422LT
        case .prores422: return .proRes422
        case .prores422HQ: return .proRes422HQ
        case .prores4444: return .proRes4444
        case .prores4444XQ: return AVVideoCodecType(rawValue: "ap4x")
        case .vtH265_10bit, .vtH265_8bit: return .hevc
        case .vtH264: return .h264
        default:
            throw TranscodeError.processFailed(-1, "\(preset.displayName) 不属于原生 AVFoundation 编码路径")
        }
    }

    private func computeEvenTargetSize(sourceWidth: CGFloat, sourceHeight: CGFloat, cap: TranscodeResolutionCap) -> CGSize {
        var w = sourceWidth
        var h = sourceHeight
        if let maxDims = cap.dimensions {
            let maxW = CGFloat(maxDims.width)
            let maxH = CGFloat(maxDims.height)
            if w > maxW || h > maxH {
                let ratio = min(maxW / w, maxH / h)
                w *= ratio
                h *= ratio
            }
        }
        let evenW = max(2, Int((w / 2.0).rounded()) * 2)
        let evenH = max(2, Int((h / 2.0).rounded()) * 2)
        return CGSize(width: evenW, height: evenH)
    }

    private static func formatETA(_ seconds: Double) -> String {
        let s = max(0, Int(seconds.rounded()))
        let m = s / 60
        let rem = s % 60
        return String(format: "%02dm%02ds", m, rem)
    }
}
