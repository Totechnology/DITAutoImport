import AppKit
import SwiftUI
import DITCore

/// App-local shortcuts exist only while the live page is mounted. Leave text
/// editing, open panels, other windows and modified commands to AppKit.
struct LiveKeys: NSViewRepresentable {
    let studio: LiveStudio
    final class Anchor: NSView {
        var observer: Any?
        weak var studio: LiveStudio?
        func install() {
            observer = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] e in
                guard let self, let studio = self.studio, let win = self.window,
                      win.isKeyWindow, win.attachedSheet == nil,
                      !(win.firstResponder is NSTextView),
                      e.modifierFlags.intersection([.command, .control, .option, .shift]).isEmpty,
                      let key = LiveKey(e.charactersIgnoringModifiers ?? "") else { return e }
                if !e.isARepeat { studio.handle(key) }
                return nil
            }
        }
        func remove() {
            if let observer { NSEvent.removeMonitor(observer) }
            observer = nil
            studio?.taps.cancel()
        }
    }
    func makeNSView(context: Context) -> Anchor {
        let v = Anchor()
        v.studio = studio
        v.install()
        return v
    }
    func updateNSView(_ v: Anchor, context: Context) { v.studio = studio }
    static func dismantleNSView(_ v: Anchor, coordinator: ()) { v.remove() }
}

private extension LiveMeters {
    func peak(for ref: LiveTrackRef) -> Float {
        switch ref {
        case .builtIn(let i): return tracks[i]
        case .music: return tracks[4]
        case .customAudio(let id): return customTracks[id] ?? 0
        case .aux(let id): return auxTracks[id] ?? 0
        case .master: return stereo.max() ?? 0
        }
    }
}

/// Keep clipped inputs discoverable even offscreen or on another studio tab.
struct TrackOverloadWarning: View {
    @ObservedObject var display: MeterDisplay
    let studio: LiveStudio
    let inspect: (LiveTrackRef) -> Void

    var body: some View {
        if let ref = studio.bankTracks.first(where: { display.values.peak(for: $0) >= 1 }) {
            let title = studio.displayName(for: ref)
            Button { inspect(ref) } label: {
                Label("爆音 · " + title, systemImage: "exclamationmark.triangle.fill")
                    .font(.system(size: 11, weight: .semibold)).lineLimit(1)
                    .padding(.horizontal, 6).frame(maxWidth: 144).frame(height: 18)
                    .foregroundColor(LinenTheme.roseText)
                    .background(LinenTheme.roseSoft, in: RoundedRectangle(cornerRadius: 5))
            }.buttonStyle(.plain).help("查看「" + title + "」推子后的真峰值（静音前）")
        }
    }
}

private struct ChannelFader: View {
    @ObservedObject var display: MeterDisplay
    let ref: LiveTrackRef
    @Binding var db: Double
    let title: String

    private var peak: Float { display.values.peak(for: ref) }

    var body: some View {
        VStack(spacing: 2) {
            TruePeakValue(peak: peak)
                .accessibilityLabel(title + " 真峰值 " + TruePeakScale.text(peak) + (peak >= 1 ? " 爆音" : ""))
            HStack(spacing: 2) {
                VerticalFader(db: $db, unity: ref == .music ? -18 : ref == .master ? -3 : 0,
                              label: title, maximum: ref == .master ? 6 : 12)
                if ref == .master {
                    bar(display.values.stereo[0])
                    bar(display.values.stereo[1])
                } else {
                    bar(peak)
                }
            }.padding(.horizontal, 3)
            Text("推子 " + String(format: "%+.1f dB", db))
                .font(.system(size: 10, design: .monospaced)).foregroundColor(LinenTheme.ink2)
        }
    }

    private func bar(_ value: Float) -> some View {
        GeometryReader { geo in
            ZStack(alignment: .bottom) {
                Capsule().fill(LinenTheme.sunken)
                Capsule().fill(TruePeakScale.color(value))
                    .frame(height: geo.size.height * TruePeakScale.fraction(value))
            }
        }.frame(width: 5).padding(.vertical, 10)
    }
}

private struct VerticalFader: View {
    @Binding var db: Double
    let unity: Double
    let label: String
    let maximum: Double
    @State private var startDB: Double?
    private func y(_ value: Double, _ h: CGFloat) -> CGFloat {
        10 + CGFloat((maximum - value) / (maximum + 60)) * max(1, h - 20)
    }
    var body: some View {
        GeometryReader { proxy in
            let h = proxy.size.height, mid = proxy.size.width / 2
            ZStack {
                Capsule().fill(LinenTheme.line).frame(width: 4, height: max(1, h - 20))
                ForEach([Int(maximum), 0, -12, -24, -36, -48, -60], id: \.self) { n in
                    let yy = y(Double(n), h)
                    Rectangle().fill(n == 0 ? LinenTheme.clay : LinenTheme.line)
                        .frame(width: n == 0 ? 32 : 20, height: 1).position(x: mid, y: yy)
                    Text(n > 0 ? "+\(n)" : "\(n)").font(.system(size: 8.5, design: .monospaced))
                        .foregroundColor(n == 0 ? LinenTheme.clayDeep : LinenTheme.ink2)
                        .position(x: mid - 25, y: yy)
                }
                RoundedRectangle(cornerRadius: 5).fill(LinenTheme.surface)
                    .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(LinenTheme.line))
                    .overlay(Rectangle().fill(LinenTheme.clay).frame(height: 2).padding(.horizontal, 3))
                    .shadow(color: LinenTheme.shadow.opacity(0.14), radius: 2, y: 2)
                    .frame(width: 30, height: 18).position(x: mid, y: y(db, h))
            }.frame(width: proxy.size.width, height: h)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 2).onChanged { g in
                let initial = startDB ?? db
                startDB = initial
                let raw = initial - (maximum + 60) * Double(g.translation.height / max(1, h - 20))
                db = min(maximum, max(-60, (raw * 2).rounded() / 2))
            }.onEnded { _ in startDB = nil })
            .onTapGesture(count: 2) { db = unity }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label + " 推子")
        .accessibilityValue(String(format: "%.1f dB", db))
        .accessibilityAdjustableAction { d in db = min(maximum, max(-60, db + (d == .increment ? 1 : -1))) }
        .help("上下拖动调音量，双击还原")
    }
}

private struct DeskButton: ButtonStyle {
    let on: Bool
    let accent: Color
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.system(size: 11.5, weight: .bold, design: .monospaced))
            .frame(maxWidth: .infinity).frame(height: 25)
            .foregroundColor(on ? LinenTheme.paperRim : LinenTheme.ink2)
            .background(on ? accent : LinenTheme.sunken, in: RoundedRectangle(cornerRadius: 6))
            .contentShape(Rectangle()).opacity(configuration.isPressed ? 0.6 : 1)
    }
}

// MARK: - Multi-Track Fader Bank (Built-in + Custom Audio + Pro Tools Aux + BGM)

struct MixerBank: View {
    @ObservedObject var studio: LiveStudio
    @Binding var selected: LiveTrackRef
    @State private var pendingRemoval: LiveTrackRef?

