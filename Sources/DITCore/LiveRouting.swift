import Foundation

public enum PocketPatch: String, Codable, Sendable, CaseIterable {
    case automatic = "自动分配"
    case bodyFirst = "机身 1/2 · Mic 3/4"
    case micFirst = "Mic 1/2 · 机身 3/4"
    case bodyLeft = "机身 1 · Mic 2"
    case micLeft = "Mic 1 · 机身 2"
    case shared = "共用混合声"

    // These are channel numbers within one physical USB stream. The device
    // does not tell us which transmitter a channel belongs to.
    public func indices(body: Bool, count: Int) -> [Int] {
        let n = max(0, min(count, 4))
        let requested: [Int]
        switch self {
        case .automatic where n < 3, .shared: requested = [0, 1]
        case .automatic, .bodyFirst: requested = body ? [0, 1] : [2, 3]
        case .micFirst: requested = body ? [2, 3] : [0, 1]
        case .bodyLeft: requested = body ? [0] : [1]
        case .micLeft: requested = body ? [1] : [0]
        }
        return requested.filter { $0 < n }
    }
}

/// Identifies a track target in the live mixer for plugins, routing, metering, and UI selection.
public enum LiveTrackRef: Hashable, Codable, Sendable {
    case builtIn(Int)      // 0 = Sony TX3/4, 1 = Pocket TX1/2, 2 = manual, 3 = P4 机身
    case music             // Background music deck
    case customAudio(UUID) // User-added extra audio input track
    case aux(UUID)         // Pro Tools-style Aux subgroup / send-return bus
    case master            // Main stereo Program bus
}

/// Persisted Audio Unit insert slot (compatible with all installed macOS AU / VST3 plugin engines).
public struct LivePluginSlot: Identifiable, Codable, Equatable, Sendable {
    public let id: UUID
    public var pluginID: String
    public var name: String
    public var manufacturer: String
    public var typeCode: UInt32
    public var subTypeCode: UInt32
    public var manufacturerCode: UInt32
    public var bypassed: Bool
    /// Serialized `AUAudioUnit.fullState` property-list blob for exact knob recall.
    public var stateData: Data?

    public init(
        id: UUID = UUID(),
        pluginID: String,
        name: String,
        manufacturer: String,
        typeCode: UInt32,
        subTypeCode: UInt32,
        manufacturerCode: UInt32,
        bypassed: Bool = false,
        stateData: Data? = nil
    ) {
        self.id = id
        self.pluginID = pluginID
        self.name = name
        self.manufacturer = manufacturer
        self.typeCode = typeCode
        self.subTypeCode = subTypeCode
        self.manufacturerCode = manufacturerCode
        self.bypassed = bypassed
        self.stateData = stateData
    }
}

/// Post-fader send from any source track into an Aux track (Pro Tools style).
public struct LiveAuxSend: Identifiable, Codable, Equatable, Sendable {
    public let id: UUID
    public var auxID: UUID
    /// Send level in dB (-60 ... +6 dB)
    public var levelDB: Double
    public var enabled: Bool

    public init(id: UUID = UUID(), auxID: UUID, levelDB: Double = -6.0, enabled: Bool = true) {
        self.id = id
        self.auxID = auxID
        self.levelDB = levelDB
        self.enabled = enabled
    }
}

/// User-added extra physical/virtual audio input track.
public struct LiveCustomTrack: Identifiable, Codable, Equatable, Sendable {
    public let id: UUID
    public var name: String
    public var uid: String
    /// 0-based channel indices to read from the selected audio device (empty = default [0, 1] or [0])
    public var channelIndices: [Int]
    public var level: Double
    public var pan: Double
    public var mute: Bool
    public var solo: Bool
    public var gate: Bool
    public var compressor: Bool
    public var delay: Int
    /// `nil` routes directly to Master; non-nil routes into the specified Aux Track (Pro Tools subgroup bus).
    public var outputBusID: UUID?
    public var sends: [LiveAuxSend]
    public var plugins: [LivePluginSlot]

    public init(
        id: UUID = UUID(),
        name: String = "音频轨",
        uid: String = "",
        channelIndices: [Int] = [],
        level: Double = 0.0,
        pan: Double = 0.0,
        mute: Bool = false,
        solo: Bool = false,
        gate: Bool = false,
        compressor: Bool = true,
        delay: Int = 0,
        outputBusID: UUID? = nil,
        sends: [LiveAuxSend] = [],
        plugins: [LivePluginSlot] = []
    ) {
        self.id = id
        self.name = name
        self.uid = uid
        self.channelIndices = channelIndices
        self.level = level
        self.pan = pan
        self.mute = mute
        self.solo = solo
        self.gate = gate
        self.compressor = compressor
        self.delay = delay
        self.outputBusID = outputBusID
        self.sends = sends
        self.plugins = plugins
    }

