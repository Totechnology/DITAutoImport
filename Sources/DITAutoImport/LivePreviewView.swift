import AppKit
import QuartzCore
import SwiftUI
import DITCore

struct LivePreviewView: View {
    @ObservedObject var state: AppState
    var body: some View { StudioPanel(studio:state.studio,snapshot:state.isSnapshotPreview) }
}

private enum StudioTab: String, CaseIterable {
    case camera = "机位", color = "调色", audio = "混音", output = "输出"
}

struct StudioKey: ButtonStyle {
    var active = false
    @Environment(\.isEnabled) var enabled
    func makeBody(configuration:Configuration) -> some View {
        configuration.label.font(.system(size:12,weight:.medium)).lineLimit(1)
            .foregroundColor(active ? LinenTheme.paperRim : LinenTheme.ink)
            .padding(.horizontal,11).frame(height:30)
            .background(active ? LinenTheme.clay : LinenTheme.surfaceLo,in:RoundedRectangle(cornerRadius:8))
            .overlay(RoundedRectangle(cornerRadius:8).strokeBorder(active ? LinenTheme.clayDeep.opacity(0.3) : LinenTheme.hair))
            .opacity(!enabled ? 0.42 : configuration.isPressed ? 0.72 : 1)
    }
}

private struct StudioPanel: View {
    @ObservedObject var studio: LiveStudio
    let snapshot: Bool
    @State private var tab = StudioTab.camera
    @State private var audioSelection: LiveTrackRef = .master
    @GestureState private var comparing = false
    @State private var compareID: Int?
    private var i:Int { studio.selected }
    private var slots:[Int] { [0,1,2,studio.fourth ? 3 : 4] }
    private var programIndex:Int { studio.scene.primary }
    private var insetOptions:[Int] { studio.active.filter { $0 != programIndex } }

    var body: some View {
        HStack(spacing:16) {
            VStack(spacing:12) {
                topBar
                if tab == .audio {
                    monitorRow
                    MixerBank(studio:studio,selected:$audioSelection)
                } else {
                    stage
                }
                switcher
                HStack(spacing:8) {
                    Image(systemName:"info.circle")
                    Text(studio.notice).lineLimit(1).help(studio.notice)
                    Spacer(minLength:4)
                    if studio.recording { Label("录制中",systemImage:"record.circle.fill").foregroundColor(LinenTheme.roseText) }
                    if studio.mixing {
                        TrackOverloadWarning(display: studio.meters, studio: studio) { ref in
                            audioSelection = ref
                            tab = .audio
                        }.layoutPriority(1)
                        Button { audioSelection = .master; tab = .audio } label: {
                            LevelBars(display:studio.meters,track:nil,compact:true).frame(width:205)
                        }.buttonStyle(.plain).help("查看主混音真峰值").layoutPriority(1)
                    }
                }.font(.system(size:11)).foregroundColor(LinenTheme.ink2).frame(height:18)
            }
            VStack(spacing:14) {
                HStack(spacing:2) {
                    ForEach(StudioTab.allCases,id:\.self) { p in
                        Button { tab = p } label: {
                            Text(p.rawValue).font(.system(size:13,weight:p == tab ? .semibold : .medium))
                                .frame(maxWidth:.infinity).frame(height:30)
                                .foregroundColor(p == tab ? LinenTheme.clayDeep : LinenTheme.ink2)
                                .background(p == tab ? LinenTheme.surface : .clear,in:RoundedRectangle(cornerRadius:7))
                                .contentShape(Rectangle())
                        }.buttonStyle(.plain)
                    }
                }.padding(3).background(LinenTheme.sunken,in:RoundedRectangle(cornerRadius:10))
                ScrollView(showsIndicators:true) {
                    VStack(alignment:.leading,spacing:13) {
                        switch tab {
                        case .camera: cameraPanel
                        case .color: colorPanel
                        case .audio: MixerInspector(studio:studio,selected:$audioSelection)
                        case .output: outputPanel
                        }
                    }.frame(maxWidth:.infinity,alignment:.leading).padding(.horizontal,2).padding(.bottom,10)
                }.id(tab == .audio ? "mix-\(String(describing: audioSelection))" : tab.rawValue)
            }
            .padding(14).frame(width:304)
            .background(LinenTheme.surface.opacity(0.84),in:RoundedRectangle(cornerRadius:16))
            .overlay(RoundedRectangle(cornerRadius:16).strokeBorder(LinenTheme.hair))
        }
        .padding(16).foregroundColor(LinenTheme.ink).font(.system(size:12))
        .buttonStyle(StudioKey()).controlSize(.small).tint(LinenTheme.clay)
        .background(LiveKeys(studio:studio).frame(width:0,height:0))
        .onChange(of:tab) { t in studio.wantsScopes = t == .color }
        .onChange(of:comparing) { held in
            if held { compareID = i; studio.compare(i,held:true) }
            else if let id = compareID { studio.compare(id,held:false); compareID = nil }
        }
        .onDisappear {
            if let id = compareID { studio.compare(id,held:false) }
            studio.wantsScopes = false
        }
    }

