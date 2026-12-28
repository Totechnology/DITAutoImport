import CoreGraphics
@preconcurrency import CoreVideo
import Foundation
import IOSurface
@preconcurrency import Metal
@preconcurrency import QuartzCore

/// Immutable GPU-resident frame delivered by a camera slot after Metal 4K->1080p supersampling & grading.
public final class LiveGPUFrame: @unchecked Sendable {
    /// Monitor texture (equals `cleanTexture` unless Hold-to-Compare bypass is held).
    public let monitorTexture: MTLTexture
    /// Graded clean output texture (`rgba16Float`, <= 1920 long edge).
    public let cleanTexture: MTLTexture
    /// Retained raw camera `CVPixelBuffer` (e.g., 4K NV12) enabling direct 4K -> 1080×1920 portrait supersampling.
    /// Cleared automatically on older ring entries so at most 1 capture buffer is ever held per camera.
    private let rawLock = NSLock()
    private var retainedRaw: CVPixelBuffer?
    public var rawPixelBuffer: CVPixelBuffer? {
        get { rawLock.withLock { retainedRaw } }
        set { rawLock.withLock { retainedRaw = newValue } }
    }
    /// Active cached GPU 3D LUT texture for this camera (used when direct-cropping 4K portrait).
    public let lutTexture: MTLTexture?
    public let orientation: LiveOrientation
    public let filter: LiveSupersampleFilter
    public let geometry: LiveVideoGeometry
    public let rawGeometry: LiveVideoGeometry
    /// Monotonic `ProcessInfo.processInfo.systemUptime` capture timestamp.
    public let captureTime: Double
    public let frameIndex: UInt64

    public init(
        monitorTexture: MTLTexture,
        cleanTexture: MTLTexture,
        rawPixelBuffer: CVPixelBuffer?,
        lutTexture: MTLTexture?,
        orientation: LiveOrientation,
        filter: LiveSupersampleFilter,
        geometry: LiveVideoGeometry,
        rawGeometry: LiveVideoGeometry,
        captureTime: Double,
        frameIndex: UInt64
    ) {
        self.monitorTexture = monitorTexture
        self.cleanTexture = cleanTexture
        self.retainedRaw = rawPixelBuffer
        self.lutTexture = lutTexture
        self.orientation = orientation
        self.filter = filter
        self.geometry = geometry
        self.rawGeometry = rawGeometry
        self.captureTime = captureTime
        self.frameIndex = frameIndex
    }
}

/// Real-time program clock & GPU telemetry published at 1 Hz.
public struct LiveProgramTelemetry: Equatable, Sendable {
    public var programFPS: Double = 0
    public var jitterP99MS: Double = 0
    public var gpuFrameMS: Double = 0
    public var droppedTicks: Int = 0
    public var direct4KPortraitActive: Bool = false
    public init() {}
}

/// Lock-protected 3-frame timestamped history per camera for beat-free 30.000fps program selection.
public final class LiveCameraFrameRing: @unchecked Sendable {
    private let lock = NSLock()
    private var frames: [LiveGPUFrame] = []
    private let maxCount = 3

    public init() {}

    public func push(_ frame: LiveGPUFrame) {
        lock.lock()
        for old in frames { old.rawPixelBuffer = nil }
        frames.append(frame)
        if frames.count > maxCount {
            frames.removeFirst(frames.count - maxCount)
        }
        lock.unlock()
    }

    public func clear() {
        lock.lock()
        frames.removeAll()
        lock.unlock()
    }

    public func latest() -> LiveGPUFrame? {
        lock.lock()
        defer { lock.unlock() }
        return frames.last
    }

    /// Selects the frame whose capture timestamp is closest to `targetTime` (typically `now - 1/30s`).
    public func select(near targetTime: Double) -> LiveGPUFrame? {
        lock.lock()
        defer { lock.unlock() }
        guard !frames.isEmpty else { return nil }
        var best = frames[frames.count - 1]
        var bestDist = abs(best.captureTime - targetTime)
        for i in stride(from: frames.count - 2, through: 0, by: -1) {
            let candidate = frames[i]
            let d = abs(candidate.captureTime - targetTime)
            if d < bestDist {
                best = candidate
                bestDist = d
            }
        }
        return best
    }
}

/// Factory for zero-copy `IOSurface`-display `CALayer`s compatible with SwiftUI, AppKit windows,
/// `cacheDisplay`, `CGWindowListCreateImage`, and 抖音直播伴侣 / OBS window capture.
public enum LiveSurfaceLayerFactory {
    public static func makeLayer() -> CALayer {
        let layer = CALayer()
        layer.contentsGravity = .resizeAspect
        layer.actions = [
            "contents": NSNull(),
            "bounds": NSNull(),
            "position": NSNull(),
            "hidden": NSNull()
        ]
        return layer
    }
}

/// Quad-buffered ring of Metal-wrapped `IOSurface` `CVPixelBuffer`s for tear-free zero-copy `CALayer.contents` display.
private final class LiveIOSurfaceRing {
    struct Entry {
        let pixelBuffer: CVPixelBuffer
        let cvMetalTex: CVMetalTexture
        let metalTex: MTLTexture
    }

