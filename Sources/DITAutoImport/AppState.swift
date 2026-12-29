import Foundation
import AVFoundation
import QuartzCore
import SwiftUI
import DITCore

extension ScanResult: Identifiable {
    public var id: String { rootPath }
}

enum AppTab: String, CaseIterable, Identifiable {
    case ditImport
    case transcode
    case lutStudio

    var id: String { rawValue }

    var title: String {
        switch self {
        case .ditImport: return "导卡"
        case .transcode: return "转码"
        case .lutStudio: return "LUT"
        }
    }

    var systemImage: String {
        switch self {
        case .ditImport: return "sdcard"
        case .transcode: return "film.stack"
        case .lutStudio: return "camera.filters"
        }
    }
}

enum DyeMediaMode: String, CaseIterable, Identifiable {
    case photo
    case video

    var id: String { rawValue }

    var title: String {
        switch self {
        case .photo: return "照片染色"
        case .video: return "视频染色"
        }
    }
}

enum TranscodeItemStatus: String {
    case pending
    case running
    case done
    case failed
    case cancelled
}

struct TranscodeQueueItem: Identifiable {
    let id: UUID
    let sourceURL: URL
    let fileName: String
    let fileSizeBytes: Int64
    var status: TranscodeItemStatus
    var progress: Double
    var outputPath: String?
    var errorMessage: String?

    init(
        id: UUID = UUID(),
        sourceURL: URL,
        fileName: String? = nil,
        fileSizeBytes: Int64 = 0,
        status: TranscodeItemStatus = .pending,
        progress: Double = 0.0,
        outputPath: String? = nil,
        errorMessage: String? = nil
    ) {
        self.id = id
        self.sourceURL = sourceURL
        self.fileName = fileName ?? sourceURL.lastPathComponent
        self.fileSizeBytes = fileSizeBytes
        self.status = status
        self.progress = progress
        self.outputPath = outputPath
        self.errorMessage = errorMessage
    }
}

struct PhotoLUTQueueItem: Identifiable {
    let id: UUID
    let sourceURL: URL
    let fileName: String
    let fileSizeBytes: Int64
    let isRAW: Bool
    var status: TranscodeItemStatus
    var outputPath: String?
    var errorMessage: String?

    init(
        id: UUID = UUID(),
        sourceURL: URL,
        fileSizeBytes: Int64 = 0,
        status: TranscodeItemStatus = .pending,
        outputPath: String? = nil,
        errorMessage: String? = nil
    ) {
        self.id = id
        self.sourceURL = sourceURL
        self.fileName = sourceURL.lastPathComponent
        self.fileSizeBytes = fileSizeBytes
        self.isRAW = PhotoLUTProcessor.isRAWImage(sourceURL)
        self.status = status
        self.outputPath = outputPath
        self.errorMessage = errorMessage
    }
}

@MainActor
final class AppState: ObservableObject {
    static let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "3.6.0"
    static let versionLabel = version.split(separator: ".").prefix(2).joined(separator: ".")

    var isSnapshotPreview: Bool = false
    @Published var activeTab: AppTab = .ditImport {
        didSet {
            if isLivePreviewSelected { isLivePreviewSelected = false }
            if isSettingsSelected { isSettingsSelected = false }
        }
    }

    // Shared Creative LUT Library Cache
    @Published var availableLUTs: [LUTItem] = LUTLibrary.shared.allLUTs()

    // Tab 1: DIT Import State
    @Published var recognizedScans: [ScanResult] = []
    @Published var selectedScanPaths: Set<String> = []
    @Published var unrecognizedDevices: [String] = []
    @Published var usbHint: String?
    @Published var bannerNotice: String?

    @Published var noteText: String = ""
    @Published var destURL: URL = DestinationBookmarkStore.defaultDesktopURL
    @Published var extraDestURLs: [URL] = []
    @Published var destinationPresets: [DestinationPreset] = DestinationPresetStore.shared.list()
    @Published var activeDestinationPresetID: UUID? = nil
    @Published var hashAlgorithm: HashAlgorithm = .md5
    @Published var showSavePresetBar: Bool = false
    @Published var newPresetName: String = ""
    @Published var lastSavedURL: URL?