    private var topBar: some View {
        HStack(spacing:8) {
            Text("直播导播").font(.system(size:19,weight:.semibold))
            Text("\(studio.active.count) / \(studio.slots.count)").monospacedDigit()
                .foregroundColor(LinenTheme.ink2)
            Spacer(minLength:4)
            if studio.mix.anySolo {
                Button { studio.mix.clearSolos() } label: {
                    Label("Solo",systemImage:"headphones").font(.system(size:11,weight:.semibold))
                        .foregroundColor(studio.monitoring ? LinenTheme.slateText : LinenTheme.ochreText)
                }.buttonStyle(.plain).help("清除全部独听")
            }
            if studio.mixing {
                Text(studio.audioSummary).lineLimit(1).truncationMode(.tail)
                    .font(.system(size:11,weight:.medium)).foregroundColor(LinenTheme.slateText)
            }
            if studio.zoom != nil && tab != .audio { Button("四宫格") { studio.zoom = nil } }
            Button { studio.refresh() } label: { Image(systemName:"arrow.clockwise") }.help("刷新设备")
            Button { studio.startAll() } label: { Label("启动机位",systemImage:"play.fill") }
                .buttonStyle(StudioKey(active:!studio.isBusy)).disabled(studio.locked || studio.active.count == studio.slots.count)
            Button { studio.stopAll() } label: { Image(systemName:"stop.fill") }
                .disabled(!studio.isBusy || studio.locked).help("停止全部机位、输出和混音")
            Button { studio.locked.toggle() } label: { Image(systemName:studio.locked ? "lock.fill" : "lock.open") }
                .buttonStyle(StudioKey(active:studio.locked)).help("锁住采集、构图、调色和输出，保留切机和音量控制")
        }
    }

    private var monitorRow:some View {
        GeometryReader { geo in
            let width = (geo.size.width-24)/4
            let h = min(geo.size.height-32,width*9/16)
            HStack(spacing:8) {
                ForEach(slots,id:\.self) { slot in tile(slot,width,h) }
            }.frame(maxHeight:.infinity)
        }.frame(height:118)
    }

    private var stage: some View {
        GeometryReader { proxy in
            let room = proxy.size
            let gap:CGFloat = 12
            let single = studio.zoom != nil
            let scale:CGFloat = single ? 1 : 2
            let width = (room.width-(single ? 0 : gap))/scale
            let height = (room.height-(single ? 0 : gap))/scale
            let aspect = single ? picture(studio.zoom ?? 0).aspectRatio : 16.0/9.0
            let w = max(2,min(width,(height-32)*aspect))
            let h = w/aspect
            Group {
                if let id = studio.zoom {
                    tile(id,w,h)
                } else {
                    VStack(spacing:gap) {
                        HStack(spacing:gap) { tile(0,w,h); tile(1,w,h) }
                        HStack(spacing:gap) { tile(2,w,h); tile(slots[3],w,h) }
                    }
                }
            }.frame(width:room.width,height:room.height)
        }
    }

