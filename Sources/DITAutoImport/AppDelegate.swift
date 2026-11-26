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
    let resumingJournal: JobJournal?
    let autoTranscode: Bool
    let transcodeCodec: TranscodeCodecPreset
    let transcodeColor: ColorSpaceTransform
    let skipLiveClips: Bool
}

final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private var statusMenu: StatusMenuController!
    private var volumeMonitor: VolumeMonitor!
    private var usbWatcher: USBWatcher!
    private var mainWindow: NSWindow?
    private var appState: AppState!

    private let scanQueue = DispatchQueue(label: "io.github.ditautoimport.scan", qos: .userInitiated, attributes: .concurrent)
    private let jobQueue = DispatchQueue(label: "io.github.ditautoimport.jobs", qos: .userInitiated)
    private let transcodeQueue = DispatchQueue(label: "io.github.ditautoimport.transcode", qos: .userInitiated)
    private let transcodeRunner = TranscodeRunner()

    private var pendingAutoPromptPaths: Set<String> = []
    private var debounceWorkItem: DispatchWorkItem?

    private var recognizedDevicesByPath: [String: ScanResult] = [:]
    private var unrecognizedDevicesByPath: [String: String] = [:]
    private var usbHint: String?

    private var activeJobDescription: String?
    private var activeProgressDetail: String?
    private var isJobRunning = false
    private var reservedNamesInSession = Set<String>()

    private let supportedVideoExts: Set<String> = ["MP4", "MOV", "MKV", "MXF", "AVI", "M4V", "MTS"]

    func applicationDidFinishLaunching(_ notification: Notification) {
        FontManager.registerBundledFonts()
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
        sender.orderOut(nil)
        return false
    }

    @MainActor
    private func setupMainUI() {
        let state = AppState()
        state.launchAtLoginEnabled = (SMAppService.mainApp.status == .enabled)
        state.handBrakeVersion = HandBrakeLocator.engineVersion()
        state.resumableJobs = JournalStore.listInterruptedJobs()

        // Tab 1 callbacks
        state.onStartImport = { [weak self] scans, note, destURL in
            self?.startBatchImport(scans: scans, note: note, destURL: destURL)
        }
        state.onPickManualSource = { [weak self] in
            self?.pickManualSourceFolder()
        }
        state.onPickDestination = { [weak self] in
            self?.pickDestinationFolder()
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

        // Tab 2 callbacks
        state.onAddTranscodeFiles = { [weak self] in
            self?.pickTranscodeFiles()
        }
        state.onAddTranscodeFolder = { [weak self] in
            self?.pickTranscodeFolder()
        }
        state.onDropTranscodeURLs = { [weak self] urls in
            self?.enqueueTranscodeURLs(urls)
        }
        state.onRemoveTranscodeItem = { [weak self] id in
            self?.appState.transcodeItems.removeAll { $0.id == id }
        }
        state.onClearTranscodeItems = { [weak self] in
            self?.appState.transcodeItems.removeAll()
            self?.appState.transcodeOverallProgress = 0
            self?.appState.transcodeOverallText = "支持 Apple ProRes 全系 · RED Log3G10 色彩流 · HandBrake 编码"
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
        state.onPickCustomLUT = { [weak self] in
            self?.pickCustomCubeLUT()
        }
        state.onStartTranscode = { [weak self] in
            self?.startTranscodeBatch()
        }
        state.onCancelTranscode = { [weak self] in
            self?.cancelTranscodeBatch()
        }

        self.appState = state

        let hosting = NSHostingController(rootView: MainWindowView(state: state))
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1080, height: 690),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.title = "DIT Auto Import"
        window.titlebarAppearsTransparent = true
        window.isMovableByWindowBackground = true
        window.appearance = NSAppearance(named: .aqua)
        window.backgroundColor = NSColor(red: 0.957, green: 0.953, blue: 0.937, alpha: 1.0)
        window.minSize = NSSize(width: 980, height: 640)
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
                    self.enqueueJob(QueuedJob(
                        scan: scan,
                        note: interrupted.note,
                        destRoot: destURL,
                        resumingJournal: interrupted,
                        autoTranscode: false,
                        transcodeCodec: .prores422HQ,
                        transcodeColor: .keepOriginal,
                        skipLiveClips: true
                    ))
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
                state.statusMessage = "已就绪：请输入出行备注并点击“开始安全导入”"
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
            enqueueJob(QueuedJob(
                scan: mountedScan,
                note: journal.note,
                destRoot: destURL,
                resumingJournal: journal,
                autoTranscode: false,
                transcodeCodec: .prores422HQ,
                transcodeColor: .keepOriginal,
                skipLiveClips: true
            ))
            return
        }

        if let srcPath = journal.sourceRootPath, FileManager.default.fileExists(atPath: srcPath) {
            let url = URL(fileURLWithPath: srcPath, isDirectory: true)
            let scan = Scanner.scan(root: url, deviceHint: journal.device, volumeUUIDOverride: journal.volumeUUID, aliasStore: .shared)
            let destURL = URL(fileURLWithPath: journal.destRoot, isDirectory: true)
            enqueueJob(QueuedJob(
                scan: scan,
                note: journal.note,
                destRoot: destURL,
                resumingJournal: journal,
                autoTranscode: false,
                transcodeCodec: .prores422HQ,
                transcodeColor: .keepOriginal,
                skipLiveClips: true
            ))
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
            if url.standardizedFileURL.path != DestinationBookmarkStore.defaultDesktopURL.standardizedFileURL.path {
                appState.lastSavedURL = url
            }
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

    // MARK: - Transcode Actions (Tab 2)

    @MainActor
    private func pickTranscodeFiles() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = true
        panel.allowedContentTypes = [.mpeg4Movie, .quickTimeMovie, .movie, .avi]
        panel.prompt = "添加到转码队列"
        if panel.runModal() == .OK {
            enqueueTranscodeURLs(panel.urls)
        }
    }

    @MainActor
    private func pickTranscodeFolder() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        panel.prompt = "扫描文件夹内视频"
        if panel.runModal() == .OK {
            enqueueTranscodeURLs(panel.urls)
        }
    }

    @MainActor
    private func pickCustomCubeLUT() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        if let cubeType = UTType(filenameExtension: "cube") {
            panel.allowedContentTypes = [cubeType]
        }
        panel.prompt = "选择 .cube 3D LUT"
        if panel.runModal() == .OK, let url = panel.url {
            appState.transcodeOptions.colorTransform = .customCubeLUT
            appState.transcodeOptions.customLUTURL = url
        }
    }

    @MainActor
    private func enqueueTranscodeURLs(_ urls: [URL]) {
        let fm = FileManager.default
        var existingPaths = Set(appState.transcodeItems.map(\.sourceURL.path))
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

        if !added.isEmpty {
            appState.transcodeItems.append(contentsOf: added.sorted { $0.fileName < $1.fileName })
            appState.transcodeOverallText = "已就绪：共 \(appState.transcodeItems.count) 个视频待转码"
        }
    }

    @MainActor
    private func pickTranscodeOutputDir() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.directoryURL = appState.transcodeOptions.outputDir
        panel.prompt = "选择转码输出目录"
        if panel.runModal() == .OK, let url = panel.url {
            appState.transcodeOptions.outputDir = url
        }
    }

    @MainActor
    private func startTranscodeBatch() {
        let targetIndices = appState.transcodeItems.indices.filter {
            let s = appState.transcodeItems[$0].status
            return s == .pending || s == .failed || s == .cancelled
        }
        guard !targetIndices.isEmpty else { return }

        let options = appState.transcodeOptions
        let itemsSnapshot = targetIndices.map { (idx: $0, item: appState.transcodeItems[$0]) }
        appState.isTranscoding = true
        appState.transcodeOverallProgress = 0
        appState.transcodeFPS = nil
        appState.transcodeETA = nil
        appState.transcodeOverallText = "启动 \(options.codecPreset.shortBadge) 转码引擎…"

        transcodeQueue.async { [weak self] in
            guard let self = self else { return }
            var doneCount = 0
            var failCount = 0
            let total = itemsSnapshot.count

            for (pos, pair) in itemsSnapshot.enumerated() {
                Task { @MainActor in
                    if pair.idx < self.appState.transcodeItems.count {
                        self.appState.transcodeItems[pair.idx].status = .running
                        self.appState.transcodeItems[pair.idx].progress = 0
                        self.appState.transcodeOverallText = "[\(pos + 1)/\(total)] 正在转码 \(pair.item.fileName)..."
                    }
                }

                do {
                    let outURL = try self.transcodeRunner.transcode(sourceURL: pair.item.sourceURL, options: options) { prog in
                        Task { @MainActor in
                            if pair.idx < self.appState.transcodeItems.count {
                                self.appState.transcodeItems[pair.idx].progress = prog.fraction
                            }
                            self.appState.transcodeOverallProgress = (Double(pos) + prog.fraction) / Double(total)
                            self.appState.transcodeFPS = prog.fps
                            self.appState.transcodeETA = prog.eta
                        }
                    }
                    doneCount += 1
                    Task { @MainActor in
                        if pair.idx < self.appState.transcodeItems.count {
                            self.appState.transcodeItems[pair.idx].status = .done
                            self.appState.transcodeItems[pair.idx].progress = 1.0
                            self.appState.transcodeItems[pair.idx].outputPath = outURL.path
                        }
                        self.appState.transcodeOverallProgress = Double(pos + 1) / Double(total)
                    }
                } catch TranscodeError.cancelled {
                    Task { @MainActor in
                        if pair.idx < self.appState.transcodeItems.count {
                            self.appState.transcodeItems[pair.idx].status = .cancelled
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
                        if pair.idx < self.appState.transcodeItems.count {
                            self.appState.transcodeItems[pair.idx].status = .failed
                            self.appState.transcodeItems[pair.idx].errorMessage = error.localizedDescription
                        }
                    }
                }
            }

            let summary = "转码完成：成功 \(doneCount) 个" + (failCount > 0 ? "，失败 \(failCount) 个" : "")
            HistoryStore.shared.append(TaskHistoryEntry(
                timestamp: Date(),
                deviceName: options.codecPreset.shortBadge,
                note: options.colorTransform.shortBadge,
                resultText: summary,
                status: failCount == 0 ? .done : .failed
            ))
            Notifier.send(title: "视频转码完成", body: summary)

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

    // MARK: - DIT Import Queue (Tab 1)

    @MainActor
    private func startBatchImport(scans: [ScanResult], note: String, destURL: URL) {
        guard !scans.isEmpty else { return }
        DestinationBookmarkStore.saveSelection(destURL)
        let names = scans.map(\.volumeName).joined(separator: " + ")
        Notifier.send(title: "开始导入", body: "\(names) · 备注：\(note)")

        let autoTC = appState.autoTranscodeOnImport
        let tcCodec = appState.importTranscodeCodec
        let tcColor = appState.importTranscodeColor
        let skipLive = appState.skipLiveClipsWhenTranscodingImport

        for scan in scans {
            enqueueJob(QueuedJob(
                scan: scan,
                note: note,
                destRoot: destURL,
                resumingJournal: nil,
                autoTranscode: autoTC,
                transcodeCodec: tcCodec,
                transcodeColor: tcColor,
                skipLiveClips: skipLive
            ))
        }
    }

    private func enqueueJob(_ job: QueuedJob) {
        jobQueue.async { [weak self] in
            self?.executeJob(job)
        }
    }

    private func executeJob(_ job: QueuedJob) {
        let accessed = job.destRoot.startAccessingSecurityScopedResource()
        defer {
            if accessed { job.destRoot.stopAccessingSecurityScopedResource() }
        }

        let jobTitle = "\(job.scan.effectiveDisplayName) (\(job.scan.volumeName)) · \(job.note)"
        DispatchQueue.main.async {
            self.isJobRunning = true
            self.activeJobDescription = jobTitle
            self.activeProgressDetail = "准备中…"
            self.statusMenu.updateIconTitle(isRunning: true)
            Task { @MainActor in
                self.appState?.isJobRunning = true
                self.appState?.currentJobTitle = jobTitle
                self.appState?.currentStage = .scanning
                self.appState?.copiedCount = 0
                self.appState?.verifiedCount = 0
                self.appState?.liveCompleted = 0
                self.appState?.totalFiles = job.scan.files.count
                self.appState?.liveTotal = job.scan.livePrimaryCount
                self.appState?.statusMessage = "准备执行导入流水线…"
            }
        }

        let runner = JobRunner()
        let outcome = runner.run(
            scan: job.scan,
            note: job.note,
            destRoot: job.destRoot,
            reservedFolderNames: &reservedNamesInSession,
            resumingJournal: job.resumingJournal
        ) { [weak self] prog in
            DispatchQueue.main.async {
                let stageStr: String
                switch prog.stage {
                case .copying:
                    stageStr = "拷贝中：\(prog.copiedCount)/\(prog.totalFiles) · \(prog.message)"
                case .verifying:
                    stageStr = "MD5 校验中：\(prog.verifiedCount)/\(prog.totalFiles)"
                case .generating:
                    stageStr = "生成实况照片：\(prog.liveCompleted)/\(prog.liveTotal)"
                case .committing:
                    stageStr = "原子提交目录…"
                default:
                    stageStr = prog.message
                }
                self?.activeProgressDetail = stageStr
                Task { @MainActor in
                    self?.appState?.currentStage = prog.stage
                    self?.appState?.copiedCount = prog.copiedCount
                    self?.appState?.totalFiles = prog.totalFiles
                    self?.appState?.verifiedCount = prog.verifiedCount
                    self?.appState?.liveCompleted = prog.liveCompleted
                    self?.appState?.liveTotal = prog.liveTotal
                    self?.appState?.statusMessage = stageStr
                }
            }
        }

        var transcodeDoneCount = 0
        var transcodeFailCount = 0

        if outcome.status == .done && job.autoTranscode {
            let videos = collectCommittedVideos(
                in: outcome.committedFolders,
                skipLiveFolders: job.skipLiveClips && job.scan.nonLiveVideoFilesCount > 0
            )
            if !videos.isEmpty {
                let tcRunner = TranscodeRunner()
                let totalTC = videos.count
                for (i, item) in videos.enumerated() {
                    let msg = "已归档，正在同步转码 [\(i + 1)/\(totalTC)] \(item.fileURL.lastPathComponent) → \(job.transcodeCodec.shortBadge)"
                    DispatchQueue.main.async {
                        self.activeProgressDetail = msg
                        Task { @MainActor in
                            self.appState?.statusMessage = msg
                        }
                    }
                    let tcOpts = TranscodeOptions(
                        codecPreset: job.transcodeCodec,
                        format: job.transcodeCodec.defaultContainer,
                        colorTransform: job.transcodeColor,
                        outputDir: item.outputDir
                    )
                    do {
                        _ = try tcRunner.transcode(sourceURL: item.fileURL, options: tcOpts)
                        transcodeDoneCount += 1
                    } catch {
                        transcodeFailCount += 1
                    }
                }
            }
        }

        var resultText: String
        switch outcome.status {
        case .done:
            if outcome.liveGeneratedCount > 0 {
                resultText = "完成（\(outcome.totalCopiedFiles)文件, 实况\(outcome.liveGeneratedCount)条）"
            } else {
                resultText = "完成（\(outcome.totalCopiedFiles)文件）"
            }
            if transcodeDoneCount > 0 || transcodeFailCount > 0 {
                resultText += " + 转码\(transcodeDoneCount)个(\(job.transcodeCodec.shortBadge))"
                if transcodeFailCount > 0 {
                    resultText += ", \(transcodeFailCount)失败"
                }
            }
            Notifier.send(
                title: transcodeDoneCount > 0 ? "导卡与转码完成" : "导入完成",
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
                timestamp: Date(),
                deviceName: job.scan.effectiveDisplayName,
                note: job.note,
                resultText: resultText,
                status: outcome.status
            ))
        }

        let interruptedList = JournalStore.listInterruptedJobs()

        DispatchQueue.main.async {
            self.isJobRunning = false
            self.activeJobDescription = nil
            self.activeProgressDetail = nil
            self.statusMenu.updateIconTitle(isRunning: false)
            Task { @MainActor in
                self.appState?.isJobRunning = false
                self.appState?.currentStage = outcome.status
                self.appState?.history = HistoryStore.shared.recent()
                self.appState?.resumableJobs = interruptedList
                self.appState?.statusMessage = outcome.status == .done
                    ? "完成：\(resultText)"
                    : (outcome.errorMessage ?? resultText)
            }
        }
    }

    private func collectCommittedVideos(in committedFolders: [URL], skipLiveFolders: Bool) -> [(fileURL: URL, outputDir: URL)] {
        let fm = FileManager.default
        let targetExts: Set<String> = ["MP4", "MOV", "MXF", "MTS", "M4V"]
        var list: [(URL, URL)] = []

        for folder in committedFolders {
            if skipLiveFolders && folder.lastPathComponent.contains("-\(DITConfig.tokenLivePhoto)-") {
                continue
            }
            guard let items = try? fm.contentsOfDirectory(
                at: folder,
                includingPropertiesForKeys: [.isRegularFileKey],
                options: [.skipsHiddenFiles]
            ) else { continue }

            let outDir = folder.appendingPathComponent("transcoded", isDirectory: true)
            for url in items.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
                let vals = try? url.resourceValues(forKeys: [.isRegularFileKey])
                guard vals?.isRegularFile == true else { continue }
                let ext = url.pathExtension.uppercased()
                if targetExts.contains(ext) {
                    list.append((url, outDir))
                }
            }
        }
        return list
    }
}
