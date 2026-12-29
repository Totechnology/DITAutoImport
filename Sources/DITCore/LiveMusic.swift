import AudioToolbox
import Foundation

public enum LiveMusicLoopMode: String, Codable, CaseIterable, Sendable {
    case off = "顺序停止"
    case single = "单曲循环"
    case list = "列表循环"
}

/// Reference-only playlist item: stores only the original path and display title,
/// never copies or moves the source audio file.
public struct LiveMusicTrack: Identifiable, Codable, Equatable, Sendable {
    public let id: UUID
    public var title: String
    public var path: String

    public init(id: UUID = UUID(), title: String? = nil, path: String) {
        self.id = id
        self.path = path
        let url = URL(fileURLWithPath: path)
        let base = url.deletingPathExtension().lastPathComponent
        self.title = (title?.isEmpty == false ? title! : (base.isEmpty ? url.lastPathComponent : base))
    }

    public var url: URL { URL(fileURLWithPath: path) }
    public var fileExists: Bool { FileManager.default.fileExists(atPath: path) }
}

/// Decoder has no output device. PCM enters both buses at the same sample
/// boundary as the cameras. File reads, seeks and resampling stay off the mixer.
public struct LiveMusicState: Sendable, Equatable {
    public var name = ""
    public var error = ""
    public var playing = false
    public var loopMode: LiveMusicLoopMode = .off
    public var loop: Bool {
        get { loopMode == .single }
        set { loopMode = newValue ? .single : .off }
    }
    public var loading = false
    public var duration = 0.0
    public var seconds = 0.0
    public var playlist: [LiveMusicTrack] = []
    public var currentIndex: Int? = nil
    public var ready: Bool { duration > 0 && !loading && error.isEmpty }
    public init() {}
}

private final class MusicFile {
    let ref: ExtAudioFileRef
    let rate: Double
    let length: Int64
    let channels: Int
    private static func check(_ status: OSStatus) throws {
        if status != noErr { throw NSError(domain: NSOSStatusErrorDomain, code: Int(status)) }
    }
    init(_ url: URL) throws {
        var opened: ExtAudioFileRef?
        try Self.check(ExtAudioFileOpenURL(url as CFURL, &opened))
        guard let file = opened else { throw CocoaError(.fileReadCorruptFile) }
        do {
            var source = AudioStreamBasicDescription()
            var bytes = UInt32(MemoryLayout.size(ofValue: source))
            try Self.check(ExtAudioFileGetProperty(file, kExtAudioFileProperty_FileDataFormat, &bytes, &source))
            var frames: Int64 = 0
            bytes = UInt32(MemoryLayout.size(ofValue: frames))
            try Self.check(ExtAudioFileGetProperty(file, kExtAudioFileProperty_FileLengthFrames, &bytes, &frames))
            guard source.mSampleRate > 0 && frames > 0 else { throw CocoaError(.fileReadCorruptFile) }
            let n: UInt32 = source.mChannelsPerFrame == 1 ? 1 : 2
            var dst = AudioStreamBasicDescription(
                mSampleRate: 48000, mFormatID: kAudioFormatLinearPCM,
                mFormatFlags: kAudioFormatFlagsNativeFloatPacked, mBytesPerPacket: n * 4, mFramesPerPacket: 1,
                mBytesPerFrame: n * 4, mChannelsPerFrame: n, mBitsPerChannel: 32, mReserved: 0
            )
            try Self.check(ExtAudioFileSetProperty(
                file, kExtAudioFileProperty_ClientDataFormat,
                UInt32(MemoryLayout.size(ofValue: dst)), &dst
            ))
            ref = file
            rate = source.mSampleRate
            length = frames
            channels = Int(n)
        } catch {
            ExtAudioFileDispose(file)
            throw error
        }
    }
    deinit { ExtAudioFileDispose(ref) }
    func seek(_ seconds: Double) throws {
        try Self.check(ExtAudioFileSeek(ref, min(length - 1, max(0, Int64(seconds * rate)))))
    }
    func read() throws -> [Float] {
        var frames: UInt32 = 4800
        var pcm = [Float](repeating: 0, count: Int(frames) * channels)
        try pcm.withUnsafeMutableBytes { data in
            var list = AudioBufferList(
                mNumberBuffers: 1,
                mBuffers: AudioBuffer(
                    mNumberChannels: UInt32(channels),
                    mDataByteSize: UInt32(data.count),
                    mData: data.baseAddress
                )
            )
            try Self.check(ExtAudioFileRead(ref, &frames, &list))
        }
        if channels == 1 {
            var stereo = [Float]()
            stereo.reserveCapacity(Int(frames) * 2)
            for x in pcm.prefix(Int(frames)) { stereo.append(x); stereo.append(x) }
            return stereo
        }
        pcm.removeLast(pcm.count - Int(frames) * 2)
        return pcm
    }
}

