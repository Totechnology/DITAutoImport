import Foundation
import AppKit
import SwiftUI
import DITCore

@MainActor
func renderSnapshot(_ state: AppState, to filePath: String) -> Bool {
    let view = MainWindowView(state: state).frame(width: 1080, height: 690)
    let renderer = ImageRenderer(content: view)
    renderer.scale = 2.0
    guard let cg = renderer.cgImage,
          let png = NSBitmapImageRep(cgImage: cg).representation(using: .png, properties: [:]) else {
        return false
    }
    try? png.write(to: URL(fileURLWithPath: filePath))
    print("PREVIEW \(cg.width)x\(cg.height) -> \(filePath)")
    return true
}

@MainActor
func runVerifyGUIAssetsIfRequested() -> Never? {
    let args = CommandLine.arguments
    guard args.contains("--verify-gui-assets") else {
        return nil
    }

    let fonts = FontManager.verifyAllLoaded()
    var ok = fonts.count == DITFontWeight.allCases.count
    for (weight, psName) in fonts {
        print("FONT \(weight) -> \(psName)")
        if !psName.lowercased().contains("googlesans") {
            ok = false
        }
    }

    for name in DITAssets.expectedAssetNames {
        if let img = DITAssets.image(named: name), img.size.width > 0, img.size.height > 0 {
            print("ASSET \(name) -> \(Int(img.size.width))x\(Int(img.size.height))")
        } else {
            fputs("MISSING ASSET \(name)\n", stderr)
            ok = false
        }
    }

    if let hb = HandBrakeLocator.engineVersion() {
        print("HANDBRAKE -> \(hb)")
    } else {
        fputs("MISSING HandBrakeCLI\n", stderr)
        ok = false
    }

    if let idx = args.firstIndex(of: "--render-preview"), idx + 1 < args.count {
        _ = NSApplication.shared
        let target = args[idx + 1]

        let pocketScan = ScanResult(
            device: .pocket4,
            vendor: .dji,
            detectedModelRaw: "OsmoPocket4",
            detectedModelToken: "Pocket4",
            customAlias: nil,
            detectedVideoColorSpace: .djiDLogM,
            detectedVideoColorReason: "设备识别：D-Log M",
            rootPath: "/Volumes/POCKET4",
            volumeUUID: "PREVIEW-POCKET4",
            volumeName: "POCKET4",
            totalCapacityBytes: 64_000_000_000,
            files: [
                SourceFile(relPath: "DCIM/DJI_001/DJI_20260404153000_0001_D.MP4", fileName: "DJI_20260404153000_0001_D.MP4", size: 18_000_000, mtime: Date(), category: .livephoto, shootDate: "20260404", isLivePrimaryMP4: true),
                SourceFile(relPath: "DCIM/DJI_001/DJI_20260404153500_0002_D.MP4", fileName: "DJI_20260404153500_0002_D.MP4", size: 220_000_000, mtime: Date(), category: .dlog, shootDate: "20260404", isLivePrimaryMP4: false),
                SourceFile(relPath: "DCIM/DJI_001/DJI_20260404154000_0003.JPG", fileName: "DJI_20260404154000_0003.JPG", size: 9_000_000, mtime: Date(), category: .jpg, shootDate: "20260404")
            ],
            skipped: [],
            warnings: [],
            batches: ["DJI_001"],
            fingerprint: "preview-pocket4"
        )

        let canonScan = ScanResult(
            device: .canon,
            vendor: .canon,
            detectedModelRaw: "Canon EOS R5",
            detectedModelToken: "EOSR5",
            customAlias: "A机-R5",
            detectedVideoColorSpace: .canonCLog3,
            detectedVideoColorReason: "设备识别：C-Log3",
            rootPath: "/Volumes/CANON_DC",
            volumeUUID: "PREVIEW-CANON",
            volumeName: "EOS_DIGITAL",
            totalCapacityBytes: 128_000_000_000,
            files: [
                SourceFile(relPath: "DCIM/100CANON/IMG_0001.CR3", fileName: "IMG_0001.CR3", size: 48_000_000, mtime: Date(), category: .raw, shootDate: "20260924"),
                SourceFile(relPath: "DCIM/100CANON/IMG_0001.JPG", fileName: "IMG_0001.JPG", size: 12_000_000, mtime: Date(), category: .jpg, shootDate: "20260924"),
                SourceFile(relPath: "DCIM/100CANON/MVI_0002.MP4", fileName: "MVI_0002.MP4", size: 95_000_000, mtime: Date(), category: .clog, shootDate: "20260924")
            ],
            skipped: [],
            warnings: [],
            batches: ["100CANON"],
            fingerprint: "preview-canon"
        )

        let resumableSample = [
            JobJournal(
                jobId: "PREVIEW-RESUME-1",
                createdAt: Date().addingTimeInterval(-1200),
                updatedAt: Date().addingTimeInterval(-600),
                device: .sony,
                deviceDisplayName: "Sony FX3",
                volumeUUID: "WAIT-FX3",
                volumeName: "FX3_CARD_A",
                fingerprint: "fx3-fp",
                note: "阳朔夜拍",
                destRoot: "/Volumes/Archive_SSD/2026_Import",
                status: .interrupted,
                folderPlans: [],
                fileRecords: [
                    "a.mp4": FileCopyRecord(relPath: "a.mp4", folderFinalName: "f", destRelPath: "a.mp4", size: 100, status: .copied),
                    "b.mp4": FileCopyRecord(relPath: "b.mp4", folderFinalName: "f", destRelPath: "b.mp4", size: 100, status: .pending)
                ]
            )
        ]

        let historySample = [
            TaskHistoryEntry(timestamp: Date(), deviceName: "A机-R5", note: "阳朔漓江", resultText: "完成（256文件）+ 照片LUT 18张", status: .done)
        ]

        let previewDestURL = URL(fileURLWithPath: "/Volumes/Archive_SSD/2026_Import", isDirectory: true)

        if target.lowercased().hasSuffix(".png") {
            let state = AppState()
            state.isSnapshotPreview = true
            state.destURL = previewDestURL
            state.noteText = "阳朔"
            state.recognizedScans = [pocketScan]
            state.selectedScanPaths = ["/Volumes/POCKET4"]
            state.autoTranscodeOnImport = true
            state.importTranscodeCodec = .prores422HQ
            state.importVideoColorOverride = nil
            state.resumableJobs = resumableSample
            state.history = historySample
            if !renderSnapshot(state, to: target) { ok = false }
        } else {
            // 1. Disconnected Product Carousel + Persistent Resumable Job + Inline Disabled Reason Hint
            let s1 = AppState()
            s1.isSnapshotPreview = true
            s1.destURL = previewDestURL
            s1.activeTab = .ditImport
            s1.resumableJobs = resumableSample
            s1.history = []
            if !renderSnapshot(s1, to: "\(target)/v14_tab1_disconnected.png") { ok = false }

            // 2. Single Pocket 4 Connected + Auto Rec.709 Video Restoration (Zero Photo LUT / CST clutter)
            let s2 = AppState()
            s2.isSnapshotPreview = true
            s2.destURL = previewDestURL
            s2.activeTab = .ditImport
            s2.noteText = "阳朔"
            s2.recognizedScans = [pocketScan]
            s2.selectedScanPaths = ["/Volumes/POCKET4"]
            s2.autoTranscodeOnImport = true
            s2.importTranscodeCodec = .prores422
            s2.importVideoColorOverride = nil
            s2.resumableJobs = resumableSample
            s2.history = historySample
            s2.statusMessage = "Pocket 4 已接入 · 检测到视频自动匹配 D-Log M → Rec.709"
            if !renderSnapshot(s2, to: "\(target)/v14_tab1_connected_709.png") { ok = false }

            // 3. Multiple Connected Devices + Multi-Card Independent Auto Color Match
            let s3 = AppState()
            s3.isSnapshotPreview = true
            s3.destURL = previewDestURL
            s3.activeTab = .ditImport
            s3.noteText = "阳朔"
            s3.recognizedScans = [canonScan, pocketScan]
            s3.selectedScanPaths = ["/Volumes/CANON_DC", "/Volumes/POCKET4"]
            s3.autoTranscodeOnImport = true
            s3.importTranscodeCodec = .prores422HQ
            s3.importVideoColorOverride = nil
            s3.isJobRunning = true
            s3.currentStage = .verifying
            s3.copiedCount = 6
            s3.totalFiles = 6
            s3.verifiedCount = 4
            s3.liveTotal = 1
            s3.statusMessage = "MD5 校验中：4/6"
            s3.history = historySample
            if !renderSnapshot(s3, to: "\(target)/v14_tab1_multidevice.png") { ok = false }

            // 4. Tab 2 Technical Transcode & CST Restoration (Zero LUT clutter, Unified Braun Controls)
            let s4 = AppState()
            s4.isSnapshotPreview = true
            s4.activeTab = .transcode
            s4.selectedTranscodeCategory = .prores
            s4.transcodeOptions.selectCodecPreset(.prores422HQ)
            s4.transcodeOptions.grading = ColorGradingConfig(
                enableCST: true,
                inputSpace: .sonySLog3Cine,
                advancedOutputEnabled: true,
                outputSpace: .redLog3G10,
                lutID: nil
            )
            s4.transcodeItems = [
                TranscodeQueueItem(sourceURL: URL(fileURLWithPath: "/Volumes/SONY_FX3/C0001.MP4"), fileSizeBytes: 2_450_000_000, status: .running, progress: 0.62),
                TranscodeQueueItem(sourceURL: URL(fileURLWithPath: "/Volumes/POCKET4/DJI_20260404153500_0002_D.MP4"), fileSizeBytes: 420_000_000, status: .done, progress: 1.0),
                TranscodeQueueItem(sourceURL: URL(fileURLWithPath: "/Volumes/CANON_DC/MVI_0002.MP4"), fileSizeBytes: 1_280_000_000, status: .pending, progress: 0.0)
            ]
            s4.isTranscoding = true
            s4.transcodeOverallProgress = 0.62
            s4.transcodeOverallText = "[1/3] 正在转码 C0001.MP4 (ProRes 422 HQ · S-Log3.Cine→Log3G10)..."
            s4.transcodeFPS = 96.4
            s4.transcodeETA = "00m18s"
            if !renderSnapshot(s4, to: "\(target)/v14_tab2_restore_cst.png") { ok = false }

            // 5. Tab 3 Creative LUT Studio - Photo Dyeing Mode
            let s5 = AppState()
            s5.isSnapshotPreview = true
            s5.activeTab = .lutStudio
            s5.dyeMediaMode = .photo
            s5.dyeLUTID = LUTLibrary.defaultBuiltInID
            s5.dyeLUTIntensity = 0.85
            s5.photoLUTStrategy = .bothJPGAndRAW
            s5.photoLUTItems = [
                PhotoLUTQueueItem(sourceURL: URL(fileURLWithPath: "/Volumes/A6700/DCIM/DSC00001.JPG"), fileSizeBytes: 14_200_000, status: .done),
                PhotoLUTQueueItem(sourceURL: URL(fileURLWithPath: "/Volumes/A6700/DCIM/DSC00001.ARW"), fileSizeBytes: 54_800_000, status: .running),
                PhotoLUTQueueItem(sourceURL: URL(fileURLWithPath: "/Volumes/CANON_DC/DCIM/IMG_0002.CR3"), fileSizeBytes: 49_300_000, status: .pending)
            ]
            s5.isProcessingPhotos = true
            s5.photoLUTProgress = 0.50
            s5.photoLUTStatusText = "[2/3] 正在解 RAW 并套用 Kodak 2383 暖调胶片 (85%)..."
            if !renderSnapshot(s5, to: "\(target)/v14_tab3_photo_dye.png") { ok = false }

            // 6. Tab 3 Creative LUT Studio - Video Dyeing Mode
            let s6 = AppState()
            s6.isSnapshotPreview = true
            s6.activeTab = .lutStudio
            s6.dyeMediaMode = .video
            s6.dyeLUTID = "builtin_teal_orange"
            s6.dyeLUTIntensity = 0.85
            s6.videoDyeCodec = .prores422HQ
            s6.videoDyeContainer = .mov
            s6.videoDyeItems = [
                TranscodeQueueItem(sourceURL: URL(fileURLWithPath: "/Volumes/FX3_CARD/C0012.MP4"), fileSizeBytes: 1_820_000_000, status: .done, progress: 1.0),
                TranscodeQueueItem(sourceURL: URL(fileURLWithPath: "/Volumes/POCKET4/DJI_0008.MP4"), fileSizeBytes: 640_000_000, status: .running, progress: 0.45),
                TranscodeQueueItem(sourceURL: URL(fileURLWithPath: "/Volumes/CANON_DC/MVI_0005.MP4"), fileSizeBytes: 910_000_000, status: .pending, progress: 0.0)
            ]
            s6.isProcessingVideoDye = true
            s6.videoDyeProgress = 0.48
            s6.videoDyeStatusText = "[2/3] 正在染色 DJI_0008.MP4 (青橙电影感 85%)..."
            s6.videoDyeFPS = 88.2
            s6.videoDyeETA = "00m21s"
            if !renderSnapshot(s6, to: "\(target)/v14_tab3_video_dye.png") { ok = false }
        }
    }

    if ok {
        print("GUI ASSETS OK")
        exit(0)
    } else {
        fputs("GUI ASSETS FAILED\n", stderr)
        exit(1)
    }
}

