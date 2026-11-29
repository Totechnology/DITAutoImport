import SwiftUI
import DITCore

// Braun Ceramic White recessed tray modifier
private struct RecessedSlotModifier: ViewModifier {
    var cornerRadius: CGFloat = 11
    var isSelected: Bool = false

    private let slotFill = Color(red: 0.925, green: 0.918, blue: 0.898) // #ECEAE5
    private let braunOrange = Color(red: 0.878, green: 0.337, blue: 0.106) // #E0561B

    func body(content: Content) -> some View {
        content
            .background(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .fill(slotFill)
            )
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .strokeBorder(
                        LinearGradient(
                            colors: [
                                isSelected ? braunOrange.opacity(0.68) : Color(red: 0.80, green: 0.785, blue: 0.75),
                                Color.white.opacity(0.95)
                            ],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        ),
                        lineWidth: isSelected ? 1.5 : 1.0
                    )
            )
    }
}

// Raised white ceramic card modifier
private struct CeramicCardModifier: ViewModifier {
    var cornerRadius: CGFloat = 10

    func body(content: Content) -> some View {
        content
            .background(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .fill(Color(red: 0.980, green: 0.976, blue: 0.965)) // #FAF9F6
            )
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .strokeBorder(Color(red: 0.875, green: 0.867, blue: 0.843), lineWidth: 1)
            )
            .shadow(color: Color.black.opacity(0.06), radius: 4, x: 0, y: 2)
    }
}

private extension View {
    func recessedSlot(cornerRadius: CGFloat = 11, isSelected: Bool = false) -> some View {
        modifier(RecessedSlotModifier(cornerRadius: cornerRadius, isSelected: isSelected))
    }