/// One stream of decoded, interleaved 48 kHz PCM. When the operator
/// changes title the old stream can finish its fade from buffered PCM,
/// without keeping its file open or decoding on the audio thread.
private final class MusicBuffer {
    var gain = LiveGainRamp(0)
    private var chunks = [[Float]]()
    private var offset = 0
    private(set) var frames = 0

    func append(_ block: [Float]) {
        chunks.append(block)
        frames += block.count / 2
    }

    @discardableResult
    func mix(into out: inout [Float], count: Int, hold: Bool = false) -> Int {
        let limit = gain.target == 0 ? min(count, gain.remaining) : count
        var written = 0
        while written < limit, let first = chunks.first {
            let length = min(limit - written, first.count / 2 - offset)
            for f in 0..<length {
                let level = hold ? gain.current : gain.advance()
                let src = (offset + f) * 2
                let dst = (written + f) * 2
                out[dst] += first[src] * level
                out[dst + 1] += first[src + 1] * level
            }
            offset += length
            written += length
            if offset * 2 == first.count { chunks.removeFirst(); offset = 0 }
        }
        frames -= written
        return written
    }
}

public final class LiveMusicDeck: @unchecked Sendable {
    private let decoder = DispatchQueue(label: "dit.music.decode", qos: .userInitiated)
    private let lock = NSLock()
    private var state = LiveMusicState()
    private var source: MusicFile? // decoder queue only
    private var generation = 0
    private var pending = false
    private var ended = false
    private var current = MusicBuffer()
    private var tails = [MusicBuffer]()
    private static let fadeFrames = 48 * LiveDesk.crossfadeMS

    public init() {}
    public var status: LiveMusicState { lock.withLock { state } }

    /// Loads a single URL directly (preserves v3.2 API and adds to playlist if absent without copying).
    public func load(_ url: URL) {
        lock.withLock {
            let path = url.standardizedFileURL.path
            if let existing = state.playlist.firstIndex(where: { $0.path == path }) {
                state.currentIndex = existing
            } else {
                state.playlist.append(LiveMusicTrack(path: path))
                state.currentIndex = state.playlist.count - 1
            }
            state.name = url.lastPathComponent
            state.playing = false
            state.duration = 0
            startRead(0, file: url)
        }
    }

    /// Appends one or more audio file references (by original path only — never copies files).
    @discardableResult
    public func addTracks(_ urls: [URL]) -> Int {
        lock.withLock {
            var existingPaths = Set(state.playlist.map(\.path))
            var added = 0
            for url in urls {
                let path = url.standardizedFileURL.path
                guard !path.isEmpty, existingPaths.insert(path).inserted else { continue }
                state.playlist.append(LiveMusicTrack(path: path))
                added += 1
            }
            if state.currentIndex == nil, let first = state.playlist.first {
                state.currentIndex = 0
                state.name = first.url.lastPathComponent
                state.playing = false
                state.duration = 0
                startRead(0, file: first.url)
            }
            return added
        }
    }

    /// Restores a saved reference-only playlist without autoplaying.
    public func restorePlaylist(_ tracks: [LiveMusicTrack], loopMode: LiveMusicLoopMode) {
        lock.withLock {
            state.playlist = tracks
            state.loopMode = loopMode
            if let first = tracks.first, state.currentIndex == nil {
                state.currentIndex = 0
                state.name = first.url.lastPathComponent
                state.playing = false
                state.duration = 0
                if first.fileExists {
                    startRead(0, file: first.url)
                } else {
                    state.error = "原文件不存在或已移动"
                }
            }
        }
    }

    public func selectTrack(at index: Int, autoplay: Bool = false) {
        lock.withLock {
            guard state.playlist.indices.contains(index) else { return }
            let track = state.playlist[index]
            state.currentIndex = index
            state.name = track.url.lastPathComponent
            state.playing = autoplay
            state.duration = 0
            startRead(0, file: track.url)
        }
    }