    private var entries: [Entry] = []
    private var width = 0
    private var height = 0
    private var index = 0
    private static let colorSpacePlist: CFPropertyList? = {
        guard let cs = CGColorSpace(name: CGColorSpace.itur_709) else { return nil }
        return cs.copyPropertyList()
    }()

    func next(width w: Int, height h: Int, pipeline: LiveMetalPipeline) -> Entry? {
        guard w >= 2, h >= 2 else { return nil }
        if w != width || h != height || entries.count != 4 {
            entries.removeAll()
            width = w
            height = h
            index = 0
            let attrs: [String: Any] = [
                kCVPixelBufferIOSurfacePropertiesKey as String: [:],
                kCVPixelBufferMetalCompatibilityKey as String: true
            ]
            for _ in 0..<4 {
                var pb: CVPixelBuffer?
                guard CVPixelBufferCreate(
                    kCFAllocatorDefault,
                    w,
                    h,
                    kCVPixelFormatType_32BGRA,
                    attrs as CFDictionary,
                    &pb
                ) == kCVReturnSuccess, let pb,
                      let (cvTex, mtlTex) = pipeline.wrapOutputBGRA(pb) else {
                    entries.removeAll()
                    return nil
                }
                if let plist = Self.colorSpacePlist,
                   let surf = CVPixelBufferGetIOSurface(pb)?.takeUnretainedValue() {
                    IOSurfaceSetValue(surf, "IOSurfaceColorSpace" as CFString, plist)
                }
                entries.append(Entry(pixelBuffer: pb, cvMetalTex: cvTex, metalTex: mtlTex))
            }
        }
        let entry = entries[index & 3]
        index &+= 1
        return entry
    }
}

/// Fixed 30.000fps absolute-time GPU program compositor, zero-copy `IOSurface` presenter,
/// 4K direct portrait supersampler, zero-copy hardware recorder feeder, and 6Hz GPU scope thumbnailer.
public final class LiveProgramEngine: @unchecked Sendable {
    public let pipeline: LiveMetalPipeline
    private let queue = DispatchQueue(label: "io.github.ditautoimport.live.program-clock", qos: .userInteractive)
    private let inFlight = DispatchSemaphore(value: 3)
    private let stateLock = NSLock()

    // Camera inputs (4 slots)
    public let rings: [LiveCameraFrameRing] = (0..<4).map { _ in LiveCameraFrameRing() }

    // Attached CALayer display targets (fed zero-copy IOSurfaces)
    private var monitorLayers: [Int: CALayer] = [:]
    private var cleanCameraLayers: [Int: CALayer] = [:]
    private var programPreviewLayer: CALayer?
    private var programOutputLayer: CALayer?
    private var portraitOutputLayer: CALayer?

    // Configuration state
    private var scene = LiveScene()
    private var monitorHalfRate = false
    private var programOutputActive = false
    private var portraitOutputActive = false
    private var activeCleanCameras = Set<Int>()
    private var wantsScopes = false
    private var assist: LiveAssist = .none
    private var recording = false
    private weak var recorder: LiveRecorder?

    // Dissolve transition state
    private var dissolveStartTime: Double = 0
    private var dissolveDuration: Double = 0.30
    private var dissolvePending = false
    private var prevProgramTex: MTLTexture?

    // Reusable GPU render targets (distinct ping-pong A/B + dedicated dissolve output so prev/curr/out never alias!)
    private var landscapeTargetA: MTLTexture?
    private var landscapeTargetB: MTLTexture?
    private var landscapeDissolveTex: MTLTexture?
    private var portraitTargetA: MTLTexture?
    private var portraitTargetB: MTLTexture?
    private var portraitDissolveTex: MTLTexture?
    private var portraitDirectScratchH: MTLTexture?
    private var portraitDirectTex: MTLTexture?
    private var useBufferB = false

    // Quad-buffered zero-copy IOSurface presentation pools
    private let programSurfaceRing = LiveIOSurfaceRing()
    private let portraitSurfaceRing = LiveIOSurfaceRing()
    private let cameraMonitorRings = (0..<4).map { _ in LiveIOSurfaceRing() }
    private let cameraCleanRings = (0..<4).map { _ in LiveIOSurfaceRing() }

    // Latest completed CVPixelBuffers retained so newly opened clean windows display Frame 0 immediately without black flash
    private var latestProgramBuffer: CVPixelBuffer?
    private var latestPortraitBuffer: CVPixelBuffer?
    private var latestCameraBuffers: [Int: CVPixelBuffer] = [:]

    // Compact 320x180 shared thumbnails for CPU scopes (only read at <= 6 Hz when color panel / assist active)
    private var scopeThumbs: [Int: MTLTexture] = [:]
    private var lastScopeRead: Double = 0
    private var scopeBusy = false

    // Fixed 30.000fps absolute-time timer state
    private var timer: DispatchSourceTimer?
    private var isRunning = false
    private var originNanos: UInt64 = 0
    private var tickCount: UInt64 = 0
    private var frameCounter: UInt32 = 0
    // Protected by stateLock. A completion queued before a disconnect must not
    // repopulate the cleared layers, even if capture restarts immediately.
    private var presentationGeneration: UInt64 = 0
    private var hadFirstProgram = false

    // Telemetry state
    private var lastTickWall: Double = 0
    private var lastTelemetryPush: Double = 0
    private var intervalsMS: [Double] = []
    private var gpuTimesMS: [Double] = []
    private var tickFramesInWindow = 0
    private var droppedTotal = 0
    private var lastDirect4KPortrait = false