    private func picture(_ id:Int) -> LiveVideoGeometry { id == 4 ? studio.scene.geometry : studio.geometry[id] }
    private func tile(_ id:Int,_ w:CGFloat,_ h:CGFloat) -> some View {
        let pgm = id == 4
        let online = pgm ? studio.programReady : studio.running(id)
        let selected = !pgm && id == i
        let tally = online && (pgm || studio.scene.tiles(studio.active).contains { $0.0 == id })
        let rect = picture(id).pictureRect(in:CGSize(width:w,height:h),fill:false)
        let caption = pgm ? "节目输出" : studio.name(id)
        return VStack(spacing:0) {
            HStack(spacing:7) {
                Text(pgm ? "PGM" : "CAM \(id+1)").font(.system(size:10,weight:.bold,design:.monospaced))
                    .foregroundColor(tally ? LinenTheme.clayDeep : LinenTheme.ink2)
                Circle().fill(online ? LinenTheme.sage : LinenTheme.line).frame(width:6,height:6)
                Text(caption).font(.system(size:12,weight:.semibold)).lineLimit(1)
                Spacer(minLength:0)
                if online && tab != .audio {
                    Text(pgm
                         ? (studio.telemetry.programFPS > 0
                            ? "\(studio.scene.layout.rawValue) · 1080p \(String(format: "%.0f", studio.telemetry.programFPS))fps"
                            : "\(studio.scene.layout.rawValue) · 1080p30")
                         : "\(picture(id).pixelWidth)×\(picture(id).pixelHeight)  \(studio.fps[id]) fps")
                        .font(.system(size:10,design:.monospaced)).foregroundColor(LinenTheme.ink2).lineLimit(1)
                }
                Image(systemName:tab == .audio ? "viewfinder" : (studio.zoom == nil ? "arrow.up.left.and.arrow.down.right" : "arrow.down.right.and.arrow.up.left"))
                    .foregroundColor(LinenTheme.ink3).font(.system(size:10))
            }
            .padding(.horizontal,10).frame(height:32)
            .background(tally ? LinenTheme.claySoft : LinenTheme.surfaceLo)
            ZStack {
                LinenTheme.mat
                if online {
                    ZStack {
                        if snapshot, let photo = DITAssets.image(named:"lut_sample_photo") {
                            Image(nsImage:photo).resizable().scaledToFill()
                                .frame(width:rect.width,height:rect.height).clipped()
                        } else if let layer = pgm ? studio.program : studio.monitorLayers[id] {
                            LiveCameraLayerView(videoLayer:layer)
                        }
                        if !pgm && studio.assist != .none, let overlay = studio.scopes[id]?.overlay {
                            Image(decorative:overlay,scale:1).resizable().interpolation(.none)
                        }
                        if !pgm && studio.guides { framingGridOverlay }
                    }.frame(width:rect.width,height:rect.height).clipped().allowsHitTesting(false)
                } else {
                    VStack(spacing:9) {
                        Image(systemName:pgm ? "rectangle.inset.filled.and.person.filled" : ["camera","video","iphone","web.camera"][id])
                            .font(.system(size:24,weight:.light))
                        Text(pgm ? "等待节目画面" : placeholder(id))
                            .font(.system(size:12,weight:.medium)).lineLimit(3).multilineTextAlignment(.center)
                    }.padding(12).foregroundColor(LinenTheme.ink2)
                }
            }.frame(width:w,height:h)
        }
        .frame(width:w,height:h+32)
        .clipShape(RoundedRectangle(cornerRadius:11))
        .overlay(RoundedRectangle(cornerRadius:11).strokeBorder(selected ? LinenTheme.clay : LinenTheme.line,lineWidth:selected ? 2 : 1))
        .contentShape(Rectangle())
        .onTapGesture(count:2) {
            if !pgm { studio.selected = id }
            if tab == .audio { tab = .camera; studio.zoom = id } else { studio.zoom = studio.zoom == nil ? id : nil }
        }
        .onTapGesture {
            if pgm { tab = .output } else { studio.selected = id; if tab == .audio && id < 3 { audioSelection = studio.mix.isRemoved(.builtIn(id)) ? .master : .builtIn(id) } }
        }
        .help("单击调整，双击放大监看")
    }

    private func placeholder(_ id:Int) -> String {
        switch studio.status[id] {
        case .starting: return "正在连接…"
        case .requestingPermission: return "等待系统授权"
        case .failed(let message): return message
        default:
            if !studio.ids[id].isEmpty { return "等待启动" }
            return ["USB 串流","USB 摄像头","连续互通相机","选择信号源"][id]
        }
    }

