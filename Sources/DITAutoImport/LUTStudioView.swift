import SwiftUI
import AppKit
import UniformTypeIdentifiers
import DITCore

struct LUTStudioView: View {
    @ObservedObject var state: AppState
    @State private var isDropTargeted = false

    // Interactive swipe split & hold-to-compare state
    @State private var splitPosition: CGFloat = 0.50
    @State private var isHoldingOriginal: Bool = false

    // Dual-stage Metal GPU cache:
    // 1) `baseNSImage`: decoded once when source media changes (840px hardware thumbnail / video keyframe)
    // 2) `afterFullNSImage`: rendered at 100% LUT once when LUT selection changes (< 5ms via shared Metal CIContext)
    // Intensity 0%...100% is blended at 120fps via pure GPU layer opacity — zero re-renders during slider drag!
    @State private var cachedSourceKey: String = ""
    @State private var cachedBaseCG: CGImage?
    @State private var cachedBaseNS: NSImage?

    @State private var cachedLUTKey: String = ""
    @State private var cachedAfterFullNS: NSImage?

    private let windowBg = BraunTheme.windowBg
    private let dividerLine = BraunTheme.borderLight
    private let slotFill = BraunTheme.slotFill
    private let cardFill = BraunTheme.cardFill
    private let textPrimary = BraunTheme.textPrimary
    private let textSecondary = BraunTheme.textSecondary
    private let braunOrange = BraunTheme.braunOrange
    private let statusGreen = BraunTheme.statusGreen
    private let alertRed = BraunTheme.alertRed

    // Fixed studio geometry (never stretches or wraps when resizing the outer window)
    private let studioWidth: CGFloat = 1020
    private let studioHeight: CGFloat = 596
    private let leftWidth: CGFloat = 604
    private let rightWidth: CGFloat = 400
    private let previewCardHeight: CGFloat = 356
    private let canvasWidth: CGFloat = 580
    private let canvasHeight: CGFloat = 298
    private let queueCardHeight: CGFloat = 228

    private var activeMediaURL: URL? {
        state.dyeMediaMode == .photo ? state.previewPhotoURL : state.previewVideoURL
    }

    private var sourceLoadKey: String {
        "\(state.dyeMediaMode.rawValue)|\(activeMediaURL?.path ?? "calibration_sample")"
    }

    private var lutRenderKey: String {
        "\(sourceLoadKey)|\(state.dyeLUTID ?? "none")"
    }

    private var currentBusy: Bool {
        state.dyeMediaMode == .photo ? state.isProcessingPhotos : state.isProcessingVideoDye
    }

    var body: some View {
        // Outer flexible frame centers the fixed-geometry workstation cleanly at any window size
        HStack(alignment: .center, spacing: 16) {
            leftFixedColumn
                .frame(width: leftWidth, height: studioHeight)

            rightFixedColumn
                .frame(width: rightWidth, height: studioHeight)
        }
        .frame(width: studioWidth, height: studioHeight)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
        .task(id: lutRenderKey) {
            await refreshMetalPreviewAsync()
        }
    }

    // MARK: - 120fps Two-Stage Metal Cache Pipeline

    private func refreshMetalPreviewAsync() async {
        guard !state.isSnapshotPreview else { return }
        let mode = state.dyeMediaMode
        let sourceURL = activeMediaURL
        let sKey = sourceLoadKey
        let lutID = state.dyeLUTID
        let lKey = lutRenderKey

        let baseCG: CGImage
        if sKey == cachedSourceKey, let existingCG = cachedBaseCG {
            baseCG = existingCG
        } else {
            let loadedCG = await Task.detached(priority: .userInitiated) {
                PhotoLUTProcessor.loadPreviewBaseCGImage(
                    sourceURL: sourceURL,
                    isVideo: mode == .video,
                    maxDimension: 840
                )
            }.value
            if Task.isCancelled { return }
            cachedSourceKey = sKey
            cachedBaseCG = loadedCG
            cachedBaseNS = NSImage(cgImage: loadedCG, size: NSSize(width: loadedCG.width, height: loadedCG.height))
            baseCG = loadedCG
        }

        if lKey == cachedLUTKey, cachedAfterFullNS != nil {
            return
        }

        let afterCG = await Task.detached(priority: .userInitiated) {
            PhotoLUTProcessor.renderFullIntensityLUT(baseCGImage: baseCG, lutID: lutID)
        }.value
        if Task.isCancelled { return }
        cachedLUTKey = lKey
        cachedAfterFullNS = NSImage(cgImage: afterCG, size: NSSize(width: afterCG.width, height: afterCG.height))
    }