    public var onFirstProgramFrame: (@MainActor @Sendable () -> Void)?
    public var onTelemetry: (@Sendable (LiveProgramTelemetry) -> Void)?
    public var onScopesUpdated: (@Sendable ([Int: LiveScopes]) -> Void)?

    public init?(pipeline: LiveMetalPipeline? = LiveMetalPipeline.shared) {
        guard let pipeline else { return nil }
        self.pipeline = pipeline
        intervalsMS.reserveCapacity(64)
        gpuTimesMS.reserveCapacity(64)
    }

    deinit {
        isRunning = false
        timer?.cancel()
        timer = nil
    }

    // MARK: - Instant Frame-0 Surface Accessors

    public var latestProgramIOSurface: IOSurfaceRef? {
        stateLock.lock()
        let pb = latestProgramBuffer
        stateLock.unlock()
        guard let pb else { return nil }
        return CVPixelBufferGetIOSurface(pb)?.takeUnretainedValue()
    }

    public var latestPortraitIOSurface: IOSurfaceRef? {
        stateLock.lock()
        let pb = latestPortraitBuffer ?? (scene.vertical ? latestProgramBuffer : nil)
        stateLock.unlock()
        guard let pb else { return nil }
        return CVPixelBufferGetIOSurface(pb)?.takeUnretainedValue()
    }

    public func latestCameraIOSurface(_ slot: Int) -> IOSurfaceRef? {
        stateLock.lock()
        let pb = latestCameraBuffers[slot]
        stateLock.unlock()
        guard let pb else { return nil }
        return CVPixelBufferGetIOSurface(pb)?.takeUnretainedValue()
    }

    // MARK: - Configuration & Layer Attachment

    public func attachLayers(
        monitors: [Int: CALayer],
        cleanCameras: [Int: CALayer],
        programPreview: CALayer?,
        programOutput: CALayer?,
        portraitOutput: CALayer?
    ) {
        stateLock.lock()
        monitorLayers = monitors
        cleanCameraLayers = cleanCameras
        programPreviewLayer = programPreview
        programOutputLayer = programOutput
        portraitOutputLayer = portraitOutput
        stateLock.unlock()
    }

    public func configure(
        scene: LiveScene,
        monitorHalfRate: Bool,
        programOutputOpen: Bool,
        portraitOutputOpen: Bool,
        openCameraOutputs: Set<Int>,
        wantsScopes: Bool,
        assist: LiveAssist,
        recorder: LiveRecorder?,
        recording: Bool
    ) {
        stateLock.lock()
        self.scene = scene
        self.monitorHalfRate = monitorHalfRate
        self.programOutputActive = programOutputOpen
        self.portraitOutputActive = portraitOutputOpen
        self.activeCleanCameras = openCameraOutputs
        self.wantsScopes = wantsScopes
        self.assist = assist
        self.recorder = recorder
        self.recording = recording
        stateLock.unlock()
    }

    public func triggerDissolve(duration: Double = 0.30) {
        stateLock.lock()
        dissolvePending = true
        dissolveDuration = max(0.05, duration)
        dissolveStartTime = ProcessInfo.processInfo.systemUptime
        stateLock.unlock()
    }

    public func clearSlot(_ index: Int) {
        guard rings.indices.contains(index) else { return }
        rings[index].clear()
        stateLock.lock()
        presentationGeneration &+= 1
        latestCameraBuffers.removeValue(forKey: index)
        if !rings.contains(where: { $0.latest() != nil }) {
            resetProgramLocked()
        }
        stateLock.unlock()
    }

    public func clearAll() {
        for r in rings { r.clear() }
        stateLock.lock()
        presentationGeneration &+= 1
        resetProgramLocked()
        latestCameraBuffers.removeAll()
        stateLock.unlock()
    }

    private func resetProgramLocked() {
        hadFirstProgram = false
        dissolvePending = false
        latestProgramBuffer = nil
        latestPortraitBuffer = nil
        queue.async { [weak self] in self?.prevProgramTex = nil }
    }

    // MARK: - 30.000fps Absolute Clock Control

    public func start() {
        queue.async { [self] in
            guard !isRunning else { return }
            isRunning = true
            originNanos = DispatchTime.now().uptimeNanoseconds
            tickCount = 0
            lastTickWall = 0
            lastTelemetryPush = ProcessInfo.processInfo.systemUptime
            intervalsMS.removeAll(keepingCapacity: true)
            gpuTimesMS.removeAll(keepingCapacity: true)
            tickFramesInWindow = 0
            droppedTotal = 0

            let t = DispatchSource.makeTimerSource(flags: .strict, queue: queue)
            t.setEventHandler { [weak self] in
                self?.onClockTick()
            }
            timer = t
            scheduleNextTickLocked()
            t.resume()
        }
    }

    public func stop() {
        stateLock.withLock {
            presentationGeneration &+= 1
            resetProgramLocked()
        }
        queue.async { [weak self] in
            guard let self else { return }
            self.isRunning = false
            self.timer?.cancel()
            self.timer = nil
        }
    }

