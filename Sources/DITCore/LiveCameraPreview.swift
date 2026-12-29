@preconcurrency import AVFoundation
import CoreImage
import CoreMedia
@preconcurrency import CoreVideo
import Foundation
import Metal
import QuartzCore

public struct LiveCameraSource: Identifiable, Equatable, Sendable {
    public let id: String
    public let name: String

    public init(id: String, name: String) {
        self.id = id
        self.name = name
    }
}

public enum LiveCameraPreviewStatus: Equatable, Sendable {
    case idle
    case requestingPermission
    case starting(cameraID: String)
    case running(cameraID: String)
    case failed(message: String)
}

/// Automatic keeps the delivered pixel orientation. Some HDMI devices always deliver
/// landscape buffers, even when the camera is mounted vertically.
public enum LiveVideoRotation: Int, CaseIterable, Codable, Sendable {
    case automatic = 0, clockwise = 90, counterclockwise = 270, upsideDown = 180
}

/// Display geometry after rotation, shared by the monitor and clean output.
public struct LiveVideoGeometry: Equatable, Sendable {
    public let pixelWidth: Int
    public let pixelHeight: Int

    public init(pixelWidth: Int, pixelHeight: Int) {
        self.pixelWidth = pixelWidth
        self.pixelHeight = pixelHeight
    }

    public static let landscape4K = LiveVideoGeometry(pixelWidth: 3840, pixelHeight: 2160)
    public static let landscape16x9 = LiveVideoGeometry(pixelWidth: 1920, pixelHeight: 1080)

    public var isPortrait: Bool { pixelWidth > 0 && pixelHeight > pixelWidth }
    public var aspectRatio: Double {
        guard pixelWidth > 0, pixelHeight > 0 else { return 16.0 / 9.0 }
        return Double(pixelWidth) / Double(pixelHeight)
    }

    public var isLandscape16x9: Bool { abs(aspectRatio - 16.0 / 9.0) < 0.001 }

    /// Scale the whole picture once. The monitor clips this rectangle, the output never does.
    public func pictureRect(in viewport: CGSize, fill: Bool) -> CGRect {
        guard viewport.width > 0, viewport.height > 0 else { return .zero }
        let byWidth = viewport.width / aspectRatio
        let height = fill ? max(byWidth, viewport.height) : min(byWidth, viewport.height)
        let width = height * aspectRatio
        return CGRect(x: (viewport.width - width) / 2, y: (viewport.height - height) / 2,
                      width: width, height: height)
    }
}

public enum LiveCaptureMode: String, Codable, CaseIterable, Sendable {
    case hd = "横屏 1080p", uhd = "横屏 4K", native = "设备原生"
    public var target: LiveVideoGeometry? {
        switch self {
        case .hd: return .landscape16x9
        case .uhd: return .landscape4K
        case .native: return nil
        }
    }

    public func rank(width: Int, height: Int, fps: Double) -> Double {
        guard width > 0 && height > 0 else { return .infinity }
        let target = self == .uhd ? 3840.0 : 1920.0
        let ratio = Double(width) / Double(height)
        let exact = Double(width) == target && height == Int(target*9/16)
        return (exact ? 0 : 10.0) + (width < height ? 100.0 : 0) + abs(ratio - 16.0/9.0) * 8
            + abs(log2(Double(width)/target)) + min(3,abs(fps-30)/15)
    }
}

public struct LiveOrientation: Equatable, Codable, Sendable {
    public var mode: LiveCaptureMode = .hd
    public var rotation: LiveVideoRotation = .automatic
    public var mirror = false
    /// Opt-in only for a UVC frame that already contains a nested landscape picture.
    public var extractLandscape = false
    public init() {}
    public func activeRect(_ extent: CGRect) -> CGRect {
        guard extractLandscape, extent.height > extent.width else { return extent }
        let h = (extent.width * 9 / 16).rounded()
        return CGRect(x: extent.minX, y: (extent.midY-h/2).rounded(), width: extent.width, height: h)
    }
}

/// Streams video straight from AVFoundation into a layer hosted by the app.
/// Both windows share one oriented, color-managed image. Only the main monitor can
/// temporarily bypass the color transform for comparison.
@MainActor
public final class LiveCameraPreview {
    public var onSourcesChanged: (([LiveCameraSource]) -> Void)?
    /// Kept for source compatibility; the hardware preview layer is no longer used (always `nil`).
    public var onPreviewChanged: ((LiveCameraPreviewStatus, AVCaptureVideoPreviewLayer?) -> Void)?
    /// Layer that carries the rendered monitor picture (CST applied when active).
    public var onCSTLayerChanged: ((CALayer?) -> Void)?
    /// Layer that carries the same rendered picture for the clean output window.
    public var onOutputLayerChanged: ((CALayer?) -> Void)?
    public var onCleanFrame: ((CGImage, LiveVideoGeometry) -> Void)?
    /// Zero-copy GPU frame callback fired off the main thread when Metal supersampling completes.
    public var onGPUFrame: (@Sendable (LiveGPUFrame) -> Void)?
    public var onCaptureFormat: ((LiveVideoGeometry) -> Void)?
    public var onGeometryChanged: ((LiveVideoGeometry) -> Void)?

