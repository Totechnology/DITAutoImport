import SwiftUI
import DITCore

struct GradeControls: View {
    @Binding var grade: LiveGrade
    let pick: () -> Void
    private func row(_ label:String,_ value:Binding<Double>,_ range:ClosedRange<Double>) -> some View {
        HStack(spacing:8) {
            Text(label).frame(width:40,alignment:.leading)
            Slider(value:value,in:range).accessibilityLabel(label)
            Text(String(format:"%.2f",value.wrappedValue)).monospacedDigit().frame(width:40,alignment:.trailing)
        }
    }
    private func curvePoint(_ index:Int,_ x:CGFloat,_ size:CGSize) -> CGPoint {
        CGPoint(x:x*size.width,y:(1-x-CGFloat(grade.curve[index])*0.2)*size.height)
    }

    var body: some View {
        VStack(alignment:.leading,spacing:10) {
            Text("基础校正").font(.system(size:14,weight:.semibold))
            row("曝光",$grade.exposure,-4...4)
            row("色温",$grade.temperature,-1...1)
            row("色调",$grade.tint,-1...1)
            row("对比度",$grade.contrast,0.5...1.5)
            row("饱和度",$grade.saturation,0...2)
            row("阴影",$grade.shadows,-1...1)
            row("高光",$grade.highlights,-1...1)
            Divider()
            HStack {
                GradeWheel(label:"暗部",value:$grade.lift)
                GradeWheel(label:"中间调",value:$grade.gamma)
                GradeWheel(label:"亮部",value:$grade.gain)
            }
            Text("亮度曲线").fontWeight(.semibold)
            GeometryReader { geo in
                let size = geo.size
                ZStack {
                    Path { path in
                        path.move(to:CGPoint(x:0,y:size.height))
                        for n in 0..<3 { path.addLine(to:curvePoint(n,CGFloat(n+1)/4,size)) }
                        path.addLine(to:CGPoint(x:size.width,y:0))
                    }.stroke(LinenTheme.clay,lineWidth:1.5)
                    ForEach(0..<3,id:\.self) { n in
                        Circle().fill(LinenTheme.clay).frame(width:9,height:9)
                            .position(curvePoint(n,CGFloat(n+1)/4,size))
                    }
                }.contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance:0).onChanged { info in
                    let n = min(2,max(0,Int((info.startLocation.x/size.width*4).rounded())-1))
                    let delta = 1 - Double(n+1)/4 - Double(info.location.y/size.height)
                    grade.curve[n] = max(-1,min(1,delta*5))
                }).onTapGesture(count:2) { grade.curve = .zero }
            }.frame(height:84).background(LinenTheme.sunken,in:RoundedRectangle(cornerRadius:6))
            Divider()
            HStack {
                Button("选择 .cube") { pick() }
                if grade.lutPath != nil { Button("移除") { grade.lutPath = nil } }
            }
            if let path = grade.lutPath {
                Text(URL(fileURLWithPath:path).lastPathComponent).lineLimit(1).truncationMode(.middle)
                row("强度",$grade.strength,0...1)
            }
        }
    }
}

private struct GradeWheel: View {
    let label:String
    @Binding var value:SIMD3<Double>
    var body: some View {
        VStack(spacing:6) {
            Circle().fill(AngularGradient(colors:(0...12).map { Color(hue:Double($0)/12,saturation:0.65,brightness:0.93) },center:.center))
                .overlay(Circle().fill(RadialGradient(colors:[LinenTheme.surface,.clear],center:.center,startRadius:0,endRadius:35)))
                .frame(width:68,height:68)
                .overlay(Circle().strokeBorder(LinenTheme.ink,lineWidth:1.5).frame(width:10,height:10)
                    .offset(x:value.x*32,y:(value.y-value.z)*32/sqrt(3)))
                .gesture(DragGesture(minimumDistance:0).onChanged { drag in
                    let x = Double(drag.location.x-34), y = Double(drag.location.y-34)
                    let d = max(32,hypot(x,y))
                    value = SIMD3(x,-0.5*x + 0.8660254*y,-0.5*x - 0.8660254*y)/d
                }).onTapGesture(count:2) { value = .zero }
            Text(label).font(.system(size:11))
        }.frame(maxWidth:.infinity).help("拖动偏色，双击复位")
    }
}

/// All meter inputs are linear true-peak amplitudes. Fader positions remain
/// relative gain in dB and use a separate, deliberately quieter readout.
enum TruePeakScale {
    static func text(_ peak: Float) -> String {
        guard peak.isFinite, peak > 0 else { return "−∞ dBTP" }
        let db = 20 * log10(peak)
        if db < 0 && db > -0.05 { return "<0.0 dBTP" }
        return String(format: "%+.1f dBTP", db)
    }

    static func fraction(_ peak: Float) -> CGFloat {
        min(1, max(0, CGFloat(1 + log10(max(0.001, peak)) / 3)))
    }

    static func color(_ peak: Float) -> Color {
        peak >= 1 ? LinenTheme.rose : peak >= 0.89125 ? LinenTheme.ochre : LinenTheme.sage
    }
}

struct TruePeakValue: View {
    let peak: Float
    var label = ""
    var body: some View {
        let clipped = peak >= 1
        let prefix = label.isEmpty ? "" : label + " "
        Text(prefix + (clipped ? "爆音 " : "") + TruePeakScale.text(peak))
            .font(.system(size: 11, weight: .semibold, design: .monospaced))
            .foregroundColor(clipped ? LinenTheme.roseText : peak >= 0.89125 ? LinenTheme.ochreText : LinenTheme.ink)
            .lineLimit(1).minimumScaleFactor(0.82)
            .padding(.horizontal, 3).frame(height: 18)
            .background(clipped ? LinenTheme.roseSoft : .clear, in: RoundedRectangle(cornerRadius: 4))
            .help("True Peak · 4 倍过采样，达到 0 dBTP 时显示爆音警告并保留约 2 秒")
    }
}

struct LevelBars: View {
    @ObservedObject var display: MeterDisplay
    let track: Int?
    var phones = false
    var channel: Int?
    var compact = false

    var body: some View {
        let values = display.values
        let all = track.map { values.channels[$0] } ?? (phones ? values.phones : values.stereo)
        let peaks = channel.map { [all.indices.contains($0) ? all[$0] : 0] } ?? all
        let master = track == nil && !phones
        let peak = peaks.max() ?? 0
        if compact {
            HStack(spacing: 6) {
                if master && values.preLimiter >= 1 && peak < 1 {
                    TruePeakValue(peak: values.preLimiter, label: "限幅前").fixedSize()
                } else {
                    TruePeakValue(peak: peak, label: "主混音").fixedSize()
                }
                bars(peaks)
            }
        } else {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 3) {
                    ForEach(peaks.indices, id: \.self) { n in
                        TruePeakValue(peak: peaks[n], label: peaks.count == 1 ? "输入" : (n == 0 ? "L" : "R"))
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                bars(peaks)
                if master && values.preLimiter >= 1 {
                    TruePeakValue(peak: values.preLimiter, label: "限幅前")
                }
            }
        }
    }

    private func bars(_ peaks: [Float]) -> some View {
        VStack(spacing: 3) {
            ForEach(peaks.indices, id: \.self) { n in
                GeometryReader { geo in
                    Capsule().fill(LinenTheme.sunken)
                    Capsule().fill(TruePeakScale.color(peaks[n]))
                        .frame(width: TruePeakScale.fraction(peaks[n]) * geo.size.width)
                }.frame(height: 5)
            }
        }
    }
}