    /// Runs one synchronous-or-async composition tick directly (used by deterministic tests and benchmarks).
    @discardableResult
    public func renderSingleTick(
        frames: [Int: LiveGPUFrame],
        scene: LiveScene,
        alsoPortrait: Bool = false,
        presentToLayers: Bool = false,
        waitForGPU: Bool = false
    ) -> (program: MTLTexture?, portrait: MTLTexture?, direct4KPortrait: Bool) {
        guard !frames.isEmpty, let cmd = pipeline.commandQueue.makeCommandBuffer() else {
            return (nil, nil, false)
        }
        let result = encodeTick(
            commandBuffer: cmd,
            frames: frames,
            scene: scene,
            alsoPortrait: alsoPortrait,
            dissolveProgress: 1.0,
            presentToLayers: presentToLayers,
            includeMonitors: presentToLayers,
            includeCleanCameras: presentToLayers,
            requestScopes: false,
            activeRecorder: nil,
            tickTime: ProcessInfo.processInfo.systemUptime
        )
        let updates = result.layerUpdates
        cmd.addCompletedHandler { finished in
            guard finished.status == .completed else { return }
            if !updates.isEmpty {
                DispatchQueue.main.async {
                    CATransaction.begin()
                    CATransaction.setDisableActions(true)
                    for (layer, pb) in updates {
                        if let surf = CVPixelBufferGetIOSurface(pb)?.takeUnretainedValue() {
                            layer.contents = surf
                        }
                    }
                    CATransaction.commit()
                }
            }
        }
        cmd.commit()
        if waitForGPU { cmd.waitUntilCompleted() }
        return (result.program, result.portrait, result.direct4KPortrait)
    }

    private func scheduleNextTickLocked() {
        guard isRunning, let timer else { return }
        tickCount &+= 1
        let targetNanos = originNanos &+ (tickCount &* 1_000_000_000) / 30
        let nowNanos = DispatchTime.now().uptimeNanoseconds
        if nowNanos > targetNanos &+ 100_000_000 {
            let skipped = ((nowNanos &- originNanos) * 30) / 1_000_000_000
            if skipped > tickCount {
                droppedTotal += Int(skipped - tickCount)
                tickCount = skipped &+ 1
            }
            let adjusted = originNanos &+ (tickCount &* 1_000_000_000) / 30
            timer.schedule(deadline: DispatchTime(uptimeNanoseconds: adjusted), leeway: .nanoseconds(100_000))
        } else {
            timer.schedule(deadline: DispatchTime(uptimeNanoseconds: targetNanos), leeway: .nanoseconds(100_000))
        }
    }

