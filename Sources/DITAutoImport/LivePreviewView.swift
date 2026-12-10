import AppKit
import AVFoundation
import QuartzCore
import SwiftUI
import DITCore

struct LivePreviewView: View {
    @ObservedObject var state: AppState
    @State private var selectedCameraID: String = ""
    @State private var showFramingGrid: Bool = false

    private var activeRunningCameraID: String? {
        if case .running(let id) = state.liveCameraStatus { return id }
        return nil
    }

    private var activeStartingCameraID: String? {
        if case .starting(let id) = state.liveCameraStatus { return id }
        return nil
    }

    private var isBusyOrRunning: Bool {
        switch state.liveCameraStatus {
        case .requestingPermission, .starting, .running:
            return true
        case .idle, .failed:
            return false
        }
    }

    private var selectedCameraName: String {
        if let found = state.liveCameraSources.first(where: { $0.id == selectedCameraID }) {
            return found.name
        }
        return state.liveCameraSources.isEmpty ? "未检测到相机 / 摄像头" : "请选择视频输入源"
    }

    var body: some View {
        VStack(spacing: 14) {
            controlHeaderCard
            monitorViewportCard
        }
        .padding(20)
        .onAppear {
            syncSelectedCamera(with: state.liveCameraSources)
        }
        .onChange(of: state.liveCameraSources) { sources in
            syncSelectedCamera(with: sources)
        }
    }

    // MARK: - Top Glazed Porcelain Control Bar

    private static let liveCSTProfiles: [ColorSpaceProfile] = [
        .rec709,
        .sonySLog3Cine,
        .sonySLog3,
        .sonySLog2,
        .djiDLogM,
        .djiDLog,
        .canonCLog3,
        .canonCLog2,
        .canonCLog,
        .fujiFLog2,
        .fujiFLog,
        .panasonicVLog,
        .appleLog,
        .arriLogC4,
        .arriLogC3,
        .redLog3G10,
        .nikonNLog,
        .bmdFilmGen5
    ]

    private var liveCSTDisplayLabel: String {
        if state.liveInputColorSpace == .rec709 {
            return "灰片转换：直出 Rec.709"
        }
        return "\(state.liveInputColorSpace.shortBadge) → Rec.709"
    }

    private var controlHeaderCard: some View {
        let cameraOptions: [BraunDropdownOption<String>] = state.liveCameraSources.isEmpty
            ? [BraunDropdownOption(value: "", title: "未发现可用相机（请开启相机 USB 串流）")]
            : state.liveCameraSources.map { src in
                let isExt = !src.name.localizedCaseInsensitiveContains("FaceTime")
                return BraunDropdownOption(
                    value: src.id,
                    title: src.name,
                    badge: isExt ? "外接相机" : "内置"
                )
            }

        let cstOptions: [BraunDropdownOption<ColorSpaceProfile>] = Self.liveCSTProfiles.map { profile in
            if profile == .rec709 {
                return BraunDropdownOption(value: profile, title: "原片直出（不挂载 CST）", badge: "Rec.709")
            }
            return BraunDropdownOption(
                value: profile,
                title: profile.displayName,
                badge: "→ 709"
            )
        }

        let badge = statusBadgeInfo
        let hasActiveCST = state.liveInputColorSpace != .rec709

        return HStack(spacing: 9) {
            HStack(spacing: 9) {
                ZStack {
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .fill(badge.bg)
                        .frame(width: 34, height: 34)
                    Image(systemName: activeRunningCameraID != nil ? "video.fill" : "video")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundColor(badge.fg)
                }

                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 7) {
                        Text("相机实时监看")
                            .font(DITFont.semibold(14))
                            .foregroundColor(LinenTheme.ink)
                        LinenChip(
                            text: badge.label,
                            fg: badge.fg,
                            bg: badge.bg,
                            dot: badge.dot
                        )
                    }
                    Text(hasActiveCST ? "已挂载 Metal 实时色彩空间还原（\(state.liveInputColorSpace.shortBadge) → Rec.709）" : "支持 USB 串流 / 采集卡灰片实时挂载 Log → Rec.709 还原")
                        .font(DITFont.regular(11))
                        .foregroundColor(hasActiveCST ? LinenTheme.clay : LinenTheme.ink2)
                        .lineLimit(1)
                }
            }

