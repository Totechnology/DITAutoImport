import AudioToolbox
import CoreAudio
import Foundation

public struct LiveAudioDevice: Identifiable, Equatable, Sendable {
    public let id: String
    public let name: String
    public let inputs: Int
    public let outputs: Int
    public let isVirtual: Bool
    // HAL can reuse the UID while replacing the underlying device between polls.
    let objectID: AudioObjectID

    package init(id: String, name: String, inputs: Int, outputs: Int, isVirtual: Bool, objectID: AudioObjectID = 0) {
        self.id = id
        self.name = name
        self.inputs = inputs
        self.outputs = outputs
        self.isVirtual = isVirtual
        self.objectID = objectID
    }

    public static func devices() -> [Self] {
        func address(_ prop: AudioObjectPropertySelector, _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> AudioObjectPropertyAddress {
            AudioObjectPropertyAddress(mSelector: prop, mScope: scope, mElement: kAudioObjectPropertyElementMain)
        }
        let system = AudioObjectID(kAudioObjectSystemObject)
        var list = address(kAudioHardwarePropertyDevices)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(system, &list, 0, nil, &size) == noErr, size > 0 else { return [] }
        var ids = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(system, &list, 0, nil, &size, &ids) == noErr else { return [] }
        return ids.compactMap { object in
            func string(_ selector: AudioObjectPropertySelector) -> String? {
                var addr = address(selector)
                var value: Unmanaged<CFString>?
                var bytes = UInt32(MemoryLayout.size(ofValue: value))
                guard AudioObjectGetPropertyData(object, &addr, 0, nil, &bytes, &value) == noErr else { return nil }
                return value?.takeRetainedValue() as String?
            }
            func count(_ scope: AudioObjectPropertyScope) -> Int {
                var addr = address(kAudioDevicePropertyStreamConfiguration, scope)
                var bytes: UInt32 = 0
                guard AudioObjectGetPropertyDataSize(object, &addr, 0, nil, &bytes) == noErr, bytes > 0 else { return 0 }
                let ptr = UnsafeMutableRawPointer.allocate(byteCount: Int(bytes), alignment: MemoryLayout<AudioBufferList>.alignment)
                defer { ptr.deallocate() }
                guard AudioObjectGetPropertyData(object, &addr, 0, nil, &bytes, ptr) == noErr else { return 0 }
                let buffers = UnsafeMutableAudioBufferListPointer(ptr.assumingMemoryBound(to: AudioBufferList.self))
                return buffers.reduce(0) { $0 + Int($1.mNumberChannels) }
            }
            guard let uid = string(kAudioDevicePropertyDeviceUID), let name = string(kAudioObjectPropertyName) else { return nil }
            var addr = address(kAudioDevicePropertyTransportType)
            var bytes: UInt32 = 4, kind: UInt32 = 0
            AudioObjectGetPropertyData(object, &addr, 0, nil, &bytes, &kind)
            let loop = kind == kAudioDeviceTransportTypeVirtual
                || uid == LiveAudioDriverManager.ditAudioCaptureUID
                || name == LiveAudioDriverManager.ditAudioCaptureName
                || name.lowercased().contains("audio bridge")
                || name.lowercased().contains("blackhole")
            return Self(
                id: uid, name: name, inputs: count(kAudioDevicePropertyScopeInput),
                outputs: count(kAudioDevicePropertyScopeOutput), isVirtual: loop, objectID: object
            )
        }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }
}

/// Linear True Peak amplitudes. 1.0 is 0 dBTP. Track values include the
/// fader and inserts, before mute/AFV, so off-air sources can be checked.
public struct LiveMeters: Sendable {
    public var channels = [[Float]](repeating: [], count: 4)
    public var tracks = [Float](repeating: 0, count: 5)
    public var customTracks: [UUID: Float] = [:]
    public var auxTracks: [UUID: Float] = [:]
    public var phones = [Float](repeating: 0, count: 2)
    public var stereo = [Float](repeating: 0, count: 2)
    /// Master fader output before the linked limiter. `stereo` is after it.
    public var preLimiter: Float = 0
    public init() {}
}

/// Interleaved frames, bounded even when input and output clocks drift. A slow
/// fractional read correction keeps microphones at their configured delay.
package final class LiveFIFO {
    let channels: Int
    private var storage: [Float]
    private var read: Double = 0
    private var write = 0
    private var primed = false
    // Do not consume a reconnect fade during the device's initial delay.
    package private(set) var hasStarted = false
    private var lastDelay = 0
    private let capacity = 48_000
    package init(_ channels: Int) {
        self.channels = channels
        storage = .init(repeating: 0, count: capacity * channels)
    }
    package func push(_ samples: UnsafeBufferPointer<Float>) {
        for frame in 0..<(samples.count / channels) {
            let i = write % capacity * channels
            for c in 0..<channels { storage[i + c] = samples[frame * channels + c] }
            write += 1
        }
        if write - Int(read) > capacity { read = Double(write - capacity) }
    }
    package func pull(_ frames: Int, delay: Int = 0) -> [Float] {
        var result = [Float](repeating: 0, count: frames * channels)
        pull(into: &result, frames: frames, delay: delay)
        return result
    }

    /// Zero-allocation pull into caller-owned buffer.
    package func pull(into result: inout [Float], frames: Int, delay: Int = 0) {
        let needed = frames * channels
        if result.count != needed { result = [Float](repeating: 0, count: needed) }
        else if needed > 0 { result.withUnsafeMutableBufferPointer { $0.initialize(repeating: 0) } }
        let goal = 960 + 48 * max(0, min(500, delay))
        if delay != lastDelay {
            if delay < lastDelay { read = max(read, Double(write - goal)) }
            lastDelay = delay
            primed = false
        }
        let available = write - Int(read)
        if !primed {
            guard available >= goal else { return }
            primed = true
            hasStarted = true
        }
        if available > goal + 2400 { read = Double(write - goal) }
        let offset = Double(write) - read - Double(goal)
        let step = 1 + min(0.002, max(-0.002, offset / 240_000))
        for f in 0..<frames {
            let at = Int(read)
            if at >= write { primed = false; break }
            let i = at % capacity * channels, j = min(write - 1, at + 1) % capacity * channels
            let t = Float(read - Double(at))
            for c in 0..<channels { result[f * channels + c] = storage[i + c] * (1 - t) + storage[j + c] * t }
            read += step
        }
    }
}

/// One explicit HAL UID per queue. Never change the system input or speaker route.
private final class AudioPort {
    var handle: AudioQueueRef?
    let fifo: LiveFIFO
    var taps: [LiveTrackRef: LiveFIFO] = [:]
    var lastInput = ProcessInfo.processInfo.systemUptime
    var device: LiveAudioDevice?
    /// Optional output sync delay in milliseconds (only used on stream/program output, never headphone cue).
    var outputDelayMS: Int = 0
    private var outputScratch: [Float]
    init(channels: Int) {
        fifo = LiveFIFO(channels)
        outputScratch = [Float](repeating: 0, count: 480 * channels)
    }
    func open(uid: String, input: Bool, queue: DispatchQueue) throws {
        let n = UInt32(fifo.channels)
        var format = AudioStreamBasicDescription(
            mSampleRate: 48000, mFormatID: kAudioFormatLinearPCM,
            mFormatFlags: kAudioFormatFlagsNativeFloatPacked, mBytesPerPacket: n * 4, mFramesPerPacket: 1,
            mBytesPerFrame: n * 4, mChannelsPerFrame: n, mBitsPerChannel: 32, mReserved: 0
        )
        func verify(_ code: OSStatus) throws {
            guard code == noErr else { throw NSError(domain: NSOSStatusErrorDomain, code: Int(code)) }
        }
        if input {
            try verify(AudioQueueNewInputWithDispatchQueue(&handle, &format, 0, queue) { [weak self] q, buffer, _, _, _ in
                guard let self, self.handle == q else { return }
                let ptr = buffer.pointee.mAudioData.assumingMemoryBound(to: Float.self)
                let samples = UnsafeBufferPointer(start: ptr, count: Int(buffer.pointee.mAudioDataByteSize) / 4)
                self.lastInput = ProcessInfo.processInfo.systemUptime
                for tap in self.taps.values { tap.push(samples) }
                AudioQueueEnqueueBuffer(q, buffer, 0, nil)
            })
        } else {
            try verify(AudioQueueNewOutputWithDispatchQueue(&handle, &format, 0, queue) { [weak self] q, buffer in
                guard let self, self.handle == q else { return }
                self.fifo.pull(into: &self.outputScratch, frames: 480, delay: self.outputDelayMS)
                self.outputScratch.withUnsafeBytes { buffer.pointee.mAudioData.copyMemory(from: $0.baseAddress!, byteCount: $0.count) }
                buffer.pointee.mAudioDataByteSize = 480 * 8
                AudioQueueEnqueueBuffer(q, buffer, 0, nil)
            })
        }
        guard let q = handle else { throw CocoaError(.coderInvalidValue) }
        let key = uid as CFString
        var id = Unmanaged.passUnretained(key)
        try withExtendedLifetime(key) {
            try verify(AudioQueueSetProperty(q, kAudioQueueProperty_CurrentDevice, &id, UInt32(MemoryLayout.size(ofValue: id))))
        }
        for _ in 0..<3 {
            var buffer: AudioQueueBufferRef?
            let bytes = 480 * n * 4
            try verify(AudioQueueAllocateBuffer(q, bytes, &buffer))
            guard let buffer else { throw CocoaError(.coderInvalidValue) }
            if !input {
                memset(buffer.pointee.mAudioData, 0, Int(bytes))
                buffer.pointee.mAudioDataByteSize = bytes
            }
            try verify(AudioQueueEnqueueBuffer(q, buffer, 0, nil))
        }
        try verify(AudioQueueStart(q, nil))
    }
    func close() {
        guard let q = handle else { return }
        handle = nil
        // Disposal can wait for outstanding callbacks. Never wait on their queue.
        DispatchQueue.global(qos: .utility).async { AudioQueueDispose(q, true) }
    }
}

private struct LiveInputPatch: Equatable {
    var routes = [String: [LiveTrackRef]]()
    var devices = [LiveAudioDevice]()
    var destination: LiveAudioDevice?
    var warnings: [String] = []

