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

    // 120fps Dual-stage Metal GPU cache for main preview stage
    @State private var cachedSourceKey: String = ""
    @State private var cachedBaseCG: CGImage?
    @State private var cachedBaseNS: NSImage?

    @State private var cachedLUTKey: String = ""
    @State private var cachedAfterFullNS: NSImage?

    // Live per-LUT graded card thumbnails & filmstrip queue thumbnails
    @State private var lutCardThumbs: [String: NSImage] = [:]
    @State private var lutThumbSourceKey: String = ""
    @State private var queueThumbs: [String: NSImage] = [:]

    // Fixed studio geometry (never stretches or deforms when resizing outer window)
    private let studioWidth: CGFloat = 1044
    private let studioHeight: CGFloat = 636
    private let leftWidth: CGFloat = 626
    private let rightWidth: CGFloat = 402
    private let stageCardHeight: CGFloat = 476
    private let canvasWidth: CGFloat = 576
    private let canvasHeight: CGFloat = 324
    private let filmstripCardHeight: CGFloat = 146

    private var activeMediaURL: URL? {
        state.dyeMediaMode == .photo ? state.previewPhotoURL : state.previewVideoURL
    }

    private var sourceLoadKey: String {
        "\(state.dyeMediaMode.rawValue)|\(activeMediaURL?.path ?? "calibration_sample")"
    }

    private var lutRenderKey: String {
        "\(sourceLoadKey)|\(state.dyeLUTID ?? "none")|\(state.availableLUTs.count)"
    }

    private var currentBusy: Bool {
        state.dyeMediaMode == .photo ? state.isProcessingPhotos : state.isProcessingVideoDye
    }

    var body: some View {
        HStack(alignment: .center, spacing: 16) {
            VStack(spacing: 14) {
                stageCard
                    .frame(width: leftWidth, height: stageCardHeight)

                filmstripQueueCard
                    .frame(width: leftWidth, height: filmstripCardHeight)
            }
            .frame(width: leftWidth, height: studioHeight)

            lutRackCard
                .frame(width: rightWidth, height: studioHeight)
        }
        .frame(width: studioWidth, height: studioHeight)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
        .task(id: lutRenderKey) {
            await refreshMetalPreviewAsync()
        }
    }

    // MARK: - 120fps Two-Stage Metal Cache + Live Graded LUT Grid Thumbnails

    private func refreshMetalPreviewAsync() async {
        guard !state.isSnapshotPreview else { return }
        let mode = state.dyeMediaMode
        let sourceURL = activeMediaURL
        let sKey = sourceLoadKey
        let lutID = state.dyeLUTID
        let lKey = lutRenderKey
        let allLUTs = state.availableLUTs

        let baseCG: CGImage
        if sKey == cachedSourceKey, let existingCG = cachedBaseCG {
            baseCG = existingCG
        } else {
            let loadedCG = await Task.detached(priority: .userInitiated) {
                PhotoLUTProcessor.loadPreviewBaseCGImage(
                    sourceURL: sourceURL,
                    isVideo: mode == .video,
                    maxDimension: 860
                )
            }.value
            if Task.isCancelled { return }
            cachedSourceKey = sKey
            cachedBaseCG = loadedCG
            cachedBaseNS = NSImage(cgImage: loadedCG, size: NSSize(width: loadedCG.width, height: loadedCG.height))
            baseCG = loadedCG
        }

        if lKey != cachedLUTKey || cachedAfterFullNS == nil {
            let afterCG = await Task.detached(priority: .userInitiated) {
                PhotoLUTProcessor.renderFullIntensityLUT(baseCGImage: baseCG, lutID: lutID)
            }.value
            if Task.isCancelled { return }
            cachedLUTKey = lKey
            cachedAfterFullNS = NSImage(cgImage: afterCG, size: NSSize(width: afterCG.width, height: afterCG.height))
        }

        let thumbBatchKey = "\(sKey)|\(allLUTs.count)"
        if lutThumbSourceKey != thumbBatchKey {
            let miniCG = await Task.detached(priority: .utility) {
                PhotoLUTProcessor.loadPreviewBaseCGImage(
                    sourceURL: sourceURL,
                    isVideo: mode == .video,
                    maxDimension: 220
                )
            }.value
            if Task.isCancelled { return }
            var rendered: [String: NSImage] = [:]
            for lut in allLUTs {
                let g = await Task.detached(priority: .utility) {
                    PhotoLUTProcessor.renderFullIntensityLUT(baseCGImage: miniCG, lutID: lut.id)
                }.value
                if Task.isCancelled { return }
                rendered[lut.id] = NSImage(cgImage: g, size: NSSize(width: g.width, height: g.height))
            }
            lutThumbSourceKey = thumbBatchKey
            lutCardThumbs = rendered
        }
    }

    private func currentPreviewNSImages() -> (before: NSImage, afterFull: NSImage) {
        if state.isSnapshotPreview {
            let base = PhotoLUTProcessor.loadPreviewBaseCGImage(
                sourceURL: activeMediaURL,
                isVideo: state.dyeMediaMode == .video,
                maxDimension: 860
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
        let fallback = PhotoLUTProcessor.makeCalibrationSampleCGImage(width: 860, height: 520)
        let img = NSImage(cgImage: fallback, size: NSSize(width: fallback.width, height: fallback.height))
        return (img, img)
    }

    // MARK: - Left Top: ISO Neutral Greige Mat Stage + White-Bordered Photo Print (Zero Tilt Distortion)

    private var stageCard: some View {
        let images = currentPreviewNSImages()
        let isVideoMode = (state.dyeMediaMode == .video)
        let lutName = shortLUTName(LUTLibrary.shared.lutName(for: state.dyeLUTID))
        let pct = Int((state.dyeLUTIntensity * 100).rounded())
        let activeBrandDot = brandAccentColor(
            state.availableLUTs.first(where: { $0.id == state.dyeLUTID })?.brandGroup ?? .kodak
        )

        return VStack(spacing: 0) {
            ZStack {
                LinenTheme.mat

                // Framed print on neutral viewing mat
                InteractiveLUTCompareCanvas(
                    beforeImage: images.before,
                    afterFullImage: images.afterFull,
                    intensity: state.dyeLUTID == nil ? 0.0 : state.dyeLUTIntensity,
                    splitPosition: $splitPosition,
                    isHoldingOriginal: isHoldingOriginal,
                    width: canvasWidth,
                    height: canvasHeight
                )
                .padding(6)
                .background(LinenTheme.paperRim)
                .shadow(color: LinenTheme.shadow.opacity(0.16), radius: 12, y: 6)

                // Floating warm-paper corner badges (zero black)
                VStack {
                    HStack {
                        LinenChip(
                            text: "原图",
                            fg: LinenTheme.ink,
                            bg: LinenTheme.paperRim.opacity(0.92)
                        )
                        Spacer()
                        if !isHoldingOriginal {
                            LinenChip(
                                text: state.dyeLUTID == nil ? "未套用 LUT" : "\(lutName) · \(pct)%",
                                fg: LinenTheme.ink,
                                bg: LinenTheme.paperRim.opacity(0.92),
                                dot: activeBrandDot
                            )
                        }
                    }
                    Spacer()
                }
                .padding(14)
                .allowsHitTesting(false)
            }
            .frame(height: 426)

            // Bottom control bar
            HStack(spacing: 10) {
                BraunSegmentedControl(
                    items: [
                        BraunSegmentItem(value: DyeMediaMode.photo, title: "照片"),
                        BraunSegmentItem(value: DyeMediaMode.video, title: "视频")
                    ],
                    selection: state.dyeMediaMode,
                    style: .compactPills,
                    isDisabled: state.isProcessingPhotos || state.isProcessingVideoDye
                ) { mode in
                    state.dyeMediaMode = mode
                }

                Text("拖动分割线实时对比")
                    .font(DITFont.regular(11.5))
                    .foregroundColor(LinenTheme.ink3)
                    .lineLimit(1)

                Spacer()

                // Instant Hold-to-Compare button (press = original, release = graded)
                HStack(spacing: 5) {
                    Image(systemName: isHoldingOriginal ? "eye.fill" : "eye")
                        .font(.system(size: 11, weight: .medium))
                    Text(isHoldingOriginal ? "原图预览中" : "按住看原图")
                        .font(DITFont.medium(11.5))
                        .lineLimit(1)
                }
                .foregroundColor(isHoldingOriginal ? LinenTheme.hex(0xFCF8F3) : LinenTheme.ink)
                .padding(.horizontal, 12)
                .frame(height: 30)
                .background(isHoldingOriginal ? LinenTheme.clay : LinenTheme.surface)
                .clipShape(Capsule())
                .overlay(
                    Capsule().strokeBorder(isHoldingOriginal ? LinenTheme.clay : LinenTheme.hair, lineWidth: 1)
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
            .padding(.horizontal, 14)
            .frame(height: 50)
            .background(LinenTheme.surface)
        }
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(LinenTheme.hair, lineWidth: 1)
        )
        .shadow(color: LinenTheme.shadow.opacity(0.06), radius: 14, y: 6)
    }

    // MARK: - Left Bottom: Horizontal Filmstrip Queue Tray

    private var filmstripQueueCard: some View {
        let isVideo = (state.dyeMediaMode == .video)
        let isEmpty = isVideo ? state.videoDyeItems.isEmpty : state.photoLUTItems.isEmpty
        let statusLine = isVideo ? state.videoDyeStatusText : state.photoLUTStatusText

        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Text(isVideo ? "视频底片条 (\(state.videoDyeItems.count))" : "照片底片条 (\(state.photoLUTItems.count))")
                    .font(DITFont.semibold(12.5))
                    .foregroundColor(LinenTheme.ink)

                Text(statusLine)
                    .font(DITFont.regular(11))
                    .foregroundColor(LinenTheme.ink3)
                    .lineLimit(1)
                    .truncationMode(.tail)

                Spacer()

                NanoButton("文件夹", systemImage: "folder.badge.plus", variant: .secondary, isEnabled: !currentBusy) {
                    if isVideo { state.onAddVideoDyeFolder?() } else { state.onAddPhotoLUTFolder?() }
                }
                if !isEmpty {
                    NanoButton("清空", variant: .secondary, isEnabled: !currentBusy) {
                        if isVideo { state.onClearVideoDyeItems?() } else { state.onClearPhotoLUTItems?() }
                    }
                }
            }

            Group {
                if state.isSnapshotPreview {
                    filmstripHStack(isVideo: isVideo, isEmpty: isEmpty)
                        .frame(maxWidth: .infinity, alignment: .leading)
                } else {
                    ScrollView(.horizontal, showsIndicators: false) {
                        filmstripHStack(isVideo: isVideo, isEmpty: isEmpty)
                    }
                }
            }
            .frame(height: 68)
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
        .linenGlassCard(
            cornerRadius: 16,
            borderColor: isDropTargeted ? LinenTheme.clay : nil,
            maxTilt: 4.5,
            isSnapshotPreview: state.isSnapshotPreview
        )
    }

    @ViewBuilder
    private func filmstripHStack(isVideo: Bool, isEmpty: Bool) -> some View {
        HStack(spacing: 9) {
            if isVideo {
                ForEach(state.videoDyeItems) { item in
                    filmstripTile(
                        id: item.id,
                        url: item.sourceURL,
                        badge: item.status == .done ? "✓" : "VID",
                        isDone: item.status == .done,
                        isActive: state.previewVideoURL == item.sourceURL,
                        isVideo: true,
                        onSelect: { state.previewVideoURL = item.sourceURL },
                        onRemove: { state.onRemoveVideoDyeItem?(item.id) }
                    )
                }
            } else {
                ForEach(state.photoLUTItems) { item in
                    filmstripTile(
                        id: item.id,
                        url: item.sourceURL,
                        badge: item.status == .done ? "✓" : (item.isRAW ? "RAW" : "JPG"),
                        isDone: item.status == .done,
                        isActive: state.previewPhotoURL == item.sourceURL || (state.previewPhotoURL == nil && state.photoLUTItems.first?.id == item.id),
                        isVideo: false,
                        onSelect: { state.previewPhotoURL = item.sourceURL },
                        onRemove: { state.onRemovePhotoLUTItem?(item.id) }
                    )
                }
            }

            Button(action: {
                guard !currentBusy else { return }
                if isVideo { state.onAddVideoDyeFiles?() } else { state.onAddPhotoLUTFiles?() }
            }) {
                VStack(spacing: 3) {
                    Image(systemName: "plus")
                        .font(.system(size: 13, weight: .medium))
                    Text(isEmpty ? (isVideo ? "拖入或添加视频" : "拖入或添加照片") : "添加")
                        .font(DITFont.medium(10.5))
                }
                .foregroundColor(LinenTheme.ink2)
                .frame(width: isEmpty ? 168 : 88, height: 64)
                .background(LinenTheme.sunken.opacity(0.45))
                .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .strokeBorder(
                            isDropTargeted ? LinenTheme.clay : LinenTheme.line,
                            style: StrokeStyle(lineWidth: 1, dash: [4, 3])
                        )
                )
            }
            .buttonStyle(.plain)
            .disabled(currentBusy)
        }
        .padding(.vertical, 2)
    }

    private func filmstripTile(
        id: UUID,
        url: URL,
        badge: String,
        isDone: Bool,
        isActive: Bool,
        isVideo: Bool,
        onSelect: @escaping () -> Void,
        onRemove: @escaping () -> Void
    ) -> some View {
        ZStack(alignment: .top) {
            Group {
                if let thumb = queueThumbs[url.path] {
                    Image(nsImage: thumb)
                        .resizable()
                        .interpolation(.high)
                        .scaledToFill()
                } else if let sample = DITAssets.image(named: "lut_sample_photo") {
                    Image(nsImage: sample)
                        .resizable()
                        .interpolation(.high)
                        .scaledToFill()
                } else {
                    LinenTheme.sunken
                }
            }
            .frame(width: 98, height: 64)
            .clipped()
            .contentShape(Rectangle())
            .onTapGesture(perform: onSelect)

            HStack {
                Text(badge)
                    .font(DITFont.bold(8.5))
                    .foregroundColor(isDone ? LinenTheme.sageText : LinenTheme.ink)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 1.5)
                    .background((isDone ? LinenTheme.sageSoft : LinenTheme.paperRim).opacity(0.92))
                    .clipShape(Capsule())

                Spacer()

                if !currentBusy {
                    Button(action: onRemove) {
                        Image(systemName: "xmark")
                            .font(.system(size: 8, weight: .bold))
                            .foregroundColor(LinenTheme.ink)
                            .frame(width: 15, height: 15)
                            .background(LinenTheme.paperRim.opacity(0.88))
                            .clipShape(Circle())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(5)
        }
        .frame(width: 98, height: 64)
        .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .strokeBorder(isActive ? LinenTheme.clay : LinenTheme.hair, lineWidth: isActive ? 2 : 1)
        )
        .task(id: url.path) {
            guard !state.isSnapshotPreview, queueThumbs[url.path] == nil else { return }
            guard FileManager.default.fileExists(atPath: url.path) else { return }
            let cg = await Task.detached(priority: .utility) {
                PhotoLUTProcessor.loadPreviewBaseCGImage(sourceURL: url, isVideo: isVideo, maxDimension: 180)
            }.value
            queueThumbs[url.path] = NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height))
        }
    }

    // MARK: - Right Column: 2-Column Visual LUT Cards + Ruler Intensity Fader + Export

    private var lutRackCard: some View {
        let items = state.filteredLUTs
        let pct = Int((state.dyeLUTIntensity * 100).rounded())
        let isVideo = (state.dyeMediaMode == .video)
        let progress = isVideo ? state.videoDyeProgress : state.photoLUTProgress
        let outDirName = state.isSnapshotPreview
            ? (isVideo ? "DIT-LUT-Video" : "DIT-LUT-Photo")
            : (isVideo ? state.videoDyeOutputDir.lastPathComponent : state.photoLUTOutputDir.lastPathComponent)

        let videoCodecChoices: [TranscodeCodecPreset] = [
            .prores422HQ, .prores422, .prores422LT, .prores4444, .vtH265_10bit, .vtH264
        ]
        let videoCodecOptions = videoCodecChoices.map {
            BraunDropdownOption(value: $0, title: $0.displayName, badge: $0.defaultContainer.displayName)
        }
        let videoResOptions = TranscodeResolutionCap.allCases.map {
            BraunDropdownOption(value: $0, title: $0.displayName)
        }

        return VStack(alignment: .leading, spacing: 9) {
            LinenSectionHeader("LUT", en: "Film Looks") {
                NanoButton("导入 .cube", systemImage: "square.and.arrow.down", variant: .secondary, isEnabled: !currentBusy) {
                    state.onImportCubeLUT?()
                }
            }

            BraunSegmentedControl(
                items: LUTBrandGroup.allCases.map { BraunSegmentItem(value: $0, title: $0.displayName) },
                selection: state.selectedLUTBrand,
                style: .equalWidthTray,
                isDisabled: currentBusy
            ) { grp in
                state.selectedLUTBrand = grp
            }

            // 2-Column Visual LUT Cards (each card tilts individually!)
            Group {
                if items.isEmpty {
                    VStack(spacing: 6) {
                        Text("暂无自定义 .cube 胶片曲线")
                            .font(DITFont.medium(12.5))
                            .foregroundColor(LinenTheme.ink2)
                        Text("点击右上角「导入 .cube」即可加载第三方 3D LUT")
                            .font(DITFont.regular(11))
                            .foregroundColor(LinenTheme.ink3)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    let grid = LazyVGrid(
                        columns: [GridItem(.flexible(), spacing: 9), GridItem(.flexible(), spacing: 9)],
                        spacing: 9
                    ) {
                        ForEach(state.isSnapshotPreview ? Array(items.prefix(6)) : items) { lut in
                            visualLUTCard(lut)
                        }
                    }

                    if state.isSnapshotPreview {
                        grid.frame(height: 294, alignment: .top)
                    } else {
                        ScrollView {
                            grid.padding(.vertical, 2)
                        }
                        .frame(height: 294)
                    }
                }
            }

            Rectangle().fill(LinenTheme.hair).frame(height: 1)

            // Ruler-ticked continuous intensity fader (120fps GPU layer opacity)
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("强度")
                        .font(DITFont.semibold(12))
                        .foregroundColor(LinenTheme.ink)
                    Spacer()
                    Text("\(pct)%")
                        .font(DITFont.num(12, weight: .semibold))
                        .foregroundColor(LinenTheme.clay)
                }

                LinenRulerSlider(value: $state.dyeLUTIntensity, isDisabled: currentBusy)

                HStack {
                    ForEach([0, 25, 50, 75, 100], id: \.self) { tick in
                        Text("\(tick)")
                            .font(DITFont.num(9.5, weight: .regular))
                            .foregroundColor(LinenTheme.ink3)
                        if tick < 100 { Spacer() }
                    }
                }
            }

            // Compact export format & destination controls
            if state.dyeMediaMode == .photo {
                HStack(spacing: 6) {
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
                    BraunDropdown(
                        displayValue: state.videoDyeCodec.shortBadge,
                        selection: state.videoDyeCodec,
                        options: videoCodecOptions,
                        style: .formField,
                        isDisabled: state.isProcessingVideoDye,
                        isSnapshotPreview: state.isSnapshotPreview,
                        popoverWidth: 290
                    ) { codec in
                        state.selectVideoDyeCodec(codec)
                    }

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

            HStack(spacing: 6) {
                NanoButton("输出到 \(outDirName)", systemImage: "folder", variant: .secondary, isEnabled: !currentBusy) {
                    if isVideo { state.onPickVideoDyeOutputDir?() } else { state.onPickPhotoLUTOutputDir?() }
                }
                NanoButton("打开", variant: .secondary) {
                    if isVideo { state.onOpenVideoDyeOutputDir?() } else { state.onOpenPhotoLUTOutputDir?() }
                }
                Spacer()
                if currentBusy {
                    Text(String(format: "%.0f%%", progress * 100))
                        .font(DITFont.num(12, weight: .semibold))
                        .foregroundColor(LinenTheme.clay)
                }
            }

            // Primary Export Action
            if currentBusy {
                NanoButton(
                    isVideo ? "停止视频染色" : "停止照片染色",
                    systemImage: "stop.fill",
                    variant: .secondary,
                    fullWidth: true
                ) {
                    if isVideo { state.onCancelVideoDyeBatch?() } else { state.onCancelPhotoLUTBatch?() }
                }
            } else {
                let count = isVideo ? state.videoDyeItems.count : state.photoLUTItems.count
                let isRerun = isVideo ? state.isVideoDyeRerun : state.isPhotoDyeRerun
                let title: String = {
                    if count > 0 {
                        let unit = isVideo ? "段视频" : "张照片"
                        return isRerun ? "重新导出 \(count) \(unit)" : "导出 \(count) \(unit)"
                    }
                    return isVideo ? "导出染色视频" : "导出染色照片"
                }()
                let canRun = isVideo ? state.canStartVideoDyeBatch : state.canStartPhotoLUTBatch
                NanoButton(
                    title,
                    systemImage: isRerun ? "arrow.clockwise" : "square.and.arrow.up",
                    variant: .primary,
                    isEnabled: canRun,
                    fullWidth: true
                ) {
                    if isVideo { state.onStartVideoDyeBatch?() } else { state.onStartPhotoLUTBatch?() }
                }
            }
        }
        .padding(14)
        .frame(height: studioHeight)
        .linenGlassCard(
            cornerRadius: 16,
            enableTilt: false, // Inner 2-column LUT cards have individual see-saw tilt
            isSnapshotPreview: state.isSnapshotPreview
        )
    }

    private func visualLUTCard(_ lut: LUTItem) -> some View {
        let selected = (state.dyeLUTID == lut.id)
        let stripeColor = brandAccentColor(lut.brandGroup)

        return VStack(alignment: .leading, spacing: 0) {
            Group {
                if let thumb = lutCardThumbs[lut.id] {
                    Image(nsImage: thumb)
                        .resizable()
                        .interpolation(.high)
                        .scaledToFill()
                } else if state.isSnapshotPreview {
                    let mini = PhotoLUTProcessor.loadPreviewBaseCGImage(sourceURL: activeMediaURL, isVideo: state.dyeMediaMode == .video, maxDimension: 200)
                    let graded = PhotoLUTProcessor.renderFullIntensityLUT(baseCGImage: mini, lutID: lut.id)
                    Image(nsImage: NSImage(cgImage: graded, size: NSSize(width: graded.width, height: graded.height)))
                        .resizable()
                        .interpolation(.high)
                        .scaledToFill()
                } else if let base = cachedBaseNS ?? DITAssets.image(named: "lut_sample_photo") {
                    Image(nsImage: base)
                        .resizable()
                        .interpolation(.high)
                        .scaledToFill()
                } else {
                    LinenTheme.sunken
                }
            }
            .frame(height: 56)
            .frame(maxWidth: .infinity)
            .clipped()

            HStack(spacing: 7) {
                Capsule()
                    .fill(stripeColor)
                    .frame(width: 3, height: 20)

                VStack(alignment: .leading, spacing: 1) {
                    Text(shortLUTName(lut.name))
                        .font(selected ? DITFont.semibold(11) : DITFont.medium(11))
                        .foregroundColor(LinenTheme.ink)
                        .lineLimit(1)
                    Text(lut.category)
                        .font(DITFont.regular(9.5))
                        .foregroundColor(LinenTheme.ink3)
                        .lineLimit(1)
                }

                Spacer(minLength: 0)

                if !lut.isBuiltIn && !currentBusy {
                    Button(action: { state.onDeleteCustomLUT?(lut.id) }) {
                        Image(systemName: "trash")
                            .font(.system(size: 10))
                            .foregroundColor(LinenTheme.ink3)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 5.5)
            .background(LinenTheme.surface.opacity(0.92))
        }
        .linenGlassCard(
            cornerRadius: 11,
            tint: LinenTheme.surface,
            tintOpacity: 0.9,
            borderColor: selected ? LinenTheme.clay : LinenTheme.hair,
            borderWidth: selected ? 2.0 : 1.0,
            maxTilt: 10.0,
            isSnapshotPreview: state.isSnapshotPreview
        )
        .contentShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
        .onTapGesture {
            guard !currentBusy else { return }
            withAnimation(.easeOut(duration: 0.14)) {
                state.dyeLUTID = (selected ? nil : lut.id)
            }
        }
    }

    private func shortLUTName(_ raw: String) -> String {
        raw
            .replacingOccurrences(of: " · 开源", with: "")
            .replacingOccurrences(of: "Fuji ", with: "")
            .replacingOccurrences(of: "Kodak ", with: "")
    }

    private func brandAccentColor(_ group: LUTBrandGroup) -> Color {
        switch group {
        case .kodak:    return LinenTheme.hex(0xD8A651) // Warm Kodak Gold
        case .fujifilm: return LinenTheme.hex(0x8FAE95) // Muted Fuji Sage
        case .polaroid: return LinenTheme.hex(0xC9B48E) // Warm Polaroid Sand
        case .custom, .all: return LinenTheme.clay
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

// MARK: - Smooth 120fps Warm Clay Intensity Fader

private struct LinenRulerSlider: View {
    @Binding var value: Double
    let isDisabled: Bool

    var body: some View {
        GeometryReader { geo in
            let w = max(1, geo.size.width)
            let clamped = max(0.0, min(1.0, value))
            let xPos = w * CGFloat(clamped)

            ZStack(alignment: .leading) {
                Capsule()
                    .fill(LinenTheme.sunken)
                    .frame(height: 4)

                Capsule()
                    .fill(LinenTheme.clay)
                    .frame(width: max(4, xPos), height: 4)

                Circle()
                    .fill(LinenTheme.surface)
                    .frame(width: 16, height: 16)
                    .overlay(Circle().strokeBorder(LinenTheme.clay, lineWidth: 2))
                    .shadow(color: LinenTheme.shadow.opacity(0.18), radius: 2, y: 1)
                    .offset(x: max(0, min(w - 16, xPos - 8)))
            }
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { drag in
                        guard !isDisabled else { return }
                        value = Double(max(0.0, min(1.0, drag.location.x / w)))
                    }
            )
        }
        .frame(height: 18)
        .opacity(isDisabled ? 0.5 : 1.0)
    }
}

// MARK: - 120fps Interactive Before / After Swipe Canvas (Zero Black Shadows or Badges)

private struct InteractiveLUTCompareCanvas: View {
    let beforeImage: NSImage
    let afterFullImage: NSImage
    let intensity: Double
    @Binding var splitPosition: CGFloat
    let isHoldingOriginal: Bool
    let width: CGFloat
    let height: CGFloat

    var body: some View {
        let effectiveSplit = isHoldingOriginal ? 1.0 : splitPosition
        let splitX = max(14, min(width - 14, width * effectiveSplit))

        ZStack(alignment: .topLeading) {
            Image(nsImage: beforeImage)
                .resizable()
                .interpolation(.high)
                .scaledToFill()
                .frame(width: width, height: height)
                .clipped()

            Image(nsImage: afterFullImage)
                .resizable()
                .interpolation(.high)
                .scaledToFill()
                .frame(width: width, height: height)
                .clipped()
                .opacity(max(0.0, min(1.0, intensity)))

            Image(nsImage: beforeImage)
                .resizable()
                .interpolation(.high)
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

            if !isHoldingOriginal {
                ZStack {
                    Rectangle()
                        .fill(LinenTheme.paperRim)
                        .frame(width: 2, height: height)
                        .shadow(color: LinenTheme.shadow.opacity(0.28), radius: 2)

                    Circle()
                        .fill(LinenTheme.paperRim)
                        .frame(width: 30, height: 30)
                        .shadow(color: LinenTheme.shadow.opacity(0.26), radius: 5, y: 2)
                        .overlay(
                            Image(systemName: "arrow.left.and.right")
                                .font(.system(size: 10.5, weight: .bold))
                                .foregroundColor(LinenTheme.ink2)
                        )
                }
                .position(x: splitX, y: height / 2)
            }
        }
        .frame(width: width, height: height)
        .clipped()
        .contentShape(Rectangle())
        .drawingGroup(opaque: false, colorMode: .nonLinear)
        .gesture(
            DragGesture(minimumDistance: 0)
                .onChanged { value in
                    splitPosition = max(0.03, min(0.97, value.location.x / width))
                }
        )
    }
}