    private var switcher: some View {
        HStack(spacing:6) {
            Button(studio.mix.desk.follow ? "AFV" : "手动") { studio.setFollow(!studio.mix.desk.follow) }
                .buttonStyle(StudioKey(active:studio.mix.desk.follow)).disabled(studio.locked)
                .help("AFV 开启后，1 用 TX3/4，2 和 3 用 TX1/2。关闭后声音独立。")
            Button("0") { studio.handle(.body) }.help("仅切回 Pocket 机身音频")
                .buttonStyle(StudioKey(active:studio.mixing && !studio.mix.strips[3].mute))
                .disabled(studio.mix.isRemoved(.builtIn(3)))
            ForEach(studio.slots,id:\.self) { id in
                Button(id == 3 ? "C4" : String(id+1)) { studio.take(id) }
                    .buttonStyle(StudioKey(active:studio.running(id) && programIndex == id))
                    .disabled(!studio.running(id))
                    .help(id == 3 ? "用鼠标切换第四机位" : "按 \(id+1) 联动，按 \(id+4) 只切画面")
            }
            Divider().frame(height:16).padding(.horizontal,3)
            ForEach(LiveLayout.allCases,id:\.self) { layout in
                Button(layout.rawValue) { studio.setLayout(layout) }
                    .buttonStyle(StudioKey(active:studio.scene.layout == layout)).disabled(studio.locked)
                    .help(layout == .inset ? "Z / X / C / B / N / M 一键画中画，组合见「输出」" : layout.rawValue)
            }
            Spacer(minLength:0)
            Button {
                studio.toggleWindow(4)
            } label: {
                Label(studio.outputs.contains(4) ? "关节目窗" : "节目输出",systemImage:"rectangle.on.rectangle")
            }.disabled(studio.locked || (!studio.programReady && !studio.outputs.contains(4)))
             .buttonStyle(StudioKey(active:studio.outputs.contains(4)))
        }.padding(10)
        .background(LinenTheme.surface.opacity(0.9),in:RoundedRectangle(cornerRadius:12))
        .overlay(RoundedRectangle(cornerRadius:12).strokeBorder(LinenTheme.hair))
    }

    private func title(_ text:String, _ info:String = "") -> some View {
        HStack {
            Text(text).font(.system(size:14,weight:.semibold))
            Spacer()
            Text(info).font(.system(size:10,weight:.medium,design:.monospaced)).foregroundColor(LinenTheme.ink2)
        }
    }
    private func hint(_ text:String) -> some View {
        Text(text).font(.system(size:11)).foregroundColor(LinenTheme.ink2).lineSpacing(3).fixedSize(horizontal:false,vertical:true)
    }
    private func separator() -> some View {
        Rectangle().fill(LinenTheme.hair).frame(height:1)
    }

    private func readinessRow(_ label: String, ok: Bool, detail: String) -> some View {
        HStack(spacing: 6) {
            Circle().fill(ok ? LinenTheme.sage : LinenTheme.ochre).frame(width: 6, height: 6)
            Text(label).font(.system(size: 11))
            Spacer(minLength: 4)
            Text(detail).font(.system(size: 10, design: .monospaced))
                .foregroundColor(ok ? LinenTheme.sageText : LinenTheme.ink2)
        }
    }

