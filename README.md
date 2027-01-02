<div align="center">

<img src="Resources/Assets/app_icon.png" width="96" height="96" alt="DIT Icon" />

# DIT

**macOS 导卡、多盘备份与素材交接**

Copy camera cards to multiple drives, verify files and deliver reports, proxies and graded previews on macOS.

[版本记录](CHANGELOG.md) · [下载已发布版本](https://github.com/Totechnology/DITAutoImport/releases) · [安全设计](docs/LOGIC_SPEC.md) · [MIT](LICENSE)

![DIT 等待插卡与多机位导卡界面](site-feed/hero-21x9.webp)

</div>

## 从 3.x 升级

从 4.0 开始，直播导播、混音、节目输出、录制和安卓监看由独立应用 **TALLY** 提供。DIT 沿用原来的应用标识和文件名 `DITAutoImport.app`，保留导卡记录、设置和命令行路径。DJI 短片合成 Apple 实况照片的功能仍在 DIT 中。

Starting with version 4.0, **TALLY** handles live switching, audio mixing, program output, recording and Android monitoring. DIT retains its bundle identifier, import history, settings and executable path. DJI clips can still be converted to Apple Live Photos.

## 一次导卡如何交接

1. **核对源卡**　插入相机存储卡，确认设备别名和拍摄日，填写项目备注。DIT 只读扫描源卡，识别原片与关联文件。
2. **选择目标盘**　可同时写入工作盘和备份盘。导入视频时按需保留原片、输出 Rec.709 或同时保存两份。
3. **检查结果**　复制中断后可续传。在设置中选择 MD5 或 SHA-256 校验，核对结果后导出拷卡报告或周报 PDF。
4. **制作预览**　在「转码」中选择代理制作、存档备份或分发预览。需要比较风格时，进入「LUT」试用 12 款内置 LUT 或导入自己的 `.cube` 文件，批量输出照片和视频。

| 扫描并核对机位 | 查看双盘备份进度 |
| --- | --- |
| ![导卡](site-feed/quad-1.webp) | ![备份进度](site-feed/quad-2.webp) |
| **对比调色前后** | **制作代理与母版** |
| ![调色](site-feed/quad-3.webp) | ![转码](site-feed/quad-4.webp) |

## 相机识别与归档

| 品牌 Vendor | 自动识别目录特征 | 识别归档后缀 | 配套 Sidecar 随行 |
| :--- | :--- | :--- | :--- |
| **Sony** | `PRIVATE/M4ROOT/CLIP` · `DCIM/*MSDCF` · `DCIM/100*` | `-jpg` · `-raw` (`.ARW`) · `-slog3` · `-709` | `.XML` 元数据（自动解析 Gamma 曲线） |
| **DJI** | `DCIM/DJI_*` · `DCIM/100MEDIA` · `DCIM/*MEDIA` | `-livephoto` · `-dlog` · `-raw` (`.DNG`) · `-jpg` · `-709` | `.LRF` · `.SRT` |
| **Canon** | `DCIM/*CANON` · `CONTENTS/CLIPS*` | `-jpg` · `-raw` (`.CR3`/`.CR2`) · `-clog` · `-709` | `.THM` |
| **Fujifilm** | `DCIM/*_FUJI` | `-jpg` · `-raw` (`.RAF`) · `-flog` · `-709` | — |
| **Panasonic** | `PRIVATE/PANA_GRP` · `DCIM/*_PANA` | `-jpg` · `-raw` (`.RW2`) · `-vlog` · `-709` | — |

目录名使用 `{设备或机位别名}-{YYYYMMDD拍摄日}-{素材分类}-{出行备注}`。遇到同名目录，DIT 自动追加 `-02`、`-03` 等序号，保留已有素材。

## 安装与构建

支持 macOS 13 及以上的 Apple 芯片和 Intel Mac。在[发布页](https://github.com/Totechnology/DITAutoImport/releases)选择所需版本，核对下载文件与同版本 `.sha256` 后打开磁盘映像，将 `DITAutoImport.app` 拖入「应用程序」。

源码构建需要 Swift 5.9 或更新版本及 macOS SDK。请在图形会话中运行完整的媒体测试。

```bash
git clone https://github.com/Totechnology/DITAutoImport.git
cd DITAutoImport
./scripts/fetch-handbrake-cli.sh
swift run DITSelfTest
./scripts/build-dmg.sh
```

4.0.0 的产物为 `build/DITAutoImport.app` 和 `build/DITAutoImport-v4.0.0-Universal.dmg`，校验文件与安装包位于同一目录。

若默认 SDK 缺少 SwiftUIMacros，且本机已安装 macOS 26.5 SDK，可使用下列命令编译并运行自检。

```bash
SDK=/Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk
swift build --build-system native --sdk "$SDK" --product DITAutoImport
swift build --build-system native --sdk "$SDK" --product DITSelfTest
.build/debug/DITSelfTest
```

## 命令行导入

下例从 `A6700_CARD` 导入素材到桌面，并将「阳朔旅拍」写入目录名。

```bash
/Applications/DITAutoImport.app/Contents/MacOS/DITAutoImport \
  --headless-import /Volumes/A6700_CARD \
  --note 阳朔旅拍 \
  --dest ~/Desktop
```

## 许可

Swift 源码与构建脚本采用 [MIT License](LICENSE)。扩展编码调用官方未修改版 HandBrakeCLI 1.11.2（GPLv2）。字体与第三方组件的许可见 [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md)。
