import AudioToolbox
import AVFoundation
import Foundation

/// Metadata describing an installed macOS Audio Unit effect plugin (including third-party
/// FabFilter, iZotope RX 11, Accentize, Waves, Valhalla, Brainworx, and Apple AU effects).
public struct LivePluginDescriptor: Identifiable, Equatable, Hashable, Sendable {
    public let id: String
    public let name: String
    public let manufacturer: String
    public let typeCode: UInt32
    public let subTypeCode: UInt32
    public let manufacturerCode: UInt32
    public let hasVST3Counterpart: Bool

    public init(
        name: String,
        manufacturer: String,
        typeCode: UInt32,
        subTypeCode: UInt32,
        manufacturerCode: UInt32,
        hasVST3Counterpart: Bool = false
    ) {
        self.id = "\(typeCode):\(subTypeCode):\(manufacturerCode)"
        self.name = name
        self.manufacturer = manufacturer
        self.typeCode = typeCode
        self.subTypeCode = subTypeCode
        self.manufacturerCode = manufacturerCode
        self.hasVST3Counterpart = hasVST3Counterpart
    }

    public var componentDescription: AudioComponentDescription {
        AudioComponentDescription(
            componentType: typeCode,
            componentSubType: subTypeCode,
            componentManufacturer: manufacturerCode,
            componentFlags: 0,
            componentFlagsMask: 0
        )
    }

    public func makeSlot() -> LivePluginSlot {
        LivePluginSlot(
            pluginID: id,
            name: name,
            manufacturer: manufacturer,
            typeCode: typeCode,
            subTypeCode: subTypeCode,
            manufacturerCode: manufacturerCode
        )
    }
}

public enum LivePluginCatalog {
    /// Scans all installed Audio Unit effect plugins (`aufx` and `aumf`) on this Mac,
    /// cross-referencing `/Library/Audio/Plug-Ins/VST3` and `~/Library/Audio/Plug-Ins/VST3`.
    public static func installedEffectPlugins() -> [LivePluginDescriptor] {
        let vst3Names = installedVST3NormalizedNames()
        let types: [OSType] = [kAudioUnitType_Effect, kAudioUnitType_MusicEffect]
        var seen = Set<String>()
        var result: [LivePluginDescriptor] = []
        let manager = AVAudioUnitComponentManager.shared()

        for type in types {
            let desc = AudioComponentDescription(
                componentType: type,
                componentSubType: 0,
                componentManufacturer: 0,
                componentFlags: 0,
                componentFlagsMask: 0
            )
            let components = manager.components(matching: desc)
            for comp in components {
                let acd = comp.audioComponentDescription
                let key = "\(acd.componentType):\(acd.componentSubType):\(acd.componentManufacturer)"
                guard seen.insert(key).inserted else { continue }
                let normName = normalizePluginName(comp.name)
                let hasVST3 = vst3Names.contains(where: { $0.contains(normName) || normName.contains($0) })
                result.append(LivePluginDescriptor(
                    name: comp.name,
                    manufacturer: comp.manufacturerName,
                    typeCode: acd.componentType,
                    subTypeCode: acd.componentSubType,
                    manufacturerCode: acd.componentManufacturer,
                    hasVST3Counterpart: hasVST3
                ))
            }
        }

        // Put third-party plugins (FabFilter, iZotope, Accentize, Waves, etc.) before built-in Apple AUs
        return result.sorted { a, b in
            let aApple = a.manufacturer == "Apple"
            let bApple = b.manufacturer == "Apple"
            if aApple != bApple { return !aApple }
            let mCmp = a.manufacturer.localizedStandardCompare(b.manufacturer)
            if mCmp != .orderedSame { return mCmp == .orderedAscending }
            return a.name.localizedStandardCompare(b.name) == .orderedAscending
        }
    }

    /// Scans system and user VST3 directories for awareness / status diagnostics.
    public static func installedVST3Names() -> [String] {
        let fm = FileManager.default
        let dirs = [
            URL(fileURLWithPath: "/Library/Audio/Plug-Ins/VST3", isDirectory: true),
            fm.homeDirectoryForCurrentUser.appendingPathComponent("Library/Audio/Plug-Ins/VST3", isDirectory: true)
        ]
        var names: [String] = []
        for dir in dirs {
            guard let items = try? fm.contentsOfDirectory(atPath: dir.path) else { continue }
            for item in items where item.lowercased().hasSuffix(".vst3") {
                names.append((item as NSString).deletingPathExtension)
            }
        }
        return names.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }

    private static func installedVST3NormalizedNames() -> [String] {
        installedVST3Names().map(normalizePluginName).filter { !$0.isEmpty }
    }