    /// Direct zero-copy `IOSurface` display `CALayer` backing the monitor tile in Metal fast-path mode.
    public let monitorSurfaceLayer: CALayer = LiveSurfaceLayerFactory.makeLayer()
    public private(set) var supersampleFilter: LiveSupersampleFilter = .catmullRom
    public private(set) var inputColorSpace: ColorSpaceProfile = .rec709
    public private(set) var isCSTBypassed: Bool = false
    public private(set) var geometry: LiveVideoGeometry = .landscape16x9
    public var isCSTActive: Bool {
        inputColorSpace != .rec709 && !isCSTBypassed
    }

    private let captureQueue = DispatchQueue(label: "io.github.ditautoimport.live-camera", qos: .userInitiated)
    // Device discovery must continue if a disconnected camera is still blocking stopRunning().
    private let discoveryQueue = DispatchQueue(label: "io.github.ditautoimport.live-discovery", qos: .userInitiated)
    private let videoFrameQueue = DispatchQueue(label: "io.github.ditautoimport.live-cst-frames", qos: .userInteractive)
    private var frameProcessor: LiveFrameProcessor?
    private var orientation = LiveOrientation()
    private var gradeCube: ColorCubeData?
    private var gradeGeneration: UInt64 = 0
    private var useLiveGrade = false
    private var targetFormat: LiveVideoGeometry?
    private var attempts = 0
    private var retryAfter = 0.0
    private var firstFrameTimeout: Task<Void, Never>?
    private var metalFirstFrameShown = false
    private let renderLayer: CALayer = LiveCameraPreview.makeFrameLayer()
    private let outputLayer: CALayer = LiveCameraPreview.makeFrameLayer()

    private var requestedCameraID: String?
    private var startTask: Task<Void, Never>?
    private var session: AVCaptureSession?
    private var deviceObservers: [NSObjectProtocol] = []
    private var sessionObservers: [NSObjectProtocol] = []

    public init() {}

    private func present(_ image: CGImage, cleanImage: CGImage?, geometry: LiveVideoGeometry, raw: LiveVideoGeometry, cameraID: String) {
        if let expected = targetFormat, raw != expected, let session, attempts < 2 {
            let time = ProcessInfo.processInfo.systemUptime
            if time >= retryAfter {
                attempts += 1
                retryAfter = time + 0.8
                let attempt = attempts
                let mode = orientation.mode
                captureQueue.async { [weak self] in
                    guard session.isRunning,
                          let device = (session.inputs.first as? AVCaptureDeviceInput)?.device,
                          device.isConnected else { return }
                    try? Self.negotiate(device, mode: mode, alternate: attempt == 2)
                    let actual = Self.size(device.activeFormat)
                    DispatchQueue.main.async { [weak self] in
                        guard let self, self.session === session else { return }
                        self.onCaptureFormat?(actual)
                    }
                }
            }
            // Avoid displaying obsolete portrait buffers while a UVC format change drains.
            return
        }
        if let expected = targetFormat, raw != expected, ProcessInfo.processInfo.systemUptime < retryAfter { return }
        if targetFormat == raw { retryAfter = 0 }
        let firstFrame = renderLayer.isHidden
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        renderLayer.contents = image
        renderLayer.isHidden = false
        if !outputLayer.isHidden, let cleanImage {
            outputLayer.contents = cleanImage
        }
        CATransaction.commit()

        if let cleanImage { onCleanFrame?(cleanImage, raw) }
        if geometry != self.geometry {
            self.geometry = geometry
            onGeometryChanged?(geometry)
        }
        if firstFrame {
            firstFrameTimeout?.cancel()
            firstFrameTimeout = nil
            onCSTLayerChanged?(renderLayer)
            onOutputLayerChanged?(outputLayer)
            onPreviewChanged?(.running(cameraID: cameraID), nil)
        }
    }

    deinit {
        firstFrameTimeout?.cancel()
        startTask?.cancel()
        (deviceObservers + sessionObservers).forEach { NotificationCenter.default.removeObserver($0) }
        if let session {
            captureQueue.async { Self.stopSession(session) }
        }
    }

    private static func makeFrameLayer() -> CALayer {
        let layer = CALayer()
        layer.contentsGravity = .resizeAspect
        layer.isHidden = true
        layer.actions = [
            "contents": NSNull(),
            "bounds": NSNull(),
            "position": NSNull(),
            "hidden": NSNull()
        ]
        return layer
    }

    public func refreshSources() {
        observeDevices()
        discoveryQueue.async { [weak self] in
            let sources = Self.videoDevices()
                .map { LiveCameraSource(id: $0.uniqueID, name: $0.localizedName) }
                .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
            DispatchQueue.main.async { [weak self] in
                self?.onSourcesChanged?(sources)
            }
        }
    }

    public func start(cameraID: LiveCameraSource.ID) {
        guard requestedCameraID != cameraID else { return }
        releaseCapture()
        observeDevices()
        requestedCameraID = cameraID
        startTask = Task { [weak self] in
            await self?.startPreview(cameraID: cameraID)
        }
        onPreviewChanged?(.starting(cameraID: cameraID), nil)
    }

    public func stop() {
        endPreview(with: .idle)
    }

    /// A discovery snapshot may catch a disconnect before AVFoundation posts its notification.
    package func deviceDisconnected(_ id: String) {
        guard requestedCameraID == id else { return }
        endPreview(with: .failed(message: "相机已断开，等待重新连接"))
    }

