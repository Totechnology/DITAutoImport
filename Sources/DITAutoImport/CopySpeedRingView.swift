import SwiftUI
import DITCore

/// Braun Precision Circular Copy Progress Gauge with live MB/s speed readout.
/// - Single-copy: full 360° arc converging onto the bottom 6 o'clock finish dot.
/// - Dual/Multi-copy: Left half-circle = Copy A (Braun Sunset Orange), Right half-circle = Copy B (Precision Teal),
///   both converging onto the bottom 6 o'clock green finish dot.
struct CopySpeedRingView: View {
    let stage: JobStatus
    let isRunning: Bool
    let destCount: Int
    let perDestProgress: [Double]
    let perDestSpeedMBps: [Double]
    let totalSpeedMBps: Double
    let hashAlgorithm: HashAlgorithm
    let retryCount: Int
    let copiedCount: Int
    let totalFiles: Int
    let verifiedCount: Int

    private let ringSize: CGFloat = 94
    private let lineWidth: CGFloat = 8.5

    private var isDualOrMulti: Bool { destCount >= 2 }

    private var progressA: Double {
        if stage == .done { return 1.0 }
        return min(1.0, max(0.0, perDestProgress.first ?? 0.0))
    }

    private var progressB: Double {
        if stage == .done { return 1.0 }
        guard perDestProgress.count >= 2 else { return progressA }
        if perDestProgress.count == 2 {
            return min(1.0, max(0.0, perDestProgress[1]))
        }
        let extras = Array(perDestProgress.dropFirst())
        return min(1.0, max(0.0, extras.reduce(0.0, +) / Double(extras.count)))
    }

    private var combinedProgress: Double {
        if stage == .done { return 1.0 }
        return isDualOrMulti ? (progressA + progressB) * 0.5 : progressA
    }

    private var speedA: Double { perDestSpeedMBps.first ?? totalSpeedMBps }
    private var speedB: Double { perDestSpeedMBps.count >= 2 ? perDestSpeedMBps[1] : 0 }

    private var reachedFinishDot: Bool {
        stage == .done || (isDualOrMulti ? (progressA >= 0.999 && progressB >= 0.999) : progressA >= 0.999)
    }

    var body: some View {
        HStack(spacing: 14) {
            gaugeCircle
            speedMetricsColumn
        }
        .padding(.vertical, 2)
    }

    private var gaugeCircle: some View {
        ZStack {
            // Base recessed circular track (#ECEAE5)
            Circle()
                .stroke(LinenTheme.sunken, lineWidth: lineWidth)

            if isDualOrMulti {
                SplitArcShape(
                    startDegrees: -90,
                    endDegrees: -90 - 180 * progressA,
                    clockwise: true
                )
                .stroke(
                    stage == .done ? LinenTheme.sage : LinenTheme.clay,
                    style: StrokeStyle(lineWidth: lineWidth, lineCap: .round)
                )
                .animation(.easeOut(duration: 0.2), value: progressA)

                SplitArcShape(
                    startDegrees: -90,
                    endDegrees: -90 + 180 * progressB,
                    clockwise: false
                )
                .stroke(
                    stage == .done ? LinenTheme.sage : LinenTheme.slate,
                    style: StrokeStyle(lineWidth: lineWidth, lineCap: .round)
                )
                .animation(.easeOut(duration: 0.2), value: progressB)

                Rectangle()
                    .fill(LinenTheme.surface)
                    .frame(width: 2.5, height: lineWidth + 2)
                    .offset(y: -(ringSize / 2))
            } else {
                SplitArcShape(
                    startDegrees: 90,
                    endDegrees: 90 + 360 * progressA,
                    clockwise: false
                )
                .stroke(
                    stage == .done ? LinenTheme.sage : LinenTheme.clay,
                    style: StrokeStyle(lineWidth: lineWidth, lineCap: .round)
                )
                .animation(.easeOut(duration: 0.2), value: progressA)
            }

            VStack(spacing: 1) {
                Text(String(format: "%.0f%%", combinedProgress * 100))
                    .font(DITFont.num(19, weight: .bold))
                    .foregroundColor(stage == .done ? LinenTheme.sageText : LinenTheme.ink)
                Text(centerSubLabel)
                    .font(DITFont.medium(9.5))
                    .foregroundColor(LinenTheme.ink2)
            }

            ZStack {
                Circle()
                    .fill(LinenTheme.surface)
                    .frame(width: 14, height: 14)
                Circle()
                    .fill(reachedFinishDot ? LinenTheme.sage : (isRunning ? LinenTheme.clay : LinenTheme.ink3))
                    .frame(width: 9, height: 9)
                    .shadow(color: reachedFinishDot ? LinenTheme.sage.opacity(0.55) : Color.clear, radius: 4)
            }
            .offset(y: ringSize / 2)
        }
        .frame(width: ringSize, height: ringSize)
        .padding(.vertical, 5)
        .padding(.leading, 4)
    }