    private func onClockTick() {
        guard isRunning else { return }
        scheduleNextTickLocked()

        let now = ProcessInfo.processInfo.systemUptime
        let targetSampleTime = now - (1.0 / 30.0)

        let generation = stateLock.withLock { presentationGeneration }
        var selectedFrames: [Int: LiveGPUFrame] = [:]
        for i in 0..<4 {
            if let f = rings[i].select(near: targetSampleTime) {
                selectedFrames[i] = f
            }
        }
        guard !selectedFrames.isEmpty else { return }

        guard inFlight.wait(timeout: .now()) == .success else {
            droppedTotal += 1
            return
        }

        stateLock.lock()
        let cfgScene = scene
        let halfRate = monitorHalfRate
        let portOutOpen = portraitOutputActive
        let cleanCams = activeCleanCameras
        let wantScopes = wantsScopes || assist != .none
        let curAssist = assist
        let curRec = recording ? recorder : nil
        let isDissolving = dissolvePending
        let dStart = dissolveStartTime
        let dDur = dissolveDuration
        stateLock.unlock()

        var progress: Float = 1.0
        if isDissolving {
            let p = Float((now - dStart) / dDur)
            if p >= 1.0 {
                stateLock.lock()
                dissolvePending = false
                stateLock.unlock()
                progress = 1.0
            } else {
                progress = max(0, p)
            }
        }

        let needScopesNow = wantScopes && !scopeBusy && (now - lastScopeRead >= 0.165)
        if needScopesNow {
            scopeBusy = true
            lastScopeRead = now
        }

        guard let cmd = pipeline.commandQueue.makeCommandBuffer() else {
            inFlight.signal()
            if needScopesNow { scopeBusy = false }
            return
        }

        let tickIndex = frameCounter
        frameCounter &+= 1
        let drawMonitors = !halfRate || (tickIndex & 1) == 0
        let alsoPortrait = portOutOpen && !cfgScene.vertical

        let encoded = encodeTick(
            commandBuffer: cmd,
            frames: selectedFrames,
            scene: cfgScene,
            alsoPortrait: alsoPortrait,
            dissolveProgress: progress,
            presentToLayers: true,
            includeMonitors: drawMonitors,
            includeCleanCameras: !cleanCams.isEmpty,
            requestScopes: needScopesNow,
            activeRecorder: curRec,
            tickTime: now
        )

        if lastTickWall > 0 {
            intervalsMS.append((now - lastTickWall) * 1000.0)
        }
        lastTickWall = now
        tickFramesInWindow += 1
        lastDirect4KPortrait = encoded.direct4KPortrait

        let submitStart = now

        let capturedThumbs = needScopesNow ? encoded.scopeThumbCopies : [:]
        let capturedRecordPB = encoded.recordedPixelBuffer
        let capturedRecordCVTex = encoded.recordedCVTex
        let capturedKeepAlive = encoded.keepAliveTextures
        let capturedUpdates = encoded.layerUpdates
        let capturedPgmPB = encoded.programPB
        let capturedPortPB = encoded.portraitPB
        let capturedCamPBs = encoded.cameraCleanPBs
        let capturedRecorder = curRec
        let capturedTime = now

        cmd.addCompletedHandler { [weak self] finishedCmd in
            _ = capturedRecordCVTex
            _ = capturedKeepAlive
            guard let self else { return }
            self.inFlight.signal()

            guard finishedCmd.status == .completed,
                  self.stateLock.withLock({ self.presentationGeneration == generation }) else {
                self.queue.async {
                    self.droppedTotal += 1
                    if needScopesNow { self.scopeBusy = false }
                }
                return
            }

            if !capturedUpdates.isEmpty {
                DispatchQueue.main.async { [weak self] in
                    guard let self else { return }
                    // Only advertise a live Program after its completed frame
                    // has actually been bound to the preview layer.
                    self.stateLock.lock()
                    guard self.presentationGeneration == generation else {
                        self.stateLock.unlock()
                        return
                    }
                    let preview = self.programPreviewLayer
                    if let pb = capturedPgmPB { self.latestProgramBuffer = pb }
                    if let pb = capturedPortPB { self.latestPortraitBuffer = pb }
                    for (slot, pb) in capturedCamPBs { self.latestCameraBuffers[slot] = pb }
                    self.stateLock.unlock()

                    var previewPresented = false
                    CATransaction.begin()
                    CATransaction.setDisableActions(true)
                    for (layer, pb) in capturedUpdates {
                        guard !layer.isHidden,
                              let surf = CVPixelBufferGetIOSurface(pb)?.takeUnretainedValue() else { continue }
                        layer.contents = surf
                        if layer === preview { previewPresented = true }
                    }
                    CATransaction.commit()
                    if previewPresented && self.stateLock.withLock({
                        guard self.presentationGeneration == generation, !self.hadFirstProgram else { return false }
                        self.hadFirstProgram = true
                        return true
                    }) { self.onFirstProgramFrame?() }
                }
            }

            if let pb = capturedRecordPB, let rec = capturedRecorder {
                rec.append(pixelBuffer: pb, time: capturedTime)
            }

            let hwGPUMS = (finishedCmd.gpuEndTime > finishedCmd.gpuStartTime)
                ? (finishedCmd.gpuEndTime - finishedCmd.gpuStartTime) * 1000.0
                : (ProcessInfo.processInfo.systemUptime - submitStart) * 1000.0
            self.queue.async {
                self.gpuTimesMS.append(hwGPUMS)
                self.maybeEmitTelemetry(now: ProcessInfo.processInfo.systemUptime)
            }

            if needScopesNow && !capturedThumbs.isEmpty {
                DispatchQueue.global(qos: .utility).async { [weak self] in
                    var result: [Int: LiveScopes] = [:]
                    let w = 320, h = 180, bpr = w * 4
                    var buf = [UInt8](repeating: 0, count: bpr * h)
                    for (slot, tex) in capturedThumbs {
                        buf.withUnsafeMutableBytes { raw in
                            guard let base = raw.baseAddress else { return }
                            tex.getBytes(base, bytesPerRow: bpr, from: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0)
                        }
                        if let sc = buf.withUnsafeBufferPointer({ ptr in
                            LiveScopes(rgbaBytes: ptr.baseAddress!, bytesPerRow: bpr, width: w, height: h, assist: curAssist)
                        }) {
                            result[slot] = sc
                        }
                    }
                    self?.queue.async { self?.scopeBusy = false }
                    self?.onScopesUpdated?(result)
                }
            } else if needScopesNow {
                self.queue.async { self.scopeBusy = false }
            }
        }
        cmd.commit()
    }

    private func maybeEmitTelemetry(now: Double) {
        let elapsed = now - lastTelemetryPush
        guard elapsed >= 1.0 else { return }
        lastTelemetryPush = now
        var t = LiveProgramTelemetry()
        t.programFPS = Double(tickFramesInWindow) / elapsed
        t.droppedTicks = droppedTotal
        t.direct4KPortraitActive = lastDirect4KPortrait
        if !intervalsMS.isEmpty {
            let jitters = intervalsMS.map { abs($0 - 33.333333) }.sorted()
            t.jitterP99MS = jitters[min(jitters.count - 1, Int(Double(jitters.count) * 0.99))]
        }
        if !gpuTimesMS.isEmpty {
            let s = gpuTimesMS.sorted()
            t.gpuFrameMS = s[s.count / 2]
        }
        tickFramesInWindow = 0
        intervalsMS.removeAll(keepingCapacity: true)
        gpuTimesMS.removeAll(keepingCapacity: true)
        onTelemetry?(t)
    }

    // MARK: - Single-CommandBuffer Composition & Zero-Copy IOSurface Presentation

    private struct EncodedTick {
        var program: MTLTexture?
        var portrait: MTLTexture?
        var direct4KPortrait: Bool = false
        var scopeThumbCopies: [Int: MTLTexture] = [:]
        var recordedPixelBuffer: CVPixelBuffer?
        var recordedCVTex: CVMetalTexture?
        var keepAliveTextures: [CVMetalTexture] = []
        var layerUpdates: [(CALayer, CVPixelBuffer)] = []
        var programPB: CVPixelBuffer?
        var portraitPB: CVPixelBuffer?
        var cameraCleanPBs: [Int: CVPixelBuffer] = [:]
    }