    init(_ mix: LiveMix, devices available: [LiveAudioDevice]) {
        if !mix.destination.isEmpty {
            destination = available.first { $0.id == mix.destination && $0.outputs >= 2 && $0.isVirtual }
            if destination == nil { warnings.append("节目输出离线") }
        }
        func add(_ ref: LiveTrackRef, uid: String, name: String) {
            guard !uid.isEmpty else { return }
            guard uid != mix.destination, let device = available.first(where: { $0.id == uid && (1...32).contains($0.inputs) }) else {
                warnings.append("\(name) 无输入")
                return
            }
            if let refs = routes[uid] {
                if case .builtIn = ref, !(ref == .builtIn(3) && refs.contains(.builtIn(1))) {
                    warnings.append("\(name) 输入重复")
                    return
                }
            } else { devices.append(device) }
            routes[uid, default: []].append(ref)
        }
        for (i, strip) in mix.strips.enumerated() where !mix.isRemoved(.builtIn(i)) {
            add(.builtIn(i), uid: strip.uid, name: LiveMix.labels[i])
        }
        for track in mix.customTracks {
            add(.customAudio(track.id), uid: track.uid, name: track.name)
        }
    }
}

public final class LiveAudioMixer: @unchecked Sendable {
    public var onMeters: ((LiveMeters) -> Void)?
    public var onMix: (([Float], Double) -> Void)?
    public var onState: ((Bool, String, Set<Int>) -> Void)?
    public var onMonitor: ((Bool, String) -> Void)?
    public let music = LiveMusicDeck()
    public let plugins = LivePluginRack()

