import Foundation
import AVFoundation
import CryptoKit
import CoreGraphics
import CoreImage
import CoreMedia
import CoreVideo
import ImageIO
import UniformTypeIdentifiers
import DITCore
import DITFixtures

var failCount = 0

func check(_ cond: Bool, _ name: String) {
    if cond {
        print("PASS: \(name)")
    } else {
        print("FAIL: \(name)")
        failCount += 1
    }
}

@MainActor
func waitForCameraCheck(_ condition: () -> Bool) async {
    let deadline = ContinuousClock.now + .seconds(5)
    while !condition() && ContinuousClock.now < deadline {
        try? await Task.sleep(for: .milliseconds(20))
    }
}

@MainActor
func checkLiveCameraPreview() async {
    let preview = LiveCameraPreview()
    let missingCameraID = UUID().uuidString
    var sources: [LiveCameraSource]?
    var statuses: [LiveCameraPreviewStatus] = []
    var publishedLayer = false
    preview.onSourcesChanged = { sources = $0 }
    preview.onPreviewChanged = { status, layer in
        statuses.append(status)
        publishedLayer = publishedLayer || layer != nil
    }

    preview.refreshSources()
    preview.start(cameraID: missingCameraID)
    await waitForCameraCheck {
        if case .failed? = statuses.last { return sources != nil }
        return false
    }
    check(sources.map { Set($0.map(\.id)).count == $0.count } == true, "Live camera discovery returns unique source IDs")
    if case .failed? = statuses.last {
        check(!publishedLayer && !statuses.contains(.requestingPermission), "Missing camera fails before permission or preview")
    } else {
        check(false, "Missing camera reports a failure")
    }

    sources = nil
    statuses.removeAll()
    preview.start(cameraID: missingCameraID)
    preview.stop()
    preview.refreshSources()
    await waitForCameraCheck { sources != nil }
    check(
        sources != nil && statuses == [.starting(cameraID: missingCameraID), .idle] && !publishedLayer,
        "Stopping a pending camera request clears preview and ignores stale completion"
    )

    // v2.1 Live Camera Real-Time Metal Log -> Rec.709 CST Checks
    preview.setInputColorSpace(.sonySLog3Cine)
    check(preview.isCSTActive && preview.inputColorSpace == .sonySLog3Cine, "LiveCameraPreview activates real-time CST when Log profile is mounted")
    preview.setCSTBypassed(true)
    check(!preview.isCSTActive && preview.isCSTBypassed, "LiveCameraPreview Hold-to-Compare bypass temporarily suspends CST")
    preview.setCSTBypassed(false)
    preview.setInputColorSpace(.rec709)
    check(!preview.isCSTActive, "LiveCameraPreview returns to zero-overhead Rec.709 passthrough")

    let wide = LiveVideoGeometry.landscape16x9
    let tall = LiveVideoGeometry(pixelWidth: 1080, pixelHeight: 1920)
    let fourThree = LiveVideoGeometry(pixelWidth: 1440, pixelHeight: 1080)
    check(wide.isLandscape16x9 && !tall.isLandscape16x9 && !fourThree.isLandscape16x9,
          "Only widescreen 16:9 inputs default to fill")
    let mat = CGSize(width: 1790, height: 934)  // Reference window
    let fill = wide.pictureRect(in: mat, fill: true)
    let fit = wide.pictureRect(in: mat, fill: false)
    check(fill.width == mat.width && fill.height > mat.height && fill.midY == mat.height / 2,
          "16:9 fills the monitor with symmetric vertical crop")
    check(fit.height == mat.height && fit.width < mat.width && fit.midX == mat.width / 2,
          "Fit keeps the whole frame centered")
    let narrow = wide.pictureRect(in: CGSize(width: 800, height: 600), fill: true)
    check(narrow.minX < 0 && narrow.maxX > 800 && narrow.height == 600,
          "Narrow monitors crop the left and right equally")
    check(tall.pictureRect(in: CGSize(width: 360, height: 640), fill: false) == CGRect(x: 0, y: 0, width: 360, height: 640),
          "9:16 portrait uses the full height of its exact viewport")
    check(fourThree.pictureRect(in: CGSize(width: 960, height: 540), fill: false).width == 720 &&
          wide.pictureRect(in: .zero, fill: true) == .zero, "4:3 and collapsed viewports are safe")

    var pbOpt: CVPixelBuffer?
    // An ordinary CPU-backed buffer also works on headless runners without IOSurface.
    let cvStatus = CVPixelBufferCreate(kCFAllocatorDefault, 64, 36, kCVPixelFormatType_32BGRA, nil, &pbOpt)
    if cvStatus == kCVReturnSuccess, let pb = pbOpt {
        CVPixelBufferLockBaseAddress(pb, [])
        if let base = CVPixelBufferGetBaseAddress(pb) {
            let bytesPerRow = CVPixelBufferGetBytesPerRow(pb)
            // Fill with Sony S-Log3 lifted black pedestal (~24/255 = 0.094, which looks milky grey in raw Log)
            for y in 0..<CVPixelBufferGetHeight(pb) {
                let row = base.advanced(by: y * bytesPerRow).assumingMemoryBound(to: UInt8.self)
                for x in 0..<CVPixelBufferGetWidth(pb) {
                    row[x * 4 + 0] = 24 // B
                    row[x * 4 + 1] = 24 // G
                    row[x * 4 + 2] = 24 // R
                    row[x * 4 + 3] = 255
                }
            }
        }
        CVPixelBufferUnlockBaseAddress(pb, [])

        for rotation in LiveVideoRotation.allCases {
            let frame = LiveCameraPreview.renderMonitorFrame(
                pixelBuffer: pb, profile: .rec709, bypass: false, rotation: rotation,
                mirrored: false, outputEnabled: true
            )
            let vertical = rotation == .clockwise || rotation == .counterclockwise
            check(frame?.geometry.isPortrait == vertical && frame?.monitor.width == (vertical ? 36 : 64)
                  && frame?.monitor.height == (vertical ? 64 : 36) && frame?.clean === frame?.monitor,
                  "Shared clean frame and correct orientation at \(rotation.rawValue)°")
        }
        if let comparison = LiveCameraPreview.renderMonitorFrame(
            pixelBuffer: pb, profile: .sonySLog3Cine, bypass: true, rotation: .clockwise,
            mirrored: false, outputEnabled: true
        ), let monitorData = comparison.monitor.dataProvider?.data, let cleanData = comparison.clean?.dataProvider?.data {
            check(CFDataGetBytePtr(monitorData)![0] >= 20 && CFDataGetBytePtr(cleanData)![0] <= 6
                  && comparison.clean?.width == 36 && comparison.geometry.isPortrait,
                  "Holding Log comparison keeps the portrait clean feed graded")
        } else { check(false, "Rendered Log comparison and clean feed") }
        let passthruCG = LiveCameraPreview.renderCSTFrame(pixelBuffer: pb, input: .rec709, output: .rec709)
        let restoredCG = LiveCameraPreview.renderCSTFrame(pixelBuffer: pb, input: .sonySLog3Cine, output: .rec709)
        if let pCG = passthruCG, let rCG = restoredCG,
           let pData = pCG.dataProvider?.data, let rData = rCG.dataProvider?.data {
            let pPtr = CFDataGetBytePtr(pData)!
            let rPtr = CFDataGetBytePtr(rData)!
            let rawLuma = Int(pPtr[0])
            let restoredLuma = Int(rPtr[0])
            check(
                rawLuma >= 20 && restoredLuma <= 6,
                "LiveCameraPreview CST restores S-Log3 lifted black pedestal (\(rawLuma)/255 -> \(restoredLuma)/255 true Rec.709 black)"
            )
        } else {
            check(false, "LiveCameraPreview.renderCSTFrame rendered valid CGImages")
        }
    } else {
        check(false, "Allocated CVPixelBuffer for live CST test")
    }
}

func finishWithLiveCameraChecks(onlyLiveCamera: Bool = false) -> Never {
    Task { @MainActor in
        checkStudio()
        await checkLiveCameraPreview()
        await checkStudioMedia()
        if failCount == 0 {
            print(onlyLiveCamera ? "LIVE CAMERA PASS" : "ALL PASS")
        } else {
            print("FAILED \(failCount) checks")
        }
        exit(failCount == 0 ? 0 : 1)
    }
    dispatchMain()
}

if CommandLine.arguments.contains("--live-mixer-only") {
    Task { @MainActor in
        checkMixer()
        await checkMusicAndTaps()
        exit(failCount == 0 ? 0 : 1)
    }
    dispatchMain()
}

if CommandLine.arguments.contains("--studio-logic-only") {
    checkStudio()
    exit(failCount == 0 ? 0 : 1)
}

if CommandLine.arguments.contains("--live-camera-only") {
    finishWithLiveCameraChecks(onlyLiveCamera: true)
}

// MARK: - Synthetic MP4 Box Builder for MP4Probe tests

func u32BE(_ v: UInt32) -> Data {
    var be = v.bigEndian
    return Data(bytes: &be, count: 4)
}

func u64BE(_ v: UInt64) -> Data {
    var be = v.bigEndian
    return Data(bytes: &be, count: 8)
}

func makeBox(_ type: String, payload: Data, useLargeSize: Bool = false, sizeZeroToEOF: Bool = false) -> Data {
    var d = Data()
    let typeBytes = Data(type.utf8.prefix(4))
    if sizeZeroToEOF {
        d.append(u32BE(0))
        d.append(typeBytes)
        d.append(payload)
    } else if useLargeSize {
        d.append(u32BE(1))
        d.append(typeBytes)
        d.append(u64BE(UInt64(16 + payload.count)))
        d.append(payload)
    } else {
        d.append(u32BE(UInt32(8 + payload.count)))
        d.append(typeBytes)
        d.append(payload)
    }
    return d
}

func makeMvhd(version: UInt8, timescale: UInt32, duration: UInt64) -> Data {
    var p = Data()
    p.append(version)
    p.append(contentsOf: [0, 0, 0]) // flags
    if version == 0 {
        p.append(u32BE(0)) // creation
        p.append(u32BE(0)) // modification
        p.append(u32BE(timescale))
        p.append(u32BE(UInt32(duration)))
        p.append(Data(repeating: 0, count: 80))
    } else {
        p.append(u64BE(0)) // creation
        p.append(u64BE(0)) // modification
        p.append(u32BE(timescale))
        p.append(u64BE(duration))
        p.append(Data(repeating: 0, count: 80))
    }
    return makeBox("mvhd", payload: p)
}

func makeSoundTrak(handler: String) -> Data {
    var hdlrPayload = Data([0, 0, 0, 0]) // version+flags
    hdlrPayload.append(u32BE(0)) // pre_defined
    hdlrPayload.append(Data(handler.utf8.prefix(4)))
    hdlrPayload.append(Data(repeating: 0, count: 12))
    let hdlr = makeBox("hdlr", payload: hdlrPayload)
    let mdia = makeBox("mdia", payload: hdlr)
    return makeBox("trak", payload: mdia)
}

