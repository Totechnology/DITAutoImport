import Foundation
import AVFoundation
import DITCore

func checkMixer() {
    checkLivePatch()
    checkTrackRemoval()
    checkTruePeak()
    checkAudioTransitions()
    var m = LiveMix()
    m.strips[0].uid = "Sony"
    m.strips[1].uid = "P4"
    m.strips[2].uid = "iPhone"
    m.strips[3].uid = "P4"
    m.master = 0
    m.desk.phonesDB = 0
    m.desk.musicDB = 0
    check(m.onAir == [0] && m.desk.follow && m.desk.fadeMS == 500,"AFV starts on Sony TX3/4 with a half-second crossfade")
    m.select(3)
    check((1...6).allSatisfy { LiveKey(String($0)) == .cut(($0-1)%3,follow:$0<=3) }, "1–3 follow and 4–6 cut picture only")
    check(LiveKey("0") == .body && LiveKey("J") == .layer(0) && LiveKey("k") == .layer(1) && LiveKey("l") == .layer(2) && LiveKey("w") == nil, "Layer and room shortcuts")
    let samples:[[Float]] = [[0.1,0.2],[0.02,0.03,0.1,0.1],[0.08],[0.02,0.03,0.1,0.1]]
    func run(_ dsp:LiveDSP = LiveDSP(),_ n:Int = 1,_ music:[Float] = []) -> LiveBuses {
        let data = samples.map { Array(repeating:$0,count:n).flatMap { $0 } }
        return dsp.render(data,channels:[2,4,1,4],settings:m,frames:n,music:music)
    }
    func near(_ a:Float,_ b:Float) -> Bool { abs(a-b)<0.00001 }
    let initial = run()
    check(initial.program == [0.02,0.03] && initial.monitor == initial.program, "Pocket 1/2 stereo ambience in program and phones")
    m.select(1)
    let mic = run()
    check(near(mic.program[0],0.1414214) && mic.program[0] == mic.program[1],"Pocket 3/4 direct Mic 2 pair centred")
    m.desk.pocket = .micFirst
    check(m.channels(1,available:4) == [0,1] && m.channels(3,available:4) == [2,3], "Reverse stereo pair mapping")
    m.desk.pocket = .bodyLeft
    check(m.channels(1,available:2) == [1] && m.channels(3,available:2) == [0],"Split true separate L/R stems")
    m.desk.pocket = .automatic
    check(m.shared(2) && !m.shared(4) && m.channels(1,available:3) == [2],"Distinguish shared and separate USB inputs")
    m.toggleMute(3,pocketChannels:2)
    check(m.onAir == [3],"Shared Pocket stream cannot be summed twice")
    m.toggleMute(1,pocketChannels:4)
    check(m.onAir == [1,3] && near(run().program[0],0.1614214),"Layer separate Mic 2 with ambience")
    m.select(0)
    m.strips[0].centerPair = false
    check(run().program == [0.1,0.2],"Stereo left and right remain independent")
    m.strips[0].centerPair = true
    m.strips[0].channelMute[0] = true
    let pair = run().program
    check(pair[0] == pair[1] && near(pair[0],0.1414214),"Split mic mute and mono centering")
    m.strips[0].mics[1].pan = -1
    m.strips[0].mics[1].name = "主持人"
    check(run().program == [0.2,0],"Hard pan a single transmitter")
    m.strips[0].mics[1].pan = 1
    check(run().program == [0,0.2],"Independent right pan")
    let data = try? JSONEncoder().encode(m)
    let copy = data.flatMap { try? JSONDecoder().decode(LiveMix.self,from:$0) }
    check(copy == m && copy?.strips[0].mics[1].name == "主持人","Named mic, pan and desk preset roundtrip")
    if let data, var obj = try? JSONSerialization.jsonObject(with:data) as? [String:Any] {
        obj.removeValue(forKey:"controls")
        let migrated = try? JSONDecoder().decode(LiveMix.self,from:JSONSerialization.data(withJSONObject:obj))
        check(migrated?.desk.follow == false && migrated?.onAir == [0],"Old preset retains manual mix")
    }
    m.select(3)
    m.strips[0].solo = true
    let solo = run()
    check(solo.program == initial.program && solo.monitor == [0,0.2],"Muted track solo goes to headphones only")
    m.strips[2].solo = true
    check(near(run().monitor[1],0.28) && run().program == initial.program,"Multiple solos leave program samples identical")
    m.clearSolos()
    m.desk.phonesDB = -20
    check(near(run().monitor[0],0.002) && run().program == initial.program,"Monitor volume cannot change recording")
    m.desk.phonesDB = 0
    m.desk.musicSolo = true
    let music = run(LiveDSP(),1,[0.1,0.2])
    check(near(music.program[0],0.12) && music.monitor == [0.1,0.2],"Music in program and music-only cue")
    m.desk.musicMute = true
    check(run(LiveDSP(),1,[0.1,0.2]).program == initial.program,"Music mute keeps voices")
    m.clearSolos()
    m.desk.musicMute = false
    let dsp = LiveDSP()
    _ = run(dsp)
    m.select(2)
    let transition = run(dsp,24000)
    check(near(transition.program[0],0.02) && near(transition.program[23998],0.05) && near(transition.program[47998],0.08), "Sample-accurate 500 ms AFV fade")
    check((1..<24000).allSatisfy { transition.program[$0*2]>=transition.program[$0*2-2]-0.000001 }, "No gaps or spikes in fade")
    m.select(1)
    let mid = run(dsp,2200).program[4398]
    m.select(3)
    check(near(run(dsp).program[0],mid),"Changing camera during a fade preserves continuity")
    m.strips[3].level = 36
    check(run().program.allSatisfy { abs($0) <= 0.89126 }, "Stereo linked master ceiling")

    // v3.3 Custom Audio Tracks & Pro Tools-style Aux Subgroup / Send Routing
    var pro = LiveMix()
    pro.master = 0
    pro.desk.phonesDB = 0
    pro.strips[0].uid = "Sony"
    pro.strips[0].centerPair = false
    pro.strips[0].mute = false
    pro.strips[3].mute = true
    let auxVocal = LiveAuxTrack(name: "人声总线 Aux", level: -6.0, mute: false, solo: false, gate: false, compressor: false)
    let auxFX = LiveAuxTrack(name: "混响 Aux", level: 0.0, mute: false, solo: false, gate: false, compressor: false)
    pro.auxTracks = [auxVocal, auxFX]
    pro.strips[0].outputBusID = auxVocal.id
    pro.strips[0].sends = [LiveAuxSend(auxID: auxFX.id, levelDB: -6.0, enabled: true)]

    let customTrack = LiveCustomTrack(name: "吉他轨", uid: "Interface", channelIndices: [0], level: 0.0, pan: 0.0, mute: false, solo: false, gate: false, compressor: false, outputBusID: auxVocal.id)
    pro.customTracks = [customTrack]

    let proDSP = LiveDSP()
    let dryBlocks: [[Float]] = [[0.2, 0.2], [], [], []]
    let customBlock: [Float] = [0.1, 0.0]
    let auxMix = proDSP.render(
        dryBlocks,
        channels: [2, 0, 0, 0],
        settings: pro,
        frames: 1,
        customBlocks: [customTrack.id: customBlock],
        customChannels: [customTrack.id: 2]
    )
    // Built-in strip 0 (0.2) + Custom track mono centered (0.1) = 0.3 routed into auxVocal (-6dB ~0.501187 -> ~0.15035)
    // Plus strip 0 sends -6dB (~0.1002) to auxFX (0dB) -> total ~0.2506 (NOT double-fed to master directly!)
    check(auxMix.program[0] > 0.22 && auxMix.program[0] < 0.28 && (auxMix.meters.auxTracks[auxVocal.id] ?? 0) > 0.14 && (auxMix.meters.customTracks[customTrack.id] ?? 0) > 0.09,
          "Pro Tools Aux subgroup bus, post-fader send, and custom audio track routing")

    // Muting Aux subgroup silences tracks routed to it while preserving parallel sends
    pro.auxTracks[0].mute = true
    let mutedAux = LiveDSP().render(
        dryBlocks,
        channels: [2, 0, 0, 0],
        settings: pro,
        frames: 1,
        customBlocks: [customTrack.id: customBlock],
        customChannels: [customTrack.id: 2]
    )
    check(mutedAux.program[0] > 0.09 && mutedAux.program[0] < 0.12, "Muting Aux subgroup mutes subgroup sum while keeping parallel send")

    // Aux solo goes to headphones only without changing program
    pro.auxTracks[0].mute = false
    pro.auxTracks[1].solo = true
    let auxSolo = LiveDSP().render(
        dryBlocks,
        channels: [2, 0, 0, 0],
        settings: pro,
        frames: 1,
        customBlocks: [customTrack.id: customBlock],
        customChannels: [customTrack.id: 2]
    )
    check(abs(auxSolo.program[0] - auxMix.program[0]) < 0.0001 && abs(auxSolo.monitor[0] - 0.100237) < 0.01,
          "Aux track solo routes to headphones only without altering program bus")

    // Removing Aux safely resets outputBusID and sends back to Master
    pro.removeAuxTrack(id: auxVocal.id)
    check(pro.strips[0].outputBusID == nil && pro.customTracks[0].outputBusID == nil && pro.auxTracks.count == 1,
          "Removing Aux track cleanly restores orphaned tracks to Master bus")

    // Preset Codable roundtrip for v3.3 tracks, Aux, sends, plugins, and reference-only playlist
    let dummyPlugin = LivePluginSlot(pluginID: "aufx:lmtr:appl", name: "AUPeakLimiter", manufacturer: "Apple", typeCode: 0x61756678, subTypeCode: 0x6C6D7472, manufacturerCode: 0x6170706C)
    pro.strips[0].plugins = [dummyPlugin]
    pro.desk.playlist = [LiveMusicTrack(title: "暖场曲", path: "/tmp/ref-only-song.wav")]
    pro.desk.musicLoopMode = .list
    if let enc = try? JSONEncoder().encode(pro), let dec = try? JSONDecoder().decode(LiveMix.self, from: enc) {
        check(dec == pro && dec.desk.playlist.count == 1 && dec.desk.musicLoopMode == .list && dec.strips[0].plugins.count == 1,
              "v3.3 preset roundtrips custom tracks, Aux buses, plugin slots, and reference playlist")
    } else {
        check(false, "v3.3 preset roundtrip failed")
    }
}

