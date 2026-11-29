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
                .frame(width: 432)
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
                        Text("支持 ProRes 全系 · 全厂商 Log 色彩转换 · LUT 串联 · HandBrake 10-bit")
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

    // MARK: - Right Column: ProRes / CST / LUT / HandBrake Parameters

    private var settingsColumn: some View {
        VStack(alignment: .leading, spacing: 10) {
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
                Image(systemName: "film")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundColor(braunOrange)
            }

            VStack(alignment: .leading, spacing: 2) {
                Text("Apple ProRes GPU + \(state.handBrakeVersion ?? "HandBrakeCLI")")
                    .font(DITFont.semibold(12.5))
                    .foregroundColor(textPrimary)
                    .lineLimit(1)
                Text("16-bit 色彩空间 CST（全厂商 Log）· 3D LUT 串联 · ProRes 4444 XQ")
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
        let lutDisplay = LUTLibrary.shared.lutName(for: state.transcodeOptions.grading.lutID)

        return VStack(alignment: .leading, spacing: 9) {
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

            // 3. Decoupled Color Space Transform (CST): Input Vendor Log -> Rec.709 (or Advanced)
            VStack(alignment: .leading, spacing: 7) {
                let inputLabel = state.transcodeOptions.grading.enableCST
                    ? state.transcodeOptions.grading.inputSpace.displayName
                    : "保持原片色彩 (不转换)"

                braunMenuRow(title: "输入色彩", value: inputLabel) {
                    Button("保持原片色彩 (不转换)") {
                        state.transcodeOptions.grading.enableCST = false
                    }
                    Divider()
                    ForEach(ColorSpaceVendorGroup.allCases) { group in
                        Section(group.displayName) {
                            ForEach(ColorSpaceProfile.profiles(in: group)) { profile in
                                Button(profile.displayName) {
                                    state.transcodeOptions.grading.enableCST = true
                                    state.transcodeOptions.grading.inputSpace = profile
                                }
                            }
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
                            if state.isSnapshotPreview {
                                staticMenuPill(state.transcodeOptions.grading.outputSpace.displayName)
                            } else {
                                Menu {
                                    ForEach(ColorSpaceProfile.advancedOutputProfiles) { outSpace in
                                        Button(outSpace.displayName) {
                                            state.transcodeOptions.grading.outputSpace = outSpace
                                        }
                                    }
                                } label: {
                                    staticMenuPill(state.transcodeOptions.grading.outputSpace.displayName)
                                }
                                .menuStyle(.borderlessButton)
                                .disabled(state.isTranscoding)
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
                            .padding(.horizontal, 9)
                            .padding(.vertical, 5)
                            .background(cardFill)
                            .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(dividerLine, lineWidth: 1))
                        }

                        // "进阶" checkbox pill to unlock RED Log3G10 / DWG / ARRI / ACEScct / cross-vendor Log output
                        Button(action: {
                            if !state.isTranscoding {
                                state.transcodeOptions.grading.advancedOutputEnabled.toggle()
                                if state.transcodeOptions.grading.advancedOutputEnabled &&
                                    state.transcodeOptions.grading.outputSpace == .rec709 {
                                    state.transcodeOptions.grading.outputSpace = .redLog3G10
                                }
                            }
                        }) {
                            HStack(spacing: 4) {
                                Image(systemName: state.transcodeOptions.grading.advancedOutputEnabled ? "checkmark.square.fill" : "square")
                                    .font(.system(size: 11.5))
                                    .foregroundColor(state.transcodeOptions.grading.advancedOutputEnabled ? braunOrange : textSecondary)
                                Text("进阶")
                                    .font(state.transcodeOptions.grading.advancedOutputEnabled ? DITFont.semibold(11) : DITFont.medium(11))
                                    .foregroundColor(state.transcodeOptions.grading.advancedOutputEnabled ? braunOrange : textSecondary)
                            }
                            .padding(.horizontal, 8)
                            .padding(.vertical, 5)
                            .background(cardFill)
                            .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: 7, style: .continuous)
                                    .strokeBorder(state.transcodeOptions.grading.advancedOutputEnabled ? braunOrange.opacity(0.6) : dividerLine, lineWidth: 1)
                            )
                        }
                        .buttonStyle(.plain)
                    }
                }

                // 4. LUT Overlay Row (Shared with LUT Library)
                braunMenuRow(title: "叠加 LUT", value: lutDisplay) {
                    Button("不使用 LUT") {
                        state.transcodeOptions.grading.lutID = nil
                    }
                    Divider()
                    ForEach(state.availableLUTs) { lut in
                        Button("\(lut.name) (\(lut.category))") {
                            state.transcodeOptions.grading.lutID = lut.id
                        }
                    }
                    Divider()
                    Button("导入新的 .cube LUT 文件…") {
                        state.onImportCubeLUT?("transcode")
                    }
                }

                if state.transcodeOptions.grading.hasActiveLUT {
                    HStack(spacing: 8) {
                        Text("LUT 强度")
                            .font(DITFont.medium(11.5))
                            .foregroundColor(textSecondary)
                            .frame(width: 82, alignment: .leading)
                        HStack(spacing: 5) {
                            ForEach([0.4, 0.65, 0.85, 1.0], id: \.self) { val in
                                let active = abs(state.transcodeOptions.grading.lutIntensity - val) < 0.05
                                Button(action: {
                                    if !state.isTranscoding { state.transcodeOptions.grading.lutIntensity = val }
                                }) {
                                    Text("\(Int((val * 100).rounded()))%")
                                        .font(active ? DITFont.semibold(10.5) : DITFont.regular(10.5))
                                        .foregroundColor(active ? .white : textPrimary)
                                        .padding(.horizontal, 9)
                                        .padding(.vertical, 4)
                                        .background(active ? braunOrange : cardFill)
                                        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                                        .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(active ? braunOrange : dividerLine, lineWidth: 1))
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        Spacer()
                    }
                }
            }

            // 5. Container + Resolution Row
            HStack(spacing: 8) {
                Text("封装 / 分辨率")
                    .font(DITFont.medium(12))
                    .foregroundColor(textSecondary)
                    .frame(width: 82, alignment: .leading)

                HStack(spacing: 4) {
                    ForEach(allowedContainers) { container in
                        let selected = (state.transcodeOptions.format == container)
                        Button(action: {
                            if !state.isTranscoding { state.transcodeOptions.format = container }
                        }) {
                            Text(container.displayName)
                                .font(selected ? DITFont.semibold(11) : DITFont.regular(11))
                                .foregroundColor(selected ? .white : textPrimary)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 5)
                                .background(selected ? braunOrange : cardFill)
                                .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                                .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(selected ? braunOrange : dividerLine, lineWidth: 1))
                        }
                        .buttonStyle(.plain)
                    }
                }

                Spacer(minLength: 4)

                if state.isSnapshotPreview {
                    staticMenuPill(state.transcodeOptions.maxResolution.displayName)
                } else {
                    Menu {
                        ForEach(TranscodeResolutionCap.allCases) { cap in
                            Button(cap.displayName) {
                                state.transcodeOptions.maxResolution = cap
                            }
                        }
                    } label: {
                        staticMenuPill(state.transcodeOptions.maxResolution.displayName)
                    }
                    .menuStyle(.borderlessButton)
                    .disabled(state.isTranscoding)
                }
            }

            // 6. Conditional Quality Control (Broadcast profile vs RF pills)
            if state.transcodeOptions.codecPreset.usesQualityRF {
                HStack {
                    Text("画质 RF")
                        .font(DITFont.medium(12))
                        .foregroundColor(textSecondary)
                        .frame(width: 82, alignment: .leading)
                    HStack(spacing: 5) {
                        ForEach([18, 20, 22, 24, 26], id: \.self) { rf in
                            let active = (state.transcodeOptions.qualityRF == rf)
                            Button(action: {
                                if !state.isTranscoding { state.transcodeOptions.qualityRF = rf }
                            }) {
                                Text("RF \(rf)")
                                    .font(active ? DITFont.semibold(10.5) : DITFont.regular(10.5))
                                    .foregroundColor(active ? .white : textPrimary)
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 4)
                                    .background(active ? braunOrange : cardFill)
                                    .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                                    .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(active ? braunOrange : dividerLine, lineWidth: 1))
                            }
                            .buttonStyle(.plain)
                        }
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

            // 7. Output Dir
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

    private func staticMenuPill(_ value: String) -> some View {
        HStack {
            Text(value)
                .font(DITFont.medium(11.5))
                .foregroundColor(textPrimary)
                .lineLimit(1)
                .truncationMode(.middle)
            Spacer()
            Image(systemName: "chevron.up.chevron.down")
                .font(.system(size: 9.5, weight: .medium))
                .foregroundColor(textSecondary)
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 5)
        .background(cardFill)
        .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(dividerLine, lineWidth: 1))
    }

    private func braunMenuRow<MenuContent: View>(title: String, value: String, @ViewBuilder menuContent: () -> MenuContent) -> some View {
        HStack(spacing: 8) {
            Text(title)
                .font(DITFont.medium(12))
                .foregroundColor(textSecondary)
                .frame(width: 82, alignment: .leading)

            if state.isSnapshotPreview {
                staticMenuPill(value)
            } else {
                Menu {
                    menuContent()
                } label: {
                    staticMenuPill(value)
                }
                .menuStyle(.borderlessButton)
                .disabled(state.isTranscoding)
            }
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