    var body: some View {
        let tracks = studio.bankTracks
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Button { selected = studio.addCustomAudioTrack() } label: {
                    Label("新增音频轨", systemImage: "plus.circle")
                }
                .help("增加一条独立音频输入轨，可在混音中接入新设备")
                Button { selected = studio.addAuxTrack() } label: {
                    Label("新增 Aux", systemImage: "plus.circle")
                }
                .help("新增辅助轨，用于子混音或发送效果")
                Button { pendingRemoval = selected } label: {
                    Label(deleteLabel, systemImage: "trash")
                }
                .disabled(!studio.canChangeTrack(selected))
                .help(selected == .master ? "请先点选轨道名称，主混音不能删除" : "删除或移除所选轨道")
                if !studio.restorableTracks.isEmpty {
                    Menu("恢复轨道") {
                        ForEach(studio.restorableTracks, id: \.self) { ref in
                            Button(studio.displayName(for: ref) + (studio.canChangeTrack(ref) ? "" : " · 请先停止混音")) {
                                if studio.restoreTrack(ref) { selected = ref }
                            }.disabled(!studio.canChangeTrack(ref))
                        }
                    }.fixedSize()
                }
                Spacer(minLength: 0)
                Text("\(tracks.count) 轨  ·  True Peak")
                    .font(.system(size: 10.5, design: .monospaced)).foregroundColor(LinenTheme.ink2)
                    .lineLimit(1).minimumScaleFactor(0.85)
                    .help("单轨为推子后、静音前的真峰值。主混音显示实际输出，达到 0 dBTP 时提示爆音并保持约 2 秒")
            }.disabled(studio.locked || studio.audioPending)

            HStack(spacing: 8) {
                if tracks.isEmpty {
                    Text("新增音频轨或恢复内置轨道开始混音")
                        .foregroundColor(LinenTheme.ink2).frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    ScrollViewReader { reader in
                        ScrollView(.horizontal, showsIndicators: true) {
                            HStack(spacing: 6) {
                                ForEach(tracks, id: \.self) { ref in
                                    channel(ref)
                                        .frame(width: 104)
                                        .id(ref)
                                        .contextMenu {
                                            Button("设置" + studio.displayName(for: ref)) { selected = ref }
                                            Button(role: .destructive) {
                                                pendingRemoval = ref
                                            } label: {
                                                Label("删除轨道", systemImage: "trash")
                                            }.disabled(!studio.canChangeTrack(ref))
                                        }
                                }
                            }.padding(.bottom, 4)
                        }
                        .onAppear {
                            if tracks.contains(selected) { reader.scrollTo(selected) }
                        }
                        .onChange(of: selected) { ref in
                            if ref != .master { reader.scrollTo(ref) }
                        }
                    }
                }
                MasterStrip(studio: studio, selected: $selected)
                    .frame(width: 114).padding(.bottom, 4)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .onAppear {
            if selected != .master && !tracks.contains(selected) { selected = .master }
        }
        .onChange(of: tracks) { updated in
            if selected != .master && !updated.contains(selected) { selected = .master }
        }
        .alert("删除「\(studio.displayName(for: pendingRemoval ?? .master))」？", isPresented: Binding(
            get: { pendingRemoval != nil },
            set: { if !$0 { pendingRemoval = nil } }
        ), presenting: pendingRemoval) { ref in
            Button("取消", role: .cancel) {}
            Button("删除", role: .destructive) {
                if studio.removeTrack(ref), selected == ref { selected = .master }
            }
        } message: { ref in
            switch ref {
            case .builtIn, .music:
                Text("此轨将停止参与混音。配置会保留，之后可从「恢复轨道」找回，恢复时默认静音。")
            case .aux:
                Text("接入此 Aux 的输出将改送主混音，相关发送和插件将移除。")
            default:
                Text("将同时移除此轨的输入、发送和插件设置。")
            }
        }
    }

    private var deleteLabel: String {
        if selected == .master { return "删除所选" }
        if studio.mixing && !studio.canChangeTrack(selected) && !studio.locked { return "停混后删除" }
        return "删除所选"
    }

    @ViewBuilder private func channel(_ ref: LiveTrackRef) -> some View {
        switch ref {
        case .builtIn(let i):
            BuiltInStripChannel(studio: studio, index: i, selected: $selected)
        case .music:
            MusicStripChannel(studio: studio, selected: $selected)
        case .customAudio(let id):
            if let i = studio.mix.customTracks.firstIndex(where: { $0.id == id }) {
                CustomStripChannel(studio: studio, index: i, selected: $selected)
            }
        case .aux(let id):
            if let i = studio.mix.auxTracks.firstIndex(where: { $0.id == id }) {
                AuxStripChannel(studio: studio, index: i, selected: $selected)
            }
        case .master: EmptyView()
        }
    }
}

/// Master stays visible while scrolling through input and Aux strips.
private struct MasterStrip: View {
    @ObservedObject var studio: LiveStudio
    @Binding var selected: LiveTrackRef

    var body: some View {
        let chosen = selected == .master
        VStack(spacing: 5) {
            Button { selected = .master } label: {
                VStack(spacing: 4) {
                    HStack {
                        Text("主混音").font(.system(size: 12, weight: .semibold))
                        Spacer(minLength: 0)
                        Image(systemName: "slider.horizontal.3").font(.system(size: 10))
                    }.foregroundColor(chosen ? LinenTheme.clayDeep : LinenTheme.ink).frame(height: 18)
                    Text("48 kHz  ·  L/R").font(.system(size: 10, design: .monospaced))
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .foregroundColor(LinenTheme.ink2).frame(height: 12)
                    StripRoutingBadges(busName: nil, fxCount: studio.mix.desk.masterPlugins.count)
                }.contentShape(Rectangle())
            }.buttonStyle(.plain).help("主混音、监听与节目输出")
            Divider()
            ChannelFader(display: studio.meters, ref: .master, db: $studio.mix.master, title: "主混音")
            LimiterStatus(display: studio.meters)
        }.padding(7).frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(LinenTheme.surfaceLo, in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(chosen ? LinenTheme.clay : LinenTheme.hair, lineWidth: chosen ? 1.5 : 1))
    }
}

private struct LimiterStatus: View {
    @ObservedObject var display: MeterDisplay
    var body: some View {
        let peak = display.values.preLimiter
        Text(peak >= 1 ? "限幅前爆音" : peak > 0 ? "限幅前正常" : "无信号")
            .font(.system(size: 10.5, weight: .semibold))
            .foregroundColor(peak >= 1 ? LinenTheme.roseText : LinenTheme.ink2)
            .frame(maxWidth: .infinity).frame(height: 25)
            .background(peak >= 1 ? LinenTheme.roseSoft : LinenTheme.sunken, in: RoundedRectangle(cornerRadius: 6))
            .help("限幅前 " + TruePeakScale.text(peak) + "，主混音表显示实际输出")
    }
}

// SwiftUI may retain a fader/inspector binding during deletion. Resolve edits
// by stable track ID so they cannot write to the next track or a stale index.
@MainActor
private func trackBinding<T: Identifiable>(_ studio: LiveStudio, _ path: WritableKeyPath<LiveMix, [T]>, _ track: T) -> Binding<T> {
    Binding(get: {
        studio.mix[keyPath: path].first { $0.id == track.id } ?? track
    }, set: { updated in
        guard let i = studio.mix[keyPath: path].firstIndex(where: { $0.id == track.id }) else { return }
        studio.mix[keyPath: path][i] = updated
    })
}

private struct StripRoutingBadges: View {
    let busName: String?
    let fxCount: Int
    var isAux: Bool = false

