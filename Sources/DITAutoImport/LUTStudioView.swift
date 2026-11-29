import SwiftUI
import AppKit
import UniformTypeIdentifiers
import DITCore

struct LUTStudioView: View {
    @ObservedObject var state: AppState
    @State private var isDropTargeted = false
    @State private var previewMode: Int = 0 // 0: 左右对比, 1: 原图, 2: 套色后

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
            leftWorkbenchColumn
                .padding(20)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)

            Rectangle()
                .fill(dividerLine)
                .frame(width: 1)
                .padding(.vertical, 16)

            rightSettingsColumn
                .padding(20)
                .frame(width: 422)
                .frame(maxHeight: .infinity, alignment: .top)
        }
    }

    // MARK: - Left Column: Live Before/After Preview + Batch Photo Queue

    private var leftWorkbenchColumn: some View {
        VStack(alignment: .leading, spacing: 12) {
            previewCard
            photoQueueSection
        }
    }

    private var previewCard: some View {
        let pair = PhotoLUTProcessor.renderPreviewPair(
            sourceURL: state.previewPhotoURL,
            grading: state.photoLUTGrading
        )
        let lutName = LUTLibrary.shared.lutName(for: state.photoLUTGrading.lutID)
        let activeBadge: String = {
            if state.photoLUTGrading.hasActiveCST {
                return "\(state.photoLUTGrading.inputSpace.shortBadge)→\(state.photoLUTGrading.effectiveOutputSpace.shortBadge) + \(lutName)"
            }
            return "\(lutName) · \(Int((state.photoLUTGrading.lutIntensity * 100).rounded()))%"
        }()

        return VStack(spacing: 8) {
            HStack(spacing: 8) {
                Text("实时 LUT 预览")
                    .font(DITFont.semibold(13.5))
                    .foregroundColor(textPrimary)

                Text(activeBadge)
                    .font(DITFont.medium(10.5))
                    .foregroundColor(braunOrange)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(braunOrange.opacity(0.10))
                    .clipShape(Capsule())

                Spacer()

                HStack(spacing: 4) {
                    previewModePill("左右对比", tag: 0)
                    previewModePill("原图", tag: 1)
                    previewModePill("套色后", tag: 2)
                }

                NanoButton("换样片", variant: .secondary, isEnabled: !state.isProcessingPhotos) {
                    state.onPickPreviewPhoto?()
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
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(cardFill)
                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(dividerLine, lineWidth: 1))
        )
        .shadow(color: Color.black.opacity(0.05), radius: 3, y: 1)
    }

    private func previewModePill(_ title: String, tag: Int) -> some View {
        let active = (previewMode == tag)
        return Button(action: { previewMode = tag }) {
            Text(title)
                .font(active ? DITFont.semibold(10.5) : DITFont.regular(10.5))
                .foregroundColor(active ? .white : textSecondary)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(active ? braunOrange : slotFill)
                .clipShape(Capsule())
        }
        .buttonStyle(.plain)
    }

    private var photoQueueSection: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 8) {
                Text("照片套 LUT 导出队列")
                    .font(DITFont.semibold(13.5))
                    .foregroundColor(textPrimary)

                Spacer()

                NanoButton("添加照片", systemImage: "plus", variant: .secondary, isEnabled: !state.isProcessingPhotos) {
                    state.onAddPhotoLUTFiles?()
                }
                NanoButton("添加目录", systemImage: "folder.badge.plus", variant: .secondary, isEnabled: !state.isProcessingPhotos) {
                    state.onAddPhotoLUTFolder?()
                }
                NanoButton("清空", variant: .secondary, isEnabled: !state.isProcessingPhotos && !state.photoLUTItems.isEmpty) {
                    state.onClearPhotoLUTItems?()
                }
            }

            ZStack {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(slotFill)
                    .overlay(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .strokeBorder(
                                isDropTargeted ? braunOrange : Color(red: 0.80, green: 0.785, blue: 0.75),
                                style: state.photoLUTItems.isEmpty
                                    ? StrokeStyle(lineWidth: 1.5, dash: [6, 5])
                                    : StrokeStyle(lineWidth: 1)
                            )
                    )

                if state.photoLUTItems.isEmpty {
                    VStack(spacing: 8) {
                        Image(systemName: "photo.on.rectangle.angled")
                            .font(.system(size: 24, weight: .medium))
                            .foregroundColor(braunOrange)
                        Text("拖拽 JPG / HEIC / RAW 照片或文件夹到此处")
                            .font(DITFont.medium(13.5))
                            .foregroundColor(textPrimary)
                        Text("支持 ARW · CR3 · RAF · RW2 · DNG · JPG · HEIC（完整保留 EXIF，不改原图）")
                            .font(DITFont.regular(11))
                            .foregroundColor(textSecondary)
                    }
                    .padding(20)
                } else if state.isSnapshotPreview || state.photoLUTItems.count <= 4 {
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
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .onDrop(of: [UTType.fileURL], isTargeted: $isDropTargeted) { providers in
                handleDrop(providers: providers)
            }
        }
    }

    private func photoQueueRow(_ item: PhotoLUTQueueItem) -> some View {
        let dotColor: Color = {
            switch item.status {
            case .done: return statusGreen
            case .running: return braunOrange
            case .failed: return alertRed
            case .cancelled, .pending: return Color(red: 0.68, green: 0.67, blue: 0.64)
            }
        }()
        let matchesStrategy = PhotoLUTProcessor.matches(url: item.sourceURL, strategy: state.photoLUTStrategy)
        let statusLabel: String = {
            if !matchesStrategy && item.status == .pending { return "当前策略跳过" }
            switch item.status {
            case .pending: return "等待套 LUT"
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
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(cardFill)
                .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(dividerLine, lineWidth: 1))
        )
    }

    // MARK: - Right Column: Unified LUT Library + Strategy + Export

    private var rightSettingsColumn: some View {
        VStack(alignment: .leading, spacing: 11) {
            lutLibraryCard
            photoParametersPanel
            progressCard
            Spacer(minLength: 0)
            exportActionRow
        }
    }

    private var lutLibraryCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("LUT 预设库（与视频转码共用）")
                    .font(DITFont.semibold(13))
                    .foregroundColor(textPrimary)
                Spacer()
                NanoButton("导入 .cube", systemImage: "square.and.arrow.down", variant: .secondary, isEnabled: !state.isProcessingPhotos) {
                    state.onImportCubeLUT?("photo")
                }
            }

            let items = state.availableLUTs
            Group {
                if state.isSnapshotPreview || items.count <= 4 {
                    VStack(spacing: 6) {
                        ForEach(items.prefix(5)) { lut in
                            lutRow(lut)
                        }
                    }
                } else {
                    ScrollView {
                        VStack(spacing: 6) {
                            ForEach(items) { lut in
                                lutRow(lut)
                            }
                        }
                    }
                    .frame(height: 174)
                }
            }
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .fill(cardFill)
                .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).strokeBorder(dividerLine, lineWidth: 1))
        )
        .shadow(color: Color.black.opacity(0.05), radius: 3, y: 1)
    }

    private func lutRow(_ lut: LUTItem) -> some View {
        let selected = (state.photoLUTGrading.lutID == lut.id)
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

            if !lut.isBuiltIn && !state.isProcessingPhotos {
                Button(action: { state.onDeleteCustomLUT?(lut.id) }) {
                    Image(systemName: "trash")
                        .font(.system(size: 11))
                        .foregroundColor(textSecondary)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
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
            if !state.isProcessingPhotos {
                state.photoLUTGrading.lutID = (selected ? nil : lut.id)
            }
        }
    }

    private var photoParametersPanel: some View {
        VStack(alignment: .leading, spacing: 9) {
            // Intensity control
            HStack {
                Text("LUT 强度")
                    .font(DITFont.medium(12))
                    .foregroundColor(textSecondary)
                Spacer()
                HStack(spacing: 5) {
                    ForEach([0.4, 0.65, 0.85, 1.0], id: \.self) { val in
                        let active = abs(state.photoLUTGrading.lutIntensity - val) < 0.05
                        Button(action: {
                            if !state.isProcessingPhotos { state.photoLUTGrading.lutIntensity = val }
                        }) {
                            Text("\(Int((val * 100).rounded()))%")
                                .font(active ? DITFont.semibold(11) : DITFont.regular(11))
                                .foregroundColor(active ? .white : textPrimary)
                                .padding(.horizontal, 9)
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

            // JPG / RAW handling strategy
            HStack {
                Text("处理策略")
                    .font(DITFont.medium(12))
                    .foregroundColor(textSecondary)
                Spacer()
                HStack(spacing: 5) {
                    ForEach(PhotoLUTTargetStrategy.allCases) { strat in
                        let active = (state.photoLUTStrategy == strat)
                        Button(action: {
                            if !state.isProcessingPhotos { state.photoLUTStrategy = strat }
                        }) {
                            Text(strat.shortLabel)
                                .font(active ? DITFont.semibold(11) : DITFont.regular(11))
                                .foregroundColor(active ? .white : textPrimary)
                                .padding(.horizontal, 10)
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

            // Export format
            HStack {
                Text("导出格式")
                    .font(DITFont.medium(12))
                    .foregroundColor(textSecondary)
                Spacer()
                HStack(spacing: 5) {
                    ForEach(PhotoExportFormat.allCases) { fmt in
                        let active = (state.photoLUTExportFormat == fmt)
                        Button(action: {
                            if !state.isProcessingPhotos { state.photoLUTExportFormat = fmt }
                        }) {
                            Text(fmt.shortName)
                                .font(active ? DITFont.semibold(11) : DITFont.regular(11))
                                .foregroundColor(active ? .white : textPrimary)
                                .padding(.horizontal, 10)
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

            // Output Dir
            HStack(spacing: 8) {
                Text("导出目录")
                    .font(DITFont.medium(12))
                    .foregroundColor(textSecondary)
                Text(state.isSnapshotPreview ? "~/Desktop/DIT-LUT-Export" : state.photoLUTOutputDir.path)
                    .font(DITFont.regular(11))
                    .foregroundColor(textPrimary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer()
                NanoButton("更改", variant: .secondary, isEnabled: !state.isProcessingPhotos) {
                    state.onPickPhotoLUTOutputDir?()
                }
                NanoButton("打开", variant: .secondary) {
                    state.onOpenPhotoLUTOutputDir?()
                }
            }
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .fill(slotFill)
                .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).strokeBorder(dividerLine, lineWidth: 1))
        )
    }

    private var progressCard: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(state.photoLUTStatusText)
                    .font(DITFont.regular(11))
                    .foregroundColor(textSecondary)
                    .lineLimit(1)
                Spacer()
                Text(String(format: "%.0f%%", state.photoLUTProgress * 100))
                    .font(DITFont.semibold(11.5))
                    .foregroundColor(state.isProcessingPhotos ? braunOrange : textPrimary)
            }
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color(red: 0.88, green: 0.87, blue: 0.845))
                    Capsule()
                        .fill(braunOrange)
                        .frame(width: max(state.photoLUTProgress > 0 ? 10 : 0, geo.size.width * CGFloat(state.photoLUTProgress)))
                }
            }
            .frame(height: 8)
        }
        .padding(11)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(windowBg)
                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(dividerLine, lineWidth: 1))
        )
    }

    private var exportActionRow: some View {
        HStack {
            Spacer()
            if state.isProcessingPhotos {
                NanoButton("停止套色导出", systemImage: "stop.fill", variant: .secondary, fullWidth: false) {
                    state.onCancelPhotoLUTBatch?()
                }
                .frame(width: 240)
            } else {
                NanoButton("开始批量套 LUT 导出", systemImage: "wand.and.stars", variant: .primary, isEnabled: state.canStartPhotoLUTBatch, fullWidth: true) {
                    state.onStartPhotoLUTBatch?()
                }
                .frame(width: 268)
            }
            Spacer()
        }
    }

    private func handleDrop(providers: [NSItemProvider]) -> Bool {
        guard !state.isProcessingPhotos else { return false }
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
                state.onDropPhotoLUTURLs?(urls)
            }
        }
        return true
    }
}