private func checkAudioTransitions() {
    func near(_ a: Float, _ b: Float) -> Bool { abs(a - b) < 0.00001 }
    var m = LiveMix()
    m.master = 0
    m.desk.phonesDB = 0
    m.desk.musicDB = 0
    let dsp = LiveDSP()
    func render(_ n: Int = 480, online: Bool = true) -> LiveBuses {
        let block = Array(repeating: Float(0.1), count: n)
        let custom = m.customTracks.first
        return dsp.render([online ? block : [], block, block, block], channels: [online ? 1 : 0, 1, 1, 1],
                          settings: m, frames: n, music: Array(repeating: 0.2, count: 2*n),
                          customBlocks: custom.map { [$0.id: block] } ?? [:],
                          customChannels: custom.map { [$0.id: 1] } ?? [:])
    }
    m.desk.musicMute = true
    _ = render()
    m.select(1)
    _ = render(7_200)
    m.select(3)
    let rapid = render(24_000)
    check(rapid.program.allSatisfy { near($0, 0.1) },
          "Rapid three-way AFV then 0 keeps unity gain across all 24,000 samples")
    m.select(0)
    _ = render(24_000)
    m.toggleMute(0, pocketChannels: 1)
    let down = render(12_000)
    m.toggleMute(0, pocketChannels: 1)
    let rise = render(24_000)
    check(near(down.program.last!, 0.05) && near(rise.program.first!, 0.05)
          && near(rise.program[23_999], 0.075) && near(rise.program.last!, 0.1),
          "Manual mute and J/K/L reverse continuously at the halfway point")
    m.strips[0].channelMute[0] = true
    let oneMic = render(24_000)
    check(near(oneMic.program[23_999], 0.05) && oneMic.program.last == 0,
          "Individual transmitter mute fades over 500 ms")
    m.strips[0].channelMute[0] = false
    _ = render(24_000)
    _ = render(online: false)
    let reconnected = render(24_000)
    check(near(reconnected.program.first!, 0) && near(reconnected.program[23_999], 0.05)
          && near(reconnected.program.last!, 0.1), "Reconnected input fades in without resetting the DSP")
    m.desk.musicSolo = true
    let solo = render(24_000)
    m.clearSolos()
    let release = render(24_000)
    check(solo.program.allSatisfy { near($0, 0.1) } && near(solo.monitor[23_999], 0.15)
          && near(solo.monitor.last!, 0.2) && near(release.monitor[23_999], 0.15) && near(release.monitor.last!, 0.1),
          "Cue in and out blends each source once over 500 ms and never affects Program")
    m.desk.musicMute = false
    let bgm = render(24_000)
    check(near(bgm.program[23_999], 0.2) && near(bgm.program.last!, 0.3), "BGM unmute takes 500 ms")
    m.strips[0].level = -6
    check(near(render(576).program.last!, 0.2501187), "Ordinary fader moves retain 12 ms response")
    m.strips[0].level = 0
    m.desk.musicMute = true
    let aux = LiveAuxTrack()
    m.auxTracks = [aux]
    m.customTracks = [LiveCustomTrack(outputBusID: aux.id)]
    _ = render(24_000)
    m.customTracks[0].mute = true
    let customMute = render(24_000)
    m.customTracks[0].mute = false
    _ = render(24_000)
    m.auxTracks[0].mute = true
    let auxMute = render(24_000)
    m.strips[0].outputBusID = aux.id
    let bus = render(24_000)
    check(near(customMute.program[23_999], 0.15) && near(customMute.program.last!, 0.1)
          && near(auxMute.program[23_999], 0.15) && near(auxMute.program.last!, 0.1)
          && near(bus.program[23_999], 0.05) && near(bus.program.last!, 0),
          "Custom input, Aux mute and direct-to-Aux routing each blend over 500 ms")

    m.auxTracks[0].mute = false
    m.customTracks[0].mute = true
    m.strips[0].outputBusID = nil
    _ = render(24_000)
    m.strips[0].sends = [LiveAuxSend(auxID: aux.id, levelDB: 0)]
    let send = render(24_000)
    m.strips[0].sends[0].levelDB = -6
    let trimmed = render(576)
    check(near(send.program[23_999], 0.15) && near(send.program.last!, 0.2) && near(trimmed.program.last!, 0.1501187),
          "Aux send switching takes 500 ms but adjusting the send level takes 12 ms")
}

