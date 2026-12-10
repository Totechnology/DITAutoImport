@preconcurrency import AVFoundation
import CoreImage
import CoreMedia
import CoreVideo
import Foundation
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

/// Streams video straight from AVFoundation to a layer hosted by the app,
/// with optional real-time Metal GPU 3D LUT Color Space Transform (Log -> Rec.709).
@MainActor
public final class LiveCameraPreview {
    public var onSourcesChanged: (([LiveCameraSource]) -> Void)?
    public var onPreviewChanged: ((LiveCameraPreviewStatus, AVCaptureVideoPreviewLayer?) -> Void)?
    public var onCSTLayerChanged: ((CALayer?) -> Void)?

    public private(set) var inputColorSpace: ColorSpaceProfile = .rec709
    public private(set) var isCSTBypassed: Bool = false
    public var isCSTActive: Bool {
        inputColorSpace != .rec709 && !isCSTBypassed
    }

    private let captureQueue = DispatchQueue(label: "io.github.ditautoimport.live-camera", qos: .userInitiated)
    private let videoFrameQueue = DispatchQueue(label: "io.github.ditautoimport.live-cst-frames", qos: .userInteractive)
    private let frameProcessor = LiveCSTFrameProcessor()
    private let cstOverlayLayer: CALayer = {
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
    }()

    private var requestedCameraID: String?
    private var startTask: Task<Void, Never>?
    private var session: AVCaptureSession?
    private var deviceObservers: [NSObjectProtocol] = []
    private var sessionObservers: [NSObjectProtocol] = []

    public init() {
        frameProcessor.onFrameRendered = { [weak self] cgImage in
            guard let self else { return }
            guard self.isCSTActive else { return }
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            self.cstOverlayLayer.contents = cgImage
            if self.cstOverlayLayer.isHidden {
                self.cstOverlayLayer.isHidden = false
            }
            CATransaction.commit()
        }
    }

    deinit {
        startTask?.cancel()
        (deviceObservers + sessionObservers).forEach { NotificationCenter.default.removeObserver($0) }
        if let session {
            captureQueue.async { Self.stopSession(session) }
        }
    }

