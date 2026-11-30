import SwiftUI
import UniformTypeIdentifiers
import DITCore

struct TranscodeView: View {
    @ObservedObject var state: AppState
    @State private var isDropTargeted = false

    private let windowBg = BraunTheme.windowBg
    private let dividerLine = BraunTheme.borderLight
    private let slotFill = BraunTheme.slotFill
    private let cardFill = BraunTheme.cardFill
    private let textPrimary = BraunTheme.textPrimary
    private let textSecondary = BraunTheme.textSecondary
    private let braunOrange = BraunTheme.braunOrange
    private let statusGreen = BraunTheme.statusGreen
    private let alertRed = BraunTheme.alertRed

    var body: some View {
        HStack(alignment: .top, spacing: 0) {
            queueColumn
                .padding(20)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)

            Rectangle()
                .fill(dividerLine)
                .frame(width: 1)
                .padding(.vertical, 16)

            settingsColumn
                .padding(20)
                .frame(width: 432)
                .frame(maxHeight: .infinity, alignment: .top)
        }
    }

    // MARK: - Left Column: Video Queue

    private var queueColumn: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Text("待还原转码视频队列")
                    .font(DITFont.semibold(14))
                    .foregroundColor(textPrimary)

                Spacer()

                NanoButton("添加视频", systemImage: "plus", variant: .secondary, isEnabled: !state.isTranscoding) {
                    state.onAddTranscodeFiles?()
                }
                NanoButton("添加文件夹", systemImage: "folder.badge.plus", variant: .secondary, isEnabled: !state.isTranscoding) {
                    state.onAddTranscodeFolder?()
                }
                NanoButton("清空", variant: .secondary, isEnabled: !state.isTranscoding && !state.transcodeItems.isEmpty) {
                    state.onClearTranscodeItems?()
                }
            }

            ZStack {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(slotFill)
                    .overlay(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .strokeBorder(
                                isDropTargeted ? braunOrange : Color(red: 0.80, green: 0.785, blue: 0.75),
                                style: state.transcodeItems.isEmpty
                                    ? StrokeStyle(lineWidth: 1.5, dash: [6, 5])
                                    : StrokeStyle(lineWidth: 1)
                            )
                    )

                if state.transcodeItems.isEmpty {
                    VStack(spacing: 10) {
                        ZStack {
                            Circle()
                                .fill(cardFill)
                                .frame(width: 54, height: 54)
                                .shadow(color: Color.black.opacity(0.06), radius: 4, y: 2)
                            Image(systemName: "film.stack")
                                .font(.system(size: 22, weight: .medium))
                                .foregroundColor(braunOrange)
                        }
                        Text("拖拽需要格式转码或技术还原的视频到此")
                            .font(DITFont.medium(14))
                            .foregroundColor(textPrimary)
                        Text("专注 ProRes / DNxHR / H.265 编码与 Log → Rec.709 / 中间片色彩空间转换 (CST)")
                            .font(DITFont.regular(11.5))
                            .foregroundColor(textSecondary)
                            .multilineTextAlignment(.center)
                    }
                    .padding(24)
                } else if state.isSnapshotPreview || state.transcodeItems.count <= 5 {
                    VStack(spacing: 8) {
                        ForEach(state.transcodeItems.prefix(5)) { item in
                            queueRow(item)
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(12)
                } else {
                    ScrollView {
                        VStack(spacing: 8) {
                            ForEach(state.transcodeItems) { item in
                                queueRow(item)
                            }
                        }
                        .padding(12)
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
        }
    }

    private func queueRow(_ item: TranscodeQueueItem) -> some View {
        let sizeStr = formatBytes(item.fileSizeBytes)
        let dotColor: Color = {
            switch item.status {
            case .done: return statusGreen
            case .running: return braunOrange
            case .failed: return alertRed
            case .cancelled, .pending: return Color(red: 0.68, green: 0.67, blue: 0.64)
            }
        }()
        let statusText: String = {
            switch item.status {
            case .pending: return "等待中"
            case .running: return String(format: "%.0f%%", item.progress * 100)
            case .done: return "已完成"
            case .failed: return item.errorMessage ?? "失败"
            case .cancelled: return "已停止"
            }
        }()

        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 10) {
                Circle()
                    .fill(dotColor)
                    .frame(width: 8, height: 8)

                VStack(alignment: .leading, spacing: 2) {
                    Text(item.fileName)
                        .font(DITFont.medium(13))
                        .foregroundColor(textPrimary)
                        .lineLimit(1)
                    Text("\(sizeStr) · \(statusText)")
                        .font(DITFont.regular(11))
                        .foregroundColor(item.status == .failed ? alertRed : textSecondary)
                        .lineLimit(1)
                }

                Spacer()

                if !state.isTranscoding {
                    Button(action: {
                        state.onRemoveTranscodeItem?(item.id)
                    }) {
                        Image(systemName: "xmark")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundColor(textSecondary)
                            .padding(5)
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
                .frame(height: 5)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .ceramicCard(cornerRadius: 9)
    }

    // MARK: - Right Column: Technical Transcode & CST Restoration Controls

    private var settingsColumn: some View {
        VStack(alignment: .leading, spacing: 11) {
            engineStatusCard
            parametersPanel
            progressPanel
            Spacer(minLength: 0)
            actionButtons
        }
    }

    private var engineStatusCard: some View {
        let hbReady = (state.handBrakeVersion != nil)
        return HStack(spacing: 10) {
            ZStack {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(braunOrange.opacity(0.12))
                    .frame(width: 32, height: 32)
                Image(systemName: "slider.horizontal.3")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundColor(braunOrange)
            }

            VStack(alignment: .leading, spacing: 2) {
                Text("Apple ProRes GPU + \(state.handBrakeVersion ?? "HandBrakeCLI")")
                    .font(DITFont.semibold(12.5))
                    .foregroundColor(textPrimary)
                    .lineLimit(1)
                Text(HardwareAccelerator.shared.capabilities.detailSummary)
                    .font(DITFont.regular(10.5))
                    .foregroundColor(textSecondary)
                    .lineLimit(1)
            }

            Spacer()

            Circle()
                .fill((state.transcodeOptions.codecPreset.isProRes || hbReady) ? statusGreen : alertRed)
                .frame(width: 8, height: 8)
        }
        .padding(10)
        .ceramicCard(cornerRadius: 10)
    }

    private var parametersPanel: some View {
        let categoryPresets = TranscodeCodecPreset.presets(in: state.selectedTranscodeCategory)
        let codecOptions = categoryPresets.map {
            BraunDropdownOption(value: $0, title: $0.displayName, badge: $0.defaultContainer.displayName)
        }

        let allowedContainers = state.transcodeOptions.codecPreset.supportedContainers
        let resolutionOptions = TranscodeResolutionCap.allCases.map {
            BraunDropdownOption(value: $0, title: $0.displayName)
        }

        // CST Input Sections (nil = keep original color, non-nil = vendor Log profiles)
        let inputColorSelection: ColorSpaceProfile? = state.transcodeOptions.grading.enableCST
            ? state.transcodeOptions.grading.inputSpace
            : nil
        let inputColorLabel = inputColorSelection?.displayName ?? "保持原片色彩 (不转换)"

        var cstInputSections: [BraunDropdownSection<ColorSpaceProfile?>] = [
            BraunDropdownSection(
                id: "bypass",
                title: "不转换",
                options: [
                    BraunDropdownOption<ColorSpaceProfile?>(value: nil, title: "保持原片色彩 (仅转封装/编码)")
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

        return VStack(alignment: .leading, spacing: 10) {
            // 1. Codec Category Tray
            BraunSegmentedControl(
                items: TranscodeCategory.allCases.map { BraunSegmentItem(value: $0, title: $0.displayName) },
                selection: state.selectedTranscodeCategory,
                style: .equalWidthTray,
                isDisabled: state.isTranscoding
            ) { cat in
                state.selectTranscodeCategory(cat)
            }

            // 2. Target Codec Dropdown
            formRow(title: "目标编码") {
                BraunDropdown(
                    displayValue: state.transcodeOptions.codecPreset.displayName,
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

            // 3. Technical Color Space Restoration (CST only — zero LUT clutter)
            formRow(title: "输入色彩") {
                BraunDropdown(
                    displayValue: inputColorLabel,
                    selection: inputColorSelection,
                    sections: cstInputSections,
                    style: .formField,
                    isDisabled: state.isTranscoding,
                    isSnapshotPreview: state.isSnapshotPreview,
                    popoverWidth: 315
                ) { picked in
                    if let prof = picked {
                        state.transcodeOptions.grading.enableCST = true
                        state.transcodeOptions.grading.inputSpace = prof
                    } else {
                        state.transcodeOptions.grading.enableCST = false
                    }
                }
            }

            if state.transcodeOptions.grading.enableCST {
                HStack(spacing: 8) {
                    Text("输出空间")
                        .font(DITFont.medium(12))
                        .foregroundColor(textSecondary)
                        .frame(width: 82, alignment: .leading)

                    if state.transcodeOptions.grading.advancedOutputEnabled {
                        BraunDropdown(
                            displayValue: state.transcodeOptions.grading.outputSpace.displayName,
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
                            Circle().fill(statusGreen).frame(width: 6, height: 6)
                            Text("Rec.709 (标准监看还原)")
                                .font(DITFont.medium(11.5))
                                .foregroundColor(textPrimary)
                                .lineLimit(1)
                            Spacer()
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(cardFill)
                        .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(dividerLine, lineWidth: 1))
                    }

                    BraunCheckToggle(
                        title: "进阶",
                        isOn: state.transcodeOptions.grading.advancedOutputEnabled,
                        isDisabled: state.isTranscoding
                    ) {
                        state.transcodeOptions.grading.advancedOutputEnabled.toggle()
                        if state.transcodeOptions.grading.advancedOutputEnabled &&
                            state.transcodeOptions.grading.outputSpace == .rec709 {
                            state.transcodeOptions.grading.outputSpace = .redLog3G10
                        }
                    }
                }
            } else {
                HStack(spacing: 6) {
                    Circle().fill(Color(red: 0.72, green: 0.71, blue: 0.68)).frame(width: 6, height: 6)
                    Text("需要风格调色请前往左侧「风格染色」；此页仅做格式与技术色彩还原")
                        .font(DITFont.regular(10.5))
                        .foregroundColor(textSecondary)
                        .lineLimit(1)
                    Spacer()
                }
            }

            // 4. Container + Resolution Row
            HStack(spacing: 8) {
                Text("封装 / 分辨率")
                    .font(DITFont.medium(12))
                    .foregroundColor(textSecondary)
                    .frame(width: 82, alignment: .leading)

                BraunSegmentedControl(
                    items: allowedContainers.map { BraunSegmentItem(value: $0, title: $0.displayName) },
                    selection: state.transcodeOptions.format,
                    style: .compactPills,
                    isDisabled: state.isTranscoding
                ) { container in
                    state.transcodeOptions.format = container
                }

                Spacer(minLength: 4)

                BraunDropdown(
                    displayValue: state.transcodeOptions.maxResolution.displayName,
                    selection: state.transcodeOptions.maxResolution,
                    options: resolutionOptions,
                    style: .formField,
                    isDisabled: state.isTranscoding,
                    isSnapshotPreview: state.isSnapshotPreview,
                    popoverWidth: 215
                ) { cap in
                    state.transcodeOptions.maxResolution = cap
                }
            }

            // 5. Conditional Quality Control
            if state.transcodeOptions.codecPreset.usesQualityRF {
                HStack {
                    Text("画质 RF")
                        .font(DITFont.medium(12))
                        .foregroundColor(textSecondary)
                        .frame(width: 82, alignment: .leading)

                    BraunSegmentedControl(
                        items: [18, 20, 22, 24, 26].map { BraunSegmentItem(value: $0, title: "RF \($0)") },
                        selection: state.transcodeOptions.qualityRF,
                        style: .compactPills,
                        isDisabled: state.isTranscoding
                    ) { rf in
                        state.transcodeOptions.qualityRF = rf
                    }
                    Spacer()
                }
            } else {
                HStack(spacing: 6) {
                    Circle().fill(statusGreen).frame(width: 6, height: 6)
                    Text(state.transcodeOptions.codecPreset.qualityDescription)
                        .font(DITFont.regular(10.5))
                        .foregroundColor(textSecondary)
                        .lineLimit(1)
                    Spacer()
                }
            }

            // 6. Output Dir
            HStack(spacing: 8) {
                Text("导出目录")
                    .font(DITFont.medium(12))
                    .foregroundColor(textSecondary)
                Text(state.isSnapshotPreview ? "~/Desktop/DIT-Transcode" : state.transcodeOptions.outputDir.path)
                    .font(DITFont.regular(11))
                    .foregroundColor(textPrimary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer()
                NanoButton("更改", variant: .secondary, isEnabled: !state.isTranscoding) {
                    state.onPickTranscodeOutputDir?()
                }
                NanoButton("打开", variant: .secondary) {
                    state.onOpenTranscodeOutputDir?()
                }
            }
        }
        .padding(13)
        .recessedSlot(cornerRadius: 11)
    }

    private func formRow<Content: View>(title: String, @ViewBuilder content: () -> Content) -> some View {
        HStack(spacing: 8) {
            Text(title)
                .font(DITFont.medium(12))
                .foregroundColor(textSecondary)
                .frame(width: 82, alignment: .leading)
            content()
        }
    }

    private var progressPanel: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack {
                Text(state.transcodeOverallText)
                    .font(DITFont.regular(11.5))
                    .foregroundColor(textSecondary)
                    .lineLimit(1)
                Spacer()
                Text(String(format: "%.0f%%", state.transcodeOverallProgress * 100))
                    .font(DITFont.semibold(12))
                    .foregroundColor(state.isTranscoding ? braunOrange : textPrimary)
            }

            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color(red: 0.88, green: 0.87, blue: 0.845))
                    Capsule()
                        .fill(braunOrange)
                        .frame(width: max(state.transcodeOverallProgress > 0 ? 12 : 0, geo.size.width * CGFloat(state.transcodeOverallProgress)))
                        .animation(.easeOut(duration: 0.2), value: state.transcodeOverallProgress)
                }
            }
            .frame(height: 8)

            if let fps = state.transcodeFPS {
                HStack {
                    Text(String(format: "实时速率：%.1f fps", fps))
                        .font(DITFont.medium(11))
                        .foregroundColor(textPrimary)
                    Spacer()
                    if let eta = state.transcodeETA {
                        Text("预计剩余：\(eta)")
                            .font(DITFont.regular(11))
                            .foregroundColor(textSecondary)
                    }
                }
            }
        }
        .padding(11)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(windowBg)
                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(dividerLine, lineWidth: 1))
        )
    }

    private var actionButtons: some View {
        HStack {
            Spacer()
            if state.isTranscoding {
                NanoButton("停止转码", systemImage: "stop.fill", variant: .secondary, fullWidth: false) {
                    state.onCancelTranscode?()
                }
                .frame(width: 240)
            } else {
                NanoButton(
                    state.isTranscodeRerun ? "重新转码导出" : "开始转码还原",
                    systemImage: state.isTranscodeRerun ? "arrow.clockwise" : "play.fill",
                    variant: .primary,
                    isEnabled: state.canStartTranscode,
                    fullWidth: true
                ) {
                    state.onStartTranscode?()
                }
                .frame(width: 268)
            }
            Spacer()
        }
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
