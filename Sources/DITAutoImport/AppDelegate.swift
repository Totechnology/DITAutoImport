import Foundation
import AppKit
import SwiftUI
import UniformTypeIdentifiers
import ServiceManagement
import DITCore

private struct QueuedJob {
    let scan: ScanResult
    let note: String
    let destRoot: URL
    let extraDestRoots: [URL]
    let hashAlgorithm: HashAlgorithm
    let resumingJournal: JobJournal?
    let videoExportMode: VideoImportExportMode
    let restoreCodec: TranscodeCodecPreset
    /// `nil` = auto-detect per card (`scan.detectedVideoColorSpace`), non-nil = manual Log override
    let videoColorOverride: ColorSpaceProfile?

    static func resumeOnly(scan: ScanResult, note: String, destRoot: URL, journal: JobJournal) -> QueuedJob {
        QueuedJob(
            scan: scan,
            note: note,
            destRoot: destRoot,
            extraDestRoots: [],
            hashAlgorithm: .md5,
            resumingJournal: journal,
            videoExportMode: .originalOnly,
            restoreCodec: .vtH265_10bit,
            videoColorOverride: nil
        )
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate, @unchecked Sendable {
    private var statusMenu: StatusMenuController!
    private var volumeMonitor: VolumeMonitor!
    private var usbWatcher: USBWatcher!
    private var mainWindow: NSWindow?
    private var appState: AppState!
    @MainActor private let liveCameraPreview = LiveCameraPreview()

    private let scanQueue = DispatchQueue(label: "io.github.ditautoimport.scan", qos: .userInitiated, attributes: .concurrent)
    private let jobQueue = DispatchQueue(label: "io.github.ditautoimport.jobs", qos: .userInitiated)
    private let transcodeQueue = DispatchQueue(label: "io.github.ditautoimport.transcode", qos: .userInitiated)
    private let photoLUTQueue = DispatchQueue(label: "io.github.ditautoimport.photolut", qos: .userInitiated)
    private let videoDyeQueue = DispatchQueue(label: "io.github.ditautoimport.videodye", qos: .userInitiated)

    private let transcodeRunner = TranscodeRunner()
    private let videoDyeRunner = TranscodeRunner()

    private let importRestoreLock = NSLock()
    private var activeImportTranscodeRunner: TranscodeRunner?
    private var importRestoreCancelled = false

    private let photoCancelLock = NSLock()
    private var photoBatchCancelled = false

    private var pendingAutoPromptPaths: Set<String> = []
    private var debounceWorkItem: DispatchWorkItem?

    private var recognizedDevicesByPath: [String: ScanResult] = [:]
    private var unrecognizedDevicesByPath: [String: String] = [:]
    private var usbHint: String?

    private var activeJobDescription: String?
    private var activeProgressDetail: String?
    private var pendingJobCount = 0
    private var reservedNamesInSession = Set<String>()

    private let supportedVideoExts: Set<String> = ["MP4", "MOV", "MKV", "MXF", "AVI", "M4V", "MTS"]

    func applicationDidFinishLaunching(_ notification: Notification) {
        FontManager.registerBundledFonts()
        LUTLibrary.shared.prewarmBuiltInCubesAsync()
        NSApp.setActivationPolicy(.regular)
        Notifier.requestPermissionIfPossible()

        Task { @MainActor in
            self.setupMainUI()
            self.startMonitoring()
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showMainWindow()
        return true
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        if sender === mainWindow {
            appState?.onStopLivePreview?()
        }
        sender.orderOut(nil)
        return false
    }

    @MainActor
    private func setupMainUI() {
        let state = AppState()
        state.launchAtLoginEnabled = (SMAppService.mainApp.status == .enabled)
        state.handBrakeVersion = HandBrakeLocator.engineVersion()
        state.resumableJobs = JournalStore.listInterruptedJobs()
        state.availableLUTs = LUTLibrary.shared.allLUTs()

        // Tab 1 callbacks (Import + Multi-Destination Presets + Report PDF + Modal Video 709 Decision)
        state.onStartImport = { [weak self] scans, note, destURL, extraDestURLs, hashAlg, mode, codec, colorOverride in
            self?.startBatchImport(
                scans: scans,
                note: note,
                destURL: destURL,
                extraDestURLs: extraDestURLs,
                hashAlgorithm: hashAlg,
                videoExportMode: mode,
                codec: codec,
                colorOverride: colorOverride
            )
        }
        state.onCancelImportRestore = { [weak self] in
            self?.cancelImportVideoRestore()
        }
        state.onPickManualSource = { [weak self] in
            self?.pickManualSourceFolder()
        }
        state.onPickDestination = { [weak self] in
            self?.pickDestinationFolder()
        }
        state.onAddExtraDestination = { [weak self] in
            self?.addExtraDestinationFolder()
        }
        state.onRemoveExtraDestination = { [weak self] idx in
            guard let self = self, idx >= 0, idx < self.appState.extraDestURLs.count else { return }
            self.appState.extraDestURLs.remove(at: idx)
            self.appState.activeDestinationPresetID = nil
        }
        state.onSaveDestinationPreset = { [weak self] name in
            self?.saveDestinationPreset(name: name)
        }
        state.onApplyDestinationPreset = { [weak self] preset in
            self?.applyDestinationPreset(preset)
        }
        state.onDeleteDestinationPreset = { [weak self] id in
            try? DestinationPresetStore.shared.delete(id: id)
            self?.appState.destinationPresets = DestinationPresetStore.shared.list()
            if self?.appState.activeDestinationPresetID == id {
                self?.appState.activeDestinationPresetID = nil
            }
        }
        state.onExportTaskReportPDF = { [weak self] records, title in
            self?.exportTaskReportPDF(records: records, title: title)
        }
        state.onExportWeeklyReportPDF = { [weak self] in
            self?.exportWeeklyReportPDF()
        }
        state.onOpenLogs = {
            let dir = RunLog.defaultLogsDir()
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            NSWorkspace.shared.open(dir)
        }
        state.onToggleLaunchAtLogin = { [weak self] in
            self?.toggleLaunchAtLogin()
        }
        state.onRefreshVolumes = { [weak self] in
            self?.refreshActiveVolumes()
        }
        state.onRenameDevice = { [weak self] scan, newName, scope in
            self?.applyDeviceRename(scan: scan, newName: newName, scope: scope)
        }
        state.onClearDeviceAlias = { [weak self] scan in
            self?.clearDeviceAlias(scan: scan)
        }
        state.onResumeInterruptedJob = { [weak self] journal in
            self?.resumeInterruptedJobManually(journal)
        }
        state.onDeleteResumableJob = { [weak self] journal in
            guard let self = self else { return }
            JournalStore.deleteInterruptedJob(jobId: journal.jobId, removeStagingFolders: true)
            self.appState.resumableJobs = JournalStore.listInterruptedJobs()
            self.appState.statusMessage = "已删除待续传任务“\(journal.note)”，重新插卡不再自动续传"
        }
        state.onDeleteHistoryEntry = { [weak self] entryID in
            guard let self = self else { return }
            if let found = HistoryStore.shared.recent().first(where: { $0.id == entryID }),
               let jid = found.jobId,
               JournalStore.listInterruptedJobs().contains(where: { $0.jobId == jid }) {
                JournalStore.deleteInterruptedJob(jobId: jid, removeStagingFolders: true)
            }
            HistoryStore.shared.remove(id: entryID)
            self.appState.history = HistoryStore.shared.recent()
            self.appState.resumableJobs = JournalStore.listInterruptedJobs()
        }
        state.onClearAllTaskRecords = { [weak self] in
            guard let self = self else { return }
            JournalStore.deleteAllInterruptedJobs(removeStagingFolders: true)
            HistoryStore.shared.clearAll()
            self.appState.history = []
            self.appState.resumableJobs = []
            self.appState.statusMessage = "已清空全部最近任务与断点续传记录"
        }

        // Tab 2 callbacks (Technical Transcode & CST Restoration)
        state.onAddTranscodeFiles = { [weak self] in
            self?.pickVideoFiles(forVideoDye: false)
        }
        state.onAddTranscodeFolder = { [weak self] in
            self?.pickVideoFolder(forVideoDye: false)
        }
        state.onDropTranscodeURLs = { [weak self] urls in
            self?.enqueueVideoURLs(urls, forVideoDye: false)
        }
        state.onRemoveTranscodeItem = { [weak self] id in
            self?.appState.transcodeItems.removeAll { $0.id == id }
        }
        state.onClearTranscodeItems = { [weak self] in
            self?.appState.transcodeItems.removeAll()
            self?.appState.transcodeOverallProgress = 0
            self?.appState.transcodeOverallText = "支持 Apple ProRes 全系 · 全厂商 Log 技术色彩还原 (CST)"
            self?.appState.transcodeFPS = nil
            self?.appState.transcodeETA = nil
        }
        state.onPickTranscodeOutputDir = { [weak self] in
            self?.pickTranscodeOutputDir()
        }
        state.onOpenTranscodeOutputDir = { [weak self] in
            guard let dir = self?.appState.transcodeOptions.outputDir else { return }
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            NSWorkspace.shared.open(dir)
        }
        state.onStartTranscode = { [weak self] in
            self?.startTranscodeBatch()
        }
        state.onCancelTranscode = { [weak self] in
            self?.cancelTranscodeBatch()
        }

        // Tab 3 callbacks (Creative LUT Dyeing: Shared Library + Photo + Video)
        state.onImportCubeLUT = { [weak self] in
            self?.importCubeLUT()
        }
        state.onDeleteCustomLUT = { [weak self] lutID in
            self?.deleteCustomLUT(id: lutID)
        }

        state.onAddPhotoLUTFiles = { [weak self] in
            self?.pickPhotoLUTFiles()
        }
        state.onAddPhotoLUTFolder = { [weak self] in
            self?.pickPhotoLUTFolder()
        }
        state.onDropPhotoLUTURLs = { [weak self] urls in
            self?.enqueuePhotoLUTURLs(urls)
        }
        state.onRemovePhotoLUTItem = { [weak self] id in
            guard let self = self else { return }
            let removedURL = self.appState.photoLUTItems.first(where: { $0.id == id })?.sourceURL
            self.appState.photoLUTItems.removeAll { $0.id == id }
            if let removedURL = removedURL, self.appState.previewPhotoURL == removedURL {
                self.appState.previewPhotoURL = self.appState.photoLUTItems.first?.sourceURL
            }
        }
        state.onClearPhotoLUTItems = { [weak self] in
            self?.appState.photoLUTItems.removeAll()
            self?.appState.previewPhotoURL = nil
            self?.appState.photoLUTProgress = 0
            self?.appState.photoLUTStatusText = "添加 JPG / HEIC / RAW 照片后即可套用 LUT 无损导出"
        }
        state.onPickPhotoLUTOutputDir = { [weak self] in
            self?.pickPhotoLUTOutputDir()
        }
        state.onOpenPhotoLUTOutputDir = { [weak self] in
            guard let dir = self?.appState.photoLUTOutputDir else { return }
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            NSWorkspace.shared.open(dir)
        }
        state.onPickPreviewPhoto = { [weak self] in
            self?.pickPreviewSamplePhoto()
        }
        state.onStartPhotoLUTBatch = { [weak self] in
            self?.startPhotoLUTBatch()
        }
        state.onCancelPhotoLUTBatch = { [weak self] in
            self?.cancelPhotoLUTBatch()
        }

        state.onAddVideoDyeFiles = { [weak self] in
            self?.pickVideoFiles(forVideoDye: true)
        }
        state.onAddVideoDyeFolder = { [weak self] in
            self?.pickVideoFolder(forVideoDye: true)
        }
        state.onDropVideoDyeURLs = { [weak self] urls in
            self?.enqueueVideoURLs(urls, forVideoDye: true)
        }
        state.onRemoveVideoDyeItem = { [weak self] id in
            guard let self = self else { return }
            let removedURL = self.appState.videoDyeItems.first(where: { $0.id == id })?.sourceURL
            self.appState.videoDyeItems.removeAll { $0.id == id }
            if let removedURL = removedURL, self.appState.previewVideoURL == removedURL {
                self.appState.previewVideoURL = self.appState.videoDyeItems.first?.sourceURL
            }
        }
        state.onClearVideoDyeItems = { [weak self] in
            self?.appState.videoDyeItems.removeAll()
            self?.appState.previewVideoURL = nil
            self?.appState.videoDyeProgress = 0
            self?.appState.videoDyeFPS = nil
            self?.appState.videoDyeETA = nil
            self?.appState.videoDyeStatusText = "添加 MP4 / MOV / MXF 视频后即可套用 LUT 风格渲染导出"
        }
        state.onPickVideoDyeOutputDir = { [weak self] in
            self?.pickVideoDyeOutputDir()
        }
        state.onOpenVideoDyeOutputDir = { [weak self] in
            guard let dir = self?.appState.videoDyeOutputDir else { return }
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            NSWorkspace.shared.open(dir)
        }
        state.onPickPreviewVideo = { [weak self] in
            self?.pickPreviewSampleVideo()
        }
        state.onStartVideoDyeBatch = { [weak self] in
            self?.startVideoDyeBatch()
        }
        state.onCancelVideoDyeBatch = { [weak self] in
            self?.cancelVideoDyeBatch()
        }

        // Tab 4 callbacks (Local Live Camera Preview + Real-Time Log -> Rec.709 CST)
        liveCameraPreview.onSourcesChanged = { [weak state] sources in
            state?.liveCameraSources = sources
        }
        liveCameraPreview.onCSTLayerChanged = { [weak state] cstLayer in
            state?.liveCSTLayer = cstLayer
        }
        liveCameraPreview.onPreviewChanged = { [weak state] status, layer in
            state?.livePreviewLayer = layer
            state?.liveCameraStatus = status
        }
        state.onRefreshLiveCameras = { [weak self] in
            self?.liveCameraPreview.refreshSources()
        }
        state.onStartLivePreview = { [weak self] cameraID in
            guard let self = self else { return }
            self.liveCameraPreview.setInputColorSpace(self.appState.liveInputColorSpace)
            self.liveCameraPreview.setCSTBypassed(self.appState.liveBypassCST)
            self.liveCameraPreview.start(cameraID: cameraID)
        }
        state.onStopLivePreview = { [weak self] in
            self?.liveCameraPreview.stop()
        }
        state.onSetLiveColorSpace = { [weak self] profile in
            guard let self = self else { return }
            self.appState.liveInputColorSpace = profile
            self.appState.liveBypassCST = false
            self.liveCameraPreview.setCSTBypassed(false)
            self.liveCameraPreview.setInputColorSpace(profile)
        }
        state.onSetLiveBypassCST = { [weak self] bypassed in
            guard let self = self else { return }
            self.appState.liveBypassCST = bypassed
            self.liveCameraPreview.setCSTBypassed(bypassed)
        }

        self.appState = state

        let hosting = NSHostingController(rootView: MainWindowView(state: state))
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1180, height: 740),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        window.title = "DIT Auto Import"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.isMovableByWindowBackground = false
        window.appearance = NSAppearance(named: .aqua)
        window.backgroundColor = NSColor(red: 0.973, green: 0.973, blue: 0.961, alpha: 1.0) // #F8F8F5 Warm Porcelain White
        window.minSize = NSSize(width: 1140, height: 720)
        window.contentViewController = hosting
        window.delegate = self
        window.isReleasedWhenClosed = false
        window.center()
        self.mainWindow = window

        statusMenu = StatusMenuController()
        statusMenu.snapshotProvider = { [weak self] in
            self?.buildSnapshot() ?? ActiveStatusSnapshot()
        }
        statusMenu.onOpenMainWindow = { [weak self] in
            self?.showMainWindow()
        }

        showMainWindow()
    }

    private func startMonitoring() {
        usbWatcher = USBWatcher(hasMountedDJI: { [weak self] in
            guard let self = self else { return false }
            return self.recognizedDevicesByPath.values.contains { $0.vendor == .dji }
        })
        usbWatcher.onHintChanged = { [weak self] hint in
            DispatchQueue.main.async {
                self?.usbHint = hint
                Task { @MainActor in
                    self?.appState?.usbHint = hint
                }
            }
        }
        usbWatcher.start()

        volumeMonitor = VolumeMonitor()
        volumeMonitor.onNewVolume = { [weak self] vol in
            self?.handleNewVolume(vol)
        }
        volumeMonitor.onUnmountedVolume = { [weak self] path in
            self?.handleUnmountedVolume(path: path)
        }
        volumeMonitor.start()
    }

    func showMainWindow() {
        DispatchQueue.main.async {
            NSApp.activate(ignoringOtherApps: true)
            self.mainWindow?.makeKeyAndOrderFront(nil)
        }
    }

    private func buildSnapshot() -> ActiveStatusSnapshot {
        let mounted = recognizedDevicesByPath.values.map(\.summaryText).sorted()
        let unknown = Array(unrecognizedDevicesByPath.values).sorted()
        return ActiveStatusSnapshot(
            mountedDevices: mounted,
            unrecognizedDevices: unknown,
            usbHint: usbHint,
            activeJobDescription: activeJobDescription,
            progressDetail: activeProgressDetail
        )
    }

    private func handleUnmountedVolume(path: String) {
        recognizedDevicesByPath.removeValue(forKey: path)
        unrecognizedDevicesByPath.removeValue(forKey: path)
        syncDevicesToAppState()
    }

    private func refreshActiveVolumes() {
        guard let vm = volumeMonitor else { return }
        for vol in vm.activeRemovableVolumes() {
            if recognizedDevicesByPath[vol.url.path] == nil && unrecognizedDevicesByPath[vol.url.path] == nil {
                handleNewVolume(vol)
            }
        }
    }

    private func handleNewVolume(_ vol: MountedVolumeInfo) {
        let productsSnapshot = usbWatcher?.connectedCameraProducts() ?? [:]
        scanQueue.async { [weak self] in
            guard let self = self else { return }
            let device = DeviceIdentifier.identify(root: vol.url)
            if device == .unknown {
                DispatchQueue.main.async {
                    self.unrecognizedDevicesByPath[vol.url.path] = vol.name
                    self.syncDevicesToAppState()
                }
                return
            }

            let usbModel = productsSnapshot[device.vendor]?.first
            let scan = Scanner.scan(
                root: vol.url,
                deviceHint: device,
                volumeUUIDOverride: vol.uuid,
                usbHintModel: usbModel,
                aliasStore: .shared
            )
            DispatchQueue.main.async {
                self.recognizedDevicesByPath[vol.url.path] = scan
                self.syncDevicesToAppState(selectPath: vol.url.path)

                if let interrupted = JournalStore.findInterruptedJob(volumeUUID: scan.volumeUUID, fingerprint: scan.fingerprint) {
                    let destURL = URL(fileURLWithPath: interrupted.destRoot, isDirectory: true)
                    Notifier.send(title: "开始导入（断点续传）", body: "\(scan.volumeName) · 备注：\(interrupted.note)")
                    self.enqueueJob(.resumeOnly(scan: scan, note: interrupted.note, destRoot: destURL, journal: interrupted))
                    return
                }

                self.pendingAutoPromptPaths.insert(vol.url.path)
                self.scheduleWindowPromptDebounce()
            }
        }
    }

    private func scheduleWindowPromptDebounce() {
        debounceWorkItem?.cancel()
        let item = DispatchWorkItem { [weak self] in
            guard let self = self, !self.pendingAutoPromptPaths.isEmpty else { return }
            self.pendingAutoPromptPaths.removeAll()
            self.showMainWindow()
        }
        debounceWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + DITConfig.mountDebounceSeconds, execute: item)
    }

    private func applyDeviceRename(scan: ScanResult, newName: String, scope: AliasScope) {
        DeviceAliasStore.shared.setAlias(
            newName,
            scope: scope,
            volumeUUID: scan.volumeUUID,
            deviceModelKey: scan.deviceModelKey
        )
        refreshAliasesAcrossRecognizedScans()
    }

    private func clearDeviceAlias(scan: ScanResult) {
        DeviceAliasStore.shared.clearAlias(volumeUUID: scan.volumeUUID, deviceModelKey: scan.deviceModelKey)
        refreshAliasesAcrossRecognizedScans()
    }

    private func refreshAliasesAcrossRecognizedScans() {
        for (path, var s) in recognizedDevicesByPath {
            s.customAlias = DeviceAliasStore.shared.resolveAlias(
                volumeUUID: s.volumeUUID,
                deviceModelKey: s.deviceModelKey
            )?.alias
            recognizedDevicesByPath[path] = s
        }
        syncDevicesToAppState()
    }

    private func syncDevicesToAppState(selectPath: String? = nil) {
        let scans = recognizedDevicesByPath.values.sorted { $0.rootPath < $1.rootPath }
        let unknown = Array(unrecognizedDevicesByPath.values).sorted()
        let interruptedList = JournalStore.listInterruptedJobs()
        Task { @MainActor in
            guard let state = self.appState else { return }
            state.recognizedScans = scans
            state.resumableJobs = interruptedList
            let validPaths = Set(scans.map(\.rootPath))
            state.selectedScanPaths = state.selectedScanPaths.intersection(validPaths)
            if let sp = selectPath, validPaths.contains(sp) {
                state.selectedScanPaths.insert(sp)
            }
            if state.selectedScanPaths.isEmpty && !scans.isEmpty {
                state.selectedScanPaths = validPaths
            }
            state.unrecognizedDevices = unknown
            if !scans.isEmpty && !state.isJobRunning {
                state.statusMessage = "已就绪：请输入拍摄备注并点击「导入」"
            } else if scans.isEmpty && !state.isJobRunning {
                state.statusMessage = "支持 Sony · DJI · Canon · Fujifilm · Panasonic 自动识别"
            }
        }
    }

    @MainActor
    private func resumeInterruptedJobManually(_ journal: JobJournal) {
        if let mountedScan = recognizedDevicesByPath.values.first(where: {
            $0.volumeUUID == journal.volumeUUID && $0.fingerprint == journal.fingerprint
        }) {
            let destURL = URL(fileURLWithPath: journal.destRoot, isDirectory: true)
            enqueueJob(.resumeOnly(scan: mountedScan, note: journal.note, destRoot: destURL, journal: journal))
            return
        }

        if let srcPath = journal.sourceRootPath, FileManager.default.fileExists(atPath: srcPath) {
            let url = URL(fileURLWithPath: srcPath, isDirectory: true)
            let scan = Scanner.scan(root: url, deviceHint: journal.device, volumeUUIDOverride: journal.volumeUUID, aliasStore: .shared)
            let destURL = URL(fileURLWithPath: journal.destRoot, isDirectory: true)
            enqueueJob(.resumeOnly(scan: scan, note: journal.note, destRoot: destURL, journal: journal))
            return
        }

        appState.bannerNotice = "请插入源存储卡“\(journal.volumeName)”，插入后系统将自动恢复断点续传"
    }

    @MainActor
    private func pickManualSourceFolder() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = "选择存储卡根目录"
        panel.message = "请选择 Sony / DJI / Canon / Fujifilm / Panasonic 存储卡根目录"
        guard panel.runModal() == .OK, let url = panel.url else { return }

        let productsSnapshot = usbWatcher?.connectedCameraProducts() ?? [:]
        scanQueue.async { [weak self] in
            guard let self = self else { return }
            let device = DeviceIdentifier.identify(root: url)
            guard device != .unknown else {
                Task { @MainActor in
                    self.appState?.bannerNotice = "目录 \(url.lastPathComponent) 未识别为支持品牌的相机卡结构（已跳过，绝不读取）"
                }
                return
            }
            let usbModel = productsSnapshot[device.vendor]?.first
            let scan = Scanner.scan(root: url, deviceHint: device, usbHintModel: usbModel, aliasStore: .shared)
            DispatchQueue.main.async {
                self.recognizedDevicesByPath[url.path] = scan
                self.syncDevicesToAppState(selectPath: url.path)
                Task { @MainActor in
                    self.appState?.bannerNotice = nil
                }
            }
        }
    }