    private func makeProcessor(cameraID: String) -> LiveFrameProcessor {
        let processor = LiveFrameProcessor()
        processor.onFrameRendered = { [weak self, weak processor] image, clean, geometry, raw in
            guard let self, let processor, self.frameProcessor === processor else { return }
            self.present(image, cleanImage: clean, geometry: geometry, raw: raw, cameraID: cameraID)
        }
        processor.onGPUFrame = onGPUFrame
        processor.onGPUMetaChanged = { [weak self, weak processor] geometry, raw in
            guard let self, let processor, self.frameProcessor === processor else { return }
            self.handleGPUFrameMeta(geometry: geometry, raw: raw, cameraID: cameraID)
        }
        return processor
    }

    /// Starts a synthetic test session exercising the exact real `LiveFrameProcessor` + `monitorSurfaceLayer` pipeline without opening physical hardware.
    package func startSynthetic(cameraID: String) {
        releaseCapture()
        requestedCameraID = cameraID
        let processor = makeProcessor(cameraID: cameraID)
        self.frameProcessor = processor
        syncFrameSettings()
        onPreviewChanged?(.starting(cameraID: cameraID), nil)
    }

    /// Pushes a `CVPixelBuffer` directly through `LiveFrameProcessor` on `videoFrameQueue` (identical to `AVCaptureVideoDataOutput`).
    package func injectSyntheticPixelBuffer(_ pixelBuffer: CVPixelBuffer) {
        guard let processor = frameProcessor else { return }
        // Fixtures are immutable for the duration of the test.
        nonisolated(unsafe) let frame = pixelBuffer
        videoFrameQueue.async { processor.processPixelBuffer(frame) }
    }

    /// Dynamically mounts or bypasses real-time Log -> Rec.709 GPU Color Space Transform without restarting `AVCaptureSession`.
    public func setInputColorSpace(_ profile: ColorSpaceProfile) {
        guard inputColorSpace != profile else { return }
        inputColorSpace = profile
        useLiveGrade = false
        gradeGeneration &+= 1
        syncFrameSettings()
    }

    public func setCSTBypassed(_ bypassed: Bool) {
        guard isCSTBypassed != bypassed else { return }
        isCSTBypassed = bypassed
        syncFrameSettings()
    }

    public func setRotation(_ rotation: LiveVideoRotation) {
        orientation.rotation = rotation
        syncFrameSettings()
    }

    public func setOrientation(_ value: LiveOrientation) {
        orientation = value
        syncFrameSettings()
    }

    public func setSupersampleFilter(_ filter: LiveSupersampleFilter) {
        guard supersampleFilter != filter else { return }
        supersampleFilter = filter
        syncFrameSettings()
    }

    public func setLiveGrade(_ grade: LiveGrade, cube: ColorCubeData?) {
        inputColorSpace = grade.input
        useLiveGrade = true
        gradeCube = cube
        gradeGeneration &+= 1
        syncFrameSettings()
    }

