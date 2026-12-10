import SwiftUI
import AppKit
import UniformTypeIdentifiers
import DITCore

struct TranscodeView: View {
    @ObservedObject var state: AppState
    @State private var isDropTargeted = false
    @State private var thumbCache: [String: NSImage] = [:]

    var body: some View {
        VStack(spacing: 14) {
            scenarioDeckRow

            HStack(alignment: .top, spacing: 16) {
                queueCard
                    .frame(maxWidth: .infinity, maxHeight: .infinity)

                inspectorColumn
                    .frame(width: 452)
                    .frame(maxHeight: .infinity)
            }
            .frame(maxHeight: .infinity)

            bottomThroughputBar
        }
        .padding(20)
    }

    // MARK: - Top Row: 3 Scenario Deck Cards (Proxy / Archive / Delivery)

    private var scenarioDeckRow: some View {
        HStack(spacing: 14) {
            scenarioCard(
                scenario: .proxy,
                en: "Proxy",
                spec: "ProRes Proxy · 1080p · 离线剪辑",
                icon: "film"
            )
            scenarioCard(
                scenario: .archive,
                en: "Archive",
                spec: "ProRes 422 HQ · 原分辨率 · 母版归档",
                icon: "archivebox"
            )
            scenarioCard(
                scenario: .delivery,
                en: "Delivery",
                spec: "HEVC 10-bit · Rec.709 · 甲方审片",
                icon: "paperplane"
            )
        }
    }

    private func scenarioCard(scenario: TranscodeScenario, en: String, spec: String, icon: String) -> some View {
        let active = (state.transcodeOptions.scenario == scenario)
        return Button(action: {
            guard !state.isTranscoding else { return }
            withAnimation(.interactiveSpring(response: 0.22, dampingFraction: 0.82)) {
                state.selectTranscodeScenario(scenario)
            }
        }) {
            HStack(spacing: 12) {
                Image(systemName: icon)
                    .font(.system(size: 15, weight: .medium))
                    .foregroundColor(active ? LinenTheme.clay : LinenTheme.ink2)
                    .frame(width: 38, height: 38)
                    .background(active ? LinenTheme.claySoft : LinenTheme.sunken.opacity(0.75))
                    .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))

                VStack(alignment: .leading, spacing: 2) {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text(scenario.displayName)
                            .font(DITFont.semibold(13.5))
                            .foregroundColor(LinenTheme.ink)
                        Text(en.uppercased())
                            .font(DITFont.medium(9.5))
                            .tracking(1.1)
                            .foregroundColor(LinenTheme.ink3)
                    }
                    Text(spec)
                        .font(DITFont.regular(11.5))
                        .foregroundColor(LinenTheme.ink2)
                        .lineLimit(1)
                }

                Spacer(minLength: 4)

