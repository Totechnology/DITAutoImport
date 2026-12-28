import SwiftUI
import Combine
import AppKit
import DITCore

private struct ProductShowcaseItem: Identifiable {
    let id: String
    let assetKey: String
    let title: String
    let badge: String
    let detail: String
}

private let showcaseProducts: [ProductShowcaseItem] = [
    ProductShowcaseItem(id: "pocket4", assetKey: "pocket4", title: "DJI Pocket 4", badge: "DJI · POCKET", detail: "支持 3.04s 实况自动生成 HEIC+MOV · D-Log"),
    ProductShowcaseItem(id: "sony", assetKey: "sony", title: "Sony Alpha / FX", badge: "SONY · ILCE/FX", detail: "自动识别 A6700 / FX3 / A7S3 · S-Log3 + RAW"),
    ProductShowcaseItem(id: "canon", assetKey: "canon", title: "Canon EOS R", badge: "CANON · EOS R", detail: "识别 DCIM / XF-AVC 目录 · CR3 + C-Log3"),
    ProductShowcaseItem(id: "fujifilm", assetKey: "fujifilm", title: "Fujifilm X / GFX", badge: "FUJI · X/GFX", detail: "识别 RAF / MOV 素材 · F-Log2 自动分类"),
    ProductShowcaseItem(id: "panasonic", assetKey: "panasonic", title: "Panasonic Lumix", badge: "LUMIX · GH/S", detail: "识别 RW2 / PANA_GRP 目录 · V-Log"),
    ProductShowcaseItem(id: "dji_drone", assetKey: "dji_drone", title: "DJI Mavic / Mini", badge: "DJI · DRONE", detail: "识别 100MEDIA 航拍卡 · DNG + D-Log + SRT")
]

struct MainWindowView: View {
    @ObservedObject var state: AppState
    @StateObject private var dropdownManager = BraunDropdownManager()