    /// Enables / disables the clean output feed used as an OBS / 抖音直播助手 capture source.
    public func setOutputEnabled(_ enabled: Bool) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        outputLayer.isHidden = !enabled
        if !enabled {
            outputLayer.contents = nil
        }
        CATransaction.commit()
        syncFrameSettings()
    }

    private func syncFrameSettings() {
        frameProcessor?.configure(profile: inputColorSpace, bypass: isCSTBypassed,
                                  orientation: orientation, outputEnabled: !outputLayer.isHidden || onCleanFrame != nil,
                                  managed: useLiveGrade, cube: gradeCube, gradeGeneration: gradeGeneration,
                                  filter: supersampleFilter, expectedFormat: targetFormat,
                                  useMetal: onGPUFrame != nil && LiveMetalPipeline.shared != nil)
    }

    private func handleGPUFrameMeta(geometry: LiveVideoGeometry, raw: LiveVideoGeometry, cameraID: String) {
        if let expected = targetFormat, raw != expected, let session, attempts < 2 {
            let time = ProcessInfo.processInfo.systemUptime
            if time >= retryAfter {
                attempts += 1
                retryAfter = time + 0.8
                let attempt = attempts
                let mode = orientation.mode
                captureQueue.async { [weak self] in
                    guard session.isRunning,
                          let device = (session.inputs.first as? AVCaptureDeviceInput)?.device,
                          device.isConnected else { return }
                    try? Self.negotiate(device, mode: mode, alternate: attempt == 2)
                    let actual = Self.size(device.activeFormat)
                    DispatchQueue.main.async { [weak self] in
                        guard let self, self.session === session else { return }
                        self.onCaptureFormat?(actual)
                    }
                }
            }
            return
        }
        if let expected = targetFormat, raw != expected, ProcessInfo.processInfo.systemUptime < retryAfter { return }
        if let expected = targetFormat, raw != expected {
            // Camera settled on a different format after 2 renegotiations; accept it so preview never stalls.
            targetFormat = nil
            syncFrameSettings()
        }
        if targetFormat == raw { retryAfter = 0 }

        if geometry != self.geometry {
            self.geometry = geometry
            onGeometryChanged?(geometry)
        }
        if !metalFirstFrameShown {
            metalFirstFrameShown = true
            firstFrameTimeout?.cancel()
            firstFrameTimeout = nil
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            monitorSurfaceLayer.isHidden = false
            CATransaction.commit()
            onCSTLayerChanged?(monitorSurfaceLayer)
            onPreviewChanged?(.running(cameraID: cameraID), nil)
        }
    }

    /// Renders a single `CVPixelBuffer` through the shared Metal 33³ 3D LUT CST pipeline (`input -> output`).
    /// Raw camera code values are preserved directly (`colorSpace: NSNull()`) so Log transfer curves decode accurately.
    public nonisolated static func renderCSTFrame(
        pixelBuffer: CVPixelBuffer,
        input: ColorSpaceProfile,
        output: ColorSpaceProfile = .rec709,
        applyToneMapping: Bool = true,
        rotation: LiveVideoRotation = .automatic
    ) -> CGImage? {
        let cube: ColorCubeData? = (input == output)
            ? nil
            : ColorPipeline.cstCubeData(from: input, to: output, applyToneMapping: applyToneMapping)
        return renderFrame(pixelBuffer: pixelBuffer, cube: cube, rotation: rotation, mirrored: false)?.image
    }

    /// Run on the frame queue. The extra render is only needed while holding
    /// the comparison button with a Log profile and clean output both active.
    package nonisolated static func renderMonitorFrame(
        pixelBuffer: CVPixelBuffer, profile: ColorSpaceProfile, bypass: Bool,
        rotation: LiveVideoRotation, mirrored: Bool, outputEnabled: Bool,
        managed: Bool = false, grade: ColorCubeData? = nil, extract: Bool = false
    ) -> (monitor: CGImage, clean: CGImage?, geometry: LiveVideoGeometry)? {
        let cube = managed ? grade : profile != .rec709 && (!bypass || outputEnabled)
            ? ColorPipeline.cstCubeData(from: profile, to: .rec709) : nil
        guard let rendered = renderFrame(
            pixelBuffer: pixelBuffer, cube: cube, rotation: rotation, mirrored: mirrored, extract: extract
        ) else { return nil }
        let comparison = bypass && cube != nil
            ? renderFrame(pixelBuffer: pixelBuffer, cube: nil, rotation: rotation, mirrored: mirrored, extract: extract)
            : nil
        return (comparison?.image ?? rendered.image, outputEnabled ? rendered.image : nil, rendered.geometry)
    }

    private nonisolated static func renderFrame(
        pixelBuffer: CVPixelBuffer,
        cube: ColorCubeData?,
        rotation: LiveVideoRotation,
        mirrored: Bool,
        extract: Bool = false,
        maxLongEdge: Int = 3840
    ) -> (image: CGImage, geometry: LiveVideoGeometry)? {
        var ciInput = CIImage(cvPixelBuffer: pixelBuffer, options: [.colorSpace: NSNull()])
        guard ciInput.extent.width > 0, ciInput.extent.height > 0 else { return nil }

        if mirrored {
            ciInput = ciInput.oriented(.upMirrored)
        }
        switch rotation {
        case .clockwise: ciInput = ciInput.oriented(.right)
        case .upsideDown: ciInput = ciInput.oriented(.down)
        case .counterclockwise: ciInput = ciInput.oriented(.left)
        case .automatic: break
        }

        if extract && ciInput.extent.height > ciInput.extent.width {
            var orientation = LiveOrientation()
            orientation.extractLandscape = true
            let rect = orientation.activeRect(ciInput.extent)
            ciInput = ciInput.cropped(to: rect).transformed(by: .init(translationX: -rect.minX, y: -rect.minY))
        }
        var outputCI = ciInput
        if let cube, let filter = ColorPipeline.makeColorCubeFilter(cube: cube) {
            filter.setValue(ciInput, forKey: kCIInputImageKey)
            outputCI = (filter.outputImage ?? ciInput).cropped(to: ciInput.extent)
        }

        let longEdge = max(outputCI.extent.width, outputCI.extent.height)
        if longEdge > CGFloat(maxLongEdge) {
            let scale = CGFloat(maxLongEdge) / longEdge
            outputCI = outputCI.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        }

        let extent = outputCI.extent.integral
        guard extent.width > 0, extent.height > 0 else { return nil }

        let displaySpace = CGColorSpace(name: CGColorSpace.itur_709)
            ?? CGColorSpace(name: CGColorSpace.sRGB)
            ?? CGColorSpaceCreateDeviceRGB()
        guard let cgImage = HardwareAccelerator.shared.metalCIContext.createCGImage(
            outputCI,
            from: extent,
            format: .BGRA8,
            colorSpace: displaySpace
        ) else { return nil }

        let geometry = LiveVideoGeometry(
            pixelWidth: Int(extent.width.rounded()),
            pixelHeight: Int(extent.height.rounded())
        )
        return (cgImage, geometry)
    }

    private func startPreview(cameraID: String) async {
        do {
            try Task.checkCancellation()
            let camera = try await onCaptureQueue {
                guard let device = Self.videoDevices().first(where: { $0.uniqueID == cameraID }) else {
                    throw CaptureError.deviceUnavailable
                }
                return device
            }
            try Task.checkCancellation()
            try await authorizeCamera(cameraID: cameraID)

            // A processor belongs to one capture session. Queued frames from an old camera
            // must never repopulate the layer or change layout after stop/switch.
            let processor = makeProcessor(cameraID: cameraID)
            let mode = orientation.mode
            let frameQueue = self.videoFrameQueue
            let session = try await onCaptureQueue {
                guard camera.isConnected else { throw CaptureError.deviceUnavailable }
                let input = try AVCaptureDeviceInput(device: camera)
                let session = AVCaptureSession()
                guard session.canAddInput(input) else { throw CaptureError.inputUnsupported }
                session.beginConfiguration()
                session.addInput(input)

                let dataOutput = AVCaptureVideoDataOutput()
                dataOutput.alwaysDiscardsLateVideoFrames = true
                guard session.canAddOutput(dataOutput) else {
                    session.commitConfiguration()
                    throw CaptureError.inputUnsupported
                }
                session.addOutput(dataOutput)
                if let target = mode.target, camera.formats.contains(where: { Self.size($0) == target }) {
                    let preset: AVCaptureSession.Preset = mode == .uhd ? .hd4K3840x2160 : .hd1920x1080
                    if session.canSetSessionPreset(preset) { session.sessionPreset = preset }
                }
                if mode != .native {
                    if let connection = dataOutput.connection(with: .video) {
                        if #available(macOS 14, *), connection.isVideoRotationAngleSupported(0) {
                            connection.videoRotationAngle = 0
                        }
                        if connection.isVideoMirroringSupported {
                            connection.automaticallyAdjustsVideoMirroring = false
                            connection.isVideoMirrored = false
                        }
                    }
                }
                // On macOS a session commit can select the UVC device's first format.
                // Commit the entire graph before choosing the hardware format. Let the
                // device dictate dimensions, never scale a portrait input into 16:9.
                session.commitConfiguration()
                if mode != .native { try Self.negotiate(camera, mode:mode) }
                let nv12 = kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
                let type = dataOutput.availableVideoPixelFormatTypes.contains(nv12) ? nv12 : kCVPixelFormatType_32BGRA
                dataOutput.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String:type]
                dataOutput.setSampleBufferDelegate(processor, queue: frameQueue)
                return session
            }
            try Task.checkCancellation()

            targetFormat = mode == .native ? nil : Self.size(camera.activeFormat)
            if let target = mode.target, camera.formats.contains(where: { Self.size($0) == target }) {
                targetFormat = target
            }
            attempts = 0
            retryAfter = 0
            self.frameProcessor = processor
            self.session = session
            syncFrameSettings()
            observeSession(session)

            let expected = targetFormat
            let selected = try await onCaptureQueue {
                session.startRunning()
                guard session.isRunning else { throw CaptureError.startFailed }
                if let expected, Self.size(camera.activeFormat) != expected {
                    try Self.negotiate(camera,mode:mode)
                }
                return Self.size(camera.activeFormat)
            }
            try Task.checkCancellation()
            onCaptureFormat?(selected)
            startTask = nil
            if renderLayer.isHidden && !metalFirstFrameShown {
                firstFrameTimeout = Task { [weak self, weak processor] in
                    try? await Task.sleep(for: .seconds(10))
                    guard !Task.isCancelled, let self, let processor,
                          self.frameProcessor === processor, self.renderLayer.isHidden, !self.metalFirstFrameShown else { return }
                    self.endPreview(with: .failed(message: "未收到视频画面，请检查相机的 USB 串流或采集卡输入。"))
                }
            }
        } catch {
            guard !Task.isCancelled else { return }
            endPreview(with: .failed(message: error.localizedDescription))
        }
    }

    private func authorizeCamera(cameraID: String) async throws {
        guard let usage = Bundle.main.object(forInfoDictionaryKey: "NSCameraUsageDescription") as? String,
              !usage.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw CaptureError.missingUsageDescription
        }
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized:
            break
        case .notDetermined:
            onPreviewChanged?(.requestingPermission, nil)
            try Task.checkCancellation()
            guard await AVCaptureDevice.requestAccess(for: .video) else { throw CaptureError.permissionDenied }
            try Task.checkCancellation()
            onPreviewChanged?(.starting(cameraID: cameraID), nil)
        case .denied:
            throw CaptureError.permissionDenied
        case .restricted:
            throw CaptureError.permissionRestricted
        @unknown default:
            throw CaptureError.permissionRestricted
        }
        try Task.checkCancellation()
    }

    private func observeDevices() {
        guard deviceObservers.isEmpty else { return }
        let names = [AVCaptureDevice.wasConnectedNotification, AVCaptureDevice.wasDisconnectedNotification]
        deviceObservers = names.map { name in
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: nil) { [weak self] notification in
                guard let device = notification.object as? AVCaptureDevice, device.hasMediaType(.video) else { return }
                let disconnectedID = name == AVCaptureDevice.wasDisconnectedNotification ? device.uniqueID : nil
                DispatchQueue.main.async { [weak self] in
                    guard let self else { return }
                    if let disconnectedID { self.deviceDisconnected(disconnectedID) }
                    if self.onSourcesChanged != nil { self.refreshSources() }
                }
            }
        }
    }

    private func observeSession(_ session: AVCaptureSession) {
        let names = [AVCaptureSession.runtimeErrorNotification, AVCaptureSession.didStopRunningNotification]
        sessionObservers = names.map { name in
            NotificationCenter.default.addObserver(forName: name, object: session, queue: nil) { [weak self, weak session] notification in
                let error = notification.userInfo?[AVCaptureSessionErrorKey] as? Error
                let message = error?.localizedDescription ?? "相机预览已中断，请重试。"
                DispatchQueue.main.async { [weak self, weak session] in
                    guard let self, let session, self.session === session else { return }
                    self.endPreview(with: .failed(message: message))
                }
            }
        }
    }

    private func endPreview(with status: LiveCameraPreviewStatus) {
        releaseCapture()
        onPreviewChanged?(status, nil)
    }

    private func releaseCapture() {
        startTask?.cancel()
        startTask = nil
        requestedCameraID = nil
        firstFrameTimeout?.cancel()
        firstFrameTimeout = nil
        frameProcessor?.invalidate()
        frameProcessor = nil
        targetFormat = nil
        metalFirstFrameShown = false
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        renderLayer.isHidden = true
        renderLayer.contents = nil
        outputLayer.isHidden = true
        outputLayer.contents = nil
        monitorSurfaceLayer.isHidden = true
        monitorSurfaceLayer.contents = nil
        CATransaction.commit()
        onCSTLayerChanged?(nil)
        onOutputLayerChanged?(nil)
        if geometry != .landscape16x9 {
            geometry = .landscape16x9
            onGeometryChanged?(geometry)
        }
        sessionObservers.forEach { NotificationCenter.default.removeObserver($0) }
        sessionObservers.removeAll()
        if let session {
            self.session = nil
            captureQueue.async { Self.stopSession(session) }
        }
    }

    private func onCaptureQueue<T>(_ operation: @escaping @Sendable () throws -> T) async throws -> T {
        try await withCheckedThrowingContinuation { continuation in
            captureQueue.async {
                continuation.resume(with: Result(catching: operation))
            }
        }
    }

    private nonisolated static func videoDevices() -> [AVCaptureDevice] {
        let externalType: AVCaptureDevice.DeviceType
        if #available(macOS 14.0, *) {
            externalType = .external
        } else {
            externalType = .externalUnknown
        }
        var types: [AVCaptureDevice.DeviceType] = [.builtInWideAngleCamera, externalType]
        if #available(macOS 14.0, *) { types.append(.continuityCamera) }
        return AVCaptureDevice.DiscoverySession(
            deviceTypes: types,
            mediaType: .video,
            position: .unspecified
        ).devices.filter(\.isConnected)
    }

    private nonisolated static func size(_ format: AVCaptureDevice.Format) -> LiveVideoGeometry {
        let dims = CMVideoFormatDescriptionGetDimensions(format.formatDescription)
        return LiveVideoGeometry(pixelWidth:Int(dims.width),pixelHeight:Int(dims.height))
    }

    private nonisolated static func negotiate(_ device: AVCaptureDevice, mode: LiveCaptureMode, alternate: Bool = false) throws {
        var best: (AVCaptureDevice.Format, CMTime, Double)?
        for format in device.formats {
            let size = CMVideoFormatDescriptionGetDimensions(format.formatDescription)
            for range in format.videoSupportedFrameRateRanges {
                let fps = min(max(30,range.minFrameRate),range.maxFrameRate)
                guard fps > 0 else { continue }
                let isNV12 = CMFormatDescriptionGetMediaSubType(format.formatDescription) == kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
                let rank = mode.rank(width: Int(size.width), height: Int(size.height), fps: fps)
                    + (isNV12 != alternate ? 0 : 0.001)
                guard rank < (best?.2 ?? .infinity) else { continue }
                let duration = fps == range.maxFrameRate ? range.minFrameDuration
                    : fps == range.minFrameRate ? range.maxFrameDuration : CMTime(value: 1, timescale: 30)
                best = (format, duration, rank)
            }
        }
        guard let (format, duration, _) = best else { return }
        try device.lockForConfiguration()
        defer { device.unlockForConfiguration() }
        device.activeFormat = format
        if duration.isNumeric && duration.seconds > 0 {
            device.activeVideoMinFrameDuration = duration
            device.activeVideoMaxFrameDuration = duration
        }
    }

    private nonisolated static func stopSession(_ session: AVCaptureSession) {
        if session.isRunning { session.stopRunning() }
        for output in session.outputs {
            if let videoOut = output as? AVCaptureVideoDataOutput {
                videoOut.setSampleBufferDelegate(nil, queue: nil)
            }
            session.removeOutput(output)
        }
        for input in session.inputs {
            session.removeInput(input)
        }
    }

    private enum CaptureError: LocalizedError {
        case deviceUnavailable
        case missingUsageDescription
        case permissionDenied
        case permissionRestricted
        case inputUnsupported
        case startFailed

        var errorDescription: String? {
            switch self {
            case .deviceUnavailable:
                return "找不到所选相机，请检查连接及相机的 USB 串流模式。"
            case .missingUsageDescription:
                return "当前应用缺少摄像头用途说明，请运行打包后的 DITAutoImport.app。"
            case .permissionDenied:
                return "请在「系统设置 › 隐私与安全性 › 摄像头」中允许 DITAutoImport 访问。"
            case .permissionRestricted:
                return "系统限制了摄像头访问。"
            case .inputUnsupported:
                return "无法将所选相机接入预览。"
            case .startFailed:
                return "相机启动失败，请确认设备可用后重试。"
            }
        }
    }
}