private func checkTrackRemoval() {
    var mix = LiveMix()
    mix.strips[0].uid = "Sony"
    mix.strips[1].uid = "Pocket"
    mix.strips[3].uid = "Pocket"
    mix.select(3)
    mix.strips[1].solo = true
    mix.desk.musicSolo = true
    mix.setRemoved(true, for: .builtIn(1))
    mix.setRemoved(true, for: .music)
    let removed = mix
    mix.select(1)
    mix.toggleMute(1, pocketChannels: 2)
    check(mix == removed && mix.onAir == [3] && !mix.anySolo && mix.desk.musicMute,
          "Removing Mic 2 and music clears solos and prevents shortcut reactivation")
    check(mix.inputUIDs == ["Sony", "Pocket"] && mix.channels(3, available: 4) == [0, 1] && !mix.shared(2),
          "Removing one Pocket strip retains the other input and its channel assignment")
    let muted = LiveDSP().render([[], [1], [], []], channels: [0, 1, 0, 0], settings: mix,
                                 frames: 1, music: [1, 1])
    check(muted.program == [0, 0] && muted.meters.tracks == [0, 0, 0, 0, 0],
          "Removed audio tracks stay out of program and metering")
    let data = try? JSONEncoder().encode(mix)
    let recalled = data.flatMap { try? JSONDecoder().decode(LiveMix.self, from: $0) }
    check(recalled == mix && recalled?.isRemoved(.builtIn(1)) == true && recalled?.isRemoved(.music) == true,
          "Removed audio tracks persist in mixer presets")
    mix.setRemoved(false, for: .builtIn(1))
    mix.setRemoved(false, for: .music)
    check(!mix.isRemoved(.builtIn(1)) && mix.strips[1].mute && mix.desk.musicMute && !mix.anySolo
          && mix.shared(2) && mix.channels(1, available: 4) == [2, 3],
          "Restored tracks start muted and retain shared Pocket channels")
}