    @ViewBuilder private var cameraPanel: some View {
        title("视频输入","CAM 0\(i+1)")
        VStack(alignment:.leading,spacing:10) {
            Picker("视频源",selection:Binding(get:{studio.ids[i]},set:{ newValue in
                studio.chooseCamera(newValue, for: i)
            })) {
                Text("选择相机…").tag("")
                ForEach(studio.sources) { src in
                    Text(src.name).tag(src.id)
                        .disabled(studio.slots.contains { $0 != i && studio.ids[$0] == src.id && studio.assigned($0) })
                }
                if !studio.ids[i].isEmpty && !studio.sources.contains(where:{$0.id == studio.ids[i]}) {
                    Text("设备离线").tag(studio.ids[i])
                }
            }.labelsHidden().frame(maxWidth:.infinity)
            Picker("采集",selection:Binding(get:{studio.orientation[i].mode},set:{studio.chooseMode($0,for:i)})) {
                ForEach(LiveCaptureMode.allCases,id:\.self) { Text($0.rawValue).tag($0) }
            }
            .disabled(studio.lockedFormat).help("支持 4K 采集自动 GPU 超采至 1080p 4:4:4 节目输出")
            Picker("超采",selection:$studio.supersampleFilter) {
                ForEach(LiveSupersampleFilter.allCases,id:\.self) { Text($0.rawValue).tag($0) }
            }
            .disabled(studio.locked).help("4K 输入超采到 1080p 4:4:4 使用的 Metal 重采样核")
            HStack {
                Button(studio.assigned(i) ? "停止此机位" : "启动此机位") {
                    if studio.assigned(i) { studio.stop(i) } else { studio.start(i) }
                }.buttonStyle(StudioKey(active:!studio.assigned(i))).disabled(studio.ids[i].isEmpty)
                Button(studio.zoom == i ? "返回四宫格" : "放大监看") { studio.zoom = studio.zoom == i ? nil : i }
            }
            if !studio.running(i) && (studio.assigned(i) || studio.hasDouyinWindowOpen) {
                hint(studio.assigned(i) ? "设备离线时保留机位，重新接入后自动恢复。" : "输出中可直接选择新相机加入此机位。")
            }
            if studio.running(i) {
                let source = studio.received[i], view = studio.geometry[i]
                VStack(alignment:.leading,spacing:5) {
                    if let format = studio.hardware[i] {
                        hint("相机格式  \(format.pixelWidth) × \(format.pixelHeight)")
                    }
                    Text(verbatim: "实收  \(source.pixelWidth) × \(source.pixelHeight)  ·  \(studio.fps[i]) fps")
                        .monospacedDigit().foregroundColor(LinenTheme.sageText)
                    if max(source.pixelWidth, source.pixelHeight) > 1920 {
                        Text(verbatim: "超采输出  \(view.pixelWidth) × \(view.pixelHeight) 4:4:4 · \(studio.supersampleFilter.rawValue)")
                            .font(.system(size:10.5, design:.monospaced)).foregroundColor(LinenTheme.clayDeep)
                    } else if view != source {
                        hint("处理后  \(view.pixelWidth) × \(view.pixelHeight)")
                    }
                    if let target = studio.orientation[i].mode.target, source != target {
                        Text(verbatim: "未收到所选的 \(target.pixelWidth) × \(target.pixelHeight)，请检查相机模式或 USB 连接。")
                            .font(.system(size:11)).foregroundColor(LinenTheme.ochreText).fixedSize(horizontal:false,vertical:true)
                    }
                }
            } else if case .failed(let message) = studio.status[i] {
                hint(message)
                Button("摄像头权限设置") {
                    if let url = URL(string:"x-apple.systempreferences:com.apple.preference.security?Privacy_Camera") {
                        NSWorkspace.shared.open(url)
                    }
                }
            } else { hint(["Sony 开启 USB 串流模式","Pocket 4 连接 Mac 后选择摄像头模式","使用连续互通相机，可通过 USB 连接","可选择 Mac 内建摄像头"][i]) }
        }.disabled(studio.locked)
        separator()
        title("构图与监看")
        VStack(alignment:.leading,spacing:10) {
            Picker("旋转",selection:$studio.orientation[i].rotation) {
                ForEach(LiveVideoRotation.allCases,id:\.self) { Text($0.title).tag($0) }
            }
            Toggle("水平镜像",isOn:$studio.orientation[i].mirror)
            Toggle("提取竖帧中内嵌的横画面",isOn:$studio.orientation[i].extractLandscape)
            hint("横屏 16∶9 默认完整铺满。只有输入已带上下黑边时才开启提取。")
        }.disabled(studio.locked)
        Toggle("三分构图线",isOn:$studio.guides)
        Picker("辅助",selection:$studio.assist) {
            ForEach(LiveAssist.allCases,id:\.self) { Text($0.rawValue).tag($0) }
        }
        separator()
        Toggle("第四格改为独立相机",isOn:Binding(get:{studio.fourth},set:{ value in
            if !value { studio.stop(3); if i == 3 { studio.selected = 0 } }
            studio.zoom = nil
            studio.fourth = value
        })).disabled(studio.locked)
        HStack {
            Button("保存配置") { studio.preset(save:true) }
            Button("载入配置") { studio.preset(save:false) }.disabled(studio.isBusy || studio.locked)
        }
    }

    private func adjustment(_ label:String,_ value:Binding<Double>,_ range:ClosedRange<Double>,suffix:String = "") -> some View {
        HStack(spacing:6) {
            Text(label).frame(width:50,alignment:.leading)
            Slider(value:value,in:range).accessibilityLabel(label)
            Text(String(format:suffix.isEmpty ? "%.2f" : "%.0f",value.wrappedValue)+suffix)
                .font(.system(size:10,design:.monospaced)).frame(width:48,alignment:.trailing)
        }
    }