    private func encodeTick(
        commandBuffer: MTLCommandBuffer,
        frames: [Int: LiveGPUFrame],
        scene: LiveScene,
        alsoPortrait: Bool,
        dissolveProgress: Float,
        presentToLayers: Bool,
        includeMonitors: Bool,
        includeCleanCameras: Bool,
        requestScopes: Bool,
        activeRecorder: LiveRecorder?,
        tickTime: Double
    ) -> EncodedTick {
        var out = EncodedTick()

        // 1. Compose primary program (always 1920x1080 landscape or 1080x1920 portrait)
        let primaryResult = composeScene(
            commandBuffer: commandBuffer,
            frames: frames,
            scene: scene,
            useB: useBufferB,
            dissolveProgress: dissolveProgress
        )
        out.program = primaryResult.texture
        out.direct4KPortrait = primaryResult.direct4KPortrait

        if dissolveProgress >= 1.0, let tex = primaryResult.texture {
            prevProgramTex = tex
            useBufferB.toggle()
        }

        // 2. Compose simultaneous 9:16 portrait program ONLY when portrait window is open alongside landscape program
        if alsoPortrait {
            var alt = scene
            alt.vertical = true
            let portRes = composeScene(
                commandBuffer: commandBuffer,
                frames: frames,
                scene: alt,
                useB: !useBufferB,
                dissolveProgress: 1.0
            )
            out.portrait = portRes.texture
            out.direct4KPortrait = out.direct4KPortrait || portRes.direct4KPortrait
        } else if scene.vertical {
            out.portrait = out.program
        }

        // 3. Render 8-bit TPDF-dithered zero-copy IOSurfaces and bind to visible CALayers
        if presentToLayers {
            stateLock.lock()
            let monLayers = monitorLayers
            let clnLayers = cleanCameraLayers
            let pgmPrev = programPreviewLayer
            let pgmOut = programOutputLayer
            let portOut = portraitOutputLayer
            let pgmOutOpen = programOutputActive
            let portOutOpen = portraitOutputActive
            let openCams = activeCleanCameras
            stateLock.unlock()

            // 3a. Primary Program IOSurface (1 single GPU dither pass feeds BOTH in-app PGM tile AND DIT · Program window!)
            if let pgmTex = out.program, (includeMonitors || pgmOutOpen || (scene.vertical && portOutOpen)),
               let entry = programSurfaceRing.next(width: pgmTex.width, height: pgmTex.height, pipeline: pipeline) {
                pipeline.encodePresentDither(
                    commandBuffer: commandBuffer,
                    source: pgmTex,
                    destination: entry.metalTex,
                    frameCounter: frameCounter
                )
                out.keepAliveTextures.append(entry.cvMetalTex)
                out.programPB = entry.pixelBuffer
                if includeMonitors, let pgmPrev {
                    out.layerUpdates.append((pgmPrev, entry.pixelBuffer))
                }
                if pgmOutOpen, let pgmOut {
                    out.layerUpdates.append((pgmOut, entry.pixelBuffer))
                }
                if scene.vertical && portOutOpen, let portOut {
                    out.portraitPB = entry.pixelBuffer
                    out.layerUpdates.append((portOut, entry.pixelBuffer))
                }
            }

            // 3b. Independent Portrait Program IOSurface (when horizontal program + vertical Douyin window are both active)
            if alsoPortrait && portOutOpen, let portTex = out.portrait,
               let entry = portraitSurfaceRing.next(width: portTex.width, height: portTex.height, pipeline: pipeline) {
                pipeline.encodePresentDither(
                    commandBuffer: commandBuffer,
                    source: portTex,
                    destination: entry.metalTex,
                    frameCounter: frameCounter
                )
                out.keepAliveTextures.append(entry.cvMetalTex)
                out.portraitPB = entry.pixelBuffer
                if let portOut {
                    out.layerUpdates.append((portOut, entry.pixelBuffer))
                }
            }

            // 3c. Per-camera monitor & single-camera clean output IOSurfaces
            for (slot, frame) in frames {
                let wantMon = includeMonitors && monLayers[slot] != nil
                let wantClean = includeCleanCameras && openCams.contains(slot) && clnLayers[slot] != nil
                guard wantMon || wantClean else { continue }

                if frame.monitorTexture === frame.cleanTexture {
                    // Shared graded texture: 1 single IOSurface feeds both monitor tile and clean window!
                    if let entry = cameraMonitorRings[slot].next(
                        width: frame.cleanTexture.width,
                        height: frame.cleanTexture.height,
                        pipeline: pipeline
                    ) {
                        pipeline.encodePresentDither(
                            commandBuffer: commandBuffer,
                            source: frame.cleanTexture,
                            destination: entry.metalTex,
                            frameCounter: frameCounter
                        )
                        out.keepAliveTextures.append(entry.cvMetalTex)
                        out.cameraCleanPBs[slot] = entry.pixelBuffer
                        if wantMon, let mLayer = monLayers[slot] {
                            out.layerUpdates.append((mLayer, entry.pixelBuffer))
                        }
                        if wantClean, let cLayer = clnLayers[slot] {
                            out.layerUpdates.append((cLayer, entry.pixelBuffer))
                        }
                    }
                } else {
                    // Hold-to-Compare active: monitor shows raw bypass while clean window stays graded
                    if wantMon, let mLayer = monLayers[slot],
                       let mEntry = cameraMonitorRings[slot].next(
                            width: frame.monitorTexture.width,
                            height: frame.monitorTexture.height,
                            pipeline: pipeline
                       ) {
                        pipeline.encodePresentDither(
                            commandBuffer: commandBuffer,
                            source: frame.monitorTexture,
                            destination: mEntry.metalTex,
                            frameCounter: frameCounter
                        )
                        out.keepAliveTextures.append(mEntry.cvMetalTex)
                        out.layerUpdates.append((mLayer, mEntry.pixelBuffer))
                    }
                    if wantClean, let cLayer = clnLayers[slot],
                       let cEntry = cameraCleanRings[slot].next(
                            width: frame.cleanTexture.width,
                            height: frame.cleanTexture.height,
                            pipeline: pipeline
                       ) {
                        pipeline.encodePresentDither(
                            commandBuffer: commandBuffer,
                            source: frame.cleanTexture,
                            destination: cEntry.metalTex,
                            frameCounter: frameCounter
                        )
                        out.keepAliveTextures.append(cEntry.cvMetalTex)
                        out.cameraCleanPBs[slot] = cEntry.pixelBuffer
                        out.layerUpdates.append((cLayer, cEntry.pixelBuffer))
                    }
                }
            }
        }

        // 4. Zero-copy hardware H.264 recording directly into AVAssetWriter's IOSurface pixel buffer
        if let rec = activeRecorder, let pgmTex = out.program, let pb = rec.borrowPixelBuffer(),
           let (cvTex, dstTex) = pipeline.wrapOutputBGRA(pb) {
            pipeline.encodePresentDither(
                commandBuffer: commandBuffer,
                source: pgmTex,
                destination: dstTex,
                frameCounter: frameCounter
            )
            out.recordedPixelBuffer = pb
            out.recordedCVTex = cvTex
        }

        // 5. Compact 320x180 GPU thumbnail generation for low-CPU scopes (only when requested at <= 6Hz)
        if requestScopes {
            for (slot, frame) in frames {
                let thumb: MTLTexture
                if let existing = scopeThumbs[slot] {
                    thumb = existing
                } else if let created = pipeline.makeRenderTexture(width: 320, height: 180, pixelFormat: .rgba8Unorm, shared: true) {
                    scopeThumbs[slot] = created
                    thumb = created
                } else {
                    continue
                }
                pipeline.encodeThumbnail(commandBuffer: commandBuffer, source: frame.cleanTexture, thumbnail: thumb)
                out.scopeThumbCopies[slot] = thumb
            }
        }

        return out
    }