    private var centerSubLabel: String {
        switch stage {
        case .done: return "已到终点"
        case .verifying: return "\(hashAlgorithm.shortName)校验"
        case .generating: return "合成实况"
        case .copying: return isDualOrMulti ? (destCount == 2 ? "左A · 右B" : "\(destCount)盘同步") : "单盘拷贝"
        case .failed: return "异常"
        case .interrupted: return "已中断"
        default: return isDualOrMulti ? "双拷就绪" : "就绪"
        }
    }

    private var speedMetricsColumn: some View {
        VStack(alignment: .leading, spacing: 6) {
            if isDualOrMulti {
                speedRow(
                    dotColor: LinenTheme.clay,
                    label: "左 · 拷贝 A",
                    speedMBps: speedA,
                    percent: progressA
                )
                speedRow(
                    dotColor: LinenTheme.slate,
                    label: destCount == 2 ? "右 · 拷贝 B" : "右 · 备盘×\(destCount - 1)",
                    speedMBps: speedB,
                    percent: progressB
                )
            } else {
                VStack(alignment: .leading, spacing: 2) {
                    Text("实时写入速率")
                        .font(DITFont.medium(10.5))
                        .foregroundColor(LinenTheme.ink2)
                    HStack(alignment: .firstTextBaseline, spacing: 4) {
                        Text(formatSpeedNumber(speedA))
                            .font(DITFont.num(22, weight: .bold))
                            .foregroundColor(LinenTheme.ink)
                        Text("MB/s")
                            .font(DITFont.semibold(11))
                            .foregroundColor(LinenTheme.clay)
                    }
                }
            }

            HStack(spacing: 6) {
                HStack(spacing: 4) {
                    Circle()
                        .fill(stage == .done ? LinenTheme.sage : LinenTheme.clay)
                        .frame(width: 5.5, height: 5.5)
                    Text("\(hashAlgorithm.shortName) 校验")
                        .font(DITFont.semibold(10))
                        .foregroundColor(LinenTheme.ink)
                }
                .padding(.horizontal, 7)
                .padding(.vertical, 3)
                .background(LinenTheme.sunken)
                .clipShape(Capsule())

                if retryCount > 0 {
                    Text("自动重拷 \(retryCount)")
                        .font(DITFont.semibold(10))
                        .foregroundColor(LinenTheme.clay)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(LinenTheme.claySoft)
                        .clipShape(Capsule())
                } else if totalFiles > 0 {
                    Text("\(copiedCount)/\(totalFiles) 文件")
                        .font(DITFont.num(10, weight: .medium))
                        .foregroundColor(LinenTheme.ink2)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func speedRow(dotColor: Color, label: String, speedMBps: Double, percent: Double) -> some View {
        HStack(spacing: 6) {
            Circle()
                .fill(dotColor)
                .frame(width: 7, height: 7)
            Text(label)
                .font(DITFont.medium(11))
                .foregroundColor(LinenTheme.ink2)
                .frame(width: 64, alignment: .leading)
            Text(formatSpeed(speedMBps))
                .font(DITFont.num(12, weight: .semibold))
                .foregroundColor(LinenTheme.ink)
            Spacer(minLength: 4)
            Text(String(format: "%.0f%%", percent * 100))
                .font(DITFont.num(11, weight: .semibold))
                .foregroundColor(dotColor)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4.5)
        .background(LinenTheme.sunken.opacity(0.85))
        .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
    }

    private func formatSpeedNumber(_ mbps: Double) -> String {
        if mbps <= 0.05 { return "0.0" }
        if mbps >= 100 { return String(format: "%.0f", mbps) }
        return String(format: "%.1f", mbps)
    }

    private func formatSpeed(_ mbps: Double) -> String {
        "\(formatSpeedNumber(mbps)) MB/s"
    }
}

private struct SplitArcShape: Shape {
    var startDegrees: Double
    var endDegrees: Double
    var clockwise: Bool

    var animatableData: Double {
        get { endDegrees }
        set { endDegrees = newValue }
    }

    func path(in rect: CGRect) -> Path {
        var path = Path()
        guard abs(endDegrees - startDegrees) > 0.1 else { return path }
        let center = CGPoint(x: rect.midX, y: rect.midY)
        let radius = min(rect.width, rect.height) * 0.5
        path.addArc(
            center: center,
            radius: radius,
            startAngle: .degrees(startDegrees),
            endAngle: .degrees(endDegrees),
            clockwise: clockwise
        )
        return path
    }
}