    // Report Sheet & Persistent Offload Reports
    @Published var showReportSheet: Bool = false
    @Published var reportRecords: [OffloadReportRecord] = OffloadReportStore.shared.allRecords()

    // Live Circular Progress Gauge & Real-Time Speed Telemetry
    @Published var copyDestCount: Int = 1
    @Published var perDestProgress: [Double] = [0]
    @Published var perDestSpeedMBps: [Double] = [0]
    @Published var totalSpeedMBps: Double = 0
    @Published var copyRetryCount: Int = 0

    // Tab 1: Modal Video Export Mode Confirmation (triggered when clicking "导入" if card contains videos)
    @Published var showImportModeSheet: Bool = false
    @Published var importVideoExportMode: VideoImportExportMode = .originalOnly
    @Published var importTranscodeCodec: TranscodeCodecPreset = .vtH265_10bit
    /// `nil` means auto-detect per card (`scan.detectedVideoColorSpace`); non-nil overrides input Log. Output is always Rec.709.
    @Published var importVideoColorOverride: ColorSpaceProfile? = nil
    @Published var isRestoringVideosOnImport: Bool = false
    @Published var importRestoreProgress: Double = 0.0

    @Published var isJobRunning: Bool = false
    @Published var currentStage: JobStatus = .pending
    @Published var currentJobTitle: String = ""
    @Published var copiedCount: Int = 0
    @Published var totalFiles: Int = 0
    @Published var verifiedCount: Int = 0
    @Published var liveCompleted: Int = 0
    @Published var liveTotal: Int = 0
    @Published var statusMessage: String = "支持 Sony · DJI · Canon · Fujifilm · Panasonic 自动识别"

    /// Session-only completed/failed tasks (disappear when app restarts)
    @Published var history: [TaskHistoryEntry] = []
    /// Persistent interrupted/resumable jobs (survive app restarts)
    @Published var resumableJobs: [JobJournal] = []
    @Published var launchAtLoginEnabled: Bool = false

    // Device / card naming sheet state
    @Published var renamingScan: ScanResult?
    @Published var aliasInputText: String = ""
    @Published var aliasScope: AliasScope = .cardOnly

    // Tab 2: Technical Transcode & Color Space Restoration (CST only)
    @Published var selectedTranscodeCategory: TranscodeCategory = .prores
    @Published var transcodeItems: [TranscodeQueueItem] = []
    @Published var transcodeOptions: TranscodeOptions = TranscodeOptions()
    @Published var handBrakeVersion: String? = HandBrakeLocator.engineVersion()
    @Published var isTranscoding: Bool = false
    @Published var transcodeOverallProgress: Double = 0.0
    @Published var transcodeOverallText: String = "支持 Apple ProRes 全系 · 全厂商 Log 技术色彩还原 (CST)"
    @Published var transcodeFPS: Double?
    @Published var transcodeETA: String?

    // Tab 3: Fixed-Canvas LUT Studio (12 Built-in Film LUTs + Swipe Preview + GPU Opacity Blending)
    @Published var dyeMediaMode: DyeMediaMode = .photo
    @Published var selectedLUTBrand: LUTBrandGroup = .all
    @Published var dyeLUTID: String? = LUTLibrary.defaultBuiltInID
    @Published var dyeLUTIntensity: Double = 0.85

    // Tab 3 - Photo Queue
    @Published var photoLUTItems: [PhotoLUTQueueItem] = []
    @Published var photoLUTStrategy: PhotoLUTTargetStrategy = .jpgOnly
    @Published var photoLUTExportFormat: PhotoExportFormat = .jpegHigh
    @Published var photoLUTOutputDir: URL = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Desktop/DIT-LUT-Photo", isDirectory: true)
    @Published var isProcessingPhotos: Bool = false
    @Published var photoLUTProgress: Double = 0.0
    @Published var photoLUTStatusText: String = "添加 JPG / HEIC / RAW 照片后即可套用 LUT 无损导出"
    @Published var previewPhotoURL: URL?

