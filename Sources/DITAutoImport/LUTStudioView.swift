import SwiftUI
import AppKit
import UniformTypeIdentifiers
import DITCore

struct LUTStudioView: View {
    @ObservedObject var state: AppState
    @State private var isDropTargeted = false
    @State private var previewMode: Int = 0 // 0: 左右对比, 1: 原片, 2: 染色后

    // Cached async preview state (fixes Bug A: zero main-thread CIContext decoding during UI redraws)
    @State private var cachedSourceKey: String = ""
    @State private var cachedBaseCG: CGImage?
    @State private var cachedBeforeCG: CGImage?
    @State private var cachedAfterCG: CGImage?

    private let windowBg = BraunTheme.windowBg
    private let dividerLine = BraunTheme.borderLight
    private let slotFill = BraunTheme.slotFill
    private let cardFill = BraunTheme.cardFill
    private let textPrimary = BraunTheme.textPrimary
    private let textSecondary = BraunTheme.textSecondary
    private let braunOrange = BraunTheme.braunOrange
    private let statusGreen = BraunTheme.statusGreen
    private let alertRed = BraunTheme.alertRed

    private var activeMediaURL: URL? {
        state.dyeMediaMode == .photo ? state.previewPhotoURL : state.previewVideoURL
    }

    private var previewRenderKey: String {
        let mode = state.dyeMediaMode.rawValue
        let path = activeMediaURL?.path ?? "calibration_sample"
        let lut = state.dyeLUTID ?? "none"
        let pct = Int((state.dyeLUTIntensity * 100).rounded())
        return "\(mode)|\(path)|\(lut)|\(pct)"
    }

    private var currentBusy: Bool {
        state.dyeMediaMode == .photo ? state.isProcessingPhotos : state.isProcessingVideoDye
    }