    func ceramicCard(cornerRadius: CGFloat = 10) -> some View {
        modifier(CeramicCardModifier(cornerRadius: cornerRadius))
    }
}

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
    @State private var carouselIndex: Int = 0

    private let carouselTimer = Timer.publish(every: 3.5, on: .main, in: .common).autoconnect()

    // Braun Ceramic White Palette
    private let windowTopBg = Color(red: 0.968, green: 0.964, blue: 0.948)   // #F7F6F2
    private let windowBotBg = Color(red: 0.937, green: 0.929, blue: 0.906)   // #EFECE7
    private let sidebarBg = Color(red: 0.929, green: 0.922, blue: 0.898)     // #EDEBE5
    private let dividerLine = Color(red: 0.855, green: 0.847, blue: 0.820)   // #DAD8D1
    private let slotBg = Color(red: 0.925, green: 0.918, blue: 0.898)        // #ECEAE5
    private let cardBg = Color(red: 0.982, green: 0.978, blue: 0.968)        // #FAF9F7
    private let textPrimary = Color(red: 0.114, green: 0.114, blue: 0.122)   // #1D1D1F
    private let textSecondary = Color(red: 0.44, green: 0.43, blue: 0.40)    // #706E67
    private let braunOrange = Color(red: 0.878, green: 0.337, blue: 0.106)   // #E0561B
    private let statusGreen = Color(red: 0.13, green: 0.65, blue: 0.34)
    private let alertRed = Color(red: 0.85, green: 0.22, blue: 0.16)

    var body: some View {
        HStack(spacing: 0) {
            leftNavigationRail

            Rectangle()
                .fill(dividerLine)
                .frame(width: 1)

            VStack(spacing: 0) {
                headerBar

                Rectangle()
                    .fill(dividerLine)
                    .frame(height: 1)

                if let banner = state.bannerNotice {
                    bannerBar(banner)
                        .padding(.horizontal, 20)
                        .padding(.top, 10)
                }

                switch state.activeTab {
                case .ditImport:
                    ditImportContent
                case .transcode:
                    TranscodeView(state: state)
                case .lutStudio:
                    LUTStudioView(state: state)
                }
            }
            .background(
                LinearGradient(colors: [windowTopBg, windowBotBg], startPoint: .top, endPoint: .bottom)
            )
        }
        .frame(minWidth: 980, minHeight: 640)
        .preferredColorScheme(.light)
        .sheet(item: $state.renamingScan) { scan in
            RenameDeviceSheet(scan: scan, state: state)
        }
        .onReceive(carouselTimer) { _ in
            if state.recognizedScans.isEmpty && state.activeTab == .ditImport {
                withAnimation(.easeInOut(duration: 0.3)) {
                    carouselIndex = (carouselIndex + 1) % showcaseProducts.count
                }
            }
        }
    }

    // MARK: - Leftmost Tab Navigation Rail

    private var leftNavigationRail: some View {
        let isConnected = !state.recognizedScans.isEmpty
        let linkColor: Color = {
            if !isConnected { return alertRed }
            return state.isJobRunning ? braunOrange : statusGreen
        }()

        return VStack(spacing: 14) {
            if let appImg = DITAssets.image(named: "app_icon") {
                Image(nsImage: appImg)
                    .resizable()
                    .frame(width: 38, height: 38)
                    .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                    .shadow(color: Color.black.opacity(0.14), radius: 3, y: 1.5)
                    .padding(.top, 14)
            }

            Rectangle()
                .fill(dividerLine)
                .frame(width: 40, height: 1)

            VStack(spacing: 10) {
                ForEach(AppTab.allCases) { tab in
                    navTabButton(tab)
                }
            }
            .padding(.horizontal, 7)

            Spacer()

            VStack(spacing: 5) {
                Circle()
                    .fill(linkColor)
                    .frame(width: 9, height: 9)
                    .shadow(color: linkColor.opacity(0.45), radius: 4)
                Text(isConnected ? "已接入 \(state.recognizedScans.count)" : "未连卡")
                    .font(DITFont.medium(10))
                    .foregroundColor(textSecondary)
            }
            .padding(.bottom, 16)
        }
        .frame(width: 74)
        .frame(maxHeight: .infinity)
        .background(sidebarBg)
    }

    private func navTabButton(_ tab: AppTab) -> some View {
        let active = (state.activeTab == tab)
        return Button(action: {
            withAnimation(.easeOut(duration: 0.16)) {
                state.activeTab = tab
            }
        }) {
            ZStack(alignment: .leading) {
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .fill(active ? cardBg : Color.clear)
                    .overlay(
                        RoundedRectangle(cornerRadius: 11, style: .continuous)
                            .strokeBorder(active ? dividerLine : Color.clear, lineWidth: 1)
                    )
                    .shadow(color: active ? Color.black.opacity(0.07) : .clear, radius: 4, y: 2)

                if active {
                    RoundedRectangle(cornerRadius: 2)
                        .fill(braunOrange)
                        .frame(width: 3, height: 24)
                        .padding(.leading, 3)
                }

                VStack(spacing: 5) {
                    Image(systemName: tab.systemImage)
                        .font(.system(size: 17, weight: active ? .semibold : .regular))
                        .foregroundColor(active ? braunOrange : textSecondary)
                    Text(tab.title)
                        .font(active ? DITFont.semibold(11.5) : DITFont.medium(11.5))
                        .foregroundColor(active ? textPrimary : textSecondary)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 10)
            }
            .frame(height: 58)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    // MARK: - Top Header

    private var headerBar: some View {
        let titleText: String = {
            switch state.activeTab {
            case .ditImport: return "DIT Auto Import"
            case .transcode: return "ProRes · 全厂商色彩空间 CST · HandBrake 转码工作台"
            case .lutStudio: return "LUT 调色与照片套色工作台"
            }
        }()

        return HStack(spacing: 12) {
            Text(titleText)
                .font(DITFont.medium(19.5))
                .foregroundColor(textPrimary)

            Spacer()

            HStack(spacing: 8) {
                if state.activeTab == .ditImport {
                    NanoButton("手动选卡", variant: .secondary, isEnabled: !state.isJobRunning) {
                        state.onPickManualSource?()
                    }
                    NanoButton("刷新", variant: .secondary, isEnabled: !state.isJobRunning) {
                        state.onRefreshVolumes?()
                    }
                }
                NanoButton("日志目录", variant: .secondary) {
                    state.onOpenLogs?()
                }
                NanoButton(
                    "开机自启",
                    variant: .secondary,
                    statusDotColor: state.launchAtLoginEnabled ? statusGreen : Color(red: 0.72, green: 0.71, blue: 0.68)
                ) {
                    state.onToggleLaunchAtLogin?()
                }
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
    }

    private func bannerBar(_ text: String) -> some View {
        HStack(spacing: 8) {
            Circle().fill(braunOrange).frame(width: 7, height: 7)
            Text(text)
                .font(DITFont.medium(12))
                .foregroundColor(textPrimary)
            Spacer()
            Button("关闭") {
                state.bannerNotice = nil
            }
            .buttonStyle(.plain)
            .font(DITFont.semibold(12))
            .foregroundColor(braunOrange)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .ceramicCard(cornerRadius: 8)
    }

    // MARK: - Tab 1: Restored Version 4 Two-Column Workspace

    private var ditImportContent: some View {
        HStack(alignment: .top, spacing: 0) {
            leftColumn
                .padding(.horizontal, 20)
                .padding(.vertical, 16)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)

            Rectangle()
                .fill(dividerLine)
                .frame(width: 1)
                .padding(.vertical, 16)

            rightColumn
                .padding(.horizontal, 20)
                .padding(.vertical, 16)
                .frame(width: 396)
                .frame(maxHeight: .infinity, alignment: .top)
        }
    }

    // MARK: - Left Column (Product Showcase / Connected Devices + Note + Preview + Dest + Video Prompt)

    private var leftColumn: some View {
        let dualPrompt = (state.selectedVideoCount > 0 && state.selectedPhotoCount > 0)
        return VStack(alignment: .leading, spacing: dualPrompt ? 8 : 11) {
            deviceTraysSection
            tripNoteSlot
            folderPreviewStrip
            destinationSection

            if state.selectedVideoCount > 0 {
                videoTranscodeOptionCard
            }

            if state.selectedPhotoCount > 0 {
                photoLUTOptionCard
            }

            Spacer(minLength: 0)
        }
    }

    private var deviceTraysSection: some View {
        VStack(alignment: .leading, spacing: 9) {
            if state.recognizedScans.isEmpty {
                disconnectedCarouselCard
            } else {
                HStack(spacing: 7) {
                    Circle()
                        .fill(statusGreen)
                        .frame(width: 7, height: 7)
                    Text("已接入设备 (\(state.recognizedScans.count))")
                        .font(DITFont.semibold(12.5))
                        .foregroundColor(textPrimary)
                    Text("· 源卡只读隔离")
                        .font(DITFont.regular(11.5))
                        .foregroundColor(textSecondary)
                    Spacer()
                }
                .padding(.horizontal, 2)

                if state.recognizedScans.count == 1 {
                    singleConnectedHeroCard(state.recognizedScans[0])
                } else if state.recognizedScans.count == 2 {
                    VStack(spacing: 9) {
                        ForEach(state.recognizedScans, id: \.rootPath) { scan in
                            compactConnectedCard(scan)
                        }
                    }
                } else {
                    ScrollView {
                        VStack(spacing: 9) {
                            ForEach(state.recognizedScans, id: \.rootPath) { scan in
                                compactConnectedCard(scan)
                            }
                        }
                    }
                    .frame(height: 224)
                }
            }

            if !state.unrecognizedDevices.isEmpty {
                HStack(spacing: 6) {
                    Circle().fill(braunOrange).frame(width: 6, height: 6)
                    Text("发现未识别设备（已忽略，绝不读取）：\(state.unrecognizedDevices.joined(separator: "、"))")
                        .font(DITFont.medium(11))
                        .foregroundColor(braunOrange)
                }
            }

            if let hint = state.usbHint {
                HStack(spacing: 6) {
                    Circle().fill(braunOrange).frame(width: 6, height: 6)
                    Text(hint)
                        .font(DITFont.medium(11))
                        .foregroundColor(braunOrange)
                }
            }
        }
    }

    // Disconnected Nano Banana Product Showcase Carousel (Point 5)
    private var disconnectedCarouselCard: some View {
        let item = showcaseProducts[carouselIndex % showcaseProducts.count]
        let assetName = "prod_\(item.assetKey)_off"

        return VStack(spacing: 0) {
            ZStack {
                Color(red: 0.925, green: 0.918, blue: 0.898) // #ECEAE5 matching illustration backdrop

                if let img = DITAssets.image(named: assetName) {
                    Image(nsImage: img)
                        .resizable()
                        .scaledToFit()
                        .frame(maxWidth: .infinity, maxHeight: 162)
                }

                // Overlay top status pill + left/right carousel controls
                VStack {
                    HStack {
                        HStack(spacing: 6) {
                            Image(systemName: "xmark.circle.fill")
                                .font(.system(size: 11.5))
                                .foregroundColor(alertRed)
                            Text("设备未连接 · 请接入相机或存储卡")
                                .font(DITFont.medium(11))
                                .foregroundColor(textPrimary)
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(cardBg.opacity(0.92))
                        .clipShape(Capsule())
                        .overlay(Capsule().strokeBorder(dividerLine, lineWidth: 1))

                        Spacer()

                        Text(item.badge)
                            .font(DITFont.bold(10))
                            .foregroundColor(braunOrange)
                            .padding(.horizontal, 9)
                            .padding(.vertical, 4)
                            .background(cardBg.opacity(0.92))
                            .clipShape(Capsule())
                            .overlay(Capsule().strokeBorder(dividerLine, lineWidth: 1))
                    }

                    Spacer()

                    HStack {
                        carouselArrowButton(systemName: "chevron.left") {
                            withAnimation(.easeInOut(duration: 0.22)) {
                                carouselIndex = (carouselIndex - 1 + showcaseProducts.count) % showcaseProducts.count
                            }
                        }
                        Spacer()
                        carouselArrowButton(systemName: "chevron.right") {
                            withAnimation(.easeInOut(duration: 0.22)) {
                                carouselIndex = (carouselIndex + 1) % showcaseProducts.count
                            }
                        }
                    }
                }
                .padding(12)
            }
            .frame(height: 164)

            Rectangle()
                .fill(dividerLine)
                .frame(height: 1)

            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.title)
                        .font(DITFont.semibold(13.5))
                        .foregroundColor(textPrimary)
                    Text(item.detail)
                        .font(DITFont.regular(11.5))
                        .foregroundColor(textSecondary)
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
                                .fill(idx == carouselIndex ? braunOrange : Color(red: 0.78, green: 0.77, blue: 0.74))
                                .frame(width: idx == carouselIndex ? 16 : 6, height: 6)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(cardBg)
        }
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(dividerLine, lineWidth: 1)
        )
        .shadow(color: Color.black.opacity(0.05), radius: 4, y: 2)
    }

    private func carouselArrowButton(systemName: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 11, weight: .bold))
                .foregroundColor(textPrimary)
                .frame(width: 26, height: 26)
                .background(cardBg.opacity(0.88))
                .clipShape(Circle())
                .overlay(Circle().strokeBorder(dividerLine, lineWidth: 1))
                .shadow(color: Color.black.opacity(0.08), radius: 2, y: 1)
        }
        .buttonStyle(.plain)
    }

    // Connected Hero Card (When 1 device is plugged in, e.g. Pocket 4 with green cable!)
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
                Color(red: 0.925, green: 0.918, blue: 0.898)

                if let img = DITAssets.image(named: assetName) {
                    Image(nsImage: img)
                        .resizable()
                        .scaledToFit()
                        .frame(maxWidth: .infinity, maxHeight: 146)
                }

                HStack {
                    HStack(spacing: 6) {
                        Circle()
                            .fill(statusGreen)
                            .frame(width: 7, height: 7)
                        Text("绿色线路已接通 · 只读导入保护")
                            .font(DITFont.semibold(11))
                            .foregroundColor(statusGreen)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(cardBg.opacity(0.94))
                    .clipShape(Capsule())
                    .overlay(Capsule().strokeBorder(statusGreen.opacity(0.35), lineWidth: 1))

                    Spacer()

                    Text(badgeLabel)
                        .font(DITFont.bold(10))
                        .foregroundColor(vendorBadgeColor(scan.vendor))
                        .padding(.horizontal, 9)
                        .padding(.vertical, 4)
                        .background(cardBg.opacity(0.94))
                        .clipShape(Capsule())
                        .overlay(Capsule().strokeBorder(dividerLine, lineWidth: 1))
                }
                .padding(11)
            }
            .frame(height: 148)

            Rectangle()
                .fill(dividerLine)
                .frame(height: 1)

            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("\(scan.effectiveDisplayName) · \(capText)")
                        .font(DITFont.semibold(14))
                        .foregroundColor(textPrimary)
                        .lineLimit(1)
                    Text(scan.summaryText)
                        .font(DITFont.regular(11.5))
                        .foregroundColor(textSecondary)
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
            .background(cardBg)
        }
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(isSelected ? braunOrange.opacity(0.75) : dividerLine, lineWidth: isSelected ? 1.5 : 1)
        )
        .shadow(color: Color.black.opacity(0.05), radius: 4, y: 2)
        .contentShape(Rectangle())
        .onTapGesture {
            if !state.isJobRunning {
                state.toggleSelection(for: scan.rootPath)
            }
        }
    }

    // Compact Connected Card (When 2+ devices are plugged in — renders exact N connected cards!)
    private func compactConnectedCard(_ scan: ScanResult) -> some View {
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
                        .frame(width: 142, height: 80)
                        .clipped()
                }
                Circle()
                    .fill(statusGreen)
                    .frame(width: 7, height: 7)
                    .padding(6)
            }
            .frame(width: 142, height: 80)
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(statusGreen.opacity(0.4), lineWidth: 1))

            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text("\(scan.effectiveDisplayName) · \(capText)")
                        .font(DITFont.semibold(13.5))
                        .foregroundColor(textPrimary)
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
                    .foregroundColor(textSecondary)
                    .lineLimit(1)

                HStack(spacing: 5) {
                    Circle().fill(statusGreen).frame(width: 5, height: 5)
                    Text("绿线接通 · 只读挂载")
                        .font(DITFont.medium(10.5))
                        .foregroundColor(statusGreen)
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
        .ceramicCard(cornerRadius: 11)
        .overlay(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .strokeBorder(isSelected ? braunOrange.opacity(0.75) : Color.clear, lineWidth: 1.5)
        )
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
                .fill(isSelected ? braunOrange : Color(red: 0.78, green: 0.77, blue: 0.74))
                .frame(width: 12, height: 12)
                .overlay(
                    Circle()
                        .strokeBorder(Color.white.opacity(0.85), lineWidth: 1.5)
                )
        }
        .buttonStyle(.plain)
        .help(isSelected ? "已选中导入" : "点击选中")
    }

    private func productAssetKey(for scan: ScanResult) -> String {
        let modelUpper = (scan.detectedModelToken ?? "").uppercased()
        switch scan.vendor {
        case .dji:
            if scan.device == .pocket4 || modelUpper.contains("POCKET") || modelUpper.contains("ACTION") {
                return "pocket4"
            }
            return "dji_drone"
        case .sony:
            return "sony"
        case .canon:
            return "canon"
        case .fujifilm:
            return "fujifilm"
        case .panasonic:
            return "panasonic"
        case .unknown:
            return scan.device == .pocket4 ? "pocket4" : "sony"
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
        case .sony: return braunOrange
        case .dji: return Color(red: 0.25, green: 0.26, blue: 0.30)
        case .unknown: return textSecondary
        }
    }

    private var tripNoteSlot: some View {
        HStack(spacing: 12) {
            Text("出行备注")
                .font(DITFont.medium(13))
                .foregroundColor(textSecondary)

            Rectangle()
                .fill(dividerLine)
                .frame(width: 1, height: 18)

            if state.isSnapshotPreview {
                Text(state.noteText.isEmpty ? "必填，例如：阳朔（最多20字）" : state.noteText)
                    .font(DITFont.medium(13.5))
                    .foregroundColor(state.noteText.isEmpty ? textSecondary.opacity(0.6) : textPrimary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                TextField("必填，例如：阳朔（最多20字）", text: $state.noteText)
                    .textFieldStyle(.plain)
                    .font(DITFont.medium(13.5))
                    .foregroundColor(textPrimary)
                    .disabled(state.isJobRunning)
            }

            if !state.sanitizedNote.isEmpty {
                Text(state.sanitizedNote)
                    .font(DITFont.regular(11))
                    .foregroundColor(statusGreen)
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

        let row = HStack(spacing: 8) {
            ForEach(previewTags.prefix(3), id: \.self) { tag in
                HStack(spacing: 5) {
                    Image(systemName: "folder")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundColor(textSecondary)
                    Text(tag)
                        .font(DITFont.regular(11.5))
                        .foregroundColor(textPrimary)
                        .lineLimit(1)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .recessedSlot(cornerRadius: 7)
            }
            Spacer(minLength: 0)
        }

        return Group {
            if state.isSnapshotPreview || previewTags.count <= 3 {
                row
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(previewTags.prefix(4), id: \.self) { tag in
                            HStack(spacing: 5) {
                                Image(systemName: "folder")
                                    .font(.system(size: 11, weight: .medium))
                                    .foregroundColor(textSecondary)
                                Text(tag)
                                    .font(DITFont.regular(11.5))
                                    .foregroundColor(textPrimary)
                                    .lineLimit(1)
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .recessedSlot(cornerRadius: 7)
                        }
                    }
                }
                .frame(height: 28)
            }
        }
    }

    private var destinationSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 10) {
                Text("目标位置")
                    .font(DITFont.medium(13))
                    .foregroundColor(textSecondary)

                Rectangle()
                    .fill(dividerLine)
                    .frame(width: 1, height: 18)

                Text(state.destURL.path)
                    .font(DITFont.regular(12.5))
                    .foregroundColor(preflightFailed ? alertRed : textPrimary)
                    .lineLimit(1)
                    .truncationMode(.middle)

                Spacer()

                if let last = state.lastSavedURL, last.path != state.destURL.path {
                    NanoButton("上次位置", variant: .secondary, isEnabled: !state.isJobRunning) {
                        state.useLastDestination()
                    }
                }

                NanoButton("更改", variant: .secondary, isEnabled: !state.isJobRunning) {
                    state.onPickDestination?()
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 7)
            .recessedSlot(cornerRadius: 9)

            if let pre = state.preflightResult {
                let reqGB = Double(pre.requiredBytes) / 1_000_000_000.0
                let availGB = Double(pre.availableBytes) / 1_000_000_000.0
                HStack(spacing: 6) {
                    Circle()
                        .fill(pre.ok ? statusGreen : alertRed)
                        .frame(width: 7, height: 7)
                    Text(
                        pre.ok
                            ? String(format: "空间预检通过：需 %.2f GB（含 10 GB 安全余量），可用 %.2f GB", reqGB, availGB)
                            : (pre.rejectionReason ?? "空间不足或路径无效")
                    )
                    .font(DITFont.medium(11))
                    .foregroundColor(pre.ok ? textSecondary : alertRed)
                    Spacer()
                }
                .padding(.horizontal, 4)
            } else {
                HStack(spacing: 6) {
                    Circle().fill(statusGreen).frame(width: 7, height: 7)
                    Text("源卡全程只读 · 同卷写入自动硬拒绝 · 含 10 GB 安全余量预检")
                        .font(DITFont.regular(11))
                        .foregroundColor(textSecondary)
                }
                .padding(.horizontal, 4)
            }
        }
    }

    private var preflightFailed: Bool {
        if let pre = state.preflightResult { return !pre.ok }
        return false
    }

    // Inline Video Detection -> Auto-Transcode Card (Point 7 + Full Vendor CST)
    private var videoTranscodeOptionCard: some View {
        let importCodecOptions: [TranscodeCodecPreset] = [
            .prores422HQ, .prores422, .prores422LT, .prores422Proxy, .prores4444,
            .vtH265_10bit, .vtH264, .dnxhrHQX
        ]
        let colorLabel = state.importVideoGrading.shortBadge

        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: "film")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(braunOrange)

                Text("检测到 \(state.selectedVideoCount) 个视频素材 · 导出时是否同步转码？")
                    .font(DITFont.medium(12))
                    .foregroundColor(textPrimary)
                    .lineLimit(1)

                Spacer()

                HStack(spacing: 4) {
                    optionPillButton("仅原片归档", active: !state.autoTranscodeOnImport) {
                        state.autoTranscodeOnImport = false
                    }
                    optionPillButton("同步转码", active: state.autoTranscodeOnImport) {
                        state.autoTranscodeOnImport = true
                    }
                }
            }

            if state.autoTranscodeOnImport {
                HStack(spacing: 7) {
                    if state.isSnapshotPreview {
                        compactSlotPill(prefix: "格式", value: state.importTranscodeCodec.shortBadge)
                        compactSlotPill(prefix: "色彩", value: colorLabel, highlight: state.importVideoGrading.isActive)
                    } else {
                        Menu {
                            ForEach(importCodecOptions) { codec in
                                Button(codec.displayName) {
                                    state.importTranscodeCodec = codec
                                }
                            }
                        } label: {
                            compactSlotPill(prefix: "格式", value: state.importTranscodeCodec.shortBadge)
                        }
                        .menuStyle(.borderlessButton)
                        .disabled(state.isJobRunning)

                        Menu {
                            Button("保持原片色彩") {
                                state.importVideoGrading.enableCST = false
                            }
                            Divider()
                            ForEach(ColorSpaceVendorGroup.allCases) { group in
                                Section(group.displayName) {
                                    ForEach(ColorSpaceProfile.profiles(in: group)) { profile in
                                        Button("\(profile.displayName) → \(state.importVideoGrading.effectiveOutputSpace.shortBadge)") {
                                            state.importVideoGrading.enableCST = true
                                            state.importVideoGrading.inputSpace = profile
                                        }
                                    }
                                }
                            }
                            Divider()
                            Menu("进阶输出空间 (\(state.importVideoGrading.effectiveOutputSpace.shortBadge))") {
                                Button("默认还原 Rec.709") {
                                    state.importVideoGrading.advancedOutputEnabled = false
                                    state.importVideoGrading.outputSpace = .rec709
                                }
                                Divider()
                                ForEach(ColorSpaceProfile.advancedOutputProfiles) { outSpace in
                                    Button(outSpace.displayName) {
                                        state.importVideoGrading.enableCST = true
                                        state.importVideoGrading.advancedOutputEnabled = (outSpace != .rec709)
                                        state.importVideoGrading.outputSpace = outSpace
                                    }
                                }
                            }
                        } label: {
                            compactSlotPill(prefix: "色彩", value: colorLabel, highlight: state.importVideoGrading.isActive)
                        }
                        .menuStyle(.borderlessButton)
                        .disabled(state.isJobRunning)
                    }

                    Spacer()

                    Text("输出至 /transcoded")
                        .font(DITFont.regular(10.5))
                        .foregroundColor(textSecondary)
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .ceramicCard(cornerRadius: 10)
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(state.autoTranscodeOnImport ? braunOrange.opacity(0.45) : Color.clear, lineWidth: 1)
        )
    }

    // Inline Photo Detection -> Auto-LUT Export Card
    private var photoLUTOptionCard: some View {
        let lutName = LUTLibrary.shared.lutName(for: state.importPhotoGrading.lutID)
        let pct = Int((state.importPhotoGrading.lutIntensity * 100).rounded())

        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: "camera.filters")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(braunOrange)

                Text("检测到 \(state.selectedPhotoCount) 张照片（JPG \(state.selectedJPGPhotoCount) · RAW \(state.selectedRAWPhotoCount)）· 导出时套 LUT？")
                    .font(DITFont.medium(12))
                    .foregroundColor(textPrimary)
                    .lineLimit(1)

                Spacer()

                HStack(spacing: 4) {
                    optionPillButton("仅原片归档", active: !state.autoPhotoLUTOnImport) {
                        state.autoPhotoLUTOnImport = false
                    }
                    optionPillButton("套用 LUT", active: state.autoPhotoLUTOnImport) {
                        state.autoPhotoLUTOnImport = true
                    }
                }
            }

            if state.autoPhotoLUTOnImport {
                HStack(spacing: 7) {
                    if state.isSnapshotPreview {
                        compactSlotPill(prefix: "LUT", value: lutName, highlight: true)
                        compactSlotPill(prefix: "强度", value: "\(pct)%")
                        compactSlotPill(prefix: "策略", value: state.importPhotoLUTStrategy.shortLabel)
                    } else {
                        Menu {
                            ForEach(state.availableLUTs) { lut in
                                Button("\(lut.name) (\(lut.category))") {
                                    state.importPhotoGrading.lutID = lut.id
                                }
                            }
                            Divider()
                            Button("导入新的 .cube LUT…") {
                                state.onImportCubeLUT?("importPhoto")
                            }
                        } label: {
                            compactSlotPill(prefix: "LUT", value: lutName, highlight: true)
                        }
                        .menuStyle(.borderlessButton)
                        .disabled(state.isJobRunning)

                        Menu {
                            ForEach([0.4, 0.65, 0.85, 1.0], id: \.self) { val in
                                Button("\(Int((val * 100).rounded()))%") {
                                    state.importPhotoGrading.lutIntensity = val
                                }
                            }
                        } label: {
                            compactSlotPill(prefix: "强度", value: "\(pct)%")
                        }
                        .menuStyle(.borderlessButton)
                        .disabled(state.isJobRunning)

                        Menu {
                            ForEach(PhotoLUTTargetStrategy.allCases) { strat in
                                Button(strat.displayName) {
                                    state.importPhotoLUTStrategy = strat
                                }
                            }
                        } label: {
                            compactSlotPill(prefix: "策略", value: state.importPhotoLUTStrategy.shortLabel)
                        }
                        .menuStyle(.borderlessButton)
                        .disabled(state.isJobRunning)
                    }

                    Spacer()

                    Text("保存至 /lut")
                        .font(DITFont.regular(10.5))
                        .foregroundColor(textSecondary)
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .ceramicCard(cornerRadius: 10)
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(state.autoPhotoLUTOnImport ? braunOrange.opacity(0.45) : Color.clear, lineWidth: 1)
        )
    }

    private func compactSlotPill(prefix: String, value: String, highlight: Bool = false) -> some View {
        HStack(spacing: 4) {
            Text(prefix)
                .font(DITFont.regular(10.5))
                .foregroundColor(textSecondary)
            Text(value)
                .font(DITFont.semibold(11))
                .foregroundColor(highlight ? braunOrange : textPrimary)
                .lineLimit(1)
            Image(systemName: "chevron.down")
                .font(.system(size: 8.5, weight: .semibold))
                .foregroundColor(textSecondary)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .recessedSlot(cornerRadius: 7)
    }

    private func optionPillButton(_ title: String, active: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(active ? DITFont.semibold(11) : DITFont.regular(11))
                .foregroundColor(active ? .white : textSecondary)
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
                .background(active ? braunOrange : slotBg)
                .clipShape(Capsule())
        }
        .buttonStyle(.plain)
        .disabled(state.isJobRunning)
    }

    // MARK: - Right Column (Pipeline + Tasks + Bottom Centered Primary CTA)

    private var rightColumn: some View {
        VStack(alignment: .leading, spacing: 13) {
            pipelinePanel
            taskRecordsSection
            primaryImportButtonRow
        }
    }

    private var primaryImportButtonRow: some View {
        HStack {
            Spacer()
            NanoButton(
                state.isJobRunning ? "正在执行安全导入与校验…" : "开始安全导入",
                variant: .primary,
                isEnabled: state.canStartImport,
                fullWidth: true
            ) {
                state.onStartImport?(state.selectedScans, state.sanitizedNote, state.destURL)
            }
            .frame(width: 272)
            Spacer()
        }
        .padding(.top, 2)
    }

    private var pipelinePanel: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 0) {
                stageDotItem("扫描", stageIndex: 1)
                stageDotItem("拷贝", stageIndex: 2)
                stageDotItem("校验", stageIndex: 3)
                stageDotItem("实况", stageIndex: 4)
                stageDotItem("完成", stageIndex: 5)
            }

            GeometryReader { geo in
                let fraction = pipelineFraction
                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(Color(red: 0.88, green: 0.87, blue: 0.845))
                    Capsule()
                        .fill(braunOrange)
                        .frame(width: max(fraction > 0 ? 14 : 0, geo.size.width * fraction))
                        .animation(.easeOut(duration: 0.25), value: fraction)
                }
            }
            .frame(height: 10)

            HStack {
                Text(state.statusMessage)
                    .font(DITFont.regular(11.5))
                    .foregroundColor(textSecondary)
                    .lineLimit(1)
                Spacer()
                if state.totalFiles > 0 {
                    Text("拷贝 \(state.copiedCount)/\(state.totalFiles) · 校验 \(state.verifiedCount) · 实况 \(state.liveCompleted)/\(state.liveTotal)")
                        .font(DITFont.medium(11))
                        .foregroundColor(textPrimary)
                }
            }
        }
        .padding(15)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(cardBg.opacity(0.68))
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(dividerLine, lineWidth: 1)
                )
        )
    }

    private func stageDotItem(_ label: String, stageIndex: Int) -> some View {
        let currentIdx = currentStageOrder
        let isDone = currentIdx > stageIndex || state.currentStage == .done
        let isActive = (currentIdx == stageIndex) && (state.isJobRunning || (currentIdx > 0 && currentIdx < 5))

        return VStack(spacing: 8) {
            ZStack {
                Circle()
                    .fill(slotBg)
                    .frame(width: 24, height: 24)
                    .overlay(
                        Circle()
                            .strokeBorder(dividerLine, lineWidth: 1)
                    )
                if isDone {
                    Circle()
                        .fill(Color(red: 0.50, green: 0.49, blue: 0.46))
                        .frame(width: 11, height: 11)
                } else if isActive {
                    Circle()
                        .fill(braunOrange)
                        .frame(width: 12, height: 12)
                }
            }
            Text(label)
                .font(isActive ? DITFont.semibold(12) : DITFont.regular(12))
                .foregroundColor(isActive ? braunOrange : textPrimary)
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

    // Persistent Interrupted Resume Tasks + Session-Only Completed Records (Point 3)
    private var taskRecordsSection: some View {
        let totalCount = state.resumableJobs.count + state.history.count
        return VStack(alignment: .leading, spacing: 9) {
            HStack {
                Text("任务状态与断点续传")
                    .font(DITFont.medium(12))
                    .foregroundColor(textSecondary)
                Spacer()
                Text("已完成任务退出后清空")
                    .font(DITFont.regular(10.5))
                    .foregroundColor(textSecondary.opacity(0.8))
            }
            .padding(.horizontal, 2)

            if totalCount == 0 {
                VStack(spacing: 6) {
                    Text("当前无待续传或本次会话记录")
                        .font(DITFont.medium(13))
                        .foregroundColor(textPrimary.opacity(0.68))
                    Text("中断任务会持久保留；已传完记录在退出软件后自动消失")
                        .font(DITFont.regular(11))
                        .foregroundColor(textSecondary)
                        .multilineTextAlignment(.center)
                }
                .padding(.horizontal, 16)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .ceramicCard(cornerRadius: 11)
            } else if totalCount <= 3 {
                VStack(spacing: 8) {
                    ForEach(state.resumableJobs) { job in
                        resumableJobCard(job)
                    }
                    ForEach(Array(state.history.enumerated()), id: \.offset) { _, entry in
                        ceramicHistoryCard(entry)
                    }
                    Spacer(minLength: 0)
                }
                .padding(.vertical, 2)
            } else {
                ScrollView {
                    VStack(spacing: 8) {
                        ForEach(state.resumableJobs) { job in
                            resumableJobCard(job)
                        }
                        ForEach(Array(state.history.enumerated()), id: \.offset) { _, entry in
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
        return HStack(spacing: 10) {
            Circle()
                .fill(braunOrange)
                .frame(width: 8, height: 8)

            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(DITFont.semibold(13))
                    .foregroundColor(textPrimary)
                    .lineLimit(1)
                Text("断点待续传 · 已校验 \(job.completedFileCount)/\(job.totalFileCount) · 插入 \(job.volumeName) 继续")
                    .font(DITFont.regular(11))
                    .foregroundColor(braunOrange)
                    .lineLimit(1)
            }

            Spacer()

            NanoButton(mounted ? "继续续传" : "等待插卡", variant: .secondary, isEnabled: !state.isJobRunning) {
                state.onResumeInterruptedJob?(job)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .ceramicCard(cornerRadius: 10)
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(braunOrange.opacity(0.45), lineWidth: 1)
        )
    }

    private func ceramicHistoryCard(_ entry: TaskHistoryEntry) -> some View {
        let df = DateFormatter()
        df.dateFormat = "HH:mm"
        let dotColor: Color = {
            switch entry.status {
            case .done: return statusGreen
            case .interrupted: return braunOrange
            case .failed: return alertRed
            default: return textSecondary
            }
        }()

        return HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                Text("\(entry.deviceName) · \(entry.note)")
                    .font(DITFont.medium(13))
                    .foregroundColor(textPrimary)
                    .lineLimit(1)
                Text(entry.resultText)
                    .font(DITFont.regular(11.5))
                    .foregroundColor(textSecondary)
                    .lineLimit(1)
            }

            Spacer()

            Text(df.string(from: entry.timestamp))
                .font(DITFont.regular(11))
                .foregroundColor(textPrimary.opacity(0.75))

            Circle()
                .fill(dotColor)
                .frame(width: 8, height: 8)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .ceramicCard(cornerRadius: 10)
    }
}

// MARK: - Device / Card Naming Sheet

private struct RenameDeviceSheet: View {
    let scan: ScanResult
    @ObservedObject var state: AppState
    @Environment(\.dismiss) private var dismiss

    private let windowBg = Color(red: 0.957, green: 0.953, blue: 0.937)
    private let textPrimary = Color(red: 0.114, green: 0.114, blue: 0.122)
    private let textSecondary = Color(red: 0.44, green: 0.43, blue: 0.40)
    private let braunOrange = Color(red: 0.878, green: 0.337, blue: 0.106)

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("为设备或存储卡命名")
                .font(DITFont.bold(17))
                .foregroundColor(textPrimary)

            Text("卷名：\(scan.volumeName) · 识别型号：\(scan.vendor.displayName) \(scan.detectedModelToken ?? scan.device.prefix)")
                .font(DITFont.regular(12))
                .foregroundColor(textSecondary)

            HStack(spacing: 10) {
                Text("名称")
                    .font(DITFont.medium(13))
                    .foregroundColor(textSecondary)
                TextField("例如：FX3-A机 / 主卡1号", text: $state.aliasInputText)
                    .textFieldStyle(.plain)
                    .font(DITFont.medium(14))
                    .foregroundColor(textPrimary)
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
            .foregroundColor(state.sanitizedAliasInput.isEmpty ? braunOrange : textSecondary)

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
        .background(windowBg)
        .preferredColorScheme(.light)
    }

    private func scopeButton(title: String, scope: AliasScope) -> some View {
        let active = (state.aliasScope == scope)
        return Button(action: { state.aliasScope = scope }) {
            HStack(spacing: 6) {
                Circle()
                    .fill(active ? braunOrange : Color(red: 0.78, green: 0.77, blue: 0.74))
                    .frame(width: 9, height: 9)
                Text(title)
                    .font(active ? DITFont.semibold(12) : DITFont.regular(12))
                    .foregroundColor(textPrimary)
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