    private static func normalizePluginName(_ s: String) -> String {
        s.lowercased()
            .replacingOccurrences(of: " ", with: "")
            .replacingOccurrences(of: "-", with: "")
            .replacingOccurrences(of: "_", with: "")
    }
}

/// Real-time 48 kHz stereo Audio Unit processor instance with pre-allocated scratch buffers
/// and thread-safe state capture/restore.
public final class LivePluginInstance: @unchecked Sendable {
    public let slotID: UUID
    public let descriptorID: String
    public let name: String

    private let lock = NSLock()
    private var unit: AUAudioUnit?
    private var renderBlock: AURenderBlock?
    private var busChannels: Int = 2
    private var sampleTime: Double = 0
    private var bypassed: Bool = false
    private var ready: Bool = false
    private var loadError: String?

    // Pre-allocated stereo non-interleaved buffers (max 1024 frames) for zero-allocation DSP callbacks
    private static let maxFrames = 1024
    private var inL = [Float](repeating: 0, count: maxFrames)
    private var inR = [Float](repeating: 0, count: maxFrames)
    private var outL = [Float](repeating: 0, count: maxFrames)
    private var outR = [Float](repeating: 0, count: maxFrames)

    public init(slot: LivePluginSlot) {
        self.slotID = slot.id
        self.descriptorID = slot.pluginID
        self.name = slot.name
        self.bypassed = slot.bypassed
    }

    deinit {
        teardown()
    }

    public var isReady: Bool { lock.withLock { ready } }
    public var errorMessage: String? { lock.withLock { loadError } }
    public var audioUnit: AUAudioUnit? { lock.withLock { unit } }

    public func setBypassed(_ value: Bool) {
        lock.withLock {
            bypassed = value
            unit?.shouldBypassEffect = value
        }
    }

