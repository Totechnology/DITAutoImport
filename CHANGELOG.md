# Changelog

## [1.5.0] - 2026-11-30
### Added
- **Modal 3-Mode Import Decision & Dedicated `-709-` Sibling Folder**:
  - Primary CTA renamed cleanly to **`导入`**; when cards contain regular videos, clicking `导入` opens a tactile confirmation modal offering: **1. `仅导出原片（默认）`**、**2. `仅导出还原 Rec.709`（跳过 Log 原片直出 `-709-`）**、**3. `原片与 Rec.709 两者都出`**.
  - Restored videos export into standalone sibling folders `{Device}-{YYYYMMDD}-709-{Note}` using strict `.partial` staging, atomic commit, `-02` collision safety, and rollback script registration (`Rec709ImportExporter`).
- **Top Centered Brand Header**: Centered the optical-lens AppIcon at the top of the window flanked by a Braun precision calibration UI module on the left and a calligraphic (`Snell Roundhand`) `DIT Auto Import` signature on the right.
- **Redesigned Fixed-Canvas `LUT` Studio (`12` Built-in Film Simulations)**:
  - Expanded built-in 33³ LUT library to **12** film stocks: **Fujifilm (6)** (`Classic Neg`, `Classic Chrome`, open-source `Eterna`, `Velvia 50`, `Pro 400H`, `ACROS 100`), **Kodak (4)** (`Portra 400`, `Kodak 2383`, `Gold 200`, `CineStill 800T`), and **Polaroid (2)** (`SX-70`, `Polaroid 600`), with brand filter pills and custom `.cube` support.
  - Replaced tab-switched compare buttons with an interactive **real-time swipe split canvas**, an instant **「按住看原图」** hold-to-compare button, and a **locked fixed-geometry workstation** unaffected by window resizing.
  - Added **120fps preview acceleration**: shared Metal `CIContext` + background LUT cube prewarming + hardware `ImageIO` thumbnail decoding + GPU layer opacity intensity blending + Nano Banana default reference photo (`Resources/Assets/lut_sample_photo.png`).
- **Global GPU & CPU Hardware Acceleration (`HardwareAccelerator`)**:
  - Automatically detects Metal GPU (`MTLDevice`), CPU performance cores, and VideoToolbox hardware encoders at startup and displays the active accelerator badge in the header & transcode engine card.
  - Rewrote LUT intensity blending (`ColorPipeline.blendCubeWithIdentity`) using **Accelerate `vDSP`** SIMD vector operations, parallelized 33³ LUT cube generation across performance cores, parallelized MD5 import verification (`JobRunner`), and parallelized batch photo LUT rendering (`AppDelegate`).
- **120fps In-Window `BraunDropdownHost` & Header-Only Window Drag**:
  - Replaced native `NSPopover` dropdowns with a zero-latency in-window GPU overlay (`BraunDropdownHost` + `BraunDropdownManager`).
  - Disabled `isMovableByWindowBackground` so dragging the LUT compare swipe canvas or sliders never drags the window; window movement is bound cleanly to the top brand header / titlebar (`WindowDragHandleView`).
  - Removed the duplicate 3-dot pill under the macOS traffic lights, replacing it with monochrome Braun calibration ticks and the live GPU badge.

## [1.4.0] - 2026-11-30
### Added
- **Clean Separation of Color Restoration vs. Creative LUT Grading**:
  - **Tab 1 (`导卡`)**: Focused purely on zero-risk archive offload + **automatic video color-mode detection & standard Rec.709 restoration** (reads Sony `M4ROOT/CLIP/*.XML` `CaptureGammaEquation` + per-vendor/model curves, supporting independent multi-card curve matching with live restoration progress & skip/cancel). Removed photo LUT & advanced CST clutter from Tab 1.
  - **Tab 2 (`转码还原`)**: Dedicated exclusively to technical format transcoding (`ProRes` full family, `DNxHR`, `H.265`, `AV1`, `FFV1`) & Technical CST (`Log → Rec.709` or `进阶` cinema spaces like `RED Log3G10`, `DWG`, `ARRI LogC3/4`, `ACEScct`), free of creative LUT clutter.
  - **Tab 3 (`风格染色`)**: Unified creative LUT grading studio supporting **BOTH Photos (JPG/HEIC/RAW) AND Videos (MP4/MOV/MXF)** in one clean workflow (`照片染色` / `视频染色`), with async background-cached BEFORE/AFTER live preview (including `AVAssetImageGenerator` video keyframe extraction) and shared `.cube` LUT library.
- **Unified Braun Ceramic White Custom Controls (`BraunControls`)**: Replaced all native macOS gray `Menu` popups with custom warm-ceramic `BraunDropdown` popovers, unified `BraunSegmentedControl`, and `BraunCheckToggle` across every page.