    var body: some View {
        HStack(spacing: 4) {
            if isAux {
                Text("AUX 总线")
                    .font(.system(size: 9, weight: .semibold, design: .monospaced))
                    .padding(.horizontal, 4).padding(.vertical, 1)
                    .background(LinenTheme.sageSoft, in: RoundedRectangle(cornerRadius: 3))
                    .foregroundColor(LinenTheme.sageText)
            } else if let busName {
                Text("→ \(busName)")
                    .font(.system(size: 9, weight: .medium))
                    .lineLimit(1)
                    .padding(.horizontal, 4).padding(.vertical, 1)
                    .background(LinenTheme.claySoft, in: RoundedRectangle(cornerRadius: 3))
                    .foregroundColor(LinenTheme.clayDeep)
            }
            if fxCount > 0 {
                Text("FX \(fxCount)")
                    .font(.system(size: 9, weight: .bold, design: .monospaced))
                    .padding(.horizontal, 4).padding(.vertical, 1)
                    .background(LinenTheme.slateSoft, in: RoundedRectangle(cornerRadius: 3))
                    .foregroundColor(LinenTheme.slateText)
            }
            Spacer(minLength: 0)
        }
        .frame(height: 14)
    }
}

private struct BuiltInStripChannel: View {
    @ObservedObject var studio: LiveStudio
    let index: Int
    @Binding var selected: LiveTrackRef

    private var ref: LiveTrackRef { .builtIn(index) }
    private var title: String { LiveMix.labels[index] }
    private var muted: Bool { studio.mix.strips[index].mute }
    private var solo: Bool { studio.mix.strips[index].solo }
    private var detail: String {
        if studio.sharedPocket && (index == 1 || index == 3) { return "共用输入" }
        let map = studio.mapped(index)
        if map.isEmpty || !studio.available(index) { return "无输入" }
        let names = map.map { studio.mix.strips[index].mics[$0].name }.filter { !$0.isEmpty }
        if !names.isEmpty { return names.joined(separator: " · ") }
        return "CH " + map.map { String($0 + 1) }.joined(separator: "·")
    }

    var body: some View {
        let chosen = selected == ref
        let strip = studio.mix.strips[index]
        let busName = strip.outputBusID.map { studio.auxTrackName(for: $0) }
        VStack(spacing: 5) {
            Button { selected = chosen ? .master : ref } label: {
                VStack(spacing: 4) {
                    HStack(spacing: 3) {
                        Text(["J", "K", "L", "0"][index]).font(.system(size: 10.5, weight: .bold, design: .monospaced))
                            .frame(width: 18, height: 18).background(chosen ? LinenTheme.claySoft : LinenTheme.sunken, in: RoundedRectangle(cornerRadius: 4))
                        Text(title).font(.system(size: 11.5, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.8)
                        Spacer(minLength: 0)
                        Image(systemName: "slider.horizontal.3").font(.system(size: 9.5))
                    }.foregroundColor(chosen ? LinenTheme.clayDeep : LinenTheme.ink)
                    HStack(spacing: 3) {
                        Circle().fill(muted ? LinenTheme.line : !studio.canSend(index) ? LinenTheme.ochre :
                            studio.mixing ? LinenTheme.sage : LinenTheme.slate).frame(width: 6, height: 6)
                        Text(detail).font(.system(size: 9.5, design: .monospaced)).lineLimit(1).help(detail)
                        Spacer(minLength: 0)
                    }.foregroundColor(LinenTheme.ink2).frame(height: 12)
                    StripRoutingBadges(busName: busName, fxCount: strip.plugins.count)
                }.contentShape(Rectangle())
            }.buttonStyle(.plain).help("打开\(title)设置与插件槽").accessibilityLabel("设置" + title)
            Divider()
            ChannelFader(display: studio.meters, ref: ref, db: $studio.mix.strips[index].level, title: title)
            HStack(spacing: 5) {
                Button("M") { studio.muteTrack(index) }
                    .buttonStyle(DeskButton(on: muted, accent: LinenTheme.roseText))
                    .accessibilityLabel(title + " 静音").accessibilityValue(muted ? "开" : "关").help("节目静音")
                Button("S") { studio.soloTrack(index) }
                    .buttonStyle(DeskButton(on: solo, accent: LinenTheme.slateText))
                    .accessibilityLabel(title + " 独听").accessibilityValue(solo ? "开" : "关").help("只在耳机独听，不改变节目")
            }
        }.padding(7).frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(LinenTheme.surface, in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(chosen ? LinenTheme.clay : LinenTheme.hair, lineWidth: chosen ? 1.5 : 1))
    }
}

private struct CustomStripChannel: View {
    @ObservedObject var studio: LiveStudio
    let index: Int
    @Binding var selected: LiveTrackRef

