import CoreGraphics
import CoreVideo
import Foundation
import Metal
import simd

/// Selectable resampling kernel for 4K -> 1080p GPU supersampling.
public enum LiveSupersampleFilter: String, Codable, CaseIterable, Sendable {
    case catmullRom = "Catmull-Rom 双三次"
    case mitchell   = "Mitchell 柔和"
    case lanczos3   = "Lanczos-3 锐利"
    case box        = "Box 2×2 省电"

    public var kernelIndex: UInt32 {
        switch self {
        case .catmullRom: return 0
        case .mitchell:   return 1
        case .lanczos3:   return 2
        case .box:        return 3
        }
    }

    public var baseRadius: Float {
        switch self {
        case .catmullRom, .mitchell: return 2.0
        case .lanczos3:              return 3.0
        case .box:                   return 0.5
        }
    }
}

/// Matrix & range metadata extracted from a `CVPixelBuffer` for accurate YCbCr -> RGB decode.
public struct LiveYCbCrParams: Equatable, Sendable {
    /// 0 = Rec.709, 1 = Rec.601, 2 = Rec.2020
    public let matrixIndex: UInt32
    /// 0 = video range (16..235 / 16..240), 1 = full range (0..255)
    public let isFullRange: UInt32

    public init(matrixIndex: UInt32 = 0, isFullRange: UInt32 = 0) {
        self.matrixIndex = matrixIndex
        self.isFullRange = isFullRange
    }

    public static func detect(from pixelBuffer: CVPixelBuffer) -> LiveYCbCrParams {
        let fmt = CVPixelBufferGetPixelFormatType(pixelBuffer)
        let full: UInt32 = (fmt == kCVPixelFormatType_420YpCbCr8BiPlanarFullRange) ? 1 : 0
        var matrix: UInt32 = 0 // Default Rec.709 for HD / 4K
        if let raw = CVBufferCopyAttachment(pixelBuffer, kCVImageBufferYCbCrMatrixKey, nil) {
            let cf = raw as! CFString
            if CFEqual(cf, kCVImageBufferYCbCrMatrix_ITU_R_601_4) {
                matrix = 1
            } else if CFEqual(cf, kCVImageBufferYCbCrMatrix_ITU_R_2020) {
                matrix = 2
            }
        }
        return LiveYCbCrParams(matrixIndex: matrix, isFullRange: full)
    }
}

// MARK: - Uniform Structs (16-byte aligned, shared with MSL)

private struct HorizontalPassParams {
    var srcOriginX: Float
    var srcOriginY: Float
    var srcSpanX: Float
    var dstWidth: UInt32
    var srcWidth: UInt32
    var srcHeight: UInt32
    var filterKind: UInt32
    var baseRadius: Float
}

private struct FusedVerticalParams {
    var srcOriginX: Float
    var srcOriginY: Float
    var srcSpanX: Float
    var srcSpanY: Float
    var outWidth: UInt32
    var outHeight: UInt32
    var orientedW: UInt32
    var orientedH: UInt32
    var srcWidth: UInt32
    var srcHeight: UInt32
    var filterKind: UInt32
    var baseRadius: Float
    var rotationSteps: UInt32 // 0 = 0°, 1 = 90° CW, 2 = 180°, 3 = 270° CW
    var mirror: UInt32
    var matrixIndex: UInt32
    var isFullRange: UInt32
    var hasLUT: UInt32
    var lutSize: UInt32
    var isTwoPass: UInt32
    var isBGRA: UInt32
}

private struct CompositeTileParams {
    var dstOriginX: Float
    var dstOriginY: Float
    var dstWidth: Float
    var dstHeight: Float
    var clipMinX: Float
    var clipMinY: Float
    var clipMaxX: Float
    var clipMaxY: Float
    var outWidth: UInt32
    var outHeight: UInt32
    var alpha: Float
    var _pad: UInt32 = 0
}

private struct DissolveParams {
    var progress: Float
    var outWidth: UInt32
    var outHeight: UInt32
    var _pad: UInt32 = 0
}

private struct PresentDitherParams {
    var dstWidth: UInt32
    var dstHeight: UInt32
    var frameCounter: UInt32
    var flipY: UInt32
}

/// GPU-resident live camera + program + dithering Metal pipeline.
/// Keeps every 4K camera frame on the GPU from `CVPixelBuffer` (NV12/BGRA) through
/// 4K->1080p 4:4:4 supersampling, tetrahedral 33³ 3D LUT grading, 30fps compositing,
/// `IOSurface` presentation, and zero-copy `CVPixelBuffer` recording.
public final class LiveMetalPipeline: @unchecked Sendable {
    public static let shared: LiveMetalPipeline? = LiveMetalPipeline()

    public let device: MTLDevice
    public let commandQueue: MTLCommandQueue
    private let textureCache: CVMetalTextureCache

    private let psoLumaH: MTLComputePipelineState
    private let psoLumaH2xLanczos: MTLComputePipelineState
    private let psoBGRAH: MTLComputePipelineState
    private let psoUnpack2vuy: MTLComputePipelineState
    private let psoFusedNV12: MTLComputePipelineState
    private let psoFusedNV12Fast2x: MTLComputePipelineState
    private let psoFusedNV12Bicubic: MTLComputePipelineState
    private let psoFusedBGRA: MTLComputePipelineState
    private let psoClearBlack: MTLComputePipelineState
    private let psoCompositeTile: MTLComputePipelineState
    private let psoDissolve: MTLComputePipelineState
    private let psoPresentDither: MTLComputePipelineState
    private let psoThumbnail: MTLComputePipelineState

    private let lutCacheLock = NSLock()
    private var dummyLUT: MTLTexture

    private init?() {
        guard let dev = HardwareAccelerator.shared.metalDevice ?? MTLCreateSystemDefaultDevice(),
              let queue = dev.makeCommandQueue() else {
            return nil
        }
        var cache: CVMetalTextureCache?
        guard CVMetalTextureCacheCreate(kCFAllocatorDefault, nil, dev, nil, &cache) == kCVReturnSuccess,
              let cache else {
            return nil
        }
        let opts = MTLCompileOptions()
        opts.fastMathEnabled = true
        guard let lib = try? dev.makeLibrary(source: Self.metalShaderSource, options: opts),
              let fLumaH = lib.makeFunction(name: "live_luma_h_filter"),
              let fLumaH2xL = lib.makeFunction(name: "live_luma_h_lanczos3_2x"),
              let fBGRAH = lib.makeFunction(name: "live_bgra_h_filter"),
              let fUnpack2vuy = lib.makeFunction(name: "live_unpack_2vuy"),
              let fNV12 = lib.makeFunction(name: "live_fused_nv12_grade"),
              let fNV12Fast2x = lib.makeFunction(name: "live_fused_nv12_2x_bilinear"),
              let fNV12Bicubic = lib.makeFunction(name: "live_fused_nv12_bicubic_1pass"),
              let fBGRA = lib.makeFunction(name: "live_fused_bgra_grade"),
              let fClear = lib.makeFunction(name: "live_clear_black"),
              let fComp = lib.makeFunction(name: "live_composite_tile"),
              let fDissolve = lib.makeFunction(name: "live_dissolve"),
              let fPresent = lib.makeFunction(name: "live_present_dither"),
              let fThumb = lib.makeFunction(name: "live_make_thumbnail"),
              let pLumaH = try? dev.makeComputePipelineState(function: fLumaH),
              let pLumaH2xL = try? dev.makeComputePipelineState(function: fLumaH2xL),
              let pBGRAH = try? dev.makeComputePipelineState(function: fBGRAH),
              let pUnpack2vuy = try? dev.makeComputePipelineState(function: fUnpack2vuy),
              let pNV12 = try? dev.makeComputePipelineState(function: fNV12),
              let pNV12Fast2x = try? dev.makeComputePipelineState(function: fNV12Fast2x),
              let pNV12Bicubic = try? dev.makeComputePipelineState(function: fNV12Bicubic),
              let pBGRA = try? dev.makeComputePipelineState(function: fBGRA),
              let pClear = try? dev.makeComputePipelineState(function: fClear),
              let pComp = try? dev.makeComputePipelineState(function: fComp),
              let pDissolve = try? dev.makeComputePipelineState(function: fDissolve),
              let pPresent = try? dev.makeComputePipelineState(function: fPresent),
              let pThumb = try? dev.makeComputePipelineState(function: fThumb) else {
            return nil
        }

        // 2x2x2 dummy 3D texture (half-float for half cache footprint)
        let desc = MTLTextureDescriptor()
        desc.textureType = .type3D
        desc.pixelFormat = .rgba16Float
        desc.width = 2
        desc.height = 2
        desc.depth = 2
        desc.usage = .shaderRead
        desc.storageMode = .shared
        guard let dummy = dev.makeTexture(descriptor: desc) else { return nil }

        self.device = dev
        self.commandQueue = queue
        self.textureCache = cache
        self.psoLumaH = pLumaH
        self.psoLumaH2xLanczos = pLumaH2xL
        self.psoBGRAH = pBGRAH
        self.psoUnpack2vuy = pUnpack2vuy
        self.psoFusedNV12 = pNV12
        self.psoFusedNV12Fast2x = pNV12Fast2x
        self.psoFusedNV12Bicubic = pNV12Bicubic
        self.psoFusedBGRA = pBGRA
        self.psoClearBlack = pClear
        self.psoCompositeTile = pComp
        self.psoDissolve = pDissolve
        self.psoPresentDither = pPresent
        self.psoThumbnail = pThumb
        self.dummyLUT = dummy
    }

