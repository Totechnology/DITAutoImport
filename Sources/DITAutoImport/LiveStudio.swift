import AppKit
import AVFoundation
import Combine
import SwiftUI
import UniformTypeIdentifiers
import DITCore

private struct LivePreset: Codable {
    let devices: [String]
    let orientations: [LiveOrientation]
    let grades: [LiveGrade]
    let mix: LiveMix
    let scene: LiveScene
    let fourth: Bool
    // Optional v3.4 fields preserve full backward decoding with v3.0-v3.3 presets.
    var supersampleFilter: LiveSupersampleFilter?
    var monitorHalfRate: Bool?
    var cameraNames: [String]?
    var audioInputNames: [String: String]?
}

/// Thread-safe per-camera frame counter & timestamp updated off the main thread in Metal fast-path mode.
private final class CameraFrameStatsBox: @unchecked Sendable {
    private let lock = NSLock()
    private var counts = [Int](repeating: 0, count: 4)
    private var lastTimes = [Double](repeating: 0, count: 4)
    private var raws = [LiveVideoGeometry](repeating: .landscape16x9, count: 4)

    func record(slot: Int, raw: LiveVideoGeometry, time: Double) {
        lock.lock()
        counts[slot] += 1
        lastTimes[slot] = time
        raws[slot] = raw
        lock.unlock()
    }

    func reset(slot: Int) {
        lock.lock()
        counts[slot] = 0
        lastTimes[slot] = 0
        lock.unlock()
    }

    func drainSnapshot() -> (counts: [Int], lastTimes: [Double], raws: [LiveVideoGeometry]) {
        lock.lock()
        let snap = (counts, lastTimes, raws)
        counts = [0, 0, 0, 0]
        lock.unlock()
        return snap
    }
}

@MainActor
final class MeterDisplay: ObservableObject {
    @Published var values = LiveMeters()
}

enum LiveTransport { case play, pause, stop, next, previous, loop, position(Double) }

@MainActor
final class MusicDisplay: ObservableObject {
    @Published var value = LiveMusicState()
}

@MainActor
final class LiveStudio: ObservableObject {
    static let labels = ["Sony A6700", "Pocket 4", "iPhone", "CAM 4", "Program", "Program · 竖屏"]
    static let movies = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Movies/DIT-Live", isDirectory: true)
    var onSummary: (([LiveCameraSource], LiveCameraPreviewStatus, LiveVideoGeometry, Bool) -> Void)?
    var onFinished: (() -> Void)?
    @Published var sources: [LiveCameraSource] = []
    @Published var selected = 0
    @Published var zoom: Int?
    @Published var fourth = false
    @Published var locked = false
    @Published var guides = false
    @Published var assist = LiveAssist.none {
        didSet { syncProgramEngine() }
    }
    @Published var wantsScopes = false {
        didSet { syncProgramEngine() }
    }
    @Published var supersampleFilter = LiveSupersampleFilter.catmullRom {
        didSet {
            for cam in cameras { cam.setSupersampleFilter(supersampleFilter) }
        }
    }
    @Published var monitorHalfRate = false {
        didSet { syncProgramEngine() }
    }
    @Published var telemetry = LiveProgramTelemetry()
    @Published var driverBusy = false
    @Published var scopes: [Int: LiveScopes] = [:]
    @Published var ids = [String](repeating: "", count: 4)
    @Published var status = [LiveCameraPreviewStatus](repeating: .idle, count: 4)
    @Published var geometry = [LiveVideoGeometry](repeating: .landscape16x9, count: 4)
    @Published var hardware = [Int: LiveVideoGeometry]()
    @Published var received = [LiveVideoGeometry](repeating: .landscape16x9, count: 4)
    @Published var fps = [Int](repeating: 0, count: 4)
    @Published var orientation = [LiveOrientation](repeating: LiveOrientation(), count: 4) {
        didSet {
            for n in orientation.indices where orientation[n] != oldValue[n] {
                cameras[n].setOrientation(orientation[n])
            }
        }
    }
    @Published var grades = [LiveGrade](repeating: LiveGrade(), count: 4) {
        didSet {
            for n in grades.indices where grades[n] != oldValue[n] { grade(n) }
        }
    }
    @Published var scene = LiveScene() {
        didSet {
            if oldValue.geometry != scene.geometry {
                windows[5].update(geometry: portraitGeometry)
                windows[4].update(geometry: scene.geometry)
            }
            if oldValue != scene { revision += 1; syncProgramEngine(); summary() }
        }
    }
    @Published var outputs = Set<Int>() {
        didSet { updateSleepAssertion(); syncProgramEngine() }
    }
    @Published var notice = "选择机位或自动匹配已连接设备"
    @Published var audioDevices: [LiveAudioDevice] = []
    @Published var mix = LiveMix() {
        didSet {
            if oldValue != mix {
                audio.plugins.sync(with: mix)
                if mixing {
                    audio.update(mix, devices: audioDevices)
                    if oldValue.strips.map(\.uid) != mix.strips.map(\.uid)
                        || oldValue.customTracks.map(\.uid) != mix.customTracks.map(\.uid)
                        || oldValue.inputUIDs != mix.inputUIDs {
                        refreshAudioPatch()
                    }
                }
            }
        }
    }
    @Published var installedPlugins: [LivePluginDescriptor] = []
    @Published var installedVST3Count: Int = 0
    @Published var activeInputs = Set<Int>()
    @Published var monitoring = false
    @Published var headphoneNotice = "监听关闭"
    @Published var sleepProtected = false
    let musicDisplay = MusicDisplay()
    private var music: LiveMusicDeck { audio.music }
    let taps = LiveTapResolver()
    private var manualSources = Set<Int>()
    var manualDestination = false
    @Published var mixing = false {
        didSet { updateSleepAssertion() }
    }
    @Published var audioPending = false
    @Published var audioNotice = "未开启混音"
    @Published var recording = false {
        didSet { updateSleepAssertion(); syncProgramEngine() }
    }
    @Published var finishing = false
    @Published var movie: URL?
    @Published var monitorLayers = [Int: CALayer]()
    @Published var programReady = false
    let program: CALayer
    let meters = MeterDisplay()
    private let cameras = (0..<4).map { _ in LiveCameraPreview() }
    private let windows = labels.map { LiveOutputWindowController(title: "DIT · " + $0) }
    private let clean: [CALayer]
    private let programEngine = LiveProgramEngine()
    private let gpuStats = CameraFrameStatsBox()
    private let audio = LiveAudioMixer()
    private let recorder = LiveRecorder()
    private let compositor = DispatchQueue(label: "dit.live.compose", qos: .userInteractive)
    private let colorQueue = DispatchQueue(label: "dit.live.color", qos: .userInitiated)
    private var pendingGrade = [Int: Task<Void, Never>]()
    private var latest: [Int: CGImage] = [:]
    private var counts = [Int](repeating: 0, count: 4)
    private var lastFrame = [Double](repeating: 0, count: 4)
    private var lastHeartbeat = 0.0, lastScope = 0.0
    private var timer: Timer?
    private var rendering = false
    private var revision = 0
    private var wanted = Set<Int>()
    private var awaitingCameras = Set<Int>()
    private var unboundCameras = Set<Int>()
    private var cameraNames = [String: String]()
    private var checkedCameras = 0.0
    private var syntheticCapture = false
    private var reconfiguring = Set<Int>()
    private var retry = [Int: Double]()
    private var audioGeneration = 0
    private var audioWanted = false
    private var audioNames: [String: String] = [:]
    private var pendingFollowTrack: Int?
    private var micRequestPending = false
    private var audioQuery = 0
    private var checkedDevices = 0.0
    private var scopeBusy = false
    private var gradeCache = [Int: (String, ColorCubeData)]()
    private var broadcastActivity: NSObjectProtocol?
    private var now: Double { ProcessInfo.processInfo.systemUptime }
    var slots: Range<Int> { 0..<(fourth ? 4 : 3) }
    var active: [Int] { slots.filter { running($0) } }
    var isBusy: Bool { !wanted.isEmpty || mixing || recording || !outputs.isEmpty }
    var portraitGeometry: LiveVideoGeometry {
        var copy = scene
        copy.vertical = true
        return copy.geometry
    }
    var lockedFormat: Bool { locked || recording || finishing }