    var body: some View {
        if studio.mix.customTracks.indices.contains(index) {
            let track = studio.mix.customTracks[index]
            let edit = trackBinding(studio, \.customTracks, track)
            let ref = LiveTrackRef.customAudio(track.id)
            let chosen = selected == ref
            let count = studio.inputCount(forUID: track.uid)
            let busName = track.outputBusID.map { studio.auxTrackName(for: $0) }
            VStack(spacing: 5) {
                Button { selected = chosen ? .master : ref } label: {
                    VStack(spacing: 4) {
                        HStack(spacing: 3) {
                            Text("A\(index + 1)").font(.system(size: 10, weight: .bold, design: .monospaced))
                                .frame(width: 20, height: 18).background(chosen ? LinenTheme.claySoft : LinenTheme.sunken, in: RoundedRectangle(cornerRadius: 4))
                            Text(track.name).font(.system(size: 11.5, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.8)
                            Spacer(minLength: 0)
                            Image(systemName: "slider.horizontal.3").font(.system(size: 9.5))
                        }.foregroundColor(chosen ? LinenTheme.clayDeep : LinenTheme.ink)
                        HStack(spacing: 3) {
                            Circle().fill(track.mute ? LinenTheme.line : count == 0 ? LinenTheme.ochre :
                                studio.mixing ? LinenTheme.sage : LinenTheme.slate).frame(width: 6, height: 6)
                            Text(count == 0 ? "未绑定" : "CH " + track.resolvedChannels(available: count).map { String($0 + 1) }.joined(separator: "·"))
                                .font(.system(size: 9.5, design: .monospaced)).lineLimit(1)
                            Spacer(minLength: 0)
                        }.foregroundColor(LinenTheme.ink2).frame(height: 12)
                        StripRoutingBadges(busName: busName, fxCount: track.plugins.count)
                    }.contentShape(Rectangle())
                }.buttonStyle(.plain)
                Divider()
                ChannelFader(display: studio.meters, ref: ref, db: edit.level, title: track.name)
                HStack(spacing: 5) {
                    Button("M") { edit.mute.wrappedValue.toggle() }
                        .buttonStyle(DeskButton(on: track.mute, accent: LinenTheme.roseText))
                    Button("S") { edit.solo.wrappedValue.toggle() }
                        .buttonStyle(DeskButton(on: track.solo, accent: LinenTheme.slateText))
                }
            }.padding(7).frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(LinenTheme.surface, in: RoundedRectangle(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(chosen ? LinenTheme.clay : LinenTheme.hair, lineWidth: chosen ? 1.5 : 1))
        }
    }
}

private struct AuxStripChannel: View {
    @ObservedObject var studio: LiveStudio
    let index: Int
    @Binding var selected: LiveTrackRef

    var body: some View {
        if studio.mix.auxTracks.indices.contains(index) {
            let aux = studio.mix.auxTracks[index]
            let edit = trackBinding(studio, \.auxTracks, aux)
            let ref = LiveTrackRef.aux(aux.id)
            let chosen = selected == ref
            VStack(spacing: 5) {
                Button { selected = chosen ? .master : ref } label: {
                    VStack(spacing: 4) {
                        HStack(spacing: 3) {
                            Text("X\(index + 1)").font(.system(size: 10, weight: .bold, design: .monospaced))
                                .frame(width: 20, height: 18)
                                .background(chosen ? LinenTheme.sageSoft : LinenTheme.sunken, in: RoundedRectangle(cornerRadius: 4))
                                .foregroundColor(LinenTheme.sageText)
                            Text(aux.name).font(.system(size: 11.5, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.8)
                            Spacer(minLength: 0)
                            Image(systemName: "slider.horizontal.3").font(.system(size: 9.5))
                        }.foregroundColor(chosen ? LinenTheme.sageText : LinenTheme.ink)
                        HStack(spacing: 3) {
                            Circle().fill(aux.mute ? LinenTheme.line : LinenTheme.sage).frame(width: 6, height: 6)
                            Text("→ 主混音").font(.system(size: 9.5, design: .monospaced)).lineLimit(1)
                            Spacer(minLength: 0)
                        }.foregroundColor(LinenTheme.ink2).frame(height: 12)
                        StripRoutingBadges(busName: nil, fxCount: aux.plugins.count, isAux: true)
                    }.contentShape(Rectangle())
                }.buttonStyle(.plain)
                Divider()
                ChannelFader(display: studio.meters, ref: ref, db: edit.level, title: aux.name)
                HStack(spacing: 5) {
                    Button("M") { edit.mute.wrappedValue.toggle() }
                        .buttonStyle(DeskButton(on: aux.mute, accent: LinenTheme.roseText))
                    Button("S") { edit.solo.wrappedValue.toggle() }
                        .buttonStyle(DeskButton(on: aux.solo, accent: LinenTheme.slateText))
                }
            }.padding(7).frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(LinenTheme.surfaceLo, in: RoundedRectangle(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(chosen ? LinenTheme.sage : LinenTheme.sage.opacity(0.35), lineWidth: chosen ? 1.5 : 1))
        }
    }
}

private struct MusicStripChannel: View {
    @ObservedObject var studio: LiveStudio
    @Binding var selected: LiveTrackRef

    var body: some View {
        let chosen = selected == .music
        let muted = studio.mix.desk.musicMute
        let solo = studio.mix.desk.musicSolo
        let busName = studio.mix.desk.musicOutputBusID.map { studio.auxTrackName(for: $0) }
        VStack(spacing: 5) {
            Button { selected = chosen ? .master : .music } label: {
                VStack(spacing: 4) {
                    HStack(spacing: 3) {
                        Text("♫").font(.system(size: 11, weight: .bold, design: .monospaced))
                            .frame(width: 18, height: 18).background(chosen ? LinenTheme.claySoft : LinenTheme.sunken, in: RoundedRectangle(cornerRadius: 4))
                        Text("背景音乐").font(.system(size: 11.5, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.8)
                        Spacer(minLength: 0)
                        Image(systemName: "music.note.list").font(.system(size: 9.5))
                    }.foregroundColor(chosen ? LinenTheme.clayDeep : LinenTheme.ink)
                    HStack(spacing: 3) {
                        SongCaption(display: studio.musicDisplay, muted: muted)
                        Spacer(minLength: 0)
                    }.foregroundColor(LinenTheme.ink2).frame(height: 12)
                    StripRoutingBadges(busName: busName, fxCount: studio.mix.desk.musicPlugins.count)
                }.contentShape(Rectangle())
            }.buttonStyle(.plain).help("打开背景音乐播放列表与插件槽").accessibilityLabel("设置背景音乐")
            Divider()
            ChannelFader(display: studio.meters, ref: .music, db: $studio.mix.desk.musicDB, title: "背景音乐")
            HStack(spacing: 5) {
                Button("M") { studio.mix.desk.musicMute.toggle() }
                    .buttonStyle(DeskButton(on: muted, accent: LinenTheme.roseText))
                    .accessibilityLabel("背景音乐 静音").accessibilityValue(muted ? "开" : "关")
                Button("S") { studio.mix.desk.musicSolo.toggle() }
                    .buttonStyle(DeskButton(on: solo, accent: LinenTheme.slateText))
                    .accessibilityLabel("背景音乐 独听").accessibilityValue(solo ? "开" : "关")
            }
        }.padding(7).frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(LinenTheme.surface, in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(chosen ? LinenTheme.clay : LinenTheme.hair, lineWidth: chosen ? 1.5 : 1))
    }
}

private struct SongCaption: View {
    @ObservedObject var display: MusicDisplay
    let muted: Bool
    var body: some View {
        Circle().fill(!muted && display.value.playing ? LinenTheme.sage : LinenTheme.line).frame(width: 6, height: 6)
        let count = display.value.playlist.count
        let label = display.value.name.isEmpty
            ? (count > 0 ? "\(count) 首待播" : "导入歌单")
            : display.value.name
        Text(label)
            .font(.system(size: 9.5)).lineLimit(1).truncationMode(.middle)
    }
}

private struct BusSlider: View {
    let title: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    var body: some View {
        HStack(spacing: 6) {
            Text(title).frame(width: 34, alignment: .leading)
            Slider(value: $value, in: range, step: 1).accessibilityLabel(title)
            Text(String(format: "%.0f dB", value)).font(.system(size: 11, design: .monospaced)).frame(width: 46, alignment: .trailing)
        }
    }
}

// MARK: - Right-Side Inspector Router

struct MixerInspector: View {
    @ObservedObject var studio: LiveStudio
    @Binding var selected: LiveTrackRef
    private var patchLocked: Bool { studio.mixing || studio.audioPending || studio.locked }

    var body: some View {
        VStack(alignment: .leading, spacing: 11) {
            HStack {
                Button(studio.audioPending ? "连接中…" : studio.mixing ? "停止混音" : "启动混音") {
                    if studio.mixing { studio.stopAudio() } else { studio.startAudio() }
                }.buttonStyle(StudioKey(active: !studio.mixing))
                    .disabled(studio.audioPending || studio.locked || studio.recording || studio.finishing)
                Spacer()
                if selected != .master {
                    Button("返回总线") { selected = .master }
                } else {
                    Button("刷新设备") { studio.refresh() }.disabled(studio.audioPending)
                }
            }
            if selected != .master && studio.mixing && !studio.canChangeTrack(selected) && !studio.locked {
                Text("此轨已绑定输入设备，请先停止混音再删除。")
                    .font(.system(size: 11)).foregroundColor(LinenTheme.ochreText)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if studio.mix.anySolo {
                HStack {
                    Text(studio.monitoring ? "耳机独听中" : "独听已选 · 耳返未连接").fontWeight(.medium).foregroundColor(LinenTheme.slateText)
                    Spacer()
                    Button("清除 S") { studio.mix.clearSolos() }
                }
            }

            switch selected {
            case .master:
                bus
            case .music:
                MusicPlayer(studio: studio, display: studio.musicDisplay, compact: false)
                Divider()
                BusRoutingSection(
                    studio: studio,
                    outputBusID: $studio.mix.desk.musicOutputBusID,
                    sends: $studio.mix.desk.musicSends
                )
                Divider()
                PluginInsertsSection(studio: studio, ref: .music)
            case .builtIn(let i):
                TrackInspector(studio: studio, index: i)
            case .customAudio(let id):
                if let idx = studio.mix.customTracks.firstIndex(where: { $0.id == id }) {
                    CustomAudioInspector(studio: studio, index: idx)
                } else {
                    bus
                }
            case .aux(let id):
                if let idx = studio.mix.auxTracks.firstIndex(where: { $0.id == id }) {
                    AuxInspector(studio: studio, index: idx)
                } else {
                    bus
                }
            }
        }
        .onAppear {
            if studio.installedPlugins.isEmpty { studio.refreshPlugins() }
        }
    }

    @ViewBuilder private var bus: some View {
        HStack {
            Text("主混音").font(.system(size: 14, weight: .semibold))
            Spacer()
            Text("48 kHz  ·  L/R").font(.system(size: 10, design: .monospaced)).foregroundColor(LinenTheme.ink2)
        }
        LevelBars(display: studio.meters, track: nil)
        Picker("节目", selection: Binding(get: { studio.mix.destination }, set: { studio.manualDestination = true; studio.mix.destination = $0 })) {
            Text("仅本地与录制").tag("")
            ForEach(studio.audioDevices.filter { $0.outputs >= 2 && $0.isVirtual }) { d in
                Text(d.name).tag(d.id).disabled(studio.mix.inputUIDs.contains(d.id))
            }
            if !studio.mix.destination.isEmpty && !studio.audioDevices.contains(where: { $0.id == studio.mix.destination }) {
                Text("设备离线").tag(studio.mix.destination)
            }
        }.disabled(patchLocked)
        BusSlider(title: "总量", value: $studio.mix.master, range: -60...6)
        HStack(spacing: 6) {
            Text("同步").frame(width: 34, alignment: .leading)
            Slider(
                value: Binding(get: { Double(studio.mix.desk.streamSyncMS) }, set: { studio.mix.desk.streamSyncMS = Int($0.rounded()) }),
                in: 0...300,
                step: 5
            ).accessibilityLabel("推流音画同步延迟")
            Text("\(studio.mix.desk.streamSyncMS) ms").font(.system(size: 10.5, design: .monospaced)).frame(width: 48, alignment: .trailing)
        }.help("仅延迟送往抖音/OBS 的虚拟输出，用于对齐音画，不影响耳机耳返")
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Circle().fill(studio.isDITAudioDriverLoaded ? LinenTheme.sage : LinenTheme.ochre).frame(width: 6, height: 6)
                Text("DIT 的声音采集").font(.system(size: 11.5, weight: .semibold))
                Spacer()
                Text(studio.isDITAudioDriverLoaded ? "已加载" : (studio.isDITAudioDriverInstalled ? "待重启生效" : "未安装"))
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundColor(studio.isDITAudioDriverLoaded ? LinenTheme.sageText : LinenTheme.ink2)
            }
            Text("专属 48 kHz 虚拟声卡，安装后在抖音直播伴侣麦克风里直接选「DIT 的声音采集」即可接收全部混音。")
                .font(.system(size: 10.5)).foregroundColor(LinenTheme.ink2).fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 6) {
                Button(studio.driverBusy ? "处理中…" : (studio.isDITAudioDriverInstalled ? "重装驱动" : "安装 DIT 的声音采集")) {
                    studio.installDITAudioDriver()
                }.disabled(studio.driverBusy || patchLocked)
                if studio.isDITAudioDriverInstalled {
                    Button("卸载") { studio.uninstallDITAudioDriver() }
                        .disabled(studio.driverBusy || patchLocked)
                }
            }
        }
        .padding(8)
        .background(LinenTheme.surfaceLo, in: RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(LinenTheme.hair))
        Text(studio.audioNotice).font(.system(size: 11)).foregroundColor(LinenTheme.ink2).fixedSize(horizontal: false, vertical: true)
        if studio.mixing && !studio.mix.onAir.contains(where: { studio.canSend($0) }) && studio.mix.customTracks.isEmpty {
            Text("当前没有已接入节目的人声，请检查输入和 M。").font(.system(size: 11)).foregroundColor(LinenTheme.ochreText).fixedSize(horizontal: false, vertical: true)
        }
        Divider()
        PluginInsertsSection(studio: studio, ref: .master)
        Divider()
        Picker("耳机", selection: $studio.mix.desk.monitor) {
            Text("关闭监听").tag("")
            ForEach(studio.audioDevices.filter { $0.outputs >= 2 && !$0.isVirtual }) { d in Text(d.name).tag(d.id) }
        }.disabled(studio.audioPending || studio.locked)
        LevelBars(display: studio.meters, track: nil, phones: true)
        BusSlider(title: "监听", value: $studio.mix.desk.phonesDB, range: -60...0)
        Text(studio.mix.desk.monitor.isEmpty ? "请选耳机，避免扬声器回授。S 只改变监听。" : studio.mixing ? studio.headphoneNotice : "启动混音后打开监听")
            .font(.system(size: 11)).foregroundColor(LinenTheme.ink2).fixedSize(horizontal: false, vertical: true)
        Divider()
        HStack {
            Toggle("AFV 声音跟随", isOn: Binding(get: { studio.mix.desk.follow }, set: studio.setFollow))
            Spacer()
            Text("交叉叠化 0.5 秒").monospacedDigit().foregroundColor(LinenTheme.ink2)
        }.disabled(studio.locked)
        Text("AFV 开启时，1 用 TX3/4，2 和 3 用 TX1/2。关闭后可自由混音。4–6 仅切画面，0 回机身。J / K / L 单击静音或叠加，双击耳机独听。")
            .font(.system(size: 11)).foregroundColor(LinenTheme.ink2).lineSpacing(2).fixedSize(horizontal: false, vertical: true)
        if !studio.mix.isRemoved(.music) {
            Divider()
            MusicPlayer(studio: studio, display: studio.musicDisplay, compact: true)
        }
        Divider()
        HStack {
            Button("保存配置") { studio.preset(save: true) }
            Button("载入配置") { studio.preset(save: false) }.disabled(studio.isBusy || studio.audioPending)
        }.disabled(studio.locked)
    }
}

// MARK: - Reference-Only Music Playlist Player (Never Copies Files)

private struct MusicPlayer: View {
    @ObservedObject var studio: LiveStudio
    @ObservedObject var display: MusicDisplay
    let compact: Bool
    @State private var scrub: Double?

    private func stamp(_ t: Double) -> String { String(format: "%02d:%02d", Int(t) / 60, Int(t) % 60) }

    var body: some View {
        let s = display.value
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("背景音乐 · 歌单 (\(s.playlist.count))").font(.system(size: 13.5, weight: .semibold))
                Spacer()
                Button("导入歌曲") { studio.pickMusic() }.disabled(studio.locked)
                if !s.playlist.isEmpty && !compact {
                    Button("清空") { studio.clearMusicPlaylist() }.disabled(studio.locked)
                }
            }
            Text("仅引用原文件路径播放，绝不拷贝音频文件。")
                .font(.system(size: 10.5)).foregroundColor(LinenTheme.ink2)

            if !s.name.isEmpty {
                if !s.error.isEmpty {
                    Text(s.error).foregroundColor(LinenTheme.roseText).font(.system(size: 11))
                } else {
                    Slider(
                        value: Binding(get: { scrub ?? s.seconds }, set: { scrub = $0 }),
                        in: 0...max(0.1, s.duration),
                        onEditingChanged: { editing in
                            if !editing, let position = scrub {
                                studio.transport(.position(position))
                                scrub = nil
                            }
                        }
                    ).disabled(!s.ready).accessibilityLabel("音乐进度")

                    HStack(spacing: 6) {
                        Text(stamp(scrub ?? s.seconds) + " / " + stamp(s.duration))
                            .font(.system(size: 10.5, design: .monospaced))
                        Spacer()
                        Button(s.loopMode.rawValue) { studio.transport(.loop) }
                            .help("切换顺序停止 / 单曲循环 / 列表循环")
                    }

                    HStack(spacing: 5) {
                        Button { studio.transport(.previous) } label: { Image(systemName: "backward.fill") }
                            .disabled(s.playlist.count < 2)
                        Button(s.playing ? "暂停" : "播放") { studio.transport(s.playing ? .pause : .play) }
                            .buttonStyle(StudioKey(active: s.playing))
                            .disabled((!s.ready && s.playlist.isEmpty) || !studio.mixing)
                        Button { studio.transport(.next) } label: { Image(systemName: "forward.fill") }
                            .disabled(s.playlist.count < 2)
                        Button { studio.transport(.stop) } label: { Image(systemName: "stop.fill") }
                            .disabled(!s.ready)
                    }
                    if !studio.mixing {
                        Text("启动混音后即可播放并送入节目/录制/耳返")
                            .font(.system(size: 10.5)).foregroundColor(LinenTheme.ink2)
                    }
                }
            }

            if !s.playlist.isEmpty {
                ScrollView(.vertical, showsIndicators: true) {
                    VStack(spacing: 4) {
                        ForEach(Array(s.playlist.enumerated()), id: \.element.id) { idx, track in
                            let isCurrent = s.currentIndex == idx
                            HStack(spacing: 6) {
                                Image(systemName: isCurrent ? (s.playing ? "speaker.wave.2.fill" : "music.note") : "circle.fill")
                                    .font(.system(size: isCurrent ? 10 : 5))
                                    .foregroundColor(isCurrent ? LinenTheme.clay : LinenTheme.ink3)
                                    .frame(width: 12)
                                Text(track.title)
                                    .font(.system(size: 11, weight: isCurrent ? .semibold : .regular))
                                    .foregroundColor(track.fileExists ? (isCurrent ? LinenTheme.clayDeep : LinenTheme.ink) : LinenTheme.roseText)
                                    .lineLimit(1).truncationMode(.middle)
                                Spacer(minLength: 2)
                                if !track.fileExists {
                                    Text("失效").font(.system(size: 9)).foregroundColor(LinenTheme.roseText)
                                }
                                Button {
                                    studio.removeMusicTrack(track.id)
                                } label: {
                                    Image(systemName: "xmark").font(.system(size: 9)).foregroundColor(LinenTheme.ink3)
                                }.buttonStyle(.plain).disabled(studio.locked)
                            }
                            .padding(.horizontal, 7).padding(.vertical, 5)
                            .background(isCurrent ? LinenTheme.claySoft.opacity(0.65) : LinenTheme.surfaceLo, in: RoundedRectangle(cornerRadius: 6))
                            .contentShape(Rectangle())
                            .onTapGesture { studio.selectMusicTrack(idx) }
                            .help(track.path)
                        }
                    }
                }
                .frame(maxHeight: compact ? 104 : 176)
            }
        }
    }
}

// MARK: - Pro Tools-Style Plugin Inserts (AU / VST3 Engine Compatible)

private struct PluginInsertsSection: View {
    @ObservedObject var studio: LiveStudio
    let ref: LiveTrackRef
    @State private var showPicker = false
    @State private var searchText = ""

