import Accelerate
import Foundation

/// One independent 48 kHz stream. The FIR history carries over even when a
/// render block ends in the middle of an inter-sample peak.
final class LiveTruePeakChannel {
    // ITU-R BS.1770-5, Annex 2, 4-phase FIR at 192 kHz. These are exact
    // multiples of 1/8192. Phases 2 and 3 mirror phases 1 and 0, so the
    // positive filter stride of vDSP_conv only permutes the four maxima.
    private static let phases: [[Float]] = {
        let a: [Float] = [14, 90, -161, 272, -487, 1125, 7964, -838, 390, -218, 122, -68]
        let b: [Float] = [-239, 240, -424, 730, -1364, 3810, 6388, -1641, 832, -477, 271, -155]
        return [a, b, Array(b.reversed()), Array(a.reversed())].map { $0.map { $0 / 8192 } }
    }()
    private static let history = 11
    private var signal = [Float](repeating: 0, count: 480 + history)
    private var filtered = [Float](repeating: 0, count: 480)

    /// Returns linear amplitude, including the original samples as a floor
    /// so a full-scale sample always trips the warning. Empty input is silence.
    func measure(_ input: [Float], frames: Int, channels: Int, channel: Int, gain: Float = 1) -> Float {
        guard frames > 0 else { return 0 }
        let n = input.isEmpty ? min(frames, Self.history) : frames
        if filtered.count < n {
            filtered = [Float](repeating: 0, count: n)
            signal.append(contentsOf: repeatElement(0, count: n + Self.history - signal.count))
        }
        let count = vDSP_Length(n)
        var peak: Float = 0
        signal.withUnsafeMutableBufferPointer { storage in
            let base = storage.baseAddress!
            let samples = base + Self.history
            if input.isEmpty {
                vDSP_vclr(samples, 1, count)
            } else {
                for f in 0..<n {
                    let value = input[f * channels + channel] * gain
                    samples[f] = value.isFinite ? value : 0
                }
                vDSP_maxmgv(samples, 1, &peak, count)
            }
            for taps in Self.phases {
                vDSP_conv(base, 1, taps, 1, &filtered, 1, count, vDSP_Length(taps.count))
                var phasePeak: Float = 0
                vDSP_maxmgv(filtered, 1, &phasePeak, count)
                peak = max(peak, phasePeak)
            }
            memmove(base, base + n, Self.history * MemoryLayout<Float>.stride)
        }
        return peak
    }
}

struct LiveStereoPeak {
    let left = LiveTruePeakChannel()
    let right = LiveTruePeakChannel()

    func measure(_ input: [Float], frames: Int, gain: Float = 1) -> Float {
        max(left.measure(input, frames: frames, channels: 2, channel: 0, gain: gain),
            right.measure(input, frames: frames, channels: 2, channel: 1, gain: gain))
    }
}

/// Combine *every* 10 ms render into the 70 ms UI update, retaining overloads
/// for about two seconds independently for each channel, track and bus.
package struct LiveMeterWindow {
    private enum Source: Hashable {
        case channel(Int, Int), strip(Int), custom(UUID), aux(UUID)
        case preLimiter, stereo(Int), phones(Int)
    }

    private struct Peak {
        var maximum: Float = 0
        var held: Float = 0
        var remaining = 0

        mutating func add(_ value: Float, publish: Bool) -> Float {
            maximum = max(maximum, value)
            guard publish else { return 0 }
            defer { maximum = 0 }
            if remaining > 0 { remaining -= 1 } else { held = 0 }
            if maximum >= 1 {
                held = maximum
                remaining = 28
            }
            return max(held, maximum)
        }
    }

    private var peaks: [Source: Peak] = [:]
    private var ticks = 0

    package init() {}

    mutating func discardCustom(_ id: UUID) { peaks[.custom(id)] = nil }
    mutating func discardAux(_ id: UUID) { peaks[.aux(id)] = nil }
    mutating func discardMusic() { peaks[.strip(4)] = nil }

    package mutating func submit(_ sample: LiveMeters) -> LiveMeters? {
        ticks += 1
        let publish = ticks == 7
        if publish { ticks = 0 }
        var result = sample
        for t in sample.channels.indices {
            for c in sample.channels[t].indices {
                let x = peaks[.channel(t, c), default: Peak()].add(sample.channels[t][c], publish: publish)
                if publish { result.channels[t][c] = x }
            }
        }
        for t in sample.tracks.indices {
            let x = peaks[.strip(t), default: Peak()].add(sample.tracks[t], publish: publish)
            if publish { result.tracks[t] = x }
        }
        for (id, level) in sample.customTracks {
            let x = peaks[.custom(id), default: Peak()].add(level, publish: publish)
            if publish { result.customTracks[id] = x }
        }
        for (id, level) in sample.auxTracks {
            let x = peaks[.aux(id), default: Peak()].add(level, publish: publish)
            if publish { result.auxTracks[id] = x }
        }
        for c in sample.stereo.indices {
            let out = peaks[.stereo(c), default: Peak()].add(sample.stereo[c], publish: publish)
            let cue = peaks[.phones(c), default: Peak()].add(sample.phones[c], publish: publish)
            if publish { result.stereo[c] = out; result.phones[c] = cue }
        }
        result.preLimiter = peaks[.preLimiter, default: Peak()].add(sample.preLimiter, publish: publish)
        return publish ? result : nil
    }
}