    public func removeTrack(id: UUID) {
        lock.withLock {
            guard let idx = state.playlist.firstIndex(where: { $0.id == id }) else { return }
            let wasCurrent = (state.currentIndex == idx)
            let wasPlaying = state.playing
            state.playlist.remove(at: idx)
            if state.playlist.isEmpty {
                generation += 1
                retireCurrent()
                ended = false
                pending = false
                state.currentIndex = nil
                state.name = ""
                state.error = ""
                state.playing = false
                state.loading = false
                state.duration = 0
                state.seconds = 0
                decoder.async { [weak self] in self?.source = nil }
            } else if wasCurrent {
                let nextIdx = min(idx, state.playlist.count - 1)
                let track = state.playlist[nextIdx]
                state.currentIndex = nextIdx
                state.name = track.url.lastPathComponent
                state.playing = wasPlaying
                state.duration = 0
                startRead(0, file: track.url)
            } else if let cur = state.currentIndex, idx < cur {
                state.currentIndex = cur - 1
            }
        }
    }

    public func clearPlaylist() {
        lock.withLock {
            generation += 1
            retireCurrent()
            ended = false
            pending = false
            state.playlist.removeAll()
            state.currentIndex = nil
            state.name = ""
            state.error = ""
            state.playing = false
            state.loading = false
            state.duration = 0
            state.seconds = 0
            decoder.async { [weak self] in self?.source = nil }
        }
    }

    public func nextTrack(autoplay: Bool? = nil) {
        lock.withLock {
            guard !state.playlist.isEmpty else { return }
            let cur = state.currentIndex ?? -1
            let next = (cur + 1) % state.playlist.count
            let shouldPlay = autoplay ?? state.playing
            let track = state.playlist[next]
            state.currentIndex = next
            state.name = track.url.lastPathComponent
            state.playing = shouldPlay
            state.duration = 0
            startRead(0, file: track.url)
        }
    }

    public func previousTrack(autoplay: Bool? = nil) {
        lock.withLock {
            guard !state.playlist.isEmpty else { return }
            let cur = state.currentIndex ?? 0
            let prev = (cur - 1 + state.playlist.count) % state.playlist.count
            let shouldPlay = autoplay ?? state.playing
            let track = state.playlist[prev]
            state.currentIndex = prev
            state.name = track.url.lastPathComponent
            state.playing = shouldPlay
            state.duration = 0
            startRead(0, file: track.url)
        }
    }

    public func play() {
        lock.withLock {
            if state.currentIndex == nil, let first = state.playlist.first {
                state.currentIndex = 0
                state.name = first.url.lastPathComponent
                state.playing = true
                state.duration = 0
                startRead(0, file: first.url)
                return
            }
            guard state.ready else { return }
            if ended && current.frames == 0 { startRead(0, file: nil) }
            state.playing = true
        }
    }

    public func pause(immediate: Bool = false) {
        lock.withLock {
            state.playing = false
            if immediate {
                // Mixer shutdown and track removal must leave no stale tail.
                current.gain = LiveGainRamp(0)
                tails.removeAll()
            }
        }
    }

    public func stop() {
        lock.withLock {
            state.playing = false
            if state.duration > 0 { startRead(0, file: nil) }
        }
    }

    public func seek(_ seconds: Double) {
        lock.withLock {
            guard state.duration > 0, seconds.isFinite else { return }
            startRead(max(0, min(seconds, state.duration)), file: nil)
        }
    }

    public func setLoop(_ value: Bool) {
        lock.withLock { state.loopMode = value ? .single : .off }
    }

    public func setLoopMode(_ mode: LiveMusicLoopMode) {
        lock.withLock { state.loopMode = mode }
    }

    public func cycleLoopMode() {
        lock.withLock {
            let all = LiveMusicLoopMode.allCases
            let idx = all.firstIndex(of: state.loopMode) ?? 0
            state.loopMode = all[(idx + 1) % all.count]
        }
    }

    private func retireCurrent() {
        if current.gain.current > 0 && current.frames > 0 {
            tails.append(current)
        }
        // A second cut while fading starts at the actual gain of each
        // still audible source. No buffered audio is replayed.
        for stream in tails { stream.gain.set(0, restart: true) }
        current = MusicBuffer()
    }