private func checkTruePeak() {
    func near(_ actual: Float, _ expected: Float) -> Bool { abs(actual - expected) < 0.00001 }
    var mix = LiveMix()
    mix.master = 0
    mix.desk.phonesDB = 0
    mix.desk.musicDB = 0
    mix.select(0)
    mix.strips[0].centerPair = false
    mix.strips[0].compressor = false

    // Two adjacent -0.85 samples straddle two callbacks on the right only.
    // The interpolated maximum is 0.85 * (3810 + 6388) / 8192.
    let dsp = LiveDSP()
    var first = [Float](repeating: 0, count: 960)
    var second = first
    first[959] = -0.85
    second[1] = -0.85
    let expected: Float = 1.0581421
    func read(_ block: [Float]) -> LiveBuses {
        dsp.render([block, [], [], []], channels: [2, 0, 0, 0], settings: mix, frames: 480)
    }
    let start = read(first)
    let end = read(second)
    let m = end.meters
    check(start.program == first && end.program == second && near(start.meters.tracks[0], 0.85)
          && near(m.tracks[0], expected) && near(m.channels[0][1], expected),
          "4x True Peak catches an inter-sample overload across adjacent 10 ms blocks without altering audio")
    check(m.stereo[0] == 0 && m.phones[0] == 0 && near(m.stereo[1], expected)
          && near(m.phones[1], expected) && near(m.preLimiter, expected),
          "Program and Cue retain independent L/R true peaks, including a post-limiter overload")

    let loud = LiveDSP().render([[1.4, 0], [], [], []], channels: [2, 0, 0, 0], settings: mix, frames: 1)
    check(near(loud.meters.preLimiter, 1.4) && near(loud.meters.stereo[0], 0.89125),
          "Master overload remains visible before linked output limiting")

    let aux = LiveAuxTrack()
    let custom = LiveCustomTrack(compressor: false, outputBusID: aux.id)
    mix.customTracks = [custom]
    mix.auxTracks = [aux]
    mix.desk.musicMute = true
    let pair: [Float] = [0, -0.85, 0, -0.85] + [Float](repeating: 0, count: 28)
    let extra = LiveDSP().render([[], [], [], []], channels: [0, 0, 0, 0], settings: mix, frames: 16,
                                 music: pair, customBlocks: [custom.id: pair], customChannels: [custom.id: 2])
    check(near(extra.meters.customTracks[custom.id] ?? 0, expected)
          && near(extra.meters.auxTracks[aux.id] ?? 0, expected) && near(extra.meters.tracks[4], expected)
          && near(extra.meters.stereo[1], expected),
          "Custom, Aux and muted music strips measure true peak after gain and before mute")

    var window = LiveMeterWindow()
    var instant = LiveMeters()
    instant.tracks[0] = 1
    instant.preLimiter = 1.4
    instant.stereo = [0.89, 0.25]
    instant.customTracks[custom.id] = 1.2
    instant.auxTracks[aux.id] = 1.1
    var quiet = LiveMeters()
    quiet.customTracks[custom.id] = 0
    quiet.auxTracks[aux.id] = 0
    _ = window.submit(instant)
    for _ in 0..<5 { _ = window.submit(quiet) }
    let published = window.submit(quiet)
    check(published?.tracks[0] == 1 && published?.preLimiter == 1.4 && published?.stereo == [0.89, 0.25]
          && published?.customTracks[custom.id] == 1.2 && published?.auxTracks[aux.id] == 1.1,
          "UI includes brief transients from the first block of its refresh interval")
    var latest: LiveMeters?
    for _ in 0..<(28 * 7) { latest = window.submit(quiet) }
    check(latest?.tracks[0] == 1 && latest?.stereo == [0, 0] && latest?.preLimiter == 1.4,
          "0 dBTP overloads hold for two seconds independently of quiet channels")
    for _ in 0..<7 { latest = window.submit(quiet) }
    check(latest?.tracks[0] == 0 && latest?.preLimiter == 0 && latest?.customTracks[custom.id] == 0,
          "True Peak overload indicators clear after the hold interval")
}

