# Contributing to DITAutoImport

Contributions, bug reports, and new camera profile additions are warmly welcome!

## Project Structure

- `Sources/DITCore/`: Pure, UI-free core engine:
  - `DeviceIdentifier.swift` / `ModelDetector.swift` — Multi-vendor camera folder detection + IOKit USB & metadata probing
  - `Scanner.swift` / `DateResolver.swift` / `MP4Probe.swift` — Read-only volume scan, shoot date resolution, 3.04s single-audio MP4 probing
  - `Preflight.swift` — Same-volume / nested-path guardrails & 10 GB safety margin space check
  - `Copier.swift` / `Journal.swift` / `JobRunner.swift` — `.partial` atomic staging, MD5 full verification, crash-safe resume, independent post-commit audit, `--apply` rollback script generation
  - `LivePhotoGenerator.swift` — Native `AVFoundation` + `ImageIO` `HEIC + MOV` `ContentIdentifier` Apple Live Photo generator & validator
  - `ColorPipeline.swift` / `ProResLogTranscoder.swift` / `TranscodeRunner.swift` — Apple ProRes full series + RED Log3G10 / 3D LUT CoreImage GPU pipeline & `HandBrakeCLI` orchestrator
- `Sources/DITAutoImport/`: Native SwiftUI + AppKit desktop GUI (`Braun Ceramic White` theme, Google Sans typography, `VolumeMonitor`, `USBWatcher`, `AppDelegate`)
- `Sources/DITFixtures/`: Deterministic synthetic camera card & MP4/AVAsset fixture generator
- `Sources/DITSelfTest/`: Automated end-to-end test suite (`swift run DITSelfTest`)

## Adding a New Camera Vendor or Model

1. Add directory signatures cleanly in `Sources/DITCore/DeviceIdentifier.swift` and model normalization rules in `Sources/DITCore/ModelDetector.swift`.
2. Add synthetic fixture generation in `Sources/DITFixtures/FixtureGenerator.swift`.
3. Add deterministic verification assertions in `Sources/DITSelfTest/main.swift`.
4. Ensure `swift run DITSelfTest` finishes with `ALL PASS` (zero modifications to source card invariant).

## Pull Request Checklist

- All source card operations must remain **100% read-only** (`FileHandle(forReadingFrom:)` only).
- Verify no personal local usernames/paths or temporary test artifacts are included.
- Run `swift run DITSelfTest` and `./scripts/build-app.sh` before submitting.