            Spacer(minLength: 6)

            // Camera Picker Dropdown
            BraunDropdown(
                displayValue: selectedCameraName,
                selection: selectedCameraID,
                options: cameraOptions,
                style: .formField,
                isDisabled: state.liveCameraSources.isEmpty,
                isSnapshotPreview: state.isSnapshotPreview,
                popoverWidth: 280
            ) { pickedID in
                guard !pickedID.isEmpty else { return }
                selectedCameraID = pickedID
                if isBusyOrRunning, activeRunningCameraID != pickedID, activeStartingCameraID != pickedID {
                    state.onStartLivePreview?(pickedID)
                }
            }
            .frame(width: 196)

            // Real-Time Log -> Rec.709 CST Picker Dropdown
            BraunDropdown(
                displayValue: liveCSTDisplayLabel,
                selection: state.liveInputColorSpace,
                options: cstOptions,
                style: .formField,
                isDisabled: false,
                isSnapshotPreview: state.isSnapshotPreview,
                popoverWidth: 310
            ) { profile in
                state.onSetLiveColorSpace?(profile)
            }
            .frame(width: 184)

            if hasActiveCST {
                // Hold-to-Compare Raw Log button (press = raw flat Log, release = live Rec.709 CST)
                HStack(spacing: 4) {
                    Image(systemName: state.liveBypassCST ? "eye.fill" : "eye")
                        .font(.system(size: 10.5, weight: .semibold))
                    Text(state.liveBypassCST ? "原灰片" : "按住灰片")
                        .font(DITFont.medium(11.5))
                        .lineLimit(1)
                }
                .foregroundColor(state.liveBypassCST ? Color.white : LinenTheme.ink)
                .padding(.horizontal, 10)
                .frame(height: 30)
                .background(state.liveBypassCST ? LinenTheme.clay : LinenTheme.surface)
                .clipShape(Capsule())
                .overlay(
                    Capsule().strokeBorder(state.liveBypassCST ? LinenTheme.clay : LinenTheme.hair, lineWidth: 1)
                )
                .contentShape(Capsule())
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { _ in
                            if !state.liveBypassCST { state.onSetLiveBypassCST?(true) }
                        }
                        .onEnded { _ in
                            state.onSetLiveBypassCST?(false)
                        }
                )
            }

            NanoButton("刷新", systemImage: "arrow.clockwise", variant: .secondary, fullWidth: false) {
                state.onRefreshLiveCameras?()
            }

            NanoButton(
                "构图线",
                systemImage: "squareshape.split.3x3",
                variant: .secondary,
                fullWidth: false,
                statusDotColor: showFramingGrid ? LinenTheme.clay : nil
            ) {
                showFramingGrid.toggle()
            }

            if isBusyOrRunning {
                if let runningID = activeRunningCameraID,
                   !selectedCameraID.isEmpty,
                   runningID != selectedCameraID {
                    NanoButton("切换画面", systemImage: "arrow.triangle.2.circlepath", variant: .primary, fullWidth: false) {
                        state.onStartLivePreview?(selectedCameraID)
                    }
                }
                NanoButton("停止", systemImage: "stop.fill", variant: .secondary, fullWidth: false) {
                    state.onStopLivePreview?()
                }
            } else {
                NanoButton(
                    "开始预览",
                    systemImage: "play.fill",
                    variant: .primary,
                    isEnabled: !selectedCameraID.isEmpty,
                    fullWidth: false
                ) {
                    guard !selectedCameraID.isEmpty else { return }
                    state.onStartLivePreview?(selectedCameraID)
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 13)
        .linenGlassCard(
            cornerRadius: 14,
            enableTilt: false,
            isSnapshotPreview: state.isSnapshotPreview
        )
    }

    // MARK: - Main Monitor Viewport Card (Zero 3D Tilt so Video Stays Undistorted)

    private var monitorViewportCard: some View {
        let hasLiveLayer = (state.livePreviewLayer != nil)

        return ZStack {
            // Neutral viewing mat when idle; clean optical dark letterbox only when active video feed is attached
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(hasLiveLayer ? LinenTheme.hex(0x18181A) : LinenTheme.mat.opacity(0.65))

            // Hardware zero-copy AVCaptureVideoPreviewLayer + Real-time Metal GPU CST overlay layer
            LiveCameraLayerView(
                previewLayer: state.livePreviewLayer,
                cstOverlayLayer: state.liveCSTLayer
            )
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .opacity(hasLiveLayer ? 1.0 : 0.0)

            // Optional 3x3 Rule-of-Thirds + Center Crosshair DIT Framing Grid
            if hasLiveLayer && showFramingGrid {
                framingGridOverlay
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .allowsHitTesting(false)
            }

            // Live Running Corner Telemetry Pill
            if hasLiveLayer, case .running(let camID) = state.liveCameraStatus {
                let liveName = state.liveCameraSources.first(where: { $0.id == camID })?.name ?? "实时输入"
                let cstMounted = state.liveInputColorSpace != .rec709 && !state.liveBypassCST
                VStack {
                    HStack {
                        LinenChip(
                            text: "LIVE · \(liveName)",
                            fg: LinenTheme.ink,
                            bg: Color.white.opacity(0.90),
                            dot: LinenTheme.sage
                        )
                        Spacer()
                        LinenChip(
                            text: cstMounted
                                ? "Metal 实时 CST · \(state.liveInputColorSpace.shortBadge) → Rec.709"
                                : (state.liveBypassCST ? "原灰片对比中 (\(state.liveInputColorSpace.shortBadge))" : "AVFoundation 原片直采"),
                            fg: cstMounted ? LinenTheme.clay : LinenTheme.ink2,
                            bg: Color.white.opacity(0.90),
                            dot: cstMounted ? LinenTheme.clay : nil
                        )
                    }
                    Spacer()
                }
                .padding(14)
                .allowsHitTesting(false)
            }

            // Non-running State Overlays (.idle, .requestingPermission, .starting, .failed)
            if !hasLiveLayer {
                placeholderOverlay
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .linenGlassCard(
            cornerRadius: 16,
            enableTilt: false,
            isSnapshotPreview: state.isSnapshotPreview
        )
    }

    @ViewBuilder
    private var placeholderOverlay: some View {
        switch state.liveCameraStatus {
        case .idle:
            if state.liveCameraSources.isEmpty {
                VStack(spacing: 12) {
                    ceramicIconCircle("video.slash", color: LinenTheme.ink2)
                    Text("尚未检测到可用的相机或 USB 视频源")
                        .font(DITFont.semibold(15))
                        .foregroundColor(LinenTheme.ink)
                    Text("若使用 Sony α6700 / FX3：请在机身菜单开启「USB 串流 (USB Streaming)」后再用 Type-C 连接 Mac；\n若使用 HDMI 采集卡，请确认采集卡已插入并输出信号。")
                        .font(DITFont.regular(12))
                        .foregroundColor(LinenTheme.ink2)
                        .multilineTextAlignment(.center)
                        .lineSpacing(3)
                        .frame(maxWidth: 520)

                    NanoButton("重新扫描相机", systemImage: "arrow.clockwise", variant: .secondary, fullWidth: false) {
                        state.onRefreshLiveCameras?()
                    }
                    .padding(.top, 4)
                }
                .padding(28)
            } else {
                VStack(spacing: 12) {
                    ceramicIconCircle("video.badge.checkmark", color: LinenTheme.clay)
                    Text("已就绪：\(selectedCameraName)")
                        .font(DITFont.semibold(15))
                        .foregroundColor(LinenTheme.ink)
                    Text("点击下方「开始预览」即可将相机实时画面接入监看窗口（切换其他页面或关闭窗口时自动释放相机）")
                        .font(DITFont.regular(12))
                        .foregroundColor(LinenTheme.ink2)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: 480)

                    NanoButton(
                        "开始预览",
                        systemImage: "play.fill",
                        variant: .primary,
                        isEnabled: !selectedCameraID.isEmpty,
                        fullWidth: false
                    ) {
                        guard !selectedCameraID.isEmpty else { return }
                        state.onStartLivePreview?(selectedCameraID)
                    }
                    .padding(.top, 4)
                }
                .padding(28)
            }

        case .requestingPermission:
            VStack(spacing: 12) {
                ceramicIconCircle("lock.shield", color: LinenTheme.ochre)
                Text("正在请求 macOS 摄像头访问权限")
                    .font(DITFont.semibold(15))
                    .foregroundColor(LinenTheme.ink)
                Text("请在系统弹出的权限提示中点击「好 / 允许」，授权后将立即开启实时画面。")
                    .font(DITFont.regular(12))
                    .foregroundColor(LinenTheme.ink2)
                    .multilineTextAlignment(.center)

                NanoButton("取消请求", systemImage: "stop.fill", variant: .secondary, fullWidth: false) {
                    state.onStopLivePreview?()
                }
                .padding(.top, 4)
            }
            .padding(28)

        case .starting(let camID):
            let name = state.liveCameraSources.first(where: { $0.id == camID })?.name ?? "所选相机"
            VStack(spacing: 12) {
                ProgressView()
                    .controlSize(.regular)
                Text("正在连接 \(name)…")
                    .font(DITFont.semibold(14.5))
                    .foregroundColor(LinenTheme.ink)
                Text("正在配置 AVFoundation 视频输入会话，请稍候")
                    .font(DITFont.regular(12))
                    .foregroundColor(LinenTheme.ink2)

                NanoButton("停止连接", systemImage: "stop.fill", variant: .secondary, fullWidth: false) {
                    state.onStopLivePreview?()
                }
                .padding(.top, 4)
            }
            .padding(28)

        case .running:
            EmptyView()

        case .failed(let message):
            let isPermError = message.contains("隐私与安全性") || message.contains("摄像头") || message.contains("限制")
            VStack(spacing: 12) {
                ceramicIconCircle("exclamationmark.triangle", color: LinenTheme.rose)
                Text("相机预览未能启动")
                    .font(DITFont.semibold(15))
                    .foregroundColor(LinenTheme.ink)
                Text(message)
                    .font(DITFont.regular(12.5))
                    .foregroundColor(LinenTheme.roseText)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 500)

                HStack(spacing: 10) {
                    if isPermError {
                        NanoButton("打开系统摄像头权限设置", systemImage: "gear", variant: .secondary, fullWidth: false) {
                            if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Camera") {
                                NSWorkspace.shared.open(url)
                            }
                        }
                    }
                    NanoButton("刷新列表", systemImage: "arrow.clockwise", variant: .secondary, fullWidth: false) {
                        state.onRefreshLiveCameras?()
                    }
                    if !selectedCameraID.isEmpty {
                        NanoButton("重试预览", systemImage: "play.fill", variant: .primary, fullWidth: false) {
                            state.onStartLivePreview?(selectedCameraID)
                        }
                    }
                }
                .padding(.top, 4)
            }
            .padding(28)
        }
    }

    private func ceramicIconCircle(_ systemName: String, color: Color) -> some View {
        ZStack {
            Circle()
                .fill(
                    LinearGradient(
                        colors: [Color.white, LinenTheme.hex(0xF3F3EF)],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )
                .frame(width: 56, height: 56)
                .overlay(Circle().strokeBorder(LinenTheme.line, lineWidth: 1))
                .shadow(color: LinenTheme.shadow.opacity(0.07), radius: 5, y: 2.5)
            Image(systemName: systemName)
                .font(.system(size: 22, weight: .medium))
                .foregroundColor(color)
        }
    }

    private var framingGridOverlay: some View {
        GeometryReader { geo in
            let w = geo.size.width
            let h = geo.size.height
            Path { p in
                p.move(to: CGPoint(x: w / 3.0, y: 0))
                p.addLine(to: CGPoint(x: w / 3.0, y: h))
                p.move(to: CGPoint(x: 2.0 * w / 3.0, y: 0))
                p.addLine(to: CGPoint(x: 2.0 * w / 3.0, y: h))

                p.move(to: CGPoint(x: 0, y: h / 3.0))
                p.addLine(to: CGPoint(x: w, y: h / 3.0))
                p.move(to: CGPoint(x: 0, y: 2.0 * h / 3.0))
                p.addLine(to: CGPoint(x: w, y: 2.0 * h / 3.0))

                // Subtle center crosshair
                p.move(to: CGPoint(x: w / 2.0 - 12, y: h / 2.0))
                p.addLine(to: CGPoint(x: w / 2.0 + 12, y: h / 2.0))
                p.move(to: CGPoint(x: w / 2.0, y: h / 2.0 - 12))
                p.addLine(to: CGPoint(x: w / 2.0, y: h / 2.0 + 12))
            }
            .stroke(Color.white.opacity(0.38), lineWidth: 1)
        }
    }

    private var statusBadgeInfo: (label: String, fg: Color, bg: Color, dot: Color) {
        switch state.liveCameraStatus {
        case .idle:
            return (
                state.liveCameraSources.isEmpty ? "待连接相机" : "待机 · \(state.liveCameraSources.count) 路信号",
                LinenTheme.ink2,
                LinenTheme.sunken,
                state.liveCameraSources.isEmpty ? LinenTheme.ink3 : LinenTheme.sage
            )
        case .requestingPermission:
            return ("等待权限授权", LinenTheme.ochreText, LinenTheme.ochreSoft, LinenTheme.ochre)
        case .starting:
            return ("正在接入…", LinenTheme.clay, LinenTheme.claySoft, LinenTheme.clay)
        case .running:
            return ("实时监看中", LinenTheme.sageText, LinenTheme.sageSoft, LinenTheme.sage)
        case .failed:
            return ("连接异常", LinenTheme.roseText, LinenTheme.roseSoft, LinenTheme.rose)
        }
    }

    private func syncSelectedCamera(with sources: [LiveCameraSource]) {
        if case .running(let runningID) = state.liveCameraStatus,
           sources.contains(where: { $0.id == runningID }) {
            selectedCameraID = runningID
            return
        }
        if !selectedCameraID.isEmpty, sources.contains(where: { $0.id == selectedCameraID }) {
            return
        }
        // Prefer an external USB camera (e.g. Sony α6700) over built-in FaceTime camera by default
        if let external = sources.first(where: { !$0.name.localizedCaseInsensitiveContains("FaceTime") }) {
            selectedCameraID = external.id
        } else {
            selectedCameraID = sources.first?.id ?? ""
        }
    }
}