    var body: some View {
        ZStack {
            AmbientLinenBackground(isSnapshotPreview: state.isSnapshotPreview)

            VStack(spacing: 0) {
                topBrandHeader

                Rectangle()
                    .fill(LinenTheme.line)
                    .frame(height: 1)

                HStack(spacing: 0) {
                    leftNavigationRail

                    Rectangle()
                        .fill(LinenTheme.line)
                        .frame(width: 1)

                    VStack(spacing: 0) {
                        if !state.isLivePreviewSelected && !state.isSettingsSelected && state.activeTab == .ditImport {
                            utilityToolbar
                            Rectangle()
                                .fill(LinenTheme.line.opacity(0.65))
                                .frame(height: 1)
                        }

                        if let banner = state.bannerNotice {
                            bannerBar(banner)
                                .padding(.horizontal, 20)
                                .padding(.top, 8)
                        }

                        if state.isSettingsSelected {
                            SettingsView(state: state)
                        } else if state.isLivePreviewSelected {
                            LivePreviewView(state: state)
                        } else {
                            switch state.activeTab {
                            case .ditImport:
                                ditImportContent
                            case .transcode:
                                TranscodeView(state: state)
                            case .lutStudio:
                                LUTStudioView(state: state)
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
        }
        .braunDropdownHost(manager: dropdownManager)
        .frame(minWidth: 1140, minHeight: 720)
        .preferredColorScheme(.light)
        .sheet(item: $state.renamingScan) { scan in
            RenameDeviceSheet(scan: scan, state: state)
        }
        .sheet(isPresented: $state.showImportModeSheet) {
            ImportVideoModeSheet(state: state)
        }
        .sheet(isPresented: $state.showReportSheet) {
            ReportExportSheet(state: state)
        }
        .onChange(of: state.activeTab) { _ in
            dropdownManager.dismiss()
        }
        .onChange(of: state.isLivePreviewSelected) { _ in
            dropdownManager.dismiss()
        }
        .onChange(of: state.isSettingsSelected) { _ in
            dropdownManager.dismiss()
        }
    }

    // MARK: - Top Brand Header (Clean: Left Status + Centered AppIcon + Right Calligraphic Title)

    private var topBrandHeader: some View {
        let isConnected = !state.recognizedScans.isEmpty
        let (statusTitle, linkColor): (String, Color) = {
            if state.isSettingsSelected {
                return ("系统设置 · 全局偏好", LinenTheme.clay)
            }
            if state.isLivePreviewSelected {
                switch state.liveCameraStatus {
                case .running:
                    let size = state.liveVideoGeometry
                    let monitor = size.isPortrait ? "竖屏监看" : "监看中"
                    let status = state.isLiveOutputWindowOpen ? "纯净输出已开启" : "\(size.pixelWidth) × \(size.pixelHeight)"
                    return ("\(monitor) · \(status)", LinenTheme.sage)
                case .starting:
                    return ("正在连接相机…", LinenTheme.clay)
                case .requestingPermission:
                    return ("等待摄像头授权", LinenTheme.ochre)
                case .failed:
                    return ("相机连接异常", LinenTheme.rose)
                case .idle:
                    return (
                        state.liveCameraSources.isEmpty ? "未检测到相机" : "可用视频源 · \(state.liveCameraSources.count) 路",
                        state.liveCameraSources.isEmpty ? LinenTheme.ink3 : LinenTheme.sage
                    )
                }
            }
            if !isConnected { return ("待机 · 未连卡", LinenTheme.rose) }
            return ("已接入 \(state.recognizedScans.count) 台设备", state.isJobRunning ? LinenTheme.clay : LinenTheme.sage)
        }()
        let hwBadge = HardwareAccelerator.shared.capabilities.shortBadge

        return ZStack {
            if !state.isSnapshotPreview {
                WindowDragHandleView()
            }

            HStack(spacing: 0) {
                if state.isSnapshotPreview {
                    HStack(spacing: 8) {
                        Circle().fill(LinenTheme.hex(0xFF5F56)).frame(width: 12, height: 12)
                        Circle().fill(LinenTheme.hex(0xFFBD2E)).frame(width: 12, height: 12)
                        Circle().fill(LinenTheme.hex(0x27C93F)).frame(width: 12, height: 12)
                    }
                    .padding(.trailing, 14)
                } else {
                    Color.clear.frame(width: 68, height: 14)
                }

                HStack(spacing: 10) {
                    HStack(spacing: 2.5) {
                        RoundedRectangle(cornerRadius: 1).fill(LinenTheme.clay).frame(width: 2.5, height: 14)
                        RoundedRectangle(cornerRadius: 1).fill(LinenTheme.ink.opacity(0.45)).frame(width: 2.5, height: 10)
                        RoundedRectangle(cornerRadius: 1).fill(LinenTheme.ink.opacity(0.22)).frame(width: 2.5, height: 14)
                    }

                    VStack(alignment: .leading, spacing: 1) {
                        Text("BRAUN · PRECISION DIT")
                            .font(DITFont.bold(10))
                            .tracking(0.8)
                            .foregroundColor(LinenTheme.ink)
                        Text(hwBadge)
                            .font(DITFont.medium(9.5))
                            .foregroundColor(LinenTheme.clay)
                    }

                    HStack(spacing: 5) {
                        Circle()
                            .fill(linkColor)
                            .frame(width: 6.5, height: 6.5)
                        Text(statusTitle)
                            .font(DITFont.medium(10.5))
                            .foregroundColor((isConnected || state.isLivePreviewSelected || state.isSettingsSelected) ? LinenTheme.ink : LinenTheme.ink2)
                            .lineLimit(1)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4.5)
                    .background(LinenTheme.surface)
                    .clipShape(Capsule())
                    .overlay(Capsule().strokeBorder(LinenTheme.line, lineWidth: 1))
                }
                .allowsHitTesting(false)

                Spacer()

                HStack(spacing: 7) {
                    Text("DIT Auto Import")
                        .font(.custom("Snell Roundhand", size: 25).weight(.bold))
                        .foregroundColor(LinenTheme.ink)
                        .padding(.vertical, 2)
                    Circle()
                        .fill(LinenTheme.clay)
                        .frame(width: 5.5, height: 5.5)
                        .offset(y: 4)
                }
                .allowsHitTesting(false)
            }
            .padding(.horizontal, 18)

            if let appImg = DITAssets.image(named: "app_icon") {
                ZStack {
                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                        .fill(LinenTheme.sunken)
                        .frame(width: 42, height: 42)
                        .overlay(
                            RoundedRectangle(cornerRadius: 11, style: .continuous)
                                .strokeBorder(LinenTheme.line, lineWidth: 1)
                        )
                    Image(nsImage: appImg)
                        .resizable()
                        .frame(width: 34, height: 34)
                        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                        .shadow(color: Color.black.opacity(0.14), radius: 2.5, y: 1.5)
                }
                .allowsHitTesting(false)
            }
        }
        .frame(height: 54)
        .background(
            LinearGradient(
                colors: [Color.white, LinenTheme.hex(0xF6F6F3)],
                startPoint: .top,
                endPoint: .bottom
            )
        )
    }

    // MARK: - Left Navigation Rail (Top: 导卡 / 还原 / LUT / 直播 · Bottom: 设置)

    private var leftNavigationRail: some View {
        VStack(spacing: 10) {
            VStack(spacing: 9) {
                ForEach(AppTab.allCases) { tab in
                    navRailTile(
                        title: tab.title,
                        systemImage: tab.systemImage,
                        active: !state.isSettingsSelected && !state.isLivePreviewSelected && (state.activeTab == tab)
                    ) {
                        withAnimation(.easeOut(duration: 0.14)) {
                            state.isSettingsSelected = false
                            state.isLivePreviewSelected = false
                            state.activeTab = tab
                        }
                    }
                }

                navRailTile(
                    title: "直播",
                    systemImage: (state.isLivePreviewSelected && !state.isSettingsSelected) ? "video.fill" : "video",
                    active: state.isLivePreviewSelected && !state.isSettingsSelected
                ) {
                    withAnimation(.easeOut(duration: 0.14)) {
                        state.isSettingsSelected = false
                        state.isLivePreviewSelected = true
                    }
                }
            }
            .padding(.horizontal, 7)
            .padding(.top, 16)

            Spacer()

            VStack(spacing: 8) {
                navRailTile(
                    title: "设置",
                    systemImage: state.isSettingsSelected ? "gearshape.fill" : "gearshape",
                    active: state.isSettingsSelected
                ) {
                    withAnimation(.easeOut(duration: 0.14)) {
                        state.isSettingsSelected = true
                    }
                }
                .padding(.horizontal, 7)

                VStack(spacing: 2) {
                    Text("v\(AppState.versionLabel)")
                        .font(DITFont.semibold(10))
                        .foregroundColor(LinenTheme.ink2.opacity(0.85))
                    Text("暖瓷白")
                        .font(DITFont.regular(9))
                        .foregroundColor(LinenTheme.ink2.opacity(0.68))
                }
            }
            .padding(.bottom, 12)
        }
        .frame(width: 78)
        .frame(maxHeight: .infinity)
        .background(LinenTheme.rail)
    }

    private func navRailTile(title: String, systemImage: String, active: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            ZStack(alignment: .leading) {
                if active {
                    RoundedRectangle(cornerRadius: 2)
                        .fill(LinenTheme.clay)
                        .frame(width: 3, height: 24)
                        .padding(.leading, 3)
                        .zIndex(2)
                }

                VStack(spacing: 5) {
                    Image(systemName: systemImage)
                        .font(.system(size: 16.5, weight: active ? .semibold : .regular))
                        .foregroundColor(active ? LinenTheme.clay : LinenTheme.ink2)
                    Text(title)
                        .font(active ? DITFont.semibold(11) : DITFont.medium(11))
                        .foregroundColor(active ? LinenTheme.ink : LinenTheme.ink2)
                        .lineLimit(1)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 9)
            }
            .frame(height: 56)
            .linenGlassCard(
                cornerRadius: 11,
                tint: LinenTheme.surface,
                tintOpacity: 1.0,
                borderColor: active ? LinenTheme.line : nil,
                maxTilt: 9,
                isQuietAtRest: !active,
                isSnapshotPreview: state.isSnapshotPreview
            )
            .contentShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    // MARK: - Raised Ceramic Secondary Toolbar

    private var utilityToolbar: some View {
        HStack(spacing: 12) {
            Text(state.statusMessage)
                .font(DITFont.medium(12))
                .foregroundColor(LinenTheme.ink2)
                .lineLimit(1)

            Spacer()

            HStack(spacing: 8) {
                NanoButton("手动选卡", variant: .secondary, isEnabled: !state.isJobRunning) {
                    state.onPickManualSource?()
                }
                NanoButton("刷新", variant: .secondary, isEnabled: !state.isJobRunning) {
                    state.onRefreshVolumes?()
                }
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 9)
    }

    private func bannerBar(_ text: String) -> some View {
        HStack(spacing: 8) {
            Circle().fill(LinenTheme.clay).frame(width: 7, height: 7)
            Text(text)
                .font(DITFont.medium(12))
                .foregroundColor(LinenTheme.ink)
            Spacer()
            Button("关闭") {
                state.bannerNotice = nil
            }
            .buttonStyle(.plain)
            .font(DITFont.semibold(12))
            .foregroundColor(LinenTheme.clay)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .ceramicCard(cornerRadius: 8, enableTilt: false)
    }

    // MARK: - Tab 1: Classic Two-Column Braun Ceramic Workspace

    private var ditImportContent: some View {
        HStack(alignment: .top, spacing: 0) {
            leftColumn
                .padding(.horizontal, 20)
                .padding(.vertical, 16)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)

            Rectangle()
                .fill(LinenTheme.line)
                .frame(width: 1)
                .padding(.vertical, 16)

            rightColumn
                .padding(.horizontal, 20)
                .padding(.vertical, 16)
                .frame(width: 404)
                .frame(maxHeight: .infinity, alignment: .top)
        }
    }

    private var leftColumn: some View {
        VStack(alignment: .leading, spacing: 11) {
            deviceTraysSection
            tripNoteSlot
            folderPreviewStrip
            destinationSection

            if state.selectedRegularVideoCount > 0 {
                videoDetectedHintStrip
            }

            Spacer(minLength: 0)
        }
    }

    private var deviceTraysSection: some View {
        VStack(alignment: .leading, spacing: 9) {
            if state.recognizedScans.isEmpty {
                disconnectedCarouselSlot
            } else {
                HStack(spacing: 7) {
                    Circle()
                        .fill(LinenTheme.sage)
                        .frame(width: 7, height: 7)
                    Text("已接入设备 (\(state.recognizedScans.count))")
                        .font(DITFont.semibold(12.5))
                        .foregroundColor(LinenTheme.ink)
                    Text("· 源卡只读隔离")
                        .font(DITFont.regular(11.5))
                        .foregroundColor(LinenTheme.ink2)
                    Spacer()
                }
                .padding(.horizontal, 2)

                if state.recognizedScans.count == 1 {
                    singleConnectedHeroCard(state.recognizedScans[0])
                } else if state.recognizedScans.count == 2 {
                    VStack(spacing: 9) {
                        ForEach(state.recognizedScans, id: \.rootPath) { scan in
                            compactConnectedSlotCard(scan)
                        }
                    }
                } else {
                    ScrollView {
                        VStack(spacing: 9) {
                            ForEach(state.recognizedScans, id: \.rootPath) { scan in
                                compactConnectedSlotCard(scan)
                            }
                        }
                    }
                    .frame(height: 224)
                }
            }

            if !state.unrecognizedDevices.isEmpty {
                HStack(spacing: 6) {
                    Circle().fill(LinenTheme.clay).frame(width: 6, height: 6)
                    Text("发现未识别设备（已忽略，绝不读取）：\(state.unrecognizedDevices.joined(separator: "、"))")
                        .font(DITFont.medium(11))
                        .foregroundColor(LinenTheme.clay)
                }
            }

            if let hint = state.usbHint {
                HStack(spacing: 6) {
                    Circle().fill(LinenTheme.clay).frame(width: 6, height: 6)
                    Text(hint)
                        .font(DITFont.medium(11))
                        .foregroundColor(LinenTheme.clay)
                }
            }
        }
    }

    private var disconnectedCarouselSlot: some View {
        DisconnectedShowcaseCarouselView(isSnapshotPreview: state.isSnapshotPreview)
    }

    private func singleConnectedHeroCard(_ scan: ScanResult) -> some View {
        let isSelected = state.selectedScanPaths.contains(scan.rootPath)
        let capText = formatCapacity(scan.totalCapacityBytes)
        let assetName = "prod_\(productAssetKey(for: scan))_on"
        let badgeLabel: String = {
            if let token = scan.detectedModelToken, !token.isEmpty {
                return "\(scan.vendor.displayName.uppercased()) · \(token)"
            }
            return scan.vendor.displayName.uppercased()
        }()

        return VStack(spacing: 0) {
            ZStack(alignment: .topLeading) {
                LinenTheme.hex(0xF2F2EE)

                if let img = DITAssets.image(named: assetName) {
                    Image(nsImage: img)
                        .resizable()
                        .scaledToFit()
                        .brightness(0.025)
                        .saturation(0.92)
                        .frame(maxWidth: .infinity, maxHeight: 146)
                }

                HStack {
                    HStack(spacing: 6) {
                        Circle()
                            .fill(LinenTheme.sage)
                            .frame(width: 7, height: 7)
                        Text("绿色线路已接通 · 只读导入保护")
                            .font(DITFont.semibold(11))
                            .foregroundColor(LinenTheme.sage)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(LinenTheme.surface.opacity(0.94))
                    .clipShape(Capsule())
                    .overlay(Capsule().strokeBorder(LinenTheme.sage.opacity(0.35), lineWidth: 1))

                    Spacer()

                    Text(badgeLabel)
                        .font(DITFont.bold(10))
                        .foregroundColor(vendorBadgeColor(scan.vendor))
                        .padding(.horizontal, 9)
                        .padding(.vertical, 4)
                        .background(LinenTheme.surface.opacity(0.94))
                        .clipShape(Capsule())
                        .overlay(Capsule().strokeBorder(LinenTheme.line, lineWidth: 1))
                }
                .padding(11)
            }
            .frame(height: 148)

            Rectangle().fill(LinenTheme.line).frame(height: 1)

            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("\(scan.effectiveDisplayName) · \(capText)")
                        .font(DITFont.semibold(14))
                        .foregroundColor(LinenTheme.ink)
                        .lineLimit(1)
                    Text(scan.summaryText)
                        .font(DITFont.regular(11.5))
                        .foregroundColor(LinenTheme.ink2)
                        .lineLimit(1)
                }

                Spacer()

                NanoButton("命名", variant: .secondary, isEnabled: !state.isJobRunning) {
                    state.beginRenaming(scan)
                }

                selectionToggleButton(isSelected: isSelected, path: scan.rootPath)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(LinenTheme.surface)
        }
        .linenGlassCard(
            cornerRadius: 12,
            tint: LinenTheme.surface,
            tintOpacity: 0.96,
            borderColor: isSelected ? LinenTheme.clay.opacity(0.75) : LinenTheme.line,
            borderWidth: isSelected ? 1.5 : 1.0,
            maxTilt: 4.5,
            isSnapshotPreview: state.isSnapshotPreview
        )
        .contentShape(Rectangle())
        .onTapGesture {
            if !state.isJobRunning {
                state.toggleSelection(for: scan.rootPath)
            }
        }
    }

    private func compactConnectedSlotCard(_ scan: ScanResult) -> some View {
        let isSelected = state.selectedScanPaths.contains(scan.rootPath)
        let capText = formatCapacity(scan.totalCapacityBytes)
        let assetName = "prod_\(productAssetKey(for: scan))_on"
        let badgeLabel: String = {
            if let token = scan.detectedModelToken, !token.isEmpty {
                return "\(scan.vendor.displayName.uppercased()) · \(token)"
            }
            return scan.vendor.displayName.uppercased()
        }()

        return HStack(spacing: 12) {
            ZStack(alignment: .topLeading) {
                if let img = DITAssets.image(named: assetName) {
                    Image(nsImage: img)
                        .resizable()
                        .scaledToFill()
                        .brightness(0.025)
                        .saturation(0.92)
                        .frame(width: 142, height: 80)
                        .clipped()
                }
                Circle()
                    .fill(LinenTheme.sage)
                    .frame(width: 7, height: 7)
                    .padding(6)
            }
            .frame(width: 142, height: 80)
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(LinenTheme.sage.opacity(0.4), lineWidth: 1))

            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text("\(scan.effectiveDisplayName) · \(capText)")
                        .font(DITFont.semibold(13.5))
                        .foregroundColor(LinenTheme.ink)
                        .lineLimit(1)

                    Text(badgeLabel)
                        .font(DITFont.semibold(9.5))
                        .foregroundColor(vendorBadgeColor(scan.vendor))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(vendorBadgeColor(scan.vendor).opacity(0.11))
                        .clipShape(Capsule())
                }

                Text(scan.summaryText)
                    .font(DITFont.regular(11))
                    .foregroundColor(LinenTheme.ink2)
                    .lineLimit(1)

                HStack(spacing: 5) {
                    Circle().fill(LinenTheme.sage).frame(width: 5, height: 5)
                    Text("绿线接通 · 只读挂载")
                        .font(DITFont.medium(10.5))
                        .foregroundColor(LinenTheme.sage)
                }
            }

            Spacer()

            NanoButton("命名", variant: .secondary, isEnabled: !state.isJobRunning) {
                state.beginRenaming(scan)
            }

            selectionToggleButton(isSelected: isSelected, path: scan.rootPath)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .recessedSlot(cornerRadius: 11, isSelected: isSelected)
        .contentShape(Rectangle())
        .onTapGesture {
            if !state.isJobRunning {
                state.toggleSelection(for: scan.rootPath)
            }
        }
    }

    private func selectionToggleButton(isSelected: Bool, path: String) -> some View {
        Button(action: {
            if !state.isJobRunning {
                state.toggleSelection(for: path)
            }
        }) {
            Circle()
                .fill(isSelected ? LinenTheme.clay : Color(red: 0.78, green: 0.77, blue: 0.74))
                .frame(width: 12, height: 12)
                .overlay(Circle().strokeBorder(Color.white.opacity(0.9), lineWidth: 1.5))
        }
        .buttonStyle(.plain)
    }

    private var tripNoteSlot: some View {
        HStack(spacing: 12) {
            Text("出行备注")
                .font(DITFont.medium(13))
                .foregroundColor(LinenTheme.ink2)

            Rectangle()
                .fill(LinenTheme.line)
                .frame(width: 1, height: 18)

            if state.isSnapshotPreview {
                Text(state.noteText.isEmpty ? "必填，例如：阳朔（最多20字）" : state.noteText)
                    .font(DITFont.medium(13.5))
                    .foregroundColor(state.noteText.isEmpty ? LinenTheme.ink2.opacity(0.6) : LinenTheme.ink)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                TextField("必填，例如：阳朔（最多20字）", text: $state.noteText)
                    .textFieldStyle(.plain)
                    .font(DITFont.medium(13.5))
                    .foregroundColor(LinenTheme.ink)
                    .disabled(state.isJobRunning)
            }

            if !state.sanitizedNote.isEmpty {
                Text(state.sanitizedNote)
                    .font(DITFont.regular(11))
                    .foregroundColor(LinenTheme.sage)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .recessedSlot(cornerRadius: 9)
    }

    private var folderPreviewStrip: some View {
        let previewTags: [String] = {
            if !state.previewFolderNames.isEmpty {
                return state.previewFolderNames
            }
            let note = state.sanitizedNote.isEmpty ? "备注" : state.sanitizedNote
            return ["Pocket4-日期-livephoto-\(note)", "Pocket4-日期-dlog-\(note)", "FX3-日期-slog3-\(note)"]
        }()

        return HStack(spacing: 8) {
            ForEach(previewTags.prefix(3), id: \.self) { tag in
                HStack(spacing: 5) {
                    Image(systemName: "folder")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundColor(LinenTheme.ink2)
                    Text(tag)
                        .font(DITFont.regular(11.5))
                        .foregroundColor(LinenTheme.ink)
                        .lineLimit(1)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .recessedSlot(cornerRadius: 7)
            }
            Spacer(minLength: 0)
        }
    }

    private var destinationSection: some View {
        let presetOptions: [BraunDropdownOption<UUID?>] = [
            BraunDropdownOption(value: nil, title: state.destinationPresets.isEmpty ? "暂无预设（点击存预设）" : "自定义路径组合")
        ] + state.destinationPresets.map { preset in
            BraunDropdownOption(value: preset.id, title: preset.name, badge: preset.displayBadge)
        }
        let activePresetName: String = {
            if let id = state.activeDestinationPresetID,
               let p = state.destinationPresets.first(where: { $0.id == id }) {
                return p.name
            }
            return state.destinationPresets.isEmpty ? "暂无" : "未选"
        }()

        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Text(state.extraDestURLs.isEmpty ? "目标位置" : "多路径同步（\(state.allDestURLs.count) 盘）")
                    .font(DITFont.semibold(11.5))
                    .foregroundColor(LinenTheme.ink)

                BraunDropdown(
                    displayValue: activePresetName,
                    selection: state.activeDestinationPresetID,
                    options: presetOptions,
                    style: .compactPill(prefix: "预设", highlight: state.activeDestinationPresetID != nil),
                    isDisabled: state.isJobRunning,
                    isSnapshotPreview: state.isSnapshotPreview,
                    popoverWidth: 230
                ) { pickedID in
                    state.activeDestinationPresetID = pickedID
                    if let pid = pickedID, let preset = state.destinationPresets.first(where: { $0.id == pid }) {
                        state.onApplyDestinationPreset?(preset)
                    }
                }

                NanoButton("存预设", variant: .secondary, isEnabled: !state.isJobRunning) {
                    state.showSavePresetBar.toggle()
                }

                NanoButton("+ 备盘", variant: .secondary, isEnabled: !state.isJobRunning && state.extraDestURLs.count < 3) {
                    state.onAddExtraDestination?()
                }

                Spacer()

                Button(action: {
                    if !state.isJobRunning {
                        state.hashAlgorithm = (state.hashAlgorithm == .md5) ? .sha256 : .md5
                    }
                }) {
                    HStack(spacing: 4) {
                        Circle().fill(LinenTheme.sage).frame(width: 5.5, height: 5.5)
                        Text("\(state.hashAlgorithm.shortName) 重拷保护")
                            .font(DITFont.semibold(10))
                            .foregroundColor(LinenTheme.ink)
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(LinenTheme.surface)
                    .clipShape(Capsule())
                    .overlay(Capsule().strokeBorder(LinenTheme.line, lineWidth: 1))
                }
                .buttonStyle(.plain)
            }

            if state.showSavePresetBar {
                HStack(spacing: 6) {
                    TextField("输入预设名（如：外拍双盘同步）", text: $state.newPresetName)
                        .textFieldStyle(.plain)
                        .font(DITFont.medium(11.5))
                    NanoButton("保存", variant: .primary, isEnabled: !state.newPresetName.trimmingCharacters(in: .whitespaces).isEmpty) {
                        state.onSaveDestinationPreset?(state.newPresetName)
                        state.newPresetName = ""
                        state.showSavePresetBar = false
                    }
                    NanoButton("取消", variant: .secondary) {
                        state.showSavePresetBar = false
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .ceramicCard(cornerRadius: 8, enableTilt: false)
            }

            HStack(spacing: 8) {
                Text("A")
                    .font(DITFont.bold(10.5))
                    .foregroundColor(.white)
                    .frame(width: 19, height: 19)
                    .background(LinenTheme.clay)
                    .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))

                Text(state.destURL.path)
                    .font(DITFont.regular(12))
                    .foregroundColor(preflightFailed ? LinenTheme.rose : LinenTheme.ink)
                    .lineLimit(1)
                    .truncationMode(.middle)

                Spacer()

                if let last = state.lastSavedURL, last.path != state.destURL.path, state.extraDestURLs.isEmpty {
                    NanoButton("上次", variant: .secondary, isEnabled: !state.isJobRunning) {
                        state.useLastDestination()
                    }
                }

                NanoButton("更改", variant: .secondary, isEnabled: !state.isJobRunning) {
                    state.onPickDestination?()
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .recessedSlot(cornerRadius: 9)

            ForEach(Array(state.extraDestURLs.enumerated()), id: \.offset) { idx, extraURL in
                let badgeLetter = idx == 0 ? "B" : (idx == 1 ? "C" : "D")
                HStack(spacing: 8) {
                    Text(badgeLetter)
                        .font(DITFont.bold(10.5))
                        .foregroundColor(.white)
                        .frame(width: 19, height: 19)
                        .background(LinenTheme.slate)
                        .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))

                    Text(extraURL.path)
                        .font(DITFont.regular(11.5))
                        .foregroundColor(LinenTheme.ink)
                        .lineLimit(1)
                        .truncationMode(.middle)

                    Spacer()

                    if !state.isJobRunning {
                        Button(action: {
                            state.onRemoveExtraDestination?(idx)
                        }) {
                            Image(systemName: "xmark")
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundColor(LinenTheme.ink2)
                                .padding(4)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .recessedSlot(cornerRadius: 8)
            }

            if let pre = state.preflightResult {
                let reqGB = Double(pre.requiredBytes) / 1_000_000_000.0
                let availGB = Double(pre.availableBytes) / 1_000_000_000.0
                HStack(spacing: 6) {
                    Circle()
                        .fill(pre.ok ? LinenTheme.sage : LinenTheme.rose)
                        .frame(width: 7, height: 7)
                    Text(
                        pre.ok
                            ? String(format: "空间预检通过（%d 路径）：需 %.2f GB，可用 %.2f GB", state.allDestURLs.count, reqGB, availGB)
                            : (pre.rejectionReason ?? "空间不足或路径无效")
                    )
                    .font(DITFont.medium(11))
                    .foregroundColor(pre.ok ? LinenTheme.ink2 : LinenTheme.rose)
                    .lineLimit(1)
                    Spacer()
                }
                .padding(.horizontal, 4)
            }
        }
    }

    private var preflightFailed: Bool {
        if let pre = state.preflightResult { return !pre.ok }
        return false
    }

    private var videoDetectedHintStrip: some View {
        HStack(spacing: 8) {
            Image(systemName: "film")
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundColor(LinenTheme.clay)

            Text("检测到 \(state.selectedRegularVideoCount) 个常规视频 · \(state.importDetectedColorSummary)")
                .font(DITFont.medium(11.5))
                .foregroundColor(LinenTheme.ink)
                .lineLimit(1)

            Spacer()

            Text("点击「开始安全导入」可选原片 / 仅 -709- / 两者都出")
                .font(DITFont.regular(11))
                .foregroundColor(LinenTheme.ink2)
                .lineLimit(1)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .ceramicCard(cornerRadius: 10, enableTilt: false)
    }

    // MARK: - Right Column (5-Hole Progress Panel + Dual-Copy Speed Ring + Raised Ceramic Cards + Primary CTA)

    private var rightColumn: some View {
        VStack(alignment: .leading, spacing: 12) {
            pipelinePanel
            taskRecordsSection
            primaryImportButtonRow
        }
    }

    private var pipelinePanel: some View {
        let effectiveDestCount = state.isJobRunning ? max(1, state.copyDestCount) : max(1, state.allDestURLs.count)
        let effectiveProgress: [Double] = {
            if state.currentStage == .done {
                return [Double](repeating: 1.0, count: effectiveDestCount)
            }
            if state.perDestProgress.count >= effectiveDestCount {
                return state.perDestProgress
            }
            return [Double](repeating: Double(pipelineFraction), count: effectiveDestCount)
        }()

        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 0) {
                stageDotItem("扫描", stageIndex: 1)
                stageDotItem("拷贝", stageIndex: 2)
                stageDotItem("校验", stageIndex: 3)
                stageDotItem("实况", stageIndex: 4)
                stageDotItem("完成", stageIndex: 5)
            }

            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(LinenTheme.sunken)
                    Capsule()
                        .fill(state.currentStage == .done ? LinenTheme.sage : LinenTheme.clay)
                        .frame(width: max(pipelineFraction > 0 ? 12 : 0, geo.size.width * pipelineFraction))
                }
            }
            .frame(height: 6)

            CopySpeedRingView(
                stage: state.currentStage,
                isRunning: state.isJobRunning,
                destCount: effectiveDestCount,
                perDestProgress: effectiveProgress,
                perDestSpeedMBps: state.perDestSpeedMBps,
                totalSpeedMBps: state.totalSpeedMBps,
                hashAlgorithm: state.hashAlgorithm,
                retryCount: state.copyRetryCount,
                copiedCount: state.copiedCount,
                totalFiles: state.totalFiles,
                verifiedCount: state.verifiedCount
            )

            if state.isRestoringVideosOnImport {
                HStack(spacing: 8) {
                    Text("Rec.709 同步还原")
                        .font(DITFont.semibold(10.5))
                        .foregroundColor(LinenTheme.clay)
                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            Capsule().fill(LinenTheme.sunken)
                            Capsule()
                                .fill(LinenTheme.sage)
                                .frame(width: max(state.importRestoreProgress > 0 ? 10 : 0, geo.size.width * CGFloat(state.importRestoreProgress)))
                        }
                    }
                    .frame(height: 5)
                    Text(String(format: "%.0f%%", state.importRestoreProgress * 100))
                        .font(DITFont.num(10.5, weight: .semibold))
                        .foregroundColor(LinenTheme.ink)
                    NanoButton("跳过", variant: .secondary) {
                        state.onCancelImportRestore?()
                    }
                }
            }
        }
        .padding(13)
        .linenGlassCard(
            cornerRadius: 12,
            tint: LinenTheme.surface,
            tintOpacity: 0.94,
            borderColor: LinenTheme.line,
            maxTilt: 4.0,
            isSnapshotPreview: state.isSnapshotPreview
        )
    }

    private func stageDotItem(_ label: String, stageIndex: Int) -> some View {
        let currentIdx = currentStageOrder
        let isDone = currentIdx > stageIndex || state.currentStage == .done
        let isActive = (currentIdx == stageIndex) && (state.isJobRunning || (currentIdx > 0 && currentIdx < 5))

        return VStack(spacing: 7) {
            ZStack {
                Circle()
                    .fill(LinenTheme.sunken)
                    .frame(width: 24, height: 24)
                    .overlay(Circle().strokeBorder(LinenTheme.line, lineWidth: 1))
                if isDone {
                    Circle()
                        .fill(Color(red: 0.50, green: 0.49, blue: 0.46))
                        .frame(width: 11, height: 11)
                } else if isActive {
                    Circle()
                        .fill(LinenTheme.clay)
                        .frame(width: 12, height: 12)
                }
            }
            Text(label)
                .font(isActive ? DITFont.semibold(12) : DITFont.regular(12))
                .foregroundColor(isActive ? LinenTheme.clay : LinenTheme.ink)
        }
        .frame(maxWidth: .infinity)
    }

    private var currentStageOrder: Int {
        switch state.currentStage {
        case .pending: return 0
        case .scanning: return 1
        case .copying: return 2
        case .verifying: return 3
        case .generating: return 4
        case .committing, .done: return 5
        case .failed, .interrupted: return 0
        }
    }

    private var pipelineFraction: CGFloat {
        if state.currentStage == .done { return 1.0 }
        guard state.totalFiles > 0 else { return 0.0 }
        switch state.currentStage {
        case .scanning: return 0.08
        case .copying: return 0.12 + 0.48 * CGFloat(state.copiedCount) / CGFloat(state.totalFiles)
        case .verifying: return 0.60 + 0.20 * CGFloat(state.verifiedCount) / CGFloat(state.totalFiles)
        case .generating:
            let lf = state.liveTotal > 0 ? CGFloat(state.liveCompleted) / CGFloat(state.liveTotal) : 1.0
            return 0.80 + 0.15 * lf
        case .committing: return 0.96
        default: return 0.0
        }
    }

    private var taskRecordsSection: some View {
        let totalCount = state.resumableJobs.count + state.history.count
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Text("最近 10 条任务与断点续传")
                    .font(DITFont.medium(12))
                    .foregroundColor(LinenTheme.ink2)
                Spacer()
                if totalCount > 0 && !state.isJobRunning {
                    Button {
                        withAnimation(.easeOut(duration: 0.14)) {
                            state.onClearAllTaskRecords?()
                        }
                    } label: {
                        Text("清空全部")
                            .font(DITFont.medium(10.5))
                            .foregroundColor(LinenTheme.clay)
                    }
                    .buttonStyle(.plain)
                } else {
                    Text("已完成退出后清空")
                        .font(DITFont.regular(10.5))
                        .foregroundColor(LinenTheme.ink3)
                }
            }
            .padding(.horizontal, 2)

            if totalCount == 0 {
                VStack(spacing: 5) {
                    Text("当前无待续传或本次会话记录")
                        .font(DITFont.medium(12.5))
                        .foregroundColor(LinenTheme.ink.opacity(0.72))
                    Text("中断任务可手动删除（删除后不再续传）；已传完记录退出后自动消失")
                        .font(DITFont.regular(11))
                        .foregroundColor(LinenTheme.ink2)
                        .multilineTextAlignment(.center)
                }
                .padding(.horizontal, 16)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .ceramicCard(cornerRadius: 11, enableTilt: false)
            } else if totalCount <= 3 || state.isSnapshotPreview {
                VStack(spacing: 8) {
                    ForEach(state.resumableJobs.prefix(2)) { job in
                        resumableJobCard(job)
                    }
                    ForEach(Array(state.history.prefix(3))) { entry in
                        ceramicHistoryCard(entry)
                    }
                    Spacer(minLength: 0)
                }
                .padding(.vertical, 2)
            } else {
                ScrollView {
                    LazyVStack(spacing: 8) {
                        ForEach(state.resumableJobs) { job in
                            resumableJobCard(job)
                        }
                        ForEach(state.history) { entry in
                            ceramicHistoryCard(entry)
                        }
                    }
                    .padding(.vertical, 2)
                }
            }
        }
        .frame(maxHeight: .infinity)
    }

    private func resumableJobCard(_ job: JobJournal) -> some View {
        let mounted = state.isResumableJobMounted(job)
        let title = "\(job.deviceDisplayName ?? job.device.displayName) · \(job.note)"
        return HStack(spacing: 9) {
            Circle()
                .fill(LinenTheme.clay)
                .frame(width: 8, height: 8)

            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(DITFont.semibold(13))
                    .foregroundColor(LinenTheme.ink)
                    .lineLimit(1)
                Text("断点待续传 · 已完成 \(job.completedFileCount)/\(job.totalFileCount) · 插入 \(job.volumeName) 继续")
                    .font(DITFont.regular(11))
                    .foregroundColor(LinenTheme.clay)
                    .lineLimit(1)
            }

            Spacer(minLength: 4)

            NanoButton(mounted ? "继续续传" : "等待插卡", variant: .secondary, isEnabled: !state.isJobRunning) {
                state.onResumeInterruptedJob?(job)
            }

            if !state.isJobRunning {
                Button {
                    withAnimation(.easeOut(duration: 0.14)) {
                        state.onDeleteResumableJob?(job)
                    }
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundColor(LinenTheme.ink2)
                        .frame(width: 24, height: 24)
                        .background(LinenTheme.sunken)
                        .clipShape(Circle())
                        .overlay(Circle().strokeBorder(LinenTheme.hair, lineWidth: 1))
                }
                .buttonStyle(.plain)
                .help("删除此断点任务（清理未完成缓存，后续插卡不再续传）")
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .linenGlassCard(
            cornerRadius: 10,
            tint: LinenTheme.surface,
            tintOpacity: 0.96,
            borderColor: LinenTheme.clay.opacity(0.45),
            maxTilt: 5,
            isSnapshotPreview: state.isSnapshotPreview
        )
    }

    private func ceramicHistoryCard(_ entry: TaskHistoryEntry) -> some View {
        let df = DateFormatter()
        df.dateFormat = "HH:mm"
        let dotColor: Color = {
            switch entry.status {
            case .done: return LinenTheme.sage
            case .interrupted: return LinenTheme.clay
            case .failed: return LinenTheme.rose
            default: return LinenTheme.ink2
            }
        }()

        return HStack(spacing: 9) {
            VStack(alignment: .leading, spacing: 3) {
                Text("\(entry.deviceName) · \(entry.note)")
                    .font(DITFont.medium(13))
                    .foregroundColor(LinenTheme.ink)
                    .lineLimit(1)
                Text(entry.resultText)
                    .font(DITFont.regular(11.5))
                    .foregroundColor(LinenTheme.ink2)
                    .lineLimit(1)
            }

            Spacer(minLength: 4)

            Text(df.string(from: entry.timestamp))
                .font(DITFont.num(11, weight: .regular))
                .foregroundColor(LinenTheme.ink.opacity(0.75))

            Circle()
                .fill(dotColor)
                .frame(width: 8, height: 8)

            if !state.isJobRunning {
                Button {
                    withAnimation(.easeOut(duration: 0.14)) {
                        state.onDeleteHistoryEntry?(entry.id)
                    }
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 9.5, weight: .bold))
                        .foregroundColor(LinenTheme.ink2)
                        .frame(width: 22, height: 22)
                        .background(LinenTheme.sunken)
                        .clipShape(Circle())
                        .overlay(Circle().strokeBorder(LinenTheme.hair, lineWidth: 1))
                }
                .buttonStyle(.plain)
                .help("删除此条最近任务记录")
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .linenGlassCard(
            cornerRadius: 10,
            tint: LinenTheme.surface,
            tintOpacity: 0.96,
            borderColor: LinenTheme.hair,
            maxTilt: 5,
            isSnapshotPreview: state.isSnapshotPreview
        )
    }

    private var primaryImportButtonRow: some View {
        VStack(spacing: 5) {
            NanoButton(
                state.isJobRunning
                    ? (state.isRestoringVideosOnImport ? "正在导出 -709- 目录…" : "正在执行安全导入与校验…")
                    : "开始安全导入",
                variant: .primary,
                isEnabled: state.canStartImport,
                fullWidth: true
            ) {
                state.requestImportAction()
            }

            if let reason = state.importDisabledReason {
                Text(reason)
                    .font(DITFont.regular(11))
                    .foregroundColor(LinenTheme.ink2)
                    .lineLimit(1)
            }
        }
        .padding(.top, 2)
    }

    private func productAssetKey(for scan: ScanResult) -> String {
        let modelUpper = (scan.detectedModelToken ?? "").uppercased()
        switch scan.vendor {
        case .dji:
            if scan.device == .pocket4 || modelUpper.contains("POCKET") || modelUpper.contains("ACTION") {
                return "pocket4"
            }
            return "dji_drone"
        case .sony: return "sony"
        case .canon: return "canon"
        case .fujifilm: return "fujifilm"
        case .panasonic: return "panasonic"
        case .unknown: return scan.device == .pocket4 ? "pocket4" : "sony"
        }
    }

    private func formatCapacity(_ bytes: Int64) -> String {
        let capGB = Double(bytes) / 1_000_000_000.0
        return capGB >= 1 ? String(format: "%.0f GB", capGB) : String(format: "%.1f MB", Double(bytes) / 1_000_000.0)
    }

    private func vendorBadgeColor(_ vendor: CameraVendor) -> Color {
        switch vendor {
        case .canon: return Color(red: 0.78, green: 0.14, blue: 0.16)
        case .fujifilm: return Color(red: 0.08, green: 0.52, blue: 0.34)
        case .panasonic: return Color(red: 0.14, green: 0.42, blue: 0.78)
        case .sony: return LinenTheme.clay
        case .dji: return Color(red: 0.25, green: 0.26, blue: 0.30)
        case .unknown: return LinenTheme.ink2
        }
    }
}

// MARK: - Device / Card Naming Sheet

private struct RenameDeviceSheet: View {
    let scan: ScanResult
    @ObservedObject var state: AppState
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("为设备或存储卡命名")
                .font(DITFont.bold(17))
                .foregroundColor(LinenTheme.ink)

            Text("卷名：\(scan.volumeName) · 识别型号：\(scan.vendor.displayName) \(scan.detectedModelToken ?? scan.device.prefix)")
                .font(DITFont.regular(12))
                .foregroundColor(LinenTheme.ink2)

            HStack(spacing: 10) {
                Text("名称")
                    .font(DITFont.medium(13))
                    .foregroundColor(LinenTheme.ink2)
                TextField("例如：FX3-A机 / 主卡1号", text: $state.aliasInputText)
                    .textFieldStyle(.plain)
                    .font(DITFont.medium(14))
                    .foregroundColor(LinenTheme.ink)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .recessedSlot(cornerRadius: 9)

            Text(
                state.sanitizedAliasInput.isEmpty
                    ? "请输入有效名称（自动去除特殊符号，最多 20 字符）"
                    : "导出目录前缀预览：\(state.sanitizedAliasInput)-YYYYMMDD-..."
            )
            .font(DITFont.regular(11.5))
            .foregroundColor(state.sanitizedAliasInput.isEmpty ? LinenTheme.clay : LinenTheme.ink2)

            HStack(spacing: 10) {
                scopeButton(title: "仅记住这张卡", scope: .cardOnly)
                scopeButton(title: "记住同类设备 (\(scan.detectedModelToken ?? scan.device.prefix))", scope: .deviceModel)
            }

            HStack(spacing: 10) {
                if scan.customAlias != nil {
                    NanoButton("恢复默认", variant: .secondary) {
                        state.onClearDeviceAlias?(scan)
                        state.renamingScan = nil
                        dismiss()
                    }
                }
                Spacer()
                NanoButton("取消", variant: .secondary) {
                    state.renamingScan = nil
                    dismiss()
                }
                NanoButton("保存名称", variant: .primary, isEnabled: !state.sanitizedAliasInput.isEmpty) {
                    state.onRenameDevice?(scan, state.sanitizedAliasInput, state.aliasScope)
                    state.renamingScan = nil
                    dismiss()
                }
                .frame(width: 130)
            }
        }
        .padding(22)
        .frame(width: 460)
        .background(LinenTheme.canvas)
        .preferredColorScheme(.light)
    }

    private func scopeButton(title: String, scope: AliasScope) -> some View {
        let active = (state.aliasScope == scope)
        return Button(action: { state.aliasScope = scope }) {
            HStack(spacing: 6) {
                Circle()
                    .fill(active ? LinenTheme.clay : Color(red: 0.78, green: 0.77, blue: 0.74))
                    .frame(width: 9, height: 9)
                Text(title)
                    .font(active ? DITFont.semibold(12) : DITFont.regular(12))
                    .foregroundColor(LinenTheme.ink)
                    .lineLimit(1)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity)
            .recessedSlot(cornerRadius: 8, isSelected: active)
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Video Import Mode Confirmation Modal

struct ImportVideoModeSheet: View {
    @ObservedObject var state: AppState
    @Environment(\.dismiss) private var dismiss
    @StateObject private var sheetDropdownManager = BraunDropdownManager()

    var body: some View {
        let importCodecOptions: [TranscodeCodecPreset] = [
            .vtH265_10bit, .vtH265_8bit, .vtH264,
            .prores422, .prores422HQ, .prores422LT, .prores422Proxy, .prores4444, .dnxhrHQX
        ]
        let codecDropdownOptions = importCodecOptions.map {
            BraunDropdownOption(value: $0, title: $0.displayName, badge: $0.defaultContainer.displayName)
        }

        let autoTitle: String = {
            let scans = state.selectedScans
            if scans.count == 1, let first = scans.first {
                return "自动识别（\(first.detectedVideoColorReason)）"
            }
            return "自动识别（按卡各自匹配）"
        }()

        var colorSections: [BraunDropdownSection<ColorSpaceProfile?>] = [
            BraunDropdownSection(
                id: "auto",
                title: "智能检测（推荐）",
                options: [
                    BraunDropdownOption<ColorSpaceProfile?>(
                        value: nil,
                        title: autoTitle,
                        subtitle: "多卡同步导入时分别应用各自色彩曲线",
                        badge: "AUTO"
                    )
                ]
            )
        ]
        for group in ColorSpaceVendorGroup.allCases {
            let profiles = ColorSpaceProfile.profiles(in: group)
            colorSections.append(
                BraunDropdownSection(
                    id: group.id,
                    title: group.displayName,
                    options: profiles.map {
                        BraunDropdownOption<ColorSpaceProfile?>(value: $0, title: $0.displayName, badge: $0.shortBadge)
                    }
                )
            )
        }

        let previewList = state.previewFolders(for: state.importVideoExportMode)

        return VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                ZStack {
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .fill(LinenTheme.clay.opacity(0.12))
                        .frame(width: 34, height: 34)
                    Image(systemName: "film.stack")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundColor(LinenTheme.clay)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text("检测到 \(state.selectedRegularVideoCount) 个常规视频 · 选择导出方式")
                        .font(DITFont.bold(16))
                        .foregroundColor(LinenTheme.ink)
                    Text("默认导出相机原片 Log；也可直接还原为平级 `-709-` 文件夹或两者都出")
                        .font(DITFont.regular(11.5))
                        .foregroundColor(LinenTheme.ink2)
                }
            }

            VStack(spacing: 8) {
                modeOptionCard(
                    mode: .originalOnly,
                    title: "仅导出原片（默认）",
                    subtitle: "按原相机 Log 归档与 MD5 校验，保持最高原始画质（含 .XML/.LRF）",
                    badge: "RAW LOG"
                )
                modeOptionCard(
                    mode: .rec709Only,
                    title: "仅导出还原 Rec.709",
                    subtitle: "跳过原片 Log 拷贝，源卡只读直出至独立 `-709-` 目录（节省磁盘空间）",
                    badge: "-709-"
                )
                modeOptionCard(
                    mode: .both,
                    title: "原片与 Rec.709 两者都出",
                    subtitle: "安全归档原片后，额外输出平级 `-709-` 标准色彩目录（推荐后期剪辑）",
                    badge: "BOTH"
                )
            }

            if state.importVideoExportMode != .originalOnly {
                HStack(spacing: 8) {
                    BraunDropdown(
                        displayValue: state.importDetectedColorSummary,
                        selection: state.importVideoColorOverride,
                        sections: colorSections,
                        style: .compactPill(prefix: "源色彩", highlight: true),
                        isSnapshotPreview: state.isSnapshotPreview,
                        popoverWidth: 315
                    ) { chosen in
                        state.importVideoColorOverride = chosen
                    }

                    BraunDropdown(
                        displayValue: state.importTranscodeCodec.shortBadge,
                        selection: state.importTranscodeCodec,
                        options: codecDropdownOptions,
                        style: .compactPill(prefix: "编码"),
                        isSnapshotPreview: state.isSnapshotPreview,
                        popoverWidth: 300
                    ) { codec in
                        state.importTranscodeCodec = codec
                    }

                    Spacer()
                }
                .padding(10)
                .recessedSlot(cornerRadius: 9)
            }

            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 6) {
                    Circle().fill(LinenTheme.sage).frame(width: 6, height: 6)
                    Text("将创建目标文件夹预览：")
                        .font(DITFont.medium(11))
                        .foregroundColor(LinenTheme.ink2)
                }
                HStack(spacing: 6) {
                    ForEach(previewList.prefix(3), id: \.self) { folderName in
                        Text(folderName)
                            .font(DITFont.medium(11))
                            .foregroundColor(folderName.contains("-709-") ? LinenTheme.clay : LinenTheme.ink)
                            .lineLimit(1)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(LinenTheme.surface)
                            .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: 6, style: .continuous)
                                    .strokeBorder(folderName.contains("-709-") ? LinenTheme.clay.opacity(0.45) : LinenTheme.line, lineWidth: 1)
                            )
                    }
                }
            }

            HStack(spacing: 10) {
                Spacer()
                NanoButton("取消", variant: .secondary) {
                    state.showImportModeSheet = false
                    dismiss()
                }
                NanoButton("确认导入", variant: .primary, fullWidth: true) {
                    let chosenMode = state.importVideoExportMode
                    let chosenCodec = state.importTranscodeCodec
                    let chosenColor = state.importVideoColorOverride
                    state.showImportModeSheet = false
                    dismiss()
                    state.onStartImport?(
                        state.selectedScans,
                        state.sanitizedNote,
                        state.destURL,
                        state.extraDestURLs,
                        state.hashAlgorithm,
                        chosenMode,
                        chosenCodec,
                        chosenColor
                    )
                }
                .frame(width: 150)
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(22)
        .frame(width: 530)
        .frame(minHeight: 445)
        .background(LinenTheme.canvas)
        .braunDropdownHost(manager: sheetDropdownManager)
        .preferredColorScheme(.light)
    }

    private func modeOptionCard(mode: VideoImportExportMode, title: String, subtitle: String, badge: String) -> some View {
        let active = (state.importVideoExportMode == mode)
        return Button(action: {
            state.importVideoExportMode = mode
        }) {
            HStack(spacing: 11) {
                Circle()
                    .fill(active ? LinenTheme.clay : Color(red: 0.78, green: 0.77, blue: 0.74))
                    .frame(width: 10, height: 10)
                    .overlay(Circle().strokeBorder(Color.white, lineWidth: 1.5))

                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(title)
                            .font(active ? DITFont.semibold(13) : DITFont.medium(13))
                            .foregroundColor(LinenTheme.ink)
                        Text(badge)
                            .font(DITFont.bold(9.5))
                            .foregroundColor(active ? .white : LinenTheme.ink2)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(active ? LinenTheme.clay : LinenTheme.sunken)
                            .clipShape(Capsule())
                    }
                    Text(subtitle)
                        .font(DITFont.regular(11))
                        .foregroundColor(LinenTheme.ink2)
                        .lineLimit(2)
                }

                Spacer()
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .linenGlassCard(
                cornerRadius: 9,
                tint: LinenTheme.surface,
                tintOpacity: active ? 0.96 : 0.72,
                borderColor: active ? LinenTheme.clay : LinenTheme.line,
                borderWidth: active ? 1.5 : 1.0,
                maxTilt: 4,
                isSnapshotPreview: state.isSnapshotPreview
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Isolated Disconnected Showcase Carousel (Timer runs ONLY when visible)

private struct DisconnectedShowcaseCarouselView: View {
    let isSnapshotPreview: Bool
    @State private var carouselIndex: Int = 0
    private let timer = Timer.publish(every: 3.8, on: .main, in: .common).autoconnect()

    var body: some View {
        let item = showcaseProducts[carouselIndex % showcaseProducts.count]
        let assetName = "prod_\(item.assetKey)_off"

        VStack(spacing: 0) {
            ZStack {
                LinenTheme.hex(0xF2F2EE)

                if let img = DITAssets.image(named: assetName) {
                    Image(nsImage: img)
                        .resizable()
                        .scaledToFit()
                        .brightness(0.025)
                        .saturation(0.92)
                        .frame(maxWidth: .infinity, maxHeight: 158)
                }

                VStack {
                    HStack {
                        HStack(spacing: 6) {
                            Image(systemName: "xmark.circle.fill")
                                .font(.system(size: 11.5))
                                .foregroundColor(LinenTheme.rose)
                            Text("设备未连接 · 请接入相机或存储卡")
                                .font(DITFont.medium(11))
                                .foregroundColor(LinenTheme.ink)
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(Color.white.opacity(0.95))
                        .clipShape(Capsule())
                        .overlay(Capsule().strokeBorder(LinenTheme.line, lineWidth: 1))

                        Spacer()

                        Text(item.badge)
                            .font(DITFont.bold(10))
                            .foregroundColor(LinenTheme.clay)
                            .padding(.horizontal, 9)
                            .padding(.vertical, 4)
                            .background(Color.white.opacity(0.95))
                            .clipShape(Capsule())
                            .overlay(Capsule().strokeBorder(LinenTheme.line, lineWidth: 1))
                    }

                    Spacer()

                    HStack {
                        arrowButton("chevron.left") {
                            withAnimation(.easeInOut(duration: 0.22)) {
                                carouselIndex = (carouselIndex - 1 + showcaseProducts.count) % showcaseProducts.count
                            }
                        }
                        Spacer()
                        arrowButton("chevron.right") {
                            withAnimation(.easeInOut(duration: 0.22)) {
                                carouselIndex = (carouselIndex + 1) % showcaseProducts.count
                            }
                        }
                    }
                }
                .padding(12)
            }
            .frame(height: 162)

            Rectangle().fill(LinenTheme.line).frame(height: 1)

            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.title)
                        .font(DITFont.semibold(13.5))
                        .foregroundColor(LinenTheme.ink)
                    Text(item.detail)
                        .font(DITFont.regular(11.5))
                        .foregroundColor(LinenTheme.ink2)
                        .lineLimit(1)
                }

                Spacer()

                HStack(spacing: 5) {
                    ForEach(0..<showcaseProducts.count, id: \.self) { idx in
                        Button(action: {
                            withAnimation(.easeInOut(duration: 0.2)) {
                                carouselIndex = idx
                            }
                        }) {
                            Capsule()
                                .fill(idx == carouselIndex ? LinenTheme.clay : LinenTheme.line)
                                .frame(width: idx == carouselIndex ? 16 : 6, height: 6)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(Color.white)
        }
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(LinenTheme.line, lineWidth: 1)
        )
        .shadow(color: LinenTheme.shadow.opacity(0.05), radius: 4, y: 2)
        .onReceive(timer) { _ in
            guard !isSnapshotPreview else { return }
            withAnimation(.easeInOut(duration: 0.28)) {
                carouselIndex = (carouselIndex + 1) % showcaseProducts.count
            }
        }
    }

    private func arrowButton(_ systemName: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 11, weight: .bold))
                .foregroundColor(LinenTheme.ink)
                .frame(width: 26, height: 26)
                .background(Color.white.opacity(0.95))
                .clipShape(Circle())
                .overlay(Circle().strokeBorder(LinenTheme.line, lineWidth: 1))
                .shadow(color: LinenTheme.shadow.opacity(0.08), radius: 2, y: 1)
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Top-Header Only Window Drag Surface

private struct WindowDragHandleView: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView {
        DraggableAreaNSView()
    }

    func updateNSView(_ nsView: NSView, context: Context) {}

    private final class DraggableAreaNSView: NSView {
        override func mouseDown(with event: NSEvent) {
            window?.performDrag(with: event)
        }
    }
}