    private func currentPreviewNSImages() -> (before: NSImage, afterFull: NSImage) {
        if state.isSnapshotPreview {
            let base = PhotoLUTProcessor.loadPreviewBaseCGImage(
                sourceURL: activeMediaURL,
                isVideo: state.dyeMediaMode == .video,
                maxDimension: 840
            )
            let after = PhotoLUTProcessor.renderFullIntensityLUT(baseCGImage: base, lutID: state.dyeLUTID)
            return (
                NSImage(cgImage: base, size: NSSize(width: base.width, height: base.height)),
                NSImage(cgImage: after, size: NSSize(width: after.width, height: after.height))
            )
        }
        if let b = cachedBaseNS, let a = cachedAfterFullNS {
            return (b, a)
        }
        if let b = cachedBaseNS {
            return (b, b)
        }
        let fallback = PhotoLUTProcessor.makeCalibrationSampleCGImage(width: 840, height: 520)
        let img = NSImage(cgImage: fallback, size: NSSize(width: fallback.width, height: fallback.height))
        return (img, img)
    }

    // MARK: - Left Fixed Column: Interactive Swipe Canvas + Fixed Queue

    private var leftFixedColumn: some View {
        VStack(spacing: 12) {
            interactivePreviewCard
                .frame(width: leftWidth, height: previewCardHeight)

            mediaQueueCard
                .frame(width: leftWidth, height: queueCardHeight)
        }
    }

    private var interactivePreviewCard: some View {
        let images = currentPreviewNSImages()
        let isVideoMode = (state.dyeMediaMode == .video)
        let lutName = LUTLibrary.shared.lutName(for: state.dyeLUTID)
        let pct = Int((state.dyeLUTIntensity * 100).rounded())
        let badge = state.dyeLUTID == nil ? "未选 LUT" : "\(lutName) · \(pct)%"

        return VStack(spacing: 8) {
            // Fixed single-line header bar
            HStack(spacing: 8) {
                Text(isVideoMode ? "视频帧实时预览" : "照片实时预览")
                    .font(DITFont.semibold(13))
                    .foregroundColor(textPrimary)
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)

                Text(badge)
                    .font(DITFont.medium(10))
                    .foregroundColor(braunOrange)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(braunOrange.opacity(0.10))
                    .clipShape(Capsule())

                Spacer(minLength: 4)

                // Hold-to-Compare Instant Button: press shows original, release snaps back to LUT
                HStack(spacing: 5) {
                    Image(systemName: isHoldingOriginal ? "eye.fill" : "eye")
                        .font(.system(size: 11, weight: .semibold))
                    Text(isHoldingOriginal ? "正在查看原片" : "按住看原图")
                        .font(DITFont.semibold(11))
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                }
                .foregroundColor(isHoldingOriginal ? .white : textPrimary)
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(isHoldingOriginal ? braunOrange : slotFill)
                .clipShape(Capsule())
                .overlay(
                    Capsule().strokeBorder(isHoldingOriginal ? braunOrange : dividerLine, lineWidth: 1)
                )
                .contentShape(Capsule())
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { _ in
                            if !isHoldingOriginal { isHoldingOriginal = true }
                        }
                        .onEnded { _ in
                            isHoldingOriginal = false
                        }
                )

                NanoButton(isVideoMode ? "换视频" : "换样片", variant: .secondary, isEnabled: !currentBusy) {
                    if isVideoMode {
                        state.onPickPreviewVideo?()
                    } else {
                        state.onPickPreviewPhoto?()
                    }
                }
            }
            .frame(height: 30)