/// One pending presentation per source. While the main thread displays a frame,
/// the serial capture queue can already render the next one. If it runs ahead,
/// replace the pending image instead of queueing stale 4K frames.
package final class LiveLatestFrame<Value: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var pending: Value?
    package init() {}

    /// Only the first writer schedules a delivery on the main thread.
    package func offer(_ value: Value) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        let schedule = pending == nil
        pending = value
        return schedule
    }

    package func take() -> Value? {
        lock.lock()
        defer { lock.unlock() }
        let item = pending
        pending = nil
        return item
    }
}


private final class LiveFrameProcessor: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate, @unchecked Sendable {
    private let lock = NSLock()
    private var profile: ColorSpaceProfile = .rec709
    private var bypass = false
    private var orientation = LiveOrientation()
    private var outputEnabled = false
    private var managed = false
    private var grade: ColorCubeData?
    private var gradeGeneration: UInt64 = 0
    private var filter: LiveSupersampleFilter = .catmullRom
    private var expectedFormat: LiveVideoGeometry?
    private var useMetal = false

    // GPU-side cached resources (accessed solely on the serial videoFrameQueue)
    private var cachedLUTGen: UInt64 = .max
    private var cachedLUTTexture: MTLTexture?
    private var ringTextures: [MTLTexture?] = [nil, nil, nil, nil]
    private var bypassRingTextures: [MTLTexture?] = [nil, nil, nil, nil]
    private var scratchH: MTLTexture?
    private var ringIndex: Int = 0
    private var frameCounter: UInt64 = 0
    // Serialize final frame delivery with teardown. AVCapture can retain its
    // delegate after stop(), so a weak reference alone cannot reject old frames.
    private let deliveryLock = NSLock()
    private var active = true
    func invalidate() { deliveryLock.withLock { active = false } }