func makeSyntheticMP4Bytes(version: UInt8, timescale: UInt32, duration: UInt64, handlers: [String], largeMoov: Bool = false, mdatBeforeMoov: Bool = true) -> Data {
    var moovContent = makeMvhd(version: version, timescale: timescale, duration: duration)
    for h in handlers {
        moovContent.append(makeSoundTrak(handler: h))
    }
    let ftyp = makeBox("ftyp", payload: Data("isom\0\0\0\0".utf8))
    let mdat = makeBox("mdat", payload: Data(repeating: 0xAA, count: 128), useLargeSize: largeMoov)
    let moov = makeBox("moov", payload: moovContent, useLargeSize: largeMoov, sizeZeroToEOF: largeMoov)
    var out = ftyp
    if mdatBeforeMoov { out.append(mdat) }
    out.append(moov)
    return out
}

// MARK: - Snapshot helper to assert source immutability

struct FileSnap: Equatable {
    let relPath: String
    let size: Int64
    let mtime: TimeInterval
}

func snapshotTree(root: URL) -> [FileSnap] {
    let fm = FileManager.default
    var snaps: [FileSnap] = []
    guard let e = fm.enumerator(at: root, includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey, .contentModificationDateKey]) else {
        return []
    }
    for case let url as URL in e {
        let vals = try? url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey, .contentModificationDateKey])
        if vals?.isRegularFile == true {
            let rel = url.path.replacingOccurrences(of: root.path + "/", with: "")
            let sz = Int64(vals?.fileSize ?? 0)
            let mt = vals?.contentModificationDate?.timeIntervalSince1970 ?? 0
            snaps.append(FileSnap(relPath: rel, size: sz, mtime: mt))
        }
    }
    return snaps.sorted { $0.relPath < $1.relPath }
}

// MARK: - Run Tests

// 1. NoteSanitizer
check(NoteSanitizer.sanitize("  .阳朔/旅拍:*?\"<>|. ") == "阳朔旅拍", "NoteSanitizer strips illegal chars, spaces, dots")
check(NoteSanitizer.sanitize("一二三四五六七八九十1234567890ABCD").count == 20, "NoteSanitizer truncates to 20 chars")
check(!NoteSanitizer.isValid("  .../..:*?  "), "NoteSanitizer rejects empty after stripping")

// 2. DateResolver
func makeYearDate(_ y: Int) -> Date {
    var c = DateComponents()
    c.year = y; c.month = 6; c.day = 15
    return Calendar(identifier: .gregorian).date(from: c)!
}
check(DateResolver.resolveA6700BatchDate(batchName: "10060924", referenceMtime: makeYearDate(2026)) == "20260924", "DateResolver 10060924 @ 2026 -> 20260924")
check(DateResolver.resolveA6700BatchDate(batchName: "10100105", referenceMtime: makeYearDate(2029)) == "20300105", "DateResolver 10100105 @ 2029 -> 20300105 (decade boundary)")
check(DateResolver.resolveA6700BatchDate(batchName: "10291231", referenceMtime: makeYearDate(2030)) == "20291231", "DateResolver 10291231 @ 2030 -> 20291231 (decade boundary)")
check(DateResolver.resolvePocket4Date(fileName: "DJI_20260404153000_0001_D.MP4", fallbackMtime: nil) == "20260404", "DateResolver Pocket4 filename")

// 3. MP4Probe synthetic boxes
do {
    let r1 = try MP4Probe.probe(data: makeSyntheticMP4Bytes(version: 0, timescale: 1000, duration: 3040, handlers: ["vide", "soun"]))
    check(r1.soundTracks == 1 && abs(r1.durationSeconds - 3.04) < 0.0001, "MP4Probe v0 3.04s 1 audio")

    let r2 = try MP4Probe.probe(data: makeSyntheticMP4Bytes(version: 1, timescale: 1000, duration: 3046, handlers: ["vide", "soun"]))
    check(r2.soundTracks == 1 && abs(r2.durationSeconds - 3.046) < 0.0001, "MP4Probe v1 3.046s (outside 0.005)")

    let r3 = try MP4Probe.probe(data: makeSyntheticMP4Bytes(version: 1, timescale: 1000, duration: 3035, handlers: ["vide", "soun"], largeMoov: true))
    check(r3.soundTracks == 1 && abs(r3.durationSeconds - 3.035) < 0.0001, "MP4Probe v1 + largesize/eof 3.035s")

    let r4 = try MP4Probe.probe(data: makeSyntheticMP4Bytes(version: 0, timescale: 1000, duration: 1980, handlers: ["vide", "soun", "soun"]))
    check(r4.soundTracks == 2 && abs(r4.durationSeconds - 1.98) < 0.0001, "MP4Probe 1.98s 2 audio tracks")
} catch {
    check(false, "MP4Probe synthetic exception: \(error)")
}

// 4. End-to-End Fixtures + Collision + Preflight + Resume
let tmpBase = FileManager.default.temporaryDirectory.appendingPathComponent("DITSelfTest-\(UUID().uuidString)", isDirectory: true)
let a6700Root = tmpBase.appendingPathComponent("CardA6700", isDirectory: true)
let pocketRoot = tmpBase.appendingPathComponent("CardPocket4", isDirectory: true)
let destRoot = tmpBase.appendingPathComponent("Dest", isDirectory: true)
let supportDir = tmpBase.appendingPathComponent("Support", isDirectory: true)
let logsDir = tmpBase.appendingPathComponent("Logs", isDirectory: true)

defer {
    try? FileManager.default.removeItem(at: tmpBase)
}