            // Fixed 580x298 Swipe Before/After Canvas with 120fps GPU Layer Intensity
            InteractiveLUTCompareCanvas(
                beforeImage: images.before,
                afterFullImage: images.afterFull,
                intensity: state.dyeLUTID == nil ? 0.0 : state.dyeLUTIntensity,
                splitPosition: $splitPosition,
                isHoldingOriginal: isHoldingOriginal,
                width: canvasWidth,
                height: canvasHeight,
                dividerColor: dividerLine,
                braunOrange: braunOrange,
                afterBadgeText: state.dyeLUTID == nil ? "原片" : "LUT \(pct)%"
            )
        }
        .padding(12)
        .ceramicCard(cornerRadius: 12)
    }

    private var mediaQueueCard: some View {
        let isVideo = (state.dyeMediaMode == .video)
        let isEmpty = isVideo ? state.videoDyeItems.isEmpty : state.photoLUTItems.isEmpty

        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Text(isVideo ? "待染色视频队列" : "待染色照片队列")
                    .font(DITFont.semibold(13))
                    .foregroundColor(textPrimary)

                Spacer()

                NanoButton(isVideo ? "添加视频" : "添加照片", systemImage: "plus", variant: .secondary, isEnabled: !currentBusy) {
                    if isVideo { state.onAddVideoDyeFiles?() } else { state.onAddPhotoLUTFiles?() }
                }
                NanoButton("添加目录", systemImage: "folder.badge.plus", variant: .secondary, isEnabled: !currentBusy) {
                    if isVideo { state.onAddVideoDyeFolder?() } else { state.onAddPhotoLUTFolder?() }
                }
                NanoButton("清空", variant: .secondary, isEnabled: !currentBusy && !isEmpty) {
                    if isVideo { state.onClearVideoDyeItems?() } else { state.onClearPhotoLUTItems?() }
                }
            }
            .frame(height: 28)

            ZStack {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(slotFill)
                    .overlay(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .strokeBorder(
                                isDropTargeted ? braunOrange : Color(red: 0.80, green: 0.785, blue: 0.75),
                                style: isEmpty
                                    ? StrokeStyle(lineWidth: 1.5, dash: [6, 5])
                                    : StrokeStyle(lineWidth: 1)
                            )
                    )

                if isEmpty {
                    VStack(spacing: 6) {
                        Image(systemName: isVideo ? "film.stack" : "photo.on.rectangle.angled")
                            .font(.system(size: 20, weight: .medium))
                            .foregroundColor(braunOrange)
                        Text(isVideo ? "拖拽 MP4 / MOV / MXF 视频到此处" : "拖拽 JPG / HEIC / RAW 照片到此处")
                            .font(DITFont.medium(13))
                            .foregroundColor(textPrimary)
                        Text(
                            isVideo
                                ? "套用选中胶片 LUT 无损导出（不改原视频）"
                                : "支持 ARW · CR3 · RAF · RW2 · DNG · JPG · HEIC（完整保留 EXIF）"
                        )
                        .font(DITFont.regular(11))
                        .foregroundColor(textSecondary)
                        .lineLimit(1)
                    }
                    .padding(14)
                } else if isVideo {
                    if state.isSnapshotPreview {
                        VStack(spacing: 6) {
                            ForEach(state.videoDyeItems.prefix(3)) { item in
                                videoQueueRow(item)
                            }
                            Spacer(minLength: 0)
                        }
                        .padding(8)
                    } else {
                        ScrollView {
                            VStack(spacing: 6) {
                                ForEach(state.videoDyeItems) { item in
                                    videoQueueRow(item)
                                }
                            }
                            .padding(8)
                        }
                    }
                } else {
                    if state.isSnapshotPreview {
                        VStack(spacing: 6) {
                            ForEach(state.photoLUTItems.prefix(3)) { item in
                                photoQueueRow(item)
                            }
                            Spacer(minLength: 0)
                        }
                        .padding(8)
                    } else {
                        ScrollView {
                            VStack(spacing: 6) {
                                ForEach(state.photoLUTItems) { item in
                                    photoQueueRow(item)
                                }
                            }
                            .padding(8)
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(
                Group {
                    if !state.isSnapshotPreview {
                        Color.clear.onDrop(of: [UTType.fileURL], isTargeted: $isDropTargeted) { providers in
                            handleDrop(providers: providers, isVideo: isVideo)
                        }
                    }
                }
            )
        }
        .padding(12)
        .ceramicCard(cornerRadius: 12)
    }

    private func photoQueueRow(_ item: PhotoLUTQueueItem) -> some View {
        let dotColor = statusDotColor(item.status)
        let matchesStrategy = PhotoLUTProcessor.matches(url: item.sourceURL, strategy: state.photoLUTStrategy)
        let statusLabel: String = {
            if !matchesStrategy && item.status == .pending { return "策略跳过" }
            switch item.status {
            case .pending: return "等待染色"
            case .running: return "GPU 处理中…"
            case .done: return "已导出"
            case .failed: return item.errorMessage ?? "失败"
            case .cancelled: return "已停止"
            }
        }()

        return HStack(spacing: 9) {
            Circle().fill(dotColor).frame(width: 7.5, height: 7.5)

            Text(item.isRAW ? "RAW" : "JPG")
                .font(DITFont.bold(9.5))
                .foregroundColor(item.isRAW ? braunOrange : statusGreen)
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background((item.isRAW ? braunOrange : statusGreen).opacity(0.12))
                .clipShape(Capsule())

            Text(item.fileName)
                .font(DITFont.medium(12))
                .foregroundColor(matchesStrategy ? textPrimary : textSecondary)
                .lineLimit(1)

            Spacer()

            Text(statusLabel)
                .font(DITFont.regular(11))
                .foregroundColor(item.status == .failed ? alertRed : textSecondary)
                .lineLimit(1)

            if !state.isProcessingPhotos {
                Button(action: { state.onRemovePhotoLUTItem?(item.id) }) {
                    Image(systemName: "xmark")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundColor(textSecondary)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6.5)
        .ceramicCard(cornerRadius: 8)
    }

    private func videoQueueRow(_ item: TranscodeQueueItem) -> some View {
        let dotColor = statusDotColor(item.status)
        let statusLabel: String = {
            switch item.status {
            case .pending: return "等待染色"
            case .running: return String(format: "%.0f%%", item.progress * 100)
            case .done: return "已导出"
            case .failed: return item.errorMessage ?? "失败"
            case .cancelled: return "已停止"
            }
        }()

        return VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 9) {
                Circle().fill(dotColor).frame(width: 7.5, height: 7.5)

                Text("VID")
                    .font(DITFont.bold(9.5))
                    .foregroundColor(braunOrange)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(braunOrange.opacity(0.12))
                    .clipShape(Capsule())

                Text(item.fileName)
                    .font(DITFont.medium(12))
                    .foregroundColor(textPrimary)
                    .lineLimit(1)

                Spacer()

                Text(statusLabel)
                    .font(DITFont.regular(11))
                    .foregroundColor(item.status == .failed ? alertRed : textSecondary)
                    .lineLimit(1)

                if !state.isProcessingVideoDye {
                    Button(action: { state.onRemoveVideoDyeItem?(item.id) }) {
                        Image(systemName: "xmark")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundColor(textSecondary)
                    }
                    .buttonStyle(.plain)
                }
            }

            if item.status == .running || item.status == .done {
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule().fill(Color(red: 0.89, green: 0.88, blue: 0.86))
                        Capsule()
                            .fill(item.status == .done ? statusGreen : braunOrange)
                            .frame(width: max(8, geo.size.width * CGFloat(item.status == .done ? 1.0 : item.progress)))
                    }
                }
                .frame(height: 4)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6.5)
        .ceramicCard(cornerRadius: 8)
    }

    private func statusDotColor(_ status: TranscodeItemStatus) -> Color {
        switch status {
        case .done: return statusGreen
        case .running: return braunOrange
        case .failed: return alertRed
        case .cancelled, .pending: return Color(red: 0.68, green: 0.67, blue: 0.64)
        }
    }

    // MARK: - Right Fixed Column: Mode Switch + 12 Film LUTs + Continuous Intensity + Export

    private var rightFixedColumn: some View {
        VStack(spacing: 10) {
            BraunSegmentedControl(
                items: DyeMediaMode.allCases.map { BraunSegmentItem(value: $0, title: $0.title) },
                selection: state.dyeMediaMode,
                style: .equalWidthTray,
                isDisabled: state.isProcessingPhotos || state.isProcessingVideoDye
            ) { mode in
                state.dyeMediaMode = mode
            }
            .frame(height: 30)

            lutLibraryCard
                .frame(width: rightWidth, height: 274)

            parametersPanel
                .frame(width: rightWidth, height: 170)

            progressCard
                .frame(width: rightWidth, height: 48)

            exportActionRow
                .frame(width: rightWidth, height: 34)
        }
    }

    private var lutLibraryCard: some View {
        let items = state.filteredLUTs

        return VStack(alignment: .leading, spacing: 7) {
            HStack {
                Text("胶片 LUT 库（\(state.availableLUTs.count) 款）")
                    .font(DITFont.semibold(13))
                    .foregroundColor(textPrimary)
                Spacer()
                NanoButton("导入 .cube", systemImage: "square.and.arrow.down", variant: .secondary, isEnabled: !currentBusy) {
                    state.onImportCubeLUT?()
                }
            }

            // Brand filter tabs: 全部 | 富士 | 柯达 | 拍立得 | 自定义
            BraunSegmentedControl(
                items: LUTBrandGroup.allCases.map { BraunSegmentItem(value: $0, title: $0.displayName) },
                selection: state.selectedLUTBrand,
                style: .equalWidthTray,
                isDisabled: currentBusy
            ) { grp in
                state.selectedLUTBrand = grp
            }

            if items.isEmpty {
                VStack(spacing: 4) {
                    Text("暂无外部导入的 .cube LUT")
                        .font(DITFont.medium(12))
                        .foregroundColor(textSecondary)
                    Text("点击右上角「导入 .cube」即可添加第三方胶片曲线")
                        .font(DITFont.regular(10.5))
                        .foregroundColor(textSecondary.opacity(0.8))
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if state.isSnapshotPreview {
                VStack(spacing: 5) {
                    ForEach(items.prefix(4)) { lut in
                        lutRow(lut)
                    }
                    Spacer(minLength: 0)
                }
            } else {
                ScrollView {
                    VStack(spacing: 5) {
                        ForEach(items) { lut in
                            lutRow(lut)
                        }
                    }
                    .padding(.trailing, 2)
                }
            }
        }
        .padding(11)
        .ceramicCard(cornerRadius: 11)
    }

    private func lutRow(_ lut: LUTItem) -> some View {
        let selected = (state.dyeLUTID == lut.id)
        return HStack(spacing: 8) {
            Circle()
                .fill(selected ? braunOrange : Color(red: 0.78, green: 0.77, blue: 0.74))
                .frame(width: 7.5, height: 7.5)

            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 5) {
                    Text(lut.name)
                        .font(selected ? DITFont.semibold(11.5) : DITFont.medium(11.5))
                        .foregroundColor(textPrimary)
                        .lineLimit(1)
                    Text(lut.category)
                        .font(DITFont.medium(9))
                        .foregroundColor(lut.isBuiltIn ? textSecondary : braunOrange)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(slotFill)
                        .clipShape(Capsule())
                }
                Text(lut.subtitle)
                    .font(DITFont.regular(10))
                    .foregroundColor(textSecondary)
                    .lineLimit(1)
            }

            Spacer()

            if !lut.isBuiltIn && !currentBusy {
                Button(action: { state.onDeleteCustomLUT?(lut.id) }) {
                    Image(systemName: "trash")
                        .font(.system(size: 11))
                        .foregroundColor(textSecondary)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 5)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(selected ? braunOrange.opacity(0.08) : slotFill.opacity(0.6))
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(selected ? braunOrange.opacity(0.65) : dividerLine.opacity(0.6), lineWidth: 1)
                )
        )
        .contentShape(Rectangle())
        .onTapGesture {
            if !currentBusy {
                state.dyeLUTID = (selected ? nil : lut.id)
            }
        }
    }

    private var parametersPanel: some View {
        let videoCodecChoices: [TranscodeCodecPreset] = [
            .prores422HQ, .prores422, .prores422LT, .prores4444,
            .vtH265_10bit, .vtH264
        ]
        let videoCodecOptions = videoCodecChoices.map {
            BraunDropdownOption(value: $0, title: $0.displayName, badge: $0.defaultContainer.displayName)
        }
        let videoResOptions = TranscodeResolutionCap.allCases.map {
            BraunDropdownOption(value: $0, title: $0.displayName)
        }
        let pct = Int((state.dyeLUTIntensity * 100).rounded())

        return VStack(alignment: .leading, spacing: 8) {
            // Smooth Continuous Intensity Slider (120fps GPU opacity blending)
            HStack(spacing: 8) {
                Text("LUT 强度")
                    .font(DITFont.medium(11.5))
                    .foregroundColor(textSecondary)
                    .frame(width: 56, alignment: .leading)

                if state.isSnapshotPreview {
                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            Capsule().fill(Color(red: 0.85, green: 0.84, blue: 0.81)).frame(height: 5)
                            Capsule().fill(braunOrange).frame(width: geo.size.width * CGFloat(state.dyeLUTIntensity), height: 5)
                            Circle()
                                .fill(Color.white)
                                .frame(width: 15, height: 15)
                                .overlay(Circle().strokeBorder(braunOrange, lineWidth: 1.5))
                                .offset(x: max(0, geo.size.width * CGFloat(state.dyeLUTIntensity) - 7.5))
                        }
                        .frame(maxHeight: .infinity)
                    }
                    .frame(height: 18)
                } else {
                    Slider(value: $state.dyeLUTIntensity, in: 0.0...1.0)
                        .tint(braunOrange)
                        .disabled(currentBusy)
                }

                Text("\(pct)%")
                    .font(DITFont.semibold(11.5))
                    .foregroundColor(braunOrange)
                    .frame(width: 38, alignment: .trailing)
            }

            if state.dyeMediaMode == .photo {
                HStack {
                    Text("处理策略")
                        .font(DITFont.medium(11.5))
                        .foregroundColor(textSecondary)
                    Spacer()
                    BraunSegmentedControl(
                        items: PhotoLUTTargetStrategy.allCases.map {
                            BraunSegmentItem(value: $0, title: $0.shortLabel)
                        },
                        selection: state.photoLUTStrategy,
                        style: .compactPills,
                        isDisabled: state.isProcessingPhotos
                    ) { strat in
                        state.photoLUTStrategy = strat
                    }
                }

                HStack {
                    Text("导出格式")
                        .font(DITFont.medium(11.5))
                        .foregroundColor(textSecondary)
                    Spacer()
                    BraunSegmentedControl(
                        items: PhotoExportFormat.allCases.map {
                            BraunSegmentItem(value: $0, title: $0.shortName)
                        },
                        selection: state.photoLUTExportFormat,
                        style: .compactPills,
                        isDisabled: state.isProcessingPhotos
                    ) { fmt in
                        state.photoLUTExportFormat = fmt
                    }
                }
            } else {
                HStack(spacing: 8) {
                    Text("视频编码")
                        .font(DITFont.medium(11.5))
                        .foregroundColor(textSecondary)
                        .frame(width: 56, alignment: .leading)

                    BraunDropdown(
                        displayValue: state.videoDyeCodec.displayName,
                        selection: state.videoDyeCodec,
                        options: videoCodecOptions,
                        style: .formField,
                        isDisabled: state.isProcessingVideoDye,
                        isSnapshotPreview: state.isSnapshotPreview,
                        popoverWidth: 295
                    ) { codec in
                        state.selectVideoDyeCodec(codec)
                    }
                }

                HStack(spacing: 8) {
                    Text("封装/大小")
                        .font(DITFont.medium(11.5))
                        .foregroundColor(textSecondary)
                        .frame(width: 56, alignment: .leading)

                    BraunSegmentedControl(
                        items: state.videoDyeCodec.supportedContainers.map {
                            BraunSegmentItem(value: $0, title: $0.displayName)
                        },
                        selection: state.videoDyeContainer,
                        style: .compactPills,
                        isDisabled: state.isProcessingVideoDye
                    ) { c in
                        state.videoDyeContainer = c
                    }

                    Spacer(minLength: 4)

                    BraunDropdown(
                        displayValue: state.videoDyeMaxResolution.displayName,
                        selection: state.videoDyeMaxResolution,
                        options: videoResOptions,
                        style: .formField,
                        isDisabled: state.isProcessingVideoDye,
                        isSnapshotPreview: state.isSnapshotPreview,
                        popoverWidth: 205
                    ) { cap in
                        state.videoDyeMaxResolution = cap
                    }
                }
            }

            HStack(spacing: 8) {
                Text("导出目录")
                    .font(DITFont.medium(11.5))
                    .foregroundColor(textSecondary)
                Text(
                    state.isSnapshotPreview
                        ? (state.dyeMediaMode == .photo ? "~/Desktop/DIT-LUT-Photo" : "~/Desktop/DIT-LUT-Video")
                        : (state.dyeMediaMode == .photo ? state.photoLUTOutputDir.path : state.videoDyeOutputDir.path)
                )
                .font(DITFont.regular(11))
                .foregroundColor(textPrimary)
                .lineLimit(1)
                .truncationMode(.middle)
                Spacer()
                NanoButton("更改", variant: .secondary, isEnabled: !currentBusy) {
                    if state.dyeMediaMode == .photo {
                        state.onPickPhotoLUTOutputDir?()
                    } else {
                        state.onPickVideoDyeOutputDir?()
                    }
                }
                NanoButton("打开", variant: .secondary) {
                    if state.dyeMediaMode == .photo {
                        state.onOpenPhotoLUTOutputDir?()
                    } else {
                        state.onOpenVideoDyeOutputDir?()
                    }
                }
            }
        }
        .padding(11)
        .recessedSlot(cornerRadius: 11)
    }

    private var progressCard: some View {
        let isVideo = (state.dyeMediaMode == .video)
        let statusText = isVideo ? state.videoDyeStatusText : state.photoLUTStatusText
        let progress = isVideo ? state.videoDyeProgress : state.photoLUTProgress

        return VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text(statusText)
                    .font(DITFont.regular(11))
                    .foregroundColor(textSecondary)
                    .lineLimit(1)
                Spacer()
                Text(String(format: "%.0f%%", progress * 100))
                    .font(DITFont.semibold(11.5))
                    .foregroundColor(currentBusy ? braunOrange : textPrimary)
            }
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color(red: 0.88, green: 0.87, blue: 0.845))
                    Capsule()
                        .fill(braunOrange)
                        .frame(width: max(progress > 0 ? 10 : 0, geo.size.width * CGFloat(progress)))
                }
            }
            .frame(height: 7)
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 8)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(windowBg)
                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(dividerLine, lineWidth: 1))
        )
    }

    private var exportActionRow: some View {
        let isVideo = (state.dyeMediaMode == .video)
        return HStack {
            Spacer()
            if currentBusy {
                NanoButton(isVideo ? "停止视频染色" : "停止照片染色", systemImage: "stop.fill", variant: .secondary, fullWidth: false) {
                    if isVideo { state.onCancelVideoDyeBatch?() } else { state.onCancelPhotoLUTBatch?() }
                }
                .frame(width: 240)
            } else {
                let isRerun = isVideo ? state.isVideoDyeRerun : state.isPhotoDyeRerun
                let title = isVideo
                    ? (isRerun ? "重新视频染色导出" : "开始批量视频染色")
                    : (isRerun ? "重新照片染色导出" : "开始批量照片染色")
                let canRun = isVideo ? state.canStartVideoDyeBatch : state.canStartPhotoLUTBatch
                NanoButton(
                    title,
                    systemImage: isRerun ? "arrow.clockwise" : "paintpalette",
                    variant: .primary,
                    isEnabled: canRun,
                    fullWidth: true
                ) {
                    if isVideo { state.onStartVideoDyeBatch?() } else { state.onStartPhotoLUTBatch?() }
                }
                .frame(width: 260)
            }
            Spacer()
        }
    }

    private func handleDrop(providers: [NSItemProvider], isVideo: Bool) -> Bool {
        guard !currentBusy else { return false }
        var urls: [URL] = []
        let group = DispatchGroup()
        for provider in providers {
            if provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
                group.enter()
                provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
                    defer { group.leave() }
                    if let data = item as? Data,
                       let url = URL(dataRepresentation: data, relativeTo: nil) {
                        urls.append(url)
                    } else if let url = item as? URL {
                        urls.append(url)
                    }
                }
            }
        }
        group.notify(queue: .main) {
            if !urls.isEmpty {
                if isVideo {
                    state.onDropVideoDyeURLs?(urls)
                } else {
                    state.onDropPhotoLUTURLs?(urls)
                }
            }
        }
        return true
    }
}