    // Tab 3 - Video Queue
    @Published var videoDyeItems: [TranscodeQueueItem] = []
    @Published var videoDyeCodec: TranscodeCodecPreset = .prores422HQ
    @Published var videoDyeContainer: TranscodeContainer = .mov
    @Published var videoDyeMaxResolution: TranscodeResolutionCap = .original
    @Published var videoDyeOutputDir: URL = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Desktop/DIT-LUT-Video", isDirectory: true)
    @Published var isProcessingVideoDye: Bool = false
    @Published var videoDyeProgress: Double = 0.0
    @Published var videoDyeFPS: Double?
    @Published var videoDyeETA: String?
    @Published var videoDyeStatusText: String = "添加 MP4 / MOV / MXF 视频后即可套用 LUT 渲染导出"
    @Published var previewVideoURL: URL?

    // Tab 4 · Live studio
    lazy var studio = LiveStudio()
    @Published var isLivePreviewSelected = false {
        didSet {
            guard oldValue != isLivePreviewSelected else { return }
            if isLivePreviewSelected {
                if isSettingsSelected { isSettingsSelected = false }
                onRefreshLiveCameras?()
            } else if !studio.locked && !studio.recording && studio.outputs.isEmpty {
                onStopLivePreview?()
            }
        }
    }
    @Published var isSettingsSelected = false {
        didSet {
            guard oldValue != isSettingsSelected else { return }
            if isSettingsSelected {
                if isLivePreviewSelected { isLivePreviewSelected = false }
                reportRecords = OffloadReportStore.shared.allRecords()
            }
        }
    }
    @Published var liveCameraSources: [LiveCameraSource] = []
    @Published var liveCameraStatus: LiveCameraPreviewStatus = .idle
    /// Current signal geometry; drives the 16:9 fill / 9:16 portrait layout switch.
    @Published var liveVideoGeometry: LiveVideoGeometry = .landscape16x9
    /// Whether the clean output window (OBS / 抖音直播助手 capture source) is open.
    @Published var isLiveOutputWindowOpen: Bool = false

    var onRefreshLiveCameras: (() -> Void)?
    var onStopLivePreview: (() -> Void)?

    // Callbacks (Tab 1)
    var onStartImport: (([ScanResult], String, URL, [URL], HashAlgorithm, VideoImportExportMode, TranscodeCodecPreset, ColorSpaceProfile?) -> Void)?
    var onCancelImportRestore: (() -> Void)?
    var onPickManualSource: (() -> Void)?
    var onPickDestination: (() -> Void)?
    var onAddExtraDestination: (() -> Void)?
    var onRemoveExtraDestination: ((Int) -> Void)?
    var onSaveDestinationPreset: ((String) -> Void)?
    var onApplyDestinationPreset: ((DestinationPreset) -> Void)?
    var onDeleteDestinationPreset: ((UUID) -> Void)?
    var onExportTaskReportPDF: (([OffloadReportRecord], String) -> Void)?
    var onExportWeeklyReportPDF: (() -> Void)?
    var onOpenLogs: (() -> Void)?
    var onToggleLaunchAtLogin: (() -> Void)?
    var onRefreshVolumes: (() -> Void)?
    var onRenameDevice: ((ScanResult, String, AliasScope) -> Void)?
    var onClearDeviceAlias: ((ScanResult) -> Void)?
    var onResumeInterruptedJob: ((JobJournal) -> Void)?
    var onDeleteResumableJob: ((JobJournal) -> Void)?
    var onDeleteHistoryEntry: ((UUID) -> Void)?
    var onClearAllTaskRecords: (() -> Void)?

