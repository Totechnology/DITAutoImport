import Accelerate
import Foundation

/// A new cut starts at the gain of the last sample, even midway through a fade.
private struct Ramp {
    var current: Float = 0
    private var target: Float?
    private var start: Float = 0
    private var duration = 1
    private var remaining = 0
    mutating func set(_ next: Float, milliseconds: Int, restart: Bool = false) {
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

package struct LiveBuses {
    package var program: [Float]
    package var monitor: [Float]
    package var meters: LiveMeters
}

package final class LiveDSP {
    private var envelope = [Float](repeating: 0, count: 4)
    private var customEnvelopes: [UUID: Float] = [:]
    private var auxEnvelopes: [UUID: Float] = [:]

    private var programGain = [Ramp](repeating: Ramp(), count: 5)
    private var cueGain = [Ramp](repeating: Ramp(), count: 5)
    private var customProgramGain: [UUID: Ramp] = [:]
    private var customCueGain: [UUID: Ramp] = [:]
    private var auxProgramGain: [UUID: Ramp] = [:]
    private var auxCueGain: [UUID: Ramp] = [:]

    private var cueBlend = Ramp()
    private var master = Ramp(), phones = Ramp()
    private var routeID: Int?

    // Pre-allocated scratch storage so the 10ms audio render loop performs zero heap allocations.
    private var programBuf = [Float](repeating: 0, count: 960)
    private var cueBuf = [Float](repeating: 0, count: 960)
    private var stripStereoBuf = [Float](repeating: 0, count: 960)
    private var postFaderBuf = [Float](repeating: 0, count: 960)
    private var musicStereoBuf = [Float](repeating: 0, count: 960)
    private var auxBufPool: [UUID: [Float]] = [:]
    private var pansScratch: [(Int, Float, Float)] = []
    private var peaksScratch = [[Float]](repeating: [], count: 4)
    private let channelMeters = (0..<4).map { _ in (0..<4).map { _ in LiveTruePeakChannel() } }
    private var stripMeters = (0..<5).map { _ in LiveStereoPeak() }
    private var customMeters: [UUID: LiveStereoPeak] = [:]
    private var auxMeters: [UUID: LiveStereoPeak] = [:]
    private let preLimiterMeter = LiveStereoPeak()
    private let outputMeter = LiveStereoPeak()
    private let cueMeter = LiveStereoPeak()

    package init() {
        pansScratch.reserveCapacity(4)
    }

    // A live desk can repeatedly add and remove tracks without restarting
    // the mixer. Release their buffers, gain ramps and filter histories too.
    func discardCustom(_ id: UUID) {
        customMeters[id] = nil
        customProgramGain[id] = nil
        customCueGain[id] = nil
        customEnvelopes[id] = nil
    }

    func discardAux(_ id: UUID) {
        auxMeters[id] = nil
        auxProgramGain[id] = nil
        auxCueGain[id] = nil
        auxEnvelopes[id] = nil
        auxBufPool[id] = nil
    }

    func discardMusic() {
        stripMeters[4] = LiveStereoPeak()
        programGain[4] = Ramp()
        cueGain[4] = Ramp()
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
        let selection = routeID != desk.routeID
        routeID = desk.routeID
        let shared = settings.shared(channels[1])
        let mutedMic = shared && !settings.strips[3].mute

        // Prepare pre-allocated stereo accumulators for Pro Tools-style Aux tracks
        let auxTracks = settings.auxTracks
        for aux in auxTracks {
            Self.clearBuffer(&auxBufPool[aux.id, default: []], count: sampleCount)
        }
        let hasAux = !auxTracks.isEmpty

        // Helper: route a post-fader track stereo buffer to Master or an Aux bus, plus post-fader sends
        func routeSource(
            outputBusID: UUID?,
            sends: [LiveAuxSend]
        ) {
            if hasAux, let busID = outputBusID, auxBufPool[busID] != nil {
                auxBufPool[busID]!.withUnsafeMutableBufferPointer { dst in
                    for n in 0..<sampleCount { dst[n] += postFaderBuf[n] }
                }
            } else {
                for n in 0..<sampleCount { programBuf[n] += postFaderBuf[n] }
            }
            if hasAux {
                for send in sends where send.enabled && auxBufPool[send.auxID] != nil {
                    let sg = gain(send.levelDB)
                    guard sg > 0.00001 else { continue }
                    auxBufPool[send.auxID]!.withUnsafeMutableBufferPointer { dst in
                        for n in 0..<sampleCount { dst[n] += postFaderBuf[n] * sg }
                    }
                }
            }
        }

        // 1. Built-in 4 camera / microphone strips
        for i in 0..<4 where !settings.isRemoved(.builtIn(i)) {
            let count = channels[i], strip = settings.strips[i], block = blocks[i]
            let muted = strip.mute || (i == 1 && mutedMic)
            let level = gain(strip.level)
            programGain[i].set(muted ? 0 : level, milliseconds: selection ? desk.fadeMS : 12, restart: selection)
            cueGain[i].set(strip.solo && !(i == 1 && shared && settings.strips[3].solo) ? level : 0, milliseconds: 10)
            guard count > 0, block.count >= count * frames else { continue }
            let indices = settings.channels(i, available: count)
            let peakCount = min(4, count)
            Self.clearBuffer(&peaksScratch[i], count: peakCount)
            for c in 0..<peakCount {
                peaksScratch[i][c] = channelMeters[i][c].measure(block, frames: frames, channels: count, channel: c)
            }
            pansScratch.removeAll(keepingCapacity: true)
            for (pos, c) in indices.enumerated() {
                let x = strip.pan(c, position: pos, count: indices.count)
                let amp = strip.channelMute[c] ? 0 : gain(strip.gain[c])
                // A single mono input at centre keeps unity on both channels.
                let scale: Float = indices.count == 1 ? sqrt(2 / (1 + Float(abs(x)))) : 1
                let angle = (x + 1) * Double.pi / 4
                pansScratch.append((c, x == 1 ? 0 : amp * scale * Float(cos(angle)), x == -1 ? 0 : amp * scale * Float(sin(angle))))
            }

            for f in 0..<frames {
                var l: Float = 0, r: Float = 0
                for (c, left, right) in pansScratch {
                    let sample = block[f * count + c]
                    let value = sample.isFinite ? sample : 0
                    l += value * left
                    r += value * right
                }
                let peak = max(abs(l), abs(r))
                envelope[i] = max(peak, envelope[i] * 0.99965)
                let env = envelope[i]
                var factor: Float = 1
                if strip.gate { factor = min(1, max(0, (env - 0.002) * 500)) }
                if strip.compressor && env > 0.35 { factor *= pow(0.35 / env, 0.67) }
                stripStereoBuf[f * 2] = l * factor
                stripStereoBuf[f * 2 + 1] = r * factor
            }

            // Apply inserted Audio Unit plugins (pre-fader insert chain, Pro Tools style)
            plugins?.process(track: .builtIn(i), interleaved: &stripStereoBuf, frames: frames)

            for f in 0..<frames {
                let l = stripStereoBuf[f * 2], r = stripStereoBuf[f * 2 + 1]
                let air = programGain[i].advance()
                let listen = cueGain[i].advance()
                postFaderBuf[f * 2] = l * air
                postFaderBuf[f * 2 + 1] = r * air
                cueBuf[f * 2] += l * listen
                cueBuf[f * 2 + 1] += r * listen
            }
            meters.tracks[i] = stripMeters[i].measure(stripStereoBuf, frames: frames, gain: level)
            routeSource(outputBusID: strip.outputBusID, sends: strip.sends)
            meters.channels[i] = peaksScratch[i]
        }

        // 2. User-added Custom Audio Tracks
        for track in settings.customTracks {
            let id = track.id
            let count = customChannels[id] ?? 0
            let block = customBlocks[id] ?? []
            let level = gain(track.level)
            var pRamp = customProgramGain[id] ?? Ramp()
            var cRamp = customCueGain[id] ?? Ramp()
            pRamp.set(track.mute ? 0 : level, milliseconds: 12)
            cRamp.set(track.solo ? level : 0, milliseconds: 10)
            guard count > 0, block.count >= count * frames else {
                customProgramGain[id] = pRamp
                customCueGain[id] = cRamp
                meters.customTracks[id] = 0
                continue
            }

            let indices = track.resolvedChannels(available: count)
            var env = customEnvelopes[id] ?? 0
            let panVal = min(1.0, max(-1.0, track.pan))
            let angle = (panVal + 1.0) * Double.pi / 4.0
            let monoScale: Float = sqrt(2.0 / (1.0 + Float(abs(panVal))))
            let panL: Float = panVal == 1 ? 0 : Float(cos(angle)) * (indices.count == 1 ? monoScale : 1)
            let panR: Float = panVal == -1 ? 0 : Float(sin(angle)) * (indices.count == 1 ? monoScale : 1)

            for f in 0..<frames {
                var l: Float = 0, r: Float = 0
                if indices.count == 1 {
                    let s = block[f * count + indices[0]]
                    let v = s.isFinite ? s : 0
                    l = v * panL
                    r = v * panR
                } else {
                    for (pos, c) in indices.enumerated() {
                        let s = block[f * count + c]
                        let v = s.isFinite ? s : 0
                        if pos == 0 { l += v }
                        else if pos == 1 { r += v }
                        else { l += v * 0.7071; r += v * 0.7071 }
                    }
                    // Stereo balance pan
                    if panVal > 0 { l *= Float(1.0 - panVal) }
                    if panVal < 0 { r *= Float(1.0 + panVal) }
                }
                let peak = max(abs(l), abs(r))
                env = max(peak, env * 0.99965)
                var factor: Float = 1
                if track.gate { factor = min(1, max(0, (env - 0.002) * 500)) }
                if track.compressor && env > 0.35 { factor *= pow(0.35 / env, 0.67) }
                stripStereoBuf[f * 2] = l * factor
                stripStereoBuf[f * 2 + 1] = r * factor
            }
            customEnvelopes[id] = env

            plugins?.process(track: .customAudio(id), interleaved: &stripStereoBuf, frames: frames)

            for f in 0..<frames {
                let l = stripStereoBuf[f * 2], r = stripStereoBuf[f * 2 + 1]
                let air = pRamp.advance()
                let listen = cRamp.advance()
                postFaderBuf[f * 2] = l * air
                postFaderBuf[f * 2 + 1] = r * air
                cueBuf[f * 2] += l * listen
                cueBuf[f * 2 + 1] += r * listen
            }
            customProgramGain[id] = pRamp
            customCueGain[id] = cRamp
            if customMeters[id] == nil { customMeters[id] = LiveStereoPeak() }
            meters.customTracks[id] = customMeters[id]?.measure(stripStereoBuf, frames: frames, gain: level)
            routeSource(outputBusID: track.outputBusID, sends: track.sends)
        }

        // 3. Background Music Strip
        let bg = gain(desk.musicDB)
        programGain[4].set(desk.musicMute ? 0 : bg, milliseconds: 12)
        cueGain[4].set(desk.musicSolo ? bg : 0, milliseconds: 10)
        let musicActive = !settings.isRemoved(.music) && (hasMusic ?? !music.isEmpty)
        if musicActive && !music.isEmpty {
            Self.clearBuffer(&musicStereoBuf, count: sampleCount)
            let limit = min(music.count, sampleCount)
            for n in 0..<limit {
                musicStereoBuf[n] = music[n].isFinite ? music[n] : 0
            }
            plugins?.process(track: .music, interleaved: &musicStereoBuf, frames: frames)

            for f in 0..<frames {
                let k = f * 2
                let a = programGain[4].advance()
                let b = cueGain[4].advance()
                postFaderBuf[k] = musicStereoBuf[k] * a
                postFaderBuf[k + 1] = musicStereoBuf[k + 1] * a
                cueBuf[k] += musicStereoBuf[k] * b
                cueBuf[k + 1] += musicStereoBuf[k + 1] * b
            }
            meters.tracks[4] = stripMeters[4].measure(musicStereoBuf, frames: frames, gain: bg)
            routeSource(outputBusID: desk.musicOutputBusID, sends: desk.musicSends)
        } else {
            // Flush the filter tail at pause/end so the last peak isn't lost.
            meters.tracks[4] = stripMeters[4].measure([], frames: frames)
            for _ in 0..<frames {
                _ = programGain[4].advance()
                _ = cueGain[4].advance()
            }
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
            var pRamp = auxProgramGain[id] ?? Ramp()
            var cRamp = auxCueGain[id] ?? Ramp()
            pRamp.set(aux.mute ? 0 : level, milliseconds: 12)
            cRamp.set(aux.solo ? level : 0, milliseconds: 10)
            for f in 0..<frames {
                let k = f * 2
                let l = buf[k], r = buf[k + 1]
                let air = pRamp.advance()
                let listen = cRamp.advance()
                programBuf[k] += l * air
                programBuf[k + 1] += r * air
                cueBuf[k] += l * listen
                cueBuf[k + 1] += r * listen
            }
            auxProgramGain[id] = pRamp
            auxCueGain[id] = cRamp
            auxBufPool[id] = buf
            if auxMeters[id] == nil { auxMeters[id] = LiveStereoPeak() }
            meters.auxTracks[id] = auxMeters[id]?.measure(buf, frames: frames, gain: level)
        }

        // 5. Master Insert Plugins -> Master Fader & Stereo-Linked Limiter -> Program & Cue
        plugins?.process(track: .master, interleaved: &programBuf, frames: frames)

        cueBlend.set(solo ? 1 : 0, milliseconds: 10)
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
                cueBuf[k + c] = programBuf[k + c] * (1 - blend) + cueBuf[k + c] * blend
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
