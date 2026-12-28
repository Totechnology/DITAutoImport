import CoreImage
import CoreGraphics
import Foundation

public enum LiveLayout: String, CaseIterable, Codable, Sendable {
    case single = "单机位", inset = "画中画", mosaic = "多画面"
}

public struct LiveScene: Equatable, Codable, Sendable {
    public var primary = 0, inset = 1
    public var layout = LiveLayout.single
    public var vertical = false
    // Kept solely for decoding presets saved by v3.0-v3.3; v3.4 locks program output to 1080p30.
    public var ultraHD: Bool?
    public var is4K: Bool {
        get { false }
        set { ultraHD = false }
    }
    public var fillVertical = false
    public var fade = false
    public init() {}
    public var geometry: LiveVideoGeometry {
        let size: LiveVideoGeometry = .landscape16x9
        return vertical ? LiveVideoGeometry(pixelWidth:size.pixelHeight,pixelHeight:size.pixelWidth) : size
    }

    /// Destination rectangles in Core Image coordinates. Only an explicit vertical
    /// fill can crop a source. Landscape never passes through a portrait surface.
    public func tiles(_ available: [Int]) -> [(Int,CGRect)] {
        let w = CGFloat(geometry.pixelWidth), h = CGFloat(geometry.pixelHeight)
        let bounds = CGRect(x:0,y:0,width:w,height:h)
        let margin:CGFloat = is4K ? 72 : 36
        guard let first = available.first else { return [] }
        let main = available.contains(primary) ? primary : first
        switch layout {
        case .single: return [(main,bounds)]
        case .inset:
            let others = available.filter { $0 != main }
            guard let alt = others.first else { return [(main,bounds)] }
            let target = others.contains(inset) ? inset : alt
            let width = w*(vertical ? 0.46 : 0.30)
            return [(main,bounds),(target,CGRect(x:w-width-margin,y:margin,width:width,height:width*9/16))]
        case .mosaic:
            let count = min(4,available.count)
            if count == 1 { return [(main,bounds)] }
            if vertical {
                let height = min(w*9/16,h/CGFloat(count))
                return available.prefix(count).enumerated().map { index,id in
                    (id, CGRect(x:0, y:h/2 + (CGFloat(count)/2-CGFloat(index)-1)*height,width:w,height:height))
                }
            }
            return available.prefix(count).enumerated().map { index,id in
                let x = count == 3 && index == 2 ? w/4 : CGFloat(index%2)*w/2
                let y: CGFloat = count == 2 ? h/4 : (index < 2 ? h/2 : 0)
                return (id,CGRect(x:x,y:y,width:w/2,height:h/2))
            }
        }
    }

    public func render(_ frames: [Int:CGImage], previous: CGImage? = nil, progress: Double = 1) -> CGImage? {
        let targets = tiles(frames.keys.sorted())
        guard !targets.isEmpty else { return nil }
        let size = geometry
        if targets.count == 1, let image = frames[targets[0].0],
           image.width == size.pixelWidth, image.height == size.pixelHeight, progress >= 1 { return image }
        let bounds = CGRect(x:0,y:0,width:size.pixelWidth,height:size.pixelHeight)
        let background = CIImage(color: .black).cropped(to:bounds)
        var composite = background
        for (index,(slot,rect)) in targets.enumerated() {
            guard let cg = frames[slot] else { continue }
            let image = CIImage(cgImage:cg,options:[.colorSpace:NSNull()])
            let src = LiveVideoGeometry(pixelWidth:cg.width,pixelHeight:cg.height)
            let crop = vertical && fillVertical && layout != .mosaic && index == 0
            let dst = src.pictureRect(in:rect.size,fill:crop).offsetBy(dx:rect.minX,dy:rect.minY)
            let transform = CGAffineTransform(a:dst.width/image.extent.width,b:0,c:0,d:dst.height/image.extent.height,
                                              tx:dst.minX,ty:dst.minY)
            let tile = image.clampedToExtent().transformed(by:transform).cropped(to:rect.intersection(dst))
            composite = tile.composited(over:composite)
        }
        if let previous, progress < 1, previous.width == size.pixelWidth, previous.height == size.pixelHeight {
            let old = CIImage(cgImage:previous,options:[.colorSpace:NSNull()])
            composite = old.applyingFilter("CIDissolveTransition",parameters:[
                kCIInputTargetImageKey:composite,kCIInputTimeKey:max(0,progress)
            ]).cropped(to:bounds)
        }
        return HardwareAccelerator.shared.metalCIContext.createCGImage(composite,from:bounds,format:.RGBA8,
            colorSpace:CGColorSpace(name:CGColorSpace.itur_709))
    }
}