    // Callbacks (Tab 2)
    var onAddTranscodeFiles: (() -> Void)?
    var onAddTranscodeFolder: (() -> Void)?
    var onDropTranscodeURLs: (([URL]) -> Void)?
    var onRemoveTranscodeItem: ((UUID) -> Void)?
    var onClearTranscodeItems: (() -> Void)?
    var onPickTranscodeOutputDir: (() -> Void)?
    var onOpenTranscodeOutputDir: (() -> Void)?
    var onStartTranscode: (() -> Void)?
    var onCancelTranscode: (() -> Void)?

    // Callbacks (Tab 3 - LUT Studio)
    var onImportCubeLUT: (() -> Void)?
    var onDeleteCustomLUT: ((String) -> Void)?

    var onAddPhotoLUTFiles: (() -> Void)?
    var onAddPhotoLUTFolder: (() -> Void)?
    var onDropPhotoLUTURLs: (([URL]) -> Void)?
    var onRemovePhotoLUTItem: ((UUID) -> Void)?
    var onClearPhotoLUTItems: (() -> Void)?
    var onPickPhotoLUTOutputDir: (() -> Void)?
    var onOpenPhotoLUTOutputDir: (() -> Void)?
    var onPickPreviewPhoto: (() -> Void)?
    var onStartPhotoLUTBatch: (() -> Void)?
    var onCancelPhotoLUTBatch: (() -> Void)?

    var onAddVideoDyeFiles: (() -> Void)?
    var onAddVideoDyeFolder: (() -> Void)?
    var onDropVideoDyeURLs: (([URL]) -> Void)?
    var onRemoveVideoDyeItem: ((UUID) -> Void)?
    var onClearVideoDyeItems: (() -> Void)?
    var onPickVideoDyeOutputDir: (() -> Void)?
    var onOpenVideoDyeOutputDir: (() -> Void)?
    var onPickPreviewVideo: (() -> Void)?
    var onStartVideoDyeBatch: (() -> Void)?
    var onCancelVideoDyeBatch: (() -> Void)?

    init() {
        let last = DestinationBookmarkStore.lastSelectedURL()
        if let last = last,
           last.standardizedFileURL.path != DestinationBookmarkStore.defaultDesktopURL.standardizedFileURL.path {
            self.lastSavedURL = last
        }
        self.history = HistoryStore.shared.recent()
        self.resumableJobs = JournalStore.listInterruptedJobs()
    }

    var sanitizedNote: String {
        NoteSanitizer.sanitize(noteText)
    }

    var sanitizedAliasInput: String {
        NoteSanitizer.sanitize(aliasInputText)
    }

    var selectedScans: [ScanResult] {
        recognizedScans.filter { selectedScanPaths.contains($0.rootPath) }
    }

    var selectedVideoCount: Int {
        selectedScans.reduce(0) { $0 + $1.videoFilesCount }
    }

    var selectedRegularVideoCount: Int {
        selectedScans.reduce(0) { $0 + $1.nonLiveVideoFilesCount }
    }

    var filteredLUTs: [LUTItem] {
        switch selectedLUTBrand {
        case .all: return availableLUTs
        case .custom: return availableLUTs.filter { !$0.isBuiltIn }
        default: return availableLUTs.filter { $0.brandGroup == selectedLUTBrand }
        }
    }

    var importDetectedColorSummary: String {
        if let override = importVideoColorOverride {
            return override == .rec709 ? "手动：标准 Rec.709" : "手动：\(override.shortBadge)"
        }
        let scans = selectedScans
        if scans.isEmpty { return "自动识别" }
        let distinctSpaces = Set(scans.map(\.detectedVideoColorSpace))
        if distinctSpaces.count == 1, let first = scans.first {
            return first.detectedVideoColorSpace == .rec709
                ? "自动 · Rec.709"
                : "自动 · \(first.detectedVideoColorSpace.shortBadge)"
        }
        return "自动 · 多卡匹配"
    }

    var allDestURLs: [URL] {
        [destURL] + extraDestURLs
    }