// MARK: - Zero-Copy AVFoundation Preview Layer Host

struct LiveCameraLayerView: NSViewRepresentable {
    let previewLayer: AVCaptureVideoPreviewLayer?
    let cstOverlayLayer: CALayer?

    func makeNSView(context: Context) -> LiveCameraLayerHost {
        let view = LiveCameraLayerHost(frame: .zero)
        view.wantsLayer = true
        return view
    }

    func updateNSView(_ view: LiveCameraLayerHost, context: Context) {
        view.attach(previewLayer: previewLayer, cstLayer: cstOverlayLayer)
    }

    static func dismantleNSView(_ view: LiveCameraLayerHost, coordinator: ()) {
        view.attach(previewLayer: nil, cstLayer: nil)
    }
}

final class LiveCameraLayerHost: NSView {
    private var previewLayer: AVCaptureVideoPreviewLayer?
    private var cstLayer: CALayer?

    func attach(previewLayer newPreview: AVCaptureVideoPreviewLayer?, cstLayer newCST: CALayer?) {
        if previewLayer !== newPreview {
            if previewLayer?.superlayer === layer {
                previewLayer?.removeFromSuperlayer()
            }
            previewLayer = newPreview
            if let newPreview {
                layer?.addSublayer(newPreview)
            }
        }
        if cstLayer !== newCST {
            if cstLayer?.superlayer === layer {
                cstLayer?.removeFromSuperlayer()
            }
            cstLayer = newCST
            if let newCST {
                layer?.addSublayer(newCST)
            }
        } else if let cstLayer, cstLayer.superlayer === layer {
            // Ensure CST overlay stays layered above raw previewLayer
            layer?.addSublayer(cstLayer)
        }
        needsLayout = true
    }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        previewLayer?.frame = bounds
        cstLayer?.frame = bounds
        CATransaction.commit()
    }
}