    private let queue = DispatchQueue(label: "dit.live.mix", qos: .userInteractive)
    private let connector = DispatchQueue(label: "dit.live.connect", qos: .userInitiated)
    private var patchGeneration = 0
    private var connecting = false
    private var pendingDevices: [LiveAudioDevice]?
    private var lastPatch: LiveInputPatch?
    private var lastReportedInputs = Set<Int>()
    private var patchMessage = ""
    private let simulateInput: ((LiveAudioDevice) -> Void)?
    private var ports = [String: AudioPort]()
    private var inputs = [Int: LiveFIFO]()
    private var customInputs = [UUID: LiveFIFO]()
    private var destination: AudioPort?
    private var headphone: AudioPort?
    private var timer: DispatchSourceTimer?
    private var settings = LiveMix()
    private var dsp = LiveDSP()
    private var meterWindow = LiveMeterWindow()
    // Pre-allocated scratch buffers reused on every 10ms render tick (zero heap allocation).
    private var blockScratch = [[Float]](repeating: [], count: 4)
    private var channelCountsScratch = [Int](repeating: 0, count: 4)
    private var customBlockScratch: [UUID: [Float]] = [:]
    private var customChannelScratch: [UUID: Int] = [:]
    private var musicScratch = [Float](repeating: 0, count: 960)
    public init() { simulateInput = nil }