    var preflightResult: PreflightCheckResult? {
        let scans = selectedScans
        guard !scans.isEmpty else { return nil }
        let checks = Preflight.checkMultiple(scans: scans, destRoots: allDestURLs)
        if let firstFailIdx = checks.firstIndex(where: { !$0.ok }) {
            let fail = checks[firstFailIdx]
            let tag = firstFailIdx == 0 ? "主盘 A" : "备盘 \(firstFailIdx == 1 ? "B" : "C\(firstFailIdx)")"
            return PreflightCheckResult(
                ok: false,
                requiredBytes: fail.requiredBytes,
                availableBytes: fail.availableBytes,
                deficitBytes: fail.deficitBytes,
                rejectionReason: "[\(tag)] \(fail.rejectionReason ?? "空间不足或路径无效")"
            )
        }
        return checks.first
    }

    var importDisabledReason: String? {
        if isJobRunning { return nil }
        if recognizedScans.isEmpty { return "请接入相机 / 存储卡，或点击上方「手动选卡」" }
        if selectedScans.isEmpty { return "请先点击设备卡片选中至少一张存储卡" }
        if sanitizedNote.isEmpty { return "请填写上方「出行备注」（用于生成规范归档目录）" }
        if let pre = preflightResult, !pre.ok {
            return pre.rejectionReason ?? "目标路径空间预检未通过"
        }
        return nil
    }

    var canStartImport: Bool {
        guard !isJobRunning else { return false }
        guard !selectedScans.isEmpty else { return false }
        guard !sanitizedNote.isEmpty else { return false }
        guard let pre = preflightResult, pre.ok else { return false }
        return true
    }

    /// Triggered by clicking the primary "导入" button
    func requestImportAction() {
        guard canStartImport else { return }
        if selectedRegularVideoCount > 0 {
            importVideoExportMode = .originalOnly
            showImportModeSheet = true
        } else {
            onStartImport?(selectedScans, sanitizedNote, destURL, extraDestURLs, hashAlgorithm, .originalOnly, importTranscodeCodec, nil)
        }
    }

    /// Generates folder preview names for a specific video export mode (used inside ImportVideoModeSheet)
    func previewFolders(for mode: VideoImportExportMode) -> [String] {
        let scans = selectedScans
        guard !scans.isEmpty else { return [] }
        let note = sanitizedNote.isEmpty ? "{备注}" : sanitizedNote
        var seen = Set<String>()
        var names: [String] = []

        for scan in scans {
            for f in scan.files {
                let isRegularVideo = f.isVideoAsset && f.category != .livephoto
                let isVideoSidecar = f.isSidecar && f.category != .livephoto

                if isRegularVideo {
                    if mode == .originalOnly || mode == .both {
                        let origName = "\(scan.effectivePrefix)-\(f.shootDate)-\(f.category.token)-\(note)"
                        if seen.insert(origName).inserted { names.append(origName) }
                    }
                    if mode == .rec709Only || mode == .both {
                        let recName = "\(scan.effectivePrefix)-\(f.shootDate)-\(DITConfig.token709)-\(note)"
                        if seen.insert(recName).inserted { names.append(recName) }
                    }
                } else if !isVideoSidecar || mode != .rec709Only {
                    let name = "\(scan.effectivePrefix)-\(f.shootDate)-\(f.category.token)-\(note)"
                    if seen.insert(name).inserted { names.append(name) }
                }
            }
        }
        return names.sorted()
    }

    // Tab 2 checks
    var isTranscodeRerun: Bool {
        guard !transcodeItems.isEmpty else { return false }
        return !transcodeItems.contains { $0.status == .pending || $0.status == .failed || $0.status == .cancelled } &&
            transcodeItems.contains { $0.status == .done }
    }

    var canStartTranscode: Bool {
        guard !isTranscoding else { return false }
        let needsHandBrake = !transcodeOptions.codecPreset.isProRes &&
            !(transcodeOptions.grading.hasActiveCST && transcodeOptions.codecPreset.supportsNativeColorPass && transcodeOptions.format != .mkv)
        if needsHandBrake && handBrakeVersion == nil {
            return false
        }
        return transcodeItems.contains { $0.status == .pending || $0.status == .failed || $0.status == .cancelled || $0.status == .done }
    }