    private var slots: [LivePluginSlot] { studio.mix.plugins(for: ref) }

    private var filteredPlugins: [LivePluginDescriptor] {
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return studio.installedPlugins }
        return studio.installedPlugins.filter {
            $0.name.lowercased().contains(q) || $0.manufacturer.lowercased().contains(q)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack {
                Text("插件插入槽 (A–D)").font(.system(size: 12.5, weight: .semibold))
                Spacer()
                Button {
                    if studio.installedPlugins.isEmpty { studio.refreshPlugins() }
                    showPicker.toggle()
                } label: {
                    Label("插入插件", systemImage: "plus")
                }
                .disabled(slots.count >= 4 || studio.locked)
                .popover(isPresented: $showPicker, arrowEdge: .leading) {
                    pluginBrowserPopover
                }
            }

            if slots.isEmpty {
                Text("支持本机第三方降噪 / 门限 / EQ / 压缩插件（如 FabFilter Pro-G、iZotope RX 11、Accentize、Waves 等）。")
                    .font(.system(size: 10.5)).foregroundColor(LinenTheme.ink2).fixedSize(horizontal: false, vertical: true)
            } else {
                VStack(spacing: 5) {
                    ForEach(Array(slots.enumerated()), id: \.element.id) { idx, slot in
                        HStack(spacing: 5) {
                            Text(["A", "B", "C", "D"][idx])
                                .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                                .frame(width: 16, height: 16)
                                .background(LinenTheme.sunken, in: RoundedRectangle(cornerRadius: 4))
                            Button {
                                studio.openPluginUI(slotID: slot.id, on: ref)
                            } label: {
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(slot.name)
                                        .font(.system(size: 11, weight: .medium))
                                        .foregroundColor(slot.bypassed ? LinenTheme.ink3 : LinenTheme.ink)
                                        .lineLimit(1)
                                    Text(slot.manufacturer)
                                        .font(.system(size: 9))
                                        .foregroundColor(LinenTheme.ink2)
                                        .lineLimit(1)
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .contentShape(Rectangle())
                            }.buttonStyle(.plain).help("点击打开插件控制界面")

                            Button(slot.bypassed ? "旁通" : "开") {
                                studio.togglePluginBypass(slotID: slot.id, on: ref)
                            }
                            .buttonStyle(StudioKey(active: !slot.bypassed))
                            .frame(width: 44)

                            Button {
                                studio.removePlugin(slotID: slot.id, from: ref)
                            } label: {
                                Image(systemName: "trash").font(.system(size: 10)).foregroundColor(LinenTheme.roseText)
                            }.buttonStyle(.plain).disabled(studio.locked)
                        }
                        .padding(.horizontal, 7).padding(.vertical, 5)
                        .background(LinenTheme.surfaceLo, in: RoundedRectangle(cornerRadius: 7))
                        .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(LinenTheme.hair))
                    }
                }
            }
        }
    }

