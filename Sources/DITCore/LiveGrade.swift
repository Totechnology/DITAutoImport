import Foundation

public enum LiveTransfer: String, Codable, CaseIterable, Sendable {
    case profile = "按输入色彩空间", hlg = "Rec.2020 HLG", pq = "Rec.2020 PQ"
}

/// Scene-referred controls. Colour wheel coordinates are offsets in Intermediate.
public struct LiveGrade: Equatable, Codable, Sendable {
    public var input = ColorSpaceProfile.rec709
    public var transfer = LiveTransfer.profile
    public var exposure = 0.0, temperature = 0.0, tint = 0.0, contrast = 1.0, saturation = 1.0
    public var shadows = 0.0, highlights = 0.0, strength = 1.0
    public var lift = SIMD3<Double>.zero, gamma = SIMD3<Double>.zero, gain = SIMD3<Double>.zero
    public var curve = SIMD3<Double>.zero
    public var lutPath: String?
    public init() {}

    /// SDR code values pass through exactly by default. HLG reference white = 75%,
    /// ST 2084 normalised to 203 nit diffuse white. Avoid a second display transform.
    private func decode(_ x: Double) -> Double {
        switch transfer {
        case .profile:
            return input == .rec709 ? pow(x, 2.4) : ColorPipeline.toLinear(x, profile: input)
        case .hlg:
            let scene = x <= 0.5 ? x*x/3 : (exp((x - 0.55991073)/0.17883277) + 0.28466892)/12
            return pow(scene, 1.2) * 1000/203
        case .pq:
            let p = pow(x, 32/2523)
            return pow(max(p - 3424/4096, 0) / (2413/128 - 2392/128*p), 16384/2610) * 10000/203
        }
    }

    public func cube(look: ColorCubeData? = nil) -> ColorCubeData? {
        var technical = self
        technical.lutPath = nil
        technical.strength = 1
        let creative = look.map { ColorPipeline.blendCubeWithIdentity($0, intensity: strength) }
        if technical == LiveGrade() { return creative }
        let source = transfer == .profile ? input : .appleLog // Rec.2020 primaries only
        let toWide = ColorPipeline.liveMatrix(from: source, to: .davinciIntermediate)
        let toDisplay = ColorPipeline.liveMatrix(from: .davinciIntermediate, to: .rec709)
        let white = SIMD3(exp2(temperature * 0.4 + tint * 0.15), exp2(-tint * 0.3),
                          exp2(-temperature * 0.4 + tint * 0.15)) * exp2(exposure)
        let isScene = input.isLogSpace || transfer != .profile
        let pivot = ColorPipeline.linearToDaVinciIntermediate(0.18)
        let n = 33
        let ramps = (0..<n).map { decode(Double($0)/Double(n-1)) }
        var data = [Float]()
        data.reserveCapacity(n*n*n*4)
        for b in ramps { for g in ramps { for r in ramps {
            let linear = toWide(SIMD3(r,g,b)) * white
            var di = SIMD3(ColorPipeline.linearToDaVinciIntermediate(linear.x),
                           ColorPipeline.linearToDaVinciIntermediate(linear.y),
                           ColorPipeline.linearToDaVinciIntermediate(linear.z))
            let value = min(1, max(0, (di.x + 2*di.y + di.z)/2))
            let low = (1-value)*(1-value), high = value*value, mid = 2*value*(1-value)
            di = (di - pivot) * contrast + pivot
            di += (lift * low + gamma * mid + gain * high) * 0.06
            di += (shadows*low + highlights*high) * 0.06
            var rgb = toDisplay(SIMD3(ColorPipeline.davinciIntermediateToLinear(di.x),
                                      ColorPipeline.davinciIntermediateToLinear(di.y),
                                      ColorPipeline.davinciIntermediateToLinear(di.z)))
            let y = rgb.x*0.2126 + rgb.y*0.7152 + rgb.z*0.0722
            // Luminance shoulder and hue-preserving compression towards the neutral axis.
            let knee = isScene ? 0.60 : 1.0
            var mapped = min(1, max(0,y))
            if isScene && y > knee { mapped = knee + (1-knee)*(1-exp(-(y-knee)/(1-knee))) }
            let chroma = (rgb-y) * (saturation * (y > 0 ? mapped/y : 0))
            let headroom = (1-mapped)/max(1e-12,chroma.max())
            let footroom = mapped/max(1e-12,-chroma.min())
            rgb = mapped + chroma * min(1, headroom, footroom)
            for i in 0..<3 {
                let x = pow(max(0,rgb[i]), 1/2.4)
                let f = x*4
                let offset = curve.x*max(0,1-abs(f-1)) + curve.y*max(0,1-abs(f-2)) + curve.z*max(0,1-abs(f-3))
                data.append(Float(min(1,max(0,x + offset * 0.2))))
            }
            data.append(1)
        }}}
        let cube = ColorCubeData(dimension: n, data: data.withUnsafeBufferPointer { Data(buffer: $0) })
        return creative.map { ColorPipeline.fuseCubes(cube,$0) } ?? cube
    }
}