    // MARK: - GPU Resource Helpers

    /// IEEE-754 float32 -> float16 bit conversion (portable across both Apple Silicon arm64 and Intel x86_64).
    private static func float32ToHalfBits(_ value: Float) -> UInt16 {
        let bits = value.bitPattern
        let sign = UInt16((bits >> 16) & 0x8000)
        let exp = Int((bits >> 23) & 0xFF) - 127 + 15
        let mantissa = bits & 0x007F_FFFF
        if exp <= 0 {
            if exp < -10 { return sign }
            let m = (mantissa | 0x0080_0000) >> UInt32(14 - exp)
            return sign | UInt16((m + 1) >> 1)
        } else if exp >= 31 {
            return sign | 0x7C00
        }
        let rounded = (mantissa + 0x0000_1000)
        if rounded & 0x0080_0000 != 0 {
            let nextExp = exp + 1
            return nextExp >= 31 ? (sign | 0x7C00) : (sign | UInt16(nextExp << 10))
        }
        return sign | UInt16(exp << 10) | UInt16(rounded >> 13)
    }

    public func makeLUTTexture(from cube: ColorCubeData) -> MTLTexture? {
        let n = cube.dimension
        let count = n * n * n * 4
        guard n >= 2, cube.data.count >= count * MemoryLayout<Float>.size else { return nil }
        // Store 33^3 LUT as rgba16Float (~287 KB vs 575 KB) so tetrahedral reads stay hot in Apple GPU L2 cache.
        var halfData = [UInt16](repeating: 0, count: count)
        cube.data.withUnsafeBytes { (raw: UnsafeRawBufferPointer) in
            let floats = raw.bindMemory(to: Float.self)
            for i in 0..<count {
                halfData[i] = Self.float32ToHalfBits(floats[i])
            }
        }
        let desc = MTLTextureDescriptor()
        desc.textureType = .type3D
        desc.pixelFormat = .rgba16Float
        desc.width = n
        desc.height = n
        desc.depth = n
        desc.usage = .shaderRead
        desc.storageMode = .shared
        guard let tex = device.makeTexture(descriptor: desc) else { return nil }
        halfData.withUnsafeBytes { raw in
            guard let ptr = raw.baseAddress else { return }
            tex.replace(
                region: MTLRegionMake3D(0, 0, 0, n, n, n),
                mipmapLevel: 0,
                slice: 0,
                withBytes: ptr,
                bytesPerRow: n * 8,
                bytesPerImage: n * n * 8
            )
        }
        return tex
    }