@MainActor
func checkMusicAndTaps() async {
    let taps = LiveTapResolver(milliseconds:50)
    var result = [String]()
    for n in [0,1,0] { taps.press(n) { result.append("\(n) \($0)") } }
    try? await Task.sleep(for:.milliseconds(120))
    check(result == ["0 true","1 false"],"Double press produces only Solo and other key remains independent")
    taps.press(2) { _ in result.append("late") }
    taps.cancel()
    try? await Task.sleep(for:.milliseconds(100))
    check(result.count == 2,"Leaving mixer cancels pending single press")

    let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString+".wav")
    defer { try? FileManager.default.removeItem(at:url) }
    do {
        func makeWAV() throws {
            let fmt = AVAudioFormat(standardFormatWithSampleRate:44100,channels:1)!
            let file = try AVAudioFile(forWriting:url,settings:fmt.settings)
            let block = AVAudioPCMBuffer(pcmFormat:fmt,frameCapacity:44100)!
            block.frameLength = 44100
            for i in 0..<44100 { block.floatChannelData![0][i] = Float(sin(Double(i)*0.062))*0.1 }
            try file.write(from:block)
        }
        try makeWAV()
        let deck = LiveMusicDeck()
        func wait() async {
            for _ in 0..<250 where deck.status.loading { try? await Task.sleep(for:.milliseconds(10)) }
        }
        deck.load(url)
        await wait()
        check(deck.status.ready && !deck.status.playing && abs(deck.status.duration-1)<0.005, "Open local BGM without autoplay \(deck.status.error)")
        deck.play()
        let start = deck.pull(480)
        for _ in 0..<48 { _ = deck.pull(480) }
        let audio = deck.pull(480)
        check(start.count == 960 && (start.max() ?? 1) < 0.001 && audio.count == 960 &&
              (audio.max() ?? 0) > 0.08 && audio[200] == audio[201], "44.1 kHz mono to 48 kHz stereo with transport fade-in")
        deck.pause()
        for _ in 0..<50 { _ = deck.pull(480) }
        let paused = deck.status.seconds
        check(deck.pull(480).isEmpty && deck.status.seconds == paused,"Paused music stops advancing after the 500 ms fade")
        deck.seek(0.8)
        await wait()
        deck.setLoop(true)
        deck.play()
        for _ in 0..<25 {
            _ = deck.pull(480)
            try? await Task.sleep(for:.milliseconds(2))
        }
        await wait()
        check(deck.status.seconds<0.15 && deck.status.playing,"Seek then loop at EOF")
        deck.stop()
        await wait()
        check(deck.status.seconds == 0 && !deck.status.playing, "BGM rewind and stop")
        // Exercise the same callback that supplies the recorder. No device
        // endpoints are opened and no sound is sent to the computer's output.
        let engine = LiveAudioMixer()
        engine.music.load(url)
        for _ in 0..<250 where engine.music.status.loading {
            try? await Task.sleep(for:.milliseconds(10))
        }
        var config = LiveMix()
        config.desk.musicDB = 0
        config.master = 0
        config.strips[0].solo = true
        let probe = MixProbe()
        engine.onMix = { pcm,time in probe.append(pcm,time) }
        engine.onMeters = { meters in probe.measure(meters) }
        engine.music.setLoop(true)
        engine.music.play()
        engine.start(config,devices:[])
        for _ in 0..<100 where !probe.received {
            try? await Task.sleep(for:.milliseconds(10))
        }
        check(probe.received,"BGM-only session supplies stereo 480-frame blocks to the recorder with no device")
        check(probe.isolated,"Solo on silent input leaves the live music on program and out of the headphones")
        config.desk.musicMute = true
        engine.update(config,devices:[])
        for _ in 0..<100 where !probe.silent {
            try? await Task.sleep(for:.milliseconds(10))
        }
        check(probe.silent,"Music mute reaches recording callback during playback")
        engine.stop()
        check(!engine.music.status.playing,"Stopping the mixer pauses the music transport")
        deck.load(url.appendingPathExtension("missing"))
        await wait()
        check(!deck.status.error.isEmpty && !deck.status.playing,"Failed BGM load does not resume previous audio")

        // v3.3 Reference-only Multi-Song Playlist (never copies audio files)
        let url2 = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + "-track2.wav")
        defer { try? FileManager.default.removeItem(at: url2) }
        try FileManager.default.copyItem(at: url, to: url2)
        let plDeck = LiveMusicDeck()
        func waitPL() async {
            for _ in 0..<250 where plDeck.status.loading { try? await Task.sleep(for: .milliseconds(10)) }
        }
        let addedCount = plDeck.addTracks([url, url2, url]) // duplicate url should be ignored
        await waitPL()
        check(addedCount == 2 && plDeck.status.playlist.count == 2 && plDeck.status.playlist[0].path == url.standardizedFileURL.path && plDeck.status.playlist[1].path == url2.standardizedFileURL.path,
              "Playlist imports original file references without copying and deduplicates paths")
        plDeck.setLoopMode(.list)
        plDeck.nextTrack(autoplay: false)
        await waitPL()
        check(plDeck.status.currentIndex == 1 && plDeck.status.name == url2.lastPathComponent,
              "Playlist switches to next referenced track cleanly")
        plDeck.previousTrack(autoplay: false)
        await waitPL()
        check(plDeck.status.currentIndex == 0 && plDeck.status.name == url.lastPathComponent,
              "Playlist switches back to previous track cleanly")
        plDeck.removeTrack(id: plDeck.status.playlist[0].id)
        await waitPL()
        check(plDeck.status.playlist.count == 1 && plDeck.status.currentIndex == 0 && plDeck.status.name == url2.lastPathComponent,
              "Removing active track from playlist advances smoothly without touching source file")
        check(FileManager.default.fileExists(atPath: url.path), "Removing playlist entry never deletes original song file")

        try await checkDeckCrossfade()

        // v3.3 Real-Time Audio Unit Plugin Hosting (Apple AU + Third-Party FabFilter/RX Discovery)
        let catalog = LivePluginCatalog.installedEffectPlugins()
        check(!catalog.isEmpty, "LivePluginCatalog discovers installed macOS Audio Unit effects (\(catalog.count) found)")
        let testCandidates: [LivePluginDescriptor] = [
            catalog.first(where: { $0.manufacturer == "Apple" && $0.name.localizedCaseInsensitiveContains("PeakLimiter") }),
            catalog.first(where: { $0.name.localizedCaseInsensitiveContains("Pro-G") && !$0.name.contains("(m)") && !$0.name.contains("Mono") })
        ].compactMap { $0 }
        let chosenPlugins = testCandidates.isEmpty ? Array(catalog.prefix(1)) : testCandidates
        for pluginDesc in chosenPlugins {
            let result = await Task.detached(priority: .userInitiated) { () -> (Bool, String) in
                let rack = LivePluginRack()
                var slot = pluginDesc.makeSlot()
                let inst = rack.ensureLoadedSync(slot: slot, track: .builtIn(0))
                var pcm = [Float](repeating: 0, count: 480 * 2)
                for i in 0..<480 {
                    let v = Float(sin(Double(i) * 0.08)) * 0.35
                    pcm[i * 2] = v
                    pcm[i * 2 + 1] = v
                }
                let originalCopy = pcm
                rack.process(track: .builtIn(0), interleaved: &pcm, frames: 480)
                rack.process(track: .builtIn(0), interleaved: &pcm, frames: 480)
                let peakAfter = pcm.map(abs).max() ?? 0
                let allFinite = pcm.allSatisfy(\.isFinite)
                let stateBlob = rack.captureState(for: slot.id)
                slot.bypassed = true
                inst?.setBypassed(true)
                var bypassedPCM = originalCopy
                rack.process(track: .builtIn(0), interleaved: &bypassedPCM, frames: 480)
                let err = inst?.errorMessage ?? "none"
                let isReady = inst?.isReady ?? false
                rack.teardownAll()
                let ok = isReady && allFinite && peakAfter > 0.01 && stateBlob != nil && bypassedPCM == originalCopy
                return (ok, "ready=\(isReady) finite=\(allFinite) peak=\(peakAfter) state=\(stateBlob != nil) bypass=\(bypassedPCM == originalCopy) err=\(err)")
            }.value
            check(result.0, "Real-time AU plugin (\(pluginDesc.name)) processes 48kHz stereo, captures state, and honors bypass [\(result.1)]")
        }

        // v3.4 Stream A/V Sync Offset & Zero-Alloc FIFO + DITAudioCapture driver checks
        var syncMix = LiveMix()
        syncMix.desk.streamSyncMS = 120
        let syncData = try JSONEncoder().encode(syncMix)
        let syncDecoded = try JSONDecoder().decode(LiveMix.self, from: syncData)
        syncMix.desk.streamSyncMS = 999
        check(syncDecoded.desk.streamSyncMS == 120 && syncMix.desk.streamSyncMS == 300,
              "Stream A/V sync offset persists cleanly and clamps to 0...300 ms")

        let zFifo = LiveFIFO(2)
        let toneBlock = (0..<960).map { Float(sin(Double($0) * 0.05)) * 0.4 }
        for _ in 0..<5 { toneBlock.withUnsafeBufferPointer { zFifo.push($0) } }
        var reused = [Float](repeating: 0, count: 960)
        zFifo.pull(into: &reused, frames: 480, delay: 0)
        check(reused.count == 960 && reused.contains(where: { abs($0) > 0.2 }),
              "Zero-allocation LiveFIFO.pull(into:frames:) delivers valid stereo frames")

        if let driverURL = LiveAudioDriverManager.bundledDriverURL() {
            let binPath = driverURL.appendingPathComponent("Contents/MacOS/DITAudioCapture").path
            let plistPath = driverURL.appendingPathComponent("Contents/Info.plist").path
            let hasBin = FileManager.default.isExecutableFile(atPath: binPath)
            let plistDict = NSDictionary(contentsOfFile: plistPath)
            let sandboxSafe = (plistDict?["AudioServerPlugIn_SandboxSafe"] as? Bool) == true
            check(hasBin && sandboxSafe, "Bundled DITAudioCapture.driver has valid executable and SandboxSafe Info.plist")
        }
    } catch { check(false,"WAV and music test \(error)") }
}