    /// Live readiness check for streaming to macOS 抖音直播伴侣 / OBS.
    var isDITAudioDriverInstalled: Bool { LiveAudioDriverManager.isInstalledOnDisk }
    var isDITAudioDriverLoaded: Bool { LiveAudioDriverManager.isLoaded(in: audioDevices) }
    var hasDITAudioDestination: Bool {
        mix.destination == LiveAudioDriverManager.ditAudioCaptureUID && isDITAudioDriverLoaded
    }
    var hasVirtualAudioRoute: Bool {
        !mix.destination.isEmpty && audioDevices.contains(where: { $0.id == mix.destination && $0.isVirtual && $0.outputs >= 2 })
    }
    var hasDouyinWindowOpen: Bool {
        outputs.contains(5) || outputs.contains(4)
    }

    init() {
        self.program = LiveSurfaceLayerFactory.makeLayer()
        self.clean = Self.labels.map { _ in
            let layer = LiveSurfaceLayerFactory.makeLayer()
            layer.isHidden = true
            return layer
        }

        for idx in windows.indices {
            windows[idx].onClosed = { [weak self] in
                self?.outputs.remove(idx)
                self?.clean[idx].contents = nil
                self?.summary()
            }
        }

        if let engine = programEngine {
            var monMap: [Int: CALayer] = [:]
            var clnMap: [Int: CALayer] = [:]
            for i in 0..<4 {
                monMap[i] = cameras[i].monitorSurfaceLayer
                clnMap[i] = clean[i]
            }
            engine.attachLayers(
                monitors: monMap,
                cleanCameras: clnMap,
                programPreview: program,
                programOutput: clean[4],
                portraitOutput: clean[5]
            )
            engine.onFirstProgramFrame = { [weak self] in
                self?.programReady = true
            }
            engine.onTelemetry = { [weak self] stats in
                DispatchQueue.main.async {
                    self?.telemetry = stats
                }
            }
            engine.onScopesUpdated = { [weak self] maps in
                DispatchQueue.main.async {
                    self?.scopes = maps
                }
            }
        }

        for i in cameras.indices {
            let camera = cameras[i]
            camera.setSupersampleFilter(supersampleFilter)
            camera.onCSTLayerChanged = { [weak self] layer in self?.monitorLayers[i] = layer }
            camera.onCaptureFormat = { [weak self] value in self?.hardware[i] = value }
            camera.onGeometryChanged = { [weak self] size in
                guard let self else { return }
                self.geometry[i] = size
                self.windows[i].update(geometry: size)
                self.summary()
            }
            if let engine = programEngine {
                let statsBox = self.gpuStats
                camera.onGPUFrame = { frame in
                    engine.rings[i].push(frame)
                    statsBox.record(slot: i, raw: frame.rawGeometry, time: frame.captureTime)
                }
            }
            camera.onCleanFrame = { [weak self] frame, raw in
                guard let self else { return }
                let needsCompositeClock = self.latest.isEmpty && self.programEngine != nil
                self.latest[i] = frame
                if needsCompositeClock {
                    self.timer?.invalidate()
                    self.timer = nil
                    self.ensureClock()
                }
                self.lastFrame[i] = self.now
                self.counts[i] += 1
                if raw != self.received[i] { self.received[i] = raw }
                if self.outputs.contains(i) { self.clean[i].contents = frame }
            }
            camera.onPreviewChanged = { [weak self] state, _ in self?.changed(i, state) }
        }
        syncProgramEngine()
        cameras[0].onSourcesChanged = { [weak self] devices in
            guard let self, !self.syntheticCapture else { return }
            self.updateSources(devices)
        }
        audio.onMeters = { [weak self] values in
            DispatchQueue.main.async {
                guard let self else { return }
                self.meters.values = values
                let state = self.music.status
                if state != self.musicDisplay.value { self.musicDisplay.value = state }
            }
        }
        audio.onMonitor = { [weak self] connected, message in
            DispatchQueue.main.async {
                self?.monitoring = connected
                self?.headphoneNotice = message
            }
        }
        audio.onState = { [weak self] enabled, message, inputs in
            DispatchQueue.main.async {
                guard let self else { return }
                let starting = self.audioPending
                self.activeInputs = inputs
                self.mixing = enabled
                if !enabled { self.audioWanted = false; self.music.pause(); self.updateMusic() }
                self.audioPending = false
                if enabled && self.audioWanted {
                    if starting {
                        self.audio.update(self.mix, devices: self.audioDevices)
                        self.refreshAudioPatch()
                    }
                    self.resolvePendingAudio(starting: starting)
                }
                self.audioNotice = message
                if !enabled { self.meters.values = LiveMeters() }
            }
        }
        audio.onMix = { [weak recorder] samples, timestamp in recorder?.append(samples, time: timestamp) }
    }

    private func syncProgramEngine() {
        programEngine?.configure(
            scene: scene,
            monitorHalfRate: monitorHalfRate,
            programOutputOpen: outputs.contains(4),
            portraitOutputOpen: outputs.contains(5),
            openCameraOutputs: Set(outputs.filter { $0 < 4 }),
            wantsScopes: wantsScopes,
            assist: assist,
            recorder: recorder,
            recording: recording
        )
    }