    private var lastReportedRaw: LiveVideoGeometry?
    private var lastReportedGeo: LiveVideoGeometry?
    private var formatMismatchStart: Double = 0
    private var lastFormatMismatchNotify: Double = 0
    private let gpuInFlight = DispatchSemaphore(value: 3)

    private let pending = LiveLatestFrame<(CGImage, CGImage?, LiveVideoGeometry, LiveVideoGeometry)>()
    var onFrameRendered: (@MainActor (CGImage, CGImage?, LiveVideoGeometry, LiveVideoGeometry) -> Void)?
    var onGPUFrame: (@Sendable (LiveGPUFrame) -> Void)?
    var onGPUMetaChanged: (@MainActor (LiveVideoGeometry, LiveVideoGeometry) -> Void)?

    func configure(
        profile: ColorSpaceProfile,
        bypass: Bool,
        orientation: LiveOrientation,
        outputEnabled: Bool,
        managed: Bool,
        cube: ColorCubeData?,
        gradeGeneration: UInt64 = 0,
        filter: LiveSupersampleFilter = .catmullRom,
        expectedFormat: LiveVideoGeometry? = nil,
        useMetal: Bool = false
    ) {
        lock.lock()
        self.profile = profile
        self.bypass = bypass
        self.orientation = orientation
        self.outputEnabled = outputEnabled
        self.managed = managed
        self.grade = cube
        self.gradeGeneration = gradeGeneration
        self.filter = filter
        self.expectedFormat = expectedFormat
        self.useMetal = useMetal
        lock.unlock()
    }