    // Tab 3 shared grading config
    var dyeGradingConfig: ColorGradingConfig {
        ColorGradingConfig(
            enableCST: false,
            inputSpace: .rec709,
            advancedOutputEnabled: false,
            outputSpace: .rec709,
            applyToneMapping: false,
            lutID: dyeLUTID,
            lutIntensity: dyeLUTIntensity
        )
    }

    var isPhotoDyeRerun: Bool {
        let matching = photoLUTItems.filter { PhotoLUTProcessor.matches(url: $0.sourceURL, strategy: photoLUTStrategy) }
        guard !matching.isEmpty else { return false }
        return !matching.contains { $0.status == .pending || $0.status == .failed || $0.status == .cancelled } &&
            matching.contains { $0.status == .done }
    }

    var canStartPhotoLUTBatch: Bool {
        guard !isProcessingPhotos else { return false }
        guard dyeGradingConfig.hasActiveLUT else { return false }
        return photoLUTItems.contains {
            ($0.status == .pending || $0.status == .failed || $0.status == .cancelled || $0.status == .done) &&
            PhotoLUTProcessor.matches(url: $0.sourceURL, strategy: photoLUTStrategy)
        }
    }

    var isVideoDyeRerun: Bool {
        guard !videoDyeItems.isEmpty else { return false }
        return !videoDyeItems.contains { $0.status == .pending || $0.status == .failed || $0.status == .cancelled } &&
            videoDyeItems.contains { $0.status == .done }
    }

    var canStartVideoDyeBatch: Bool {
        guard !isProcessingVideoDye else { return false }
        guard dyeGradingConfig.hasActiveLUT else { return false }
        return videoDyeItems.contains { $0.status == .pending || $0.status == .failed || $0.status == .cancelled || $0.status == .done }
    }

    var previewFolderNames: [String] {
        previewFolders(for: .originalOnly)
    }

    func refreshAvailableLUTs() {
        availableLUTs = LUTLibrary.shared.allLUTs()
    }

    func toggleSelection(for path: String) {
        if selectedScanPaths.contains(path) {
            selectedScanPaths.remove(path)
        } else {
            selectedScanPaths.insert(path)
        }
    }

    func useLastDestination() {
        if let last = lastSavedURL {
            destURL = last
        }
    }

    func beginRenaming(_ scan: ScanResult) {
        let existing = DeviceAliasStore.shared.resolveAlias(
            volumeUUID: scan.volumeUUID,
            deviceModelKey: scan.deviceModelKey
        )
        aliasScope = existing?.scope ?? .cardOnly
        aliasInputText = scan.customAlias ?? scan.detectedModelToken ?? scan.device.prefix
        renamingScan = scan
    }

    func isResumableJobMounted(_ job: JobJournal) -> Bool {
        recognizedScans.contains { $0.volumeUUID == job.volumeUUID && $0.fingerprint == job.fingerprint }
    }

    func selectTranscodeScenario(_ scenario: TranscodeScenario) {
        transcodeOptions.applyScenario(scenario)
        selectedTranscodeCategory = transcodeOptions.codecPreset.category
    }

    func selectTranscodeCategory(_ category: TranscodeCategory) {
        selectedTranscodeCategory = category
        if transcodeOptions.codecPreset.category != category,
           let first = TranscodeCodecPreset.presets(in: category).first {
            transcodeOptions.selectCodecPreset(first)
        }
    }

    func selectTranscodeCodec(_ preset: TranscodeCodecPreset) {
        selectedTranscodeCategory = preset.category
        transcodeOptions.selectCodecPreset(preset)
    }

    func selectVideoDyeCodec(_ preset: TranscodeCodecPreset) {
        videoDyeCodec = preset
        if !preset.supportedContainers.contains(videoDyeContainer) {
            videoDyeContainer = preset.defaultContainer
        }
    }
}