    /// Exercise the actual patch, render clock and callbacks without touching a microphone.
    package init(simulateInput: @escaping (LiveAudioDevice) -> Void) {
        self.simulateInput = simulateInput
    }

    public func start(_ mix: LiveMix, devices: [LiveAudioDevice]) {
        plugins.sync(with: mix)
        queue.async { [self] in
            shutdown()
            settings = mix
            dsp = LiveDSP()
            let patch = LiveInputPatch(mix, devices: devices)
            let opened = openPorts(patch.devices, destination: patch.destination)
            install(patch, opened: opened)
            let hasMusic = !mix.isRemoved(.music) && (music.status.ready || music.status.loading || !music.status.playlist.isEmpty)
            guard !inputs.isEmpty || !customInputs.isEmpty || hasMusic else {
                let message = (patch.warnings + opened.errors).joined(separator: " · ")
                shutdown()
                onState?(false, message.isEmpty ? "请先选择输入设备或导入音乐" : message, [])
                return
            }
            connectMonitor(devices)
            let clock = DispatchSource.makeTimerSource(queue: queue)
            clock.schedule(deadline: .now(), repeating: .milliseconds(10), leeway: .milliseconds(1))
            clock.setEventHandler { [weak self] in self?.render() }
            timer = clock
            clock.resume()
            reportPatch(patch, errors: opened.errors)
        }
    }

    private struct Opened {
        var inputs = [String: AudioPort]()
        var output: AudioPort?
        var errors: [String] = []
        func close() {
            inputs.values.forEach { $0.close() }
            output?.close()
        }
    }

    private func openPorts(_ devices: [LiveAudioDevice], destination: LiveAudioDevice?) -> Opened {
        var opened = Opened()
        for device in devices {
            let port = AudioPort(channels: device.inputs)
            port.device = device
            do {
                if let simulateInput { simulateInput(device) }
                else { try port.open(uid: device.id, input: true, queue: queue) }
                opened.inputs[device.id] = port
            } catch {
                // The queue owns all callback state once AudioQueueStart returns.
                queue.async { port.close() }
                opened.errors.append("\(device.name) 输入失败 \((error as NSError).code)")
            }
        }
        if let device = destination {
            let port = AudioPort(channels: 2)
            port.device = device
            do {
                try port.open(uid: device.id, input: false, queue: queue)
                opened.output = port
            } catch {
                queue.async { port.close() }
                opened.errors.append("节目输出失败 \((error as NSError).code)")
            }
        }
        return opened
    }