    var body: some View {
        HStack(alignment: .top, spacing: 0) {
            leftWorkbenchColumn
                .padding(20)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)

            Rectangle()
                .fill(dividerLine)
                .frame(width: 1)
                .padding(.vertical, 16)

            rightSettingsColumn
                .padding(20)
                .frame(width: 432)
                .frame(maxHeight: .infinity, alignment: .top)
        }
        .task(id: previewRenderKey) {
            await refreshPreviewAsync()
        }
    }

    private func refreshPreviewAsync() async {
        guard !state.isSnapshotPreview else { return }
        let mode = state.dyeMediaMode
        let sourceURL = activeMediaURL
        let grading = state.dyeGradingConfig
        let srcKey = "\(mode.rawValue)|\(sourceURL?.path ?? "sample")"

        let base: CGImage
        if srcKey == cachedSourceKey, let existing = cachedBaseCG {
            base = existing
        } else {
            let loaded = await Task.detached(priority: .userInitiated) {
                PhotoLUTProcessor.loadPreviewBaseCGImage(
                    sourceURL: sourceURL,
                    isVideo: mode == .video,
                    maxDimension: 520
                )
            }.value
            if Task.isCancelled { return }
            cachedSourceKey = srcKey
            cachedBaseCG = loaded
            base = loaded
        }

        let pair = await Task.detached(priority: .userInitiated) {
            PhotoLUTProcessor.renderPreviewPair(baseCGImage: base, grading: grading)
        }.value
        if Task.isCancelled { return }
        cachedBeforeCG = pair.before
        cachedAfterCG = pair.after
    }

    private func currentPreviewImages() -> (before: CGImage, after: CGImage) {
        if state.isSnapshotPreview {
            let base = PhotoLUTProcessor.loadPreviewBaseCGImage(
                sourceURL: activeMediaURL,
                isVideo: state.dyeMediaMode == .video,
                maxDimension: 520
            )
            return PhotoLUTProcessor.renderPreviewPair(baseCGImage: base, grading: state.dyeGradingConfig)
        }
        if let b = cachedBeforeCG, let a = cachedAfterCG {
            return (b, a)
        }
        let fallback = PhotoLUTProcessor.makeCalibrationSampleCGImage(width: 520, height: 320)
        return (fallback, fallback)
    }

    // MARK: - Left Column: Live Before/After Preview + Active Dye Queue

    private var leftWorkbenchColumn: some View {
        VStack(alignment: .leading, spacing: 12) {
            previewCard
            mediaQueueSection
        }
    }

    private var previewCard: some View {
        let pair = currentPreviewImages()
        let lutName = LUTLibrary.shared.lutName(for: state.dyeLUTID)
        let badge = state.dyeLUTID == nil
            ? "未选 LUT"
            : "\(lutName) · \(Int((state.dyeLUTIntensity * 100).rounded()))%"
        let isVideoMode = (state.dyeMediaMode == .video)

        return VStack(spacing: 8) {
            HStack(spacing: 8) {
                Text(isVideoMode ? "视频帧 LUT 预览" : "照片实时 LUT 预览")
                    .font(DITFont.semibold(13.5))
                    .foregroundColor(textPrimary)

                Text(badge)
                    .font(DITFont.medium(10))
                    .foregroundColor(braunOrange)
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(braunOrange.opacity(0.10))
                    .clipShape(Capsule())

                Spacer()

                BraunSegmentedControl(
                    items: [
                        BraunSegmentItem(value: 0, title: "左右对比"),
                        BraunSegmentItem(value: 1, title: isVideoMode ? "原帧" : "原图"),
                        BraunSegmentItem(value: 2, title: "染色后")
                    ],
                    selection: previewMode,
                    style: .compactPills
                ) { mode in
                    previewMode = mode
                }

                NanoButton(isVideoMode ? "换视频" : "换样片", variant: .secondary, isEnabled: !currentBusy) {
                    if isVideoMode {
                        state.onPickPreviewVideo?()
                    } else {
                        state.onPickPreviewPhoto?()
                    }
                }
            }

            GeometryReader { geo in
                ZStack {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(Color.black.opacity(0.06))

                    if previewMode == 0 {
                        HStack(spacing: 2) {
                            ZStack(alignment: .topLeading) {
                                Image(nsImage: NSImage(cgImage: pair.before, size: .zero))
                                    .resizable()
                                    .scaledToFill()
                                    .frame(width: (geo.size.width - 2) / 2, height: geo.size.height)
                                    .clipped()
                                Text("BEFORE")
                                    .font(DITFont.bold(9.5))
                                    .foregroundColor(.white)
                                    .padding(.horizontal, 7)
                                    .padding(.vertical, 3)
                                    .background(Color.black.opacity(0.55))
                                    .clipShape(Capsule())
                                    .padding(8)
                            }
                            ZStack(alignment: .topTrailing) {
                                Image(nsImage: NSImage(cgImage: pair.after, size: .zero))
                                    .resizable()
                                    .scaledToFill()
                                    .frame(width: (geo.size.width - 2) / 2, height: geo.size.height)
                                    .clipped()
                                Text("AFTER")
                                    .font(DITFont.bold(9.5))
                                    .foregroundColor(.white)
                                    .padding(.horizontal, 7)
                                    .padding(.vertical, 3)
                                    .background(braunOrange.opacity(0.92))
                                    .clipShape(Capsule())
                                    .padding(8)
                            }
                        }
                    } else if previewMode == 1 {
                        Image(nsImage: NSImage(cgImage: pair.before, size: .zero))
                            .resizable()
                            .scaledToFill()
                            .frame(width: geo.size.width, height: geo.size.height)
                            .clipped()
                    } else {
                        Image(nsImage: NSImage(cgImage: pair.after, size: .zero))
                            .resizable()
                            .scaledToFill()
                            .frame(width: geo.size.width, height: geo.size.height)
                            .clipped()
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(dividerLine, lineWidth: 1)
                )
            }
            .frame(height: 186)
        }
        .padding(12)
        .ceramicCard(cornerRadius: 12)
    }

    private var mediaQueueSection: some View {
        let isVideo = (state.dyeMediaMode == .video)
        let isEmpty = isVideo ? state.videoDyeItems.isEmpty : state.photoLUTItems.isEmpty

        return VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 8) {
                Text(isVideo ? "待染色视频队列" : "待染色照片队列")
                    .font(DITFont.semibold(13.5))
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

            ZStack {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(slotFill)
                    .overlay(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .strokeBorder(
                                isDropTargeted ? braunOrange : Color(red: 0.80, green: 0.785, blue: 0.75),
                                style: isEmpty
                                    ? StrokeStyle(lineWidth: 1.5, dash: [6, 5])
                                    : StrokeStyle(lineWidth: 1)
                            )
                    )

                if isEmpty {
                    VStack(spacing: 8) {
                        Image(systemName: isVideo ? "film.stack" : "photo.on.rectangle.angled")
                            .font(.system(size: 24, weight: .medium))
                            .foregroundColor(braunOrange)
                        Text(isVideo ? "拖拽 MP4 / MOV / MXF 视频或目录到此处" : "拖拽 JPG / HEIC / RAW 照片或文件夹到此处")
                            .font(DITFont.medium(13.5))
                            .foregroundColor(textPrimary)
                        Text(
                            isVideo
                                ? "纯净风格染色输出 · 可直接渲染标准/已还原素材，不修改源文件"
                                : "支持 ARW · CR3 · RAF · RW2 · DNG · JPG · HEIC（完整保留 EXIF，不改原图）"
                        )
                        .font(DITFont.regular(11))
                        .foregroundColor(textSecondary)
                        .multilineTextAlignment(.center)
                    }
                    .padding(20)
                } else if isVideo {
                    if state.isSnapshotPreview || state.videoDyeItems.count <= 4 {
                        VStack(spacing: 7) {
                            ForEach(state.videoDyeItems.prefix(4)) { item in
                                videoQueueRow(item)
                            }
                            Spacer(minLength: 0)
                        }
                        .padding(10)
                    } else {
                        ScrollView {
                            VStack(spacing: 7) {
                                ForEach(state.videoDyeItems) { item in
                                    videoQueueRow(item)
                                }
                            }
                            .padding(10)
                        }
                    }
                } else {
                    if state.isSnapshotPreview || state.photoLUTItems.count <= 4 {
                        VStack(spacing: 7) {
                            ForEach(state.photoLUTItems.prefix(4)) { item in
                                photoQueueRow(item)
                            }
                            Spacer(minLength: 0)
                        }
                        .padding(10)
                    } else {
                        ScrollView {
                            VStack(spacing: 7) {
                                ForEach(state.photoLUTItems) { item in
                                    photoQueueRow(item)
                                }
                            }
                            .padding(10)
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
    }

    private func photoQueueRow(_ item: PhotoLUTQueueItem) -> some View {
        let dotColor = statusDotColor(item.status)
        let matchesStrategy = PhotoLUTProcessor.matches(url: item.sourceURL, strategy: state.photoLUTStrategy)
        let statusLabel: String = {
            if !matchesStrategy && item.status == .pending { return "当前策略跳过" }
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
                .font(DITFont.medium(12.5))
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
        .padding(.horizontal, 11)
        .padding(.vertical, 7)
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

        return VStack(alignment: .leading, spacing: 5) {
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
                    .font(DITFont.medium(12.5))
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
                .frame(height: 4.5)
            }
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 7)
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

    // MARK: - Right Column: Mode Switch + LUT Library + Format Controls + CTA

    private var rightSettingsColumn: some View {
        VStack(alignment: .leading, spacing: 10) {
            BraunSegmentedControl(
                items: DyeMediaMode.allCases.map { BraunSegmentItem(value: $0, title: $0.title) },
                selection: state.dyeMediaMode,
                style: .equalWidthTray,
                isDisabled: state.isProcessingPhotos || state.isProcessingVideoDye
            ) { mode in
                state.dyeMediaMode = mode
            }

            lutLibraryCard
            parametersPanel
            progressCard
            Spacer(minLength: 0)
            exportActionRow
        }
    }

    private var lutLibraryCard: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack {
                Text("创意 LUT 风格库（照片 · 视频通用）")
                    .font(DITFont.semibold(13))
                    .foregroundColor(textPrimary)
                Spacer()
                NanoButton("导入 .cube", systemImage: "square.and.arrow.down", variant: .secondary, isEnabled: !currentBusy) {
                    state.onImportCubeLUT?()
                }
            }

            let items = state.availableLUTs
            Group {
                if state.isSnapshotPreview || items.count <= 4 {
                    VStack(spacing: 5.5) {
                        ForEach(items.prefix(5)) { lut in
                            lutRow(lut)
                        }
                    }
                } else {
                    ScrollView {
                        VStack(spacing: 5.5) {
                            ForEach(items) { lut in
                                lutRow(lut)
                            }
                        }
                    }
                    .frame(height: 158)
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
                .frame(width: 8, height: 8)

            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 5) {
                    Text(lut.name)
                        .font(selected ? DITFont.semibold(12) : DITFont.medium(12))
                        .foregroundColor(textPrimary)
                        .lineLimit(1)
                    Text(lut.category)
                        .font(DITFont.medium(9.5))
                        .foregroundColor(lut.isBuiltIn ? textSecondary : braunOrange)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(slotFill)
                        .clipShape(Capsule())
                }
                Text(lut.subtitle)
                    .font(DITFont.regular(10.5))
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
        .padding(.horizontal, 10)
        .padding(.vertical, 5.5)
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

        return VStack(alignment: .leading, spacing: 9) {
            // Shared LUT Intensity
            HStack {
                Text("LUT 强度")
                    .font(DITFont.medium(12))
                    .foregroundColor(textSecondary)
                Spacer()
                BraunSegmentedControl(
                    items: [0.4, 0.65, 0.85, 1.0].map {
                        BraunSegmentItem(value: $0, title: "\(Int(($0 * 100).rounded()))%")
                    },
                    selection: state.dyeLUTIntensity,
                    style: .compactPills,
                    isDisabled: currentBusy
                ) { val in
                    state.dyeLUTIntensity = val
                }
            }

            if state.dyeMediaMode == .photo {
                HStack {
                    Text("处理策略")
                        .font(DITFont.medium(12))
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
                        .font(DITFont.medium(12))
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
                        .font(DITFont.medium(12))
                        .foregroundColor(textSecondary)
                        .frame(width: 66, alignment: .leading)

                    BraunDropdown(
                        displayValue: state.videoDyeCodec.displayName,
                        selection: state.videoDyeCodec,
                        options: videoCodecOptions,
                        style: .formField,
                        isDisabled: state.isProcessingVideoDye,
                        isSnapshotPreview: state.isSnapshotPreview,
                        popoverWidth: 300
                    ) { codec in
                        state.selectVideoDyeCodec(codec)
                    }
                }

                HStack(spacing: 8) {
                    Text("封装/分辨率")
                        .font(DITFont.medium(12))
                        .foregroundColor(textSecondary)
                        .frame(width: 66, alignment: .leading)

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
                        popoverWidth: 210
                    ) { cap in
                        state.videoDyeMaxResolution = cap
                    }
                }
            }

            // Output Dir
            HStack(spacing: 8) {
                Text("导出目录")
                    .font(DITFont.medium(12))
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

        return VStack(alignment: .leading, spacing: 6) {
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
            .frame(height: 8)

            if isVideo, let fps = state.videoDyeFPS {
                HStack {
                    Text(String(format: "实时速率：%.1f fps", fps))
                        .font(DITFont.medium(11))
                        .foregroundColor(textPrimary)
                    Spacer()
                    if let eta = state.videoDyeETA {
                        Text("预计剩余：\(eta)")
                            .font(DITFont.regular(11))
                            .foregroundColor(textSecondary)
                    }
                }
            }
        }
        .padding(10.5)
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
                .frame(width: 268)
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