    func captureOutput(
        _ output: AVCaptureOutput,
        didOutput sampleBuffer: CMSampleBuffer,
        from connection: AVCaptureConnection
    ) {
        guard let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        processPixelBuffer(pixelBuffer)
    }

    func processPixelBuffer(_ pixelBuffer: CVPixelBuffer) {
        guard deliveryLock.withLock({ active }) else { return }
        lock.lock()
        let (profile, bypass, orientation) = (self.profile, self.bypass, self.orientation)
        let (managed, grade, outputEnabled) = (self.managed, self.grade, self.outputEnabled)
        let (gradeGen, filter, expectedFmt, metalEnabled) = (self.gradeGeneration, self.filter, self.expectedFormat, self.useMetal)
        lock.unlock()

        if metalEnabled, let pipeline = LiveMetalPipeline.shared {
            if processMetal(
                pipeline: pipeline,
                pixelBuffer: pixelBuffer,
                profile: profile,
                bypass: bypass,
                orientation: orientation,
                managed: managed,
                grade: grade,
                gradeGen: gradeGen,
                filter: filter,
                expectedFmt: expectedFmt
            ) {
                return
            }
        }

        // Core Image fallback (used when Metal is unavailable or for legacy pixel formats)
        guard let frame = LiveCameraPreview.renderMonitorFrame(
            pixelBuffer: pixelBuffer, profile: profile, bypass: bypass,
            rotation: orientation.rotation, mirrored: orientation.mirror, outputEnabled: outputEnabled,
            managed: managed, grade: grade, extract: orientation.extractLandscape
        ) else { return }

        let raw = LiveVideoGeometry(pixelWidth: CVPixelBufferGetWidth(pixelBuffer),
                                    pixelHeight: CVPixelBufferGetHeight(pixelBuffer))
        guard pending.offer((frame.monitor, frame.clean, frame.geometry, raw)) else { return }
        DispatchQueue.main.async { [weak self] in
            guard let self, let (monitor, clean, geometry, raw) = self.pending.take() else { return }
            self.onFrameRendered?(monitor, clean, geometry, raw)
        }
    }