    private func install(_ patch: LiveInputPatch, opened: Opened) {
        lastPatch = patch
        ports.merge(opened.inputs) { _, new in new }
        if let output = opened.output {
            output.outputDelayMS = settings.desk.streamSyncMS
            destination = output
        }
        // Keep each existing track's clock and delay, even when adding a tap
        // to a shared Pocket / multichannel interface.
        inputs.removeAll(keepingCapacity: true)
        customInputs.removeAll(keepingCapacity: true)
        for (uid, port) in ports {
            let refs = patch.routes[uid] ?? []
            port.taps = port.taps.filter { refs.contains($0.key) }
            for ref in refs {
                let fifo = port.taps[ref] ?? (port.taps.isEmpty ? port.fifo : LiveFIFO(port.fifo.channels))
                port.taps[ref] = fifo
                switch ref {
                case .builtIn(let i): inputs[i] = fifo
                case .customAudio(let id): customInputs[id] = fifo
                default: break
                }
            }
        }
        customBlockScratch = customBlockScratch.filter { customInputs[$0.key] != nil }
    }

    private func reportPatch(_ patch: LiveInputPatch, errors: [String]) {
        var messages = patch.warnings + errors
        if let name = destination?.device?.name { messages.append("已送至 \(name)") }
        else { messages.append("仅本地混音与录制") }
        patchMessage = messages.joined(separator: " · ")
        lastReportedInputs = readyInputs
        onState?(true, patchMessage, lastReportedInputs)
    }

    private var readyInputs: Set<Int> {
        Set(inputs.compactMap { i, fifo in (fifo.hasStarted || simulateInput != nil) ? i : nil })
    }

    /// Called on device changes and by the watchdog. Open only missing ports,
    /// off the 10 ms render queue. An empty input set still clocks the existing
    /// output and recorder, so the last mic can return without restarting.
    public func reconnect(devices: [LiveAudioDevice]) {
        queue.async { [self] in reconcile(devices) }
    }

    private func reconcile(_ devices: [LiveAudioDevice]) {
        guard timer != nil else { return }
        if connecting { pendingDevices = devices; return }
        let patch = LiveInputPatch(settings, devices: devices)
        let now = ProcessInfo.processInfo.systemUptime
        for (uid, port) in ports where !patch.devices.contains(where: { $0 == port.device })
            || (simulateInput == nil && now - port.lastInput > 3) {
            ports.removeValue(forKey: uid)?.close()
        }
        if destination?.device != patch.destination {
            destination?.close()
            destination = nil
        }
        let missing = patch.devices.filter { ports[$0.id] == nil }
        let output = destination == nil ? patch.destination : nil
        let opening = !missing.isEmpty || output != nil
        guard opening || patch != lastPatch else { return }
        install(patch, opened: Opened())
        if !opening || readyInputs != lastReportedInputs { reportPatch(patch, errors: []) }
        guard opening else { return }
        connecting = true
        let generation = patchGeneration
        connector.async { [self] in
            let opened = openPorts(missing, destination: output)
            queue.async { [self] in
                guard generation == patchGeneration, timer != nil else { opened.close(); return }
                connecting = false
                let current = pendingDevices ?? devices
                pendingDevices = nil
                guard LiveInputPatch(settings, devices: current) == patch else {
                    opened.close()
                    reconcile(current)
                    return
                }
                install(patch, opened: opened)
                reportPatch(patch, errors: opened.errors)
            }
        }
    }

    private func connectMonitor(_ devices: [LiveAudioDevice]) {
        headphone?.close()
        headphone = nil
        let uid = settings.desk.monitor
        guard !uid.isEmpty else { onMonitor?(false, "监听关闭"); return }
        guard let d = devices.first(where: { $0.id == uid && !$0.isVirtual && $0.outputs >= 2 }),
              uid != settings.destination else {
            onMonitor?(false, "监听设备不可用，未切换至扬声器")
            return
        }
        let port = AudioPort(channels: 2)
        do {
            try port.open(uid: uid, input: false, queue: queue)
            headphone = port
            onMonitor?(true, "监听 · \(d.name)")
        } catch {
            port.close()
            onMonitor?(false, "监听打开失败 \((error as NSError).code)")
        }
    }

