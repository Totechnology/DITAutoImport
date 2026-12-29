import Accelerate
import Foundation

/// A new cut starts at the gain of the last sample, even midway through a fade.
struct LiveGainRamp {
    var current: Float = 0
    private(set) var target: Float?
    private var start: Float = 0
    private var duration = 1
    private(set) var remaining = 0
    init(_ initial: Float? = nil) {
        current = initial ?? 0
        target = initial
    }
    mutating func set(_ next: Float, milliseconds: Int = LiveDesk.crossfadeMS, restart: Bool = false) {
        guard target != next || (restart && remaining > 0) else { return }
        if target == nil { current = next }
        start = current
        target = next
        duration = 48 * min(3000, max(1, milliseconds))
        remaining = current == next ? 0 : duration
    }
    mutating func advance() -> Float {
        guard remaining > 0, let target else { return current }
        remaining -= 1
        let t = 1 - Float(remaining) / Float(duration)
        current = remaining == 0 ? target : start + (target - start) * (t * t * (3 - 2 * t))
        return current
    }
}

/// Keep the fader independent of the switches. Riding the fader during a
/// transition must not change its length or reopen a muted channel.
private final class StripGains {
    var level = LiveGainRamp()
    var program = LiveGainRamp()
    var cue = LiveGainRamp()
    var inputs = [InputGain]()
    var master = LiveGainRamp()
    var feeds: [UUID: FeedGain] = [:]

    struct FeedGain {
        var gain: LiveGainRamp
        var enabledSends = 0
    }
    var bus: UUID?

    init(silent: Bool = false) {
        if silent { disconnect() }
    }

    func disconnect() {
        // A physical unplug cannot supply a tail. Silence immediately and
        // fade in from zero when actual buffers become available again.
        program = LiveGainRamp(0)
        cue = LiveGainRamp(0)
    }

    func set(_ gain: Float, mute: Bool, solo: Bool, reroute: Bool = false, cueChange: Bool) {
        level.set(gain, milliseconds: 12)
        program.set(mute ? 0 : 1, restart: reroute)
        cue.set(solo ? 1 : 0, restart: cueChange)
    }

    func advance() -> (Float, Float) {
        let fader = level.advance()
        return (fader * program.advance(), fader * cue.advance())
    }

    /// Keep old matrix coefficients alive while a channel is mapped out.
    /// Muting one transmitter does not change the other's pan or level.
    struct InputGain {
        var left = LiveGainRamp(), right = LiveGainRamp()
        var position: Int?
        mutating func set(_ next: Int? = nil, _ l: Float = 0, _ r: Float = 0) {
            let time = position == next ? 12 : LiveDesk.crossfadeMS
            left.set(l, milliseconds: time)
            right.set(r, milliseconds: time)
            position = next
        }
    }
}

package struct LiveBuses {
    package var program: [Float]
    package var monitor: [Float]
    package var meters: LiveMeters
}