    public func refreshSources() {
        observeDevices()
        captureQueue.async { [weak self] in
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

    /// Dynamically mounts or bypasses real-time Log -> Rec.709 GPU Color Space Transform without restarting `AVCaptureSession`.
    public func setInputColorSpace(_ profile: ColorSpaceProfile) {
        guard inputColorSpace != profile else { return }
        inputColorSpace = profile
        syncActiveCSTFilter()
    }

    public func setCSTBypassed(_ bypassed: Bool) {
        guard isCSTBypassed != bypassed else { return }
        isCSTBypassed = bypassed
        syncActiveCSTFilter()
    }

    private func syncActiveCSTFilter() {
        if isCSTActive {
            let cube = ColorPipeline.cstCubeData(from: inputColorSpace, to: .rec709, applyToneMapping: true)
            frameProcessor.setActiveCube(cube)
        } else {
            frameProcessor.setActiveCube(nil)
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            cstOverlayLayer.isHidden = true
            cstOverlayLayer.contents = nil
            CATransaction.commit()
        }
    }

    /// Renders a single `CVPixelBuffer` through the shared Metal 33³ 3D LUT CST pipeline (`input -> output`).
    /// Raw camera code values are preserved directly (`colorSpace: NSNull()`) so Log transfer curves decode accurately.
    public nonisolated static func renderCSTFrame(
        pixelBuffer: CVPixelBuffer,
        input: ColorSpaceProfile,
        output: ColorSpaceProfile = .rec709,
        applyToneMapping: Bool = true
    ) -> CGImage? {
        let cube: ColorCubeData? = (input == output)
            ? nil
            : ColorPipeline.cstCubeData(from: input, to: output, applyToneMapping: applyToneMapping)
        return renderCSTFrame(pixelBuffer: pixelBuffer, cube: cube)
    }

    fileprivate nonisolated static func renderCSTFrame(
        pixelBuffer: CVPixelBuffer,
        cube: ColorCubeData?
    ) -> CGImage? {
        let ciInput = CIImage(cvPixelBuffer: pixelBuffer, options: [.colorSpace: NSNull()])
        let extent = ciInput.extent
        guard extent.width > 0, extent.height > 0 else { return nil }

        let outputCI: CIImage
        if let cube, let filter = ColorPipeline.makeColorCubeFilter(cube: cube) {
            filter.setValue(ciInput, forKey: kCIInputImageKey)
            outputCI = (filter.outputImage ?? ciInput).cropped(to: extent)
        } else {
            outputCI = ciInput
        }

        let displaySpace = CGColorSpace(name: CGColorSpace.itur_709)
            ?? CGColorSpace(name: CGColorSpace.sRGB)
            ?? CGColorSpaceCreateDeviceRGB()
        return HardwareAccelerator.shared.metalCIContext.createCGImage(
            outputCI,
            from: extent,
            format: .RGBA8,
            colorSpace: displaySpace
        )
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

            let processor = self.frameProcessor
            let frameQueue = self.videoFrameQueue
            let session = try await onCaptureQueue {
                guard camera.isConnected else { throw CaptureError.deviceUnavailable }
                let input = try AVCaptureDeviceInput(device: camera)
                let session = AVCaptureSession()
                guard session.canAddInput(input) else { throw CaptureError.inputUnsupported }
                session.addInput(input)

                let dataOutput = AVCaptureVideoDataOutput()
                dataOutput.alwaysDiscardsLateVideoFrames = true
                dataOutput.videoSettings = [
                    kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA
                ]
                if session.canAddOutput(dataOutput) {
                    session.addOutput(dataOutput)
                    dataOutput.setSampleBufferDelegate(processor, queue: frameQueue)
                }
                return session
            }
            try Task.checkCancellation()

            let layer = AVCaptureVideoPreviewLayer(session: session)
            layer.videoGravity = .resizeAspect
            self.session = session
            syncActiveCSTFilter()
            observeSession(session)

            try await onCaptureQueue {
                session.startRunning()
                guard session.isRunning else { throw CaptureError.startFailed }
            }
            try Task.checkCancellation()
            startTask = nil
            onCSTLayerChanged?(cstOverlayLayer)
            onPreviewChanged?(.running(cameraID: cameraID), layer)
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
                    if let disconnectedID, disconnectedID == self.requestedCameraID {
                        self.endPreview(with: .failed(message: CaptureError.deviceUnavailable.localizedDescription))
                    }
                    self.refreshSources()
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
        onCSTLayerChanged?(nil)
        onPreviewChanged?(status, nil)
    }

    private func releaseCapture() {
        startTask?.cancel()
        startTask = nil
        requestedCameraID = nil
        frameProcessor.setActiveCube(nil)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        cstOverlayLayer.isHidden = true
        cstOverlayLayer.contents = nil
        CATransaction.commit()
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
        return AVCaptureDevice.DiscoverySession(
            deviceTypes: [.builtInWideAngleCamera, externalType],
            mediaType: .video,
            position: .unspecified
        ).devices.filter(\.isConnected)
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

/// Zero-backlog video sample processor: skips work completely (`0%` overhead) when CST is disabled,
/// and drops overlapping frames while main thread is presenting so UI responsiveness stays at 120Hz.
private final class LiveCSTFrameProcessor: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate, @unchecked Sendable {
    private let lock = NSLock()
    private var activeCube: ColorCubeData?
    private var isPresentingOnMain = false
    var onFrameRendered: (@MainActor (CGImage) -> Void)?

    func setActiveCube(_ cube: ColorCubeData?) {
        lock.lock()
        activeCube = cube
        lock.unlock()
    }

    func captureOutput(
        _ output: AVCaptureOutput,
        didOutput sampleBuffer: CMSampleBuffer,
        from connection: AVCaptureConnection
    ) {
        lock.lock()
        let cube = activeCube
        let busy = isPresentingOnMain
        if cube == nil || busy {
            lock.unlock()
            return
        }
        isPresentingOnMain = true
        lock.unlock()

        guard let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer),
              let cgImage = LiveCameraPreview.renderCSTFrame(pixelBuffer: pixelBuffer, cube: cube) else {
            lock.lock()
            isPresentingOnMain = false
            lock.unlock()
            return
        }

        let callback = onFrameRendered
        DispatchQueue.main.async { [weak self] in
            callback?(cgImage)
            if let self {
                self.lock.lock()
                self.isPresentingOnMain = false
                self.lock.unlock()
            }
        }
    }
}