    public func resolvedChannels(available: Int) -> [Int] {
        let count = max(0, min(available, 32))
        guard count > 0 else { return [] }
        let valid = channelIndices.filter { $0 >= 0 && $0 < count }
        if !valid.isEmpty { return valid }
        return count == 1 ? [0] : [0, 1]
    }
}

/// Pro Tools-style Auxiliary Input Track (Subgroup bus & Send/Return effect bus).
public struct LiveAuxTrack: Identifiable, Codable, Equatable, Sendable {
    public let id: UUID
    public var name: String
    public var level: Double
    public var mute: Bool
    public var solo: Bool
    public var gate: Bool
    public var compressor: Bool
    public var plugins: [LivePluginSlot]

    public init(
        id: UUID = UUID(),
        name: String = "辅助轨 Aux",
        level: Double = 0.0,
        mute: Bool = false,
        solo: Bool = false,
        gate: Bool = false,
        compressor: Bool = false,
        plugins: [LivePluginSlot] = []
    ) {
        self.id = id
        self.name = name
        self.level = level
        self.mute = mute
        self.solo = solo
        self.gate = gate
        self.compressor = compressor
        self.plugins = plugins
    }
}

public struct LiveDesk: Codable, Equatable, Sendable {
    public var follow = true
    public var routeID = 0
    // A stored fadeMS in older presets is ignored when decoding.
    public static let crossfadeMS = 500
    public var fadeMS: Int { Self.crossfadeMS }
    public var pocket = PocketPatch.automatic
    public var monitor = ""
    public var phonesDB = -18.0
    public var musicDB = -18.0
    public var musicMute = false
    public var musicSolo = false
    // Optional-backed v3.3 fields preserve full backward decoding with v3.2 presets.
    private var musicLoopStorage: LiveMusicLoopMode?
    private var playlistStorage: [LiveMusicTrack]?
    private var musicOutputBusStorage: UUID?
    private var musicSendsStorage: [LiveAuxSend]?
    private var musicPluginsStorage: [LivePluginSlot]?
    private var masterPluginsStorage: [LivePluginSlot]?
    // v3.4 stream A/V sync delay (0...300 ms) applied only to virtual output (never headphone cue)
    private var streamSyncMSStorage: Int?

    public var streamSyncMS: Int {
        get { min(300, max(0, streamSyncMSStorage ?? 0)) }
        set { streamSyncMSStorage = min(300, max(0, newValue)) }
    }

    public var musicLoopMode: LiveMusicLoopMode {
        get { musicLoopStorage ?? .off }
        set { musicLoopStorage = newValue }
    }
    public var playlist: [LiveMusicTrack] {
        get { playlistStorage ?? [] }
        set { playlistStorage = newValue }
    }
    public var musicOutputBusID: UUID? {
        get { musicOutputBusStorage }
        set { musicOutputBusStorage = newValue }
    }
    public var musicSends: [LiveAuxSend] {
        get { musicSendsStorage ?? [] }
        set { musicSendsStorage = newValue }
    }
    public var musicPlugins: [LivePluginSlot] {
        get { musicPluginsStorage ?? [] }
        set { musicPluginsStorage = newValue }
    }
    public var masterPlugins: [LivePluginSlot] {
        get { masterPluginsStorage ?? [] }
        set { masterPluginsStorage = newValue }
    }

    public init() {}
}

public struct LiveMic: Codable, Equatable, Sendable {
    public var name = ""
    public var pan: Double?
    public init() {}
}

public struct LiveStrip: Codable, Equatable, Sendable {
    public var uid = ""
    public var level = 0.0
    public var gain = [Double](repeating: 0, count: 4)
    public var channelMute = [Bool](repeating: false, count: 4)
    public var centerPair = false, mute = false, solo = false, compressor = true, gate = false
    public var delay = 0
    private var edits: [LiveMic]?
    // Optional-backed v3.3 fields for Aux routing, sends, and plugin inserts.
    private var outputBusStorage: UUID?
    private var sendsStorage: [LiveAuxSend]?
    private var pluginsStorage: [LivePluginSlot]?

    public var mics: [LiveMic] {
        get { if let edits, edits.count == 4 { return edits }; return Array(repeating: LiveMic(), count: 4) }
        set { edits = newValue }
    }
    public var outputBusID: UUID? {
        get { outputBusStorage }
        set { outputBusStorage = newValue }
    }
    public var sends: [LiveAuxSend] {
        get { sendsStorage ?? [] }
        set { sendsStorage = newValue }
    }
    public var plugins: [LivePluginSlot] {
        get { pluginsStorage ?? [] }
        set { pluginsStorage = newValue }
    }