func runHeadlessIfRequested() -> Never? {
    let args = CommandLine.arguments
    guard let idx = args.firstIndex(of: "--headless-import") else {
        return nil
    }

    func argValue(_ flag: String) -> String? {
        guard let i = args.firstIndex(of: flag), i + 1 < args.count else { return nil }
        return args[i + 1]
    }

    guard idx + 1 < args.count,
          let note = argValue("--note"),
          let destPath = argValue("--dest") else {
        fputs("用法: DITAutoImport --headless-import <源目录> --note <备注> --dest <目标目录> [--device-name <设备名>] [--fail-after N]\n", stderr)
        exit(1)
    }

    let srcURL = URL(fileURLWithPath: args[idx + 1], isDirectory: true)
    let destURL = URL(fileURLWithPath: destPath, isDirectory: true)
    let failAfter = argValue("--fail-after").flatMap { Int($0) }
    let deviceNameOverride = argValue("--device-name")

    let device = DeviceIdentifier.identify(root: srcURL)
    guard device != .unknown else {
        fputs("错误: 无法识别源目录设备类型: \(srcURL.path)\n", stderr)
        exit(1)
    }

    let scan = Scanner.scan(root: srcURL, deviceHint: device, aliasStore: .shared)
    let pre = Preflight.check(scans: [scan], destRoot: destURL)
    if !pre.ok {
        fputs("预检拒绝: \(pre.rejectionReason ?? "未知原因")\n", stderr)
        exit(1)
    }

    let resuming = JournalStore.findInterruptedJob(volumeUUID: scan.volumeUUID, fingerprint: scan.fingerprint)
    var reserved = Set<String>()
    let runner = JobRunner()
    let outcome = runner.run(
        scan: scan,
        note: note,
        destRoot: destURL,
        reservedFolderNames: &reserved,
        resumingJournal: resuming,
        deviceNameOverride: deviceNameOverride,
        failAfterFiles: failAfter
    )

    switch outcome.status {
    case .done:
        print("DONE jobId=\(outcome.jobId) files=\(outcome.totalCopiedFiles) live=\(outcome.liveGeneratedCount) log=\(outcome.logURL.path)")
        exit(0)
    case .interrupted:
        fputs("INTERRUPTED jobId=\(outcome.jobId) reason=\(outcome.errorMessage ?? "")\n", stderr)
        exit(2)
    default:
        fputs("FAILED jobId=\(outcome.jobId) reason=\(outcome.errorMessage ?? "")\n", stderr)
        exit(1)
    }
}

MainActor.assumeIsolated {
    _ = runVerifyGUIAssetsIfRequested()
}
_ = runHeadlessIfRequested()

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.run()