    private func processMetal(
        pipeline: LiveMetalPipeline,
        pixelBuffer: CVPixelBuffer,
        profile: ColorSpaceProfile,
        bypass: Bool,
        orientation: LiveOrientation,
        managed: Bool,
        grade: ColorCubeData?,
        gradeGen: UInt64,
        filter: LiveSupersampleFilter,
        expectedFmt: LiveVideoGeometry?
    ) -> Bool {
        let rawW = CVPixelBufferGetWidth(pixelBuffer)
        let rawH = CVPixelBufferGetHeight(pixelBuffer)
        guard rawW > 0, rawH > 0 else { return false }
        let rawGeo = LiveVideoGeometry(pixelWidth: rawW, pixelHeight: rawH)
        let now = ProcessInfo.processInfo.systemUptime

        // If camera is still draining an obsolete UVC format (e.g., portrait before 4K), trigger renegotiation briefly
        if let expectedFmt, rawGeo != expectedFmt {
            if formatMismatchStart == 0 { formatMismatchStart = now }
            if now - lastFormatMismatchNotify >= 0.4 {
                lastFormatMismatchNotify = now
                DispatchQueue.main.async { [weak self] in
                    self?.onGPUMetaChanged?(rawGeo, rawGeo)
                }
            }
            if now - formatMismatchStart < 1.8 {
                return true
            }
        } else {
            formatMismatchStart = 0
        }

        // Non-blocking triple-buffered GPU admission: drop excess camera frame rather than stalling AVFoundation
        guard gpuInFlight.wait(timeout: .now()) == .success else { return true }

        // Rebuild GPU 3D LUT texture ONLY when grade parameters actually changed
        if cachedLUTGen != gradeGen {
            cachedLUTGen = gradeGen
            let activeCube: ColorCubeData? = managed ? grade : (profile != .rec709 ? ColorPipeline.cstCubeData(from: profile, to: .rec709) : nil)
            cachedLUTTexture = activeCube.flatMap { pipeline.makeLUTTexture(from: $0) }
        }

        let dims = LiveMetalPipeline.targetDimensions(
            rawWidth: rawW,
            rawHeight: rawH,
            rotation: orientation.rotation,
            extractLandscape: orientation.extractLandscape,
            maxLongEdge: 1920
        )
        let outW = dims.outWidth, outH = dims.outHeight
        let outGeo = LiveVideoGeometry(pixelWidth: outW, pixelHeight: outH)

        let slot = ringIndex & 3
        ringIndex &+= 1
        if ringTextures[slot] == nil || ringTextures[slot]!.width != outW || ringTextures[slot]!.height != outH {
            ringTextures[slot] = pipeline.makeRenderTexture(width: outW, height: outH, pixelFormat: .rgba16Float)
        }
        guard let cleanTex = ringTextures[slot],
              let cmd = pipeline.commandQueue.makeCommandBuffer() else {
            gpuInFlight.signal()
            return false
        }

        let ok = pipeline.encodeCameraFrame(
            commandBuffer: cmd,
            pixelBuffer: pixelBuffer,
            outputTexture: cleanTex,
            scratchHorizontal: &scratchH,
            lutTexture: cachedLUTTexture,
            filter: filter,
            rotation: orientation.rotation,
            mirror: orientation.mirror,
            orientedCrop: dims.orientedCrop
        )
        guard ok else {
            gpuInFlight.signal()
            return false
        }

        var monitorTex = cleanTex
        if bypass && cachedLUTTexture != nil {
            if bypassRingTextures[slot] == nil || bypassRingTextures[slot]!.width != outW || bypassRingTextures[slot]!.height != outH {
                bypassRingTextures[slot] = pipeline.makeRenderTexture(width: outW, height: outH, pixelFormat: .rgba16Float)
            }
            if let bTex = bypassRingTextures[slot],
               pipeline.encodeCameraFrame(
                    commandBuffer: cmd,
                    pixelBuffer: pixelBuffer,
                    outputTexture: bTex,
                    scratchHorizontal: &scratchH,
                    lutTexture: nil,
                    filter: filter,
                    rotation: orientation.rotation,
                    mirror: orientation.mirror,
                    orientedCrop: dims.orientedCrop
               ) {
                monitorTex = bTex
            }
        }

        frameCounter &+= 1
        let idx = frameCounter
        let lutSnap = cachedLUTTexture
        let gpuFrame = LiveGPUFrame(
            monitorTexture: monitorTex,
            cleanTexture: cleanTex,
            rawPixelBuffer: (rawW > 1920 || rawH > 1920) ? pixelBuffer : nil,
            lutTexture: lutSnap,
            orientation: orientation,
            filter: filter,
            geometry: outGeo,
            rawGeometry: rawGeo,
            captureTime: now,
            frameIndex: idx
        )

        cmd.addCompletedHandler { [weak self] command in
            guard let self else { return }
            self.gpuInFlight.signal()
            guard command.status == .completed else { return }
            self.deliveryLock.withLock {
                guard self.active else { return }
                self.onGPUFrame?(gpuFrame)
                if self.lastReportedRaw != rawGeo || self.lastReportedGeo != outGeo {
                    self.lastReportedRaw = rawGeo
                    self.lastReportedGeo = outGeo
                    DispatchQueue.main.async { [weak self] in
                        self?.onGPUMetaChanged?(outGeo, rawGeo)
                    }
                }
            }
        }
        cmd.commit()
        return true
    }
}