    private var pluginBrowserPopover: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("选择音效插件（\(studio.installedPlugins.count) 可用）")
                    .font(.system(size: 12.5, weight: .semibold))
                Spacer()
                Button { studio.refreshPlugins() } label: { Image(systemName: "arrow.clockwise") }.buttonStyle(.plain)
            }
            Text("通过 macOS 原生 Audio Unit 宿主加载，直接运行你电脑上 FabFilter / iZotope RX / Waves 等同款 VST3/AU 引擎与原厂界面。")
                .font(.system(size: 10)).foregroundColor(LinenTheme.ink2).fixedSize(horizontal: false, vertical: true)
            TextField("搜索插件，例如 Pro-G / RX / DeRoom / EQ…", text: $searchText)
                .textFieldStyle(.roundedBorder)

            ScrollView(.vertical, showsIndicators: true) {
                LazyVStack(alignment: .leading, spacing: 3) {
                    ForEach(filteredPlugins) { plugin in
                        Button {
                            studio.addPlugin(plugin, to: ref)
                            showPicker = false
                        } label: {
                            HStack(spacing: 6) {
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(plugin.name).font(.system(size: 11.5, weight: .medium)).foregroundColor(LinenTheme.ink).lineLimit(1)
                                    Text(plugin.manufacturer).font(.system(size: 9.5)).foregroundColor(LinenTheme.ink2).lineLimit(1)
                                }
                                Spacer()
                                Text(plugin.hasVST3Counterpart ? "AU·VST3同款" : "AU")
                                    .font(.system(size: 9, design: .monospaced))
                                    .padding(.horizontal, 5).padding(.vertical, 2)
                                    .background(LinenTheme.sunken, in: RoundedRectangle(cornerRadius: 4))
                                    .foregroundColor(LinenTheme.ink2)
                            }
                            .padding(.horizontal, 7).padding(.vertical, 5)
                            .contentShape(Rectangle())
                        }.buttonStyle(.plain)
                    }
                }
            }
            .frame(height: 280)
        }
        .padding(12)
        .frame(width: 310)
    }
}