// MARK: - 120fps Interactive Before / After Swipe Canvas

private struct InteractiveLUTCompareCanvas: View {
    let beforeImage: NSImage
    let afterFullImage: NSImage
    let intensity: Double
    @Binding var splitPosition: CGFloat
    let isHoldingOriginal: Bool
    let width: CGFloat
    let height: CGFloat
    let dividerColor: Color
    let braunOrange: Color
    let afterBadgeText: String

    var body: some View {
        let effectiveSplit = isHoldingOriginal ? 1.0 : splitPosition
        let splitX = max(12, min(width - 12, width * effectiveSplit))

        ZStack(alignment: .topLeading) {
            // Base Original Image
            Image(nsImage: beforeImage)
                .resizable()
                .scaledToFill()
                .frame(width: width, height: height)
                .clipped()

            // Graded Layer Blended by GPU Opacity (0% -> 100% LUT at 120fps)
            Image(nsImage: afterFullImage)
                .resizable()
                .scaledToFill()
                .frame(width: width, height: height)
                .clipped()
                .opacity(max(0.0, min(1.0, intensity)))

            // Left "BEFORE" Masked Original Layer
            Image(nsImage: beforeImage)
                .resizable()
                .scaledToFill()
                .frame(width: width, height: height)
                .clipped()
                .mask(
                    HStack(spacing: 0) {
                        Rectangle()
                            .frame(width: isHoldingOriginal ? width : splitX, height: height)
                        Spacer(minLength: 0)
                    }
                )

            // Corner Status Pills
            HStack {
                Text("原片")
                    .font(DITFont.bold(9.5))
                    .foregroundColor(.white)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(Color.black.opacity(0.55))
                    .clipShape(Capsule())

                Spacer()

                if !isHoldingOriginal {
                    Text(afterBadgeText)
                        .font(DITFont.bold(9.5))
                        .foregroundColor(.white)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(braunOrange.opacity(0.90))
                        .clipShape(Capsule())
                }
            }
            .padding(10)

            // Vertical Swipe Split Handle
            if !isHoldingOriginal {
                ZStack {
                    Rectangle()
                        .fill(Color.white.opacity(0.92))
                        .frame(width: 1.5, height: height)
                        .shadow(color: Color.black.opacity(0.35), radius: 2)

                    Circle()
                        .fill(BraunTheme.cardFill)
                        .frame(width: 28, height: 28)
                        .overlay(Circle().strokeBorder(braunOrange, lineWidth: 1.5))
                        .shadow(color: Color.black.opacity(0.28), radius: 4, y: 1.5)
                        .overlay(
                            Image(systemName: "arrow.left.and.right")
                                .font(.system(size: 10, weight: .bold))
                                .foregroundColor(braunOrange)
                        )
                }
                .position(x: splitX, y: height / 2)
            }
        }
        .frame(width: width, height: height)
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(dividerColor, lineWidth: 1)
        )
        .contentShape(Rectangle())
        .drawingGroup(opaque: false, colorMode: .nonLinear)
        .gesture(
            DragGesture(minimumDistance: 0)
                .onChanged { value in
                    let clamped = max(0.03, min(0.97, value.location.x / width))
                    splitPosition = clamped
                }
        )
    }
}