    public func pan(_ c: Int, position: Int, count: Int) -> Double {
        if let x = edits?[safe: c]?.pan { return min(1, max(-1, x)) }
        return count == 1 || centerPair || position > 1 ? 0 : (position == 0 ? -1 : 1)
    }
    public init() {}
}

private extension Array {
    subscript(safe index: Int) -> Element? { indices.contains(index) ? self[index] : nil }
}

public struct LiveMix: Codable, Equatable, Sendable {
    // Logical order matches camera keys. The last strip is the Pocket ambience.
    public static let labels = ["TX3/4", "TX1/2", "手动麦", "P4 机身"]
    public var strips = [LiveStrip](repeating: LiveStrip(), count: 4)
    public var destination = ""
    public var master = -3.0
    // Optional backing preserves decoding of 3.1 / 3.2 presets without a schema bump.
    private var controls: LiveDesk?
    private var customTracksStorage: [LiveCustomTrack]?
    private var auxTracksStorage: [LiveAuxTrack]?
    // Preserve camera shortcut indices and Pocket channel assignments when a
    // built-in track is removed. Older presets have no removed tracks.
    private var removedTracks: Set<LiveTrackRef>?

    public func isRemoved(_ ref: LiveTrackRef) -> Bool {
        removedTracks?.contains(ref) == true
    }

    public mutating func setRemoved(_ removed: Bool, for ref: LiveTrackRef) {
        guard isRemoved(ref) != removed else { return }
        // A restored track must never unexpectedly open a live mic or a cue.
        switch ref {
        case .builtIn(let i) where strips.indices.contains(i):
            strips[i].mute = true
            strips[i].solo = false
        case .music:
            desk.musicMute = true
            desk.musicSolo = false
        default: return
        }
        if removed {
            if removedTracks == nil { removedTracks = [] }
            removedTracks?.insert(ref)
        } else {
            removedTracks?.remove(ref)
            if removedTracks?.isEmpty == true { removedTracks = nil }
        }
    }

    public var inputUIDs: Set<String> {
        let builtIns = strips.indices.filter { !isRemoved(.builtIn($0)) }.map { strips[$0].uid }
        return Set((builtIns + customTracks.map(\.uid)).filter { !$0.isEmpty })
    }

    public var desk: LiveDesk {
        get {
            if let controls { return controls }
            var manual = LiveDesk()
            manual.follow = false
            return manual
        }
        set { controls = newValue }
    }
    public var customTracks: [LiveCustomTrack] {
        get { customTracksStorage ?? [] }
        set { customTracksStorage = newValue }
    }
    public var auxTracks: [LiveAuxTrack] {
        get { auxTracksStorage ?? [] }
        set { auxTracksStorage = newValue }
    }

    public init() {
        controls = LiveDesk()
        for i in 1..<4 { strips[i].mute = true }
        strips[0].centerPair = true
        strips[1].centerPair = true
    }

    // 3.1 solo used to mute the rest of the program. Preserve what was
    // actually on air when migrating, then remove transient cue selections.
    public mutating func prepareForRecall() {
        if controls == nil && strips.contains(where: { $0.solo && !$0.uid.isEmpty }) {
            for i in strips.indices where !strips[i].solo { strips[i].mute = true }
        }
        clearSolos()
        desk.monitor = ""
    }

    public var samePocket: Bool {
        !strips[1].uid.isEmpty && strips[1].uid == strips[3].uid
    }

    public func channels(_ track: Int, available: Int) -> [Int] {
        if samePocket && (track == 1 || track == 3) {
            return desk.pocket.indices(body: track == 3, count: available)
        }
        return Array(0..<max(0, min(available, 4)))
    }

    public func shared(_ count: Int) -> Bool {
        samePocket && !isRemoved(.builtIn(1)) && !isRemoved(.builtIn(3))
            && count > 0 && channels(1, available: count) == channels(3, available: count)
    }

    public var onAir: [Int] { strips.indices.filter { !strips[$0].mute && !isRemoved(.builtIn($0)) } }
    public var solos: [Int] { strips.indices.filter { strips[$0].solo } }

    public var anySolo: Bool {
        !solos.isEmpty || desk.musicSolo ||
            customTracks.contains(where: \.solo) ||
            auxTracks.contains(where: \.solo)
    }

    public mutating func select(_ i: Int) {
        guard strips.indices.contains(i), !isRemoved(.builtIn(i)) else { return }
        desk.routeID &+= 1
        for n in strips.indices { strips[n].mute = n != i }
    }