                if active {
                    Circle()
                        .fill(LinenTheme.clay)
                        .frame(width: 8, height: 8)
                }
            }
            .padding(13)
            .frame(maxWidth: .infinity)
            .linenGlassCard(
                cornerRadius: 14,
                borderColor: active ? LinenTheme.clay.opacity(0.65) : nil,
                borderWidth: active ? 1.5 : 1.0,
                maxTilt: 6.5,
                isSnapshotPreview: state.isSnapshotPreview
            )
            .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(.plain)
        .disabled(state.isTranscoding)
    }

    // MARK: - Left Column: Visual Media Queue with 16:9 Thumbnails & Color Flow Tags

    private var queueCard: some View {
        let totalBytes = state.transcodeItems.reduce(Int64(0)) { $0 + $1.fileSizeBytes }

        return VStack(alignment: .leading, spacing: 12) {
            LinenSectionHeader("素材队列", en: "Queue") {
                HStack(spacing: 6) {
                    NanoButton("添加", systemImage: "plus", variant: .secondary, isEnabled: !state.isTranscoding) {
                        state.onAddTranscodeFiles?()
                    }
                    NanoButton("文件夹", systemImage: "folder.badge.plus", variant: .secondary, isEnabled: !state.isTranscoding) {
                        state.onAddTranscodeFolder?()
                    }
                    if !state.transcodeItems.isEmpty {
                        NanoButton("清空", variant: .secondary, isEnabled: !state.isTranscoding) {
                            state.onClearTranscodeItems?()
                        }
                    }
                }
            }

            ZStack {
                if state.transcodeItems.isEmpty {
                    VStack(spacing: 10) {
                        ZStack {
                            Circle()
                                .fill(LinenTheme.surface)
                                .frame(width: 52, height: 52)
                                .shadow(color: LinenTheme.shadow.opacity(0.08), radius: 6, y: 3)
                            Image(systemName: "film.stack")
                                .font(.system(size: 21, weight: .medium))
                                .foregroundColor(LinenTheme.clay)
                        }
                        Text("拖拽需要格式转码或色彩还原的视频到此")
                            .font(DITFont.semibold(13.5))
                            .foregroundColor(LinenTheme.ink)
                        Text("专注 ProRes 全系 / H.265 10-bit / DNxHR / AV1 与全厂商 Log → Rec.709 还原")
                            .font(DITFont.regular(11.5))
                            .foregroundColor(LinenTheme.ink2)
                            .multilineTextAlignment(.center)
                    }
                    .padding(24)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(LinenTheme.sunken.opacity(0.45))
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .strokeBorder(
                                isDropTargeted ? LinenTheme.clay : LinenTheme.line,
                                style: StrokeStyle(lineWidth: 1.3, dash: [5, 4])
                            )
                    )
                } else if state.isSnapshotPreview || state.transcodeItems.count <= 4 {
                    VStack(spacing: 9) {
                        ForEach(state.transcodeItems.prefix(4)) { item in
                            clipRow(item)
                        }
                        Spacer(minLength: 0)
                    }
                } else {
                    ScrollView {
                        LazyVStack(spacing: 9) {
                            ForEach(state.transcodeItems) { item in
                                clipRow(item)
                            }
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(
                Group {
                    if !state.isSnapshotPreview {
                        Color.clear.onDrop(of: [UTType.fileURL], isTargeted: $isDropTargeted) { providers in
                            handleDrop(providers: providers)
                        }
                    }
                }
            )

            if !state.transcodeItems.isEmpty {
                HStack {
                    Text("共 \(state.transcodeItems.count) 段素材 · 总计 \(formatBytes(totalBytes))")
                        .font(DITFont.num(11.5, weight: .regular))
                        .foregroundColor(LinenTheme.ink3)
                    Spacer()
                    Text(state.transcodeOptions.grading.enableCST ? "已启用色彩空间转换" : "原片色彩直通")
                        .font(DITFont.regular(11))
                        .foregroundColor(state.transcodeOptions.grading.enableCST ? LinenTheme.sageText : LinenTheme.ink3)
                }
            }
        }
        .padding(16)
        .linenGlassCard(
            cornerRadius: 16,
            borderColor: isDropTargeted ? LinenTheme.clay : nil,
            maxTilt: 4.0,
            isSnapshotPreview: state.isSnapshotPreview
        )
    }

    private func clipRow(_ item: TranscodeQueueItem) -> some View {
        let sizeStr = formatBytes(item.fileSizeBytes)
        let cstOn = state.transcodeOptions.grading.enableCST
        let srcBadge = state.transcodeOptions.grading.inputSpace.shortBadge
        let dstBadge = state.transcodeOptions.grading.advancedOutputEnabled
            ? state.transcodeOptions.grading.outputSpace.shortBadge
            : "Rec.709"

        let statusText: String = {
            switch item.status {
            case .pending: return "等待中"
            case .running: return String(format: "%.0f%%", item.progress * 100)
            case .done: return "已完成"
            case .failed: return item.errorMessage ?? "失败"
            case .cancelled: return "已停止"
            }
        }()

        return HStack(spacing: 12) {
            clipThumbnailView(for: item.sourceURL, isLog: cstOn)
                .frame(width: 96, height: 54)
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(LinenTheme.hair, lineWidth: 1)
                )

            VStack(alignment: .leading, spacing: 4) {
                Text(item.fileName)
                    .font(DITFont.semibold(12.5))
                    .foregroundColor(LinenTheme.ink)
                    .lineLimit(1)

                Text("\(sizeStr) · \(statusText)")
                    .font(DITFont.num(11, weight: .regular))
                    .foregroundColor(item.status == .failed ? LinenTheme.roseText : LinenTheme.ink3)
                    .lineLimit(1)

                if item.status == .running || item.status == .done {
                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            Capsule().fill(LinenTheme.sunken)
                            Capsule()
                                .fill(item.status == .done ? LinenTheme.sage : LinenTheme.clay)
                                .frame(width: max(8, geo.size.width * CGFloat(item.status == .done ? 1.0 : item.progress)))
                        }
                    }
                    .frame(width: 170, height: 3.5)
                }
            }

            Spacer(minLength: 6)

            HStack(spacing: 5) {
                if cstOn {
                    LinenChip(text: srcBadge, fg: LinenTheme.ochreText, bg: LinenTheme.ochreSoft)
                    Image(systemName: "arrow.right")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundColor(LinenTheme.ink3)
                    LinenChip(text: dstBadge, fg: LinenTheme.sageText, bg: LinenTheme.sageSoft)
                } else {
                    LinenChip(text: "直通", fg: LinenTheme.ink2, bg: LinenTheme.sunken)
                }
            }

            if !state.isTranscoding {
                Button(action: {
                    state.onRemoveTranscodeItem?(item.id)
                }) {
                    Image(systemName: "xmark")
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundColor(LinenTheme.ink3)
                        .frame(width: 20, height: 20)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(8)
        .background(item.status == .running ? LinenTheme.canvas.opacity(0.75) : LinenTheme.canvas.opacity(0.38))
        .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
        .task(id: item.sourceURL.path) {
            await loadThumbnailIfNeeded(for: item.sourceURL)
        }
    }

    @ViewBuilder
    private func clipThumbnailView(for url: URL, isLog: Bool) -> some View {
        if let thumb = thumbCache[url.path] {
            Image(nsImage: thumb)
                .resizable()
                .interpolation(.high)
                .scaledToFill()
        } else if let sample = DITAssets.image(named: "lut_sample_photo") {
            Image(nsImage: sample)
                .resizable()
                .interpolation(.high)
                .scaledToFill()
                .saturation(isLog ? 0.45 : 0.9)
                .contrast(isLog ? 0.72 : 1.0)
        } else {
            LinenTheme.sunken
        }
    }

    private func loadThumbnailIfNeeded(for url: URL) async {
        guard !state.isSnapshotPreview, thumbCache[url.path] == nil else { return }
        guard FileManager.default.fileExists(atPath: url.path) else { return }
        let cg = await Task.detached(priority: .utility) {
            PhotoLUTProcessor.loadPreviewBaseCGImage(sourceURL: url, isVideo: true, maxDimension: 220)
        }.value
        thumbCache[url.path] = NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height))
    }

    // MARK: - Right Column: Color Science Card + Codec 2x2 Card

    private var inspectorColumn: some View {
        VStack(spacing: 14) {
            colorScienceCard
            codecCard
        }
    }

    private var colorScienceCard: some View {
        let inputColorSelection: ColorSpaceProfile? = state.transcodeOptions.grading.enableCST
            ? state.transcodeOptions.grading.inputSpace
            : nil
        let inputColorLabel = inputColorSelection?.shortBadge ?? "保持原片色彩"

        var cstInputSections: [BraunDropdownSection<ColorSpaceProfile?>] = [
            BraunDropdownSection(
                id: "bypass",
                title: "不转换",
                options: [
                    BraunDropdownOption<ColorSpaceProfile?>(value: nil, title: "保持原片色彩（仅转编码/封装）")
                ]
            )
        ]
        for group in ColorSpaceVendorGroup.allCases {
            let profiles = ColorSpaceProfile.profiles(in: group)
            cstInputSections.append(
                BraunDropdownSection(
                    id: group.id,
                    title: group.displayName,
                    options: profiles.map {
                        BraunDropdownOption<ColorSpaceProfile?>(value: $0, title: $0.displayName, badge: $0.shortBadge)
                    }
                )
            )
        }

        let advOutputOptions = ColorSpaceProfile.advancedOutputProfiles.map {
            BraunDropdownOption(value: $0, title: $0.displayName, badge: $0.shortBadge)
        }

        return VStack(alignment: .leading, spacing: 11) {
            LinenSectionHeader("色彩还原", en: "Color") {
                BraunCheckToggle(
                    title: "进阶",
                    isOn: state.transcodeOptions.grading.advancedOutputEnabled,
                    isDisabled: state.isTranscoding || !state.transcodeOptions.grading.enableCST
                ) {
                    state.transcodeOptions.grading.advancedOutputEnabled.toggle()
                    if state.transcodeOptions.grading.advancedOutputEnabled &&
                        state.transcodeOptions.grading.outputSpace == .rec709 {
                        state.transcodeOptions.grading.outputSpace = .redLog3G10
                    }
                }
            }

            HStack(spacing: 9) {
                // Input Node
                VStack(alignment: .leading, spacing: 5) {
                    HStack {
                        Text("输入曲线")
                            .font(DITFont.medium(10.5))
                            .foregroundColor(LinenTheme.ink3)
                        Spacer()
                        LinenChip(
                            text: state.transcodeOptions.grading.enableCST ? "Log 还原" : "原色彩",
                            fg: state.transcodeOptions.grading.enableCST ? LinenTheme.ochreText : LinenTheme.ink2,
                            bg: state.transcodeOptions.grading.enableCST ? LinenTheme.ochreSoft : LinenTheme.sunken
                        )
                    }
                    BraunDropdown(
                        displayValue: inputColorLabel,
                        selection: inputColorSelection,
                        sections: cstInputSections,
                        style: .formField,
                        isDisabled: state.isTranscoding,
                        isSnapshotPreview: state.isSnapshotPreview,
                        popoverWidth: 310
                    ) { picked in
                        if let prof = picked {
                            state.transcodeOptions.grading.enableCST = true
                            state.transcodeOptions.grading.inputSpace = prof
                        } else {
                            state.transcodeOptions.grading.enableCST = false
                            state.transcodeOptions.grading.advancedOutputEnabled = false
                        }
                    }
                }
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(LinenTheme.canvas.opacity(0.68))
                .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))

                Image(systemName: "arrow.right")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundColor(LinenTheme.ink3)

                // Output Node
                VStack(alignment: .leading, spacing: 5) {
                    HStack {
                        Text("目标空间")
                            .font(DITFont.medium(10.5))
                            .foregroundColor(LinenTheme.ink3)
                        Spacer()
                        LinenChip(
                            text: state.transcodeOptions.grading.advancedOutputEnabled ? "进阶" : "标准",
                            fg: LinenTheme.sageText,
                            bg: LinenTheme.sageSoft
                        )
                    }

                    if !state.transcodeOptions.grading.enableCST {
                        HStack {
                            Text("原色彩直通")
                                .font(DITFont.medium(12))
                                .foregroundColor(LinenTheme.ink2)
                            Spacer()
                        }
                        .padding(.horizontal, 11)
                        .frame(height: 32)
                        .background(LinenTheme.sunken.opacity(0.55))
                        .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                    } else if state.transcodeOptions.grading.advancedOutputEnabled {
                        BraunDropdown(
                            displayValue: state.transcodeOptions.grading.outputSpace.shortBadge,
                            selection: state.transcodeOptions.grading.outputSpace,
                            options: advOutputOptions,
                            style: .formField,
                            isDisabled: state.isTranscoding,
                            isSnapshotPreview: state.isSnapshotPreview,
                            popoverWidth: 285
                        ) { outSpace in
                            state.transcodeOptions.grading.outputSpace = outSpace
                        }
                    } else {
                        HStack(spacing: 5) {
                            Circle().fill(LinenTheme.sage).frame(width: 6, height: 6)
                            Text("Rec.709 · Gamma 2.4")
                                .font(DITFont.semibold(12))
                                .foregroundColor(LinenTheme.ink)
                                .lineLimit(1)
                            Spacer()
                        }
                        .padding(.horizontal, 11)
                        .frame(height: 32)
                        .background(LinenTheme.sunken.opacity(0.65))
                        .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                    }
                }
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(LinenTheme.canvas.opacity(0.68))
                .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
            }
        }
        .padding(15)
        .linenGlassCard(
            cornerRadius: 16,
            maxTilt: 5.0,
            isSnapshotPreview: state.isSnapshotPreview
        )
    }

    private var codecCard: some View {
        let categoryPresets = TranscodeCodecPreset.presets(in: state.selectedTranscodeCategory)
        let codecOptions = categoryPresets.map {
            BraunDropdownOption(value: $0, title: $0.displayName, badge: $0.defaultContainer.displayName)
        }
        let containerOptions = state.transcodeOptions.codecPreset.supportedContainers.map {
            BraunDropdownOption(value: $0, title: ".\($0.fileExtension) (\($0.displayName))")
        }
        let resolutionOptions = TranscodeResolutionCap.allCases.map {
            BraunDropdownOption(value: $0, title: $0.displayName)
        }
        let fpsOptions = TranscodeFrameRateCap.allCases.map {
            BraunDropdownOption(value: $0, title: $0.displayName)
        }
        let audioOptions = TranscodeAudioPreset.allCases.map {
            BraunDropdownOption(value: $0, title: $0.displayName)
        }
        let bitrateChoices: [(Int?, String)] = [(nil, "RF 自动"), (10, "10M"), (18, "18M"), (30, "30M"), (50, "50M")]

        return VStack(alignment: .leading, spacing: 11) {
            LinenSectionHeader("编码", en: "Codec")

            BraunSegmentedControl(
                items: TranscodeCategory.allCases.map { BraunSegmentItem(value: $0, title: $0.displayName) },
                selection: state.selectedTranscodeCategory,
                style: .equalWidthTray,
                isDisabled: state.isTranscoding
            ) { cat in
                state.selectTranscodeCategory(cat)
            }

            // 2x2 Spec Grid
            HStack(spacing: 10) {
                labeledField("编码器") {
                    BraunDropdown(
                        displayValue: state.transcodeOptions.codecPreset.shortBadge,
                        selection: state.transcodeOptions.codecPreset,
                        options: codecOptions,
                        style: .formField,
                        isDisabled: state.isTranscoding,
                        isSnapshotPreview: state.isSnapshotPreview,
                        popoverWidth: 315
                    ) { preset in
                        state.selectTranscodeCodec(preset)
                    }
                }

                labeledField("封装") {
                    BraunDropdown(
                        displayValue: ".\(state.transcodeOptions.format.fileExtension)",
                        selection: state.transcodeOptions.format,
                        options: containerOptions,
                        style: .formField,
                        isDisabled: state.isTranscoding || containerOptions.count <= 1,
                        isSnapshotPreview: state.isSnapshotPreview,
                        popoverWidth: 170
                    ) { fmt in
                        state.transcodeOptions.format = fmt
                    }
                }
                .frame(width: 132)
            }

            HStack(spacing: 10) {
                labeledField("分辨率") {
                    BraunDropdown(
                        displayValue: state.transcodeOptions.maxResolution.displayName,
                        selection: state.transcodeOptions.maxResolution,
                        options: resolutionOptions,
                        style: .formField,
                        isDisabled: state.isTranscoding,
                        isSnapshotPreview: state.isSnapshotPreview,
                        popoverWidth: 220
                    ) { cap in
                        state.transcodeOptions.maxResolution = cap
                    }
                }

                labeledField("帧率") {
                    BraunDropdown(
                        displayValue: state.transcodeOptions.targetFPS.displayName,
                        selection: state.transcodeOptions.targetFPS,
                        options: fpsOptions,
                        style: .formField,
                        isDisabled: state.isTranscoding,
                        isSnapshotPreview: state.isSnapshotPreview,
                        popoverWidth: 140
                    ) { fps in
                        state.transcodeOptions.targetFPS = fps
                    }
                }
                .frame(width: 106)

                labeledField("音频") {
                    BraunDropdown(
                        displayValue: state.transcodeOptions.audioPreset.displayName,
                        selection: state.transcodeOptions.audioPreset,
                        options: audioOptions,
                        style: .formField,
                        isDisabled: state.isTranscoding,
                        isSnapshotPreview: state.isSnapshotPreview,
                        popoverWidth: 145
                    ) { aud in
                        state.transcodeOptions.audioPreset = aud
                    }
                }
                .frame(width: 112)
            }

            // Bitrate / Quality control
            if state.transcodeOptions.codecPreset.usesQualityRF {
                VStack(alignment: .leading, spacing: 7) {
                    HStack {
                        Text("码率")
                            .font(DITFont.medium(10.5))
                            .foregroundColor(LinenTheme.ink3)
                        Spacer()
                        Text(
                            state.transcodeOptions.targetBitrateMbps.map { "\($0) Mbps" }
                                ?? "恒定画质 RF \(state.transcodeOptions.qualityRF)"
                        )
                        .font(DITFont.num(11.5, weight: .semibold))
                        .foregroundColor(LinenTheme.ink)
                    }

                    BraunSegmentedControl(
                        items: bitrateChoices.map { BraunSegmentItem(value: $0.0, title: $0.1) },
                        selection: state.transcodeOptions.targetBitrateMbps,
                        style: .equalWidthTray,
                        isDisabled: state.isTranscoding
                    ) { mbps in
                        state.transcodeOptions.targetBitrateMbps = mbps
                    }

                    if state.transcodeOptions.targetBitrateMbps == nil {
                        BraunSegmentedControl(
                            items: [18, 20, 22, 24, 26].map { BraunSegmentItem(value: $0, title: "RF \($0)") },
                            selection: state.transcodeOptions.qualityRF,
                            style: .equalWidthTray,
                            isDisabled: state.isTranscoding
                        ) { rf in
                            state.transcodeOptions.qualityRF = rf
                        }
                    }
                }
            } else {
                HStack(spacing: 6) {
                    Circle().fill(LinenTheme.sage).frame(width: 6, height: 6)
                    Text(state.transcodeOptions.codecPreset.qualityDescription)
                        .font(DITFont.regular(11))
                        .foregroundColor(LinenTheme.ink2)
                        .lineLimit(1)
                    Spacer()
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .background(LinenTheme.canvas.opacity(0.65))
                .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
            }

            Spacer(minLength: 0)
        }
        .padding(15)
        .frame(maxHeight: .infinity, alignment: .top)
        .linenGlassCard(
            cornerRadius: 16,
            maxTilt: 4.5,
            isSnapshotPreview: state.isSnapshotPreview
        )
    }

    private func labeledField<Content: View>(_ label: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label)
                .font(DITFont.medium(10.5))
                .foregroundColor(LinenTheme.ink3)
            content()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: - Bottom Bar: Warm Frosted Oat Throughput Strip + Output Folder + Start CTA

    private var bottomThroughputBar: some View {
        let outFolderName = state.isSnapshotPreview
            ? "DIT-Transcode"
            : state.transcodeOptions.outputDir.lastPathComponent
        let engineLabel = state.transcodeOptions.codecPreset.supportsNativeColorPass
            ? "VideoToolbox 硬件编码 · 双路并行"
            : (state.handBrakeVersion ?? "HandBrakeCLI 引擎")

        return HStack(spacing: 14) {
            Image(systemName: "bolt.fill")
                .font(.system(size: 12))
                .foregroundColor(LinenTheme.clay)

            Text(engineLabel)
                .font(DITFont.medium(12.5))
                .foregroundColor(LinenTheme.ink)
                .lineLimit(1)

            Rectangle()
                .fill(LinenTheme.line)
                .frame(width: 1, height: 15)

            if let fps = state.transcodeFPS {
                Text(String(format: "%.0f fps", fps))
                    .font(DITFont.num(12.5, weight: .semibold))
                    .foregroundColor(LinenTheme.ink)
            }

            Text(String(format: "总进度 %.0f%%", state.transcodeOverallProgress * 100))
                .font(DITFont.num(12, weight: .medium))
                .foregroundColor(state.isTranscoding ? LinenTheme.clay : LinenTheme.ink2)

            if let eta = state.transcodeETA {
                Text("剩余 \(eta)")
                    .font(DITFont.num(12, weight: .regular))
                    .foregroundColor(LinenTheme.ink2)
            } else {
                Text(state.transcodeOverallText)
                    .font(DITFont.regular(11.5))
                    .foregroundColor(LinenTheme.ink2)
                    .lineLimit(1)
            }

            Spacer(minLength: 8)

            HStack(spacing: 5) {
                NanoButton("输出到 \(outFolderName)", systemImage: "folder", variant: .secondary, isEnabled: !state.isTranscoding) {
                    state.onPickTranscodeOutputDir?()
                }
                NanoButton("打开", variant: .secondary) {
                    state.onOpenTranscodeOutputDir?()
                }
            }

            if state.isTranscoding {
                NanoButton("停止转码", systemImage: "stop.fill", variant: .secondary, fullWidth: false) {
                    state.onCancelTranscode?()
                }
            } else {
                NanoButton(
                    state.isTranscodeRerun ? "重新转码" : "开始转码",
                    systemImage: state.isTranscodeRerun ? "arrow.clockwise" : "play.fill",
                    variant: .primary,
                    isEnabled: state.canStartTranscode,
                    fullWidth: false
                ) {
                    state.onStartTranscode?()
                }
            }
        }
        .padding(.horizontal, 18)
        .frame(height: 58)
        .linenGlassCard(
            cornerRadius: 15,
            tint: LinenTheme.sunken,
            tintOpacity: 0.72,
            enableTilt: false,
            isSnapshotPreview: state.isSnapshotPreview
        )
    }

    private func handleDrop(providers: [NSItemProvider]) -> Bool {
        guard !state.isTranscoding else { return false }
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
                state.onDropTranscodeURLs?(urls)
            }
        }
        return true
    }

    private func formatBytes(_ bytes: Int64) -> String {
        let mb = Double(bytes) / 1_000_000.0
        if mb >= 1000 {
            return String(format: "%.2f GB", mb / 1000.0)
        }
        return String(format: "%.1f MB", max(0.1, mb))
    }
}