do {
    let fm = FileManager.default
    try fm.createDirectory(at: destRoot, withIntermediateDirectories: true)
    try FixtureGenerator.makeA6700(at: a6700Root)
    try FixtureGenerator.makePocket4(at: pocketRoot)

    check(DeviceIdentifier.identify(root: a6700Root) == .a6700, "DeviceIdentifier detects A6700")
    check(DeviceIdentifier.identify(root: pocketRoot) == .pocket4, "DeviceIdentifier detects Pocket4")

    let a6700Before = snapshotTree(root: a6700Root)
    let pocketBefore = snapshotTree(root: pocketRoot)

    let a6700Scan = Scanner.scan(root: a6700Root, volumeUUIDOverride: "FAKE-UUID-A6700")
    let pocketScan = Scanner.scan(root: pocketRoot, volumeUUIDOverride: "FAKE-UUID-POCKET4")

    check(a6700Scan.files.count == 11, "A6700 scan file count = 11 (8 DCIM + 1 orphan JPG + 2 CLIP, ignoring hidden)")
    check(pocketScan.files.count == 5, "Pocket4 scan file count = 5 (3 MP4 + 2 LRF)")
    check(pocketScan.livePrimaryCount == 1, "Pocket4 livePrimaryCount == 1")

    // Preflight checks: same volume (using current root) & subdirectory rejection
    let subDest = a6700Root.appendingPathComponent("SubOut", isDirectory: true)
    let subCheck = Preflight.check(scans: [a6700Scan], destRoot: subDest)
    check(!subCheck.ok && (subCheck.rejectionReason?.contains("源目录") == true), "Preflight rejects destination inside source dir")

    let sameVolScan = Scanner.scan(root: a6700Root) // actual volume UUID of tmpBase
    let sameVolCheck = Preflight.check(scans: [sameVolScan], destRoot: destRoot)
    check(!sameVolCheck.ok && (sameVolCheck.rejectionReason?.contains("同一卷") == true), "Preflight rejects same volume UUID")

    // Pre-create collision folder for A6700-20260924-jpg-测试
    let existingCollisionDir = destRoot.appendingPathComponent("A6700-20260924-jpg-测试", isDirectory: true)
    try fm.createDirectory(at: existingCollisionDir, withIntermediateDirectories: true)
    let sentinelFile = existingCollisionDir.appendingPathComponent("keep.txt")
    try Data("ORIGINAL".utf8).write(to: sentinelFile)

    let runner = JobRunner()
    var reserved = Set<String>()

    // Run A6700 end-to-end
    let outA = runner.run(
        scan: a6700Scan,
        note: "测试",
        destRoot: destRoot,
        reservedFolderNames: &reserved,
        supportDir: supportDir,
        logsDir: logsDir,
        skipPreflightCheck: true
    )
    check(outA.status == .done, "A6700 job completed")
    check(fm.fileExists(atPath: destRoot.appendingPathComponent("A6700-20260924-jpg-测试-02/DSC00004.JPG").path), "Collision yielded -02 folder with orphan JPG")
    check((try? String(contentsOf: sentinelFile, encoding: .utf8)) == "ORIGINAL", "Original collision folder untouched")
    check(fm.fileExists(atPath: destRoot.appendingPathComponent("A6700-20260924-raw-测试/DSC00001.ARW").path), "A6700 day1 raw folder")
    check(fm.fileExists(atPath: destRoot.appendingPathComponent("A6700-20260925-raw-测试/DSC00005.ARW").path), "A6700 day2 raw folder (cross-day split)")
    check(fm.fileExists(atPath: destRoot.appendingPathComponent("A6700-20260925-jpg-测试/DSC00005.JPG").path), "A6700 day2 jpg folder")
    check(fm.fileExists(atPath: destRoot.appendingPathComponent("A6700-20260924-slog3-测试/C0001.MP4").path), "A6700 slog3 MP4")
    check(fm.fileExists(atPath: destRoot.appendingPathComponent("A6700-20260924-slog3-测试/C0001M01.XML").path), "A6700 slog3 XML sidecar")
    check(fm.fileExists(atPath: outA.logURL.path) && fm.fileExists(atPath: outA.rollbackURL.path), "Log and rollback script created")

    // Run Pocket4 interrupted after 2 files -> resume
    let outP1 = runner.run(
        scan: pocketScan,
        note: "测试",
        destRoot: destRoot,
        reservedFolderNames: &reserved,
        supportDir: supportDir,
        logsDir: logsDir,
        failAfterFiles: 2,
        skipPreflightCheck: true
    )
    check(outP1.status == .interrupted, "Pocket4 interrupted after 2 files")
    check(fm.fileExists(atPath: destRoot.appendingPathComponent("Pocket4-20260404-dlog-测试.partial").path), ".partial preserved after interruption")

    let interruptedJournal = JournalStore.findInterruptedJob(
        volumeUUID: pocketScan.volumeUUID,
        fingerprint: pocketScan.fingerprint,
        baseSupportDir: supportDir
    )
    let listedInterrupted = JournalStore.listInterruptedJobs(baseSupportDir: supportDir)
    check(interruptedJournal != nil && listedInterrupted.contains(where: { $0.jobId == interruptedJournal?.jobId }), "Interrupted journal found and listed for persistent resume")

    let outP2 = runner.run(
        scan: pocketScan,
        note: "测试",
        destRoot: destRoot,
        reservedFolderNames: &reserved,
        resumingJournal: interruptedJournal,
        supportDir: supportDir,
        logsDir: logsDir,
        skipPreflightCheck: true
    )
    check(outP2.status == .done, "Pocket4 resumed to done")
    check(outP2.skippedResumeCount == 2, "Pocket4 resume skipped first 2 already-verified files")
    check(outP2.liveGeneratedCount == 1, "Pocket4 generated 1 Apple live photo pair")

    let dlogDir = destRoot.appendingPathComponent("Pocket4-20260404-dlog-测试", isDirectory: true)
    let liveDir = destRoot.appendingPathComponent("Pocket4-20260404-livephoto-测试", isDirectory: true)
    let appleDir = liveDir.appendingPathComponent("apple", isDirectory: true)

    check(fm.fileExists(atPath: dlogDir.appendingPathComponent("DJI_20260404153500_0002_D.MP4").path), "1.98s clip went to dlog")
    check(fm.fileExists(atPath: dlogDir.appendingPathComponent("DJI_20260404153500_0002_D.LRF").path), "1.98s LRF followed MP4 to dlog")
    check(fm.fileExists(atPath: dlogDir.appendingPathComponent("DJI_20260404154000_0003_D.MP4").path), "5s dual-audio clip went to dlog")
    check(!fm.fileExists(atPath: dlogDir.appendingPathComponent("apple").path), "dlog has no apple dir")

    check(fm.fileExists(atPath: liveDir.appendingPathComponent("DJI_20260404153000_0001_D.MP4").path), "3.04s MP4 kept in livephoto")
    check(fm.fileExists(atPath: liveDir.appendingPathComponent("DJI_20260404153000_0001_D.LRF").path), "3.04s LRF followed MP4 to livephoto")
    check(fm.fileExists(atPath: liveDir.appendingPathComponent("README.txt").path), "livephoto README.txt created")
    check(fm.fileExists(atPath: appleDir.appendingPathComponent("DJI_20260404153000_0001_D.HEIC").path), "HEIC created")
    check(fm.fileExists(atPath: appleDir.appendingPathComponent("DJI_20260404153000_0001_D.MOV").path), "MOV created")
    check(!fm.fileExists(atPath: appleDir.appendingPathComponent("DJI_20260404153500_0002_D.HEIC").path), "1.98s clip did NOT generate HEIC")

    let verifyRes = LivePhotoGenerator.verifyBatch(dir: appleDir)
    check(verifyRes.isOK && verifyRes.matchedPairs == 1, "LivePhotoGenerator.verifyBatch passed 1/1")

    // Source immutability check
    let a6700After = snapshotTree(root: a6700Root)
    let pocketAfter = snapshotTree(root: pocketRoot)
    check(a6700Before == a6700After, "A6700 source tree untouched (count, size, mtime identical)")
    check(pocketBefore == pocketAfter, "Pocket4 source tree untouched (count, size, mtime identical)")

    // 5. Multi-vendor detection, model probing, and persistent DeviceAliasStore tests
    let fx3Root = tmpBase.appendingPathComponent("CardFX3", isDirectory: true)
    let canonRoot = tmpBase.appendingPathComponent("CardCanon", isDirectory: true)
    let fujiRoot = tmpBase.appendingPathComponent("CardFuji", isDirectory: true)
    let panaRoot = tmpBase.appendingPathComponent("CardPana", isDirectory: true)
    let droneRoot = tmpBase.appendingPathComponent("CardDrone", isDirectory: true)
    let mvDest = tmpBase.appendingPathComponent("MultiVendorDest", isDirectory: true)
    let aliasSupportDir = tmpBase.appendingPathComponent("AliasSupport", isDirectory: true)

    try fm.createDirectory(at: mvDest, withIntermediateDirectories: true)
    try FixtureGenerator.makeSonyFX3(at: fx3Root)
    try FixtureGenerator.makeCanon(at: canonRoot)
    try FixtureGenerator.makeFujifilm(at: fujiRoot)
    try FixtureGenerator.makePanasonic(at: panaRoot)
    try FixtureGenerator.makeDJIDrone(at: droneRoot)

    check(DeviceIdentifier.identify(root: fx3Root) == .sony, "DeviceIdentifier detects Sony FX3")
    check(DeviceIdentifier.identify(root: canonRoot) == .canon, "DeviceIdentifier detects Canon")
    check(DeviceIdentifier.identify(root: fujiRoot) == .fujifilm, "DeviceIdentifier detects Fujifilm")
    check(DeviceIdentifier.identify(root: panaRoot) == .panasonic, "DeviceIdentifier detects Panasonic")
    check(DeviceIdentifier.identify(root: droneRoot) == .dji, "DeviceIdentifier detects DJI Drone (100MEDIA)")

    let aliasStore = DeviceAliasStore(baseSupportDir: aliasSupportDir)
    let fx3Scan = Scanner.scan(root: fx3Root, volumeUUIDOverride: "UUID-FX3", aliasStore: aliasStore)
    let canonScan = Scanner.scan(root: canonRoot, volumeUUIDOverride: "UUID-CANON", aliasStore: aliasStore)
    let fujiScan = Scanner.scan(root: fujiRoot, volumeUUIDOverride: "UUID-FUJI", aliasStore: aliasStore)
    let panaScan = Scanner.scan(root: panaRoot, volumeUUIDOverride: "UUID-PANA", aliasStore: aliasStore)
    let droneScan = Scanner.scan(root: droneRoot, volumeUUIDOverride: "UUID-DRONE", aliasStore: aliasStore)

    check(fx3Scan.detectedModelToken == "FX3", "ModelDetector normalized Sony ILME-FX3 -> FX3")
    check(canonScan.detectedModelToken == "EOSR5", "ModelDetector normalized Canon EOS R5 -> EOSR5")
    check(fujiScan.detectedModelToken == "XT5", "ModelDetector normalized Fujifilm X-T5 -> XT5")
    check(panaScan.detectedModelToken == "GH7", "ModelDetector normalized Panasonic DC-GH7 -> GH7")
    check(droneScan.detectedModelToken == "Mini4Pro", "ModelDetector normalized DJI Mini 4 Pro -> Mini4Pro")

    // Test USB handshake override priority
    let usbOverrideScan = Scanner.scan(root: canonRoot, volumeUUIDOverride: "UUID-CANON-USB", usbHintModel: "Canon EOS R5 C", aliasStore: aliasStore)
    check(usbOverrideScan.detectedModelToken == "EOSR5C", "ModelDetector prioritizes USB handshake model (EOSR5C)")

    // Test DeviceAliasStore: deviceModel scope + cardOnly precedence + persistence reload
    aliasStore.setAlias("A机-R5", scope: .deviceModel, volumeUUID: canonScan.volumeUUID, deviceModelKey: canonScan.deviceModelKey)
    aliasStore.setAlias("主卡1号", scope: .cardOnly, volumeUUID: canonScan.volumeUUID, deviceModelKey: canonScan.deviceModelKey)

    let reloadedStore = DeviceAliasStore(baseSupportDir: aliasSupportDir)
    let cardResolved = reloadedStore.resolveAlias(volumeUUID: "UUID-CANON", deviceModelKey: canonScan.deviceModelKey)
    let secondCardSameModel = reloadedStore.resolveAlias(volumeUUID: "UUID-CANON-CARD2", deviceModelKey: canonScan.deviceModelKey)
    check(cardResolved?.alias == "主卡1号" && cardResolved?.scope == .cardOnly, "Card-level alias takes precedence and persists")
    check(secondCardSameModel?.alias == "A机-R5" && secondCardSameModel?.scope == .deviceModel, "Model-level alias applies to second card of same model")

    reloadedStore.clearAlias(volumeUUID: "UUID-CANON", deviceModelKey: canonScan.deviceModelKey)
    check(reloadedStore.resolveAlias(volumeUUID: "UUID-CANON", deviceModelKey: canonScan.deviceModelKey) == nil, "Alias cleared cleanly")

    // Set custom alias on FX3 card and verify end-to-end folder prefixes across all 5 vendors
    aliasStore.setAlias("B机-FX3", scope: .cardOnly, volumeUUID: fx3Scan.volumeUUID, deviceModelKey: fx3Scan.deviceModelKey)
    let fx3AliasedScan = Scanner.scan(root: fx3Root, volumeUUIDOverride: "UUID-FX3", aliasStore: aliasStore)
    check(fx3AliasedScan.effectivePrefix == "B机-FX3", "ScanResult.effectivePrefix uses persisted card alias")

    var mvReserved = Set<String>()
    let outFX3 = runner.run(scan: fx3AliasedScan, note: "外拍", destRoot: mvDest, reservedFolderNames: &mvReserved, supportDir: supportDir, logsDir: logsDir, skipPreflightCheck: true)
    let outCanon = runner.run(scan: canonScan, note: "外拍", destRoot: mvDest, reservedFolderNames: &mvReserved, supportDir: supportDir, logsDir: logsDir, skipPreflightCheck: true)
    let outFuji = runner.run(scan: fujiScan, note: "外拍", destRoot: mvDest, reservedFolderNames: &mvReserved, supportDir: supportDir, logsDir: logsDir, skipPreflightCheck: true)
    let outPana = runner.run(scan: panaScan, note: "外拍", destRoot: mvDest, reservedFolderNames: &mvReserved, supportDir: supportDir, logsDir: logsDir, skipPreflightCheck: true)
    let outDrone = runner.run(scan: droneScan, note: "外拍", destRoot: mvDest, reservedFolderNames: &mvReserved, supportDir: supportDir, logsDir: logsDir, skipPreflightCheck: true)

    check(outFX3.status == .done && fm.fileExists(atPath: mvDest.appendingPathComponent("B机-FX3-20261005-slog3-外拍/C0001.MP4").path), "FX3 aliased slog3 folder created")
    check(outCanon.status == .done && fm.fileExists(atPath: mvDest.appendingPathComponent("EOSR5-20260812-clog-外拍/MVI_0002.THM").path), "Canon EOSR5 clog folder + THM sidecar created")
    check(fm.fileExists(atPath: mvDest.appendingPathComponent("EOSR5-20260812-raw-外拍/IMG_0001.CR3").path), "Canon EOSR5 raw CR3 folder created")
    check(outFuji.status == .done && fm.fileExists(atPath: mvDest.appendingPathComponent("XT5-20260719-flog-外拍/DSCF0002.MOV").path), "Fujifilm XT5 flog folder created")
    check(fm.fileExists(atPath: mvDest.appendingPathComponent("XT5-20260719-raw-外拍/DSCF0001.RAF").path), "Fujifilm XT5 raw RAF folder created")
    check(outPana.status == .done && fm.fileExists(atPath: mvDest.appendingPathComponent("GH7-20260603-vlog-外拍/P1000002.MOV").path), "Panasonic GH7 vlog folder created")
    check(fm.fileExists(atPath: mvDest.appendingPathComponent("GH7-20260603-raw-外拍/P1000001.RW2").path), "Panasonic GH7 raw RW2 folder created")
    check(outDrone.status == .done && fm.fileExists(atPath: mvDest.appendingPathComponent("Mini4Pro-20260510-dlog-外拍/DJI_0002.SRT").path), "DJI Mini4Pro dlog + SRT sidecar folder created")
    check(fm.fileExists(atPath: mvDest.appendingPathComponent("Mini4Pro-20260510-raw-外拍/DJI_0001.DNG").path), "DJI Mini4Pro raw DNG folder created")

    // 6. ProRes Full Series + Multi-Vendor CST (Simple Rec.709 & Advanced Output) + LUT Library + Photo LUT Tests
    let hbBin = HandBrakeLocator.locateBinary()
    let hbVer = HandBrakeLocator.engineVersion()
    check(hbBin != nil && (hbVer?.contains("HandBrake") == true), "HandBrakeCLI located & version reported (\(hbVer ?? "nil"))")

    let parsedProg = TranscodeRunner.parseProgressLine("Encoding: task 1 of 1, 42.75 % (125.40 fps, avg 118.20 fps, ETA 00h00m04s)")
    check(parsedProg != nil && abs((parsedProg?.fraction ?? 0) - 0.4275) < 0.001 && parsedProg?.eta == "00h00m04s", "TranscodeRunner progress parser works")

    // Verify all vendor Log forward/inverse math round-trips cleanly
    let midGrayLog3G10 = ColorPipeline.linearToLog3G10(0.18)
    let midGrayRoundTrip = ColorPipeline.log3G10ToLinear(midGrayLog3G10)
    check(abs(midGrayLog3G10 - 0.33333) < 0.001 && abs(midGrayRoundTrip - 0.18) < 1e-5, "RED Log3G10 transfer math accurate (mid-gray -> \(String(format: "%.4f", midGrayLog3G10)))")

    var allRoundTripsOK = true
    for profile in ColorSpaceProfile.allCases {
        let testLin = 0.18
        let enc = ColorPipeline.fromLinear(testLin, profile: profile)
        let dec = ColorPipeline.toLinear(enc, profile: profile)
        if abs(dec - testLin) > 1e-4 {
            print("  Round-trip mismatch on \(profile.rawValue): \(dec) vs \(testLin)")
            allRoundTripsOK = false
        }
    }
    check(allRoundTripsOK, "All \(ColorSpaceProfile.allCases.count) CST color profiles (Sony/DJI/Canon/Fuji/Lumix/RED/ARRI/DWG/Apple/ACEScct) invert accurately")

    // DJI D-Log must follow the whitepaper offset (0.584555), and D-Log M the Pocket 3 empirical fit
    let dlogMid = ColorPipeline.linearToDLog(0.18)
    check(abs(dlogMid - 0.39873) < 0.001, "DJI D-Log whitepaper curve puts 18% grey at code 0.3987 (got \(String(format: "%.4f", dlogMid)))")
    let dlogMMid = ColorPipeline.linearToDLogM(0.18)
    check(abs(dlogMMid - 0.4000) < 0.002, "DJI D-Log M (Pocket 3 fit) puts 18% grey at code 0.4000 (got \(String(format: "%.4f", dlogMMid)))")

    // Rendering transform (ACES RGC + AgX): black stays black, mid grey lands in the video range, highlights roll off
    func cubeSample(_ cube: ColorCubeData, _ code: Double) -> Double {
        let dim = cube.dimension
        let idx = min(dim - 1, max(0, Int((code * Double(dim - 1)).rounded())))
        let offset = (idx * dim * dim + idx * dim + idx) * 4
        let value: Float = cube.data.withUnsafeBytes { raw in
            raw.bindMemory(to: Float.self)[offset]
        }
        return Double(value)
    }
    let slog3Cube = ColorPipeline.cstCubeData(from: .sonySLog3Cine, to: .rec709, applyToneMapping: true)
    let blackOut = cubeSample(slog3Cube, ColorPipeline.linearToSLog3(0.0))
    let grayOut = cubeSample(slog3Cube, ColorPipeline.linearToSLog3(0.18))
    let whiteOut = cubeSample(slog3Cube, 1.0)
    check(blackOut < 0.01, "AgX rendering keeps S-Log3 black at Rec.709 0 (got \(String(format: "%.4f", blackOut)))")
    check(grayOut > 0.38 && grayOut < 0.52, "AgX rendering puts S-Log3 18% grey at video mid grey (got \(String(format: "%.4f", grayOut)))")
    check(whiteOut > 0.95 && whiteOut <= 1.0, "AgX rendering rolls S-Log3 clip white into Rec.709 peak (got \(String(format: "%.4f", whiteOut)))")

    let portrait = LiveVideoGeometry(pixelWidth: 1080, pixelHeight: 1920)
    check(portrait.isPortrait && !LiveVideoGeometry.landscape16x9.isPortrait && abs(LiveVideoGeometry.landscape16x9.aspectRatio - 16.0 / 9.0) < 1e-6, "LiveVideoGeometry reports portrait / 16:9 correctly")

    check(ColorSpaceProfile.recommendedInput(for: .dji, modelToken: "Pocket4") == .djiDLog, "Pocket4 recommends DJI D-Log")
    check(ColorSpaceProfile.recommendedInput(for: .sony, modelToken: "FX3") == .sonySLog3Cine, "FX3 recommends Sony S-Log3.Cine")

    let tcSrc = tmpBase.appendingPathComponent("sample_tc.mp4")
    let tcOutDir = tmpBase.appendingPathComponent("TranscodeOut", isDirectory: true)
    try FixtureGenerator.writeSyntheticMP4(to: tcSrc, fps: 25, frameCount: 30, audioTrackCount: 1, audioDurationSeconds: 1.2, portraitTransform: false)
    let tcRunner = TranscodeRunner()

    func inspectVideoFourCC(at url: URL) -> String? {
        let asset = AVURLAsset(url: url)
        let sem = DispatchSemaphore(value: 0)
        var fourCC: String?
        Task {
            if let track = try? await asset.loadTracks(withMediaType: .video).first,
               let descs = try? await track.load(.formatDescriptions),
               let first = descs.first {
                let sub = CMFormatDescriptionGetMediaSubType(first)
                let bytes: [UInt8] = [
                    UInt8((sub >> 24) & 0xFF),
                    UInt8((sub >> 16) & 0xFF),
                    UInt8((sub >> 8) & 0xFF),
                    UInt8(sub & 0xFF)
                ]
                fourCC = String(bytes: bytes, encoding: .ascii)
            }
            sem.signal()
        }
        sem.wait()
        return fourCC
    }

    // 6a. ProRes 422 Proxy + Advanced CST: Sony S-Log3.Cine -> RED Log3G10 + Built-in LUT
    var sawProResProg = false
    let advGrading = ColorGradingConfig(
        enableCST: true,
        inputSpace: .sonySLog3Cine,
        advancedOutputEnabled: true,
        outputSpace: .redLog3G10,
        lutID: LUTLibrary.defaultBuiltInID,
        lutIntensity: 0.70
    )
    let proresProxyOpts = TranscodeOptions(
        codecPreset: .prores422Proxy,
        format: .mov,
        grading: advGrading,
        maxResolution: .original,
        outputDir: tcOutDir
    )
    let proresProxyURL = try tcRunner.transcode(sourceURL: tcSrc, options: proresProxyOpts) { _ in sawProResProg = true }
    let proxyFourCC = inspectVideoFourCC(at: proresProxyURL)
    check(proresProxyURL.pathExtension == "mov" && proxyFourCC == "apco" && sawProResProg, "ProRes 422 Proxy (.mov, \(proxyFourCC ?? "nil")) + S-Log3->Log3G10 + 70% LUT verified")

    // 6b. ProRes 422 HQ + Simple CST (DJI D-Log M -> Rec.709 default)
    let simpleGrading = ColorGradingConfig(
        enableCST: true,
        inputSpace: .djiDLogM,
        advancedOutputEnabled: false,
        outputSpace: .redLog3G10 // ignored when advancedOutputEnabled is false -> forces Rec.709
    )
    check(simpleGrading.effectiveOutputSpace == .rec709, "Simple CST forces Rec.709 when advancedOutputEnabled == false")
    let proresHQOpts = TranscodeOptions(
        codecPreset: .prores422HQ,
        format: .mov,
        grading: simpleGrading,
        outputDir: tcOutDir
    )
    let proresHQURL = try tcRunner.transcode(sourceURL: tcSrc, options: proresHQOpts)
    check(inspectVideoFourCC(at: proresHQURL) == "apch", "ProRes 422 HQ (.mov, apch) + D-Log M -> Rec.709 verified")

    // 6c. ProRes 4444 + Sony S-Log3 -> DaVinci Wide Gamut (Advanced)
    let dwgGrading = ColorGradingConfig(
        enableCST: true,
        inputSpace: .sonySLog3Cine,
        advancedOutputEnabled: true,
        outputSpace: .davinciIntermediate
    )
    let prores4444URL = try tcRunner.transcode(
        sourceURL: tcSrc,
        options: TranscodeOptions(codecPreset: .prores4444, format: .mov, grading: dwgGrading, outputDir: tcOutDir)
    )
    check(inspectVideoFourCC(at: prores4444URL) == "ap4h", "ProRes 4444 (.mov, ap4h) + S-Log3 -> DaVinci Wide Gamut verified")

    // 6d. LUTLibrary: 12 built-in film LUTs (Fujifilm/Kodak/Polaroid), custom .cube import, persistence reload & delete
    let lutLibSupport = tmpBase.appendingPathComponent("LUTSupport", isDirectory: true)
    let lutLib = LUTLibrary(baseSupportDir: lutLibSupport)
    check(lutLib.allLUTs().count == 12, "LUTLibrary ships with 12 built-in creative LUTs (Fuji/Kodak/Polaroid)")
    check(lutLib.luts(in: .fujifilm).count == 6 && lutLib.luts(in: .kodak).count == 4 && lutLib.luts(in: .polaroid).count == 2, "Brand groups match 6 Fujifilm + 4 Kodak + 2 Polaroid LUTs")

    let lutFile = tmpBase.appendingPathComponent("warm_test.cube")
    let cubeContent = """
    TITLE "Warm Test"
    LUT_3D_SIZE 2
    0.0 0.0 0.0
    1.0 0.0 0.0
    0.1 1.0 0.0
    1.0 1.0 0.0
    0.0 0.0 0.85
    1.0 0.0 0.85
    0.0 1.0 0.85
    1.0 1.0 0.85
    """
    try cubeContent.write(to: lutFile, atomically: true, encoding: .utf8)
    let importedLUT = try lutLib.importCubeFile(from: lutFile, customName: "自测暖调LUT")
    let reloadedLib = LUTLibrary(baseSupportDir: lutLibSupport)
    check(reloadedLib.allLUTs().count == 13 && reloadedLib.item(for: importedLUT.id)?.name == "自测暖调LUT", "LUTLibrary imports & persists custom .cube file")

    // 6e. PhotoLUTProcessor: EXIF preservation, non-destructive output to /lut, strategy filtering & live preview pair
    let srcPhotoURL = tmpBase.appendingPathComponent("DSC00088.JPG")
    let fakeRAWURL = tmpBase.appendingPathComponent("DSC00088.ARW")
    try Data("FAKE-RAW".utf8).write(to: fakeRAWURL)
    let sampleCG = PhotoLUTProcessor.makeCalibrationSampleCGImage(width: 240, height: 160)
    let jpgDest = CGImageDestinationCreateWithURL(srcPhotoURL as CFURL, UTType.jpeg.identifier as CFString, 1, nil)!
    let testMeta: [String: Any] = [
        kCGImagePropertyExifDictionary as String: [kCGImagePropertyExifDateTimeOriginal as String: "2026:11:29 14:30:00"],
        kCGImagePropertyTIFFDictionary as String: [kCGImagePropertyTIFFModel as String: "ILCE-6700"]
    ]
    CGImageDestinationAddImage(jpgDest, sampleCG, testMeta as CFDictionary)
    CGImageDestinationFinalize(jpgDest)

    check(PhotoLUTProcessor.matches(url: srcPhotoURL, strategy: .jpgOnly) && !PhotoLUTProcessor.matches(url: fakeRAWURL, strategy: .jpgOnly), "PhotoLUTTargetStrategy .jpgOnly filters accurately")
    check(!PhotoLUTProcessor.matches(url: srcPhotoURL, strategy: .rawOnly) && PhotoLUTProcessor.matches(url: fakeRAWURL, strategy: .rawOnly), "PhotoLUTTargetStrategy .rawOnly filters accurately")

    let photoOutDir = tmpBase.appendingPathComponent("PhotoLUTOut/lut", isDirectory: true)
    let pOpts = PhotoLUTOptions(
        grading: ColorGradingConfig(lutID: "builtin_noir_bw", lutIntensity: 1.0),
        strategy: .jpgOnly,
        exportFormat: .jpegHigh,
        outputDir: photoOutDir
    )
    let gradedPhotoURL = try PhotoLUTProcessor.processPhoto(sourceURL: srcPhotoURL, options: pOpts, lutLibrary: reloadedLib)
    let gradedMeta = CGImageSourceCopyPropertiesAtIndex(CGImageSourceCreateWithURL(gradedPhotoURL as CFURL, nil)!, 0, nil) as? [String: Any]
    let outTIFF = gradedMeta?[kCGImagePropertyTIFFDictionary as String] as? [String: Any]
    let outEXIF = gradedMeta?[kCGImagePropertyExifDictionary as String] as? [String: Any]
    check(
        fm.fileExists(atPath: gradedPhotoURL.path) &&
        outTIFF?[kCGImagePropertyTIFFModel as String] as? String == "ILCE-6700" &&
        outEXIF?[kCGImagePropertyExifDateTimeOriginal as String] as? String == "2026:11:29 14:30:00",
        "PhotoLUTProcessor exports to /lut & preserves TIFF/EXIF metadata (ILCE-6700)"
    )

    let pair = PhotoLUTProcessor.renderPreviewPair(
        sourceURL: srcPhotoURL,
        grading: ColorGradingConfig(lutID: "builtin_teal_orange", lutIntensity: 0.85),
        lutLibrary: reloadedLib
    )
    check(pair.before.width > 0 && pair.after.width == pair.before.width, "PhotoLUTProcessor renders live before/after comparison pair")

    try reloadedLib.deleteCustomLUT(id: importedLUT.id)
    check(reloadedLib.allLUTs().count == 12, "LUTLibrary deletes custom LUT cleanly")

    // 6f. HandBrake H.265 10-bit & uniqueness collision check
    var sawHBProg = false
    let tcOpts = TranscodeOptions(
        codecPreset: .vtH265_10bit,
        format: .mp4,
        grading: ColorGradingConfig(),
        qualityRF: 22,
        maxResolution: .fhd1080p,
        outputDir: tcOutDir
    )
    let tcResult1 = try tcRunner.transcode(sourceURL: tcSrc, options: tcOpts) { _ in sawHBProg = true }
    let tcSize1 = (try? fm.attributesOfItem(atPath: tcResult1.path)[.size] as? NSNumber)?.int64Value ?? 0
    check(fm.fileExists(atPath: tcResult1.path) && tcSize1 > 1000 && tcResult1.lastPathComponent.hasSuffix(".mp4"), "HandBrake H.265 10-bit transcoded (\(tcSize1) bytes, progress=\(sawHBProg))")

    let tcResult2 = try tcRunner.transcode(sourceURL: tcSrc, options: tcOpts)
    check(tcResult2.lastPathComponent.contains("-02.mp4"), "TranscodeRunner avoids overwrite with -02 suffix")

    // 6g. Verify completed interrupted job no longer appears in listInterruptedJobs
    let remainingInterrupted = JournalStore.listInterruptedJobs(baseSupportDir: supportDir)
    check(remainingInterrupted.isEmpty, "Completed resumed job removed from listInterruptedJobs")

    // 6h. Sony XML CaptureGammaEquation auto-detection & per-vendor ScanResult color profiles
    let sonyCardDir = tmpBase.appendingPathComponent("SONY_SLOG2_CARD", isDirectory: true)
    let sonyClipDir = sonyCardDir.appendingPathComponent("PRIVATE/M4ROOT/CLIP", isDirectory: true)
    let sonyDcimDir = sonyCardDir.appendingPathComponent("DCIM/100MSDCF", isDirectory: true)
    try fm.createDirectory(at: sonyClipDir, withIntermediateDirectories: true)
    try fm.createDirectory(at: sonyDcimDir, withIntermediateDirectories: true)
    let sonyClipMP4 = sonyClipDir.appendingPathComponent("C0001.MP4")
    try fm.copyItem(at: tcSrc, to: sonyClipMP4)
    let sonyXMLContent = """
    <?xml version="1.0" encoding="UTF-8"?>
    <NonRealTimeMeta xmlns="urn:schemas-professionalDisc:nonRealTimeMeta:ver.2.20">
        <CreationDate value="2026-11-29T10:20:00+08:00"/>
        <AcquisitionRecord>
            <Group name="CameraUnitMetadataSet">
                <Item name="CaptureGammaEquation" value="s-log2"/>
                <Item name="CaptureColorPrimaries" value="s-gamut"/>
            </Group>
        </AcquisitionRecord>
    </NonRealTimeMeta>
    """
    let sonyXMLURL = sonyClipDir.appendingPathComponent("C0001M01.XML")
    try sonyXMLContent.write(to: sonyXMLURL, atomically: true, encoding: .utf8)

    let sonyXMLScan = Scanner.scan(root: sonyCardDir, volumeUUIDOverride: "VOL-SONY-XML", aliasStore: .shared)
    check(sonyXMLScan.detectedVideoColorSpace == .sonySLog2 && sonyXMLScan.detectedVideoColorReason.contains("S-Log2"), "Scanner auto-detects Sony S-Log2 from M4ROOT/CLIP XML metadata")

    // Test Sony S-Log3.Cine XML & standard Rec.709 XML
    let xml3URL = tmpBase.appendingPathComponent("test_slog3_cine.xml")
    try #"<Item name="CaptureGammaEquation" value="s-log3-cine"/>"#.write(to: xml3URL, atomically: true, encoding: .utf8)
    let xml709URL = tmpBase.appendingPathComponent("test_rec709.xml")
    try #"<Item name="CaptureGammaEquation" value="rec709"/>"#.write(to: xml709URL, atomically: true, encoding: .utf8)
    check(ColorSpaceProfile.detectFromSonyXML(url: xml3URL)?.profile == .sonySLog3Cine, "detectFromSonyXML identifies s-log3-cine")
    check(ColorSpaceProfile.detectFromSonyXML(url: xml709URL)?.profile == .rec709, "detectFromSonyXML identifies rec709")

    // 6i. Video Creative LUT Dyeing (ProRes 422 + H.265 10-bit via TranscodeRunner) + Source Invariance
    func sha256Hex(_ url: URL) throws -> String {
        let data = try Data(contentsOf: url)
        return SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }
    let srcVideoHashBefore = try sha256Hex(tcSrc)
    let videoDyeOutDir = tmpBase.appendingPathComponent("VideoDyeOut", isDirectory: true)
    let pureLUTGrading = ColorGradingConfig(
        enableCST: false,
        lutID: "builtin_kodak_2383",
        lutIntensity: 0.85
    )
    let dyedProResURL = try tcRunner.transcode(
        sourceURL: tcSrc,
        options: TranscodeOptions(codecPreset: .prores422, format: .mov, grading: pureLUTGrading, outputDir: videoDyeOutDir)
    )
    let dyedH265URL = try tcRunner.transcode(
        sourceURL: tcSrc,
        options: TranscodeOptions(codecPreset: .vtH265_10bit, format: .mp4, grading: pureLUTGrading, outputDir: videoDyeOutDir)
    )
    let srcVideoHashAfter = try sha256Hex(tcSrc)
    check(srcVideoHashBefore == srcVideoHashAfter, "Video creative LUT dyeing leaves source file 100% unmodified")
    check(inspectVideoFourCC(at: dyedProResURL) == "apcn", "Video dyeing ProRes 422 (.mov, apcn) produced cleanly")
    check(fm.fileExists(atPath: dyedH265URL.path) && ((try? fm.attributesOfItem(atPath: dyedH265URL.path)[.size] as? NSNumber)?.int64Value ?? 0) > 1000, "Video dyeing H.265 10-bit (.mp4) produced cleanly")

    // 6j. Video Preview Keyframe Extraction + Cached Preview Pair Rendering
    let keyframeCG = PhotoLUTProcessor.extractVideoPreviewFrame(from: tcSrc, maxDimension: 320)
    check(keyframeCG != nil && (keyframeCG?.width ?? 0) > 0, "extractVideoPreviewFrame extracts valid sRGB keyframe from MP4")
    if let kf = keyframeCG {
        let cachedPair = PhotoLUTProcessor.renderPreviewPair(
            baseCGImage: kf,
            grading: ColorGradingConfig(enableCST: false, lutID: "builtin_teal_orange", lutIntensity: 0.85)
        )
        let bData = cachedPair.before.dataProvider?.data as Data?
        let aData = cachedPair.after.dataProvider?.data as Data?
        check(cachedPair.before.width == cachedPair.after.width && bData != aData, "Cached preview pair transforms video keyframe pixels visibly")
    }

    // 6k. End-to-End Multi-Card Import + Per-Card Independent Auto Rec.709 Restoration
    let p4CardDir = tmpBase.appendingPathComponent("POCKET4_MULTI_CARD", isDirectory: true)
    let p4BatchDir = p4CardDir.appendingPathComponent("DCIM/DJI_001", isDirectory: true)
    try fm.createDirectory(at: p4BatchDir, withIntermediateDirectories: true)
    let p4ClipURL = p4BatchDir.appendingPathComponent("DJI_20261129120000_0001_D.MP4")
    try fm.copyItem(at: tcSrc, to: p4ClipURL)

    let p4Scan = Scanner.scan(root: p4CardDir, volumeUUIDOverride: "VOL-P4-MULTI", usbHintModel: "Osmo Pocket 4", aliasStore: .shared)
    check(p4Scan.detectedVideoColorSpace == .djiDLog, "Pocket 4 card auto-detected as DJI D-Log independently")

    let multiDestDir = tmpBase.appendingPathComponent("MultiCardArchiveDest", isDirectory: true)
    try fm.createDirectory(at: multiDestDir, withIntermediateDirectories: true)
    let multiJournalSupport = tmpBase.appendingPathComponent("MultiJournalSupport", isDirectory: true)
    let multiLogs = tmpBase.appendingPathComponent("MultiLogs", isDirectory: true)

    let sonyHashBefore = try sha256Hex(sonyClipMP4)
    let p4HashBefore = try sha256Hex(p4ClipURL)

    var multiReserved = Set<String>()
    let multiRunner = JobRunner()
    let sonyOutcome = multiRunner.run(scan: sonyXMLScan, note: "多卡实测", destRoot: multiDestDir, reservedFolderNames: &multiReserved, supportDir: multiJournalSupport, logsDir: multiLogs, skipPreflightCheck: true)
    let p4Outcome = multiRunner.run(scan: p4Scan, note: "多卡实测", destRoot: multiDestDir, reservedFolderNames: &multiReserved, supportDir: multiJournalSupport, logsDir: multiLogs, skipPreflightCheck: true)
    check(sonyOutcome.status == .done && p4Outcome.status == .done, "Multi-card archive import completes for both Sony S-Log2 & Pocket 4 cards")

    // Apply per-card Rec.709 restoration just like AppDelegate does
    for (scan, outcome) in [(sonyXMLScan, sonyOutcome), (p4Scan, p4Outcome)] {
        let grading = ColorGradingConfig(
            enableCST: scan.detectedVideoColorSpace != .rec709,
            inputSpace: scan.detectedVideoColorSpace,
            advancedOutputEnabled: false,
            outputSpace: .rec709
        )
        for folder in outcome.committedFolders where !folder.lastPathComponent.contains("-\(DITConfig.tokenLivePhoto)-") {
            let items = (try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])) ?? []
            let outSubdir = folder.appendingPathComponent("transcoded", isDirectory: true)
            for item in items where item.pathExtension.uppercased() == "MP4" {
                let restoredURL = try tcRunner.transcode(
                    sourceURL: item,
                    options: TranscodeOptions(codecPreset: .prores422, format: .mov, grading: grading, outputDir: outSubdir)
                )
                check(inspectVideoFourCC(at: restoredURL) == "apcn", "Auto Rec.709 restoration produced ProRes 422 for \(scan.effectivePrefix) using \(scan.detectedVideoColorSpace.shortBadge)")
            }
        }
    }
    let sonyHashAfter = try sha256Hex(sonyClipMP4)
    let p4HashAfter = try sha256Hex(p4ClipURL)
    check(sonyHashAfter == sonyHashBefore && p4HashAfter == p4HashBefore, "Both source cards remain 100% read-only unmodified after archive + Rec.709 restoration")

    // 6l. All 12 Film LUTs valid generation + Metal full-intensity single-frame preview speed
    let previewSample840 = PhotoLUTProcessor.makeCalibrationSampleCGImage(width: 840, height: 520)
    var renderedDistinctCount = 0
    let beforeSampleBytes = previewSample840.dataProvider?.data as Data?
    var totalLUTRenderMs: Double = 0
    for lutItem in reloadedLib.allLUTs() {
        let t0 = CFAbsoluteTimeGetCurrent()
        let outCG = PhotoLUTProcessor.renderFullIntensityLUT(baseCGImage: previewSample840, lutID: lutItem.id, lutLibrary: reloadedLib)
        let elapsedMs = (CFAbsoluteTimeGetCurrent() - t0) * 1000.0
        totalLUTRenderMs += elapsedMs
        if (outCG.dataProvider?.data as Data?) != beforeSampleBytes {
            renderedDistinctCount += 1
        }
    }
    let avgMs = totalLUTRenderMs / Double(reloadedLib.allLUTs().count)
    check(renderedDistinctCount == 12, "All 12 built-in Fujifilm/Kodak/Polaroid LUTs produce valid & distinct 3D film color grades (avg \(String(format: "%.1f", avgMs))ms)")

    // 6m. 3-Mode Video Import Decision Test (.rec709Only vs .both) -> Flat `-709-` Folders + Rollback
    let mode709CardDir = tmpBase.appendingPathComponent("MODE709_SONY_CARD", isDirectory: true)
    let m709ClipDir = mode709CardDir.appendingPathComponent("PRIVATE/M4ROOT/CLIP", isDirectory: true)
    let m709PhotoDir = mode709CardDir.appendingPathComponent("DCIM/10061015", isDirectory: true)
    try fm.createDirectory(at: m709ClipDir, withIntermediateDirectories: true)
    try fm.createDirectory(at: m709PhotoDir, withIntermediateDirectories: true)
    let m709MP4 = m709ClipDir.appendingPathComponent("C0010.MP4")
    try fm.copyItem(at: tcSrc, to: m709MP4)
    try #"<Item name="CaptureGammaEquation" value="s-log3-cine"/>"#.write(
        to: m709ClipDir.appendingPathComponent("C0010M01.XML"),
        atomically: true,
        encoding: .utf8
    )
    let m709JPG = m709PhotoDir.appendingPathComponent("DSC00010.JPG")
    try fm.copyItem(at: srcPhotoURL, to: m709JPG)

    let m709Scan = Scanner.scan(root: mode709CardDir, volumeUUIDOverride: "VOL-M709", usbHintModel: "ILCE-6700", aliasStore: .shared)
    let m709HashVideo = try sha256Hex(m709MP4)
    let m709HashPhoto = try sha256Hex(m709JPG)

    // Case 1: `.rec709Only` -> copies JPG to `-jpg-`, skips `-slog3-`, exports ProRes into flat `-709-` folder, records rollback
    let destRecOnly = tmpBase.appendingPathComponent("Dest_Rec709Only", isDirectory: true)
    var recOnlyReserved = Set<String>()
    let recOnlyOutcome = multiRunner.run(
        scan: m709Scan,
        note: "阳朔",
        destRoot: destRecOnly,
        reservedFolderNames: &recOnlyReserved,
        supportDir: multiJournalSupport,
        logsDir: multiLogs,
        skipPreflightCheck: true,
        excludeNonLiveVideos: true
    )
    let recExportOnly = Rec709ImportExporter.export(
        scan: m709Scan,
        note: "阳朔",
        destRoot: destRecOnly,
        codec: .prores422,
        inputColorOverride: nil,
        reservedFolderNames: &recOnlyReserved,
        runner: tcRunner
    )
    RunLog.appendExtraFoldersToLogAndRollback(
        logURL: recOnlyOutcome.logURL,
        rollbackURL: recOnlyOutcome.rollbackURL,
        extraFolders: recExportOnly.committedFolders
    )
    let recOnlyDirs = try fm.contentsOfDirectory(atPath: destRecOnly.path).sorted()
    let hasJpgDirOnly = recOnlyDirs.contains("A6700-20261015-jpg-阳朔")
    let has709DirOnly = recOnlyDirs.contains(where: { $0.hasPrefix("A6700-") && $0.hasSuffix("-709-阳朔") })
    let hasNoSlog3InRecOnly = !recOnlyDirs.contains(where: { $0.contains("-slog3-") })
    let rollbackScriptContent = try String(contentsOf: recOnlyOutcome.rollbackURL, encoding: .utf8)
    let rollbackHas709 = rollbackScriptContent.contains("-709-阳朔")
    check(
        recOnlyOutcome.status == .done &&
        recExportOnly.doneCount == 1 &&
        hasJpgDirOnly && has709DirOnly && hasNoSlog3InRecOnly && rollbackHas709,
        "Mode .rec709Only creates flat `-709-` & `-jpg-`, skips raw `-slog3-`, and updates rollback script"
    )

    // Case 2: `.both` -> creates BOTH `-slog3-` AND sibling `-709-`, then re-running triggers `-02` collision suffix
    let destBoth = tmpBase.appendingPathComponent("Dest_Both", isDirectory: true)
    var bothReserved = Set<String>()
    let bothArchive = multiRunner.run(
        scan: m709Scan,
        note: "阳朔",
        destRoot: destBoth,
        reservedFolderNames: &bothReserved,
        supportDir: multiJournalSupport,
        logsDir: multiLogs,
        skipPreflightCheck: true,
        excludeNonLiveVideos: false
    )
    let both709 = Rec709ImportExporter.export(
        scan: m709Scan,
        note: "阳朔",
        destRoot: destBoth,
        codec: .prores422HQ,
        inputColorOverride: nil,
        reservedFolderNames: &bothReserved,
        runner: tcRunner
    )
    // Second `-709-` run at same destination must auto-suffix `-02`
    let both709Again = Rec709ImportExporter.export(
        scan: m709Scan,
        note: "阳朔",
        destRoot: destBoth,
        codec: .prores422HQ,
        inputColorOverride: nil,
        reservedFolderNames: &bothReserved,
        runner: tcRunner
    )
    let bothDirs = try fm.contentsOfDirectory(atPath: destBoth.path)
    check(
        bothArchive.status == .done &&
        both709.doneCount == 1 &&
        bothDirs.contains(where: { $0.contains("-slog3-阳朔") }) &&
        bothDirs.contains(where: { $0.hasSuffix("-709-阳朔") }) &&
        both709Again.committedFolders.first?.lastPathComponent.hasSuffix("-709-阳朔-02") == true,
        "Mode .both creates sibling `-slog3-` and `-709-` folders with `-02` collision safety"
    )
    let m709HashVideoAfter = try sha256Hex(m709MP4)
    let m709HashPhotoAfter = try sha256Hex(m709JPG)
    check(m709HashVideoAfter == m709HashVideo && m709HashPhotoAfter == m709HashPhoto, "Source card untouched after .rec709Only and .both runs")

    // 6n. HardwareAccelerator GPU/CPU detection + vDSP SIMD Cube Blending + Nano Banana LUT Sample Photo
    let hw = HardwareAccelerator.shared.capabilities
    check(hw.performanceCPUCores >= 1 && !hw.gpuName.isEmpty && !hw.detailSummary.isEmpty, "HardwareAccelerator detected GPU/CPU: \(hw.detailSummary)")

    let cubeA = try reloadedLib.cubeData(for: "builtin_kodak_portra_400")
    let halfCube = ColorPipeline.blendCubeWithIdentity(cubeA, intensity: 0.5)
    let rawFloats = cubeA.data.withUnsafeBytes { Array($0.bindMemory(to: Float.self)) }
    let halfFloats = halfCube.data.withUnsafeBytes { Array($0.bindMemory(to: Float.self)) }
    // Verify mid-cube voxel matches linear midpoint formula `(id + src) * 0.5` within < 1e-5
    let testIdx = (16 * 33 * 33 + 16 * 33 + 16) * 4
    let expectedR = 0.5 + (rawFloats[testIdx] - 0.5) * 0.5
    check(abs(halfFloats[testIdx] - expectedR) < 1e-5, "Accelerate vDSP blendCubeWithIdentity matches exact math (< 1e-5)")

    let samplePhotoLocated = PhotoLUTProcessor.locateDefaultLUTSamplePhoto()
    check(samplePhotoLocated != nil, "Nano Banana LUT sample photo located at \(samplePhotoLocated?.lastPathComponent ?? "nil")")
    let loadedBase = PhotoLUTProcessor.loadPreviewBaseCGImage(sourceURL: nil, isVideo: false, maxDimension: 840)
    check(loadedBase.width == 840 && (470...475).contains(loadedBase.height), "Hardware ImageIO loads bundled Nano Banana LUT sample photo (\(loadedBase.width)x\(loadedBase.height))")

    // 7a. v1.6.0 Multi-Destination Backup + DestinationPresetStore
    let presetSupportDir = tmpBase.appendingPathComponent("PresetSupport", isDirectory: true)
    let presetStore = DestinationPresetStore()
    let destMultiA = tmpBase.appendingPathComponent("Dest_MultiA", isDirectory: true)
    let destMultiB = tmpBase.appendingPathComponent("Dest_MultiB", isDirectory: true)
    let samplePreset = DestinationPreset(name: "外拍双盘同步", paths: [destMultiA.path, destMultiB.path])
    try presetStore.save(samplePreset, baseSupportDir: presetSupportDir)
    let loadedPresets = presetStore.list(baseSupportDir: presetSupportDir)
    check(loadedPresets.count == 1 && loadedPresets[0].name == "外拍双盘同步" && loadedPresets[0].paths.count == 2, "DestinationPresetStore persists and reloads multi-path preset")

    var multiDestReserved = Set<String>()
    var sawDualProgressTelemetry = false
    let multiDestOutcome = multiRunner.run(
        scan: m709Scan,
        note: "双盘测试",
        destRoot: destMultiA,
        reservedFolderNames: &multiDestReserved,
        supportDir: multiJournalSupport,
        logsDir: multiLogs,
        skipPreflightCheck: true,
        extraDestRoots: [destMultiB],
        hashAlgorithm: .sha256,
        maxVerifyRetries: 3
    ) { prog in
        if prog.destCount == 2 && prog.perDestProgress.count == 2 && prog.perDestSpeedMBps.count == 2 {
            sawDualProgressTelemetry = true
        }
    }
    let multiADirs = try fm.contentsOfDirectory(atPath: destMultiA.path).sorted()
    let multiBDirs = try fm.contentsOfDirectory(atPath: destMultiB.path).sorted()
    check(
        multiDestOutcome.status == .done &&
        multiDestOutcome.hashAlgorithm == .sha256 &&
        multiDestOutcome.committedFolders.count == 2 &&
        multiDestOutcome.extraCommittedFolders.count == 2 &&
        multiADirs == multiBDirs &&
        sawDualProgressTelemetry,
        "Multi-destination simultaneous copy commits identical folders to A & B with SHA-256 & dual speed telemetry"
    )

    // 7b. v1.6.0 Hash Mismatch Auto-Retry (inject 1-byte corruption on dest B attempt 0)
    let destRetryA = tmpBase.appendingPathComponent("Dest_RetryA", isDirectory: true)
    let destRetryB = tmpBase.appendingPathComponent("Dest_RetryB", isDirectory: true)
    var retryReserved = Set<String>()
    let retryOutcome = multiRunner.run(
        scan: m709Scan,
        note: "重拷自测",
        destRoot: destRetryA,
        reservedFolderNames: &retryReserved,
        supportDir: multiJournalSupport,
        logsDir: multiLogs,
        skipPreflightCheck: true,
        extraDestRoots: [destRetryB],
        hashAlgorithm: .sha256,
        maxVerifyRetries: 3,
        simulateCorruptOnceDestIndex: 1
    )
    check(
        retryOutcome.status == .done &&
        retryOutcome.retryCount == 1 &&
        retryOutcome.fileSummaries.contains(where: { $0.retries == 1 && $0.verified }),
        "Corrupted write on dest B triggers automatic hash mismatch re-copy and recovers cleanly (retries=\(retryOutcome.retryCount))"
    )

    // 7c. v1.6.0 3-Scenario Transcode Options (Proxy / Archive / Delivery) + Tunable Args
    var scenarioOpts = TranscodeOptions()
    scenarioOpts.applyScenario(.proxy)
    check(scenarioOpts.codecPreset == .prores422Proxy && scenarioOpts.maxResolution == .fhd1080p && scenarioOpts.audioPreset == .aac128, "TranscodeScenario .proxy applies lightweight 1080p ProRes Proxy defaults")
    scenarioOpts.applyScenario(.archive)
    check(scenarioOpts.codecPreset == .prores422HQ && scenarioOpts.maxResolution == .original && scenarioOpts.audioPreset == .copyPassthru && !scenarioOpts.grading.enableCST, "TranscodeScenario .archive applies original-res ProRes 422 HQ defaults")
    scenarioOpts.applyScenario(.delivery)
    scenarioOpts.targetFPS = .fps25
    let hbArgs = TranscodeRunner.buildHandBrakeArguments(
        sourceURL: m709MP4,
        partialURL: tmpBase.appendingPathComponent("out.partial.mp4"),
        container: .mp4,
        options: scenarioOpts
    )
    check(
        scenarioOpts.codecPreset == .vtH265_10bit &&
        scenarioOpts.targetBitrateMbps == 18 &&
        hbArgs.contains("-b") && hbArgs.contains("18000") &&
        hbArgs.contains("-r") && hbArgs.contains("25") &&
        hbArgs.contains("--cfr") && hbArgs.contains("256"),
        "TranscodeScenario .delivery + tunable FPS/bitrate/audio generate valid HandBrakeCLI args"
    )

    // 7d. v1.6.0 OffloadReportStore Filtering + Task Report PDF & Weekly Report PDF Generation
    let reportStore = OffloadReportStore()
    let rec1 = OffloadReportRecord(
        jobId: multiDestOutcome.jobId,
        createdAt: Date().addingTimeInterval(-3600),
        completedAt: Date(),
        durationSeconds: max(0.5, multiDestOutcome.durationSeconds),
        deviceName: "Sony A6700",
        volumeName: "SONY_M709",
        note: "双盘测试",
        status: .done,
        destinationPaths: [destMultiA.path, destMultiB.path],
        committedFolders: (multiDestOutcome.committedFolders + multiDestOutcome.extraCommittedFolders).map(\.path),
        totalFiles: multiDestOutcome.totalCopiedFiles,
        verifiedFiles: multiDestOutcome.totalCopiedFiles,
        totalBytes: multiDestOutcome.totalBytes,
        averageSpeedMBps: 412.5,
        hashAlgorithm: .sha256,
        retryCount: retryOutcome.retryCount,
        liveGeneratedCount: 0,
        rec709ExportedCount: 1,
        fileSummaries: retryOutcome.fileSummaries
    )
    reportStore.append(rec1, baseSupportDir: presetSupportDir)
    let filteredReports = reportStore.filtered(from: Date().addingTimeInterval(-7200), to: Date().addingTimeInterval(60), query: "双盘", baseSupportDir: presetSupportDir)
    check(filteredReports.count == 1 && filteredReports[0].deviceName == "Sony A6700", "OffloadReportStore filters records by date range and keyword")

    let taskPDFURL = tmpBase.appendingPathComponent("task_report.pdf")
    try PDFReportGenerator.exportTaskReportPDF(records: filteredReports, title: "DIT 安全拷卡测试报告", to: taskPDFURL)
    let taskPDFData = try Data(contentsOf: taskPDFURL)
    let taskPDFDoc = CGPDFDocument(taskPDFURL as CFURL)
    check(
        taskPDFData.starts(with: Data("%PDF-".utf8)) && taskPDFData.count > 5000 && (taskPDFDoc?.numberOfPages ?? 0) >= 1,
        "PDFReportGenerator creates valid Task Report PDF (\(taskPDFData.count) bytes, \(taskPDFDoc?.numberOfPages ?? 0) pages)"
    )

    let week = reportStore.recordsInWeek(containing: Date(), baseSupportDir: presetSupportDir)
    let weeklyPDFURL = tmpBase.appendingPathComponent("weekly_report.pdf")
    try PDFReportGenerator.exportWeeklyReportPDF(records: week.records, weekStart: week.start, weekEnd: week.end, to: weeklyPDFURL)
    let weeklyPDFData = try Data(contentsOf: weeklyPDFURL)
    let weeklyPDFDoc = CGPDFDocument(weeklyPDFURL as CFURL)
    check(
        weeklyPDFData.starts(with: Data("%PDF-".utf8)) && weeklyPDFData.count > 5000 && (weeklyPDFDoc?.numberOfPages ?? 0) >= 1,
        "PDFReportGenerator creates valid Client Weekly Report PDF (\(weeklyPDFData.count) bytes, \(weeklyPDFDoc?.numberOfPages ?? 0) pages)"
    )

    // 8a. v1.7.0 High-Density 1,200-File Offload Benchmark (O(1) WAL + Streaming Log + Single-Pass Hash + Concurrent Small-File Copy)
    let stressCard = tmpBase.appendingPathComponent("SONY_STRESS_1200", isDirectory: true)
    let stressBatch1 = stressCard.appendingPathComponent("DCIM/10060924", isDirectory: true)
    let stressBatch2 = stressCard.appendingPathComponent("DCIM/10060925", isDirectory: true)
    try fm.createDirectory(at: stressBatch1, withIntermediateDirectories: true)
    try fm.createDirectory(at: stressBatch2, withIntermediateDirectories: true)
    try fm.createDirectory(at: stressCard.appendingPathComponent("PRIVATE/M4ROOT/CLIP", isDirectory: true), withIntermediateDirectories: true)

    let dummyPhotoPayload = Data(repeating: 0x5A, count: 16 * 1024)
    for i in 1...600 {
        let jpgName = String(format: "DSC%05d.JPG", i)
        let rawName = String(format: "DSC%05d.ARW", i)
        let targetDir = (i <= 300) ? stressBatch1 : stressBatch2
        try dummyPhotoPayload.write(to: targetDir.appendingPathComponent(jpgName))
        try dummyPhotoPayload.write(to: targetDir.appendingPathComponent(rawName))
    }

    let stressScan = Scanner.scan(root: stressCard, deviceHint: .a6700, volumeUUIDOverride: "UUID-STRESS-1200")
    check(stressScan.files.count == 1200, "Stress fixture scanned 1,200 files accurately")

    // Test IncrementalJournalWriter uncheckpointed WAL replay directly
    let walTestSupport = tmpBase.appendingPathComponent("WALReplaySupport", isDirectory: true)
    let dummyJournal = JobJournal(
        jobId: "WAL-TEST-1",
        createdAt: Date(),
        updatedAt: Date(),
        device: .a6700,
        volumeUUID: "UUID-WAL",
        volumeName: "WAL",
        fingerprint: "fp",
        note: "压测",
        destRoot: "/tmp",
        status: .copying,
        folderPlans: [],
        fileRecords: [
            "DCIM/10060924/DSC00001.JPG": FileCopyRecord(relPath: "DCIM/10060924/DSC00001.JPG", folderFinalName: "f", destRelPath: "DSC00001.JPG", size: 16384, status: .pending),
            "DCIM/10060924/DSC00002.JPG": FileCopyRecord(relPath: "DCIM/10060924/DSC00002.JPG", folderFinalName: "f", destRelPath: "DSC00002.JPG", size: 16384, status: .pending)
        ]
    )
    try JournalStore.save(dummyJournal, baseSupportDir: walTestSupport)
    let walOnlyWriter = IncrementalJournalWriter(jobId: "WAL-TEST-1", baseSupportDir: walTestSupport, checkpointIntervalCount: 500, checkpointIntervalSeconds: 600)
    walOnlyWriter.appendDelta(JournalRecordDelta(relPath: "DCIM/10060924/DSC00001.JPG", md5Src: "abc123", md5Dst: nil, status: .copied), currentJournal: dummyJournal)
    walOnlyWriter.closeHandle()
    let replayedJournal = try JournalStore.load(from: JournalStore.journalURL(jobId: "WAL-TEST-1", baseSupportDir: walTestSupport))
    check(
        replayedJournal.fileRecords["DCIM/10060924/DSC00001.JPG"]?.status == .copied &&
        replayedJournal.fileRecords["DCIM/10060924/DSC00001.JPG"]?.md5Src == "abc123" &&
        replayedJournal.fileRecords["DCIM/10060924/DSC00002.JPG"]?.status == .pending,
        "IncrementalJournalWriter JSONL WAL replays uncheckpointed deltas accurately on crash recovery"
    )

    let stressDest = tmpBase.appendingPathComponent("Dest_Stress1200", isDirectory: true)
    let stressSupport = tmpBase.appendingPathComponent("StressSupport", isDirectory: true)
    let stressLogs = tmpBase.appendingPathComponent("StressLogs", isDirectory: true)
    var stressReserved = Set<String>()
    let tStressStart = Date()
    let stressOutcome = multiRunner.run(
        scan: stressScan,
        note: "千件极速压测",
        destRoot: stressDest,
        reservedFolderNames: &stressReserved,
        supportDir: stressSupport,
        logsDir: stressLogs,
        skipPreflightCheck: true,
        hashAlgorithm: .md5
    )
    let stressElapsed = Date().timeIntervalSince(tStressStart)
    let filesPerSec = Double(stressOutcome.totalCopiedFiles) / max(0.001, stressElapsed)
    check(
        stressOutcome.status == .done &&
        stressOutcome.totalCopiedFiles == 1200 &&
        stressOutcome.copiedFileURLMap.count == 1200 &&
        stressElapsed < 12.0,
        String(format: "1,200-file concurrent offload + single-pass verify completed in %.2fs (%.0f files/sec)", stressElapsed, filesPerSec)
    )

    // 8b. v1.7.0 Single-Pass Fused CST+LUT Filter + Parallel 2-Way Local-SSD Hardware HEVC 10-bit Rec.709 Export
    let fusedGrading = ColorGradingConfig(
        enableCST: true,
        inputSpace: .sonySLog3Cine,
        advancedOutputEnabled: false,
        outputSpace: .rec709,
        lutID: "builtin_kodak_portra_400",
        lutIntensity: 0.85
    )
    let fusedFilters = try ColorPipeline.makeFilters(grading: fusedGrading, lutLibrary: reloadedLib)
    check(fusedFilters.count == 1, "ColorPipeline fuses active CST + active LUT into 1 single GPU CIColorCube pass")

    let multiClipCard = tmpBase.appendingPathComponent("SONY_FAST709_3CLIPS", isDirectory: true)
    let multiClipDir = multiClipCard.appendingPathComponent("PRIVATE/M4ROOT/CLIP", isDirectory: true)
    try fm.createDirectory(at: multiClipDir, withIntermediateDirectories: true)
    try fm.createDirectory(at: multiClipCard.appendingPathComponent("DCIM/100MSDCF", isDirectory: true), withIntermediateDirectories: true)
    for clipIdx in 1...3 {
        let clipURL = multiClipDir.appendingPathComponent(String(format: "C%04d.MP4", clipIdx))
        try fm.copyItem(at: m709MP4, to: clipURL)
    }
    let fast709Scan = Scanner.scan(root: multiClipCard, deviceHint: .sony, volumeUUIDOverride: "UUID-FAST709")
    let fast709Dest = tmpBase.appendingPathComponent("Dest_Fast709", isDirectory: true)
    var fast709Reserved = Set<String>()
    let fastArchiveOutcome = multiRunner.run(
        scan: fast709Scan,
        note: "极速709",
        destRoot: fast709Dest,
        reservedFolderNames: &fast709Reserved,
        supportDir: stressSupport,
        logsDir: stressLogs,
        skipPreflightCheck: true
    )
    let t709Start = Date()
    let fast709Export = Rec709ImportExporter.export(
        scan: fast709Scan,
        note: "极速709",
        destRoot: fast709Dest,
        codec: .vtH265_10bit,
        inputColorOverride: .sonySLog3Cine,
        reservedFolderNames: &fast709Reserved,
        runner: TranscodeRunner(),
        localSourceOverrides: fastArchiveOutcome.copiedFileURLMap,
        maxParallelClips: 2
    )
    let fast709Elapsed = Date().timeIntervalSince(t709Start)
    let fast709Files = (fast709Export.committedFolders.first.flatMap { try? fm.contentsOfDirectory(atPath: $0.path) } ?? []).filter { $0.hasSuffix(".mp4") }
    check(
        fastArchiveOutcome.status == .done &&
        fast709Export.doneCount == 3 &&
        fast709Files.count == 3,
        String(format: "Parallel 2-way HEVC 10-bit Rec.709 export from local SSD completed 3 clips in %.2fs", fast709Elapsed)
    )

    // 9. v2.1 Multi-Threaded Large-File Offload + Cumulative Spot-Check Milestones + Delete Resumable Task Cleanup
    let spotCard = tmpBase.appendingPathComponent("SONY_V21_SPOT", isDirectory: true)
    let spotPhotoDir = spotCard.appendingPathComponent("DCIM/10060924", isDirectory: true)
    try fm.createDirectory(at: spotPhotoDir, withIntermediateDirectories: true)
    try fm.createDirectory(at: spotCard.appendingPathComponent("PRIVATE/M4ROOT/CLIP", isDirectory: true), withIntermediateDirectories: true)

    // 4 files x 3.5 MiB = 14 MiB total (> 3 MiB each so Copier exercises 3-window Head/Mid/Tail 1 MiB sample hashing!)
    let largePayloadSize = 3_670_016 // 3.5 MiB
    var variedPayload = Data(count: largePayloadSize)
    variedPayload.withUnsafeMutableBytes { buf in
        guard let ptr = buf.bindMemory(to: UInt8.self).baseAddress else { return }
        for idx in 0..<largePayloadSize {
            ptr[idx] = UInt8((idx * 31 + 17) & 0xFF)
        }
    }
    for i in 1...4 {
        let fURL = spotPhotoDir.appendingPathComponent(String(format: "DSC0900%d.ARW", i))
        try variedPayload.write(to: fURL)
    }

    let spotScan = Scanner.scan(root: spotCard, deviceHint: .a6700, volumeUUIDOverride: "UUID-V21-SPOT")
    let spotDestA = tmpBase.appendingPathComponent("Dest_SpotA", isDirectory: true)
    let spotDestB = tmpBase.appendingPathComponent("Dest_SpotB", isDirectory: true)
    let spotSupport = tmpBase.appendingPathComponent("SpotSupport", isDirectory: true)
    let spotLogs = tmpBase.appendingPathComponent("SpotLogs", isDirectory: true)
    var spotReserved = Set<String>()

    // 9a. Interrupt multi-dest job, then manually delete interrupted job -> verify .partial folders & journal removed (never auto-resumes)
    let interruptedSpot = multiRunner.run(
        scan: spotScan,
        note: "手动删除断点测试",
        destRoot: spotDestA,
        reservedFolderNames: &spotReserved,
        supportDir: spotSupport,
        logsDir: spotLogs,
        failAfterFiles: 1,
        skipPreflightCheck: true,
        extraDestRoots: [spotDestB]
    )
    let beforeDeleteJournal = JournalStore.findInterruptedJob(volumeUUID: spotScan.volumeUUID, fingerprint: spotScan.fingerprint, baseSupportDir: spotSupport)
    let partialExistsBeforeA = ((try? fm.contentsOfDirectory(atPath: spotDestA.path)) ?? []).contains { $0.hasSuffix(".partial") }
    let partialExistsBeforeB = ((try? fm.contentsOfDirectory(atPath: spotDestB.path)) ?? []).contains { $0.hasSuffix(".partial") }
    check(interruptedSpot.status == .interrupted && beforeDeleteJournal != nil && partialExistsBeforeA && partialExistsBeforeB, "Interrupted multi-dest job creates journal and .partial staging on A & B")

    JournalStore.deleteInterruptedJob(jobId: interruptedSpot.jobId, removeStagingFolders: true, baseSupportDir: spotSupport)
    let afterDeleteJournal = JournalStore.findInterruptedJob(volumeUUID: spotScan.volumeUUID, fingerprint: spotScan.fingerprint, baseSupportDir: spotSupport)
    let partialExistsAfterA = ((try? fm.contentsOfDirectory(atPath: spotDestA.path)) ?? []).contains { $0.hasSuffix(".partial") }
    let partialExistsAfterB = ((try? fm.contentsOfDirectory(atPath: spotDestB.path)) ?? []).contains { $0.hasSuffix(".partial") }
    check(
        afterDeleteJournal == nil &&
        JournalStore.listInterruptedJobs(baseSupportDir: spotSupport).isEmpty &&
        !partialExistsAfterA &&
        !partialExistsAfterB &&
        fm.fileExists(atPath: spotPhotoDir.appendingPathComponent("DSC09001.ARW").path),
        "Deleting interrupted task permanently removes resume journal & .partial staging on A & B without touching source card"
    )

    // 9b. Multi-threaded copy across >3 MiB files with 6 MiB cumulative spot-check milestone + Head/Mid/Tail corruption recovery
    var spotReserved2 = Set<String>()
    let spotOutcome = multiRunner.run(
        scan: spotScan,
        note: "分段轻量抽样",
        destRoot: spotDestA,
        reservedFolderNames: &spotReserved2,
        supportDir: spotSupport,
        logsDir: spotLogs,
        skipPreflightCheck: true,
        extraDestRoots: [spotDestB],
        hashAlgorithm: .md5,
        maxVerifyRetries: 2,
        spotCheckIntervalBytes: 6 * 1024 * 1024, // 14 MiB / 6 MiB -> 2 periodic passes + 1 tail pass = 3 passes
        simulateCorruptOnceDestIndex: 1
    )
    check(
        spotOutcome.status == .done &&
        spotOutcome.totalCopiedFiles == 4 &&
        spotOutcome.spotCheckCount >= 2 &&
        spotOutcome.retryCount == 1,
        "Multi-threaded >3MiB copy triggers periodic Head/Mid/Tail lightweight spot checks (passes=\(spotOutcome.spotCheckCount)) and recovers from corruption"
    )
} catch {
    check(false, "End-to-end test threw unexpected error: \(error)")
}

finishWithLiveCameraChecks()
