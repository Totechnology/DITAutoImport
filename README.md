<div align="center">

<img src="Resources/Assets/app_icon.png" width="112" height="112" alt="DITAutoImport Icon" />

# DIT Auto Import (DITAutoImport)

**macOS 原生相机安全导卡 · Apple 实况照片合成 · Apple ProRes & RED Log3G10 转码工作站**

*Zero-risk read-only camera card offload, DJI 3.04s Live Photo generator, and ProRes / RED Log3G10 transcode workbench for macOS.*

[![macOS 13+](https://img.shields.io/badge/macOS-13.0%2B-1D1D1F?style=flat-square&logo=apple)](https://www.apple.com/macos/)
[![Universal Binary](https://img.shields.io/badge/Arch-Universal%20(Apple%20Silicon%20%2B%20Intel)-E0561B?style=flat-square)](#安装使用-installation)
[![Swift 5.9+](https://img.shields.io/badge/Swift-5.9%2B-F05138?style=flat-square&logo=swift)](https://swift.org)
[![License: MIT](https://img.shields.io/badge/License-MIT-22B55B?style=flat-square)](LICENSE)

</div>

---

## 为什么做这个工具？ Why DITAutoImport?

外出拍摄时把相机卡插上 Mac，最怕四件事：**误删原片、拷一半断电、文件夹乱七八糟、大疆 Pocket 的 3 秒短视频导进 iPhone 不会动**。

**DITAutoImport** 是一款纯原生 Swift / AppKit + SwiftUI 打造的桌面工具（博朗陶瓷白极简工业风 UI），将专业影视片场的 **DIT 安全归档流** 与 **Apple ProRes / RED Log3G10 / HandBrake 转码台** 合二为一：

- **源卡 100% 只读**：绝不写入、修改或删除相机存储卡里的任何文件；同卷自拷硬拒绝。
- **6 步防丢流水线**：只读扫描 → `.partial` 暂存写入 → 数量 / 字节 / **MD5 全量双端校验** → 实况合成 → 原子改名 → **独立目录复核 + 回滚脚本**。
- **5 大厂商自动识别 + 型号握手**：自动识别 **Sony · DJI · Canon · Fujifilm · Panasonic** 相机卡与 USB 设备型号，支持永久记忆单张卡或整机自定义名称。
- **大疆 3 秒实况转 Apple Live Photo**：自动筛选 `3.04 ± 0.005s` 单音轨短片，无损提取并配对 `HEIC + MOV`（含 `ContentIdentifier` 元数据），AirDrop / 拖入「照片」App 即变真正可长按播放的实况照片。
- **影视级转码引擎**：内置 GPU 加速 **Apple ProRes 全系列**（Proxy / LT / 422 / HQ / 4444 / 4444 XQ）+ **RED Log3G10 / REDWideGamutRGB** 色彩数学管线 + 自定义 `.cube` 3D LUT + 官方 **HandBrake 1.11.2** 编码内核，支持 **导卡同时自动转码**。

---

## 界面预览 Screenshots

| 未连接存储卡 · 产品轮播与断点续传状态 | 单机接入 · Pocket 4 绿线直连 + 导卡同步转码询问 |
| :---: | :---: |
| ![Disconnected Carousel](docs/screenshots/tab1-disconnected-carousel.png) | ![Pocket 4 Connected](docs/screenshots/tab1-pocket4-connected.png) |

| 多机并发识别 · 多卡独立自动匹配 709 | 二级页面 · 转码还原与技术 CST 工作台 | 三级页面 · 风格染色工作台（照片 & 视频） |
| :---: | :---: | :---: |
| ![Multi Device Import](docs/screenshots/tab1-multi-device-import.png) | ![ProRes Log3G10 Transcode](docs/screenshots/tab2-prores-log3g10-transcode.png) | ![LUT Studio](docs/screenshots/tab3-lut-studio.png) |

---

## 核心功能详解 Features

### 1. 五大相机品牌识别与自动化归类
| 品牌 Vendor | 自动识别目录特征 | 识别归档后缀 | 配套 Sidecar 随行 |
| :--- | :--- | :--- | :--- |
| **Sony** | `PRIVATE/M4ROOT/CLIP` · `DCIM/*MSDCF` | `-jpg` · `-raw` (`.ARW`) · `-slog3` | `.XML` 元数据 |
| **DJI 全系列** | `DCIM/DJI_*` · `DCIM/100MEDIA` · `DCIM/*MEDIA` | `-livephoto` · `-dlog` · `-raw` (`.DNG`) · `-jpg` | `.LRF` · `.SRT` |
| **Canon** | `DCIM/*CANON` · `CONTENTS/CLIPS*` | `-jpg` · `-raw` (`.CR3`/`.CR2`) · `-clog` | `.THM` |
| **Fujifilm** | `DCIM/*_FUJI` | `-jpg` · `-raw` (`.RAF`) · `-flog` | — |
| **Panasonic** | `PRIVATE/PANA_GRP` · `DCIM/*_PANA` | `-jpg` · `-raw` (`.RW2`) · `-vlog` | — |

输出目录严格按照 **`{设备名}-{YYYYMMDD拍摄日}-{素材分类}-{出行备注}`** 原子创建；若目录已存在，自动追加 `-02`、`-03` 绝不覆盖旧素材。

### 2. 断点续传与会话级干净历史
- **已完结任务**：仅在当次打开期间显示，退出软件重新打开后界面清爽归零（`~/Library/Logs/DITAutoImport/` 仍持久保存每次时间戳日志与 `--apply` 废纸篓回滚脚本）。
- **中断待续传任务**：若拷贝中途拔卡或退出，`.partial` 暂存目录与 `journal.json` 持久保留，重启软件仍清晰可见；重新插卡自动校验已完成文件并仅续传剩余部分，也可点击「继续续传」。

### 3. 「色彩还原」与「风格染色」两套清晰独立体系
- **导卡页（安全归档 + 自动识别视频 709 还原）**：
  - 检测到视频素材后，自动识别单张卡的视频色彩模式（包括读取 Sony `M4ROOT/CLIP/*.XML` 的 `CaptureGammaEquation` 与 DJI/Canon/Fuji/Lumix 机型曲线），多卡同步导入时各自匹配独立色彩曲线，一键直出标准 **`Rec.709`** 至 `/transcoded`。
- **转码还原页 (`转码还原` · ProRes 全系 + 技术 CST)**：
  - **Apple ProRes 全系列 (`.mov`)**：`ProRes 422 Proxy` · `ProRes 422 LT` · `ProRes 422` · `ProRes 422 HQ` · `ProRes 4444` · `ProRes 4444 XQ`（原生 CoreImage 16-bit half-float + AVFoundation GPU 编码）
  - **多厂商技术色彩空间转换 (CST)**：预设 22 种配置，默认将厂商 Log 还原至 **`Rec.709`（含高光滚降）**；勾选 **「进阶」** 可直接互转至 **`RED Log3G10 / RWG`、`DaVinci Wide Gamut`、`ARRI LogC3/C4`、`ACEScct`**。
  - **HandBrake 1.11.2 扩展编码**：`Avid DNxHR (LB/SQ/HQ/HQX 10-bit/444)` · `H.265 Apple VideoToolbox 10-bit` · `x265 10-bit / 12-bit` · `x264 10-bit` · `SVT-AV1 10-bit` · `VP9 10-bit` · `FFV1 数学无损`。
- **风格染色页 (`风格染色` · 照片 + 视频统一创意 LUT 工作台)**：
  - 左侧独立染色页面，同时支持 **`照片染色`**（JPG / HEIC / RAW `CIRAWFilter`，支持 `仅 JPG` / `仅解 RAW` / `JPG+RAW` 策略与完整 EXIF 保留）与 **`视频染色`**（MP4 / MOV / MXF → ProRes / H.265 10-bit），内置 4 款原创胶片 LUT 并支持持久导入 `.cube` 3D LUT、强度调节与异步零卡顿实时前后对比预览（参见 ![Video Dyeing](docs/screenshots/tab3-video-dye.png)），原片 100% 只读保留。

---

## 安装使用 Installation

### 方式 A：直接下载 `.dmg` 安装（推荐 · Apple Silicon & Intel 通用）
1. 前往本仓库 [Releases](../../releases) 下载最新的 **`DITAutoImport-v1.4.0-Universal.dmg`**，双击挂载后将 **`DITAutoImport.app`** 拖入右侧 **`Applications`** 文件夹即可。
2. **首次打开若遇到 macOS Gatekeeper 提示「无法验证开发者 / 已损坏」**：
   因开源个人项目未配置付费 Apple 公证签名，执行以下任一操作放行一次即可：
   ```bash
   xattr -dr com.apple.quarantine /Applications/DITAutoImport.app
   ```
   或在「应用程序」中按住 `Control` 键点击 `DITAutoImport.app` → 选择「打开」→「仍要打开」。
3. 首次插卡或选择导出目录时，请在系统弹窗中点击**允许**访问可移动卷/桌面权限。

### 方式 B：从源码一键编译打包（无需完整 Xcode，仅需 CLT）
环境要求：**macOS 13.0+** · **Swift 5.9+**（已安装 `xcode-select --install` 即可，无任何第三方 Swift Package 依赖）。

```bash
git clone https://github.com/<your-username>/DITAutoImport.git
cd DITAutoImport

# 运行全量自动化测试（70+ 安全与转码用例，末尾输出 ALL PASS）
swift run DITSelfTest

# 编译组装单机 .app（首次运行会自动下载官方通用版 HandBrakeCLI 1.11.2）
./scripts/build-app.sh

# 或直接制作双架构 Universal (arm64 + x86_64) .dmg 安装包
./scripts/build-dmg.sh
```

> 产物位置：`build/DITAutoImport.app` 与 `build/DITAutoImport-v1.2.0-Universal.dmg`（附 `.sha256` 校验文件）。

---

## 无头命令行模式 Headless CLI

除了图形界面外，内置二进制也支持纯命令行自动化执行（适合挂载卷后配合脚本调度）：

```bash
/Applications/DITAutoImport.app/Contents/MacOS/DITAutoImport \
  --headless-import /Volumes/A6700_CARD \
  --note 阳朔旅拍 \
  --dest ~/Desktop
```

更多安全规则与内部架构请参考 [docs/LOGIC_SPEC.md](docs/LOGIC_SPEC.md) 与 [CONTRIBUTING.md](CONTRIBUTING.md)。

---

## 开源协议与致谢 License & Attributions

- 本项目全部原生源码与脚本采用 **MIT License** 开源，详见 [LICENSE](LICENSE)。
- 内部调用的视频转码 CLI 引擎为官方未修改版 **HandBrakeCLI 1.11.2**（GPLv2），字体与组件版权声明详见 [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md)。