    // Called under lock. Every transport change invalidates in-flight reads.
    private func startRead(_ seconds: Double, file: URL?) {
        generation += 1
        let token = generation
        retireCurrent()
        ended = false
        pending = true
        state.seconds = seconds
        state.error = ""
        state.loading = true
        decoder.async { [weak self] in
            guard let self, self.lock.withLock({ token == self.generation }) else { return }
            do {
                if let file { self.source = try MusicFile(file) }
                guard let source = self.source else { throw CocoaError(.fileReadCorruptFile) }
                if file == nil { try source.seek(seconds) }
                self.lock.withLock {
                    if token == self.generation { self.state.duration = Double(source.length) / source.rate }
                }
                self.fill(token)
            } catch { self.fail(error, token) }
        }
    }

    private func fail(_ error: Error, _ token: Int) {
        lock.withLock {
            guard token == generation else { return }
            state.error = "无法解码音频（\((error as NSError).code)）"
            state.playing = false
            state.loading = false
            pending = false
            ended = true
        }
    }

    private func fill(_ token: Int) {
        guard let source else { return }
        do {
            while true {
                let block = try source.read()
                let more = lock.withLock { () -> Bool in
                    guard generation == token else { return false }
                    if block.isEmpty {
                        state.loading = false
                        ended = true
                        pending = false
                        return false
                    }
                    current.append(block)
                    // Publish ready only once a full crossfade is buffered
                    // (or at EOF for clips shorter than half a second).
                    if current.frames >= Self.fadeFrames { state.loading = false }
                    pending = current.frames < Self.fadeFrames * 3
                    return pending
                }
                if !more { return }
            }
        } catch { fail(error, token) }
    }

    package func pull(_ frames: Int) -> [Float] {
        var out = [Float](repeating: 0, count: frames * 2)
        return pull(into: &out, frames: frames) ? out : []
    }

    /// Zero-allocation pull into a caller-owned stereo buffer. Returns true when active music samples were written.
    package func pull(into out: inout [Float], frames: Int) -> Bool {
        lock.withLock {
            let playing = state.playing && !state.loading
            guard playing || (current.frames > 0 && current.gain.current > 0) || !tails.isEmpty else { return false }
            let needed = frames * 2
            if out.count != needed { out = [Float](repeating: 0, count: needed) }
            else { out.withUnsafeMutableBufferPointer { $0.initialize(repeating: 0) } }

            // Preserve the full overlap if decoding the next title takes
            // several mixer ticks. Once the reserve runs low, fade to silence.
            let hold = state.playing && state.loading &&
                tails.allSatisfy { $0.frames >= Self.fadeFrames + frames && $0.gain.remaining == Self.fadeFrames }
            for stream in tails { stream.mix(into: &out, count: frames, hold: hold) }
            tails.removeAll { $0.frames == 0 || $0.gain.current < 0.000001 }
            current.gain.set(playing ? 1 : 0)
            let consumed = current.mix(into: &out, count: frames)
            state.seconds = min(state.duration, state.seconds + Double(consumed) / 48000)
            guard playing else { return true }

            // Start the next title while the old one still has PCM to
            // overlap. Short clips never skip straight past their intro.
            if ended, current.frames <= Self.fadeFrames,
               current.frames == 0 || state.seconds >= Double(LiveDesk.crossfadeMS) / 1000 {
                let index = state.currentIndex ?? -1
                let next = index + 1
                if state.loopMode != .single && state.playlist.count > 1 &&
                    (next < state.playlist.count || state.loopMode == .list) {
                    let nextIndex = next % state.playlist.count
                    let track = state.playlist[nextIndex]
                    state.currentIndex = nextIndex
                    state.name = track.url.lastPathComponent
                    state.duration = 0
                    startRead(0, file: track.url)
                } else if current.frames == 0 {
                    if state.loopMode == .off {
                        state.seconds = state.duration
                        state.playing = false
                    } else {
                        // A single-title loop keeps its level and timing.
                        let continuing = current.gain
                        startRead(0, file: nil)
                        current.gain = continuing
                    }
                }
            } else if !pending && !ended && current.frames < Self.fadeFrames * 2 {
                pending = true
                let token = generation
                decoder.async { [weak self] in self?.fill(token) }
            }
            return true
        }
    }
}
