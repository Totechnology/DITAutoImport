import Foundation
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
        case .lutStudio: return "LUT 调色"
        }
    }

    var systemImage: String {
        switch self {
        case .ditImport: return "externaldrive.badge.checkmark"
        case .transcode: return "film.stack"
        case .lutStudio: return "camera.filters"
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
    var isSnapshotPreview: Bool = false
    @Published var activeTab: AppTab = .ditImport

    // Shared LUT Library Cache
    @Published var availableLUTs: [LUTItem] = LUTLibrary.shared.allLUTs()

    // Tab 1: DIT Import State
    @Published var recognizedScans: [ScanResult] = []
    @Published var selectedScanPaths: Set<String> = []
    @Published var unrecognizedDevices: [String] = []
    @Published var usbHint: String?
    @Published var bannerNotice: String?

    @Published var noteText: String = ""
    @Published var destURL: URL = DestinationBookmarkStore.defaultDesktopURL
    @Published var lastSavedURL: URL?

    // Tab 1: Inline Video Detection -> Auto-Transcode Option
    @Published var autoTranscodeOnImport: Bool = false
    @Published var importTranscodeCodec: TranscodeCodecPreset = .prores422HQ
    @Published var importVideoGrading: ColorGradingConfig = ColorGradingConfig()
    @Published var skipLiveClipsWhenTranscodingImport: Bool = true

    // Tab 1: Inline Photo Detection -> Auto-LUT Export Option
    @Published var autoPhotoLUTOnImport: Bool = false
    @Published var importPhotoGrading: ColorGradingConfig = ColorGradingConfig(
        lutID: LUTLibrary.defaultBuiltInID,
        lutIntensity: 1.0
    )
    @Published var importPhotoLUTStrategy: PhotoLUTTargetStrategy = .jpgOnly
    @Published var importPhotoExportFormat: PhotoExportFormat = .jpegHigh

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

    // Tab 2: ProRes / CST / LUT / HandBrake Transcode State
    @Published var selectedTranscodeCategory: TranscodeCategory = .prores
    @Published var transcodeItems: [TranscodeQueueItem] = []
    @Published var transcodeOptions: TranscodeOptions = TranscodeOptions()
    @Published var handBrakeVersion: String? = HandBrakeLocator.engineVersion()
    @Published var isTranscoding: Bool = false
    @Published var transcodeOverallProgress: Double = 0.0
    @Published var transcodeOverallText: String = "支持 Apple ProRes 全系 · 全厂商 Log 色彩空间 · LUT 串联"
    @Published var transcodeFPS: Double?
    @Published var transcodeETA: String?

    // Tab 3: LUT Studio & Batch Photo Grading State
    @Published var photoLUTItems: [PhotoLUTQueueItem] = []
    @Published var photoLUTGrading: ColorGradingConfig = ColorGradingConfig(
        enableCST: false,
        inputSpace: .sonySLog3Cine,
        advancedOutputEnabled: false,
        outputSpace: .rec709,
        lutID: LUTLibrary.defaultBuiltInID,
        lutIntensity: 0.85
    )
    @Published var photoLUTStrategy: PhotoLUTTargetStrategy = .jpgOnly
    @Published var photoLUTExportFormat: PhotoExportFormat = .jpegHigh
    @Published var photoLUTOutputDir: URL = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Desktop/DIT-LUT-Export", isDirectory: true)
    @Published var isProcessingPhotos: Bool = false
    @Published var photoLUTProgress: Double = 0.0
    @Published var photoLUTStatusText: String = "添加 JPG / HEIC / RAW 照片后即可套用 LUT 无损导出"
    @Published var previewPhotoURL: URL?

    // Callbacks (Tab 1)
    var onStartImport: (([ScanResult], String, URL) -> Void)?
    var onPickManualSource: (() -> Void)?
    var onPickDestination: (() -> Void)?
    var onOpenLogs: (() -> Void)?
    var onToggleLaunchAtLogin: (() -> Void)?
    var onRefreshVolumes: (() -> Void)?
    var onRenameDevice: ((ScanResult, String, AliasScope) -> Void)?
    var onClearDeviceAlias: ((ScanResult) -> Void)?
    var onResumeInterruptedJob: ((JobJournal) -> Void)?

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

    // Callbacks (Tab 3 & LUT Library)
    var onImportCubeLUT: ((_ assignTarget: String) -> Void)?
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

    var selectedJPGPhotoCount: Int {
        selectedScans.reduce(0) { $0 + $1.jpgPhotoFilesCount }
    }

    var selectedRAWPhotoCount: Int {
        selectedScans.reduce(0) { $0 + $1.rawPhotoFilesCount }
    }

    var selectedPhotoCount: Int {
        selectedJPGPhotoCount + selectedRAWPhotoCount
    }

    var recommendedVideoInputSpace: ColorSpaceProfile {
        guard let first = selectedScans.first else { return .sonySLog3Cine }
        return ColorSpaceProfile.recommendedInput(for: first.vendor, modelToken: first.detectedModelToken)
    }

    var preflightResult: PreflightCheckResult? {
        let scans = selectedScans
        guard !scans.isEmpty else { return nil }
        return Preflight.check(scans: scans, destRoot: destURL)
    }

    var canStartImport: Bool {
        guard !isJobRunning else { return false }
        guard !selectedScans.isEmpty else { return false }
        guard !sanitizedNote.isEmpty else { return false }
        guard let pre = preflightResult, pre.ok else { return false }
        return true
    }

    var canStartTranscode: Bool {
        guard !isTranscoding else { return false }
        let needsHandBrake = !transcodeOptions.codecPreset.isProRes &&
            !(transcodeOptions.grading.isActive && transcodeOptions.codecPreset.supportsNativeColorPass && transcodeOptions.format != .mkv)
        if needsHandBrake && handBrakeVersion == nil {
            return false
        }
        return transcodeItems.contains { $0.status == .pending || $0.status == .failed || $0.status == .cancelled }
    }

    var canStartPhotoLUTBatch: Bool {
        guard !isProcessingPhotos else { return false }
        guard photoLUTGrading.isActive else { return false }
        return photoLUTItems.contains {
            ($0.status == .pending || $0.status == .failed || $0.status == .cancelled) &&
            PhotoLUTProcessor.matches(url: $0.sourceURL, strategy: photoLUTStrategy)
        }
    }

    var previewFolderNames: [String] {
        let scans = selectedScans
        guard !scans.isEmpty else { return [] }
        let note = sanitizedNote.isEmpty ? "{备注}" : sanitizedNote
        var seen = Set<String>()
        var names: [String] = []
        for scan in scans {
            for f in scan.files {
                let name = "\(scan.effectivePrefix)-\(f.shootDate)-\(f.category.token)-\(note)"
                if !seen.contains(name) {
                    seen.insert(name)
                    names.append(name)
                }
            }
        }
        return names.sorted()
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
}