// MARK: - Pro Tools-Style Output Bus & Aux Sends Section

private struct BusRoutingSection: View {
    @ObservedObject var studio: LiveStudio
    @Binding var outputBusID: UUID?
    @Binding var sends: [LiveAuxSend]

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("总线路由与发送 (Bus / Sends)").font(.system(size: 12.5, weight: .semibold))
            if studio.mix.auxTracks.isEmpty {
                Text("在左侧点击「+ 新增辅助轨 Aux」后，即可将此轨输出或发送送入 Aux 统一处理。")
                    .font(.system(size: 10.5)).foregroundColor(LinenTheme.ink2).fixedSize(horizontal: false, vertical: true)
            } else {
                Picker("输出至", selection: Binding(
                    get: { outputBusID?.uuidString ?? "" },
                    set: { str in outputBusID = str.isEmpty ? nil : UUID(uuidString: str) }
                )) {
                    Text("主混音 (Master)").tag("")
                    ForEach(studio.mix.auxTracks) { aux in
                        Text("辅助轨 · \(aux.name)").tag(aux.id.uuidString)
                    }
                }

                HStack {
                    Text("发送 (Sends)").font(.system(size: 11, weight: .medium)).foregroundColor(LinenTheme.ink2)
                    Spacer()
                    Menu("添加发送") {
                        ForEach(studio.mix.auxTracks) { aux in
                            Button("送往 \(aux.name)") {
                                if !sends.contains(where: { $0.auxID == aux.id }) {
                                    sends.append(LiveAuxSend(auxID: aux.id))
                                }
                            }
                        }
                    }
                }

                ForEach(sends.indices, id: \.self) { idx in
                    let send = sends[idx]
                    HStack(spacing: 5) {
                        Toggle("", isOn: $sends[idx].enabled).labelsHidden().controlSize(.mini)
                        Text(studio.auxTrackName(for: send.auxID))
                            .font(.system(size: 10.5)).lineLimit(1).frame(width: 62, alignment: .leading)
                        Slider(value: $sends[idx].levelDB, in: -60...6, step: 1)
                        Text(String(format: "%.0f dB", send.levelDB))
                            .font(.system(size: 9.5, design: .monospaced)).frame(width: 38, alignment: .trailing)
                        Button {
                            sends.remove(at: idx)
                        } label: {
                            Image(systemName: "xmark").font(.system(size: 9)).foregroundColor(LinenTheme.ink3)
                        }.buttonStyle(.plain)
                    }
                }
            }
        }
    }
}

// MARK: - Track Inspectors (Built-in, Custom Audio, Aux)

private struct TrackInspector: View {
    @ObservedObject var studio: LiveStudio
    let index: Int
    private var patchLocked: Bool { studio.mixing || studio.audioPending || studio.locked }
    private var p4: Bool { index == 1 || index == 3 }
    private func conflicts(_ uid: String) -> Bool {
        studio.mix.strips.indices.contains { n in
            n != index && !studio.mix.isRemoved(.builtIn(n)) && studio.mix.strips[n].uid == uid && !(p4 && n == 4 - index)
        }
    }
    var body: some View {
        let strip = $studio.mix.strips[index]
        let channels = studio.mapped(index)
        VStack(alignment: .leading, spacing: 11) {
            Text(["A6700 · TX3 / TX4", "P4 · TX1 / TX2", "手动麦 · 默认不接 iPhone", "P4 · 机身环境声"][index]).font(.system(size: 14, weight: .semibold))
            Picker("来源", selection: Binding(get: { studio.mix.strips[index].uid }, set: { studio.setInput(index, $0) })) {
                Text("关闭此输入").tag("")
                ForEach(studio.audioDevices.filter { $0.inputs > 0 && $0.id != studio.mix.destination }) { d in
                    Text("\(d.name) · \(d.inputs) 声道").tag(d.id).disabled(conflicts(d.id))
                }
                if !strip.uid.wrappedValue.isEmpty && studio.inputCount(index) == 0 {
                    Text("设备离线").tag(strip.uid.wrappedValue)
                }
            }.disabled(!studio.canBindInput(strip.uid.wrappedValue))
            if p4 && studio.mix.samePocket {
                Picker("分配", selection: $studio.mix.desk.pocket) {
                    ForEach(PocketPatch.allCases, id: \.self) { item in Text(item.rawValue).tag(item) }
                }.disabled(patchLocked)
                Text(studio.sharedPocket ? "共用 USB 输入，无法单独提取机身与 TX1/2。仅在左右声道确实分开时选分配。" :
                    "请逐个试音核对声道。四声道自动按机身 CH1/2、TX1/2 走 CH3/4 分配，可手动对调。")
                    .font(.system(size: 11)).fixedSize(horizontal: false, vertical: true)
                    .foregroundColor(studio.sharedPocket ? LinenTheme.ochreText : LinenTheme.ink2)
            }
            if channels.isEmpty {
                Text(studio.inputCount(index) > 0 ? "该分配没有可用声道，请重新选择。" : "请选择 Mac 实际收到的输入设备。")
                    .foregroundColor(LinenTheme.ochreText).font(.system(size: 11))
            } else {
                ForEach(channels, id: \.self) { c in
                    MicEditor(studio: studio, index: index, c: c)
                }
                HStack {
                    Toggle("内置门限", isOn: strip.gate)
                    Toggle("内置压缩", isOn: strip.compressor)
                }
                Stepper("延迟 \(strip.delay.wrappedValue) ms", value: strip.delay, in: 0...500, step: 5)
            }
            Divider()
            BusRoutingSection(studio: studio, outputBusID: strip.outputBusID, sends: strip.sends)
            Divider()
            PluginInsertsSection(studio: studio, ref: .builtIn(index))
            if patchLocked { Text("混音中可接入新设备或替换离线输入。更换使用中的设备或声道分配前请先停止混音。").font(.system(size: 11)).foregroundColor(LinenTheme.ink2).fixedSize(horizontal: false, vertical: true) }
        }
    }
}

private struct CustomAudioInspector: View {
    @ObservedObject var studio: LiveStudio
    let index: Int
    private var patchLocked: Bool { studio.mixing || studio.audioPending || studio.locked }