    @ViewBuilder private var colorPanel: some View {
        title("输入色彩空间","CAM 0\(i+1)")
        VStack(alignment:.leading,spacing:10) {
            Picker("输入",selection:$studio.grades[i].transfer) {
                ForEach(LiveTransfer.allCases,id:\.self) { Text($0.rawValue).tag($0) }
            }
            if studio.grades[i].transfer == .profile {
                Picker("曲线",selection:$studio.grades[i].input) {
                    ForEach(ColorSpaceProfile.allCases) { p in
                        Text(p == .rec709 ? "Rec.709 / S-Cinetone" : p.displayName).tag(p)
                    }
                }.labelsHidden()
            }
            hint("DaVinci Wide Gamut / Intermediate → Rec.709 γ 2.4。普通 USB 画面保持 Rec.709，仅在确认收到 Log 时切换。")
            HStack {
                Text(comparing ? "原片监看中" : "按住看原片").fontWeight(.medium).padding(.horizontal,10).frame(height:30)
                    .background(LinenTheme.sunken,in:RoundedRectangle(cornerRadius:7))
                    .gesture(DragGesture(minimumDistance:0).updating($comparing) { _,held,_ in held = true })
                Button("重置") { studio.grades[i] = LiveGrade() }
                Menu("匹配") {
                    ForEach(studio.active.filter { $0 != i },id:\.self) { id in
                        Button(studio.name(id)) { studio.match(i,to:id) }
                    }
                }.disabled(studio.active.count < 2)
            }
        }.disabled(studio.locked)
        if let info = studio.scopes[i], let a = info.wave, let b = info.vector {
            HStack(spacing:6) {
                Image(decorative:a,scale:1).resizable().frame(height:76)
                Image(decorative:b,scale:1).resizable().frame(width:76,height:76)
            }.background(LinenTheme.sunken,in:RoundedRectangle(cornerRadius:6))
            hint("亮度波形 0–100%                         矢量示波器")
        }
        separator()
        GradeControls(grade:$studio.grades[i],pick:{studio.pickLUT(i)}).disabled(studio.locked)
    }

    private var pictureInPictureShots: some View {
        VStack(alignment: .leading, spacing: 5) {
            title("画中画", studio.mix.desk.follow ? "AFV · 0.5 秒" : "手动混音")
            HStack(spacing: 4) {
                Text("键").frame(width: 24)
                Text("主画面").frame(maxWidth: .infinity)
                Text("小窗").frame(maxWidth: .infinity)
                Text(studio.mix.desk.follow ? "麦克风" : "声音").frame(width: 57)
            }.font(.system(size: 10)).foregroundColor(LinenTheme.ink2)
            ForEach(LivePiP.shots) { shot in
                let current = studio.scene.layout == .inset && studio.scene.primary == shot.primary && studio.scene.inset == shot.inset
                let ready = studio.running(shot.primary) && studio.running(shot.inset)
                Button {
                    studio.handle(.pictureInPicture(primary: shot.primary, inset: shot.inset))
                } label: {
                    HStack(spacing: 4) {
                        Text(shot.id).font(.system(size: 12, weight: .bold, design: .monospaced))
                            .foregroundColor(current ? LinenTheme.paperRim : LinenTheme.clayDeep)
                            .frame(width: 24, height: 22)
                            .background(current ? LinenTheme.clay : LinenTheme.claySoft, in: RoundedRectangle(cornerRadius: 5))
                        Text(studio.name(shot.primary)).frame(maxWidth: .infinity)
                        Text(studio.name(shot.inset)).frame(maxWidth: .infinity)
                        Text(studio.mix.desk.follow ? LiveMix.labels[shot.primary == 2 ? shot.inset : shot.primary] : "保持")
                            .font(.system(size: 10.5, weight: .medium, design: .monospaced)).frame(width: 57)
                    }.font(.system(size: 11)).lineLimit(1).minimumScaleFactor(0.78)
                        .padding(.vertical, 2).background(current ? LinenTheme.claySoft : LinenTheme.surfaceLo, in: RoundedRectangle(cornerRadius: 5))
                        .contentShape(Rectangle()).opacity(ready ? 1 : 0.48)
                }.buttonStyle(.plain).disabled(!ready)
                    .help("主画面 \(studio.name(shot.primary)) · 小窗 \(studio.name(shot.inset))")
            }
            hint(studio.mix.desk.follow ? "1 用 TX3/4，2 和 3 用 TX1/2。画面直切，声音交叉叠化 0.5 秒。" : "切画面保留当前混音。用 J、K、L 自由搭配麦克风。")
        }
    }

