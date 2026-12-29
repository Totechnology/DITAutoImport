import AVFoundation
import CoreVideo
import DITCore
import Foundation
import Metal

func checkStudio() {
    let pending = LiveLatestFrame<Int>()
    check(pending.offer(1) && !pending.offer(2) && !pending.offer(3), "Only one pending presentation per camera")
    check(pending.take() == 3 && pending.take() == nil, "Present latest frame without replaying stale 4K frames")
    check(pending.offer(4) && pending.take() == 4, "Resume rendering as soon as display takes a frame")
    let mode = LiveCaptureMode.hd
    let rank = mode.rank(width:1920,height:1080,fps:30)
    check(rank < mode.rank(width:1080,height:1920,fps:30) && rank < mode.rank(width:3840,height:2160,fps:30),
          "1080p horizontal delivery outranks portrait and UHD")
    check(mode.rank(width:1920,height:1080,fps:29.97) < mode.rank(width:1920,height:1080,fps:60),
          "Prefer supported near-30 frame rates")
    var config = LiveOrientation()
    let full = CGRect(x:0,y:0,width:1920,height:1080)
    let vertical = CGRect(x:0,y:0,width:1080,height:1920)
    check(config.activeRect(full) == full && config.activeRect(vertical) == vertical, "No implicit cropping in either orientation")
    config.extractLandscape = true
    check(config.activeRect(full) == full && config.activeRect(vertical).height == 608, "Unwrap only explicit nested landscape")
    var scene = LiveScene()
    scene.primary = 1
    check(scene.tiles([0,1,2])[0].1 == full && scene.tiles([0,1,2])[0].0 == 1, "Pocket occupies full 1920 by 1080 program")
    check(scene.tiles([0,2]).first?.0 == 0 && scene.tiles([]).isEmpty, "Program fallback on source loss")
    scene.layout = .inset
    check(scene.tiles([0,1,2]).map(\.0) == [1,0], "Inset never duplicates primary")
    scene.layout = .mosaic
    for vertical in [false,true] {
        scene.vertical = vertical
        for n in 2...4 {
            let t = scene.tiles(Array(0..<n))
            let b = CGRect(x:0,y:0,width:scene.geometry.pixelWidth,height:scene.geometry.pixelHeight)
            check(t.count == n && t.allSatisfy { a in b.contains(a.1) && t.allSatisfy { a.0 == $0.0 || !$0.1.intersects(a.1) ||
                $0.1.intersection(a.1).height == 0 || $0.1.intersection(a.1).width == 0 } },
                "\(n)-way split contained without overlap, vertical \(vertical)")
        }
    }
    let uhd = LiveCaptureMode.uhd
    check(uhd.rank(width:3840,height:2160,fps:25) < uhd.rank(width:1920,height:1080,fps:30),
          "Native UHD at 25 wins over HD at 30")
    let pocketModes = [(1080,1920),(1728,3072),(1920,1080),(3840,2160)]
    for mode in [LiveCaptureMode.hd,.uhd] {
        let best = pocketModes.min { a,b in
            mode.rank(width:a.0,height:a.1,fps:30.00003) < mode.rank(width:b.0,height:b.1,fps:30.00003)
        }
        check(best?.0 == mode.target?.pixelWidth && best?.1 == mode.target?.pixelHeight,
              "OsmoPocket4 ignores portrait-first UVC enumeration for \(mode.rawValue)")
    }
    // v3.4: 4K input is decoupled from 1080p30 program output; legacy ultraHD presets decode safely to 1080p.
    scene.is4K = true
    scene.vertical = false
    check(scene.is4K == false && scene.geometry == .landscape16x9 && scene.tiles([0,1,2,3])[0].1.size == CGSize(width:960,height:540),
          "Program remains locked to 1080p even when legacy is4K is set")
    scene.vertical = true
    check(scene.geometry.pixelWidth == 1080 && scene.geometry.pixelHeight == 1920,
          "Portrait program output is locked to 1080 by 1920")
    let old = try? JSONDecoder().decode(LiveScene.self,from:Data(#"{"primary":0,"inset":1,"layout":"单机位","vertical":false,"fade":false,"fillVertical":false}"#.utf8))
    let legacy4K = try? JSONDecoder().decode(LiveScene.self,from:Data(#"{"primary":0,"inset":1,"layout":"单机位","vertical":false,"ultraHD":true,"fade":false,"fillVertical":false}"#.utf8))
    check(old?.is4K == false && legacy4K?.is4K == false && legacy4K?.geometry == .landscape16x9,
          "v3.0-v3.3 scenes decode cleanly and normalize program to 1080p")
    let legacyFade = try? JSONDecoder().decode(LiveScene.self, from: Data(#"{"primary":0,"inset":1,"layout":"单机位","vertical":false,"fade":true,"fillVertical":false}"#.utf8))
    check(legacyFade == LiveScene(), "Old presets with video dissolve enabled load as hard cuts")
    check(LiveGrade().cube() == nil, "SDR passthrough skips the display transform")
    check(ColorSpaceProfile.recommendedInput(for:.dji,modelToken:"Osmo Pocket 4") == .djiDLog
        && ColorSpaceProfile.recommendedInput(for:.dji,modelToken:"Pocket 3") == .djiDLogM, "Pocket generation-specific Log fallback")
    check(abs(ColorPipeline.appleLogToLinear(ColorPipeline.linearToAppleLog(0.005))-0.005) < 0.00001,
          "Apple Log below linear cut roundtrips")
    func sample(_ grade: LiveGrade, _ index: Int) -> [Float] {
        guard let cube = grade.cube() else { return [] }
        let i = (33*33+33+1)*index*4
        return cube.data.withUnsafeBytes { Array($0.bindMemory(to:Float.self)[i..<(i+3)]) }
    }
    for profile in [ColorSpaceProfile.sonySLog3Cine,.djiDLog,.appleLog,.davinciIntermediate] {
        var g = LiveGrade()
        g.input = profile
        let index = Int((ColorPipeline.fromLinear(0.18,profile:profile)*32).rounded())
        let v = sample(g,index)
        check(v.count == 3 && v.allSatisfy { (0.37...0.59).contains($0) } && abs(v[0]-v[2]) < 0.002,
              "DWG neutral 18% grey \(profile.rawValue)")
    }
    var grade = LiveGrade()
    grade.exposure = 1
    check(abs((sample(grade,16).first ?? 0) - 0.5*pow(2,1/2.4)) < 0.001, "One linear stop under gamma 2.4")
    for kind in [LiveTransfer.hlg, .pq] {
        grade.transfer = kind
        let rgb = sample(grade,32)
        check(rgb.count == 3 && rgb.allSatisfy { $0.isFinite && $0 > 0.95 && $0 <= 1 }, "HDR shoulder \(kind.rawValue)")
    }
    checkMixer()
    let fifo = LiveFIFO(2)
    let block = [Float](repeating:0.2,count:960)
    for _ in 0..<4 { block.withUnsafeBufferPointer { fifo.push($0) } }
    check(fifo.pull(480,delay:30).first == 0, "Audio delay holds until primed")
    block.withUnsafeBufferPointer { fifo.push($0) }
    check(fifo.pull(480,delay:30).first == 0.2, "Audio delay starts at the intended sample")
    for _ in 0..<200 { block.withUnsafeBufferPointer { fifo.push($0) } }
    check(fifo.pull(480).count == 960, "FIFO stays bounded under output starvation")
}

func checkStudioMedia() async {
    await checkMusicAndTaps()
    func frame(_ color: CGColor) -> CGImage {
        let context = CGContext(data:nil,width:1920,height:1080,bitsPerComponent:8,bytesPerRow:0,
            space:CGColorSpace(name:CGColorSpace.sRGB)!,bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue)!
        // Supply exact code values; a CGColor converted through a wide-gamut display
        // profile would invalidate the test oracle for pure red and green bars.
        let rgb = color.components!
        context.setFillColor(red:rgb[0],green:rgb[1],blue:rgb[2],alpha:1)
        context.fill(CGRect(x:0,y:0,width:1920,height:1080))
        return context.makeImage()!
    }
    let a = frame(CGColor(red:1,green:0,blue:0,alpha:1)), b = frame(CGColor(red:0,green:1,blue:0,alpha:1))
    var scene = LiveScene()
    check(scene.render([0:a]) === a, "1080p full frame reuses the original surface")
    let aid = LiveScopes(a,assist:.zebra)
    check(aid?.overlay != nil && aid?.wave != nil && aid?.vector != nil && (aid?.average.x ?? 0)>0.95,
          "Scopes and overlays are computed separately")
    scene.layout = .mosaic
    guard let output = scene.render([0:a,1:b,2:b,3:a]) else { check(false,"Program composition"); return }
    let scopes = LiveScopes(output)
    check(abs((scopes?.average.x ?? 0)-0.5)<0.01 && abs((scopes?.average.y ?? 0)-0.5)<0.01,
          "Program renders four equal quadrants \(String(describing:scopes?.average))")
    if let storage = output.dataProvider?.data, let ptr = CFDataGetBytePtr(storage), output.bitsPerPixel == 32 {
        func red(_ x:Int, _ y:Int) -> Bool {
            let k = y*output.bytesPerRow + x*4
            return ptr[k] > 240 && ptr[k+1] < 15
        }
        func green(_ x:Int, _ y:Int) -> Bool {
            let k = y*output.bytesPerRow + x*4
            return ptr[k+1] > 240 && ptr[k] < 15
        }
        let coordinates = [(0,0),(959,539),(960,539),(959,540),(960,540),(1919,1079)]
        let pixels = coordinates.map { x,y in
            let k = y*output.bytesPerRow+x*4
            return [ptr[k],ptr[k+1],ptr[k+2]]
        }
        check(output.width == 1920 && output.height == 1080 &&
              red(0,0) && red(959,539) && green(960,539) && green(959,540) && red(960,540) && red(1919,1079),
              "Four complete tiles share exact seams and corners \(pixels)")
    } else { check(false,"Rendered RGBA data for seam check") }
    scene.vertical = true
    let portrait = scene.render([0:a,1:b,2:a])
    check(portrait?.width == 1080 && portrait?.height == 1920, "Independent portrait program rendering")
    scene.vertical = false
    scene.layout = .mosaic
    guard let master = scene.render([0:a,1:b,2:a,3:b]) else { check(false,"1080p master"); return }
    check(master.width == 1920 && master.height == 1080, "1920 by 1080 program composition")
    let recorder = LiveRecorder()
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("DIT-rec-test-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at:dir) }
    let result: Result<URL,Error> = await withCheckedContinuation { continuation in
        recorder.start(geometry:.landscape16x9,audio:true,folder:dir) { continuation.resume(returning:$0) }
        Task {
            for n in 0..<60 {
                try? await Task.sleep(for:.milliseconds(10))
                let t = ProcessInfo.processInfo.systemUptime
                if n%3 == 0 { recorder.append(master,time:t) }
                recorder.append([Float](repeating:0.1,count:960),time:t)
            }
            recorder.stop()
        }
    }
    do {
        let url = try result.get()
        let asset = AVURLAsset(url:url)
        let video = try await asset.loadTracks(withMediaType:.video)
        let audio = try await asset.loadTracks(withMediaType:.audio)
        let duration = try await asset.load(.duration)
        let size = try await video.first?.load(.naturalSize)
        check(size == CGSize(width:1920,height:1080),"Movie preserves 1080p dimensions")
        check(video.count == 1 && audio.count == 1 && duration.seconds > 0.2,"Movie reopens with program video and stereo master")
    } catch { check(false,"Movie capture \(error)") }

    await checkMetalSupersamplingAndProgram()
}

/// v3.4 GPU Metal 4K->1080p supersampling, 4:4:4 chroma phase, 33^3 tetrahedral LUT,
/// 4K direct portrait crop, GPU scopes, zero-copy recording, and 30.000fps clock tests.
private func checkMetalSupersamplingAndProgram() async {
    guard let pipeline = LiveMetalPipeline.shared else {
        check(false, "LiveMetalPipeline initializes on Metal GPU")
        return
    }
    check(true, "LiveMetalPipeline initializes with embedded MSL shaders")

    func makeNV12Buffer(width w: Int, height h: Int, fillY: (Int, Int) -> UInt8, fillUV: (Int, Int) -> (UInt8, UInt8)) -> CVPixelBuffer? {
        let attrs: [String: Any] = [
            kCVPixelBufferIOSurfacePropertiesKey as String: [:],
            kCVPixelBufferMetalCompatibilityKey as String: true
        ]
        var pb: CVPixelBuffer?
        guard CVPixelBufferCreate(kCFAllocatorDefault, w, h, kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange, attrs as CFDictionary, &pb) == kCVReturnSuccess,
              let buf = pb else { return nil }
        CVBufferSetAttachment(buf, kCVImageBufferYCbCrMatrixKey, kCVImageBufferYCbCrMatrix_ITU_R_709_2, .shouldPropagate)
        CVPixelBufferLockBaseAddress(buf, [])
        if let yBase = CVPixelBufferGetBaseAddressOfPlane(buf, 0) {
            let bpr = CVPixelBufferGetBytesPerRowOfPlane(buf, 0)
            for y in 0..<h {
                let row = yBase.advanced(by: y * bpr).assumingMemoryBound(to: UInt8.self)
                for x in 0..<w { row[x] = fillY(x, y) }
            }
        }
        if let uvBase = CVPixelBufferGetBaseAddressOfPlane(buf, 1) {
            let bpr = CVPixelBufferGetBytesPerRowOfPlane(buf, 1)
            for y in 0..<(h / 2) {
                let row = uvBase.advanced(by: y * bpr).assumingMemoryBound(to: UInt8.self)
                for x in 0..<(w / 2) {
                    let (cb, cr) = fillUV(x, y)
                    row[x * 2] = cb
                    row[x * 2 + 1] = cr
                }
            }
        }
        CVPixelBufferUnlockBaseAddress(buf, [])
        return buf
    }

    func readPixelRGBA16F(_ tex: MTLTexture, x: Int, y: Int) -> SIMD3<Float> {
        var raw = [UInt16](repeating: 0, count: 4)
        tex.getBytes(&raw, bytesPerRow: 8, from: MTLRegionMake2D(x, y, 1, 1), mipmapLevel: 0)
        return SIMD3(
            Float(Float16(bitPattern: raw[0])),
            Float(Float16(bitPattern: raw[1])),
            Float(Float16(bitPattern: raw[2]))
        )
    }

    func commitSync(_ cmd: MTLCommandBuffer) {
        cmd.commit()
        cmd.waitUntilCompleted()
    }

    // 1. All 4 supersampling filters on 4K NV12 -> 1080p neutral Rec.709 video-range grey (Y=126 -> ~0.502)
    guard let grey4K = makeNV12Buffer(
        width: 3840, height: 2160,
        fillY: { _, _ in 126 },
        fillUV: { _, _ in (128, 128) }
    ) else { check(false, "Create 4K NV12 IOSurface buffer"); return }

    let expectedGrey = Float(126 - 16) / 219.0
    for filter in LiveSupersampleFilter.allCases {
        guard let outTex = pipeline.makeRenderTexture(width: 1920, height: 1080, pixelFormat: .rgba16Float, shared: true),
              let cmd = pipeline.commandQueue.makeCommandBuffer() else {
            check(false, "Allocate shared Metal texture for \(filter.rawValue)"); continue
        }
        var scratchH: MTLTexture?
        let ok = pipeline.encodeCameraFrame(
            commandBuffer: cmd, pixelBuffer: grey4K, outputTexture: outTex,
            scratchHorizontal: &scratchH, lutTexture: nil, filter: filter,
            rotation: .automatic, mirror: false, orientedCrop: CGRect(x: 0, y: 0, width: 3840, height: 2160)
        )
        commitSync(cmd)
        let p = readPixelRGBA16F(outTex, x: 960, y: 540)
        let err = max(abs(p.x - expectedGrey), max(abs(p.y - expectedGrey), abs(p.z - expectedGrey)))
        check(ok && err < (1.0 / 255.0), "4K->1080p \(filter.rawValue) neutral grey matches Rec.709 reference (err=\(String(format: "%.5f", err)))")
    }

    // 1b. Non-uniform high-contrast vertical step edge: GPU Catmull-Rom vs exact CPU 8-tap Catmull-Rom reference
    guard let edge4K = makeNV12Buffer(
        width: 3840, height: 2160,
        fillY: { x, _ in x < 1920 ? 40 : 200 },
        fillUV: { _, _ in (128, 128) }
    ), let edgeOut = pipeline.makeRenderTexture(width: 1920, height: 1080, pixelFormat: .rgba16Float, shared: true),
       let cmdEdge = pipeline.commandQueue.makeCommandBuffer() else {
        check(false, "Setup 4K step-edge supersample test"); return
    }
    var scratchE: MTLTexture?
    _ = pipeline.encodeCameraFrame(
        commandBuffer: cmdEdge, pixelBuffer: edge4K, outputTexture: edgeOut,
        scratchHorizontal: &scratchE, lutTexture: nil, filter: .catmullRom,
        rotation: .automatic, mirror: false, orientedCrop: CGRect(x: 0, y: 0, width: 3840, height: 2160)
    )
    commitSync(cmdEdge)
    func catmullRomCPU(_ x: Double) -> Double {
        let ax = abs(x)
        if ax < 1.0 { return (1.5 * ax - 2.5) * ax * ax + 1.0 }
        if ax < 2.0 { return ((-0.5 * ax + 2.5) * ax - 4.0) * ax + 2.0 }
        return 0.0
    }
    var maxEdgeErr: Float = 0
    for ox in 956...963 {
        let center = (Double(ox) + 0.5) * 2.0
        var sum = 0.0, wSum = 0.0
        for ix in (Int(floor(center - 4.0)))...(Int(ceil(center + 4.0))) {
            let w = catmullRomCPU(((Double(ix) + 0.5) - center) * 0.5)
            if w != 0 {
                let yVal = Double(ix < 1920 ? 40 : 200) / 255.0
                sum += yVal * w
                wSum += w
            }
        }
        let yRef = min(1.0, max(0.0, sum / wSum))
        let rgbRef = Float(min(1.0, max(0.0, (yRef - 16.0 / 255.0) * (255.0 / 219.0))))
        let gpuP = readPixelRGBA16F(edgeOut, x: ox, y: 540)
        maxEdgeErr = max(maxEdgeErr, abs(gpuP.x - rgbRef))
    }
    check(maxEdgeErr < (1.0 / 255.0), "4K->1080p Catmull-Rom 8-tap edge response matches CPU reference within 1/255 (maxErr=\(String(format: "%.5f", maxEdgeErr)))")

    // 2. Left-aligned 4:2:0 -> 4:4:4 chroma +0.25px phase compensation test (in-gamut Cb=176 so B does not clip)
    guard let chromaPB = makeNV12Buffer(
        width: 3840, height: 2160,
        fillY: { _, _ in 126 },
        fillUV: { cx, _ in cx < 960 ? (176, 128) : (128, 128) }
    ), let chromaOut = pipeline.makeRenderTexture(width: 1920, height: 1080, pixelFormat: .rgba16Float, shared: true),
       let cmdC = pipeline.commandQueue.makeCommandBuffer() else {
        check(false, "Setup chroma phase test"); return
    }
    var scratchC: MTLTexture?
    _ = pipeline.encodeCameraFrame(
        commandBuffer: cmdC, pixelBuffer: chromaPB, outputTexture: chromaOut,
        scratchHorizontal: &scratchC, lutTexture: nil, filter: .catmullRom,
        rotation: .automatic, mirror: false, orientedCrop: CGRect(x: 0, y: 0, width: 3840, height: 2160)
    )
    commitSync(cmdC)
    let leftPx = readPixelRGBA16F(chromaOut, x: 958, y: 540)
    let edgePx = readPixelRGBA16F(chromaOut, x: 959, y: 540)
    let rightPx = readPixelRGBA16F(chromaOut, x: 960, y: 540)
    // At x=959, +0.25px left-sited phase blends 75% C[959] (Cb=176) + 25% C[960] (Cb=128)
    let expectedEdgeB = leftPx.z * 0.75 + rightPx.z * 0.25
    check(leftPx.z > rightPx.z + 0.3 && abs(edgePx.z - expectedEdgeB) < 0.005,
          "4:2:0->4:4:4 left-aligned chroma +0.25px phase exact (edgeB=\(String(format: "%.4f", edgePx.z)) expected=\(String(format: "%.4f", expectedEdgeB)))")

    // 3. 33^3 Tetrahedral 3D LUT GPU vs CPU reference
    var grade = LiveGrade()
    grade.input = .sonySLog3Cine
    grade.exposure = 0.25
    grade.contrast = 1.1
    if let cube = grade.cube(), let lutTex = pipeline.makeLUTTexture(from: cube),
       let lutOut = pipeline.makeRenderTexture(width: 1920, height: 1080, pixelFormat: .rgba16Float, shared: true),
       let cmdL = pipeline.commandQueue.makeCommandBuffer() {
        var scratchL: MTLTexture?
        _ = pipeline.encodeCameraFrame(
            commandBuffer: cmdL, pixelBuffer: grey4K, outputTexture: lutOut,
            scratchHorizontal: &scratchL, lutTexture: lutTex, filter: .box,
            rotation: .automatic, mirror: false, orientedCrop: CGRect(x: 0, y: 0, width: 3840, height: 2160)
        )
        commitSync(cmdL)
        let gpuRGB = readPixelRGBA16F(lutOut, x: 960, y: 540)
        // Compute CPU tetrahedral reference at grey input (expectedGrey, expectedGrey, expectedGrey)
        let n = cube.dimension
        let scaled = expectedGrey * Float(n - 1)
        let i0 = min(n - 2, Int(floor(scaled)))
        let f = scaled - Float(i0)
        let cpuRGB: SIMD3<Float> = cube.data.withUnsafeBytes { raw in
            let floats = raw.bindMemory(to: Float.self)
            func lut(_ r: Int, _ g: Int, _ b: Int) -> SIMD3<Float> {
                let idx = ((b * n + g) * n + r) * 4
                return SIMD3(floats[idx], floats[idx + 1], floats[idx + 2])
            }
            let c000 = lut(i0, i0, i0), c111 = lut(i0 + 1, i0 + 1, i0 + 1)
            return c000 + f * (c111 - c000)
        }
        let lutErr = max(abs(gpuRGB.x - cpuRGB.x), max(abs(gpuRGB.y - cpuRGB.y), abs(gpuRGB.z - cpuRGB.z)))
        check(lutErr < (1.0 / 255.0), "GPU 33^3 tetrahedral LUT matches CPU reference within 1/255 (err=\(String(format: "%.5f", lutErr)))")

        // 4. LiveProgramEngine 4K direct portrait supersampling + GPU 320x180 scopes + zero-copy recording
        if let engine = LiveProgramEngine(pipeline: pipeline) {
            let gpuFrame = LiveGPUFrame(
                monitorTexture: lutOut, cleanTexture: lutOut, rawPixelBuffer: grey4K, lutTexture: lutTex,
                orientation: LiveOrientation(), filter: .catmullRom,
                geometry: .landscape16x9, rawGeometry: .landscape4K,
                captureTime: ProcessInfo.processInfo.systemUptime, frameIndex: 1
            )
            // Read the first frame after each cut without allowing any transition time.
            let second = LiveGPUFrame(
                monitorTexture: edgeOut, cleanTexture: edgeOut, rawPixelBuffer: nil, lutTexture: nil,
                orientation: LiveOrientation(), filter: .catmullRom,
                geometry: .landscape16x9, rawGeometry: .landscape4K,
                captureTime: gpuFrame.captureTime, frameIndex: 1
            )
            let sources = [0: gpuFrame, 1: second]
            var cut = LiveScene()
            func nextProgram() -> MTLTexture? {
                engine.renderSingleTick(frames: sources, scene: cut, waitForGPU: true).program
            }
            let first = nextProgram()
            cut.primary = 1
            check(first === lutOut && nextProgram() === edgeOut, "Single-camera cut uses the new clean frame immediately")
            if let probe = pipeline.makeRenderTexture(width: 320, height: 180, pixelFormat: .rgba8Unorm, shared: true) {
                func matchesProgram(_ x: Int, _ y: Int, _ expected: Float) -> Bool {
                    var pixel = [UInt8](repeating: 0, count: 4)
                    probe.getBytes(&pixel, bytesPerRow: 4, from: MTLRegionMake2D(x, y, 1, 1), mipmapLevel: 0)
                    return abs(Float(pixel[0]) / 255 - expected) < 0.01
                }
                func captureCut() -> Bool {
                    guard let output = nextProgram(), let cmd = pipeline.commandQueue.makeCommandBuffer() else { return false }
                    pipeline.encodeThumbnail(commandBuffer: cmd, source: output, thumbnail: probe)
                    commitSync(cmd)
                    return cmd.status == .completed
                }
                // Left halves of the two fixtures have distinct, constant values.
                let dark = readPixelRGBA16F(edgeOut, x: 120, y: 540).x
                cut.layout = .inset
                cut.inset = 0
                check(captureCut() && matchesProgram(40, 90, dark) && matchesProgram(240, 145, gpuRGB.x),
                      "PiP first frame has a clean main and inset")
                cut.primary = 0
                cut.inset = 1
                check(captureCut() && matchesProgram(40, 90, gpuRGB.x) && matchesProgram(240, 145, dark),
                      "PiP swaps both sources on the same frame without blending")
                cut.layout = .mosaic
                check(captureCut() && matchesProgram(40, 90, gpuRGB.x) && matchesProgram(200, 90, dark) && matchesProgram(240, 145, 0),
                      "Mosaic immediately replaces the previous PiP layout")
            } else { check(false, "Allocate program hard-cut readback") }

            var portScene = LiveScene()
            portScene.vertical = true
            portScene.fillVertical = true
            let res = engine.renderSingleTick(frames: [0: gpuFrame], scene: portScene, alsoPortrait: false, presentToLayers: false, waitForGPU: true)
            check(res.direct4KPortrait && res.program?.width == 1080 && res.program?.height == 1920,
                  "4K direct portrait fill supersamples directly from 4K to 1080x1920")

            // GPU 320x180 thumbnail -> LiveScopes(rgbaBytes:)
            if let thumb = pipeline.makeRenderTexture(width: 320, height: 180, pixelFormat: .rgba8Unorm, shared: true),
               let cmdT = pipeline.commandQueue.makeCommandBuffer() {
                pipeline.encodeThumbnail(commandBuffer: cmdT, source: lutOut, thumbnail: thumb)
                commitSync(cmdT)
                var bytes = [UInt8](repeating: 0, count: 320 * 180 * 4)
                bytes.withUnsafeMutableBytes { raw in
                    thumb.getBytes(raw.baseAddress!, bytesPerRow: 320 * 4, from: MTLRegionMake2D(0, 0, 320, 180), mipmapLevel: 0)
                }
                let sc = bytes.withUnsafeBufferPointer {
                    LiveScopes(rgbaBytes: $0.baseAddress!, bytesPerRow: 320 * 4, width: 320, height: 180, assist: .zebra)
                }
                check(sc?.wave != nil && sc?.vector != nil && sc?.overlay != nil && abs((sc?.average.x ?? 0) - Double(gpuRGB.x)) < 0.02,
                      "GPU 320x180 thumbnail feeds LiveScopes accurately without 4K CPU readback")
            }

            // Zero-copy Metal CVPixelBuffer recording test
            let zcRecorder = LiveRecorder()
            let zcDir = FileManager.default.temporaryDirectory.appendingPathComponent("DIT-zc-rec-\(UUID().uuidString)")
            defer { try? FileManager.default.removeItem(at: zcDir) }
            let zcResult: Result<URL, Error> = await withCheckedContinuation { cont in
                zcRecorder.start(geometry: .landscape16x9, audio: false, folder: zcDir) { cont.resume(returning: $0) }
                Task {
                    for _ in 0..<25 where zcRecorder.borrowPixelBuffer() == nil {
                        try? await Task.sleep(for: .milliseconds(10))
                    }
                    for n in 0..<12 {
                        if let pb = zcRecorder.borrowPixelBuffer(),
                           let (cvTex, dstTex) = pipeline.wrapOutputBGRA(pb),
                           let cmdR = pipeline.commandQueue.makeCommandBuffer() {
                            pipeline.encodePresentDither(commandBuffer: cmdR, source: lutOut, destination: dstTex, frameCounter: UInt32(n))
                            commitSync(cmdR)
                            _ = cvTex
                            zcRecorder.append(pixelBuffer: pb, time: ProcessInfo.processInfo.systemUptime)
                        }
                        try? await Task.sleep(for: .milliseconds(33))
                    }
                    zcRecorder.stop()
                }
            }
            if case .success(let zcURL) = zcResult {
                let asset = AVURLAsset(url: zcURL)
                let vTracks = (try? await asset.loadTracks(withMediaType: .video)) ?? []
                let nSize = try? await vTracks.first?.load(.naturalSize)
                check(vTracks.count == 1 && nSize == CGSize(width: 1920, height: 1080),
                      "Zero-copy Metal CVPixelBuffer recorder writes valid 1920x1080 H.264 MOV")
            } else {
                check(false, "Zero-copy Metal CVPixelBuffer recorder failed: \(zcResult)")
            }

            // Fixed 30.000fps clock stability check (~1.2s)
            let statsBox = TelemetryProbe()
            engine.onTelemetry = { t in statsBox.record(t) }
            engine.rings[0].push(gpuFrame)
            engine.configure(scene: LiveScene(), monitorHalfRate: false, programOutputOpen: false, portraitOutputOpen: false,
                             openCameraOutputs: [], wantsScopes: false, assist: .none, recorder: nil, recording: false)
            engine.start()
            try? await Task.sleep(for: .milliseconds(1250))
            engine.stop()
            let tSnap = statsBox.latest
            check(tSnap.programFPS >= 28.0 && tSnap.programFPS <= 32.0 && tSnap.droppedTicks == 0,
                  "Fixed 30.000fps clock runs steady without drops (fps=\(String(format: "%.2f", tSnap.programFPS)) jitterP99=\(String(format: "%.2f", tSnap.jitterP99MS))ms gpu=\(String(format: "%.2f", tSnap.gpuFrameMS))ms)")
        }
    } else {
        check(false, "Create GPU 33^3 LUT texture")
    }
}

private final class TelemetryProbe: @unchecked Sendable {
    private let lock = NSLock()
    private var value = LiveProgramTelemetry()
    func record(_ t: LiveProgramTelemetry) { lock.lock(); value = t; lock.unlock() }
    var latest: LiveProgramTelemetry { lock.lock(); defer { lock.unlock() }; return value }
}
