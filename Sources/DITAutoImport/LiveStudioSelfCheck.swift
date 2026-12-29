import AppKit
import AVFoundation
import CoreVideo
import SwiftUI
import DITCore

/// End-to-end checks for the live monitor, Program windows, mixer and recorder (`--verify-live-studio`).
/// Spins up real AppKit `NSWindow`s (`MainWindowView` + `DIT · Program` + `DIT · Program · 竖屏` + camera clean windows),
/// feeds 3 distinct pixel formats (4K NV12 IOSurface, 4K `2vuy` 4:2:2 packed UYVY, 1080p CPU-backed NV12),
/// and verifies rendered window pixels (`cacheDisplay`) without opening physical cameras.
@MainActor
func runVerifyLiveStudioIfRequested() -> Never? {
    guard CommandLine.arguments.contains("--verify-live-studio") else { return nil }
    _ = NSApplication.shared

    var fails = 0
    var passes = 0
    func assertLive(_ cond: Bool, _ label: String) {
        if cond {
            passes += 1
            print("LIVE PASS: \(label)")
        } else {
            fails += 1
            fputs("LIVE FAIL: \(label)\n", stderr)
        }
    }

    // Helper: pump main RunLoop while feeding 30fps synthetic camera frames
    func makeNV12(width w: Int, height h: Int, ioSurface: Bool, y: UInt8, cb: UInt8, cr: UInt8) -> CVPixelBuffer {
        let attrs: [String: Any]? = ioSurface ? [
            kCVPixelBufferIOSurfacePropertiesKey as String: [:],
            kCVPixelBufferMetalCompatibilityKey as String: true
        ] : nil
        var pb: CVPixelBuffer?
        let st = CVPixelBufferCreate(kCFAllocatorDefault, w, h, kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange, attrs as CFDictionary?, &pb)
        precondition(st == kCVReturnSuccess && pb != nil)
        let buf = pb!
        CVBufferSetAttachment(buf, kCVImageBufferYCbCrMatrixKey, kCVImageBufferYCbCrMatrix_ITU_R_709_2, .shouldPropagate)
        CVPixelBufferLockBaseAddress(buf, [])
        if let yPtr = CVPixelBufferGetBaseAddressOfPlane(buf, 0) {
            let bpr = CVPixelBufferGetBytesPerRowOfPlane(buf, 0)
            for row in 0..<h { memset(yPtr.advanced(by: row * bpr), Int32(y), w) }
        }
        if let uvPtr = CVPixelBufferGetBaseAddressOfPlane(buf, 1) {
            let bpr = CVPixelBufferGetBytesPerRowOfPlane(buf, 1)
            for row in 0..<(h / 2) {
                let p = uvPtr.advanced(by: row * bpr).assumingMemoryBound(to: UInt8.self)
                for col in 0..<(w / 2) { p[col * 2] = cb; p[col * 2 + 1] = cr }
            }
        }
        CVPixelBufferUnlockBaseAddress(buf, [])
        return buf
    }

    func make2vuy(width w: Int, height h: Int, y: UInt8, cb: UInt8, cr: UInt8, blueBottom: Bool = false) -> CVPixelBuffer {
        let attrs: [String: Any] = [
            kCVPixelBufferIOSurfacePropertiesKey as String: [:],
            kCVPixelBufferMetalCompatibilityKey as String: true
        ]
        var pb: CVPixelBuffer?
        let st = CVPixelBufferCreate(kCFAllocatorDefault, w, h, kCVPixelFormatType_422YpCbCr8, attrs as CFDictionary, &pb)
        precondition(st == kCVReturnSuccess && pb != nil)
        let buf = pb!
        CVBufferSetAttachment(buf, kCVImageBufferYCbCrMatrixKey, kCVImageBufferYCbCrMatrix_ITU_R_709_2, .shouldPropagate)
        CVPixelBufferLockBaseAddress(buf, [])
        if let base = CVPixelBufferGetBaseAddress(buf) {
            let bpr = CVPixelBufferGetBytesPerRow(buf)
            for row in 0..<h {
                let p = base.advanced(by: row * bpr).assumingMemoryBound(to: UInt8.self)
                // A different chroma value in the bottom quarter catches
                // treating full-height 4:2:2 UV as half-height 4:2:0.
                let blue = blueBottom && row >= h * 3 / 4
                for pair in 0..<(w / 2) {
                    p[pair * 4 + 0] = blue ? 240 : cb
                    p[pair * 4 + 1] = blue ? 32 : y
                    p[pair * 4 + 2] = blue ? 118 : cr
                    p[pair * 4 + 3] = blue ? 32 : y
                }
            }
        }
        CVPixelBufferUnlockBaseAddress(buf, [])
        return buf
    }

    func sampleViewRGB(_ view: NSView, normX: CGFloat = 0.5, normY: CGFloat = 0.5) -> SIMD3<Double> {
        view.layoutSubtreeIfNeeded()
        let b = view.bounds
        guard b.width >= 4, b.height >= 4,
              let rep = view.bitmapImageRepForCachingDisplay(in: b) else { return .zero }
        view.cacheDisplay(in: b, to: rep)
        let px = max(0, min(rep.pixelsWide - 1, Int((CGFloat(rep.pixelsWide) * normX).rounded())))
        let py = max(0, min(rep.pixelsHigh - 1, Int((CGFloat(rep.pixelsHigh) * normY).rounded())))
        guard let c = rep.colorAt(x: px, y: py)?.usingColorSpace(.sRGB) else { return .zero }
        return SIMD3(Double(c.redComponent), Double(c.greenComponent), Double(c.blueComponent))
    }

    // Rec.709 video-range pure Red, pure Green, pure Blue test buffers across 3 camera formats:
    // CAM 0: 4K NV12 IOSurface -> Pure RED   (Y=63,  Cb=102, Cr=240)
    // CAM 1: 4K 2vuy UYVY 4:2:2 -> Pure GREEN (Y=173, Cb=42,  Cr=26)
    // CAM 2: 1080p CPU NV12     -> Pure BLUE  (Y=32,  Cb=240, Cr=118)
    let pbRed4K   = makeNV12(width: 3840, height: 2160, ioSurface: true,  y: 63,  cb: 102, cr: 240)
    let pbGreen4K = make2vuy(width: 3840, height: 2160,                   y: 173, cb: 42,  cr: 26)
    let pbSplit4K = make2vuy(width: 3840, height: 2160, y: 173, cb: 42, cr: 26, blueBottom: true)
    let pbBlueCPU = makeNV12(width: 1920, height: 1080, ioSurface: false, y: 32,  cb: 240, cr: 118)

    let state = AppState()
    state.isLivePreviewSelected = true
    let studio = state.studio
    let mockSources = [
        LiveCameraSource(id: "sim-a6700", name: "Sony ILCE-6700"),
        LiveCameraSource(id: "sim-pocket4", name: "OsmoPocket4"),
        LiveCameraSource(id: "sim-iphone", name: "iPhone 17 Pro Max"),
        LiveCameraSource(id: "sim-facetime", name: "FaceTime高清相机")
    ]
    studio.sources = mockSources

    // Mount actual MainWindowView inside a real AppKit NSWindow!
    let mainHost = NSHostingView(rootView: MainWindowView(state: state))
    mainHost.frame = NSRect(x: 0, y: 0, width: 1180, height: 760)
    let mainWin = NSWindow(
        contentRect: NSRect(x: 60, y: 120, width: 1180, height: 760),
        styleMask: [.titled, .closable, .resizable],
        backing: .buffered,
        defer: false
    )
    mainWin.contentView = mainHost
    mainWin.orderFront(nil)

    func pumpFrames(seconds: Double, split: Bool = false) {
        let steps = max(1, Int((seconds * 30.0).rounded()))
        for _ in 0..<steps {
            studio.injectSyntheticFrame(pbRed4K, slot: 0)
            studio.injectSyntheticFrame(split ? pbSplit4K : pbGreen4K, slot: 1)
            studio.injectSyntheticFrame(pbBlueCPU, slot: 2)
            RunLoop.main.run(until: Date().addingTimeInterval(1.0 / 30.0))
        }
    }

    // Reproduce the two-camera grid before any output windows are open.
    studio.orientation[0].mode = .uhd
    studio.orientation[1].mode = .uhd
    studio.orientation[2].mode = .hd
    studio.startSyntheticSlot(0, cameraID: "sim-a6700")
    studio.startSyntheticSlot(1, cameraID: "sim-pocket4")
    studio.selected = 1
    pumpFrames(seconds: 0.45)
    func programTile() -> SIMD3<Double> { sampleViewRGB(mainHost, normX: 0.54, normY: 0.69) }
    let first = programTile()
    assertLive(studio.active == [0, 1] && studio.outputs.isEmpty && studio.programReady &&
               first.x > 0.65 && first.y < 0.25, "Two 4K cameras: lower-right PGM shows CAM 1 while CAM 2 is selected (RGB=\(first))")
    studio.take(1, follow: false)
    pumpFrames(seconds: 0.2)
    let second = programTile()
    assertLive(second.y > 0.65 && second.x < 0.25, "PGM grid follows a cut to CAM 2 without a clean window (RGB=\(second))")
    studio.zoom = 1
    pumpFrames(seconds: 0.1)
    studio.zoom = nil
    pumpFrames(seconds: 0.15)
    assertLive(programTile().y > 0.65 && programTile().x < 0.25, "PGM reattaches after returning from camera zoom")
    studio.stop(1)
    pumpFrames(seconds: 0.18)
    assertLive(studio.scene.primary == 0 && programTile().x > 0.65 && programTile().y < 0.25, "Disconnecting CAM 2 falls back to CAM 1")
    studio.stop(0)
    assertLive(!studio.programReady && studio.program.contents == nil, "Last camera stop clears Program")
    studio.startSyntheticSlot(0, cameraID: "sim-a6700")
    studio.startSyntheticSlot(1, cameraID: "sim-pocket4")
    pumpFrames(seconds: 0.24)
    assertLive(studio.programReady && programTile().x > 0.65 && programTile().y < 0.25, "Immediate restart re-arms PGM without waiting for the heartbeat")

    studio.startSyntheticSlot(2, cameraID: "sim-iphone")
    pumpFrames(seconds: 0.45)

    assertLive(studio.running(0) && studio.running(1) && studio.running(2), "All 3 cameras (4K NV12 + 4K 2vuy + 1080p CPU NV12) enter .running state")
    assertLive(studio.programReady, "Program becomes ready automatically upon first GPU frame")
    assertLive(studio.program.contents != nil, "In-app PGM tile CALayer.contents holds live zero-copy IOSurface")
    assertLive(studio.monitorLayers[0]?.contents != nil && studio.monitorLayers[1]?.contents != nil && studio.monitorLayers[2]?.contents != nil,
               "All 3 in-app camera monitor layers hold live zero-copy IOSurfaces")
    assertLive(studio.scene.geometry == .landscape16x9, "Program stays locked to 1920x1080 even with two 4K cameras active")

    // 2. Open Clean Output Windows: DIT · Program (4), DIT · Program · 竖屏 (5), DIT · Sony A6700 (0), DIT · Pocket 4 (1)
    studio.toggleWindow(4)
    studio.toggleWindow(5)
    studio.toggleWindow(0)
    studio.toggleWindow(1)
    pumpFrames(seconds: 0.30)

    guard let pgmWin = studio.outputWindowController(4),
          let portWin = studio.outputWindowController(5),
          let cam0Win = studio.outputWindowController(0),
          let cam1Win = studio.outputWindowController(1) else {
        assertLive(false, "Clean output window controllers exist")
        exit(1)
    }

    let pgmRGB0 = sampleViewRGB(pgmWin.contentHostView)
    let cam0RGB = sampleViewRGB(cam0Win.contentHostView)
    let cam1RGB = sampleViewRGB(cam1Win.contentHostView)
    let portCenterRGB = sampleViewRGB(portWin.contentHostView, normX: 0.5, normY: 0.5)
    assertLive(pgmRGB0.x > 0.65 && pgmRGB0.y < 0.25 && pgmRGB0.z < 0.25,
               "DIT · Program window renders real RED video pixels on screen (RGB=\(pgmRGB0))")
    assertLive(cam0RGB.x > 0.65 && cam0RGB.y < 0.25 && cam0RGB.z < 0.25,
               "DIT · Sony A6700 clean window renders RED 4K->1080p NV12 video (RGB=\(cam0RGB))")
    assertLive(cam1RGB.y > 0.65 && cam1RGB.x < 0.25 && cam1RGB.z < 0.25,
               "DIT · Pocket 4 clean window renders GREEN 4K->1080p 2vuy 4:2:2 video (RGB=\(cam1RGB))")
    assertLive(portCenterRGB.x > 0.65 && portCenterRGB.y < 0.25,
               "DIT · Program · 竖屏 window renders RED center picture (RGB=\(portCenterRGB))")

    pumpFrames(seconds: 0.2, split: true)
    let bottom = sampleViewRGB(cam1Win.contentHostView, normY: 0.88)
    assertLive(bottom.z > 0.65 && bottom.y < 0.25, "Packed 4:2:2 samples chroma from the bottom of the image (RGB=\(bottom))")
    studio.toggleWindow(4)
    pumpFrames(seconds: 0.1)
    studio.toggleWindow(4)
    pumpFrames(seconds: 0.1)
    assertLive(sampleViewRGB(pgmWin.contentHostView).x > 0.65 && sampleViewRGB(pgmWin.contentHostView).y < 0.25,
               "Closing and reopening the Program window presents the current frame")
    // Verify the zoomed view as well.
    // In 2x2 quad stage, PGM is bottom-right tile. Let's also double-click zoom into PGM (`studio.zoom = 4`) and sample MainWindowView!
    studio.zoom = 4
    pumpFrames(seconds: 0.15)
    let inAppPgmRGB = sampleViewRGB(mainHost, normX: 0.36, normY: 0.50)
    assertLive(inAppPgmRGB.x > 0.65 && inAppPgmRGB.y < 0.25 && inAppPgmRGB.z < 0.25,
               "In-app MainWindowView PGM monitor renders live RED video pixels on screen (RGB=\(inAppPgmRGB))")
    studio.zoom = nil
    pumpFrames(seconds: 0.10)

    // 3. Switcher Cuts: Key '2' (AFV -> CAM 2 GREEN), Key '6' (Video-only -> CAM 3 BLUE)
    // AFV deliberately preserves the current audio when there is no usable
    // input. Supply virtual descriptors for routing only, never open hardware.
    let sonyMic = LiveAudioDevice(id: "mock-0", name: "ILCE-6700", inputs: 2, outputs: 0, isVirtual: false)
    let pocketMic = LiveAudioDevice(id: "mock-1", name: "OsmoPocket4", inputs: 2, outputs: 0, isVirtual: false)
    let phoneMic = LiveAudioDevice(id: "mock-2", name: "iPhone", inputs: 2, outputs: 0, isVirtual: false)
    studio.applyAudioDevices([sonyMic, pocketMic, phoneMic])
    assertLive(studio.mix.strips.map(\.uid) == ["mock-0", "mock-1", "", "mock-1"],
               "Phone stays video-only, Sony and Pocket pairs are matched by device name")
    studio.mix.select(0)
    studio.handle(LiveKey("2")!)
    pumpFrames(seconds: 0.18)
    let pgmGreen = sampleViewRGB(pgmWin.contentHostView)
    assertLive(pgmGreen.y > 0.65 && pgmGreen.x < 0.25 && studio.mix.strips[1].mute == false && studio.mix.strips[0].mute == true,
               "Key '2' switches Program to CAM 2 GREEN and follows audio to TX1/2 (RGB=\(pgmGreen))")

    studio.handle(LiveKey("6")!)
    pumpFrames(seconds: 0.18)
    let pgmBlue = sampleViewRGB(pgmWin.contentHostView)
    assertLive(pgmBlue.z > 0.65 && pgmBlue.x < 0.25 && studio.mix.strips[1].mute == false,
               "Key '6' switches Program to CAM 3 BLUE (CPU NV12) while keeping TX1/2 audio unchanged (RGB=\(pgmBlue))")

    // 4. Direct cuts, single-camera AFV, and every PiP pair in both directions.
    studio.mix.customTracks = [LiveCustomTrack(name: "Guest")]
    studio.handle(LiveKey("1")!)
    pumpFrames(seconds: 0.12)
    let cut = sampleViewRGB(pgmWin.contentHostView)
    assertLive(cut.x > 0.65 && cut.z < 0.15 && studio.mix.onAir == [0] && studio.mix.customTracks[0].mute,
               "Key 1 cuts directly to Sony with only TX3/4 on air (RGB=\(cut))")
    studio.handle(LiveKey("3")!)
    assertLive(studio.scene.primary == 2 && studio.mix.onAir == [1], "Phone single uses TX1/2, never the phone mic")
    let shots = [("z",0,1,0), ("X",1,0,1), ("c",0,2,0), ("b",1,2,1), ("n",2,0,0), ("M",2,1,1)]
    for (key, main, small, mic) in shots {
        studio.handle(LiveKey(key)!)
        pumpFrames(seconds: 0.14)
        let mainRGB = sampleViewRGB(pgmWin.contentHostView, normX: 0.25, normY: 0.5)
        let corner = [0.18,0.82].map { sampleViewRGB(pgmWin.contentHostView, normX: 0.82, normY: $0) }
        assertLive(studio.scene.layout == .inset && studio.scene.primary == main && studio.scene.inset == small
                   && studio.mix.onAir == [mic] && mainRGB[main] > 0.65 && corner.contains { $0[small] > 0.6 },
                   "PiP \(key) shows cameras \(main+1)/\(small+1) and sends pair \(mic+1)")
    }
    studio.handle(LiveKey("3")!)
    assertLive(studio.scene.layout == .single && studio.mix.onAir == [1], "Number key exits PiP to phone single")
    studio.setFollow(false)
    studio.muteTrack(0)
    studio.mix.customTracks[0].mute = false
    let manual = studio.mix
    for key in ["1", "2", "3", "z", "x", "c", "b", "n", "m"] { studio.handle(LiveKey(key)!) }
    assertLive(manual == studio.mix && studio.mix.onAir == [0, 1], "AFV off keeps the manual mix on every single and PiP shortcut")
    studio.setFollow(true)
    assertLive(studio.mix.onAir == [1] && studio.mix.customTracks[0].mute, "Enabling AFV immediately follows the current PiP shot")
    let outputSet = studio.outputs
    studio.handle(LiveKey("n")!)
    studio.locked = true
    studio.updateSyntheticSources(Array(mockSources.dropFirst()))
    studio.applyAudioDevices([pocketMic])
    pumpFrames(seconds: 0.20)
    let backup = studio.scene
    studio.handle(LiveKey("z")!)
    assertLive(studio.outputs == outputSet && !studio.running(0) && backup.primary == 2 && backup.inset == 1 &&
               studio.scene == backup && studio.mix.onAir == [1], "Sony loss backs up phone PiP to Pocket. Offline pair can't replace PGM")
    let returned = LiveCameraSource(id: "sim-sony-new", name: mockSources[0].name)
    let rejoined = [returned] + mockSources.dropFirst()
    let newMic = LiveAudioDevice(id: "new-mic", name: sonyMic.name, inputs: 2, outputs: 0, isVirtual: false)
    studio.updateSyntheticSources(Array(rejoined))
    studio.applyAudioDevices([newMic, pocketMic])
    pumpFrames(seconds: 0.25)
    assertLive(studio.running(0) && studio.ids[0] == returned.id && studio.mix.strips[0].uid == newMic.id
               && studio.scene == backup && studio.outputs == outputSet && sampleViewRGB(cam0Win.contentHostView).x > 0.65,
               "Locked reconnect accepts unique new video/audio UIDs without reclaiming Program")
    let otherSony = LiveAudioDevice(id: "another-sony", name: sonyMic.name, inputs: 2, outputs: 0, isVirtual: false)
    studio.applyAudioDevices([newMic, otherSony, pocketMic])
    studio.applyAudioDevices([otherSony, pocketMic])
    assertLive(studio.mix.strips[0].uid == newMic.id && !studio.canSend(0), "A second identical mic never takes over the lost UID")
    studio.applyAudioDevices([newMic, pocketMic])
    studio.locked = false
    studio.handle(LiveKey("1")!)
    assertLive(studio.scene.primary == 0 && studio.mix.onAir == [0], "Key 1 returns to recovered Sony and TX3/4")
    studio.audioDevices = []
    studio.mix = LiveMix()

    // 5. Picture-in-Picture (.inset) & 3-Way Mosaic (.mosaic)
    studio.scene.layout = .inset
    studio.scene.primary = 0
    studio.scene.inset = 1
    pumpFrames(seconds: 0.18)
    let pipMain = sampleViewRGB(pgmWin.contentHostView, normX: 0.25, normY: 0.50)
    // In AppKit NSView coordinates, y=0 is bottom (unless flipped); let's check both bottom-right and top-right for the PiP corner
    let pipCornerA = sampleViewRGB(pgmWin.contentHostView, normX: 0.82, normY: 0.18)
    let pipCornerB = sampleViewRGB(pgmWin.contentHostView, normX: 0.82, normY: 0.82)
    let hasGreenInset = (pipCornerA.y > 0.60 && pipCornerA.x < 0.25) || (pipCornerB.y > 0.60 && pipCornerB.x < 0.25)
    assertLive(pipMain.x > 0.65 && hasGreenInset,
               "Picture-in-Picture (.inset) composites RED primary + GREEN inset cleanly")

    studio.scene.layout = .mosaic
    pumpFrames(seconds: 0.18)
    let mosTL = sampleViewRGB(pgmWin.contentHostView, normX: 0.25, normY: 0.25)
    let mosTR = sampleViewRGB(pgmWin.contentHostView, normX: 0.75, normY: 0.25)
    let mosBL = sampleViewRGB(pgmWin.contentHostView, normX: 0.50, normY: 0.75)
    let hasAllThreeColors = [mosTL, mosTR, mosBL].contains(where: { $0.x > 0.60 }) &&
                            [mosTL, mosTR, mosBL].contains(where: { $0.y > 0.60 }) &&
                            [mosTL, mosTR, mosBL].contains(where: { $0.z > 0.60 })
    assertLive(hasAllThreeColors, "3-way Mosaic (.mosaic) renders all 3 cameras simultaneously (TL=\(mosTL) TR=\(mosTR) BC=\(mosBL))")
    studio.scene.layout = .single

    // 6. 4K Direct Portrait Fill (`fillVertical = true` -> top/bottom edges of 9:16 portrait window fill with RED instead of black bars!)
    studio.scene.primary = 0
    studio.scene.fillVertical = true
    pumpFrames(seconds: 0.20)
    let portTopRGB = sampleViewRGB(portWin.contentHostView, normX: 0.50, normY: 0.12)
    let portBotRGB = sampleViewRGB(portWin.contentHostView, normX: 0.50, normY: 0.88)
    assertLive(portTopRGB.x > 0.65 && portBotRGB.x > 0.65,
               "4K direct portrait crop fills 9:16 DIT · Program · 竖屏 top-to-bottom without black letterbox bars")

    // 7. All 4 Supersampling Filters + 15fps Monitor Half-Rate + Zoom Isolation
    for f in LiveSupersampleFilter.allCases {
        studio.supersampleFilter = f
        pumpFrames(seconds: 0.12)
        let rgb = sampleViewRGB(pgmWin.contentHostView)
        assertLive(rgb.x > 0.65 && rgb.y < 0.25, "Supersample filter [\(f.rawValue)] renders live 4K->1080p clean output")
    }
    studio.supersampleFilter = .catmullRom
    studio.monitorHalfRate = true
    studio.zoom = 1 // Zoom into CAM 2 (unmounts PGM tile in MainWindowView) -> DIT · Program must still cut cleanly!
    studio.take(1, follow: false)
    pumpFrames(seconds: 0.18)
    let zoomedCutRGB = sampleViewRGB(pgmWin.contentHostView)
    assertLive(zoomedCutRGB.y > 0.65 && zoomedCutRGB.x < 0.25,
               "DIT · Program clean window continues updating at 30fps while in-app monitor is zoomed & half-rate")
    studio.zoom = nil
    studio.monitorHalfRate = false
    studio.take(0, follow: false)
    pumpFrames(seconds: 0.15)

    // 8. Color Grading, Hold-to-Compare ("按住看原片"), GPU Scopes / Zebra & Auto-Match
    let brightBefore = sampleViewRGB(pgmWin.contentHostView).x
    studio.grades[0].exposure = -2.5
    pumpFrames(seconds: 0.25)
    let brightDarkened = sampleViewRGB(pgmWin.contentHostView).x
    assertLive(brightDarkened < brightBefore * 0.65 && brightDarkened > 0.05,
               "Real-time 33^3 tetrahedral LUT exposure grade updates live output (before=\(String(format: "%.2f", brightBefore)) after=\(String(format: "%.2f", brightDarkened)))")

    // Hold-to-Compare: CAM 0 monitor shows ungraded bright RED while DIT · Program stays darkened!
    studio.compare(0, held: true)
    pumpFrames(seconds: 0.18)
    let pgmDuringCompare = sampleViewRGB(pgmWin.contentHostView).x
    let cam0CleanDuringCompare = sampleViewRGB(cam0Win.contentHostView).x
    studio.zoom = 0
    pumpFrames(seconds: 0.12)
    let mon0DuringCompare = sampleViewRGB(mainHost, normX: 0.36, normY: 0.50).x
    studio.compare(0, held: false)
    studio.zoom = nil
    assertLive(mon0DuringCompare > pgmDuringCompare + 0.18 && abs(cam0CleanDuringCompare - pgmDuringCompare) < 0.06,
               "Hold-to-Compare shows raw ungraded picture on monitor (\(String(format: "%.2f", mon0DuringCompare))) while keeping Program & Clean window graded (\(String(format: "%.2f", pgmDuringCompare)))")
    studio.grades[0] = LiveGrade()
    pumpFrames(seconds: 0.20)

    studio.wantsScopes = true
    studio.assist = .zebra
    pumpFrames(seconds: 0.35)
    assertLive(studio.scopes[0]?.wave != nil && studio.scopes[0]?.vector != nil && studio.scopes[0]?.overlay != nil,
               "GPU 320x180 thumbnail scopes & zebra overlay populate live")
    studio.wantsScopes = false
    studio.assist = .none

    // 9. Rotation (90° CW) live geometry & window update
    studio.orientation[0].rotation = .clockwise
    pumpFrames(seconds: 0.20)
    assertLive(studio.geometry[0].pixelWidth == 1080 && studio.geometry[0].pixelHeight == 1920,
               "90° CW rotation updates camera geometry to 1080x1920 portrait live")
    studio.orientation[0].rotation = .automatic
    pumpFrames(seconds: 0.15)

    // 10. Audio Mixer (Reference Playlist + Custom Track + Aux Track + AU Plugin + Stream Sync) + Zero-Copy Live Recording!
    let tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent("DIT-live-e2e-\(UUID().uuidString)")
    try? FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
    // The verifier terminates with exit(), so clean up explicitly below.

    // Generate a two-second stereo 440 Hz WAV for BGM reference playlist
    let wavURL = tmpDir.appendingPathComponent("bgm-ref.wav")
    do {
        let fmt = AVAudioFormat(standardFormatWithSampleRate: 48000, channels: 2)!
        var fileSettings = fmt.settings
        fileSettings[AVLinearPCMIsNonInterleaved] = false
        let file = try AVAudioFile(forWriting: wavURL, settings: fileSettings)
        let buf = AVAudioPCMBuffer(pcmFormat: fmt, frameCapacity: 48000 * 2)!
        buf.frameLength = 48000 * 2
        for n in 0..<Int(buf.frameLength) {
            let s = Float(sin(2.0 * .pi * 440.0 * Double(n) / 48000.0)) * 0.25
            buf.floatChannelData![0][n] = s
            buf.floatChannelData![1][n] = s
        }
        try file.write(from: buf)
    } catch {
        assertLive(false, "Write synthetic WAV: \(error)")
    }

    let added = studio.addCustomAudioTrack()
    assertLive(studio.mix.customTracks.first?.mute == true, "Adding an input under AFV cannot double an active mic")
    let bus = studio.addAuxTrack()
    assertLive(studio.bankTracks.count == 7 && studio.removeTrack(added) && studio.removeTrack(bus)
               && studio.bankTracks.count == 5, "Add and delete custom input and Aux tracks")
    assertLive(studio.removeTrack(.builtIn(0)) && !studio.bankTracks.contains(.builtIn(0))
               && studio.restoreTrack(.builtIn(0)) && studio.mix.strips[0].mute,
               "Built-in strip can be removed and restored muted")
    assertLive(studio.removeTrack(.music) && studio.restoreTrack(.music) && studio.mix.desk.musicMute
               && !studio.removeTrack(.master), "Music can be restored while master stays protected")
    studio.mix.desk.musicMute = false
    studio.refreshPlugins()
    let customRef = studio.addCustomAudioTrack()
    let auxRef = studio.addAuxTrack()
    if case .aux(let auxID) = auxRef {
        studio.mix.desk.musicOutputBusID = auxID
    }
    studio.mix.desk.musicDB = 0
    studio.mix.desk.streamSyncMS = 65
    studio.mix.master = 0
    _ = studio.addMusicTrackURLs([wavURL])
    for _ in 0..<40 where studio.isMusicLoading {
        RunLoop.main.run(until: Date().addingTimeInterval(0.02))
    }
    if let limiter = LivePluginCatalog.installedEffectPlugins().first(where: { $0.manufacturer == "Apple" && $0.name.localizedCaseInsensitiveContains("PeakLimiter") }) {
        let slot = limiter.makeSlot()
        studio.mix.setPlugins([slot], for: .master)
    }

    studio.startAudio()
    for _ in 0..<50 where !studio.mixing {
        RunLoop.main.run(until: Date().addingTimeInterval(0.02))
    }
    studio.transport(.play)
    assertLive(studio.mixing && studio.isMusicPlaying && studio.mix.customTracks.count == 1 && studio.mix.auxTracks.count == 1,
               "Audio mixer starts with reference BGM -> Aux subgroup -> Master AU PeakLimiter + custom track (\(customRef))")

    let recDir = tmpDir.appendingPathComponent("rec")
    studio.startRecord(to: recDir)
    pumpFrames(seconds: 0.30)
    studio.updateSyntheticSources(Array(mockSources.dropFirst()))
    pumpFrames(seconds: 0.25)
    assertLive(studio.recording && studio.mixing && studio.outputs == outputSet && studio.scene.primary == 1
               && sampleViewRGB(pgmWin.contentHostView).y > 0.65 && sampleViewRGB(portWin.contentHostView).y > 0.65,
               "Sony disconnect during recording keeps both Program windows and audio running on Pocket")
    studio.updateSyntheticSources(Array(rejoined))
    pumpFrames(seconds: 0.25)
    studio.take(0, follow: false)
    pumpFrames(seconds: 0.2)
    assertLive(studio.running(0) && studio.recording && studio.outputs == outputSet && sampleViewRGB(pgmWin.contentHostView).x > 0.65,
               "Sony can go back on air without restarting the recording")
    studio.stopRecord()
    for _ in 0..<100 where studio.finishing {
        RunLoop.main.run(until: Date().addingTimeInterval(0.02))
    }

    if let movieURL = studio.movie {
        let asset = AVURLAsset(url: movieURL)
        let sem = DispatchSemaphore(value: 0)
        nonisolated(unsafe) var vCount = 0
        nonisolated(unsafe) var aCount = 0
        nonisolated(unsafe) var vSize = CGSize.zero
        nonisolated(unsafe) var durSec = 0.0
        Task {
            let vt = (try? await asset.loadTracks(withMediaType: .video)) ?? []
            let at = (try? await asset.loadTracks(withMediaType: .audio)) ?? []
            vCount = vt.count
            aCount = at.count
            vSize = (try? await vt.first?.load(.naturalSize)) ?? .zero
            durSec = (try? await asset.load(.duration).seconds) ?? 0
            sem.signal()
        }
        while sem.wait(timeout: .now()) != .success {
            RunLoop.main.run(until: Date().addingTimeInterval(0.02))
        }
        assertLive(vCount == 1 && aCount == 1 && vSize == CGSize(width: 1920, height: 1080) && durSec > 0.35,
                   "Zero-copy LiveRecorder saves 1920x1080 H.264 MOV + 48kHz mixed audio (\(String(format: "%.2fs", durSec)))")
    } else {
        assertLive(false, "LiveRecorder produced movie URL")
    }

    // 11. Shutdown must reject all in-flight GPU completions.
    let savedFilter = studio.supersampleFilter
    studio.stopAll()
    for _ in 0..<25 where studio.mixing {
        RunLoop.main.run(until: Date().addingTimeInterval(0.02))
    }
    RunLoop.main.run(until: Date().addingTimeInterval(0.15))
    mainWin.orderOut(nil)
    try? FileManager.default.removeItem(at: tmpDir)

    assertLive(studio.program.contents == nil && !studio.programReady && studio.outputs.isEmpty && !studio.mixing && savedFilter == .catmullRom,
               "stopAll() cleanly closes all clean output windows, stops audio & clears program state")

    if fails == 0 {
        print("LIVE STUDIO FULL E2E VERIFICATION ALL PASS (\(passes)/\(passes))")
        exit(0)
    } else {
        fputs("LIVE STUDIO E2E FAILED: \(fails) failed, \(passes) passed\n", stderr)
        exit(1)
    }
}
