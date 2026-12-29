import DITCore
import Foundation

/// Real mixer clock with an injected port opener. Never opens HAL hardware.
func checkLivePatch() {
    let delayed = LiveFIFO(1)
    let block = [Float](repeating: 0.25, count: 480)
    for _ in 0..<51 {
        block.withUnsafeBufferPointer { delayed.push($0) }
        _ = delayed.pull(480, delay: 500)
    }
    check(!delayed.hasStarted, "Delay prebuffer cannot consume a reconnect crossfade")
    block.withUnsafeBufferPointer { delayed.push($0) }
    let first = delayed.pull(480, delay: 500)
    check(delayed.hasStarted && first.first == 0.25, "500 ms input reports ready on its first readable block")
    let state = DispatchSemaphore(value: 0)
    let lock = NSLock()
    let opening = DispatchSemaphore(value: 0), resume = DispatchSemaphore(value: 0)
    var opened = [String](), frames = 0, active = Set<Int>(), stopped = false
    let mixer = LiveAudioMixer(simulateInput: { d in
        lock.withLock { opened.append(d.id) }
        if d.id == "sony-new" {
            opening.signal()
            _ = resume.wait(timeout: .now() + 2)
        }
    })
    mixer.onState = { running, _, routes in
        lock.withLock { active = routes; stopped = !running }
        state.signal()
    }
    mixer.onMix = { _, _ in lock.withLock { frames += 1 } }
    func wait(_ expected: Set<Int>) -> Bool {
        state.wait(timeout: .now() + 1) == .success && lock.withLock { !stopped && active == expected }
    }
    let sony = LiveAudioDevice(id: "sony", name: "Sony", inputs: 2, outputs: 0, isVirtual: false)
    let pocket = LiveAudioDevice(id: "pocket", name: "Pocket", inputs: 4, outputs: 0, isVirtual: false)
    let replacement = LiveAudioDevice(id: "sony-new", name: "Sony", inputs: 2, outputs: 0, isVirtual: false)
    var mix = LiveMix()
    mix.strips[0].uid = sony.id
    mix.strips[1].uid = pocket.id
    mix.strips[3].uid = pocket.id
    mixer.start(mix, devices: [sony, pocket])
    check(wait([0, 1, 3]) && lock.withLock { opened == ["sony", "pocket"] }, "Shared Pocket gets one HAL queue")
    mixer.reconnect(devices: [pocket])
    check(wait([1, 3]), "Dropping Sony keeps both Pocket taps")
    mix.strips[0].uid = replacement.id
    mixer.update(mix, devices: [pocket, replacement])
    mixer.reconnect(devices: [pocket, replacement])
    let openingStarted = opening.wait(timeout: .now() + 1) == .success
    let before = lock.withLock { frames }
    Thread.sleep(forTimeInterval: 0.09)
    check(openingStarted && lock.withLock { frames > before + 1 && !stopped && active == [1, 3] },
          "Mixer keeps rendering while new hardware is opening")
    resume.signal()
    check(wait([0, 1, 3]) && lock.withLock { opened == ["sony", "pocket", "sony-new"] },
          "Joining the replacement UID leaves the Pocket port running")
    mixer.reconnect(devices: [])
    check(wait([]), "Losing the last mic leaves the mixer running")
    mixer.reconnect(devices: [pocket])
    check(wait([1, 3]) && lock.withLock { opened.last == "pocket" }, "A disconnected mic can rejoin the running mix")
    mixer.stop()
    check(state.wait(timeout: .now() + 1) == .success && lock.withLock { stopped }, "Only explicit stop ends the live patch")
}