    @ViewBuilder private var outputPanel: some View {
        let output = studio.scene.geometry
        title("节目设置","\(output.pixelWidth) × \(output.pixelHeight) · 30p")
        hint("节目锁定 1080p 30.000fps（4K 机位自动 GPU 4:4:4 超采，竖屏裁满直接从 4K 原画取景）。")
        Picker("画幅",selection:$studio.scene.vertical) {
            Text("横屏 16∶9").tag(false)
            Text("竖屏 9∶16").tag(true)
        }.disabled(studio.lockedFormat)
        if studio.scene.layout == .inset {
            if let first = insetOptions.first {
                Picker("小窗",selection:Binding(get:{
                    insetOptions.contains(studio.scene.inset) ? studio.scene.inset : first
                },set:{ studio.setLayout(.inset, inset: $0) })) {
                    ForEach(insetOptions,id:\.self) { n in Text(studio.name(n)).tag(n) }
                }.disabled(studio.locked)
            } else { hint("再接入一个机位即可显示小窗。") }
        }
        pictureInPictureShots
        Toggle("竖屏节目居中裁满",isOn:$studio.scene.fillVertical).disabled(studio.locked)
        Toggle("本机监看省电 15fps（输出始终 30fps）",isOn:$studio.monitorHalfRate)
        if studio.programReady && studio.telemetry.programFPS > 0 {
            let t = studio.telemetry
            VStack(alignment:.leading,spacing:4) {
                HStack {
                    Text(String(format: "节目 %.1f fps", t.programFPS))
                    Spacer()
                    Text(String(format: "抖动 p99 %.1f ms · GPU %.1f ms", t.jitterP99MS, t.gpuFrameMS))
                }.font(.system(size:10,design:.monospaced)).foregroundColor(LinenTheme.sageText)
                if t.droppedTicks > 0 || t.direct4KPortraitActive {
                    HStack {
                        if t.direct4KPortraitActive {
                            Text("4K 竖屏直裁超采已激活").foregroundColor(LinenTheme.clayDeep)
                        }
                        Spacer()
                        if t.droppedTicks > 0 {
                            Text("跳过 \(t.droppedTicks) 帧").foregroundColor(LinenTheme.ochreText)
                        }
                    }.font(.system(size:10,design:.monospaced))
                }
            }
            .padding(8)
            .background(LinenTheme.surfaceLo, in: RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(LinenTheme.hair))
        }
        separator()
        title("纯净窗口","\(studio.outputs.count) 已开")
        ForEach([4]+Array(studio.slots)+[5],id:\.self) { id in
            Toggle("DIT · "+LiveStudio.labels[id],isOn:Binding(get:{studio.outputs.contains(id)},set:{ _ in studio.toggleWindow(id) }))
                .disabled(studio.locked || (!studio.outputs.contains(id) && !(id >= 4 ? studio.programReady : studio.running(id))))
        }
        Button("打开所有机位和节目窗口") { studio.allWindows() }.disabled(studio.locked || !studio.programReady)
        hint("纯净窗口按 1:1 物理像素（1920×1080 / 1080×1920）开窗。抖音直播伴侣选窗口采集并选麦克风「DIT 的声音采集」。")
        separator()
        title("抖音开播就绪检查", studio.programReady && studio.hasDouyinWindowOpen && studio.hasVirtualAudioRoute ? "已就绪" : "待完成")
        VStack(alignment:.leading,spacing:5) {
            readinessRow("节目 1080p30 就绪", ok: studio.programReady, detail: studio.programReady ? "\(output.pixelWidth)×\(output.pixelHeight)" : "先启动机位")
            readinessRow("纯净输出窗口 (1:1)", ok: studio.hasDouyinWindowOpen, detail: studio.outputs.contains(5) ? "竖屏窗已开" : (studio.outputs.contains(4) ? "横屏窗已开" : "未打开"))
            readinessRow("DIT 的声音采集", ok: studio.hasVirtualAudioRoute && studio.mixing, detail: studio.hasDITAudioDestination ? (studio.mixing ? "已直推" : "已就绪·未开混音") : (studio.hasVirtualAudioRoute ? (studio.mixing ? "已走备选桥接" : "未点启动混音") : "需安装或选择"))
            readinessRow("防休眠 / 防 App Nap", ok: studio.sleepProtected, detail: studio.sleepProtected ? "已保护" : "开播自动启用")
        }
        .padding(9)
        .background(LinenTheme.surfaceLo, in: RoundedRectangle(cornerRadius: 9))
        .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(LinenTheme.hair))
        HStack(spacing: 6) {
            Button("一键打开抖音竖屏输出") { studio.prepareDouyinPortrait() }
                .disabled(studio.locked || !studio.programReady)
            if !studio.isDITAudioDriverLoaded {
                Button(studio.driverBusy ? "安装中…" : "装声音采集") { studio.installDITAudioDriver() }
                    .disabled(studio.driverBusy || studio.locked || studio.mixing)
            }
        }
        separator()
        title("录制节目",studio.mixing ? "画面 + 声音" : "仅画面")
        HStack {
            Button(studio.recording ? "结束录制" : "开始录制") {
                if studio.recording { studio.stopRecord() } else { studio.startRecord() }
            }.disabled(studio.finishing || (!studio.programReady && !studio.recording) || studio.locked)
                .buttonStyle(StudioKey(active:studio.recording))
            if let file = studio.movie { Button("显示文件") { NSWorkspace.shared.activateFileViewerSelecting([file]) } }
        }
        hint("\(output.pixelWidth) × \(output.pixelHeight) · H.264 MOV · 影片 / DIT-Live")
    }

    private var framingGridOverlay: some View {
        GeometryReader { geo in
            let w = geo.size.width
            let h = geo.size.height
            Path { p in
                p.move(to: CGPoint(x: w / 3.0, y: 0))
                p.addLine(to: CGPoint(x: w / 3.0, y: h))
                p.move(to: CGPoint(x: 2.0 * w / 3.0, y: 0))
                p.addLine(to: CGPoint(x: 2.0 * w / 3.0, y: h))

                p.move(to: CGPoint(x: 0, y: h / 3.0))
                p.addLine(to: CGPoint(x: w, y: h / 3.0))
                p.move(to: CGPoint(x: 0, y: 2.0 * h / 3.0))
                p.addLine(to: CGPoint(x: w, y: 2.0 * h / 3.0))

                // Subtle center crosshair
                p.move(to: CGPoint(x: w / 2.0 - 12, y: h / 2.0))
                p.addLine(to: CGPoint(x: w / 2.0 + 12, y: h / 2.0))
                p.move(to: CGPoint(x: w / 2.0, y: h / 2.0 - 12))
                p.addLine(to: CGPoint(x: w / 2.0, y: h / 2.0 + 12))
            }
            .stroke(LinenTheme.paperRim.opacity(0.65), lineWidth: 1)
        }
    }

}