### Fixed
- Eliminated main-thread `CIContext` preview re-decoding stalls inside `LUTStudioView` body via async debounced key-cached preview rendering.
- Fixed queue re-run ergonomics (`TranscodeView`, `LUTStudioView` photo & video): finished queues can now be re-exported directly after changing LUTs, intensity, strategy, or codecs.
- Fixed async queue progress mutations to look up items safely by `UUID` instead of captured array indices.
- Fixed multi-card batch `isJobRunning` state flicker via `pendingJobCount` tracking and added clear inline disabled-reason hints near `"开始安全导入"`.

## [1.3.0] - 2026-11-29
### Added
- **Multi-Vendor Color Space Transform (CST)**: Decoupled Input × Output CST supporting Sony (`S-Log3.Cine`, `S-Log3`, `S-Log2`), DJI (`D-Log M`, `D-Log`), Canon (`C-Log3`, `C-Log2`, `C-Log`), Fujifilm (`F-Log2`, `F-Log`), Panasonic (`V-Log`), `RED Log3G10`, `ARRI LogC3 / LogC4`, `Apple Log`, `Nikon N-Log`, `BMD Film Gen 5`, `DaVinci Wide Gamut`, and `ACEScct`. Output defaults cleanly to `Rec.709` and unlocks full intermediate/cross-vendor spaces when **「进阶」** is checked.
- **Unified `.cube` LUT Library & 3rd Tab (`LUT 调色`)**: Added 4 built-in creative LUTs + persistent `.cube` import/delete + `0%–100%` intensity blending, live GPU before/after comparison preview, and standalone batch photo grading.
- **Non-Destructive Photo LUT Export (`导卡` + Standalone)**: Preserves EXIF/TIFF/GPS metadata and writes graded photos into a `/lut` subfolder (leaving originals untouched), supporting JPG/HEIC and macOS native `CIRAWFilter` RAW decoding with 3 selectable strategies (`仅 JPG` / `仅解 RAW` / `JPG 与 RAW 同时处理`).

## [1.2.0] - 2026-11-26
### Added
- **Universal macOS Installer (`.dmg`)**: Added reproducible `scripts/build-dmg.sh` and `scripts/fetch-handbrake-cli.sh` producing a Universal (`arm64 + x86_64`) `.dmg` image with drag-to-Applications layout and SHA-256 verification.
- **Professional Cinema Transcode Engine (`DITCore` GPU + HandBrake 1.11.2)**:
  - Native GPU-accelerated `ProResLogTranscoder` supporting the full **Apple ProRes** family in `.mov`: `ProRes 422 Proxy`, `ProRes 422 LT`, `ProRes 422`, `ProRes 422 HQ`, `ProRes 4444`, and `ProRes 4444 XQ`.
  - Exact mathematical **RED Log3G10 / REDWideGamutRGB** color space pipeline (`ColorPipeline`): Rec.709 / Sony S-Log3 / DJI D-Log / Canon C-Log3 / Fujifilm F-Log2 / Panasonic V-Log -> `RED Log3G10` or `Rec.709`, `Log3G10 -> Rec.709`, plus custom `.cube` 3D LUT support.
  - Expanded HandBrake codec matrix: `Avid DNxHR (LB / SQ / HQ / HQX 10-bit / 444)`, `H.265 10-bit`, `x265 10-bit / 12-bit`, `x264 10-bit`, `SVT-AV1 10-bit`, `VP9 10-bit`, and lossless `FFV1`.
- **Inline Video Transcode on Import**: Detects video files in selected camera cards and optionally triggers synchronized transcoding into `<destination>/transcoded/` right after checksum verification completes.
- **Nano Banana Device Carousel & Connected Cable View**: Interactive disconnected showcase carousel (`_off` illustrations with red `×`) and dynamic per-device connected cards (`_on` green-cable illustrations) matching exact connected card count.
- **Session-Clean Completed History + Persistent Interrupted Resume**: Completed tasks auto-clear on app restart while interrupted `.partial` + `journal.json` tasks stay visible and resumable across restarts.

### Changed
- Restored the clean Version 4 Braun Ceramic White two-column workspace with the leftmost 2-tab rail (`导卡` / `转码`) and moved the primary `"开始安全导入"` CTA centered to the bottom of the right column.

## [1.1.0] - 2026-11-26
### Added
- 5-vendor automatic recognition (`Sony`, `DJI`, `Canon`, `Fujifilm`, `Panasonic`) via folder structure + USB IOKit handshake + EXIF/XML/MP4 model detection.
- Persistent card-level / model-level naming (`device_aliases.json`).
- Embedded `HandBrakeCLI 1.11.2` video transcode workbench tab.

## [1.0.0] - 2026-11-26
### Added
- Initial native macOS DIT import app with read-only source scanning, `.partial` staging, count/size/MD5 full verification, DJI 3.04s single-audio clip -> Apple Live Photo (`HEIC + MOV`) generator, independent post-commit audit, timestamped logs, and `--apply` Trash rollback scripts.