    /// Instantiates and prepares the Audio Unit for 48 kHz float32 stereo real-time rendering.
    public func loadSync(slot: LivePluginSlot) -> Bool {
        let desc = AudioComponentDescription(
            componentType: slot.typeCode,
            componentSubType: slot.subTypeCode,
            componentManufacturer: slot.manufacturerCode,
            componentFlags: 0,
            componentFlagsMask: 0
        )
        let sem = DispatchSemaphore(value: 0)
        var createdUnit: AUAudioUnit?
        var createdErr: Error?

        AUAudioUnit.instantiate(with: desc, options: []) { au, err in
            createdUnit = au
            createdErr = err
            sem.signal()
        }
        if sem.wait(timeout: .now() + .seconds(8)) == .timedOut {
            lock.withLock { loadError = "插件加载超时" }
            return false
        }

        guard let au = createdUnit else {
            lock.withLock { loadError = createdErr?.localizedDescription ?? "无法实例化插件" }
            return false
        }

        guard let stereoFormat = AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 2),
              let monoFormat = AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 1) else {
            lock.withLock { loadError = "无法创建 48 kHz 音频格式" }
            return false
        }

        do {
            au.maximumFramesToRender = AUAudioFrameCount(Self.maxFrames)
            var activeChannels = 2
            var configured = false
            if au.inputBusses.count > 0 && au.outputBusses.count > 0 {
                do {
                    try au.inputBusses[0].setFormat(stereoFormat)
                    try au.outputBusses[0].setFormat(stereoFormat)
                    activeChannels = 2
                    configured = true
                } catch {
                    // Fallback for mono-only AU plugins (e.g. Waves "(m)" or FabFilter Mono)
                    try au.inputBusses[0].setFormat(monoFormat)
                    try au.outputBusses[0].setFormat(monoFormat)
                    activeChannels = 1
                    configured = true
                }
            }
            if !configured && au.outputBusses.count > 0 {
                try? au.outputBusses[0].setFormat(stereoFormat)
                activeChannels = Int(max(1, min(2, au.outputBusses[0].format.channelCount)))
            }
            if let data = slot.stateData,
               let plist = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [String: Any] {
                au.fullState = plist
            }
            au.shouldBypassEffect = slot.bypassed
            try au.allocateRenderResources()
            let block = au.renderBlock

            lock.withLock {
                self.unit = au
                self.renderBlock = block
                self.busChannels = activeChannels
                self.bypassed = slot.bypassed
                self.ready = true
                self.loadError = nil
            }
            return true
        } catch {
            au.deallocateRenderResources()
            lock.withLock { loadError = error.localizedDescription }
            return false
        }
    }

    public func captureState() -> Data? {
        lock.withLock {
            guard let state = unit?.fullState else { return nil }
            return try? PropertyListSerialization.data(fromPropertyList: state, format: .binary, options: 0)
        }
    }

    public func teardown() {
        lock.withLock {
            ready = false
            renderBlock = nil
            unit?.deallocateRenderResources()
            unit = nil
        }
    }

    /// Processes an interleaved 48 kHz stereo buffer in place. Safe on the real-time audio queue.
    public func process(interleaved: inout [Float], frames: Int) {
        guard frames > 0, frames <= Self.maxFrames, interleaved.count >= frames * 2 else { return }
        guard lock.try() else { return }
        defer { lock.unlock() }
        guard ready, !bypassed, let block = renderBlock else { return }
        let chCount = busChannels

        for f in 0..<frames {
            let l = interleaved[f * 2]
            let r = interleaved[f * 2 + 1]
            let cl = l.isFinite ? l : 0
            let cr = r.isFinite ? r : 0
            inL[f] = chCount == 1 ? (cl + cr) * 0.5 : cl
            inR[f] = cr
            outL[f] = 0
            outR[f] = 0
        }

        var flags = AudioUnitRenderActionFlags()
        var ts = AudioTimeStamp()
        ts.mSampleTime = sampleTime
        ts.mFlags = .sampleTimeValid
        sampleTime += Double(frames)

        let byteSize = UInt32(frames * MemoryLayout<Float>.size)

        inL.withUnsafeMutableBufferPointer { inLPtr in
            inR.withUnsafeMutableBufferPointer { inRPtr in
                outL.withUnsafeMutableBufferPointer { outLPtr in
                    outR.withUnsafeMutableBufferPointer { outRPtr in
                        guard let inLBase = inLPtr.baseAddress,
                              let inRBase = inRPtr.baseAddress,
                              let outLBase = outLPtr.baseAddress,
                              let outRBase = outRPtr.baseAddress else { return }

                        let pullInput: AURenderPullInputBlock = { _, _, frameCount, _, inputDataList -> AUAudioUnitStatus in
                            let count = min(Int(frameCount), frames)
                            let bytes = count * MemoryLayout<Float>.size
                            let abl = UnsafeMutableAudioBufferListPointer(inputDataList)
                            if abl.count >= 2 && chCount >= 2 {
                                if let dstL = abl[0].mData {
                                    dstL.copyMemory(from: inLBase, byteCount: bytes)
                                } else {
                                    abl[0].mData = UnsafeMutableRawPointer(inLBase)
                                }
                                abl[0].mDataByteSize = UInt32(bytes)
                                if let dstR = abl[1].mData {
                                    dstR.copyMemory(from: inRBase, byteCount: bytes)
                                } else {
                                    abl[1].mData = UnsafeMutableRawPointer(inRBase)
                                }
                                abl[1].mDataByteSize = UInt32(bytes)
                            } else if abl.count >= 1 {
                                if let dst = abl[0].mData {
                                    dst.copyMemory(from: inLBase, byteCount: bytes)
                                } else {
                                    abl[0].mData = UnsafeMutableRawPointer(inLBase)
                                }
                                abl[0].mDataByteSize = UInt32(bytes)
                            }
                            return noErr
                        }

                        let listPtr = AudioBufferList.allocate(maximumBuffers: chCount)
                        defer { free(listPtr.unsafeMutablePointer) }
                        listPtr[0] = AudioBuffer(mNumberChannels: 1, mDataByteSize: byteSize, mData: outLBase)
                        if chCount >= 2 {
                            listPtr[1] = AudioBuffer(mNumberChannels: 1, mDataByteSize: byteSize, mData: outRBase)
                        }

                        let status = block(&flags, &ts, AUAudioFrameCount(frames), 0, listPtr.unsafeMutablePointer, pullInput)
                        if status == noErr {
                            let resL = listPtr[0].mData?.assumingMemoryBound(to: Float.self) ?? outLBase
                            let resR = (chCount >= 2 ? listPtr[1].mData?.assumingMemoryBound(to: Float.self) : nil) ?? resL
                            for f in 0..<frames {
                                let l = resL[f]
                                let r = resR[f]
                                interleaved[f * 2] = l.isFinite ? l : 0
                                interleaved[f * 2 + 1] = r.isFinite ? r : 0
                            }
                        }
                    }
                }
            }
        }
    }
}

/// Manages all active Audio Unit insert instances across built-in strips, custom tracks, Aux buses, BGM, and Master.
public final class LivePluginRack: @unchecked Sendable {
    private let lock = NSLock()
    private let loaderQueue = DispatchQueue(label: "dit.live.plugins.load", qos: .userInitiated)
    private var instances: [UUID: LivePluginInstance] = [:]
    private var chains: [LiveTrackRef: [LivePluginInstance]] = [:]

    public init() {}

    deinit {
        teardownAll()
    }