    private func composeScene(
        commandBuffer: MTLCommandBuffer,
        frames: [Int: LiveGPUFrame],
        scene: LiveScene,
        useB: Bool,
        dissolveProgress: Float
    ) -> (texture: MTLTexture?, direct4KPortrait: Bool) {
        let targets = scene.tiles(frames.keys.sorted())
        guard !targets.isEmpty else { return (nil, false) }
        let geo = scene.geometry
        let w = geo.pixelWidth, h = geo.pixelHeight

        // Fast path: single full-frame 1080p camera matching exact geometry with no dissolve -> zero extra composite copy!
        if targets.count == 1, dissolveProgress >= 1.0,
           let frame = frames[targets[0].0],
           frame.cleanTexture.width == w, frame.cleanTexture.height == h {
            return (frame.cleanTexture, false)
        }

        guard let target = ensureProgramTarget(vertical: scene.vertical, useB: useB, width: w, height: h) else {
            return (nil, false)
        }

        // Check if primary tile qualifies for 4K direct portrait supersampling crop (1215x2160 -> 1080x1920)
        var usedDirect4KPortrait = false
        var directPrimaryTex: MTLTexture?
        if scene.vertical && scene.fillVertical && scene.layout != .mosaic,
           let primarySlot = targets.first?.0,
           let frame = frames[primarySlot],
           let rawPB = frame.rawPixelBuffer {
            let rawW = CVPixelBufferGetWidth(rawPB)
            let rawH = CVPixelBufferGetHeight(rawPB)
            let rot90 = (frame.orientation.rotation == .clockwise || frame.orientation.rotation == .counterclockwise)
            let orientW = rot90 ? rawH : rawW
            let orientH = rot90 ? rawW : rawH
            if orientW > orientH && orientH >= 1920 {
                let cropH = CGFloat(orientH)
                let cropW = (cropH * 9.0 / 16.0).rounded()
                let cropRect = CGRect(
                    x: ((CGFloat(orientW) - cropW) * 0.5).rounded(),
                    y: 0,
                    width: cropW,
                    height: cropH
                )
                if portraitDirectTex == nil || portraitDirectTex!.width != w || portraitDirectTex!.height != h {
                    portraitDirectTex = pipeline.makeRenderTexture(width: w, height: h, pixelFormat: .rgba16Float)
                }
                if let directOut = portraitDirectTex,
                   pipeline.encodeCameraFrame(
                        commandBuffer: commandBuffer,
                        pixelBuffer: rawPB,
                        outputTexture: directOut,
                        scratchHorizontal: &portraitDirectScratchH,
                        lutTexture: frame.lutTexture,
                        filter: frame.filter,
                        rotation: frame.orientation.rotation,
                        mirror: frame.orientation.mirror,
                        orientedCrop: cropRect
                   ) {
                    usedDirect4KPortrait = true
                    directPrimaryTex = directOut
                }
            }
        }

        if usedDirect4KPortrait, let directPrimaryTex, targets.count == 1, dissolveProgress >= 1.0 {
            return (directPrimaryTex, true)
        }

        let firstCoversFull: Bool = {
            guard let first = targets.first, let f0 = frames[first.0] else { return false }
            let srcTex: MTLTexture = directPrimaryTex ?? f0.cleanTexture
            let srcGeo = LiveVideoGeometry(pixelWidth: srcTex.width, pixelHeight: srcTex.height)
            let crop = scene.vertical && scene.fillVertical && scene.layout != .mosaic && directPrimaryTex == nil
            let fullRect = CGRect(x: 0, y: 0, width: w, height: h)
            guard first.1.size == fullRect.size else { return false }
            let dst = srcGeo.pictureRect(in: fullRect.size, fill: crop)
            return dst.minX <= 0.5 && dst.minY <= 0.5 && dst.maxX >= CGFloat(w) - 0.5 && dst.maxY >= CGFloat(h) - 0.5
        }()
        if !firstCoversFull {
            pipeline.encodeClearBlack(commandBuffer: commandBuffer, target: target)
        }

        let canvasH = CGFloat(h)
        for (index, (slot, ciRect)) in targets.enumerated() {
            guard let frame = frames[slot] else { continue }
            let srcTex: MTLTexture = (index == 0 && directPrimaryTex != nil) ? directPrimaryTex! : frame.cleanTexture
            let metalTileRect = CGRect(
                x: ciRect.minX,
                y: canvasH - ciRect.maxY,
                width: ciRect.width,
                height: ciRect.height
            )
            let srcGeo = LiveVideoGeometry(pixelWidth: srcTex.width, pixelHeight: srcTex.height)
            let crop = scene.vertical && scene.fillVertical && scene.layout != .mosaic && index == 0 && directPrimaryTex == nil
            let dst = srcGeo.pictureRect(in: metalTileRect.size, fill: crop)
                .offsetBy(dx: metalTileRect.minX, dy: metalTileRect.minY)
            pipeline.encodeCompositeTile(
                commandBuffer: commandBuffer,
                source: srcTex,
                target: target,
                dstRect: dst,
                clipRect: metalTileRect,
                alpha: 1.0
            )
        }

        // Dedicated dissolve output texture guarantees prev, current, and output never alias!
        if dissolveProgress < 1.0, let prev = prevProgramTex, prev.width == w, prev.height == h,
           let dissolveOut = ensureDissolveTarget(vertical: scene.vertical, width: w, height: h) {
            pipeline.encodeDissolve(
                commandBuffer: commandBuffer,
                previous: prev,
                current: target,
                output: dissolveOut,
                progress: dissolveProgress
            )
            return (dissolveOut, usedDirect4KPortrait)
        }

        return (target, usedDirect4KPortrait)
    }