    public func makeRenderTexture(width: Int, height: Int, pixelFormat: MTLPixelFormat = .rgba16Float, shared: Bool = false) -> MTLTexture? {
        guard width > 0, height > 0 else { return nil }
        let desc = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: pixelFormat,
            width: width,
            height: height,
            mipmapped: false
        )
        desc.usage = [.shaderRead, .shaderWrite]
        desc.storageMode = shared ? .shared : .private
        return device.makeTexture(descriptor: desc)
    }

    /// Zero-copy Metal texture wrapper around an IOSurface-backed `CVPixelBuffer` plane.
    public func wrapPixelBufferPlane(
        _ pixelBuffer: CVPixelBuffer,
        pixelFormat: MTLPixelFormat,
        width: Int,
        height: Int,
        planeIndex: Int
    ) -> (CVMetalTexture, MTLTexture)? {
        var cvTex: CVMetalTexture?
        let status = CVMetalTextureCacheCreateTextureFromImage(
            kCFAllocatorDefault,
            textureCache,
            pixelBuffer,
            nil,
            pixelFormat,
            width,
            height,
            planeIndex,
            &cvTex
        )
        guard status == kCVReturnSuccess, let cvTex, let mtlTex = CVMetalTextureGetTexture(cvTex) else {
            return nil
        }
        return (cvTex, mtlTex)
    }

    /// Keep staging local to the command buffer. A later UVC callback may
    /// arrive before the GPU finishes reading this CPU-backed plane.
    private func acquirePlaneTexture(
        _ pixelBuffer: CVPixelBuffer,
        pixelFormat: MTLPixelFormat,
        width: Int,
        height: Int,
        planeIndex: Int,
        bytesPerPixel: Int
    ) -> (CVMetalTexture?, MTLTexture)? {
        if let (cv, tex) = wrapPixelBufferPlane(pixelBuffer, pixelFormat: pixelFormat, width: width, height: height, planeIndex: planeIndex) {
            return (cv, tex)
        }
        let desc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: pixelFormat, width: width, height: height, mipmapped: false)
        desc.usage = .shaderRead
        desc.storageMode = device.hasUnifiedMemory ? .shared : .managed
        guard let tex = device.makeTexture(descriptor: desc) else { return nil }
        guard CVPixelBufferLockBaseAddress(pixelBuffer, .readOnly) == kCVReturnSuccess else { return nil }
        defer { CVPixelBufferUnlockBaseAddress(pixelBuffer, .readOnly) }
        let base: UnsafeMutableRawPointer?
        let bpr: Int
        if CVPixelBufferIsPlanar(pixelBuffer) {
            base = CVPixelBufferGetBaseAddressOfPlane(pixelBuffer, planeIndex)
            bpr = CVPixelBufferGetBytesPerRowOfPlane(pixelBuffer, planeIndex)
        } else {
            base = CVPixelBufferGetBaseAddress(pixelBuffer)
            bpr = CVPixelBufferGetBytesPerRow(pixelBuffer)
        }
        guard let base, bpr >= width * bytesPerPixel else { return nil }
        tex.replace(region: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0, withBytes: base, bytesPerRow: bpr)
        return (nil, tex)
    }

    /// Zero-copy BGRA8 Metal texture wrapper around an output `CVPixelBuffer` (for hardware H.264 recording & IOSurface display).
    public func wrapOutputBGRA(_ pixelBuffer: CVPixelBuffer) -> (CVMetalTexture, MTLTexture)? {
        let w = CVPixelBufferGetWidth(pixelBuffer)
        let h = CVPixelBufferGetHeight(pixelBuffer)
        return wrapPixelBufferPlane(pixelBuffer, pixelFormat: .bgra8Unorm, width: w, height: h, planeIndex: 0)
    }

    public func flushTextureCache() {
        CVMetalTextureCacheFlush(textureCache, 0)
    }

    // MARK: - Target Geometry Computation

    /// Computes output 1080p supersampled dimensions preserving source orientation (4K -> 1080p, 3K portrait -> 1080x1920, <=1080p -> native).
    public static func targetDimensions(
        rawWidth: Int,
        rawHeight: Int,
        rotation: LiveVideoRotation,
        extractLandscape: Bool,
        maxLongEdge: Int = 1920
    ) -> (outWidth: Int, outHeight: Int, orientedCrop: CGRect) {
        let rotated90 = (rotation == .clockwise || rotation == .counterclockwise)
        let orientW = rotated90 ? rawHeight : rawWidth
        let orientH = rotated90 ? rawWidth : rawHeight
        var crop = CGRect(x: 0, y: 0, width: orientW, height: orientH)
        if extractLandscape && orientH > orientW {
            let h = (CGFloat(orientW) * 9.0 / 16.0).rounded()
            crop = CGRect(x: 0, y: ((CGFloat(orientH) - h) * 0.5).rounded(), width: CGFloat(orientW), height: h)
        }
        let cw = Int(crop.width.rounded())
        let ch = Int(crop.height.rounded())
        let longEdge = max(cw, ch)
        if longEdge <= maxLongEdge {
            return (max(2, cw), max(2, ch), crop)
        }
        let scale = Double(maxLongEdge) / Double(longEdge)
        // Round to even pixel counts for clean 16:9 / 9:16 video
        let ow = max(2, Int((Double(cw) * scale / 2.0).rounded()) * 2)
        let oh = max(2, Int((Double(ch) * scale / 2.0).rounded()) * 2)
        return (ow, oh, crop)
    }

    /// Maps an oriented-space crop rectangle back into unrotated source pixel coordinates.
    private static func mapOrientedCropToSource(
        crop: CGRect,
        rawW: Int,
        rawH: Int,
        rotation: LiveVideoRotation,
        mirror: Bool
    ) -> CGRect {
        let rW = CGFloat(rawW), rH = CGFloat(rawH)
        // Apply mirror in oriented space (horizontal flip before rotation in old Core Image pipeline:
        // ciInput.oriented(.upMirrored) then .oriented(rot)). Let's keep source-space ROI exact:
        // For full-frame (the 99% case) and center-crops (portrait 9:16 fill or extractLandscape),
        // crops are symmetric around the center, so mapping via rotation gives exact source bounds.
        var c = crop
        if mirror {
            let orientW = (rotation == .clockwise || rotation == .counterclockwise) ? rH : rW
            c.origin.x = orientW - c.maxX
        }
        switch rotation {
        case .automatic:
            return c
        case .upsideDown:
            return CGRect(x: rW - c.maxX, y: rH - c.maxY, width: c.width, height: c.height)
        case .clockwise:
            // Oriented (x, y) comes from source (y, rH - x)
            return CGRect(x: c.minY, y: rH - c.maxX, width: c.height, height: c.width)
        case .counterclockwise:
            // Oriented (x, y) comes from source (rW - y, x)
            return CGRect(x: rW - c.maxY, y: c.minX, width: c.height, height: c.width)
        }
    }

    // MARK: - Fused Camera Supersample + Color Grade Dispatch

    /// Encodes zero-copy 4K->1080p supersampling + 4:4:4 chroma + YCbCr->RGB + orientation + 33³ tetrahedral LUT
    /// into `commandBuffer`. Writes the graded `rgba16Float` result into `outputTexture` and retains CVMetalTexture
    /// wrappers until `commandBuffer` completes.
    @discardableResult
    public func encodeCameraFrame(
        commandBuffer: MTLCommandBuffer,
        pixelBuffer: CVPixelBuffer,
        outputTexture: MTLTexture,
        scratchHorizontal: inout MTLTexture?,
        lutTexture: MTLTexture?,
        filter: LiveSupersampleFilter,
        rotation: LiveVideoRotation,
        mirror: Bool,
        orientedCrop: CGRect
    ) -> Bool {
        let rawW = CVPixelBufferGetWidth(pixelBuffer)
        let rawH = CVPixelBufferGetHeight(pixelBuffer)
        guard rawW > 0, rawH > 0 else { return false }

        let fmt = CVPixelBufferGetPixelFormatType(pixelBuffer)
        let isNV12 = (fmt == kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange ||
                      fmt == kCVPixelFormatType_420YpCbCr8BiPlanarFullRange)
        let is2vuy = (fmt == kCVPixelFormatType_422YpCbCr8 || fmt == kCVPixelFormatType_422YpCbCr8_yuvs)
        let isBGRA = (fmt == kCVPixelFormatType_32BGRA)
        guard isNV12 || is2vuy || isBGRA, isBGRA || rawW.isMultiple(of: 2) else { return false }

        let srcROI = Self.mapOrientedCropToSource(
            crop: orientedCrop, rawW: rawW, rawH: rawH, rotation: rotation, mirror: mirror
        )
        let outW = outputTexture.width
        let outH = outputTexture.height
        let rotated90 = (rotation == .clockwise || rotation == .counterclockwise)
        let dstAlongSrcX = rotated90 ? outH : outW
        let dstAlongSrcY = rotated90 ? outW : outH

        let scaleX = Float(srcROI.width) / Float(max(1, dstAlongSrcX))
        let scaleY = Float(srcROI.height) / Float(max(1, dstAlongSrcY))
        // Use 2-pass separable filter when actually downsampling (e.g. 4K -> 1080p) and filter != box
        let useTwoPass = (scaleX > 1.05 || scaleY > 1.05) && filter != .box

        let rotSteps: UInt32
        switch rotation {
        case .automatic:        rotSteps = 0
        case .clockwise:        rotSteps = 1
        case .upsideDown:       rotSteps = 2
        case .counterclockwise: rotSteps = 3
        }

        let ycbcr = LiveYCbCrParams.detect(from: pixelBuffer)
        let activeLUT = lutTexture ?? dummyLUT
        let hasLUT: UInt32 = (lutTexture != nil) ? 1 : 0
        let lutDim: UInt32 = UInt32(lutTexture?.width ?? 2)

        if isNV12 || is2vuy {
            var cvKeepA: CVMetalTexture?
            var cvKeepB: CVMetalTexture?
            let yTex: MTLTexture
            let uvTex: MTLTexture

            if isNV12 {
                guard let (cvY, tY) = acquirePlaneTexture(pixelBuffer, pixelFormat: .r8Unorm, width: rawW, height: rawH, planeIndex: 0, bytesPerPixel: 1),
                      let (cvUV, tUV) = acquirePlaneTexture(pixelBuffer, pixelFormat: .rg8Unorm, width: rawW / 2, height: rawH / 2, planeIndex: 1, bytesPerPixel: 2) else {
                    return false
                }
                cvKeepA = cvY
                cvKeepB = cvUV
                yTex = tY
                uvTex = tUV
            } else {
                // Packed 4:2:2 UYVY ('2vuy': [Cb, Y0, Cr, Y1]) or YUY2 ('yuvs': [Y0, Cb, Y1, Cr])
                guard rawW >= 2,
                      let (cvP, packedTex) = acquirePlaneTexture(pixelBuffer, pixelFormat: .rgba8Unorm, width: rawW / 2, height: rawH, planeIndex: 0, bytesPerPixel: 4),
                      let unpackedY = makeRenderTexture(width: rawW, height: rawH, pixelFormat: .r8Unorm),
                      let unpackedUV = makeRenderTexture(width: rawW / 2, height: rawH, pixelFormat: .rg8Unorm),
                      let encU = commandBuffer.makeComputeCommandEncoder() else {
                    return false
                }
                var isYUY2: UInt32 = (fmt == kCVPixelFormatType_422YpCbCr8_yuvs) ? 1 : 0
                encU.setComputePipelineState(psoUnpack2vuy)
                encU.setTexture(packedTex, index: 0)
                encU.setTexture(unpackedY, index: 1)
                encU.setTexture(unpackedUV, index: 2)
                encU.setBytes(&isYUY2, length: 4, index: 0)
                dispatch2D(encoder: encU, pipeline: psoUnpack2vuy, width: rawW / 2, height: rawH)
                encU.endEncoding()
                cvKeepA = cvP
                yTex = unpackedY
                uvTex = unpackedUV
            }

            let isExact2x = abs(scaleX - 2.0) < 0.002 && abs(scaleY - 2.0) < 0.002
            let isMildBicubic = !isExact2x && scaleX > 1.02 && scaleX <= 1.35 && scaleY > 1.02 && scaleY <= 1.35

            // Ultra-fast single-pass bilinear kernels:
            // - Exact 2:1 (4K -> 1080p): 4x4 hardware-bilinear (exact 8x8=64-tap Catmull-Rom / Mitchell)
            // - Mild scale (1.02..1.35, e.g. 4K direct portrait 1215x2160 -> 1080x1920): 3x3 hardware-bilinear bicubic
            if (isExact2x || isMildBicubic) && (filter == .catmullRom || filter == .mitchell) {
                guard let enc = commandBuffer.makeComputeCommandEncoder() else { return false }
                var vParams = FusedVerticalParams(
                    srcOriginX: Float(srcROI.minX),
                    srcOriginY: Float(srcROI.minY),
                    srcSpanX: Float(srcROI.width),
                    srcSpanY: Float(srcROI.height),
                    outWidth: UInt32(outW),
                    outHeight: UInt32(outH),
                    orientedW: UInt32(dstAlongSrcX),
                    orientedH: UInt32(dstAlongSrcY),
                    srcWidth: UInt32(rawW),
                    srcHeight: UInt32(rawH),
                    filterKind: filter.kernelIndex,
                    baseRadius: filter.baseRadius,
                    rotationSteps: rotSteps,
                    mirror: mirror ? 1 : 0,
                    matrixIndex: ycbcr.matrixIndex,
                    isFullRange: ycbcr.isFullRange,
                    hasLUT: hasLUT,
                    lutSize: lutDim,
                    isTwoPass: 0,
                    isBGRA: 0
                )
                let fastPSO = isExact2x ? psoFusedNV12Fast2x : psoFusedNV12Bicubic
                enc.setComputePipelineState(fastPSO)
                enc.setTexture(yTex, index: 0)
                enc.setTexture(uvTex, index: 1)
                enc.setTexture(activeLUT, index: 2)
                enc.setTexture(outputTexture, index: 3)
                enc.setBytes(&vParams, length: MemoryLayout<FusedVerticalParams>.stride, index: 0)
                dispatch2D(encoder: enc, pipeline: fastPSO, width: outW, height: outH)
                enc.endEncoding()
                commandBuffer.addCompletedHandler { [cvKeepA, cvKeepB] _ in
                    _ = cvKeepA
                    _ = cvKeepB
                }
                return true
            }

            let lumaInputForPass2: MTLTexture
            if useTwoPass {
                // Ensure reusable intermediate r16Float texture of size (dstAlongSrcX, rawH)
                if scratchHorizontal == nil ||
                   scratchHorizontal!.width != dstAlongSrcX ||
                   scratchHorizontal!.height != rawH ||
                   scratchHorizontal!.pixelFormat != .r16Float {
                    scratchHorizontal = makeRenderTexture(width: dstAlongSrcX, height: rawH, pixelFormat: .r16Float)
                }
                guard let tmpY = scratchHorizontal,
                      let enc1 = commandBuffer.makeComputeCommandEncoder() else { return false }
                var hParams = HorizontalPassParams(
                    srcOriginX: Float(srcROI.minX),
                    srcOriginY: 0,
                    srcSpanX: Float(srcROI.width),
                    dstWidth: UInt32(dstAlongSrcX),
                    srcWidth: UInt32(rawW),
                    srcHeight: UInt32(rawH),
                    filterKind: filter.kernelIndex,
                    baseRadius: filter.baseRadius
                )
                let hPSO = (isExact2x && filter == .lanczos3) ? psoLumaH2xLanczos : psoLumaH
                enc1.setComputePipelineState(hPSO)
                enc1.setTexture(yTex, index: 0)
                enc1.setTexture(tmpY, index: 1)
                enc1.setBytes(&hParams, length: MemoryLayout<HorizontalPassParams>.stride, index: 0)
                dispatch2D(encoder: enc1, pipeline: hPSO, width: dstAlongSrcX, height: rawH)
                enc1.endEncoding()
                lumaInputForPass2 = tmpY
            } else {
                lumaInputForPass2 = yTex
            }

            guard let enc2 = commandBuffer.makeComputeCommandEncoder() else { return false }
            var vParams = FusedVerticalParams(
                srcOriginX: Float(srcROI.minX),
                srcOriginY: Float(srcROI.minY),
                srcSpanX: Float(srcROI.width),
                srcSpanY: Float(srcROI.height),
                outWidth: UInt32(outW),
                outHeight: UInt32(outH),
                orientedW: UInt32(dstAlongSrcX),
                orientedH: UInt32(dstAlongSrcY),
                srcWidth: UInt32(rawW),
                srcHeight: UInt32(rawH),
                filterKind: filter.kernelIndex,
                baseRadius: filter.baseRadius,
                rotationSteps: rotSteps,
                mirror: mirror ? 1 : 0,
                matrixIndex: ycbcr.matrixIndex,
                isFullRange: ycbcr.isFullRange,
                hasLUT: hasLUT,
                lutSize: lutDim,
                isTwoPass: (useTwoPass ? (isExact2x && filter == .lanczos3 ? 2 : 1) : 0),
                isBGRA: 0
            )
            enc2.setComputePipelineState(psoFusedNV12)
            enc2.setTexture(lumaInputForPass2, index: 0)
            enc2.setTexture(uvTex, index: 1)
            enc2.setTexture(activeLUT, index: 2)
            enc2.setTexture(outputTexture, index: 3)
            enc2.setBytes(&vParams, length: MemoryLayout<FusedVerticalParams>.stride, index: 0)
            dispatch2D(encoder: enc2, pipeline: psoFusedNV12, width: outW, height: outH)
            enc2.endEncoding()

            // Keep CVMetalTexture wrappers alive until GPU completes
            commandBuffer.addCompletedHandler { [cvKeepA, cvKeepB] _ in
                _ = cvKeepA
                _ = cvKeepB
            }
            return true
        } else {
            // 32BGRA path (zero-copy IOSurface or CPU-backed staging)
            guard let (cvRGBA, srcTex) = acquirePlaneTexture(pixelBuffer, pixelFormat: .bgra8Unorm, width: rawW, height: rawH, planeIndex: 0, bytesPerPixel: 4) else {
                return false
            }

            let inputForPass2: MTLTexture
            if useTwoPass {
                if scratchHorizontal == nil ||
                   scratchHorizontal!.width != dstAlongSrcX ||
                   scratchHorizontal!.height != rawH ||
                   scratchHorizontal!.pixelFormat != .rgba16Float {
                    scratchHorizontal = makeRenderTexture(width: dstAlongSrcX, height: rawH, pixelFormat: .rgba16Float)
                }
                guard let tmpRGBA = scratchHorizontal,
                      let enc1 = commandBuffer.makeComputeCommandEncoder() else { return false }
                var hParams = HorizontalPassParams(
                    srcOriginX: Float(srcROI.minX),
                    srcOriginY: 0,
                    srcSpanX: Float(srcROI.width),
                    dstWidth: UInt32(dstAlongSrcX),
                    srcWidth: UInt32(rawW),
                    srcHeight: UInt32(rawH),
                    filterKind: filter.kernelIndex,
                    baseRadius: filter.baseRadius
                )
                enc1.setComputePipelineState(psoBGRAH)
                enc1.setTexture(srcTex, index: 0)
                enc1.setTexture(tmpRGBA, index: 1)
                enc1.setBytes(&hParams, length: MemoryLayout<HorizontalPassParams>.stride, index: 0)
                dispatch2D(encoder: enc1, pipeline: psoBGRAH, width: dstAlongSrcX, height: rawH)
                enc1.endEncoding()
                inputForPass2 = tmpRGBA
            } else {
                inputForPass2 = srcTex
            }

            guard let enc2 = commandBuffer.makeComputeCommandEncoder() else { return false }
            var vParams = FusedVerticalParams(
                srcOriginX: Float(srcROI.minX),
                srcOriginY: Float(srcROI.minY),
                srcSpanX: Float(srcROI.width),
                srcSpanY: Float(srcROI.height),
                outWidth: UInt32(outW),
                outHeight: UInt32(outH),
                orientedW: UInt32(dstAlongSrcX),
                orientedH: UInt32(dstAlongSrcY),
                srcWidth: UInt32(rawW),
                srcHeight: UInt32(rawH),
                filterKind: filter.kernelIndex,
                baseRadius: filter.baseRadius,
                rotationSteps: rotSteps,
                mirror: mirror ? 1 : 0,
                matrixIndex: 0,
                isFullRange: 1,
                hasLUT: hasLUT,
                lutSize: lutDim,
                isTwoPass: useTwoPass ? 1 : 0,
                isBGRA: 1
            )
            enc2.setComputePipelineState(psoFusedBGRA)
            enc2.setTexture(inputForPass2, index: 0)
            enc2.setTexture(activeLUT, index: 1)
            enc2.setTexture(outputTexture, index: 2)
            enc2.setBytes(&vParams, length: MemoryLayout<FusedVerticalParams>.stride, index: 0)
            dispatch2D(encoder: enc2, pipeline: psoFusedBGRA, width: outW, height: outH)
            enc2.endEncoding()

            commandBuffer.addCompletedHandler { _ in
                _ = cvRGBA
            }
            return true
        }
    }

    // MARK: - Compositor, Presentation & Scope Thumbnail Encoders

    public func encodeClearBlack(commandBuffer: MTLCommandBuffer, target: MTLTexture) {
        guard let enc = commandBuffer.makeComputeCommandEncoder() else { return }
        enc.setComputePipelineState(psoClearBlack)
        enc.setTexture(target, index: 0)
        dispatch2D(encoder: enc, pipeline: psoClearBlack, width: target.width, height: target.height)
        enc.endEncoding()
    }

    /// Composites `source` into `dstRect` (in top-left Metal pixel coordinates) clipped to `clipRect`.
    /// Dispatches ONLY over the clipped tile bounding box (up to 11x fewer threads for PiP inset!).
    public func encodeCompositeTile(
        commandBuffer: MTLCommandBuffer,
        source: MTLTexture,
        target: MTLTexture,
        dstRect: CGRect,
        clipRect: CGRect,
        alpha: Float = 1.0
    ) {
        let clampedMinX = max(0, Int(floor(max(clipRect.minX, dstRect.minX))))
        let clampedMinY = max(0, Int(floor(max(clipRect.minY, dstRect.minY))))
        let clampedMaxX = min(target.width, Int(ceil(min(clipRect.maxX, dstRect.maxX))))
        let clampedMaxY = min(target.height, Int(ceil(min(clipRect.maxY, dstRect.maxY))))
        let dispatchW = clampedMaxX - clampedMinX
        let dispatchH = clampedMaxY - clampedMinY
        guard dispatchW > 0, dispatchH > 0 else { return }
        guard let enc = commandBuffer.makeComputeCommandEncoder() else { return }
        var p = CompositeTileParams(
            dstOriginX: Float(dstRect.minX),
            dstOriginY: Float(dstRect.minY),
            dstWidth: Float(max(1, dstRect.width)),
            dstHeight: Float(max(1, dstRect.height)),
            clipMinX: Float(clampedMinX),
            clipMinY: Float(clampedMinY),
            clipMaxX: Float(clampedMaxX),
            clipMaxY: Float(clampedMaxY),
            outWidth: UInt32(target.width),
            outHeight: UInt32(target.height),
            alpha: alpha
        )
        enc.setComputePipelineState(psoCompositeTile)
        enc.setTexture(source, index: 0)
        enc.setTexture(target, index: 1)
        enc.setBytes(&p, length: MemoryLayout<CompositeTileParams>.stride, index: 0)
        dispatch2D(encoder: enc, pipeline: psoCompositeTile, width: dispatchW, height: dispatchH)
        enc.endEncoding()
    }

    /// Cross-dissolves `previous` -> `current` into `output`.
    public func encodeDissolve(
        commandBuffer: MTLCommandBuffer,
        previous: MTLTexture,
        current: MTLTexture,
        output: MTLTexture,
        progress: Float
    ) {
        guard let enc = commandBuffer.makeComputeCommandEncoder() else { return }
        var p = DissolveParams(
            progress: max(0, min(1, progress)),
            outWidth: UInt32(output.width),
            outHeight: UInt32(output.height)
        )
        enc.setComputePipelineState(psoDissolve)
        enc.setTexture(previous, index: 0)
        enc.setTexture(current, index: 1)
        enc.setTexture(output, index: 2)
        enc.setBytes(&p, length: MemoryLayout<DissolveParams>.stride, index: 0)
        dispatch2D(encoder: enc, pipeline: psoDissolve, width: output.width, height: output.height)
        enc.endEncoding()
    }

    /// Converts an `rgba16Float` graded texture to 8-bit BGRA (drawable or recording CVPixelBuffer)
    /// with ±0.5 LSB TPDF blue-like interleaved gradient noise dithering.
    public func encodePresentDither(
        commandBuffer: MTLCommandBuffer,
        source: MTLTexture,
        destination: MTLTexture,
        frameCounter: UInt32 = 0,
        flipY: Bool = false
    ) {
        guard let enc = commandBuffer.makeComputeCommandEncoder() else { return }
        var p = PresentDitherParams(
            dstWidth: UInt32(destination.width),
            dstHeight: UInt32(destination.height),
            frameCounter: frameCounter,
            flipY: flipY ? 1 : 0
        )
        enc.setComputePipelineState(psoPresentDither)
        enc.setTexture(source, index: 0)
        enc.setTexture(destination, index: 1)
        enc.setBytes(&p, length: MemoryLayout<PresentDitherParams>.stride, index: 0)
        dispatch2D(encoder: enc, pipeline: psoPresentDither, width: destination.width, height: destination.height)
        enc.endEncoding()
    }

    /// Downsamples a full-res graded texture to a compact 320×180 `rgba8Unorm` thumbnail for GPU-assisted scopes.
    public func encodeThumbnail(
        commandBuffer: MTLCommandBuffer,
        source: MTLTexture,
        thumbnail: MTLTexture
    ) {
        guard let enc = commandBuffer.makeComputeCommandEncoder() else { return }
        enc.setComputePipelineState(psoThumbnail)
        enc.setTexture(source, index: 0)
        enc.setTexture(thumbnail, index: 1)
        dispatch2D(encoder: enc, pipeline: psoThumbnail, width: thumbnail.width, height: thumbnail.height)
        enc.endEncoding()
    }

    private func dispatch2D(encoder: MTLComputeCommandEncoder, pipeline: MTLComputePipelineState, width: Int, height: Int) {
        let w = max(1, min(16, pipeline.threadExecutionWidth))
        let h = max(1, min(16, pipeline.maxTotalThreadsPerThreadgroup / w))
        let tg = MTLSize(width: w, height: h, depth: 1)
        let grid = MTLSize(width: width, height: height, depth: 1)
        encoder.dispatchThreads(grid, threadsPerThreadgroup: tg)
    }

    // MARK: - Embedded Metal Shading Language Source

    private static let metalShaderSource = """
    #include <metal_stdlib>
    using namespace metal;

    struct HorizontalPassParams {
        float srcOriginX;
        float srcOriginY;
        float srcSpanX;
        uint  dstWidth;
        uint  srcWidth;
        uint  srcHeight;
        uint  filterKind;
        float baseRadius;
    };

    struct FusedVerticalParams {
        float srcOriginX;
        float srcOriginY;
        float srcSpanX;
        float srcSpanY;
        uint  outWidth;
        uint  outHeight;
        uint  orientedW;
        uint  orientedH;
        uint  srcWidth;
        uint  srcHeight;
        uint  filterKind;
        float baseRadius;
        uint  rotationSteps;
        uint  mirror;
        uint  matrixIndex;
        uint  isFullRange;
        uint  hasLUT;
        uint  lutSize;
        uint  isTwoPass;
        uint  isBGRA;
    };

    struct CompositeTileParams {
        float dstOriginX;
        float dstOriginY;
        float dstWidth;
        float dstHeight;
        float clipMinX;
        float clipMinY;
        float clipMaxX;
        float clipMaxY;
        uint  outWidth;
        uint  outHeight;
        float alpha;
        uint  _pad;
    };

    struct DissolveParams {
        float progress;
        uint  outWidth;
        uint  outHeight;
        uint  _pad;
    };

    struct PresentDitherParams {
        uint dstWidth;
        uint dstHeight;
        uint frameCounter;
        uint flipY;
    };

    inline float sinc_f(float x) {
        float ax = fabs(x);
        if (ax < 1e-5f) return 1.0f;
        float px = 3.14159265358979323846f * x;
        return sin(px) / px;
    }

    inline float filterWeight(float x, uint kind) {
        float ax = fabs(x);
        if (kind == 0u) {
            // Catmull-Rom (B=0, C=0.5, a=2)
            if (ax < 1.0f) return (1.5f * ax - 2.5f) * ax * ax + 1.0f;
            if (ax < 2.0f) return ((-0.5f * ax + 2.5f) * ax - 4.0f) * ax + 2.0f;
            return 0.0f;
        } else if (kind == 1u) {
            // Mitchell-Netravali (B=1/3, C=1/3, a=2)
            if (ax < 1.0f) return ((7.0f / 6.0f) * ax - 2.0f) * ax * ax + (8.0f / 9.0f);
            if (ax < 2.0f) return (((-7.0f / 18.0f) * ax + 2.0f) * ax - (10.0f / 3.0f)) * ax + (16.0f / 9.0f);
            return 0.0f;
        } else if (kind == 2u) {
            // Lanczos-3 (a=3)
            if (ax < 3.0f) return sinc_f(ax) * sinc_f(ax * (1.0f / 3.0f));
            return 0.0f;
        } else {
            // Box (a=0.5)
            return ax < 0.5f ? 1.0f : 0.0f;
        }
    }

    inline float3 ycbcrToRGB(float y, float2 cbcr, uint matrixIndex, uint isFullRange) {
        float yp, cb, cr;
        if (isFullRange != 0u) {
            yp = y;
            cb = cbcr.x - (128.0f / 255.0f);
            cr = cbcr.y - (128.0f / 255.0f);
        } else {
            yp = (y - (16.0f / 255.0f)) * (255.0f / 219.0f);
            cb = (cbcr.x - (128.0f / 255.0f)) * (255.0f / 224.0f);
            cr = (cbcr.y - (128.0f / 255.0f)) * (255.0f / 224.0f);
        }
        float3 rgb;
        if (matrixIndex == 1u) {
            // ITU-R BT.601
            rgb.r = yp + 1.402000f * cr;
            rgb.g = yp - 0.344136f * cb - 0.714136f * cr;
            rgb.b = yp + 1.772000f * cb;
        } else if (matrixIndex == 2u) {
            // ITU-R BT.2020
            rgb.r = yp + 1.474600f * cr;
            rgb.g = yp - 0.164553f * cb - 0.571353f * cr;
            rgb.b = yp + 1.881400f * cb;
        } else {
            // ITU-R BT.709 (default HD / 4K)
            rgb.r = yp + 1.574800f * cr;
            rgb.g = yp - 0.187324f * cb - 0.468124f * cr;
            rgb.b = yp + 1.855600f * cb;
        }
        return clamp(rgb, 0.0f, 1.0f);
    }

    // Exact DaVinci-style tetrahedral interpolation on an N^3 rgba16Float 3D LUT texture.
    inline half3 sampleLUTTetrahedral(texture3d<half, access::read> lut, half3 rgb, uint n) {
        float maxIdx = float(n - 1u);
        float3 scaled = clamp(float3(rgb), 0.0f, 1.0f) * maxIdx;
        uint3 i0 = uint3(min(floor(scaled), float3(maxIdx - 1.0f)));
        uint3 i1 = i0 + uint3(1u);
        half3 f = half3(scaled - float3(i0));

        half3 c000 = lut.read(uint3(i0.x, i0.y, i0.z)).rgb;
        half3 c111 = lut.read(uint3(i1.x, i1.y, i1.z)).rgb;

        if (f.r > f.g) {
            if (f.g > f.b) {
                half3 c100 = lut.read(uint3(i1.x, i0.y, i0.z)).rgb;
                half3 c110 = lut.read(uint3(i1.x, i1.y, i0.z)).rgb;
                return c000 + f.r * (c100 - c000) + f.g * (c110 - c100) + f.b * (c111 - c110);
            } else if (f.r > f.b) {
                half3 c100 = lut.read(uint3(i1.x, i0.y, i0.z)).rgb;
                half3 c101 = lut.read(uint3(i1.x, i0.y, i1.z)).rgb;
                return c000 + f.r * (c100 - c000) + f.b * (c101 - c100) + f.g * (c111 - c101);
            } else {
                half3 c001 = lut.read(uint3(i0.x, i0.y, i1.z)).rgb;
                half3 c101 = lut.read(uint3(i1.x, i0.y, i1.z)).rgb;
                return c000 + f.b * (c001 - c000) + f.r * (c101 - c001) + f.g * (c111 - c101);
            }
        } else {
            if (f.b > f.g) {
                half3 c001 = lut.read(uint3(i0.x, i0.y, i1.z)).rgb;
                half3 c011 = lut.read(uint3(i0.x, i1.y, i1.z)).rgb;
                return c000 + f.b * (c001 - c000) + f.g * (c011 - c001) + f.r * (c111 - c011);
            } else if (f.b > f.r) {
                half3 c010 = lut.read(uint3(i0.x, i1.y, i0.z)).rgb;
                half3 c011 = lut.read(uint3(i0.x, i1.y, i1.z)).rgb;
                return c000 + f.g * (c010 - c000) + f.b * (c011 - c010) + f.r * (c111 - c011);
            } else {
                half3 c010 = lut.read(uint3(i0.x, i1.y, i0.z)).rgb;
                half3 c110 = lut.read(uint3(i1.x, i1.y, i0.z)).rgb;
                return c000 + f.g * (c010 - c000) + f.r * (c110 - c010) + f.b * (c111 - c110);
            }
        }
    }

    // Map output (ox, oy) into logical coordinates along source X/Y axes (0..orientedW, 0..orientedH)
    inline float2 mapOutToSourceAxis(uint2 gid, constant FusedVerticalParams& p) {
        float u = (float(gid.x) + 0.5f) / float(p.outWidth);
        float v = (float(gid.y) + 0.5f) / float(p.outHeight);
        if (p.mirror != 0u) {
            u = 1.0f - u;
        }
        float sx, sy;
        if (p.rotationSteps == 0u) {
            sx = u; sy = v;
        } else if (p.rotationSteps == 1u) {
            // 90° CW: output top-left comes from source bottom-left
            sx = v; sy = 1.0f - u;
        } else if (p.rotationSteps == 2u) {
            // 180°
            sx = 1.0f - u; sy = 1.0f - v;
        } else {
            // 270° CW (CCW 90°): output top-left comes from source top-right
            sx = 1.0f - v; sy = u;
        }
        return float2(sx, sy);
    }

    // Unpacks packed 4:2:2 UYVY ('2vuy': [Cb, Y0, Cr, Y1]) or YUY2 ('yuvs': [Y0, Cb, Y1, Cr]) into planar Y + CbCr
    kernel void live_unpack_2vuy(
        texture2d<half, access::read>  packed [[texture(0)]],
        texture2d<half, access::write> outY   [[texture(1)]],
        texture2d<half, access::write> outUV  [[texture(2)]],
        constant uint&                 isYUY2 [[buffer(0)]],
        uint2 gid [[thread_position_in_grid]]
    ) {
        if (gid.x >= packed.get_width() || gid.y >= packed.get_height()) return;
        half4 p = packed.read(gid);
        half y0 = (isYUY2 != 0u) ? p.r : p.g;
        half cb = (isYUY2 != 0u) ? p.g : p.r;
        half y1 = (isYUY2 != 0u) ? p.b : p.a;
        half cr = (isYUY2 != 0u) ? p.a : p.b;
        outY.write(half4(y0, 0.0h, 0.0h, 1.0h), uint2(gid.x * 2u, gid.y));
        outY.write(half4(y1, 0.0h, 0.0h, 1.0h), uint2(gid.x * 2u + 1u, gid.y));
        outUV.write(half4(cb, cr, 0.0h, 1.0h), gid);
    }

    // Fast 1-pass 4x4 hardware-bilinear 2:1 (4K->1080p) Catmull-Rom / Mitchell + 4:4:4 CbCr + Tetrahedral LUT!
    // Each hardware bilinear tap combines 2x2 source pixels => 16 taps = exact 8x8=64-tap separable filter in 1 pass.
    kernel void live_fused_nv12_2x_bilinear(
        texture2d<half, access::sample> inY    [[texture(0)]],
        texture2d<half, access::sample> inUV   [[texture(1)]],
        texture3d<half, access::read>   lut    [[texture(2)]],
        texture2d<half, access::write>  outTex [[texture(3)]],
        constant FusedVerticalParams&   p      [[buffer(0)]],
        uint2 gid [[thread_position_in_grid]]
    ) {
        if (gid.x >= p.outWidth || gid.y >= p.outHeight) return;

        constexpr sampler linearClamp(coord::normalized, address::clamp_to_edge, filter::linear);
        float2 norm = mapOutToSourceAxis(gid, p);
        float srcX = p.srcOriginX + norm.x * p.srcSpanX;
        float srcY = p.srcOriginY + norm.y * p.srcSpanY;

        // Compile-time exact paired bilinear weights & offsets for 2:1 Catmull-Rom (kind 0) and Mitchell (kind 1)
        const bool isMitchell = (p.filterKind == 1u);
        const half  wIn  = isMitchell ? half(0.51909722h) : half(0.54687500h);
        const half  wOut = isMitchell ? half(-0.01909722h) : half(-0.04687500h);
        const float oIn  = isMitchell ? 0.74665552f : 0.70714286f;
        const float oOut = isMitchell ? 2.65909091f : 2.75000000f;

        float invW = 1.0f / float(p.srcWidth);
        float invH = 1.0f / float(p.srcHeight);

        float u0 = (srcX - oOut) * invW;
        float u1 = (srcX - oIn)  * invW;
        float u2 = (srcX + oIn)  * invW;
        float u3 = (srcX + oOut) * invW;

        float v0 = (srcY - oOut) * invH;
        float v1 = (srcY - oIn)  * invH;
        float v2 = (srcY + oIn)  * invH;
        float v3 = (srcY + oOut) * invH;

        half r0 = wOut * (inY.sample(linearClamp, float2(u0, v0)).r + inY.sample(linearClamp, float2(u3, v0)).r)
                + wIn  * (inY.sample(linearClamp, float2(u1, v0)).r + inY.sample(linearClamp, float2(u2, v0)).r);
        half r1 = wOut * (inY.sample(linearClamp, float2(u0, v1)).r + inY.sample(linearClamp, float2(u3, v1)).r)
                + wIn  * (inY.sample(linearClamp, float2(u1, v1)).r + inY.sample(linearClamp, float2(u2, v1)).r);
        half r2 = wOut * (inY.sample(linearClamp, float2(u0, v2)).r + inY.sample(linearClamp, float2(u3, v2)).r)
                + wIn  * (inY.sample(linearClamp, float2(u1, v2)).r + inY.sample(linearClamp, float2(u2, v2)).r);
        half r3 = wOut * (inY.sample(linearClamp, float2(u0, v3)).r + inY.sample(linearClamp, float2(u3, v3)).r)
                + wIn  * (inY.sample(linearClamp, float2(u1, v3)).r + inY.sample(linearClamp, float2(u2, v3)).r);

        float luma = clamp(float(wOut * (r0 + r3) + wIn * (r1 + r2)), 0.0f, 1.0f);

        // 4:2:0 / 4:2:2 left-aligned (+0.25px horizontal chroma phase compensation) -> native 1080p 4:4:4
        float uvU = (srcX * 0.5f + 0.25f) / float(inUV.get_width());
        float uvV = srcY / float(p.srcHeight);
        float2 cbcr = float2(inUV.sample(linearClamp, float2(uvU, uvV)).rg);

        half3 rgb = half3(ycbcrToRGB(luma, cbcr, p.matrixIndex, p.isFullRange));
        if (p.hasLUT != 0u) {
            rgb = sampleLUTTetrahedral(lut, rgb, p.lutSize);
        }
        outTex.write(half4(clamp(rgb, half(0.0h), half(1.0h)), half(1.0h)), gid);
    }

    // Fast 1-pass 3x3 hardware-bilinear bicubic for mild downscale (e.g. 4K direct portrait 1215x2160 -> 1080x1920)
    kernel void live_fused_nv12_bicubic_1pass(
        texture2d<half, access::sample> inY    [[texture(0)]],
        texture2d<half, access::sample> inUV   [[texture(1)]],
        texture3d<half, access::read>   lut    [[texture(2)]],
        texture2d<half, access::write>  outTex [[texture(3)]],
        constant FusedVerticalParams&   p      [[buffer(0)]],
        uint2 gid [[thread_position_in_grid]]
    ) {
        if (gid.x >= p.outWidth || gid.y >= p.outHeight) return;

        constexpr sampler linearClamp(coord::normalized, address::clamp_to_edge, filter::linear);
        float2 norm = mapOutToSourceAxis(gid, p);
        float srcX = p.srcOriginX + norm.x * p.srcSpanX;
        float srcY = p.srcOriginY + norm.y * p.srcSpanY;

        float tcX = srcX - 0.5f, tcY = srcY - 0.5f;
        float fx = fract(tcX), fy = fract(tcY);
        float bx = floor(tcX) + 0.5f, by = floor(tcY) + 0.5f;
        float fx2 = fx * fx, fx3 = fx2 * fx;
        float fy2 = fy * fy, fy3 = fy2 * fy;

        float wx0, wx1, wx2, wx3, wy0, wy1, wy2, wy3;
        if (p.filterKind == 1u) {
            // Mitchell-Netravali B=1/3, C=1/3
            wx0 = (-7.0f/18.0f)*fx3 + (5.0f/6.0f)*fx2 - 0.5f*fx + (1.0f/18.0f);
            wx1 = ( 7.0f/ 6.0f)*fx3 - 2.0f*fx2 + (8.0f/9.0f);
            wx2 = (-7.0f/ 6.0f)*fx3 + 1.5f*fx2 + 0.5f*fx + (1.0f/18.0f);
            wx3 = ( 7.0f/18.0f)*fx3 - (1.0f/3.0f)*fx2;
            wy0 = (-7.0f/18.0f)*fy3 + (5.0f/6.0f)*fy2 - 0.5f*fy + (1.0f/18.0f);
            wy1 = ( 7.0f/ 6.0f)*fy3 - 2.0f*fy2 + (8.0f/9.0f);
            wy2 = (-7.0f/ 6.0f)*fy3 + 1.5f*fy2 + 0.5f*fy + (1.0f/18.0f);
            wy3 = ( 7.0f/18.0f)*fy3 - (1.0f/3.0f)*fy2;
        } else {
            // Catmull-Rom B=0, C=0.5
            wx0 = -0.5f*fx3 + fx2 - 0.5f*fx;
            wx1 =  1.5f*fx3 - 2.5f*fx2 + 1.0f;
            wx2 = -1.5f*fx3 + 2.0f*fx2 + 0.5f*fx;
            wx3 =  0.5f*fx3 - 0.5f*fx2;
            wy0 = -0.5f*fy3 + fy2 - 0.5f*fy;
            wy1 =  1.5f*fy3 - 2.5f*fy2 + 1.0f;
            wy2 = -1.5f*fy3 + 2.0f*fy2 + 0.5f*fy;
            wy3 =  0.5f*fy3 - 0.5f*fy2;
        }

        float wx12 = wx1 + wx2, wy12 = wy1 + wy2;
        float invW = 1.0f / float(p.srcWidth);
        float invH = 1.0f / float(p.srcHeight);
        float u0 = (bx - 1.0f) * invW;
        float u1 = (bx + wx2 / max(wx12, 1e-6f)) * invW;
        float u2 = (bx + 2.0f) * invW;
        float v0 = (by - 1.0f) * invH;
        float v1 = (by + wy2 / max(wy12, 1e-6f)) * invH;
        float v2 = (by + 2.0f) * invH;

        half hx0 = half(wx0), hx12 = half(wx12), hx3 = half(wx3);
        half hy0 = half(wy0), hy12 = half(wy12), hy3 = half(wy3);

        half r0 = hx0 * inY.sample(linearClamp, float2(u0, v0)).r
                + hx12 * inY.sample(linearClamp, float2(u1, v0)).r
                + hx3 * inY.sample(linearClamp, float2(u2, v0)).r;
        half r1 = hx0 * inY.sample(linearClamp, float2(u0, v1)).r
                + hx12 * inY.sample(linearClamp, float2(u1, v1)).r
                + hx3 * inY.sample(linearClamp, float2(u2, v1)).r;
        half r2 = hx0 * inY.sample(linearClamp, float2(u0, v2)).r
                + hx12 * inY.sample(linearClamp, float2(u1, v2)).r
                + hx3 * inY.sample(linearClamp, float2(u2, v2)).r;

        float luma = clamp(float(hy0 * r0 + hy12 * r1 + hy3 * r2), 0.0f, 1.0f);

        float uvU = (srcX * 0.5f + 0.25f) / float(inUV.get_width());
        float uvV = srcY / float(p.srcHeight);
        float2 cbcr = float2(inUV.sample(linearClamp, float2(uvU, uvV)).rg);

        half3 rgb = half3(ycbcrToRGB(luma, cbcr, p.matrixIndex, p.isFullRange));
        if (p.hasLUT != 0u) {
            rgb = sampleLUTTetrahedral(lut, rgb, p.lutSize);
        }
        outTex.write(half4(clamp(rgb, half(0.0h), half(1.0h)), half(1.0h)), gid);
    }

    // Fast 6-bilinear-tap 2:1 horizontal Lanczos-3 pass (replaces 12-tap sin() loop -> ~8x faster)
    kernel void live_luma_h_lanczos3_2x(
        texture2d<half, access::sample> inY  [[texture(0)]],
        texture2d<half, access::write>  outY [[texture(1)]],
        constant HorizontalPassParams&  p    [[buffer(0)]],
        uint2 gid [[thread_position_in_grid]]
    ) {
        if (gid.x >= p.dstWidth || gid.y >= p.srcHeight) return;
        constexpr sampler linearClamp(coord::normalized, address::clamp_to_edge, filter::linear);
        float center = p.srcOriginX + (float(gid.x) + 0.5f) * 2.0f;
        float invW = 1.0f / float(p.srcWidth);
        float v = (float(gid.y) + 0.5f) / float(p.srcHeight);

        const half  w0 = half( 0.58188702h); const float o0 = 0.73287070f;
        const half  w1 = half(-0.10063010h); const float o1 = 2.83779889f;
        const half  w2 = half( 0.01874308h); const float o2 = 4.69671485f;

        half val = w0 * (inY.sample(linearClamp, float2((center - o0) * invW, v)).r +
                         inY.sample(linearClamp, float2((center + o0) * invW, v)).r)
                 + w1 * (inY.sample(linearClamp, float2((center - o1) * invW, v)).r +
                         inY.sample(linearClamp, float2((center + o1) * invW, v)).r)
                 + w2 * (inY.sample(linearClamp, float2((center - o2) * invW, v)).r +
                         inY.sample(linearClamp, float2((center + o2) * invW, v)).r);
        outY.write(half4(clamp(val, half(0.0h), half(1.0h)), 0.0h, 0.0h, 1.0h), gid);
    }

    // Pass 1 (NV12): General arbitrary-scale 1D horizontal resampling of Y plane -> intermediate r16Float
    kernel void live_luma_h_filter(
        texture2d<float, access::read>  inY   [[texture(0)]],
        texture2d<float, access::write> outY  [[texture(1)]],
        constant HorizontalPassParams&  p     [[buffer(0)]],
        uint2 gid [[thread_position_in_grid]]
    ) {
        if (gid.x >= p.dstWidth || gid.y >= p.srcHeight) return;
        float scale = p.srcSpanX / float(p.dstWidth);
        float filterScale = max(1.0f, scale);
        float invScale = 1.0f / filterScale;
        float support = p.baseRadius * filterScale;
        float center = p.srcOriginX + (float(gid.x) + 0.5f) * scale;

        int iMin = max(0, int(floor(center - support)));
        int iMax = min(int(p.srcWidth) - 1, int(ceil(center + support)));

        float sum = 0.0f;
        float wSum = 0.0f;
        for (int ix = iMin; ix <= iMax; ++ix) {
            float d = ((float(ix) + 0.5f) - center) * invScale;
            float w = filterWeight(d, p.filterKind);
            if (w != 0.0f) {
                sum += inY.read(uint2(uint(ix), gid.y)).r * w;
                wSum += w;
            }
        }
        float val = (wSum > 1e-6f) ? clamp(sum / wSum, 0.0f, 1.0f) : 0.0f;
        outY.write(float4(val, 0.0f, 0.0f, 1.0f), gid);
    }

    // Pass 1 (BGRA): 1D horizontal resampling of 4K BGRA -> intermediate rgba16Float
    kernel void live_bgra_h_filter(
        texture2d<float, access::read>  inTex  [[texture(0)]],
        texture2d<float, access::write> outTex [[texture(1)]],
        constant HorizontalPassParams&  p      [[buffer(0)]],
        uint2 gid [[thread_position_in_grid]]
    ) {
        if (gid.x >= p.dstWidth || gid.y >= p.srcHeight) return;
        float scale = p.srcSpanX / float(p.dstWidth);
        float filterScale = max(1.0f, scale);
        float invScale = 1.0f / filterScale;
        float support = p.baseRadius * filterScale;
        float center = p.srcOriginX + (float(gid.x) + 0.5f) * scale;

        int iMin = max(0, int(floor(center - support)));
        int iMax = min(int(p.srcWidth) - 1, int(ceil(center + support)));

        float3 sum = float3(0.0f);
        float wSum = 0.0f;
        for (int ix = iMin; ix <= iMax; ++ix) {
            float d = ((float(ix) + 0.5f) - center) * invScale;
            float w = filterWeight(d, p.filterKind);
            if (w != 0.0f) {
                sum += inTex.read(uint2(uint(ix), gid.y)).rgb * w;
                wSum += w;
            }
        }
        float3 val = (wSum > 1e-6f) ? clamp(sum / wSum, 0.0f, 1.0f) : float3(0.0f);
        outTex.write(float4(val, 1.0f), gid);
    }

    // Pass 2 (Fused NV12): Vertical Y filter + 1:1 4:4:4 CbCr (0.25px left-sited compensation)
    // + YCbCr->RGB + Rotation/Mirror + 33^3 Tetrahedral 3D LUT -> 1080p rgba16Float
    kernel void live_fused_nv12_grade(
        texture2d<float, access::sample> inY    [[texture(0)]],
        texture2d<float, access::sample> inUV   [[texture(1)]],
        texture3d<half,  access::read>   lut    [[texture(2)]],
        texture2d<half,  access::write>  outTex [[texture(3)]],
        constant FusedVerticalParams&    p      [[buffer(0)]],
        uint2 gid [[thread_position_in_grid]]
    ) {
        if (gid.x >= p.outWidth || gid.y >= p.outHeight) return;

        constexpr sampler linearClamp(coord::normalized, address::clamp_to_edge, filter::linear);
        float2 norm = mapOutToSourceAxis(gid, p);
        float srcX = p.srcOriginX + norm.x * p.srcSpanX;
        float srcY = p.srcOriginY + norm.y * p.srcSpanY;

        float luma;
        if (p.isTwoPass == 2u) {
            // Fast 6-bilinear-tap 2:1 vertical Lanczos-3 pass (zero sin(), ~8x faster)
            float u = (floor(norm.x * float(p.orientedW)) + 0.5f) / float(p.orientedW);
            float invH = 1.0f / float(p.srcHeight);
            const float w0 =  0.58188702f; const float o0 = 0.73287070f;
            const float w1 = -0.10063010f; const float o1 = 2.83779889f;
            const float w2 =  0.01874308f; const float o2 = 4.69671485f;
            luma = clamp(
                w0 * (inY.sample(linearClamp, float2(u, (srcY - o0) * invH)).r +
                      inY.sample(linearClamp, float2(u, (srcY + o0) * invH)).r) +
                w1 * (inY.sample(linearClamp, float2(u, (srcY - o1) * invH)).r +
                      inY.sample(linearClamp, float2(u, (srcY + o1) * invH)).r) +
                w2 * (inY.sample(linearClamp, float2(u, (srcY - o2) * invH)).r +
                      inY.sample(linearClamp, float2(u, (srcY + o2) * invH)).r),
                0.0f, 1.0f
            );
        } else if (p.isTwoPass != 0u) {
            uint hx = uint(clamp(floor(norm.x * float(p.orientedW)), 0.0f, float(p.orientedW - 1u)));
            float scaleY = p.srcSpanY / float(p.orientedH);
            float filterScale = max(1.0f, scaleY);
            float invScale = 1.0f / filterScale;
            float support = p.baseRadius * filterScale;
            int jMin = max(0, int(floor(srcY - support)));
            int jMax = min(int(p.srcHeight) - 1, int(ceil(srcY + support)));
            float sum = 0.0f;
            float wSum = 0.0f;
            for (int iy = jMin; iy <= jMax; ++iy) {
                float d = ((float(iy) + 0.5f) - srcY) * invScale;
                float w = filterWeight(d, p.filterKind);
                if (w != 0.0f) {
                    sum += inY.read(uint2(hx, uint(iy))).r * w;
                    wSum += w;
                }
            }
            luma = (wSum > 1e-6f) ? clamp(sum / wSum, 0.0f, 1.0f) : 0.0f;
        } else {
            // Single-pass Box 2x2 or 1:1 passthrough (hardware bilinear averages exact 2x2 at center)
            luma = inY.sample(linearClamp, float2(srcX / float(p.srcWidth), srcY / float(p.srcHeight))).r;
        }

        // 4:2:0 / 4:2:2 left-aligned (MPEG-2 / Rec.709 / CVImageBufferChromaLocation_Left) exact chroma phase:
        // Horizontal chroma sample k sits at luma center (2k + 0.5) => +0.25 chroma pixel compensation at 2:1 center.
        float chromaW = float(inUV.get_width());
        float uvU = (srcX * 0.5f + 0.25f) / chromaW;
        float uvV = srcY / float(p.srcHeight);
        float2 cbcr = inUV.sample(linearClamp, float2(uvU, uvV)).rg;

        half3 rgb = half3(ycbcrToRGB(luma, cbcr, p.matrixIndex, p.isFullRange));
        if (p.hasLUT != 0u) {
            rgb = sampleLUTTetrahedral(lut, rgb, p.lutSize);
        }
        outTex.write(half4(clamp(rgb, half(0.0h), half(1.0h)), half(1.0h)), gid);
    }

    // Pass 2 (Fused BGRA): Vertical filter + Rotation/Mirror + 33^3 Tetrahedral 3D LUT
    kernel void live_fused_bgra_grade(
        texture2d<float, access::sample> inTex  [[texture(0)]],
        texture3d<half,  access::read>   lut    [[texture(1)]],
        texture2d<half,  access::write>  outTex [[texture(2)]],
        constant FusedVerticalParams&    p      [[buffer(0)]],
        uint2 gid [[thread_position_in_grid]]
    ) {
        if (gid.x >= p.outWidth || gid.y >= p.outHeight) return;

        constexpr sampler linearClamp(coord::normalized, address::clamp_to_edge, filter::linear);
        float2 norm = mapOutToSourceAxis(gid, p);
        float srcX = p.srcOriginX + norm.x * p.srcSpanX;
        float srcY = p.srcOriginY + norm.y * p.srcSpanY;

        float3 rgbF;
        if (p.isTwoPass != 0u) {
            uint hx = uint(clamp(floor(norm.x * float(p.orientedW)), 0.0f, float(p.orientedW - 1u)));
            float scaleY = p.srcSpanY / float(p.orientedH);
            float filterScale = max(1.0f, scaleY);
            float invScale = 1.0f / filterScale;
            float support = p.baseRadius * filterScale;
            int jMin = max(0, int(floor(srcY - support)));
            int jMax = min(int(p.srcHeight) - 1, int(ceil(srcY + support)));
            float3 sum = float3(0.0f);
            float wSum = 0.0f;
            for (int iy = jMin; iy <= jMax; ++iy) {
                float d = ((float(iy) + 0.5f) - srcY) * invScale;
                float w = filterWeight(d, p.filterKind);
                if (w != 0.0f) {
                    sum += inTex.read(uint2(hx, uint(iy))).rgb * w;
                    wSum += w;
                }
            }
            rgbF = (wSum > 1e-6f) ? clamp(sum / wSum, 0.0f, 1.0f) : float3(0.0f);
        } else {
            rgbF = inTex.sample(linearClamp, float2(srcX / float(p.srcWidth), srcY / float(p.srcHeight))).rgb;
        }

        half3 rgb = half3(rgbF);
        if (p.hasLUT != 0u) {
            rgb = sampleLUTTetrahedral(lut, rgb, p.lutSize);
        }
        outTex.write(half4(clamp(rgb, half(0.0h), half(1.0h)), half(1.0h)), gid);
    }

    kernel void live_clear_black(
        texture2d<half, access::write> outTex [[texture(0)]],
        uint2 gid [[thread_position_in_grid]]
    ) {
        if (gid.x >= outTex.get_width() || gid.y >= outTex.get_height()) return;
        outTex.write(half4(0.0h, 0.0h, 0.0h, 1.0h), gid);
    }

    kernel void live_composite_tile(
        texture2d<half, access::sample>     srcTex [[texture(0)]],
        texture2d<half, access::read_write> dstTex [[texture(1)]],
        constant CompositeTileParams&       p      [[buffer(0)]],
        uint2 tid [[thread_position_in_grid]]
    ) {
        uint2 gid = uint2(uint(p.clipMinX) + tid.x, uint(p.clipMinY) + tid.y);
        if (gid.x >= p.outWidth || gid.y >= p.outHeight) return;
        float px = float(gid.x) + 0.5f;
        float py = float(gid.y) + 0.5f;
        if (px >= p.clipMaxX || py >= p.clipMaxY) return;

        constexpr sampler linearClamp(coord::normalized, address::clamp_to_edge, filter::linear);
        float u = (px - p.dstOriginX) / p.dstWidth;
        float v = (py - p.dstOriginY) / p.dstHeight;
        half4 src = srcTex.sample(linearClamp, float2(u, v));
        if (p.alpha >= 0.999f) {
            dstTex.write(half4(src.rgb, half(1.0h)), gid);
        } else {
            half4 bg = dstTex.read(gid);
            dstTex.write(half4(mix(bg.rgb, src.rgb, half(p.alpha)), half(1.0h)), gid);
        }
    }

    kernel void live_dissolve(
        texture2d<float, access::read>  prevTex [[texture(0)]],
        texture2d<float, access::read>  currTex [[texture(1)]],
        texture2d<float, access::write> outTex  [[texture(2)]],
        constant DissolveParams&        p       [[buffer(0)]],
        uint2 gid [[thread_position_in_grid]]
    ) {
        if (gid.x >= p.outWidth || gid.y >= p.outHeight) return;
        float3 a = prevTex.read(gid).rgb;
        float3 b = currTex.read(gid).rgb;
        outTex.write(float4(mix(a, b, p.progress), 1.0f), gid);
    }

    // Interleaved Gradient Noise (high-frequency blue-like distribution, zero texture reads)
    inline float ign(float2 pos) {
        return fract(52.9829189f * fract(dot(pos, float2(0.06711056f, 0.00583715f))));
    }

    // Final 8-bit quantized output with +-0.5 LSB TPDF dithering for banding-free 1080p streaming & recording
    kernel void live_present_dither(
        texture2d<float, access::sample> srcTex [[texture(0)]],
        texture2d<float, access::write>  dstTex [[texture(1)]],
        constant PresentDitherParams&    p      [[buffer(0)]],
        uint2 gid [[thread_position_in_grid]]
    ) {
        if (gid.x >= p.dstWidth || gid.y >= p.dstHeight) return;
        constexpr sampler linearClamp(coord::normalized, address::clamp_to_edge, filter::linear);
        float u = (float(gid.x) + 0.5f) / float(p.dstWidth);
        float v = (float(gid.y) + 0.5f) / float(p.dstHeight);
        if (p.flipY != 0u) v = 1.0f - v;
        float3 rgb = srcTex.sample(linearClamp, float2(u, v)).rgb;

        // Zero-mean triangular PDF dither in [-0.5/255, +0.5/255]
        float2 seed = float2(gid) + float2(float(p.frameCounter & 63u) * 5.588238f);
        float tpdf = (ign(seed) + ign(seed + float2(17.0f, 31.0f)) - 1.0f) * (0.5f / 255.0f);
        rgb = clamp(rgb + tpdf, 0.0f, 1.0f);
        dstTex.write(float4(rgb, 1.0f), gid);
    }

    // Compact 320x180 thumbnail for low-CPU scopes, zebra, focus peaking & auto-match
    kernel void live_make_thumbnail(
        texture2d<float, access::sample> srcTex   [[texture(0)]],
        texture2d<float, access::write>  thumbTex [[texture(1)]],
        uint2 gid [[thread_position_in_grid]]
    ) {
        uint tw = thumbTex.get_width();
        uint th = thumbTex.get_height();
        if (gid.x >= tw || gid.y >= th) return;
        constexpr sampler linearClamp(coord::normalized, address::clamp_to_edge, filter::linear);
        float u = (float(gid.x) + 0.5f) / float(tw);
        float v = (float(gid.y) + 0.5f) / float(th);
        float3 rgb = srcTex.sample(linearClamp, float2(u, v)).rgb;
        thumbTex.write(float4(clamp(rgb, 0.0f, 1.0f), 1.0f), gid);
    }
    """
}