    var body: some View {
        if studio.mix.customTracks.indices.contains(index) {
            let track = trackBinding(studio, \.customTracks, studio.mix.customTracks[index])
            let ref = LiveTrackRef.customAudio(track.wrappedValue.id)
            let devCount = studio.inputCount(forUID: track.wrappedValue.uid)

            VStack(alignment: .leading, spacing: 11) {
                TextField("轨道名称", text: track.name).textFieldStyle(.roundedBorder)

                Picker("输入源", selection: track.uid) {
                    Text("未选择设备").tag("")
                    ForEach(studio.audioDevices.filter { $0.inputs > 0 && $0.id != studio.mix.destination }) { d in
                        Text("\(d.name) · \(d.inputs) 声道").tag(d.id)
                    }
                    if !track.wrappedValue.uid.isEmpty && devCount == 0 {
                        Text("设备离线").tag(track.wrappedValue.uid)
                    }
                }.disabled(!studio.canBindInput(track.wrappedValue.uid))

                if devCount > 0 {
                    Picker("声道", selection: Binding(
                        get: {
                            let ch = track.wrappedValue.channelIndices
                            if ch.count == 1 { return "m-\(ch[0])" }
                            if ch.count == 2 { return "s-\(ch[0])-\(ch[1])" }
                            return "auto"
                        },
                        set: { tag in
                            if tag == "auto" { track.channelIndices.wrappedValue = [] }
                            else if tag.hasPrefix("m-"), let n = Int(tag.dropFirst(2)) { track.channelIndices.wrappedValue = [n] }
                            else if tag.hasPrefix("s-") {
                                let parts = tag.dropFirst(2).split(separator: "-").compactMap { Int($0) }
                                if parts.count == 2 { track.channelIndices.wrappedValue = parts }
                            }
                        }
                    )) {
                        Text("自动（\(devCount == 1 ? "单声道 CH1" : "立体声 CH1/2")）").tag("auto")
                        ForEach(0..<min(8, devCount), id: \.self) { c in
                            Text("单声道 CH\(c + 1)").tag("m-\(c)")
                        }
                        if devCount >= 2 {
                            ForEach(0..<min(4, devCount / 2), id: \.self) { p in
                                Text("立体声 CH\(p * 2 + 1)/\(p * 2 + 2)").tag("s-\(p * 2)-\(p * 2 + 1)")
                            }
                        }
                    }.disabled(patchLocked)
                }

                HStack(spacing: 6) {
                    Text("声像").frame(width: 34, alignment: .leading)
                    Slider(value: track.pan, in: -1...1, step: 0.01)
                    let v = Int((track.pan.wrappedValue * 100).rounded())
                    Button(v == 0 ? "居中" : (v < 0 ? "L " : "R ") + String(abs(v))) { track.pan.wrappedValue = 0 }
                        .buttonStyle(.plain).frame(width: 46).foregroundColor(LinenTheme.clayDeep)
                }

                HStack {
                    Toggle("内置门限", isOn: track.gate)
                    Toggle("内置压缩", isOn: track.compressor)
                }
                Stepper("延迟 \(track.delay.wrappedValue) ms", value: track.delay, in: 0...500, step: 5)

                Divider()
                BusRoutingSection(studio: studio, outputBusID: track.outputBusID, sends: track.sends)
                Divider()
                PluginInsertsSection(studio: studio, ref: ref)
            }
        }
    }
}

private struct AuxInspector: View {
    @ObservedObject var studio: LiveStudio
    let index: Int

    var body: some View {
        if studio.mix.auxTracks.indices.contains(index) {
            let aux = trackBinding(studio, \.auxTracks, studio.mix.auxTracks[index])
            let auxID = aux.wrappedValue.id
            let ref = LiveTrackRef.aux(auxID)
            let routedSources = incomingSourceNames(for: auxID)

            VStack(alignment: .leading, spacing: 11) {
                TextField("辅助轨名称", text: aux.name).textFieldStyle(.roundedBorder)

                VStack(alignment: .leading, spacing: 4) {
                    Text("接入来源（Bus / Sends）").font(.system(size: 11, weight: .medium)).foregroundColor(LinenTheme.ink2)
                    Text(routedSources.isEmpty ? "暂无轨道指向此 Aux（请在各轨道「输出至」或「发送」中选择它）" : routedSources.joined(separator: " · "))
                        .font(.system(size: 10.5))
                        .foregroundColor(routedSources.isEmpty ? LinenTheme.ink2 : LinenTheme.sageText)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(LinenTheme.surfaceLo, in: RoundedRectangle(cornerRadius: 8))

                HStack {
                    Toggle("内置门限", isOn: aux.gate)
                    Toggle("内置压缩", isOn: aux.compressor)
                }

                Divider()
                PluginInsertsSection(studio: studio, ref: ref)
                Text("类似 Pro Tools 辅助轨：把多支人声麦输出到此 Aux，即可只挂一套降噪/门限/压缩统一处理。")
                    .font(.system(size: 10.5)).foregroundColor(LinenTheme.ink2).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func incomingSourceNames(for auxID: UUID) -> [String] {
        var names: [String] = []
        for i in studio.mix.strips.indices where !studio.mix.isRemoved(.builtIn(i)) {
            if studio.mix.strips[i].outputBusID == auxID { names.append(LiveMix.labels[i] + "(直出)") }
            else if studio.mix.strips[i].sends.contains(where: { $0.auxID == auxID && $0.enabled }) { names.append(LiveMix.labels[i] + "(发送)") }
        }
        for t in studio.mix.customTracks {
            if t.outputBusID == auxID { names.append(t.name + "(直出)") }
            else if t.sends.contains(where: { $0.auxID == auxID && $0.enabled }) { names.append(t.name + "(发送)") }
        }
        if !studio.mix.isRemoved(.music) && studio.mix.desk.musicOutputBusID == auxID { names.append("背景音乐(直出)") }
        else if !studio.mix.isRemoved(.music) && studio.mix.desk.musicSends.contains(where: { $0.auxID == auxID && $0.enabled }) { names.append("背景音乐(发送)") }
        return names
    }
}

private struct MicEditor: View {
    @ObservedObject var studio: LiveStudio
    let index: Int
    let c: Int
    @FocusState private var editing: Bool
    private var pan: Binding<Double> {
        Binding(get: {
            let list = studio.mapped(index)
            return studio.mix.strips[index].pan(c, position: list.firstIndex(of: c) ?? 0, count: list.count)
        }, set: { studio.mix.strips[index].mics[c].pan = $0 })
    }
    var body: some View {
        let strip = $studio.mix.strips[index]
        let muted = strip.channelMute[c].wrappedValue
        let value = Int((pan.wrappedValue * 100).rounded())
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 6) {
                Text("CH\(c + 1)").font(.system(size: 10, weight: .bold, design: .monospaced))
                TextField("麦克风名称", text: strip.mics[c].name)
                    .focused($editing).onSubmit { editing = false }
                    .textFieldStyle(.roundedBorder).accessibilityLabel("CH\(c + 1) 名称")
                Button { strip.channelMute[c].wrappedValue.toggle() } label: {
                    Image(systemName: muted ? "speaker.slash.fill" : "speaker.wave.2")
                        .foregroundColor(muted ? LinenTheme.roseText : LinenTheme.ink2).frame(width: 22)
                }.buttonStyle(.plain).accessibilityLabel("CH\(c + 1) 静音")
            }
            LevelBars(display: studio.meters, track: index, channel: c)
            BusSlider(title: "增益", value: strip.gain[c], range: -36...12)
            HStack(spacing: 6) {
                Text("声像").frame(width: 34, alignment: .leading)
                Slider(value: pan, in: -1...1, step: 0.01).accessibilityLabel("CH\(c + 1) 声像")
                Button(value == 0 ? "居中" : (value < 0 ? "L " : "R ") + String(abs(value))) { pan.wrappedValue = 0 }
                    .buttonStyle(.plain).frame(width: 46).foregroundColor(LinenTheme.clayDeep).help("点按回到中央")
            }
        }.padding(9).background(LinenTheme.surfaceLo, in: RoundedRectangle(cornerRadius: 9))
        .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(LinenTheme.hair))
    }
}
