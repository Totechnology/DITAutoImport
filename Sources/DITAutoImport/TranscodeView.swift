import SwiftUI
import UniformTypeIdentifiers
import DITCore

struct TranscodeView: View {
    @ObservedObject var state: AppState
    @State private var isDropTargeted = false

    private let windowBg = Color(red: 0.957, green: 0.953, blue: 0.937)      // #F4F3EF
    private let dividerLine = Color(red: 0.875, green: 0.867, blue: 0.843)   // #DFDDD7
    private let slotFill = Color(red: 0.925, green: 0.918, blue: 0.898)      // #ECEAE5
    private let cardFill = Color(red: 0.980, green: 0.976, blue: 0.965)      // #FAF9F6
    private let textPrimary = Color(red: 0.114, green: 0.114, blue: 0.122)   // #1D1D1F
    private let textSecondary = Color(red: 0.44, green: 0.43, blue: 0.40)    // #706E67
    private let braunOrange = Color(red: 0.878, green: 0.337, blue: 0.106)   // #E0561B
    private let statusGreen = Color(red: 0.13, green: 0.65, blue: 0.34)
    private let alertRed = Color(red: 0.85, green: 0.22, blue: 0.16)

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
                .frame(width: 428)
                .frame(maxHeight: .infinity, alignment: .top)
        }
    }

    // MARK: - Left Column: Video Queue

    private var queueColumn: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Text("待转码视频队列")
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
                        Text("拖拽视频文件或目录到此处")
                            .font(DITFont.medium(14))
                            .foregroundColor(textPrimary)
                        Text("支持 ProRes 422~4444 XQ · RED Log3G10 / S-Log3 / D-Log · DNxHR · AV1")
                            .font(DITFont.regular(11.5))
                            .foregroundColor(textSecondary)
                            .multilineTextAlignment(.center)
                    }
                    .padding(24)
                } else if state.transcodeItems.count <= 5 {
                    VStack(spacing: 8) {
                        ForEach(state.transcodeItems) { item in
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
            .onDrop(of: [UTType.fileURL], isTargeted: $isDropTargeted) { providers in
                handleDrop(providers: providers)
            }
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
        .background(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(cardFill)
                .overlay(
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .strokeBorder(dividerLine, lineWidth: 1)
                )
        )
        .shadow(color: Color.black.opacity(0.04), radius: 2, y: 1)
    }

    // MARK: - Right Column: ProRes / Log3G10 / HandBrake Parameters

    private var settingsColumn: some View {
        VStack(alignment: .leading, spacing: 11) {
            engineStatusCard
            parametersPanel
            progressPanel
            Spacer(minLength: 2)
            actionButtons
        }
    }

    private var engineStatusCard: some View {
        let hbReady = (state.handBrakeVersion != nil)
        return HStack(spacing: 10) {
            ZStack {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(braunOrange.opacity(0.12))
                    .frame(width: 34, height: 34)
                Image(systemName: "film")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundColor(braunOrange)
            }

            VStack(alignment: .leading, spacing: 2) {
                Text("Apple ProRes GPU + \(state.handBrakeVersion ?? "HandBrakeCLI")")
                    .font(DITFont.semibold(12.5))
                    .foregroundColor(textPrimary)
                    .lineLimit(1)
                Text("支持 ProRes 422~4444 XQ (.mov) · RED Log3G10 / RWG · DNxHR")
                    .font(DITFont.regular(11))
                    .foregroundColor(textSecondary)
                    .lineLimit(1)
            }

            Spacer()

            Circle()
                .fill((state.transcodeOptions.codecPreset.isProRes || hbReady) ? statusGreen : alertRed)
                .frame(width: 8, height: 8)
        }
        .padding(11)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(cardFill)
                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(dividerLine, lineWidth: 1))
        )
        .shadow(color: Color.black.opacity(0.05), radius: 3, y: 1)
    }

    private var parametersPanel: some View {
        let categoryPresets = TranscodeCodecPreset.presets(in: state.selectedTranscodeCategory)
        let allowedContainers = state.transcodeOptions.codecPreset.supportedContainers

        return VStack(alignment: .leading, spacing: 10) {
            // 1. Segmented Codec Category Tabs
            HStack(spacing: 5) {
                ForEach(TranscodeCategory.allCases) { cat in
                    let active = (state.selectedTranscodeCategory == cat)
                    Button(action: {
                        if !state.isTranscoding {
                            state.selectTranscodeCategory(cat)
                        }
                    }) {
                        Text(cat.displayName)
                            .font(active ? DITFont.semibold(11) : DITFont.medium(11))
                            .foregroundColor(active ? .white : textPrimary)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 6)
                            .background(active ? braunOrange : cardFill)
                            .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: 7, style: .continuous)
                                    .strokeBorder(active ? braunOrange : dividerLine, lineWidth: 1)
                            )
                    }
                    .buttonStyle(.plain)
                    .disabled(state.isTranscoding)
                }
            }

            // 2. Codec Preset Selector
            braunMenuRow(title: "目标编码", value: state.transcodeOptions.codecPreset.displayName) {
                ForEach(categoryPresets) { preset in
                    Button(preset.displayName) {
                        state.selectTranscodeCodec(preset)
                    }
                }
            }

            // 3. Color Space / Log3G10 Selector
            braunMenuRow(title: "色彩 / Log3G10", value: state.transcodeOptions.colorTransform.displayName) {
                ForEach(ColorSpaceTransform.allCases) { transform in
                    Button(transform.displayName) {
                        state.transcodeOptions.colorTransform = transform
                        if transform == .customCubeLUT && state.transcodeOptions.customLUTURL == nil {
                            state.onPickCustomLUT?()
                        }
                    }
                }
            }

            if state.transcodeOptions.colorTransform == .customCubeLUT {
                HStack(spacing: 8) {
                    Text("3D LUT")
                        .font(DITFont.medium(12))
                        .foregroundColor(textSecondary)
                    Text(state.transcodeOptions.customLUTURL?.lastPathComponent ?? "未选择 .cube 文件")
                        .font(DITFont.regular(11.5))
                        .foregroundColor(state.transcodeOptions.customLUTURL == nil ? alertRed : textPrimary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Spacer()
                    NanoButton("选择 .cube", variant: .secondary, isEnabled: !state.isTranscoding) {
                        state.onPickCustomLUT?()
                    }
                }
            }

            // 4. Container Pills
            HStack {
                Text("封装格式")
                    .font(DITFont.medium(12.5))
                    .foregroundColor(textSecondary)
                Spacer()
                HStack(spacing: 6) {
                    ForEach(allowedContainers) { container in
                        let selected = (state.transcodeOptions.format == container)
                        Button(action: {
                            if !state.isTranscoding { state.transcodeOptions.format = container }
                        }) {
                            Text(container.displayName)
                                .font(selected ? DITFont.semibold(11.5) : DITFont.regular(11.5))
                                .foregroundColor(selected ? .white : textPrimary)
                                .padding(.horizontal, 14)
                                .padding(.vertical, 5)
                                .background(selected ? braunOrange : cardFill)
                                .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                                        .strokeBorder(selected ? braunOrange : dividerLine, lineWidth: 1)
                                )
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            // 5. Resolution Cap
            braunMenuRow(title: "分辨率上限", value: state.transcodeOptions.maxResolution.displayName) {
                ForEach(TranscodeResolutionCap.allCases) { cap in
                    Button(cap.displayName) {
                        state.transcodeOptions.maxResolution = cap
                    }
                }
            }

            // 6. Conditional Quality Control (Broadcast profile vs RF pills)
            if state.transcodeOptions.codecPreset.usesQualityRF {
                HStack {
                    Text("画质 RF")
                        .font(DITFont.medium(12.5))
                        .foregroundColor(textSecondary)
                    Spacer()
                    HStack(spacing: 5) {
                        ForEach([18, 20, 22, 24, 26], id: \.self) { rf in
                            let active = (state.transcodeOptions.qualityRF == rf)
                            Button(action: {
                                if !state.isTranscoding { state.transcodeOptions.qualityRF = rf }
                            }) {
                                Text("RF \(rf)")
                                    .font(active ? DITFont.semibold(11) : DITFont.regular(11))
                                    .foregroundColor(active ? .white : textPrimary)
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 4)
                                    .background(active ? braunOrange : cardFill)
                                    .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                                            .strokeBorder(active ? braunOrange : dividerLine, lineWidth: 1)
                                    )
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            } else {
                HStack(spacing: 6) {
                    Circle().fill(statusGreen).frame(width: 6, height: 6)
                    Text(state.transcodeOptions.codecPreset.qualityDescription)
                        .font(DITFont.regular(11))
                        .foregroundColor(textSecondary)
                        .lineLimit(1)
                    Spacer()
                }
                .padding(.vertical, 2)
            }

            // 7. Output Dir
            HStack(spacing: 8) {
                Text("导出目录")
                    .font(DITFont.medium(12.5))
                    .foregroundColor(textSecondary)
                Text(state.isSnapshotPreview ? "~/Desktop/DIT-Transcode" : state.transcodeOptions.outputDir.path)
                    .font(DITFont.regular(11.5))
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
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .fill(slotFill)
                .overlay(
                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                        .strokeBorder(
                            LinearGradient(colors: [Color(red: 0.80, green: 0.785, blue: 0.75), Color.white.opacity(0.95)], startPoint: .topLeading, endPoint: .bottomTrailing),
                            lineWidth: 1
                        )
                )
        )
    }

    private func braunMenuRow<MenuContent: View>(title: String, value: String, @ViewBuilder menuContent: () -> MenuContent) -> some View {
        HStack(spacing: 10) {
            Text(title)
                .font(DITFont.medium(12.5))
                .foregroundColor(textSecondary)
                .frame(width: 92, alignment: .leading)

            if state.isSnapshotPreview {
                HStack {
                    Text(value)
                        .font(DITFont.medium(12))
                        .foregroundColor(textPrimary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Spacer()
                    Image(systemName: "chevron.up.chevron.down")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundColor(textSecondary)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(cardFill)
                .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(dividerLine, lineWidth: 1))
            } else {
                Menu {
                    menuContent()
                } label: {
                    HStack {
                        Text(value)
                            .font(DITFont.medium(12))
                            .foregroundColor(textPrimary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Spacer()
                        Image(systemName: "chevron.up.chevron.down")
                            .font(.system(size: 10, weight: .medium))
                            .foregroundColor(textSecondary)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(cardFill)
                    .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(dividerLine, lineWidth: 1))
                }
                .menuStyle(.borderlessButton)
                .disabled(state.isTranscoding)
            }
        }
    }

    private var progressPanel: some View {
        VStack(alignment: .leading, spacing: 8) {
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
            .frame(height: 9)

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
        .padding(12)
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
                NanoButton("开始转码导出", systemImage: "play.fill", variant: .primary, isEnabled: state.canStartTranscode, fullWidth: true) {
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