@MainActor
private func checkDeckCrossfade() async throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }
    func fixture(_ name: String, value: Float) throws -> URL {
        let url = dir.appendingPathComponent(name + ".wav")
        let format = AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 1)!
        let file = try AVAudioFile(forWriting: url, settings: format.settings)
        let block = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 144_000)!
        block.frameLength = block.frameCapacity
        block.floatChannelData![0].initialize(repeating: value, count: Int(block.frameLength))
        try file.write(from: block)
        return url
    }
    let deck = LiveMusicDeck()
    func wait() async {
        for _ in 0..<250 where deck.status.loading { try? await Task.sleep(for: .milliseconds(10)) }
    }
    func near(_ a: Float?, _ b: Float) -> Bool { abs((a ?? -1) - b) < 0.00001 }
    deck.addTracks([try fixture("a", value: 0.125), try fixture("b", value: 0.25)])
    await wait()
    deck.play()
    _ = deck.pull(24_000)
    deck.nextTrack()
    await wait()
    let cut = deck.pull(24_000)
    check(cut.count == 48_000 && near(cut.first, 0.125) && near(cut[23_999], 0.1875) && near(cut.last, 0.25),
          "Switching playlist titles blends actual decoded PCM for 500 ms")
    deck.previousTrack()
    await wait()
    let midpoint = deck.pull(12_000).last
    deck.selectTrack(at: 1, autoplay: true)
    await wait()
    let resumed = deck.pull(24_000)
    check(near(midpoint, 0.1875) && near(resumed.first, 0.1875) && near(resumed.last, 0.25),
          "Switching music again midway through a fade preserves both outgoing streams")
    deck.pause()
    let pause = deck.pull(24_000)
    check(pause.count == 48_000 && near(pause.first, 0.25) && near(pause[23_999], 0.125)
          && near(pause.last, 0) && deck.pull(480).isEmpty, "Music transport pause fades through the next 500 ms of PCM")
    deck.play()
    _ = deck.pull(480)
    deck.pause(immediate: true)
    check(deck.pull(480).isEmpty, "Closing the mixer drops all music tails immediately")
    deck.selectTrack(at: 0, autoplay: true)
    await wait()
    for _ in 0..<250 {
        _ = deck.pull(480)
        try? await Task.sleep(for: .milliseconds(1))
    }
    await wait()
    let automatic = deck.pull(24_000)
    check(deck.status.currentIndex == 1 && automatic.count == 48_000 && near(automatic.first, 0.125)
          && near(automatic[23_999], 0.1875) && near(automatic.last, 0.25),
          "Playlist advances automatically while a full 500 ms of old PCM remains")
}

private final class MixProbe: @unchecked Sendable {
    private let lock = NSLock()
    private var blocks = 0
    private var last = 0.0
    private var meterOK = false
    private var quiet = false
    private var signal = false
    var received:Bool { lock.withLock { blocks >= 12 && signal && meterOK } }
    var isolated:Bool { lock.withLock { meterOK } }
    var silent:Bool { lock.withLock { quiet } }
    func append(_ pcm:[Float],_ time:Double) {
        lock.withLock {
            guard pcm.count == 960, time > last else { return }
            blocks += 1
            last = time
            signal = signal || (pcm.max() ?? 0) > 0.08
            quiet = signal && pcm.allSatisfy { $0 == 0 }
        }
    }
    func measure(_ m:LiveMeters) {
        lock.withLock {
            if m.stereo[0] > 0.08 && m.stereo[1] > 0.08 && m.phones == [0,0] { meterOK = true }
        }
    }
}