    func installDITAudioDriver() {
        guard !driverBusy && !locked else { return }
        if mixing {
            notice = "请先停止混音，再安装虚拟音频驱动"
            return
        }
        driverBusy = true
        notice = "正在请求管理员权限安装「DIT 的声音采集」（全机声音将短暂中断约 2 秒）…"
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let result = LiveAudioDriverManager.install()
            let updatedDevices = LiveAudioDevice.devices()
            DispatchQueue.main.async {
                guard let self else { return }
                self.driverBusy = false
                self.audioDevices = updatedDevices
                switch result {
                case .success(let msg):
                    if let ditDev = updatedDevices.first(where: { $0.id == LiveAudioDriverManager.ditAudioCaptureUID && $0.outputs >= 2 }) {
                        self.mix.destination = ditDev.id
                        self.manualDestination = false
                    }
                    self.notice = msg
                case .failure(let err):
                    self.notice = err.localizedDescription
                }
            }
        }
    }

    func uninstallDITAudioDriver() {
        guard !driverBusy && !locked else { return }
        if mixing {
            notice = "请先停止混音，再卸载虚拟音频驱动"
            return
        }
        driverBusy = true
        notice = "正在卸载「DIT 的声音采集」驱动…"
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let result = LiveAudioDriverManager.uninstall()
            let updatedDevices = LiveAudioDevice.devices()
            DispatchQueue.main.async {
                guard let self else { return }
                self.driverBusy = false
                self.audioDevices = updatedDevices
                if self.mix.destination == LiveAudioDriverManager.ditAudioCaptureUID {
                    self.mix.destination = ""
                }
                switch result {
                case .success(let msg): self.notice = msg
                case .failure(let err): self.notice = err.localizedDescription
                }
            }
        }
    }

    private func updateSleepAssertion() {
        if isBusy {
            if broadcastActivity == nil {
                broadcastActivity = ProcessInfo.processInfo.beginActivity(
                    options: [.userInitiated, .idleSystemSleepDisabled, .idleDisplaySleepDisabled, .latencyCritical],
                    reason: "DITAutoImport Live Broadcast & Audio Mixing"
                )
                sleepProtected = true
            }
        } else if let token = broadcastActivity {
            ProcessInfo.processInfo.endActivity(token)
            broadcastActivity = nil
            sleepProtected = false
        }
    }

    func running(_ i: Int) -> Bool {
        if case .running = status[i] { return true }
        return false
    }
    func assigned(_ i: Int) -> Bool { wanted.contains(i) }
    func name(_ i: Int) -> String { sources.first { $0.id == ids[i] }?.name ?? cameraNames[ids[i]] ?? Self.labels[i] }
    private func summary() {
        let index = active.first ?? wanted.sorted().first ?? selected
        onSummary?(sources, status[index], active.count > 1 ? scene.geometry : geometry[index], !outputs.isEmpty)
    }
    func refresh() {
        if !syntheticCapture { cameras[0].refreshSources() }
        refreshAudio()
        if installedPlugins.isEmpty { refreshPlugins() }
    }

    func refreshPlugins() {
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let list = LivePluginCatalog.installedEffectPlugins()
            let vst3Count = LivePluginCatalog.installedVST3Names().count
            DispatchQueue.main.async {
                self?.installedPlugins = list
                self?.installedVST3Count = vst3Count
            }
        }
    }

    private func refreshAudio() {
        guard !syntheticCapture else { return }
        checkedDevices = now
        audioQuery &+= 1
        let query = audioQuery
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let devices = LiveAudioDevice.devices()
            DispatchQueue.main.async {
                guard let self, !self.syntheticCapture, query == self.audioQuery else { return }
                self.applyAudioDevices(devices)
            }
        }
    }

    private func boundAudioNames() -> [String: String] {
        let uids = mix.inputUIDs
        var names = audioNames.filter { uids.contains($0.key) }
        for d in audioDevices where uids.contains(d.id) {
            let ambiguous = audioDevices.contains { $0.id != d.id && $0.inputs > 0 && $0.name == d.name }
            names[d.id] = ambiguous ? nil : d.name
        }
        return names
    }

    func applyAudioDevices(_ devices: [LiveAudioDevice]) {
        if audioDevices != devices {
            audioNames = boundAudioNames()
            audioDevices = devices
            let monitor = mix.desk.monitor
            if !monitor.isEmpty && !devices.contains(where: { $0.id == monitor && $0.outputs >= 2 }) {
                mix.desk.monitor = ""
                notice = "监听设备已断开，耳返关闭"
            }
            matchAudioInputs()
        }
        // Also detect a dead HAL queue after a rapid unplug/replug with the same UID.
        refreshAudioPatch()
    }

    private func refreshAudioPatch() {
        guard mixing, audioWanted, !audioPending else { return }
        if mix.inputUIDs.isEmpty || AVCaptureDevice.authorizationStatus(for: .audio) == .authorized {
            audio.reconnect(devices: audioDevices)
            return
        }
        // A music-only session might acquire its first microphone mid-show.
        guard AVCaptureDevice.authorizationStatus(for: .audio) == .notDetermined else {
            audioNotice = "请在系统设置中允许麦克风访问，现有混音继续"
            return
        }
        guard !micRequestPending else { return }
        micRequestPending = true
        Task {
            let granted = await AVCaptureDevice.requestAccess(for: .audio)
            micRequestPending = false
            guard audioWanted && mixing else { return }
            if granted { audio.reconnect(devices: audioDevices) }
            else { audioNotice = "未授权麦克风，现有混音继续" }
        }
    }

    private func resolvePendingAudio(starting: Bool) {
        guard mix.desk.follow else { return }
        if let track = pendingFollowTrack, track == followTrack, canSend(track) {
            pendingFollowTrack = nil
            followAudio(track)
        } else if starting, !mix.onAir.isEmpty, !mix.onAir.contains(where: { inputCount($0) > 0 }),
                  let track = followTrack, !mix.isRemoved(.builtIn(track)) {
            if canSend(track) { followAudio(track) }
            else if !available(track) { pendingFollowTrack = track }
        }
        if let pending = pendingFollowTrack, pending == followTrack, !canSend(pending),
           !mix.onAir.contains(where: canSend), let backup = [0, 1].first(where: canSend) {
            followAudio(backup)
        }
    }

    private func matchInputs() {
        matchCameras()
        matchAudioInputs()
    }

    // The iPhone is video-only. The third strip is available for an explicit manual input.
    private func matchAudioInputs() {
        let keywords = [["6700", "ilce", "sony"], ["pocket", "osmo", "dji"]]
        var next = mix
        // Preserve manual bindings and presets across a USB port change only
        // when the returning device is unambiguous. Never guess a new mic.
        for (uid, name) in audioNames where !name.isEmpty && next.inputUIDs.contains(uid)
            && !audioDevices.contains(where: { $0.id == uid }) {
            let matches = audioDevices.filter { $0.name == name && (1...32).contains($0.inputs) }
            guard matches.count == 1, let d = matches.first, !next.inputUIDs.contains(d.id),
                  d.id != next.destination, !d.isVirtual,
                  next.inputUIDs.filter({ audioNames[$0] == name }).count == 1 else { continue }
            for n in next.strips.indices where next.strips[n].uid == uid { next.strips[n].uid = d.id }
            for n in next.customTracks.indices where next.customTracks[n].uid == uid { next.customTracks[n].uid = d.id }
        }
        for i in keywords.indices where !next.isRemoved(.builtIn(i)) && !manualSources.contains(i) {
            let uid = next.strips[i].uid
            guard uid.isEmpty && !locked else { continue }
            let matches = audioDevices.filter { d in
                !d.isVirtual && (1...32).contains(d.inputs) && !next.inputUIDs.contains(d.id)
                    && keywords[i].contains { d.name.localizedCaseInsensitiveContains($0) }
            }
            guard matches.count == 1, let d = matches.first else { continue }
            if i == 1 && !manualSources.contains(3) && !next.isRemoved(.builtIn(3))
                && (next.strips[3].uid.isEmpty || next.samePocket) {
                next.strips[3].uid = d.id
            }
            next.strips[i].uid = d.id
        }
        if !next.isRemoved(.builtIn(3)) && !manualSources.contains(3) && next.strips[3].uid.isEmpty {
            next.strips[3].uid = next.strips[1].uid
        }
        if next != mix { mix = next }
        if !manualDestination && !mixing && !audioPending && mix.destination.isEmpty {
            if let ditDev = audioDevices.first(where: { $0.id == LiveAudioDriverManager.ditAudioCaptureUID && $0.outputs >= 2 }) {
                mix.destination = ditDev.id
            } else if let bridge = audioDevices.first(where: { $0.name.contains("Audio Bridge 2-A") && $0.outputs >= 2 && $0.isVirtual }) {
                mix.destination = bridge.id
            }
        }
    }

    private func updateSources(_ devices: [LiveCameraSource]) {
        checkedCameras = now
        let previousIDs = Set(sources.map(\.id))
        let connected = Set(devices.map(\.id))
        let oldAssignments = ids
        for device in sources where ids.contains(device.id) && !connected.contains(device.id) {
            // A same-name camera that was already online is not a returning USB device.
            let ambiguous = sources.contains { $0.id != device.id && $0.name == device.name }
            cameraNames[device.id] = ambiguous ? nil : device.name
        }
        if sources != devices { sources = devices }
        for i in wanted where previousIDs.contains(ids[i]) && !connected.contains(ids[i]) {
            cameras[i].deviceDisconnected(ids[i])
        }
        matchInputs()
        // A returning camera can resume immediately, even with controls locked.
        // Other session errors use the slower retry timer to avoid a start loop.
        for i in wanted where retry[i] != nil && connected.contains(ids[i]) {
            if oldAssignments[i] != ids[i] || !previousIDs.contains(ids[i]) { beginCapture(i) }
        }
        if !locked {
            for i in slots where awaitingCameras.contains(i) && connected.contains(ids[i]) {
                start(i)
            }
        }
        summary()
    }

    private func matchCameras() {
        // The USB location can be part of a UVC UID. Only rebind a missing UID
        // when the previous name has one claimant and one unclaimed device.
        for i in ids.indices where !ids[i].isEmpty && (!locked || wanted.contains(i)) {
            if let current = sources.first(where: { $0.id == ids[i] }) {
                cameraNames[ids[i]] = current.name
                continue
            }
            guard !running(i), let name = cameraNames[ids[i]], !name.isEmpty,
                  ids.filter({ cameraNames[$0] == name }).count == 1 else { continue }
            let candidates = sources.filter { $0.name == name }
            guard candidates.count == 1, let replacement = candidates.first, !ids.contains(replacement.id) else { continue }
            ids[i] = replacement.id
            cameraNames[replacement.id] = name
        }
        guard !locked else { return }
        let keywords = [["6700", "ilce", "sony"], ["pocket", "osmo", "dji"], ["iphone"], ["facetime", "macbook"]]
        for i in ids.indices where ids[i].isEmpty && !unboundCameras.contains(i) {
            let matches = sources.filter { d in
                !ids.contains(d.id) && keywords[i].contains { d.name.localizedCaseInsensitiveContains($0) }
            }
            if matches.count == 1, let device = matches.first {
                ids[i] = device.id
                cameraNames[device.id] = device.name
            }
        }
    }

    func chooseCamera(_ uid: String, for i: Int) {
        guard !locked, slots.contains(i), ids[i] != uid else { return }
        guard uid.isEmpty || !wanted.contains(where: { $0 != i && ids[$0] == uid }) else {
            notice = "此相机已分配给其他机位"
            return
        }
        let joinLive = !wanted.isEmpty || !outputs.isEmpty || recording
        awaitingCameras.remove(i)
        if uid.isEmpty {
            stop(i)
            unboundCameras.insert(i)
            ids[i] = ""
            return
        }
        unboundCameras.remove(i)
        if assigned(i) { cameras[i].stop() } // Keep clean windows attached during a replacement.
        for other in ids.indices where ids[other] == uid { ids[other] = "" }
        ids[i] = uid
        if joinLive { start(i) }
    }

    private func changed(_ i: Int, _ state: LiveCameraPreviewStatus) {
        let wasRunning = running(i)
        status[i] = state
        if reconfiguring.contains(i) {
            switch state {
            case .idle, .requestingPermission, .starting:
                hardware[i] = nil
                counts[i] = 0
                fps[i] = 0
                return
            case .running, .failed:
                reconfiguring.remove(i)
            }
        }
        if case .running = state {
            retry[i] = nil
            lastFrame[i] = now
            notice = "\(active.count) 路信号 · 1–3 单机位 · Z X C B N M 画中画 · 4–6 仅画面"
        } else {
            hardware[i] = nil
            latest[i] = nil
            programEngine?.clearSlot(i)
            gpuStats.reset(slot: i)
            clean[i].contents = nil
            counts[i] = 0
            lastFrame[i] = 0
            fps[i] = 0
            scopes[i] = nil
            cameras[i].setCSTBypassed(false)
            revision += 1
            let hasAnyFrame = !latest.isEmpty || (programEngine?.rings.contains(where: { $0.latest() != nil }) ?? false)
            if !hasAnyFrame {
                program.contents = nil
                clean[4].contents = nil
                clean[5].contents = nil
                programReady = false
                telemetry = LiveProgramTelemetry()
            }
            if case .failed(let error) = state {
                notice = "\(Self.labels[i]) · \(error)"
                let auth = AVCaptureDevice.authorizationStatus(for: .video)
                if wanted.contains(i) && (syntheticCapture || auth == .authorized || auth == .notDetermined) {
                    retry[i] = now + 4
                }
            }
        }
        if !wanted.isEmpty && (wasRunning || running(i) || retry[i] != nil) { updateProgramAfterCameraChange(i) }
        updateSleepAssertion()
        summary()
    }

    // Keep the chosen fallback on-air when a camera returns. In PiP, store the
    // same replacement inset the renderer would show so iPhone AFV follows it.
    private func updateProgramAfterCameraChange(_ slot: Int) {
        guard let first = active.first else { return }
        func connecting(_ i: Int) -> Bool {
            switch status[i] {
            case .starting, .requestingPermission: return true
            default: return false
            }
        }
        var next = scene
        if !running(next.primary) {
            guard !connecting(next.primary) else { return }
            if next.inset == first { next.inset = next.primary }
            next.primary = first
        }
        if next.layout == .inset && !connecting(next.inset) && (!running(next.inset) || next.inset == next.primary),
           let alternate = active.first(where: { $0 != next.primary }) {
            next.inset = alternate
        }
        let changedPrimary = next.primary != scene.primary
        let changedInset = next.layout == .inset && (next.inset != scene.inset || next.inset == slot)
        if scene != next { scene = next }
        if changedPrimary || (next.primary == 2 && changedInset) { applyFollowAudio() }
    }

    func chooseMode(_ next: LiveCaptureMode, for slot: Int) {
        guard !lockedFormat, orientation[slot].mode != next else { return }
        let resume = wanted.contains(slot)
        if resume {
            reconfiguring.insert(slot)
            cameras[slot].stop()
        }
        orientation[slot].mode = next
        // v3.4: 4K capture is decoupled from 1080p30 program output (GPU 4K->1080p 4:4:4 supersampling).
        if resume { start(slot) }
    }

    func startAll() {
        guard !locked else { return }
        unboundCameras.removeAll()
        matchInputs()
        for i in slots where !ids[i].isEmpty && !running(i) { start(i) }
        if wanted.isEmpty {
            notice = "未自动匹配到相机，请在右侧选择视频设备"
        } else {
            awaitingCameras = Set(slots.filter { ids[$0].isEmpty })
        }
    }
    func start(_ i: Int) {
        guard !locked, slots.contains(i), !ids[i].isEmpty, !running(i) else { return }
        guard !wanted.contains(where: { $0 != i && ids[$0] == ids[i] }) else {
            notice = "此相机已分配给其他机位"
            return
        }
        if wanted.isEmpty && !syntheticCapture { cameras[0].refreshSources() }
        awaitingCameras.remove(i)
        wanted.insert(i)
        beginCapture(i)
    }

    private func beginCapture(_ i: Int) {
        guard wanted.contains(i) else { return }
        if let source = sources.first(where: { $0.id == ids[i] }) { cameraNames[source.id] = source.name }
        retry[i] = nil
        cameras[i].setOrientation(orientation[i])
        cameras[i].setSupersampleFilter(supersampleFilter)
        if syntheticCapture { cameras[i].startSynthetic(cameraID: ids[i]) }
        else { cameras[i].start(cameraID: ids[i]) }
        programEngine?.start()
        updateSleepAssertion()
        ensureClock()
    }
    func stop(_ i: Int) {
        guard !locked else { return }
        wanted.remove(i)
        awaitingCameras.remove(i)
        if wanted.isEmpty { awaitingCameras.removeAll() }
        reconfiguring.remove(i)
        retry[i] = nil
        cameras[i].stop()
        if outputs.contains(i) { toggleWindow(i) }
        if zoom == i { zoom = nil }
        updateSleepAssertion()
    }
    func stopAll() {
        guard !locked else { return }
        taps.cancel()
        PluginWindowManager.shared.closeAll()
        if recording { stopRecord() }
        for i in Array(outputs) { toggleWindow(i) }
        wanted.removeAll() // Do not cut or reroute AFV while tearing down the whole studio.
        for i in 0..<4 { stop(i) }
        stopAudio()
        programEngine?.stop()
        programEngine?.clearAll()
        timer?.invalidate()
        timer = nil
        telemetry = LiveProgramTelemetry()
        updateSleepAssertion()
        notice = "已停止采集和输出"
    }
    func compare(_ i: Int, held: Bool) { cameras[i].setCSTBypassed(held) }

    func grade(_ i: Int) {
        pendingGrade[i]?.cancel()
        let value = grades[i]
        let cached = gradeCache[i]
        pendingGrade[i] = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(65))
            guard !Task.isCancelled, let self else { return }
            let result: (ColorCubeData?, ColorCubeData?, String?) = await withCheckedContinuation { continuation in
                self.colorQueue.async {
                    do {
                        let look = try value.lutPath.map { path in
                            if let cached, cached.0 == path { return cached.1 }
                            return try ColorPipeline.parseCubeFile(at: URL(fileURLWithPath: path))
                        }
                        continuation.resume(returning: (value.cube(look: look), look, nil))
                    } catch { continuation.resume(returning: (value.cube(), nil, error.localizedDescription)) }
                }
            }
            guard !Task.isCancelled else { return }
            if let error = result.2 {
                self.notice = "LUT 未应用 · \(error)"
                self.grades[i].lutPath = nil
            }
            if let path = value.lutPath, let look = result.1 { self.gradeCache[i] = (path, look) }
            else { self.gradeCache[i] = nil }
            self.cameras[i].setLiveGrade(value, cube: result.0)
        }
    }
    func pickLUT(_ i: Int) {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.init(filenameExtension: "cube") ?? .data]
        panel.begin { [weak self] answer in
            guard let self, !self.locked, answer == .OK, let url = panel.url else { return }
            self.gradeCache[i] = nil
            if self.grades[i].lutPath == url.path { self.grade(i) }
            else { self.grades[i].lutPath = url.path }
        }
    }
    func match(_ i: Int, to reference: Int) {
        guard let own = scopes[i], let other = scopes[reference] else { notice = "请等待两路示波器采样"; return }
        grades[i] = own.matching(other, grade: grades[i])
        notice = "已按平均亮度和白平衡粗匹配，请核对肤色"
    }

    // MARK: - Mixer track management

    var bankTracks: [LiveTrackRef] {
        let inputs = [3, 0, 1, 2].map(LiveTrackRef.builtIn) + [.music]
        return inputs.filter { !mix.isRemoved($0) }
            + mix.customTracks.map { .customAudio($0.id) }
            + mix.auxTracks.map { .aux($0.id) }
    }

    var restorableTracks: [LiveTrackRef] {
        ([3, 0, 1, 2].map(LiveTrackRef.builtIn) + [.music]).filter { mix.isRemoved($0) }
    }

    // Changing physical device ownership requires a fresh HAL patch. Empty
    // strips and purely internal buses can be edited while the mix is running.
    func canChangeTrack(_ ref: LiveTrackRef) -> Bool {
        guard !locked && !audioPending else { return false }
        switch ref {
        case .builtIn(let i): return mix.strips.indices.contains(i) && (!mixing || mix.strips[i].uid.isEmpty)
        case .customAudio(let id):
            guard let t = mix.customTracks.first(where: { $0.id == id }) else { return false }
            return !mixing || t.uid.isEmpty
        case .music: return true
        case .aux(let id): return mix.auxTracks.contains { $0.id == id }
        case .master: return false
        }
    }

    private func nextName(_ prefix: String, names: [String]) -> String {
        let used = Set(names)
        var n = 1
        while used.contains("\(prefix) \(n)") { n += 1 }
        return "\(prefix) \(n)"
    }

    @discardableResult
    func addCustomAudioTrack() -> LiveTrackRef {
        guard !locked && !audioPending else { return .master }
        let track = LiveCustomTrack(name: nextName("音频轨", names: mix.customTracks.map(\.name)), mute: mixing || mix.desk.follow)
        mix.customTracks.append(track)
        notice = "已新增「\(track.name)」，请在右侧绑定输入源" + (track.mute ? "，核对后再解除静音" : "")
        return .customAudio(track.id)
    }

    @discardableResult
    func addAuxTrack() -> LiveTrackRef {
        guard !locked && !audioPending else { return .master }
        let aux = LiveAuxTrack(name: nextName("Aux", names: mix.auxTracks.map(\.name)))
        mix.auxTracks.append(aux)
        notice = "已新增辅助轨「\(aux.name)」，可将各轨输出或发送指向此总线"
        return .aux(aux.id)
    }

    @discardableResult
    func removeTrack(_ ref: LiveTrackRef) -> Bool {
        guard canChangeTrack(ref), !mix.isRemoved(ref) else { return false }
        let name = displayName(for: ref)
        for slot in mix.plugins(for: ref) { PluginWindowManager.shared.close(slotID: slot.id) }
        switch ref {
        case .builtIn, .music:
            taps.cancel()
            if ref == .music { music.pause(immediate: true); updateMusic() }
            mix.setRemoved(true, for: ref)
            notice = "已移除「\(name)」，可从「恢复轨道」找回"
        case .customAudio(let id):
            mix.customTracks.removeAll { $0.id == id }
            notice = "已删除「\(name)」"
        case .aux(let id):
            mix.removeAuxTrack(id: id)
            notice = "已删除「\(name)」，相关输出已切回主混音"
        case .master: return false
        }
        return true
    }

    @discardableResult
    func restoreTrack(_ ref: LiveTrackRef) -> Bool {
        guard canChangeTrack(ref), mix.isRemoved(ref) else { return false }
        var next = mix
        if case .builtIn(let i) = ref {
            let uid = next.strips[i].uid
            // The old device may have been reassigned while this strip was absent.
            let taken = next.strips.indices.contains { other in
                other != i && !next.isRemoved(.builtIn(other)) && next.strips[other].uid == uid
                    && !((i == 1 || i == 3) && other == 4 - i)
            }
            if !uid.isEmpty && (taken || next.destination == uid) {
                next.strips[i].uid = ""
            }
        }
        next.setRemoved(false, for: ref)
        mix = next
        notice = "已恢复「\(displayName(for: ref))」，当前静音，请核对输入后开启"
        return true
    }

    func auxTrackName(for id: UUID?) -> String {
        guard let id, let aux = mix.auxTracks.first(where: { $0.id == id }) else { return "主混音" }
        return aux.name
    }

    // MARK: - Audio Unit Plugin Inserts (FabFilter / iZotope RX / Accentize / Waves / Apple AU)

    func addPlugin(_ descriptor: LivePluginDescriptor, to ref: LiveTrackRef) {
        var list = mix.plugins(for: ref)
        guard list.count < 4 else {
            notice = "单轨最多支持 4 个插件插入槽（A–D）"
            return
        }
        let slot = descriptor.makeSlot()
        list.append(slot)
        mix.setPlugins(list, for: ref)
        notice = "已插入插件：\(descriptor.name)"
        openPluginUI(slotID: slot.id, on: ref)
    }

    func removePlugin(slotID: UUID, from ref: LiveTrackRef) {
        PluginWindowManager.shared.close(slotID: slotID)
        var list = mix.plugins(for: ref)
        list.removeAll { $0.id == slotID }
        mix.setPlugins(list, for: ref)
    }

    func togglePluginBypass(slotID: UUID, on ref: LiveTrackRef) {
        var list = mix.plugins(for: ref)
        guard let idx = list.firstIndex(where: { $0.id == slotID }) else { return }
        list[idx].bypassed.toggle()
        mix.setPlugins(list, for: ref)
    }

    func openPluginUI(slotID: UUID, on ref: LiveTrackRef) {
        let slots = mix.plugins(for: ref)
        guard let slot = slots.first(where: { $0.id == slotID }) else { return }
        let trackTitle = displayName(for: ref)
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self else { return }
            let inst = self.audio.plugins.ensureLoadedSync(slot: slot, track: ref)
            let au = inst?.audioUnit
            let err = inst?.errorMessage
            DispatchQueue.main.async { [weak self] in
                guard let self, !self.mix.isRemoved(ref),
                      self.mix.plugins(for: ref).contains(where: { $0.id == slotID }) else { return }
                guard let au else {
                    self.notice = "插件加载失败：\(err ?? slot.name)"
                    return
                }
                let bypassBinding = Binding<Bool>(
                    get: { self.mix.plugins(for: ref).first(where: { $0.id == slotID })?.bypassed ?? false },
                    set: { val in
                        var cur = self.mix.plugins(for: ref)
                        if let idx = cur.firstIndex(where: { $0.id == slotID }) {
                            cur[idx].bypassed = val
                            self.mix.setPlugins(cur, for: ref)
                        }
                    }
                )
                PluginWindowManager.shared.open(
                    slotID: slotID,
                    title: "\(slot.name) · \(trackTitle)",
                    audioUnit: au,
                    bypassed: bypassBinding
                ) { [weak self] in
                    guard let self else { return }
                    if let data = self.audio.plugins.captureState(for: slotID) {
                        var cur = self.mix.plugins(for: ref)
                        if let idx = cur.firstIndex(where: { $0.id == slotID }) {
                            cur[idx].stateData = data
                            self.mix.setPlugins(cur, for: ref)
                        }
                    }
                }
            }
        }
    }

    func displayName(for ref: LiveTrackRef) -> String {
        switch ref {
        case .builtIn(let i): return LiveMix.labels.indices.contains(i) ? LiveMix.labels[i] : "轨道"
        case .music: return "背景音乐"
        case .customAudio(let id): return mix.customTracks.first(where: { $0.id == id })?.name ?? "音频轨"
        case .aux(let id): return mix.auxTracks.first(where: { $0.id == id })?.name ?? "Aux"
        case .master: return "主混音"
        }
    }

    // MARK: - Device Bindings & AFV Routing

    // Device bindings are explicit after an operator edits them, including Off.
    func canBindInput(_ uid: String) -> Bool {
        !locked && !audioPending && (!mixing || inputCount(forUID: uid) == 0)
    }
    func setInput(_ i: Int, _ uid: String) {
        guard canBindInput(mix.strips[i].uid), !mix.isRemoved(.builtIn(i)) else { return }
        var next = mix
        let p4 = i == 1 || i == 3
        let other = 4 - i
        if p4 && !uid.isEmpty && !mix.isRemoved(.builtIn(other)) && !manualSources.contains(other)
            && (next.strips[other].uid.isEmpty || next.samePocket) {
            next.strips[other].uid = uid
        }
        manualSources.insert(i)
        next.strips[i].uid = uid
        mix = next
    }
    func inputCount(_ i: Int) -> Int {
        audioDevices.first { $0.id == mix.strips[i].uid }?.inputs ?? 0
    }
    func inputCount(forUID uid: String) -> Int {
        audioDevices.first { $0.id == uid }?.inputs ?? 0
    }
    func mapped(_ i: Int) -> [Int] { mix.channels(i, available: inputCount(i)) }
    func canSend(_ i: Int) -> Bool {
        available(i) && mapped(i).contains(where: { !mix.strips[i].channelMute[$0] })
    }
    func available(_ i: Int) -> Bool {
        !mix.isRemoved(.builtIn(i)) && !mapped(i).isEmpty && (!mixing || activeInputs.contains(i))
    }
    var sharedPocket: Bool { mix.shared(inputCount(1)) }
    func label(_ i: Int) -> String {
        if i == 3 && sharedPocket { return "P4 共用输入" }
        return LiveMix.labels[i]
    }
    var audioSummary: String {
        let tracks = mix.onAir.filter { canSend($0) }.map { label($0) }
            + mix.customTracks.filter { !$0.mute && inputCount(forUID: $0.uid) > 0 }.map(\.name)
        return tracks.isEmpty ? "麦克风未送出" : tracks.joined(separator: " + ")
    }
    func muteTrack(_ i: Int) {
        guard !mix.isRemoved(.builtIn(i)) else { notice = "\(label(i)) 已移除，保持原混音"; return }
        pendingFollowTrack = nil
        mix.toggleMute(i, pocketChannels: inputCount(1))
        notice = "\(label(i)) · \(mix.strips[i].mute ? "静音" : "加入节目")"
    }
    func soloTrack(_ i: Int) {
        guard !mix.isRemoved(.builtIn(i)) else { notice = "\(label(i)) 已移除，保持原混音"; return }
        mix.strips[i].solo.toggle()
        notice = mix.strips[i].solo ? (monitoring ? "耳机独听 · \(label(i))" : "独听已选，请在混音页选择耳机") : "已关闭该轨独听"
    }
    func followAudio(_ i: Int) {
        guard !mix.isRemoved(.builtIn(i)) else { notice = "\(label(i)) 已移除，保持原混音"; return }
        guard canSend(i) else {
            notice = "\(label(i)) 无可用声道，保持原混音"
            return
        }
        var next = mix
        next.select(i)
        // AFV closes every other input, including custom mics. Music and the
        // Aux buses feeding the selected pair keep their own controls.
        for n in next.customTracks.indices { next.customTracks[n].mute = true }
        mix = next
        notice = "\(mixing ? "主音" : "预选") · \(label(i)) · 声音交叉叠化 0.5 秒"
        if sharedPocket && (i == 1 || i == 3) { notice += " · P4 共用输入" }
    }

    // An iPhone single uses Pocket audio. In PiP it borrows the inset camera's mics.
    var followTrack: Int? {
        switch scene.primary {
        case 0, 1: return scene.primary
        case 2: return scene.layout == .inset && scene.inset == 0 && running(0) ? 0 : 1
        default: return nil
        }
    }

    func applyFollowAudio() {
        guard mix.desk.follow, let track = followTrack else { return }
        taps.cancel()
        pendingFollowTrack = !canSend(track) && !available(track) && !mix.isRemoved(.builtIn(track)) ? track : nil
        followAudio(track)
    }

    func setFollow(_ enabled: Bool) {
        guard !locked else { return }
        pendingFollowTrack = nil
        mix.desk.follow = enabled
        if enabled { applyFollowAudio() }
        else { notice = "手动混音 · 切换画面时保留当前声音" }
    }

    func handle(_ key: LiveKey) {
        switch key {
        case .cut(let i, let follow):
            take(i, follow: follow)
        case .pictureInPicture(let primary, let inset):
            guard running(primary), running(inset) else {
                notice = "画中画需要机位 \(primary + 1) 和 \(inset + 1) 同时在线，保持当前节目"
                return
            }
            var next = scene
            next.layout = .inset
            next.primary = primary
            next.inset = inset
            scene = next
            if mix.desk.follow { applyFollowAudio() }
            else { notice = "画中画 · 主 \(primary + 1) / 副 \(inset + 1) · 声音不变" }
        case .body:
            pendingFollowTrack = nil
            taps.cancel()
            followAudio(3)
        case .layer(let i):
            taps.press(i) { [weak self] double in
                if double { self?.soloTrack(i) }
                else { self?.muteTrack(i) }
            }
        }
    }

    func take(_ i: Int, follow: Bool = true) {
        guard running(i) else { notice = "机位 \(i + 1) 未启动，保持当前画面和声音"; return }
        var next = scene
        next.layout = .single
        if next.inset == i && next.primary != i { next.inset = next.primary }
        next.primary = i
        scene = next
        // The same key after a picture-only cut must still select its pair.
        if i < 3 && follow && mix.desk.follow { applyFollowAudio() }
        else { pendingFollowTrack = nil; notice = "只切画面 · \(name(i)) · 声音不变" }
    }

    func setLayout(_ layout: LiveLayout, inset: Int? = nil) {
        guard !locked else { return }
        var next = scene
        next.layout = layout
        if layout == .inset {
            let choices = active.filter { $0 != scene.primary }
            let target = inset ?? scene.inset
            next.inset = choices.contains(target) ? target : (choices.first ?? target)
        }
        scene = next
        if layout != .mosaic { applyFollowAudio() }
    }

    // MARK: - Reference-Only Local Music Playlist (Never Copies Files)

    func addMusicTrackURLs(_ urls: [URL]) -> Int {
        let added = music.addTracks(urls)
        mix.desk.playlist = music.status.playlist
        updateMusic()
        return added
    }

    var isMusicLoading: Bool { music.status.loading }
    var isMusicPlaying: Bool { music.status.playing }

    func pickMusic() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.audio]
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        panel.prompt = "加入播放列表（仅引用路径）"
        panel.begin { [weak self] result in
            guard result == .OK, !panel.urls.isEmpty, let self, !self.locked else { return }
            let added = self.addMusicTrackURLs(panel.urls)
            if added > 0 {
                self.notice = "已引用 \(added) 首歌曲到播放列表（不拷贝原文件）"
            }
        }
    }

    func selectMusicTrack(_ index: Int) {
        let shouldPlay = mixing && music.status.playing
        music.selectTrack(at: index, autoplay: shouldPlay)
        updateMusic()
    }

    func removeMusicTrack(_ id: UUID) {
        music.removeTrack(id: id)
        mix.desk.playlist = music.status.playlist
        updateMusic()
    }

    func clearMusicPlaylist() {
        music.clearPlaylist()
        mix.desk.playlist = []
        updateMusic()
    }

    func updateMusic() {
        musicDisplay.value = music.status
        if musicDisplay.value.loading {
            Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(120))
                self?.updateMusic()
            }
        }
    }

    func transport(_ command: LiveTransport) {
        guard !mix.isRemoved(.music) else { return }
        switch command {
        case .play:
            guard mixing else { notice = "请先启动混音，再播放音乐"; return }
            music.play()
        case .pause: music.pause()
        case .stop: music.stop()
        case .next: music.nextTrack(autoplay: mixing ? music.status.playing : false)
        case .previous: music.previousTrack(autoplay: mixing ? music.status.playing : false)
        case .position(let seconds): music.seek(seconds)
        case .loop:
            music.cycleLoopMode()
            mix.desk.musicLoopMode = music.status.loopMode
        }
        updateMusic()
    }

    // MARK: - Clean Output Windows & Douyin Readiness

    func toggleWindow(_ i: Int) {
        guard !locked else { return }
        if outputs.remove(i) != nil {
            windows[i].close()
            clean[i].contents = nil
        } else {
            let geometry = i == 4 ? scene.geometry : i == 5 ? portraitGeometry : self.geometry[i]
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            if i == 4, let surf = programEngine?.latestProgramIOSurface {
                clean[4].contents = surf
            } else if i == 5, let surf = programEngine?.latestPortraitIOSurface {
                clean[5].contents = surf
            } else if i < 4 {
                if let surf = programEngine?.latestCameraIOSurface(i) {
                    clean[i].contents = surf
                } else {
                    clean[i].contents = latest[i]
                }
            }
            CATransaction.commit()
            windows[i].attach(layer: clean[i])
            windows[i].open(geometry: geometry)
            outputs.insert(i)
        }
        summary()
    }
    func allWindows() {
        for i in active + [4] where !outputs.contains(i) { toggleWindow(i) }
    }
    func prepareDouyinPortrait() {
        guard !locked else { return }
        if programReady && !outputs.contains(5) {
            toggleWindow(5)
        }
        if !mixing && (!mix.inputUIDs.isEmpty || (!mix.isRemoved(.music) && !music.status.playlist.isEmpty)) {
            startAudio()
        }
        notice = "已准备抖音竖屏窗口（DIT · Program · 竖屏）与防休眠保护"
    }

    private func ensureClock() {
        guard timer == nil else { return }
        lastHeartbeat = now
        // In Metal fast-path mode, LiveProgramEngine runs its own fixed 30.000fps absolute clock off the main thread.
        // Main thread only runs a lightweight 1 Hz maintenance heartbeat (FPS readout, watchdog, audio hotplug).
        let interval = (programEngine != nil && latest.isEmpty) ? 1.0 : (1.0 / 30.0)
        let clock = Timer(timeInterval: interval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        RunLoop.main.add(clock, forMode: .common)
        timer = clock
    }
    private func tick() {
        let t = now
        let hasGPUFrames = programEngine?.rings.contains(where: { $0.latest() != nil }) ?? false
        if wanted.isEmpty && !audioWanted && !audioPending && !mixing && latest.isEmpty && !hasGPUFrames {
            programEngine?.stop()
            timer?.invalidate()
            timer = nil
            return
        }
        if t - lastHeartbeat >= 0.95 {
            let elapsed = max(0.1, t - lastHeartbeat)
            lastHeartbeat = t
            if programEngine != nil {
                let snap = gpuStats.drainSnapshot()
                fps = counts.indices.map { Int((Double(snap.counts[$0] + counts[$0]) / elapsed).rounded()) }
                counts = [0, 0, 0, 0]
                for i in 0..<4 {
                    if snap.lastTimes[i] > 0 { lastFrame[i] = max(lastFrame[i], snap.lastTimes[i]) }
                    if snap.counts[i] > 0 && snap.raws[i] != received[i] { received[i] = snap.raws[i] }
                }
            } else {
                fps = counts.map { Int((Double($0) / elapsed).rounded()) }
                counts = [0, 0, 0, 0]
            }
            if t - checkedDevices > 1.8 && (audioWanted || !wanted.isEmpty || !outputs.isEmpty) { refreshAudio() }
            // Some UVC devices notify before their discovery entry is ready.
            if !syntheticCapture && !wanted.isEmpty && active.count < slots.count && t - checkedCameras > 3 {
                checkedCameras = t
                cameras[0].refreshSources()
            }
            for i in wanted {
                if running(i) && lastFrame[i] > 0 && t - lastFrame[i] > 3 {
                    cameras[i].stop()
                    retry[i] = t
                }
                if let date = retry[i], t >= date, sources.contains(where: { $0.id == ids[i] }) {
                    beginCapture(i)
                }
            }
        }
        // Never let a stale Core Image fallback overwrite the live Metal
        // program or append a second video stream to the same recorder.
        guard !hasGPUFrames, !latest.isEmpty else { return }
        if (wantsScopes || assist != .none) && !scopeBusy && t - lastScope > 0.16 {
            scopeBusy = true
            lastScope = t
            let frames = latest, kind = assist
            DispatchQueue.global(qos: .utility).async { [weak self] in
                let maps = frames.compactMapValues { LiveScopes($0, assist: kind) }
                DispatchQueue.main.async {
                    self?.scopes = maps
                    self?.scopeBusy = false
                }
            }
        }
        guard !rendering else { return }
        rendering = true
        let config = scene, frames = latest, generation = revision
        let vertical = outputs.contains(5) && !config.vertical
        compositor.async { [weak self] in
            let image = config.render(frames)
            var alt = config
            alt.vertical = true
            let second = vertical ? alt.render(frames) : nil
            DispatchQueue.main.async {
                guard let self else { return }
                self.rendering = false
                guard let image, generation == self.revision else { return }
                self.program.contents = image
                if !self.programReady { self.programReady = true }
                if self.outputs.contains(4) { self.clean[4].contents = image }
                if self.outputs.contains(5) { self.clean[5].contents = config.vertical ? image : second }
                if self.recording { self.recorder.append(image, time: t) }
            }
        }
    }

    func startAudio() {
        guard !audioPending && !locked else { return }
        audioGeneration += 1
        let generation = audioGeneration
        audioPending = true
        ensureClock()
        Task {
            let needsMic = !mix.inputUIDs.isEmpty
            let granted = needsMic ? await AVCaptureDevice.requestAccess(for: .audio) : true
            guard generation == audioGeneration else { return }
            if granted {
                audioWanted = true
                audio.start(mix, devices: audioDevices)
            } else {
                audioPending = false
                audioNotice = "请在系统设置的麦克风权限中允许 DITAutoImport"
            }
        }
    }
    func stopAudio() {
        audioWanted = false
        audioGeneration += 1
        audioPending = false
        audio.stop()
        updateMusic()
    }

    func startRecord(to folder: URL? = nil) {
        guard programReady, !recording && !finishing else { return }
        recording = true
        movie = nil
        notice = mixing ? "正在录制节目和主混音" : "正在录制无声节目"
        recorder.start(geometry: scene.geometry, audio: mixing, folder: folder ?? Self.movies) { [weak self] result in
            DispatchQueue.main.async {
                guard let self else { return }
                self.recording = false
                self.finishing = false
                switch result {
                case .success(let url):
                    self.movie = url
                    self.notice = "已录制到 影片 / DIT-Live / \(url.lastPathComponent)"
                case .failure(let error): self.notice = "录制失败 · \(error.localizedDescription)"
                }
                self.onFinished?()
                self.onFinished = nil
            }
        }
    }
    func stopRecord() {
        guard recording else { return }
        recording = false
        finishing = true
        notice = "正在完成视频文件…"
        recorder.stop()
    }

    // MARK: - Synthetic End-to-End GUI Verification Hooks (Never Opens Physical Cameras)

    func startSyntheticSlot(_ slot: Int, cameraID: String) {
        guard cameras.indices.contains(slot) else { return }
        syntheticCapture = true
        ids[slot] = cameraID
        wanted.insert(slot)
        beginCapture(slot)
    }

    func updateSyntheticSources(_ devices: [LiveCameraSource]) {
        syntheticCapture = true
        updateSources(devices)
    }

    func injectSyntheticFrame(_ pixelBuffer: CVPixelBuffer, slot: Int) {
        guard cameras.indices.contains(slot) else { return }
        cameras[slot].injectSyntheticPixelBuffer(pixelBuffer)
    }

    func outputWindowController(_ index: Int) -> LiveOutputWindowController? {
        windows.indices.contains(index) ? windows[index] : nil
    }

    func preset(save: Bool) {
        let key = "dit.live.v3.studio"
        if save {
            var snapshotMix = mix
            snapshotMix.desk.playlist = music.status.playlist
            snapshotMix.desk.musicLoopMode = music.status.loopMode
            audio.plugins.captureAllStates(into: &snapshotMix)
            let videoNames = ids.map { uid -> String in
                guard let name = cameraNames[uid], !sources.contains(where: { $0.name == name && $0.id != uid }) else { return "" }
                return name
            }
            let preset = LivePreset(
                devices: ids, orientations: orientation, grades: grades, mix: snapshotMix, scene: scene, fourth: fourth,
                supersampleFilter: supersampleFilter, monitorHalfRate: monitorHalfRate,
                cameraNames: videoNames, audioInputNames: boundAudioNames()
            )
            if let encoded = try? JSONEncoder().encode(preset) {
                UserDefaults.standard.set(encoded, forKey: key)
                notice = "已保存设备、调色、播放列表、插件与混音配置"
            }
        } else {
            guard !isBusy && !locked else { notice = "请先停止采集再载入配置"; return }
            guard let data = UserDefaults.standard.data(forKey: key),
                  let p = try? JSONDecoder().decode(LivePreset.self, from: data),
                  p.devices.count == 4, p.grades.count == 4, p.orientations.count == 4,
                  p.mix.strips.count == 4, p.mix.strips.allSatisfy({ $0.gain.count == 4 && $0.channelMute.count == 4 }),
                  (0..<4).contains(p.scene.primary), (0..<4).contains(p.scene.inset) else {
                notice = "没有可用的直播配置"
                return
            }
            PluginWindowManager.shared.closeAll()
            ids = p.devices
            unboundCameras.removeAll()
            cameraNames.removeAll()
            for (id, name) in zip(ids, p.cameraNames ?? []) where !id.isEmpty && !name.isEmpty {
                cameraNames[id] = name
            }
            matchCameras()
            grades = p.grades
            orientation = p.orientations
            scene = p.scene
            var loaded = p.mix
            loaded.prepareForRecall()
            pendingFollowTrack = nil
            manualSources = Set(loaded.strips.indices)
            manualDestination = true
            audioNames = p.audioInputNames ?? [:]
            mix = loaded
            matchAudioInputs()
            music.clearPlaylist()
            music.restorePlaylist(loaded.desk.playlist, loopMode: loaded.desk.musicLoopMode)
            updateMusic()
            fourth = p.fourth
            if let f = p.supersampleFilter { supersampleFilter = f }
            if let hr = p.monitorHalfRate { monitorHalfRate = hr }
            selected = 0
            zoom = nil
            notice = "已载入配置（含插件参数与歌曲引用），请启动机位和混音"
        }
    }
}