private extension LiveVideoRotation {
    var title: String {
        switch self {
        case .automatic: return "自动"
        case .clockwise: return "右转 90°"
        case .counterclockwise: return "左转 90°"
        case .upsideDown: return "旋转 180°"
        }
    }
}

private struct LiveCameraLayerView: NSViewRepresentable {
    let videoLayer: CALayer

    func makeNSView(context: Context) -> LiveCameraLayerHost {
        let view = LiveCameraLayerHost(frame: .zero)
        view.wantsLayer = true
        return view
    }

    func updateNSView(_ view: LiveCameraLayerHost, context: Context) {
        view.attach(videoLayer)
    }

    static func dismantleNSView(_ view: LiveCameraLayerHost, coordinator: ()) {
        view.attach(nil)
    }
}

private final class LiveCameraLayerHost: NSView {
    private var videoLayer: CALayer?

    func attach(_ incoming: CALayer?) {
        if incoming !== videoLayer {
            if videoLayer?.superlayer === layer { videoLayer?.removeFromSuperlayer() }
            videoLayer = incoming
        }
        syncLayer()
    }

    private func syncLayer() {
        if !wantsLayer { wantsLayer = true }
        guard let incoming = videoLayer, let root = layer else { return }
        if incoming.superlayer !== root {
            incoming.removeFromSuperlayer()
            incoming.contentsGravity = .resizeAspect
            root.addSublayer(incoming)
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        incoming.isHidden = false
        incoming.frame = bounds
        let scale = window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2.0
        incoming.contentsScale = scale
        CATransaction.commit()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        syncLayer()
    }

    override func layout() {
        super.layout()
        syncLayer()
    }
}