public enum LiveAssist: String, CaseIterable, Sendable {
    case none = "关闭", zebra = "斑马纹", focus = "峰值对焦"
}

/// Low-frequency display aids derived from the graded frame. These are never
/// stored in any camera, program, stream or recording surface.
public struct LiveScopes: @unchecked Sendable {
    public let wave: CGImage?
    public let vector: CGImage?
    public let overlay: CGImage?
    public let average: SIMD3<Double>
    public init?(_ frame: CGImage, assist: LiveAssist = .none) {
        let w = 320, h = 180
        // Measure source code values, independent of the current monitor ICC profile.
        let rgb = frame.colorSpace.flatMap { $0.model == .rgb ? $0 : nil } ?? CGColorSpaceCreateDeviceRGB()
        guard let image = CGContext(data:nil,width:w,height:h,bitsPerComponent:8,bytesPerRow:w*4,
                                    space:rgb,bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue),
              let data = image.data?.assumingMemoryBound(to:UInt8.self) else { return nil }
        image.interpolationQuality = .low
        image.draw(frame,in:CGRect(x:0,y:0,width:w,height:h))
        self.init(rgbaBytes: data, bytesPerRow: w * 4, width: w, height: h, assist: assist, colorSpace: rgb)
    }

    /// Zero-4K-readback scopes initializer fed directly from the GPU's 320×180 `rgba8Unorm` thumbnail (~230 KB).
    public init?(
        rgbaBytes data: UnsafePointer<UInt8>,
        bytesPerRow: Int,
        width w: Int = 320,
        height h: Int = 180,
        assist: LiveAssist = .none,
        colorSpace: CGColorSpace? = nil
    ) {
        let side = 128
        let rgb = colorSpace ?? CGColorSpace(name: CGColorSpace.itur_709) ?? CGColorSpaceCreateDeviceRGB()
        func context(_ width: Int,_ height: Int) -> CGContext? {
            CGContext(data:nil,width:width,height:height,bitsPerComponent:8,bytesPerRow:width*4,
                      space:rgb,bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue)
        }
        guard let map = context(w,h), let a = context(w,side), let b = context(side,side),
              let lines = map.data?.assumingMemoryBound(to:UInt8.self),
              let waveform = a.data?.assumingMemoryBound(to:UInt8.self),
              let uv = b.data?.assumingMemoryBound(to:UInt8.self) else { return nil }
        var sum = SIMD3<Double>.zero
        func point(_ target: UnsafeMutablePointer<UInt8>, _ at: Int) {
            let i = at*4
            let opacity = UInt8(min(255,Int(target[i+3])+48))
            target[i] = opacity/4
            target[i+1] = opacity/2
            target[i+2] = opacity/2
            target[i+3] = opacity
        }
        for y in 0..<h {
            var last = 0
            let rowOff = y * bytesPerRow
            for x in 0..<w {
                let srcI = rowOff + x * 4
                let dstI = 4 * (y * w + x)
                let r = Int(data[srcI]), g = Int(data[srcI+1]), bl = Int(data[srcI+2])
                let l = (54*r+183*g+19*bl)>>8
                sum += SIMD3(Double(r),Double(g),Double(bl))
                point(waveform,(127-l/2)*w+x)
                let u = min(127,max(0,64+(bl-l)*64/237)), v = min(127,max(0,64-(r-l)*64/201))
                point(uv,v*side+u)
                if (assist == .zebra && l >= 242 && ((x+y)%8)<4) || (assist == .focus && x>0 && abs(l-last)>40) {
                    lines[dstI] = 230
                    lines[dstI+1] = assist == .zebra ? 195 : 54
                    lines[dstI+2] = 30
                    lines[dstI+3] = 230
                }
                last = l
            }
        }
        average = sum / Double(255*w*h)
        wave = a.makeImage()
        vector = b.makeImage()
        overlay = assist == .none ? nil : map.makeImage()
    }

    public func matching(_ reference: LiveScopes, grade: LiveGrade) -> LiveGrade {
        var g = grade
        func delta(_ a:Double,_ b:Double) -> Double { log2(max(0.02,b)/max(0.02,a)) }
        let r = delta(average.x,reference.average.x), green = delta(average.y,reference.average.y)
        let blue = delta(average.z,reference.average.z)
        g.exposure = max(-4,min(4,g.exposure+min(1.5,max(-1.5,(r+2*green+blue)*0.6))))
        g.temperature = max(-1,min(1,g.temperature+(r-blue)*2))
        g.tint = max(-1,min(1,g.tint+(r+blue-2*green)))
        return g
    }
}