    public mutating func toggleMute(_ i: Int, pocketChannels: Int) {
        guard strips.indices.contains(i), !isRemoved(.builtIn(i)) else { return }
        if (i == 1 || i == 3) && shared(pocketChannels) {
            let other = 4 - i
            strips[other].mute = true
        }
        strips[i].mute.toggle()
    }

    public mutating func clearSolos() {
        for i in strips.indices { strips[i].solo = false }
        desk.musicSolo = false
        for i in customTracks.indices { customTracks[i].solo = false }
        for i in auxTracks.indices { auxTracks[i].solo = false }
    }

    /// Removes an Aux Track and safely cleans up all output bus / send references pointing to it.
    public mutating func removeAuxTrack(id: UUID) {
        auxTracks.removeAll { $0.id == id }
        for i in strips.indices {
            if strips[i].outputBusID == id { strips[i].outputBusID = nil }
            strips[i].sends.removeAll { $0.auxID == id }
        }
        for i in customTracks.indices {
            if customTracks[i].outputBusID == id { customTracks[i].outputBusID = nil }
            customTracks[i].sends.removeAll { $0.auxID == id }
        }
        if desk.musicOutputBusID == id { desk.musicOutputBusID = nil }
        desk.musicSends.removeAll { $0.auxID == id }
    }

    public func plugins(for ref: LiveTrackRef) -> [LivePluginSlot] {
        switch ref {
        case .builtIn(let i): return strips.indices.contains(i) ? strips[i].plugins : []
        case .music: return desk.musicPlugins
        case .customAudio(let id): return customTracks.first(where: { $0.id == id })?.plugins ?? []
        case .aux(let id): return auxTracks.first(where: { $0.id == id })?.plugins ?? []
        case .master: return desk.masterPlugins
        }
    }

    public mutating func setPlugins(_ list: [LivePluginSlot], for ref: LiveTrackRef) {
        switch ref {
        case .builtIn(let i):
            if strips.indices.contains(i) { strips[i].plugins = list }
        case .music:
            desk.musicPlugins = list
        case .customAudio(let id):
            if let i = customTracks.firstIndex(where: { $0.id == id }) { customTracks[i].plugins = list }
        case .aux(let id):
            if let i = auxTracks.firstIndex(where: { $0.id == id }) { auxTracks[i].plugins = list }
        case .master:
            desk.masterPlugins = list
        }
    }
}

/// Camera indices, not device IDs. Keep the menu and keyboard on the same table.
public struct LivePiP: Identifiable, Equatable, Sendable {
    public let id: String
    public let primary: Int
    public let inset: Int
    public static let shots = [
        LivePiP(id: "Z", primary: 0, inset: 1),
        LivePiP(id: "X", primary: 1, inset: 0),
        LivePiP(id: "C", primary: 0, inset: 2),
        LivePiP(id: "B", primary: 1, inset: 2),
        LivePiP(id: "N", primary: 2, inset: 0),
        LivePiP(id: "M", primary: 2, inset: 1)
    ]
}

public enum LiveKey: Equatable, Sendable {
    case pictureInPicture(primary: Int, inset: Int)
    case cut(Int, follow: Bool)
    case layer(Int)
    case body
    public init?(_ key: String) {
        switch key.lowercased() {
        case "1", "2", "3": self = .cut((Int(key) ?? 1) - 1, follow: true)
        case "4", "5", "6": self = .cut((Int(key) ?? 4) - 4, follow: false)
        case "j": self = .layer(0)
        case "k": self = .layer(1)
        case "l": self = .layer(2)
        case "0": self = .body
        default:
            guard let shot = LivePiP.shots.first(where: { $0.id == key.uppercased() }) else { return nil }
            self = .pictureInPicture(primary: shot.primary, inset: shot.inset)
        }
    }
}

/// One pending action for each key. Rapid J then K is two independent singles.
/// A double never executes the single, including when the track was muted.
@MainActor public final class LiveTapResolver {
    private var pending: [Int: Task<Void, Never>] = [:]
    private let wait: UInt64
    public init(milliseconds: Int = 260) { wait = UInt64(max(1, milliseconds)) * 1_000_000 }
    public func press(_ track: Int, action: @escaping @MainActor (Bool) -> Void) {
        if let last = pending.removeValue(forKey: track) {
            last.cancel()
            action(true)
            return
        }
        pending[track] = Task { [weak self, wait] in
            do { try await Task.sleep(nanoseconds: wait) } catch { return }
            guard let self, !Task.isCancelled else { return }
            self.pending[track] = nil
            action(false)
        }
    }
    public func cancel() {
        pending.values.forEach { $0.cancel() }
        pending.removeAll()
    }
}
