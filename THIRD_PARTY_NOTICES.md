# Third-Party Notices & Open-Source Attributions

DITAutoImport itself (all Swift source code under `Sources/` and packaging scripts under `scripts/`) is licensed under the **MIT License** (see `LICENSE`).

When building or distributing the `.app` / `.dmg` bundle, the following third-party components are included or utilized:

---

## 1. HandBrakeCLI (HandBrake 1.11.2)
- **License**: GNU General Public License, Version 2 (GPLv2)
- **Upstream Repository**: https://github.com/HandBrake/HandBrake
- **Official Release Binary**: https://github.com/HandBrake/HandBrake/releases/download/1.11.2/HandBrakeCLI-1.11.2.dmg
- **How DITAutoImport Uses It**:
  - `HandBrakeCLI` is invoked strictly as an unmodified, external command-line child process (`Process`) for encoding codecs such as H.265 / x265 / x264 / DNxHR / SVT-AV1 / VP9 / FFV1.
  - Because `HandBrakeCLI` is ~101 MB (exceeding GitHub's 100 MB single-file Git limit), the binary is not committed to Git history; running `./scripts/fetch-handbrake-cli.sh` (automatically called by `./scripts/build-app.sh` and `./scripts/build-dmg.sh`) downloads the unmodified official universal binary from HandBrake's GitHub Release.
  - Distributed `.app` / `.dmg` bundles include the unmodified `HandBrakeCLI 1.11.2` binary under `DITAutoImport.app/Contents/Resources/Bin/HandBrakeCLI`. Full corresponding source code for HandBrake is available from HandBrake's upstream repository above under GPLv2.

---

## 2. Google Sans Font Family
- **Location**: `Resources/Fonts/GoogleSans-{Regular,Medium,SemiBold,Bold}.ttf`
- **Usage**: Bundled application typography registered at runtime via CoreText (`CTFontManagerRegisterFontsForURL`), with system PingFang SC fallback for CJK characters.
- Please review the Google Fonts / Google Sans terms applicable to your redistribution context if publishing custom forks.