    private func ensureDissolveTarget(vertical: Bool, width: Int, height: Int) -> MTLTexture? {
        if vertical {
            if portraitDissolveTex == nil || portraitDissolveTex!.width != width || portraitDissolveTex!.height != height {
                portraitDissolveTex = pipeline.makeRenderTexture(width: width, height: height, pixelFormat: .rgba16Float)
            }
            return portraitDissolveTex
        } else {
            if landscapeDissolveTex == nil || landscapeDissolveTex!.width != width || landscapeDissolveTex!.height != height {
                landscapeDissolveTex = pipeline.makeRenderTexture(width: width, height: height, pixelFormat: .rgba16Float)
            }
            return landscapeDissolveTex
        }
    }

    private func ensureProgramTarget(vertical: Bool, useB: Bool, width: Int, height: Int) -> MTLTexture? {
        if vertical {
            if useB {
                if portraitTargetB == nil || portraitTargetB!.width != width || portraitTargetB!.height != height {
                    portraitTargetB = pipeline.makeRenderTexture(width: width, height: height, pixelFormat: .rgba16Float)
                }
                return portraitTargetB
            } else {
                if portraitTargetA == nil || portraitTargetA!.width != width || portraitTargetA!.height != height {
                    portraitTargetA = pipeline.makeRenderTexture(width: width, height: height, pixelFormat: .rgba16Float)
                }
                return portraitTargetA
            }
        } else {
            if useB {
                if landscapeTargetB == nil || landscapeTargetB!.width != width || landscapeTargetB!.height != height {
                    landscapeTargetB = pipeline.makeRenderTexture(width: width, height: height, pixelFormat: .rgba16Float)
                }
                return landscapeTargetB
            } else {
                if landscapeTargetA == nil || landscapeTargetA!.width != width || landscapeTargetA!.height != height {
                    landscapeTargetA = pipeline.makeRenderTexture(width: width, height: height, pixelFormat: .rgba16Float)
                }
                return landscapeTargetA
            }
        }
    }
}