    @MainActor
    private func pickDestinationFolder() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.directoryURL = appState.destURL
        panel.prompt = "选择导出目录"
        if panel.runModal() == .OK, let url = panel.url {
            DestinationBookmarkStore.saveSelection(url)
            appState.destURL = url
            appState.activeDestinationPresetID = nil
            if url.standardizedFileURL.path != DestinationBookmarkStore.defaultDesktopURL.standardizedFileURL.path {
                appState.lastSavedURL = url
            }
        }
    }

    @MainActor
    private func addExtraDestinationFolder() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.directoryURL = appState.destURL.deletingLastPathComponent()
        panel.prompt = "添加备份目标盘"
        if panel.runModal() == .OK, let url = panel.url {
            let std = url.standardizedFileURL.path
            let existing = Set(appState.allDestURLs.map { $0.standardizedFileURL.path })
            if existing.contains(std) {
                appState.bannerNotice = "该路径已在当前目标列表中：\(url.lastPathComponent)"
                return
            }
            appState.extraDestURLs.append(url)
            appState.activeDestinationPresetID = nil
        }
    }

    @MainActor
    private func saveDestinationPreset(name: String) {
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }
        let preset = DestinationPreset(name: clean, paths: appState.allDestURLs.map(\.path))
        do {
            try DestinationPresetStore.shared.save(preset)
            appState.destinationPresets = DestinationPresetStore.shared.list()
            appState.activeDestinationPresetID = preset.id
            appState.bannerNotice = "已保存多盘预设「\(clean)」（共 \(preset.paths.count) 条路径）"
        } catch {
            appState.bannerNotice = "保存预设失败：\(error.localizedDescription)"
        }
    }

    @MainActor
    private func applyDestinationPreset(_ preset: DestinationPreset) {
        guard let first = preset.paths.first else { return }
        let primaryURL = URL(fileURLWithPath: first, isDirectory: true)
        appState.destURL = primaryURL
        DestinationBookmarkStore.saveSelection(primaryURL)
        appState.extraDestURLs = preset.paths.dropFirst().map { URL(fileURLWithPath: $0, isDirectory: true) }
        appState.activeDestinationPresetID = preset.id
        appState.bannerNotice = "已一键切换预设「\(preset.name)」（\(preset.paths.count) 路径）"
    }

    @MainActor
    private func exportTaskReportPDF(records: [OffloadReportRecord], title: String) {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.pdf]
        let df = DateFormatter()
        df.dateFormat = "yyyyMMdd-HHmm"
        panel.nameFieldStringValue = "DIT-拷卡报告-\(df.string(from: Date())).pdf"
        panel.prompt = "导出 PDF 报告"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try PDFReportGenerator.exportTaskReportPDF(records: records, title: title, to: url)
            appState.showReportSheet = false
            appState.bannerNotice = "已导出拷卡报告 PDF：\(url.lastPathComponent)"
            NSWorkspace.shared.activateFileViewerSelecting([url])
        } catch {
            appState.bannerNotice = "导出 PDF 失败：\(error.localizedDescription)"
        }
    }

    @MainActor
    private func exportWeeklyReportPDF() {
        let week = OffloadReportStore.shared.recordsInWeek(containing: Date())
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.pdf]
        let df = DateFormatter()
        df.dateFormat = "yyyyMMdd"
        panel.nameFieldStringValue = "DIT-周报-\(df.string(from: week.start))-\(df.string(from: week.end)).pdf"
        panel.prompt = "导出周报 PDF"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try PDFReportGenerator.exportWeeklyReportPDF(
                records: week.records,
                weekStart: week.start,
                weekEnd: week.end,
                to: url
            )
            appState.showReportSheet = false
            appState.bannerNotice = "已导出本周客户周报 PDF：\(url.lastPathComponent)"
            NSWorkspace.shared.activateFileViewerSelecting([url])
        } catch {
            appState.bannerNotice = "导出周报 PDF 失败：\(error.localizedDescription)"
        }
    }

    @MainActor
    private func toggleLaunchAtLogin() {
        do {
            if SMAppService.mainApp.status == .enabled {
                try SMAppService.mainApp.unregister()
            } else {
                try SMAppService.mainApp.register()
            }
            appState.launchAtLoginEnabled = (SMAppService.mainApp.status == .enabled)
        } catch {
            appState.bannerNotice = "开机自启切换需要从 /Applications 运行或确认系统登录项权限：\(error.localizedDescription)"
        }
    }

    // MARK: - Shared Creative LUT Library Actions (Tab 3)

    @MainActor
    private func importCubeLUT() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        if let cubeType = UTType(filenameExtension: "cube") {
            panel.allowedContentTypes = [cubeType]
        }
        panel.prompt = "导入 .cube 3D LUT"
        guard panel.runModal() == .OK, let url = panel.url else { return }

        do {
            let item = try LUTLibrary.shared.importCubeFile(from: url)
            appState.refreshAvailableLUTs()
            appState.dyeLUTID = item.id
            appState.bannerNotice = nil
        } catch {
            appState.bannerNotice = error.localizedDescription
        }
    }

    @MainActor
    private func deleteCustomLUT(id: String) {
        try? LUTLibrary.shared.deleteCustomLUT(id: id)
        appState.refreshAvailableLUTs()
        if appState.dyeLUTID == id {
            appState.dyeLUTID = LUTLibrary.defaultBuiltInID
        }
        if appState.transcodeOptions.grading.lutID == id {
            appState.transcodeOptions.grading.lutID = nil
        }
    }

    // MARK: - Shared Video Queue Picker (Tab 2 Restoration & Tab 3 Video Dyeing)

    @MainActor
    private func pickVideoFiles(forVideoDye: Bool) {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = true
        panel.allowedContentTypes = [.mpeg4Movie, .quickTimeMovie, .movie, .avi]
        panel.prompt = forVideoDye ? "添加到视频染色队列" : "添加到转码还原队列"
        if panel.runModal() == .OK {
            enqueueVideoURLs(panel.urls, forVideoDye: forVideoDye)
        }
    }

    @MainActor
    private func pickVideoFolder(forVideoDye: Bool) {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        panel.prompt = "扫描文件夹内视频"
        if panel.runModal() == .OK {
            enqueueVideoURLs(panel.urls, forVideoDye: forVideoDye)
        }
    }

    @MainActor
    private func enqueueVideoURLs(_ urls: [URL], forVideoDye: Bool) {
        let fm = FileManager.default
        let currentItems = forVideoDye ? appState.videoDyeItems : appState.transcodeItems
        var existingPaths = Set(currentItems.map(\.sourceURL.path))
        var added: [TranscodeQueueItem] = []

        func collectVideo(_ fileURL: URL) {
            let name = fileURL.lastPathComponent
            if DeviceIdentifier.isHiddenName(name) { return }
            let ext = fileURL.pathExtension.uppercased()
            guard supportedVideoExts.contains(ext) else { return }
            guard !existingPaths.contains(fileURL.path) else { return }
            existingPaths.insert(fileURL.path)
            let attrs = try? fm.attributesOfItem(atPath: fileURL.path)
            let size = (attrs?[.size] as? NSNumber)?.int64Value ?? 0
            added.append(TranscodeQueueItem(sourceURL: fileURL, fileSizeBytes: size))
        }

        for url in urls {
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: url.path, isDirectory: &isDir) else { continue }
            if isDir.boolValue {
                if let e = fm.enumerator(at: url, includingPropertiesForKeys: [.isRegularFileKey], options: [.skipsHiddenFiles]) {
                    for case let child as URL in e {
                        let vals = try? child.resourceValues(forKeys: [.isRegularFileKey])
                        if vals?.isRegularFile == true {
                            collectVideo(child)
                        }
                    }
                }
            } else {
                collectVideo(url)
            }
        }

        guard !added.isEmpty else { return }
        let sorted = added.sorted { $0.fileName < $1.fileName }
        if forVideoDye {
            appState.videoDyeItems.append(contentsOf: sorted)
            if appState.previewVideoURL == nil {
                appState.previewVideoURL = sorted.first?.sourceURL
            }
            appState.videoDyeStatusText = "已就绪：共 \(appState.videoDyeItems.count) 个视频待染色"
        } else {
            appState.transcodeItems.append(contentsOf: sorted)
            appState.transcodeOverallText = "已就绪：共 \(appState.transcodeItems.count) 个视频待还原转码"
        }
    }

    // MARK: - Tab 2 Technical Transcode & Restoration Actions

    @MainActor
    private func pickTranscodeOutputDir() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.directoryURL = appState.transcodeOptions.outputDir
        panel.prompt = "选择转码还原输出目录"
        if panel.runModal() == .OK, let url = panel.url {
            appState.transcodeOptions.outputDir = url
        }
    }

    @MainActor
    private func startTranscodeBatch() {
        var targetIndices = appState.transcodeItems.indices.filter {
            let s = appState.transcodeItems[$0].status
            return s == .pending || s == .failed || s == .cancelled
        }
        // Bug B fix: allow 1-click rerun when user changed CST/codec after batch finished
        if targetIndices.isEmpty {
            let doneIndices = appState.transcodeItems.indices.filter { appState.transcodeItems[$0].status == .done }
            for idx in doneIndices {
                appState.transcodeItems[idx].status = .pending
                appState.transcodeItems[idx].progress = 0
                appState.transcodeItems[idx].errorMessage = nil
            }
            targetIndices = doneIndices
        }
        guard !targetIndices.isEmpty else { return }

        // Ensure Tab 2 strictly performs technical transcoding + CST restoration (never mixes creative LUT)
        var options = appState.transcodeOptions
        options.grading.lutID = nil

        let itemsSnapshot = targetIndices.map { appState.transcodeItems[$0] }
        appState.isTranscoding = true
        appState.transcodeOverallProgress = 0
        appState.transcodeFPS = nil
        appState.transcodeETA = nil
        appState.transcodeOverallText = "启动 \(options.codecPreset.shortBadge) 还原引擎…"

        transcodeQueue.async { [weak self] in
            guard let self = self else { return }
            var doneCount = 0
            var failCount = 0
            let total = itemsSnapshot.count

            for (pos, item) in itemsSnapshot.enumerated() {
                let itemID = item.id
                Task { @MainActor in
                    if let idx = self.appState.transcodeItems.firstIndex(where: { $0.id == itemID }) {
                        self.appState.transcodeItems[idx].status = .running
                        self.appState.transcodeItems[idx].progress = 0
                    }
                    self.appState.transcodeOverallText = "[\(pos + 1)/\(total)] 正在转码 \(item.fileName)..."
                }

                do {
                    let outURL = try self.transcodeRunner.transcode(sourceURL: item.sourceURL, options: options) { prog in
                        Task { @MainActor in
                            if let idx = self.appState.transcodeItems.firstIndex(where: { $0.id == itemID }) {
                                self.appState.transcodeItems[idx].progress = prog.fraction
                            }
                            self.appState.transcodeOverallProgress = (Double(pos) + prog.fraction) / Double(total)
                            self.appState.transcodeFPS = prog.fps
                            self.appState.transcodeETA = prog.eta
                        }
                    }
                    doneCount += 1
                    Task { @MainActor in
                        if let idx = self.appState.transcodeItems.firstIndex(where: { $0.id == itemID }) {
                            self.appState.transcodeItems[idx].status = .done
                            self.appState.transcodeItems[idx].progress = 1.0
                            self.appState.transcodeItems[idx].outputPath = outURL.path
                        }
                        self.appState.transcodeOverallProgress = Double(pos + 1) / Double(total)
                    }
                } catch TranscodeError.cancelled {
                    Task { @MainActor in
                        if let idx = self.appState.transcodeItems.firstIndex(where: { $0.id == itemID }) {
                            self.appState.transcodeItems[idx].status = .cancelled
                        }
                        self.appState.isTranscoding = false
                        self.appState.transcodeFPS = nil
                        self.appState.transcodeETA = nil
                        self.appState.transcodeOverallText = "已停止转码（已完成 \(doneCount)/\(total)）"
                    }
                    return
                } catch {
                    failCount += 1
                    Task { @MainActor in
                        if let idx = self.appState.transcodeItems.firstIndex(where: { $0.id == itemID }) {
                            self.appState.transcodeItems[idx].status = .failed
                            self.appState.transcodeItems[idx].errorMessage = error.localizedDescription
                        }
                    }
                }
            }

            let summary = "还原转码完成：成功 \(doneCount) 个" + (failCount > 0 ? "，失败 \(failCount) 个" : "")
            HistoryStore.shared.append(TaskHistoryEntry(
                timestamp: Date(),
                deviceName: options.codecPreset.shortBadge,
                note: options.grading.shortBadge,
                resultText: summary,
                status: failCount == 0 ? .done : .failed
            ))
            Notifier.send(title: "视频还原转码完成", body: summary)

            Task { @MainActor in
                self.appState.isTranscoding = false
                self.appState.transcodeFPS = nil
                self.appState.transcodeETA = nil
                self.appState.transcodeOverallText = summary
                self.appState.history = HistoryStore.shared.recent()
            }
        }
    }

    @MainActor
    private func cancelTranscodeBatch() {
        transcodeRunner.cancel()
        appState.transcodeOverallText = "正在停止转码…"
    }

    // MARK: - Tab 3 Creative LUT Dyeing (Photos)

    @MainActor
    private func pickPhotoLUTFiles() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = true
        panel.allowedContentTypes = [.image, .jpeg, .heic, .png, .tiff, .rawImage]
        panel.prompt = "添加到照片染色队列"
        if panel.runModal() == .OK {
            enqueuePhotoLUTURLs(panel.urls)
        }
    }

    @MainActor
    private func pickPhotoLUTFolder() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        panel.prompt = "扫描目录内照片"
        if panel.runModal() == .OK {
            enqueuePhotoLUTURLs(panel.urls)
        }
    }

    @MainActor
    private func pickPreviewSamplePhoto() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [.image, .jpeg, .heic, .png, .tiff, .rawImage]
        panel.prompt = "选择照片预览样片"
        if panel.runModal() == .OK, let url = panel.url {
            appState.previewPhotoURL = url
        }
    }

    @MainActor
    private func enqueuePhotoLUTURLs(_ urls: [URL]) {
        let fm = FileManager.default
        var existingPaths = Set(appState.photoLUTItems.map(\.sourceURL.path))
        var added: [PhotoLUTQueueItem] = []

        func collectPhoto(_ fileURL: URL) {
            if DeviceIdentifier.isHiddenName(fileURL.lastPathComponent) { return }
            guard PhotoLUTProcessor.isSupportedPhoto(fileURL) else { return }
            guard !existingPaths.contains(fileURL.path) else { return }
            existingPaths.insert(fileURL.path)
            let attrs = try? fm.attributesOfItem(atPath: fileURL.path)
            let size = (attrs?[.size] as? NSNumber)?.int64Value ?? 0
            added.append(PhotoLUTQueueItem(sourceURL: fileURL, fileSizeBytes: size))
        }

        for url in urls {
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: url.path, isDirectory: &isDir) else { continue }
            if isDir.boolValue {
                if let e = fm.enumerator(at: url, includingPropertiesForKeys: [.isRegularFileKey], options: [.skipsHiddenFiles]) {
                    for case let child as URL in e {
                        let vals = try? child.resourceValues(forKeys: [.isRegularFileKey])
                        if vals?.isRegularFile == true {
                            collectPhoto(child)
                        }
                    }
                }
            } else {
                collectPhoto(url)
            }
        }

        if !added.isEmpty {
            let sorted = added.sorted { $0.fileName < $1.fileName }
            appState.photoLUTItems.append(contentsOf: sorted)
            if appState.previewPhotoURL == nil {
                appState.previewPhotoURL = sorted.first?.sourceURL
            }
            appState.photoLUTStatusText = "已就绪：共 \(appState.photoLUTItems.count) 张照片待染色"
        }
    }

    @MainActor
    private func pickPhotoLUTOutputDir() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.directoryURL = appState.photoLUTOutputDir
        panel.prompt = "选择照片染色导出目录"
        if panel.runModal() == .OK, let url = panel.url {
            appState.photoLUTOutputDir = url
        }
    }

    @MainActor
    private func startPhotoLUTBatch() {
        let strategy = appState.photoLUTStrategy
        var targetIndices = appState.photoLUTItems.indices.filter { idx in
            let item = appState.photoLUTItems[idx]
            let s = item.status
            return (s == .pending || s == .failed || s == .cancelled) && PhotoLUTProcessor.matches(url: item.sourceURL, strategy: strategy)
        }
        if targetIndices.isEmpty {
            let doneIndices = appState.photoLUTItems.indices.filter { idx in
                let item = appState.photoLUTItems[idx]
                return item.status == .done && PhotoLUTProcessor.matches(url: item.sourceURL, strategy: strategy)
            }
            for idx in doneIndices {
                appState.photoLUTItems[idx].status = .pending
                appState.photoLUTItems[idx].errorMessage = nil
            }
            targetIndices = doneIndices
        }
        guard !targetIndices.isEmpty else { return }

        let options = PhotoLUTOptions(
            grading: appState.dyeGradingConfig,
            strategy: strategy,
            exportFormat: appState.photoLUTExportFormat,
            outputDir: appState.photoLUTOutputDir
        )
        let snapshot = targetIndices.map { appState.photoLUTItems[$0] }
        var indexByID: [UUID: Int] = [:]
        indexByID.reserveCapacity(appState.photoLUTItems.count)
        for (i, it) in appState.photoLUTItems.enumerated() {
            indexByID[it.id] = i
        }

        photoCancelLock.lock()
        photoBatchCancelled = false
        photoCancelLock.unlock()

        let hwBadge = HardwareAccelerator.shared.capabilities.shortBadge
        let workersCount = HardwareAccelerator.shared.recommendedPhotoConcurrency
        appState.isProcessingPhotos = true
        appState.photoLUTProgress = 0
        appState.photoLUTStatusText = "启动 \(hwBadge) (\(workersCount) 线程并发) 照片染色…"

        photoLUTQueue.async { [weak self] in
            guard let self = self else { return }
            let total = snapshot.count
            let countLock = NSLock()
            let workerQueue = DispatchQueue(label: "io.github.ditautoimport.photolut.workers", qos: .userInitiated, attributes: .concurrent)
            let sem = DispatchSemaphore(value: workersCount)
            let group = DispatchGroup()

            struct PendingPhotoPatch: Sendable {
                let id: UUID
                let status: TranscodeItemStatus
                let outputPath: String?
                let errorMessage: String?
            }

            var doneCount = 0
            var failCount = 0
            var finishedCount = 0
            var didCancel = false
            var pendingPatches: [PendingPhotoPatch] = []
            var lastUIEmit = Date.distantPast

            func flushPatchesToUI(latestFileName: String?, force: Bool) {
                countLock.lock()
                let now = Date()
                if !force && now.timeIntervalSince(lastUIEmit) < 0.065 {
                    countLock.unlock()
                    return
                }
                lastUIEmit = now
                let patches = pendingPatches
                pendingPatches.removeAll(keepingCapacity: true)
                let fin = finishedCount
                countLock.unlock()

                guard !patches.isEmpty || force else { return }
                Task { @MainActor in
                    let count = self.appState.photoLUTItems.count
                    for p in patches {
                        if let fastIdx = indexByID[p.id], fastIdx < count, self.appState.photoLUTItems[fastIdx].id == p.id {
                            self.appState.photoLUTItems[fastIdx].status = p.status
                            if let out = p.outputPath { self.appState.photoLUTItems[fastIdx].outputPath = out }
                            if let err = p.errorMessage { self.appState.photoLUTItems[fastIdx].errorMessage = err }
                        } else if let fallbackIdx = self.appState.photoLUTItems.firstIndex(where: { $0.id == p.id }) {
                            self.appState.photoLUTItems[fallbackIdx].status = p.status
                            if let out = p.outputPath { self.appState.photoLUTItems[fallbackIdx].outputPath = out }
                            if let err = p.errorMessage { self.appState.photoLUTItems[fallbackIdx].errorMessage = err }
                        }
                    }
                    self.appState.photoLUTProgress = Double(fin) / Double(max(1, total))
                    if let fn = latestFileName {
                        self.appState.photoLUTStatusText = "[\(fin)/\(total)] 已完成 \(fn)"
                    }
                }
            }

            for item in snapshot {
                let itemID = item.id
                self.photoCancelLock.lock()
                let cancelled = self.photoBatchCancelled
                self.photoCancelLock.unlock()
                if cancelled {
                    didCancel = true
                    break
                }

                sem.wait()
                group.enter()
                workerQueue.async {
                    defer {
                        sem.signal()
                        group.leave()
                    }
                    self.photoCancelLock.lock()
                    let c = self.photoBatchCancelled
                    self.photoCancelLock.unlock()
                    if c {
                        countLock.lock()
                        pendingPatches.append(PendingPhotoPatch(id: itemID, status: .cancelled, outputPath: nil, errorMessage: nil))
                        countLock.unlock()
                        flushPatchesToUI(latestFileName: nil, force: false)
                        return
                    }

                    countLock.lock()
                    pendingPatches.append(PendingPhotoPatch(id: itemID, status: .running, outputPath: nil, errorMessage: nil))
                    countLock.unlock()
                    flushPatchesToUI(latestFileName: nil, force: false)

                    autoreleasepool {
                        do {
                            let outURL = try PhotoLUTProcessor.processPhoto(sourceURL: item.sourceURL, options: options)
                            countLock.lock()
                            doneCount += 1
                            finishedCount += 1
                            pendingPatches.append(PendingPhotoPatch(id: itemID, status: .done, outputPath: outURL.path, errorMessage: nil))
                            countLock.unlock()
                            flushPatchesToUI(latestFileName: item.fileName, force: false)
                        } catch {
                            countLock.lock()
                            failCount += 1
                            finishedCount += 1
                            pendingPatches.append(PendingPhotoPatch(id: itemID, status: .failed, outputPath: nil, errorMessage: error.localizedDescription))
                            countLock.unlock()
                            flushPatchesToUI(latestFileName: nil, force: false)
                        }
                    }
                }
            }

            group.wait()
            flushPatchesToUI(latestFileName: nil, force: true)

            if didCancel {
                Task { @MainActor in
                    for item in snapshot {
                        if let idx = self.appState.photoLUTItems.firstIndex(where: { $0.id == item.id }),
                           self.appState.photoLUTItems[idx].status == .pending {
                            self.appState.photoLUTItems[idx].status = .cancelled
                        }
                    }
                    self.appState.isProcessingPhotos = false
                    self.appState.photoLUTStatusText = "已停止照片导出（已完成 \(doneCount)/\(total)）"
                }
                return
            }

            let summary = "照片染色完成：成功 \(doneCount) 张" + (failCount > 0 ? "，失败 \(failCount) 张" : "")
            HistoryStore.shared.append(TaskHistoryEntry(
                timestamp: Date(),
                deviceName: "照片染色",
                note: LUTLibrary.shared.lutName(for: options.grading.lutID),
                resultText: summary,
                status: failCount == 0 ? .done : .failed
            ))
            Notifier.send(title: "照片风格染色完成", body: summary)

            Task { @MainActor in
                self.appState.isProcessingPhotos = false
                self.appState.photoLUTStatusText = summary
                self.appState.history = HistoryStore.shared.recent()
            }
        }
    }

    @MainActor
    private func cancelPhotoLUTBatch() {
        photoCancelLock.lock()
        photoBatchCancelled = true
        photoCancelLock.unlock()
        appState.photoLUTStatusText = "正在停止照片染色导出…"
    }

    // MARK: - Tab 3 Creative LUT Dyeing (Videos)

    @MainActor
    private func pickPreviewSampleVideo() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [.mpeg4Movie, .quickTimeMovie, .movie, .avi]
        panel.prompt = "选择视频预览样片"
        if panel.runModal() == .OK, let url = panel.url {
            appState.previewVideoURL = url
        }
    }

    @MainActor
    private func pickVideoDyeOutputDir() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.directoryURL = appState.videoDyeOutputDir
        panel.prompt = "选择视频染色导出目录"
        if panel.runModal() == .OK, let url = panel.url {
            appState.videoDyeOutputDir = url
        }
    }

    @MainActor
    private func startVideoDyeBatch() {
        var targetIndices = appState.videoDyeItems.indices.filter {
            let s = appState.videoDyeItems[$0].status
            return s == .pending || s == .failed || s == .cancelled
        }
        if targetIndices.isEmpty {
            let doneIndices = appState.videoDyeItems.indices.filter { appState.videoDyeItems[$0].status == .done }
            for idx in doneIndices {
                appState.videoDyeItems[idx].status = .pending
                appState.videoDyeItems[idx].progress = 0
                appState.videoDyeItems[idx].errorMessage = nil
            }
            targetIndices = doneIndices
        }
        guard !targetIndices.isEmpty else { return }

        let options = TranscodeOptions(
            codecPreset: appState.videoDyeCodec,
            format: appState.videoDyeContainer,
            grading: appState.dyeGradingConfig,
            qualityRF: 20,
            maxResolution: appState.videoDyeMaxResolution,
            outputDir: appState.videoDyeOutputDir
        )
        let snapshot = targetIndices.map { appState.videoDyeItems[$0] }
        let lutName = LUTLibrary.shared.lutName(for: appState.dyeLUTID)

        appState.isProcessingVideoDye = true
        appState.videoDyeProgress = 0
        appState.videoDyeFPS = nil
        appState.videoDyeETA = nil
        appState.videoDyeStatusText = "正在启动 GPU 视频染色（\(lutName)）…"

        videoDyeQueue.async { [weak self] in
            guard let self = self else { return }
            var doneCount = 0
            var failCount = 0
            let total = snapshot.count

            for (pos, item) in snapshot.enumerated() {
                let itemID = item.id
                Task { @MainActor in
                    if let idx = self.appState.videoDyeItems.firstIndex(where: { $0.id == itemID }) {
                        self.appState.videoDyeItems[idx].status = .running
                        self.appState.videoDyeItems[idx].progress = 0
                    }
                    self.appState.videoDyeStatusText = "[\(pos + 1)/\(total)] 正在染色 \(item.fileName)..."
                }

                do {
                    let outURL = try self.videoDyeRunner.transcode(sourceURL: item.sourceURL, options: options) { prog in
                        Task { @MainActor in
                            if let idx = self.appState.videoDyeItems.firstIndex(where: { $0.id == itemID }) {
                                self.appState.videoDyeItems[idx].progress = prog.fraction
                            }
                            self.appState.videoDyeProgress = (Double(pos) + prog.fraction) / Double(total)
                            self.appState.videoDyeFPS = prog.fps
                            self.appState.videoDyeETA = prog.eta
                        }
                    }
                    doneCount += 1
                    Task { @MainActor in
                        if let idx = self.appState.videoDyeItems.firstIndex(where: { $0.id == itemID }) {
                            self.appState.videoDyeItems[idx].status = .done
                            self.appState.videoDyeItems[idx].progress = 1.0
                            self.appState.videoDyeItems[idx].outputPath = outURL.path
                        }
                        self.appState.videoDyeProgress = Double(pos + 1) / Double(total)
                    }
                } catch TranscodeError.cancelled {
                    Task { @MainActor in
                        if let idx = self.appState.videoDyeItems.firstIndex(where: { $0.id == itemID }) {
                            self.appState.videoDyeItems[idx].status = .cancelled
                        }
                        self.appState.isProcessingVideoDye = false
                        self.appState.videoDyeFPS = nil
                        self.appState.videoDyeETA = nil
                        self.appState.videoDyeStatusText = "已停止视频染色（已完成 \(doneCount)/\(total)）"
                    }
                    return
                } catch {
                    failCount += 1
                    Task { @MainActor in
                        if let idx = self.appState.videoDyeItems.firstIndex(where: { $0.id == itemID }) {
                            self.appState.videoDyeItems[idx].status = .failed
                            self.appState.videoDyeItems[idx].errorMessage = error.localizedDescription
                        }
                    }
                }
            }

            let summary = "视频染色完成：成功 \(doneCount) 个" + (failCount > 0 ? "，失败 \(failCount) 个" : "")
            HistoryStore.shared.append(TaskHistoryEntry(
                timestamp: Date(),
                deviceName: "视频染色",
                note: lutName,
                resultText: summary,
                status: failCount == 0 ? .done : .failed
            ))
            Notifier.send(title: "视频风格染色完成", body: summary)

            Task { @MainActor in
                self.appState.isProcessingVideoDye = false
                self.appState.videoDyeFPS = nil
                self.appState.videoDyeETA = nil
                self.appState.videoDyeStatusText = summary
                self.appState.history = HistoryStore.shared.recent()
            }
        }
    }

    @MainActor
    private func cancelVideoDyeBatch() {
        videoDyeRunner.cancel()
        appState.videoDyeStatusText = "正在停止视频染色…"
    }

    // MARK: - DIT Import Queue (Tab 1: Original / -709- Only / Both)

    @MainActor
    private func startBatchImport(
        scans: [ScanResult],
        note: String,
        destURL: URL,
        extraDestURLs: [URL],
        hashAlgorithm: HashAlgorithm,
        videoExportMode: VideoImportExportMode,
        codec: TranscodeCodecPreset,
        colorOverride: ColorSpaceProfile?
    ) {
        guard !scans.isEmpty else { return }
        DestinationBookmarkStore.saveSelection(destURL)
        let names = scans.map(\.volumeName).joined(separator: " + ")
        let destDesc = extraDestURLs.isEmpty ? "单盘" : "\(extraDestURLs.count + 1) 盘同步"
        Notifier.send(title: "开始导入（\(destDesc)）", body: "\(names) · 备注：\(note)")

        for scan in scans {
            enqueueJob(QueuedJob(
                scan: scan,
                note: note,
                destRoot: destURL,
                extraDestRoots: extraDestURLs,
                hashAlgorithm: hashAlgorithm,
                resumingJournal: nil,
                videoExportMode: videoExportMode,
                restoreCodec: codec,
                videoColorOverride: colorOverride
            ))
        }
    }

    private func enqueueJob(_ job: QueuedJob) {
        let onMain = { [weak self] in
            guard let self = self else { return }
            self.pendingJobCount += 1
            self.statusMenu?.updateIconTitle(isRunning: true)
            Task { @MainActor in
                self.appState?.isJobRunning = true
            }
        }
        if Thread.isMainThread {
            onMain()
        } else {
            DispatchQueue.main.async(execute: onMain)
        }

        jobQueue.async { [weak self] in
            self?.executeJob(job)
        }
    }

    private func cancelImportVideoRestore() {
        importRestoreLock.lock()
        importRestoreCancelled = true
        let runner = activeImportTranscodeRunner
        importRestoreLock.unlock()
        runner?.cancel()
        Task { @MainActor in
            self.appState?.statusMessage = "正在跳过剩余 Rec.709 还原（原片已安全归档）…"
        }
    }

    private func executeJob(_ job: QueuedJob) {
        let jobCreatedAt = Date()
        let accessed = job.destRoot.startAccessingSecurityScopedResource()
        let accessedExtras = job.extraDestRoots.map { ($0, $0.startAccessingSecurityScopedResource()) }
        defer {
            if accessed { job.destRoot.stopAccessingSecurityScopedResource() }
            for (u, ok) in accessedExtras where ok { u.stopAccessingSecurityScopedResource() }
        }

        let destCount = 1 + job.extraDestRoots.count
        let jobTitle = "\(job.scan.effectiveDisplayName) (\(job.scan.volumeName)) · \(job.note)"
        DispatchQueue.main.async {
            self.activeJobDescription = jobTitle
            self.activeProgressDetail = "准备中…"
            self.statusMenu.updateIconTitle(isRunning: true)
            Task { @MainActor in
                self.appState?.isJobRunning = true
                self.appState?.isRestoringVideosOnImport = false
                self.appState?.importRestoreProgress = 0
                self.appState?.currentJobTitle = jobTitle
                self.appState?.currentStage = .scanning
                self.appState?.copiedCount = 0
                self.appState?.verifiedCount = 0
                self.appState?.liveCompleted = 0
                self.appState?.totalFiles = job.scan.files.count
                self.appState?.liveTotal = job.scan.livePrimaryCount
                self.appState?.copyDestCount = destCount
                self.appState?.perDestProgress = [Double](repeating: 0, count: destCount)
                self.appState?.perDestSpeedMBps = [Double](repeating: 0, count: destCount)
                self.appState?.totalSpeedMBps = 0
                self.appState?.copyRetryCount = 0
                self.appState?.statusMessage = destCount > 1 ? "准备多路径同步导入（\(destCount) 盘）…" : "准备执行导入流水线…"
            }
        }

        let runner = JobRunner()
        let wants709Export = (job.resumingJournal == nil) &&
            (job.videoExportMode == .rec709Only || job.videoExportMode == .both) &&
            job.scan.nonLiveVideoFilesCount > 0
        let excludeNonLiveVideos = (job.resumingJournal == nil) && (job.videoExportMode == .rec709Only)

        let outcome = runner.run(
            scan: job.scan,
            note: job.note,
            destRoot: job.destRoot,
            reservedFolderNames: &reservedNamesInSession,
            resumingJournal: job.resumingJournal,
            excludeNonLiveVideos: excludeNonLiveVideos,
            extraDestRoots: job.extraDestRoots,
            hashAlgorithm: job.hashAlgorithm,
            maxVerifyRetries: 3
        ) { [weak self] prog in
            DispatchQueue.main.async {
                let effectiveStage: JobStatus = (prog.stage == .done && wants709Export) ? .committing : prog.stage
                let stageStr: String
                switch prog.stage {
                case .copying:
                    let spd = prog.totalSpeedMBps > 0.1 ? String(format: " · %.0f MB/s", prog.totalSpeedMBps) : ""
                    stageStr = "拷贝中：\(prog.copiedCount)/\(prog.totalFiles)\(spd)"
                case .verifying:
                    stageStr = "\(job.hashAlgorithm.shortName) 校验中：\(prog.verifiedCount)/\(prog.totalFiles)"
                case .generating:
                    stageStr = "生成实况照片：\(prog.liveCompleted)/\(prog.liveTotal)"
                case .committing:
                    stageStr = "原子提交目录…"
                case .done where wants709Export:
                    stageStr = "正在导出 -709- 标准色彩目录…"
                default:
                    stageStr = prog.message
                }
                self?.activeProgressDetail = stageStr
                Task { @MainActor in
                    self?.appState?.currentStage = effectiveStage
                    self?.appState?.copiedCount = prog.copiedCount
                    self?.appState?.totalFiles = prog.totalFiles
                    self?.appState?.verifiedCount = prog.verifiedCount
                    self?.appState?.liveCompleted = prog.liveCompleted
                    self?.appState?.liveTotal = prog.liveTotal
                    self?.appState?.copyDestCount = prog.destCount
                    self?.appState?.perDestProgress = prog.perDestProgress
                    self?.appState?.perDestSpeedMBps = prog.perDestSpeedMBps
                    self?.appState?.totalSpeedMBps = prog.totalSpeedMBps
                    self?.appState?.copyRetryCount = prog.retryCount
                    self?.appState?.statusMessage = stageStr
                }
            }
        }

        var transcodeDoneCount = 0
        var transcodeFailCount = 0
        var transcodeCancelled = false
        let resolvedInputProfile = job.videoColorOverride ?? job.scan.detectedVideoColorSpace

        if outcome.status == .done && wants709Export {
            let tcRunner = TranscodeRunner()
            importRestoreLock.lock()
            activeImportTranscodeRunner = tcRunner
            importRestoreCancelled = false
            importRestoreLock.unlock()

            DispatchQueue.main.async {
                Task { @MainActor in
                    self.appState?.isRestoringVideosOnImport = true
                    self.appState?.importRestoreProgress = 0
                }
            }

            let exportOutcome = Rec709ImportExporter.export(
                scan: job.scan,
                note: job.note,
                destRoot: job.destRoot,
                codec: job.restoreCodec,
                inputColorOverride: job.videoColorOverride,
                reservedFolderNames: &reservedNamesInSession,
                runner: tcRunner,
                localSourceOverrides: outcome.copiedFileURLMap,
                maxParallelClips: 2,
                isCancelledCheck: { [weak self] in
                    guard let self = self else { return true }
                    self.importRestoreLock.lock()
                    let c = self.importRestoreCancelled
                    self.importRestoreLock.unlock()
                    return c
                },
                progress: { [weak self] fraction, msg in
                    DispatchQueue.main.async {
                        self?.activeProgressDetail = msg
                        Task { @MainActor in
                            self?.appState?.importRestoreProgress = fraction
                            self?.appState?.statusMessage = msg
                        }
                    }
                }
            )

            transcodeDoneCount = exportOutcome.doneCount
            transcodeFailCount = exportOutcome.failCount
            transcodeCancelled = exportOutcome.cancelled

            RunLog.appendExtraFoldersToLogAndRollback(
                logURL: outcome.logURL,
                rollbackURL: outcome.rollbackURL,
                extraFolders: exportOutcome.committedFolders
            )

            importRestoreLock.lock()
            activeImportTranscodeRunner = nil
            importRestoreLock.unlock()

            DispatchQueue.main.async {
                Task { @MainActor in
                    self.appState?.isRestoringVideosOnImport = false
                    self.appState?.importRestoreProgress = 1.0
                }
            }
        }

        var resultText: String
        switch outcome.status {
        case .done:
            if outcome.totalCopiedFiles == 0 && transcodeDoneCount > 0 {
                resultText = "直出 -709-（\(transcodeDoneCount)个）"
            } else if outcome.liveGeneratedCount > 0 {
                resultText = "完成（\(outcome.totalCopiedFiles)文件, 实况\(outcome.liveGeneratedCount)条）"
            } else {
                resultText = "完成（\(outcome.totalCopiedFiles)文件）"
            }
            if (outcome.totalCopiedFiles > 0 || transcodeFailCount > 0 || transcodeCancelled) && (transcodeDoneCount > 0 || transcodeFailCount > 0 || transcodeCancelled) {
                let tag = resolvedInputProfile == .rec709 ? job.restoreCodec.shortBadge : "\(resolvedInputProfile.shortBadge)→709"
                resultText += " + 709目录\(transcodeDoneCount)个(\(tag))"
                if transcodeFailCount > 0 {
                    resultText += ", \(transcodeFailCount)失败"
                }
                if transcodeCancelled {
                    resultText += ", 已跳过剩余"
                }
            }
            Notifier.send(
                title: transcodeDoneCount > 0 ? "导卡与 -709- 导出完成" : "导入完成",
                body: "\(job.scan.volumeName) · \(resultText)"
            )
        case .interrupted:
            resultText = "已中断（保留 .partial 可续传）"
            Notifier.send(title: "导入中断", body: "\(job.scan.volumeName): \(outcome.errorMessage ?? "设备断开")")
        case .failed:
            resultText = "失败"
            Notifier.send(title: "导入失败", body: "\(job.scan.volumeName): \(outcome.errorMessage ?? "未知错误")")
        default:
            resultText = outcome.status.rawValue
        }

        if outcome.status != .interrupted {
            HistoryStore.shared.append(TaskHistoryEntry(
                jobId: outcome.jobId,
                timestamp: Date(),
                deviceName: job.scan.effectiveDisplayName,
                note: job.note,
                resultText: resultText,
                status: outcome.status
            ))

            let reportRec = OffloadReportRecord(
                jobId: outcome.jobId,
                createdAt: jobCreatedAt,
                completedAt: Date(),
                durationSeconds: outcome.durationSeconds,
                deviceName: job.scan.effectiveDisplayName,
                volumeName: job.scan.volumeName,
                note: job.note,
                status: outcome.status,
                destinationPaths: outcome.destinationRoots.isEmpty ? ([job.destRoot.path] + job.extraDestRoots.map(\.path)) : outcome.destinationRoots,
                committedFolders: (outcome.committedFolders + outcome.extraCommittedFolders).map(\.path),
                totalFiles: outcome.totalCopiedFiles,
                verifiedFiles: outcome.status == .done ? outcome.totalCopiedFiles : 0,
                totalBytes: outcome.totalBytes,
                averageSpeedMBps: outcome.averageSpeedMBps,
                hashAlgorithm: outcome.hashAlgorithm,
                retryCount: outcome.retryCount,
                liveGeneratedCount: outcome.liveGeneratedCount,
                rec709ExportedCount: transcodeDoneCount,
                fileSummaries: outcome.fileSummaries
            )
            OffloadReportStore.shared.append(reportRec)
        }

        let interruptedList = JournalStore.listInterruptedJobs()
        let latestReports = OffloadReportStore.shared.allRecords()

        DispatchQueue.main.async {
            self.pendingJobCount = max(0, self.pendingJobCount - 1)
            let allDone = (self.pendingJobCount == 0)
            if allDone {
                self.activeJobDescription = nil
                self.activeProgressDetail = nil
                self.statusMenu.updateIconTitle(isRunning: false)
            }
            Task { @MainActor in
                self.appState?.isRestoringVideosOnImport = false
                if allDone {
                    self.appState?.isJobRunning = false
                }
                self.appState?.currentStage = outcome.status
                self.appState?.history = HistoryStore.shared.recent()
                self.appState?.reportRecords = latestReports
                self.appState?.resumableJobs = interruptedList
                self.appState?.statusMessage = outcome.status == .done
                    ? "完成：\(resultText)"
                    : (outcome.errorMessage ?? resultText)
            }
        }
    }
}