    /// Synchronizes live plugin instances with the current `LiveMix` configuration.
    /// Newly added plugins load asynchronously off the real-time audio queue so audio never glitches.
    public func sync(with mix: LiveMix) {
        var desired: [(LiveTrackRef, [LivePluginSlot])] = []
        for i in mix.strips.indices where !mix.isRemoved(.builtIn(i)) {
            desired.append((.builtIn(i), mix.strips[i].plugins))
        }
        if !mix.isRemoved(.music) { desired.append((.music, mix.desk.musicPlugins)) }
        for track in mix.customTracks {
            desired.append((.customAudio(track.id), track.plugins))
        }
        for aux in mix.auxTracks {
            desired.append((.aux(aux.id), aux.plugins))
        }
        desired.append((.master, mix.desk.masterPlugins))

        var neededIDs = Set<UUID>()
        var toLoad: [(LivePluginInstance, LivePluginSlot)] = []
        var newChains: [LiveTrackRef: [LivePluginInstance]] = [:]

        lock.lock()
        for (ref, slots) in desired {
            var list: [LivePluginInstance] = []
            for slot in slots {
                neededIDs.insert(slot.id)
                if let existing = instances[slot.id], existing.descriptorID == slot.pluginID {
                    existing.setBypassed(slot.bypassed)
                    list.append(existing)
                } else {
                    let inst = LivePluginInstance(slot: slot)
                    instances[slot.id] = inst
                    toLoad.append((inst, slot))
                    list.append(inst)
                }
            }
            if !list.isEmpty {
                newChains[ref] = list
            }
        }

        let staleIDs = instances.keys.filter { !neededIDs.contains($0) }
        var staleInstances: [LivePluginInstance] = []
        for id in staleIDs {
            if let removed = instances.removeValue(forKey: id) {
                staleInstances.append(removed)
            }
        }
        chains = newChains
        lock.unlock()

        if !staleInstances.isEmpty || !toLoad.isEmpty {
            loaderQueue.async {
                for old in staleInstances { old.teardown() }
                for (inst, slot) in toLoad {
                    _ = inst.loadSync(slot: slot)
                }
            }
        }
    }

    /// Synchronous load helper for tests or immediate UI opening.
    @discardableResult
    public func ensureLoadedSync(slot: LivePluginSlot, track: LiveTrackRef) -> LivePluginInstance? {
        let inst: LivePluginInstance = lock.withLock {
            if let existing = instances[slot.id], existing.descriptorID == slot.pluginID {
                existing.setBypassed(slot.bypassed)
                return existing
            }
            let created = LivePluginInstance(slot: slot)
            instances[slot.id] = created
            var list = chains[track] ?? []
            if !list.contains(where: { $0.slotID == slot.id }) {
                list.append(created)
                chains[track] = list
            }
            return created
        }
        if !inst.isReady {
            _ = inst.loadSync(slot: slot)
        }
        return inst
    }

    public func audioUnit(for slotID: UUID) -> AUAudioUnit? {
        lock.withLock { instances[slotID]?.audioUnit }
    }

    public func errorMessage(for slotID: UUID) -> String? {
        lock.withLock { instances[slotID]?.errorMessage }
    }

    public func captureState(for slotID: UUID) -> Data? {
        lock.withLock { instances[slotID]?.captureState() }
    }

    /// Snapshots all active plugin states back into `mix` before saving a preset.
    public func captureAllStates(into mix: inout LiveMix) {
        let refs: [LiveTrackRef] = (0..<mix.strips.count).map { .builtIn($0) }
            + [.music, .master]
            + mix.customTracks.map { .customAudio($0.id) }
            + mix.auxTracks.map { .aux($0.id) }
        for ref in refs {
            var slots = mix.plugins(for: ref)
            var changed = false
            for idx in slots.indices {
                if let data = captureState(for: slots[idx].id) {
                    slots[idx].stateData = data
                    changed = true
                }
            }
            if changed { mix.setPlugins(slots, for: ref) }
        }
    }

    /// Processes all non-bypassed plugins inserted on `ref`. Zero-overhead if no plugins are on `ref`.
    public func process(track ref: LiveTrackRef, interleaved: inout [Float], frames: Int) {
        guard lock.try() else { return }
        let list = chains[ref]
        lock.unlock()
        guard let list, !list.isEmpty else { return }
        for inst in list {
            inst.process(interleaved: &interleaved, frames: frames)
        }
    }

    public func teardownAll() {
        let all = lock.withLock { () -> [LivePluginInstance] in
            let vals = Array(instances.values)
            instances.removeAll()
            chains.removeAll()
            return vals
        }
        for inst in all { inst.teardown() }
    }
}