    public func update(_ mix: LiveMix, devices: [LiveAudioDevice]) {
        plugins.sync(with: mix)
        queue.async { [self] in
            let change = settings.desk.monitor != mix.desk.monitor
            for track in settings.customTracks where !mix.customTracks.contains(where: { $0.id == track.id }) {
                dsp.discardCustom(track.id)
                meterWindow.discardCustom(track.id)
                customBlockScratch[track.id] = nil
            }
            for aux in settings.auxTracks where !mix.auxTracks.contains(where: { $0.id == aux.id }) {
                dsp.discardAux(aux.id)
                meterWindow.discardAux(aux.id)
            }
            if !settings.isRemoved(.music) && mix.isRemoved(.music) {
                dsp.discardMusic()
                meterWindow.discardMusic()
            }
            settings = mix
            destination?.outputDelayMS = mix.desk.streamSyncMS
            if change && timer != nil { connectMonitor(devices) }
        }
    }

    public func stop() {
        music.pause(immediate: true)
        queue.async { [self] in
            shutdown()
            onMonitor?(false, "监听关闭")
            onState?(false, "混音已停止", [])
        }
    }

    private func shutdown() {
        patchGeneration &+= 1
        pendingDevices = nil
        connecting = false
        lastPatch = nil
        lastReportedInputs.removeAll()
        timer?.cancel()
        timer = nil
        meterWindow = LiveMeterWindow()
        ports.values.forEach { $0.close() }
        ports.removeAll()
        inputs.removeAll()
        customInputs.removeAll()
        customBlockScratch.removeAll()
        destination?.close()
        destination = nil
        headphone?.close()
        headphone = nil
    }

    private func render() {
        var newlyReady = false
        for i in 0..<4 {
            if let fifo = inputs[i] {
                fifo.pull(into: &blockScratch[i], frames: 480, delay: settings.strips[i].delay)
                channelCountsScratch[i] = fifo.hasStarted ? fifo.channels : 0
                if fifo.hasStarted && !lastReportedInputs.contains(i) {
                    lastReportedInputs.insert(i)
                    newlyReady = true
                }
            } else {
                channelCountsScratch[i] = 0
                if !blockScratch[i].isEmpty { blockScratch[i].removeAll(keepingCapacity: true) }
            }
        }
        if newlyReady { onState?(true, patchMessage, lastReportedInputs) }
        customChannelScratch.removeAll(keepingCapacity: true)
        for track in settings.customTracks {
            if let fifo = customInputs[track.id] {
                var buf = customBlockScratch.removeValue(forKey: track.id) ?? []
                fifo.pull(into: &buf, frames: 480, delay: track.delay)
                customBlockScratch[track.id] = buf
                customChannelScratch[track.id] = fifo.hasStarted ? fifo.channels : 0
            }
        }
        let hasMusic = !settings.isRemoved(.music) && music.pull(into: &musicScratch, frames: 480)
        let bus = dsp.render(
            blockScratch,
            channels: channelCountsScratch,
            settings: settings,
            frames: 480,
            music: musicScratch,
            hasMusic: hasMusic,
            customBlocks: customBlockScratch,
            customChannels: customChannelScratch,
            plugins: plugins
        )
        if let output = destination { bus.program.withUnsafeBufferPointer { output.fifo.push($0) } }
        if let output = headphone { bus.monitor.withUnsafeBufferPointer { output.fifo.push($0) } }
        onMix?(bus.program, ProcessInfo.processInfo.systemUptime)
        if let meters = meterWindow.submit(bus.meters) { onMeters?(meters) }
    }
}