package final class LiveDSP {
    private var envelope = [Float](repeating: 0, count: 4)
    private var customEnvelopes: [UUID: Float] = [:]
    private var auxEnvelopes: [UUID: Float] = [:]

    private let gains = (0..<5).map { _ in StripGains() }
    private var customGains: [UUID: StripGains] = [:]
    private var auxGains: [UUID: StripGains] = [:]

    private var cueBlend = LiveGainRamp()
    private var master = LiveGainRamp(), phones = LiveGainRamp()
    private var routeID: Int?

    // Pre-allocated scratch storage so the 10ms audio render loop performs zero heap allocations.
    private var programBuf = [Float](repeating: 0, count: 960)
    private var cueBuf = [Float](repeating: 0, count: 960)
    private var stripStereoBuf = [Float](repeating: 0, count: 960)
    private var postFaderBuf = [Float](repeating: 0, count: 960)
    private var musicStereoBuf = [Float](repeating: 0, count: 960)
    private var auxBufPool: [UUID: [Float]] = [:]
    private var inputIndices: [Int] = []
    private var peaksScratch = [[Float]](repeating: [], count: 4)
    private let channelMeters = (0..<4).map { _ in (0..<4).map { _ in LiveTruePeakChannel() } }
    private var stripMeters = (0..<5).map { _ in LiveStereoPeak() }
    private var customMeters: [UUID: LiveStereoPeak] = [:]
    private var auxMeters: [UUID: LiveStereoPeak] = [:]
    private let preLimiterMeter = LiveStereoPeak()
    private let outputMeter = LiveStereoPeak()
    private let cueMeter = LiveStereoPeak()

    package init() {
        inputIndices.reserveCapacity(32)
    }

    // A live desk can repeatedly add and remove tracks without restarting
    // the mixer. Release their buffers, gain ramps and filter histories too.
    func discardCustom(_ id: UUID) {
        customMeters[id] = nil
        customGains[id] = nil
        customEnvelopes[id] = nil
    }

    func discardAux(_ id: UUID) {
        auxMeters[id] = nil
        auxGains[id] = nil
        for g in gains { g.feeds[id] = nil }
        for g in customGains.values { g.feeds[id] = nil }
        auxEnvelopes[id] = nil
        auxBufPool[id] = nil
    }

    func discardMusic() {
        stripMeters[4] = LiveStereoPeak()
        gains[4].disconnect()
    }

    private func gain(_ db: Double) -> Float {
        db.isFinite ? Float(pow(10, min(36, max(-96, db)) / 20)) : 0
    }

    private static func clearBuffer(_ buf: inout [Float], count: Int) {
        if buf.count != count {
            buf = [Float](repeating: 0, count: count)
        } else if count > 0 {
            vDSP_vclr(&buf, 1, vDSP_Length(count))
        }
    }

    private func mixInput(_ block: [Float], channels: Int, frames: Int, gains: StripGains,
                          envelope: Float, gate: Bool, compressor: Bool) -> Float {
        var env = envelope
        inputIndices.removeAll(keepingCapacity: true)
        for c in gains.inputs.indices {
            let input = gains.inputs[c]
            if input.position != nil || input.left.current != 0 || input.right.current != 0 {
                inputIndices.append(c)
            }
        }
        gains.inputs.withUnsafeMutableBufferPointer { inputs in
            for f in 0..<frames {
                var l: Float = 0, r: Float = 0
                for c in inputIndices {
                    let sample = block[f * channels + c]
                    let value = sample.isFinite ? sample : 0
                    l += value * inputs[c].left.advance()
                    r += value * inputs[c].right.advance()
                }
                let peak = max(abs(l), abs(r))
                env = max(peak, env * 0.99965)
                var factor: Float = 1
                if gate { factor = min(1, max(0, (env - 0.002) * 500)) }
                if compressor && env > 0.35 { factor *= pow(0.35 / env, 0.67) }
                stripStereoBuf[f * 2] = l * factor
                stripStereoBuf[f * 2 + 1] = r * factor
            }
        }
        return env
    }

    package func render(
        _ blocks: [[Float]],
        channels: [Int],
        settings: LiveMix,
        frames: Int,
        music: [Float] = [],
        hasMusic: Bool? = nil,
        customBlocks: [UUID: [Float]] = [:],
        customChannels: [UUID: Int] = [:],
        plugins: LivePluginRack? = nil
    ) -> LiveBuses {
        var meters = LiveMeters()
        let sampleCount = frames * 2
        Self.clearBuffer(&programBuf, count: sampleCount)
        Self.clearBuffer(&cueBuf, count: sampleCount)
        if stripStereoBuf.count != sampleCount { stripStereoBuf = [Float](repeating: 0, count: sampleCount) }
        if postFaderBuf.count != sampleCount { postFaderBuf = [Float](repeating: 0, count: sampleCount) }
        if musicStereoBuf.count != sampleCount { musicStereoBuf = [Float](repeating: 0, count: sampleCount) }

        let desk = settings.desk
        let solo = settings.anySolo
        let firstRender = routeID == nil
        let shared = settings.shared(channels[1])
        func muted(_ i: Int) -> Bool {
            settings.strips[i].mute || (i == 1 && shared && !settings.strips[3].mute)
        }
        func cued(_ i: Int) -> Bool {
            settings.strips[i].solo && !(i == 1 && shared && settings.strips[3].solo)
        }

        // On A → B → C all participants must restart from their last
        // sample together. Re-selecting B during A → B must not extend it.
        let selection = routeID != desk.routeID && (0..<4).contains { i in
            channels[i] > 0 && gains[i].program.target != (muted(i) ? 0 : 1)
        }
        routeID = desk.routeID
        let cueChange = cueBlend.target != (solo ? 1 : 0)
            || (0..<4).contains { channels[$0] > 0 && gains[$0].cue.target != (cued($0) ? 1 : 0) }
            || gains[4].cue.target != (desk.musicSolo ? 1 : 0)
            || settings.customTracks.contains { (customChannels[$0.id] ?? 0) > 0 && customGains[$0.id]?.cue.target != ($0.solo ? 1 : 0) }
            || settings.auxTracks.contains { auxGains[$0.id]?.cue.target != ($0.solo ? 1 : 0) }

        // Prepare pre-allocated stereo accumulators for Pro Tools-style Aux tracks
        let auxTracks = settings.auxTracks
        for aux in auxTracks {
            Self.clearBuffer(&auxBufPool[aux.id, default: []], count: sampleCount)
        }
        let hasAux = !auxTracks.isEmpty

        // Direct output and enabled sends are independent of the mute
        // envelope. Blend both legs when changing a source's output bus.
        func routeSource(_ g: StripGains, outputBusID: UUID?, sends: [LiveAuxSend]) {
            let bus = outputBusID.flatMap { auxBufPool[$0] == nil ? nil : $0 }
            let changed = g.bus != bus
            let firstRoute = g.master.target == nil
            g.bus = bus
            g.master.set(bus == nil ? 1 : 0, restart: changed)
            if g.master.current != 0 || bus == nil {
                for f in 0..<frames {
                    let k = f * 2
                    let level = g.master.advance()
                    programBuf[k] += postFaderBuf[k] * level
                    programBuf[k + 1] += postFaderBuf[k + 1] * level
                }
            }
            guard hasAux else { return }
            for aux in auxTracks {
                let id = aux.id
                var total: Float = id == bus ? 1 : 0
                var sendCount = 0
                for send in sends where send.enabled && send.auxID == id {
                    total += gain(send.levelDB)
                    sendCount += 1
                }
                var feed = g.feeds[id] ?? StripGains.FeedGain(gain: LiveGainRamp(firstRoute ? nil : 0))
                let switching = changed || sendCount != feed.enabledSends
                feed.enabledSends = sendCount
                feed.gain.set(total, milliseconds: switching ? LiveDesk.crossfadeMS : 12, restart: changed)
                if feed.gain.current != 0 || total != 0 {
                    auxBufPool[id]?.withUnsafeMutableBufferPointer { dst in
                        for f in 0..<frames {
                            let k = f * 2
                            let level = feed.gain.advance()
                            dst[k] += postFaderBuf[k] * level
                            dst[k + 1] += postFaderBuf[k + 1] * level
                        }
                    }
                }
                g.feeds[id] = feed
            }
        }

        func mixSource(_ g: StripGains, block: [Float], output: UUID?, sends: [LiveAuxSend]) {
            for f in 0..<frames {
                let k = f * 2
                let (air, listen) = g.advance()
                postFaderBuf[k] = block[k] * air
                postFaderBuf[k + 1] = block[k + 1] * air
                cueBuf[k] += block[k] * listen
                cueBuf[k + 1] += block[k + 1] * listen
            }
            routeSource(g, outputBusID: output, sends: sends)
        }

        // 1. Built-in 4 camera / microphone strips
        for i in 0..<4 {
            let count = channels[i], strip = settings.strips[i], block = blocks[i]
            let g = gains[i]
            guard !settings.isRemoved(.builtIn(i)), count > 0, block.count >= count * frames else {
                g.disconnect()
                continue
            }
            let level = gain(strip.level)
            g.set(level, mute: muted(i), solo: cued(i), reroute: selection, cueChange: cueChange)
            let indices = settings.channels(i, available: count)
            let peakCount = min(4, count)
            Self.clearBuffer(&peaksScratch[i], count: peakCount)
            for c in 0..<peakCount {
                peaksScratch[i][c] = channelMeters[i][c].measure(block, frames: frames, channels: count, channel: c)
            }
            if g.inputs.count != peakCount { g.inputs = Array(repeating: .init(), count: peakCount) }
            for c in 0..<peakCount {
                guard let pos = indices.firstIndex(of: c), !strip.channelMute[c] else {
                    g.inputs[c].set()
                    continue
                }
                let x = strip.pan(c, position: pos, count: indices.count)
                // A single mono input at centre keeps unity on both channels.
                let scale: Float = indices.count == 1 ? sqrt(2 / (1 + Float(abs(x)))) : 1
                let amp = gain(strip.gain[c]) * scale
                let angle = (x + 1) * Double.pi / 4
                g.inputs[c].set(pos, x == 1 ? 0 : amp * Float(cos(angle)), x == -1 ? 0 : amp * Float(sin(angle)))
            }
            envelope[i] = mixInput(block, channels: count, frames: frames, gains: g,
                                   envelope: envelope[i], gate: strip.gate, compressor: strip.compressor)
            plugins?.process(track: .builtIn(i), interleaved: &stripStereoBuf, frames: frames)
            mixSource(g, block: stripStereoBuf, output: strip.outputBusID, sends: strip.sends)
            meters.tracks[i] = stripMeters[i].measure(stripStereoBuf, frames: frames, gain: level)
            meters.channels[i] = peaksScratch[i]
        }

        // 2. User-added Custom Audio Tracks
        for track in settings.customTracks {
            let id = track.id
            let count = customChannels[id] ?? 0
            let block = customBlocks[id] ?? []
            let level = gain(track.level)
            let g = customGains[id, default: StripGains(silent: !firstRender)]
            if customGains[id] == nil { customGains[id] = g }
            guard count > 0, block.count >= count * frames else {
                g.disconnect()
                meters.customTracks[id] = 0
                continue
            }
            g.set(level, mute: track.mute, solo: track.solo, cueChange: cueChange)

            let indices = track.resolvedChannels(available: count)
            let pan = min(1.0, max(-1.0, track.pan))
            let angle = (pan + 1.0) * Double.pi / 4.0
            let scale: Float = sqrt(2.0 / (1.0 + Float(abs(pan))))
            if g.inputs.count != count { g.inputs = Array(repeating: .init(), count: count) }
            for c in 0..<count {
                guard let pos = indices.firstIndex(of: c) else {
                    g.inputs[c].set()
                    continue
                }
                if indices.count == 1 {
                    g.inputs[c].set(pos, pan == 1 ? 0 : Float(cos(angle)) * scale,
                                    pan == -1 ? 0 : Float(sin(angle)) * scale)
                } else {
                    let left: Float = pos == 0 ? 1 : (pos == 1 ? 0 : 0.7071)
                    let right: Float = pos == 1 ? 1 : (pos == 0 ? 0 : 0.7071)
                    g.inputs[c].set(pos, left * Float(min(1, 1 - pan)), right * Float(min(1, 1 + pan)))
                }
            }
            customEnvelopes[id] = mixInput(block, channels: count, frames: frames, gains: g,
                                           envelope: customEnvelopes[id] ?? 0, gate: track.gate, compressor: track.compressor)
            plugins?.process(track: .customAudio(id), interleaved: &stripStereoBuf, frames: frames)
            mixSource(g, block: stripStereoBuf, output: track.outputBusID, sends: track.sends)
            if customMeters[id] == nil { customMeters[id] = LiveStereoPeak() }
            meters.customTracks[id] = customMeters[id]?.measure(stripStereoBuf, frames: frames, gain: level)
        }

        // 3. Background Music Strip
        let bg = gain(desk.musicDB)
        gains[4].set(bg, mute: desk.musicMute, solo: desk.musicSolo, cueChange: cueChange)
        let musicActive = !settings.isRemoved(.music) && (hasMusic ?? !music.isEmpty)
        if musicActive && !music.isEmpty {
            Self.clearBuffer(&musicStereoBuf, count: sampleCount)
            let limit = min(music.count, sampleCount)
            for n in 0..<limit {
                musicStereoBuf[n] = music[n].isFinite ? music[n] : 0
            }
            plugins?.process(track: .music, interleaved: &musicStereoBuf, frames: frames)

            mixSource(gains[4], block: musicStereoBuf, output: desk.musicOutputBusID, sends: desk.musicSends)
            meters.tracks[4] = stripMeters[4].measure(musicStereoBuf, frames: frames, gain: bg)
        } else {
            // Flush the filter tail at pause/end so the last peak isn't lost.
            meters.tracks[4] = stripMeters[4].measure([], frames: frames)
            for _ in 0..<frames { _ = gains[4].advance() }
        }

        // 4. Pro Tools-style Auxiliary Tracks (Subgroups & Send Returns -> Master)
        for aux in auxTracks {
            let id = aux.id
            guard var buf = auxBufPool.removeValue(forKey: id) else { continue }
            var env = auxEnvelopes[id] ?? 0
            if aux.gate || aux.compressor {
                for f in 0..<frames {
                    let l = buf[f * 2], r = buf[f * 2 + 1]
                    let peak = max(abs(l), abs(r))
                    env = max(peak, env * 0.99965)
                    var factor: Float = 1
                    if aux.gate { factor = min(1, max(0, (env - 0.002) * 500)) }
                    if aux.compressor && env > 0.35 { factor *= pow(0.35 / env, 0.67) }
                    buf[f * 2] = l * factor
                    buf[f * 2 + 1] = r * factor
                }
            }
            auxEnvelopes[id] = env

            plugins?.process(track: .aux(id), interleaved: &buf, frames: frames)

            let level = gain(aux.level)
            let g = auxGains[id, default: StripGains()]
            if auxGains[id] == nil { auxGains[id] = g }
            g.set(level, mute: aux.mute, solo: aux.solo, cueChange: cueChange)
            for f in 0..<frames {
                let k = f * 2
                let l = buf[k], r = buf[k + 1]
                let (air, listen) = g.advance()
                programBuf[k] += l * air
                programBuf[k + 1] += r * air
                cueBuf[k] += l * listen
                cueBuf[k + 1] += r * listen
            }
            auxBufPool[id] = buf
            if auxMeters[id] == nil { auxMeters[id] = LiveStereoPeak() }
            meters.auxTracks[id] = auxMeters[id]?.measure(buf, frames: frames, gain: level)
        }

        // 5. Master Insert Plugins -> Master Fader & Stereo-Linked Limiter -> Program & Cue
        plugins?.process(track: .master, interleaved: &programBuf, frames: frames)

        cueBlend.set(solo ? 1 : 0, restart: cueChange)
        master.set(gain(settings.master), milliseconds: 12)
        phones.set(gain(desk.phonesDB), milliseconds: 12)
        for f in 0..<frames {
            let k = f * 2
            let blend = cueBlend.advance()
            let peak = max(abs(programBuf[k]), abs(programBuf[k + 1]))
            let masterGain = master.advance()
            let linked = min(masterGain, 0.89125 / max(peak, 0.00001))
            let hp = phones.advance()
            for c in 0..<2 {
                postFaderBuf[k + c] = programBuf[k + c] * masterGain
                programBuf[k + c] *= linked
                // Individual solo gates already carry the incoming ramp.
                cueBuf[k + c] += programBuf[k + c] * (1 - blend)
            }
            let cueLevel = min(hp, 0.89125 / max(0.00001, abs(cueBuf[k]), abs(cueBuf[k + 1])))
            for c in 0..<2 {
                cueBuf[k + c] *= cueLevel
            }
        }
        meters.preLimiter = preLimiterMeter.measure(postFaderBuf, frames: frames)
        meters.stereo[0] = outputMeter.left.measure(programBuf, frames: frames, channels: 2, channel: 0)
        meters.stereo[1] = outputMeter.right.measure(programBuf, frames: frames, channels: 2, channel: 1)
        meters.phones[0] = cueMeter.left.measure(cueBuf, frames: frames, channels: 2, channel: 0)
        meters.phones[1] = cueMeter.right.measure(cueBuf, frames: frames, channels: 2, channel: 1)
        return LiveBuses(program: programBuf, monitor: cueBuf, meters: meters)
    }
}
