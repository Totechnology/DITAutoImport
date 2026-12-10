<div align="center">

<img src="Resources/Assets/app_icon.png" width="112" height="112" alt="DITAutoImport Icon" />

# DIT Auto Import (DITAutoImport) `v2.1.0`

**macOS 原生多盘极速安全导卡 · Apple 实况照片合成 · ProRes & 全厂商 Log 色彩还原 · 12 款胶片 LUT 调色 · 相机实时灰片监看工作站**

*Zero-risk multi-destination camera card offload, DJI 3.04s Live Photo maker, ProRes / CST transcoder, 12-film-LUT 120fps studio, and USB camera live Log-to-Rec.709 monitor for macOS.*

[![Release v2.1.0](https://img.shields.io/badge/Release-v2.1.0-E2551D?style=flat-square)](../../releases)
[![macOS 13+](https://img.shields.io/badge/macOS-13.0%2B-1C1C1E?style=flat-square&logo=apple)](https://www.apple.com/macos/)
[![Universal Binary](https://img.shields.io/badge/Arch-Universal%20(Apple%20Silicon%20%2B%20Intel)-0D9488?style=flat-square)](#安装使用-installation)
[![Swift 5.9+](https://img.shields.io/badge/Swift-5.9%2B-F05138?style=flat-square&logo=swift)](https://swift.org)
[![License: MIT](https://img.shields.io/badge/License-MIT-1FA355?style=flat-square)](LICENSE)

</div>

---

## 为什么做这个工具？ Why DITAutoImport?

外出与片场拍摄把相机卡插上 Mac 时，摄影师与 DIT 最常遇到五大痛点：**误删原片、单盘拷卡慢且怕坏盘、文件夹命名混乱、大疆 Pocket 3 秒实况导进 iPhone 不会动、USB 连相机监看 S-Log3/C-Log3 灰片发灰看不准曝光色彩**。

**DITAutoImport `v2.1.0`** 采用纯原生 Swift / AppKit + SwiftUI 与 Metal GPU 打造（**纯暖瓷白 `#F8F8F5` + 釉面陶瓷质感按键**工业美学，零卡顿 120Hz 交互），在一套轻量原生应用内集齐 **「导卡 · 还原 · LUT · 直播 · 设置归档中心」**：

- **源卡 100% 只读 + 多盘同步双拷**：绝不修改或删除源存储卡任何字节；支持单次读卡并发写入多块硬盘（`A + B + C…`），常用多盘路径一键存为预设。
- **全文件多线程极速流式拷贝 + 每满 `3 GB` 轻量抽样校验**：多线程并发流式写入（实测 `1,200` 文件仅 `0.55s`、`2,100+ 文件/秒`），源端读取时零额外 I/O 同步计算采样摘要，每满 `3 GB` 自动执行首/中/尾轻量分片校验，遇到坏块自动重拷修复（支持 `MD5` / `SHA-256`）。
- **可控断点续传与干净历史**：中断任务跨重启保留续传，也支持一键手动删除（同步清理断点日志与目标盘 `.partial` 暂存目录，再次插卡不再自动续传）；已完成记录退出即清，同时持久归档 **A4 矢量拷卡报告 PDF 与甲方客户周报 PDF**。
- **大疆 3 秒短片无损转 Apple Live Photo**：自动筛选 `3.04 ± 0.005s` 单音轨短片，合成配对 `HEIC + MOV`（写入 `ContentIdentifier`），AirDrop 至 iPhone 即变原生可长按实况照片。
- **技术色彩还原（CST）与创意胶片 LUT 双体系**：支持导卡同步直出平级 `-709-` 目录、22 种厂商 Log 空间互转（含 `Apple ProRes` 全系列与 `RED Log3G10` / `ARRI LogC4` / `ACEScct`），以及内置 **12 款富士 / 柯达 / 拍立得 33³ 胶片 LUT** 的 120fps 左右滑动卷帘调色台。
- **相机实时直播监看 + 灰片实时挂载 CST（`v2.0`–`v2.1` 新增）**：支持 Sony α6700 / FX3 USB 串流、HDMI 采集卡与摄像头零延迟监看，灰片信号进来可实时挂载 Metal GPU **Log → Rec.709** 还原并支持「按住灰片」瞬时对比。

---

## 界面预览 Screenshots (`v2.1.0` 暖瓷白陶瓷版)

| 双盘同步极速导卡 · 左右分弧速率圆环与可删任务列表 | 相机实时监看 (`直播`) · 灰片实时挂载 `S-Log3.Cine → Rec.709` |
| :---: | :---: |
| ![Dual Copy Gauge](docs/screenshots/tab1-dual-copy-gauge.png) | ![Live Camera Preview CST](docs/screenshots/tab4-live-preview-cst.png) |

| 二级页面 · 三大场景（代理 / 存档 / 分发）与 ProRes 技术还原 | 三级页面 · 12 款大师胶片 LUT 120fps 滑动卷帘工作台 |
| :---: | :---: |
| ![Scenario Transcode](docs/screenshots/tab2-scenarios-transcode.png) | ![LUT Studio](docs/screenshots/tab3-lut-studio.png) |

| 左侧底部 · 全局设置与 PDF 报告/日志中心 (`v2.1` 新增) | 拷卡报告 PDF 与客户周报筛选导出面板 |
| :---: | :---: |
| ![Settings Center](docs/screenshots/tab5-settings-center.png) | ![PDF Report Sheet](docs/screenshots/tab1-report-pdf-sheet.png) |

<details>
<summary>点击展开更多界面：未连卡器材轮播、导卡三模式 `-709-` 弹窗与视频 LUT 染色</summary>

| 未连卡器材轮播与断点待续传卡片 | 导卡视频导出模式弹窗（仅原片 / 仅 `-709-` / 两者都出） | 视频风格染色（Kodak Portra 400） |
| :---: | :---: | :---: |
| ![Disconnected Carousel](docs/screenshots/tab1-disconnected-carousel.png) | ![Import Modal](docs/screenshots/tab1-import-modal.png) | ![Video Dyeing](docs/screenshots/tab3-video-dye.png) |

</details>

---

## 核心功能矩阵 Feature Matrix

### 1. 五大相机品牌识别与自动化归档目录
| 品牌 Vendor | 自动识别目录特征 | 识别归档后缀 | 配套 Sidecar 随行 |
| :--- | :--- | :--- | :--- |
| **Sony** | `PRIVATE/M4ROOT/CLIP` · `DCIM/*MSDCF` · `DCIM/100*` | `-jpg` · `-raw` (`.ARW`) · `-slog3` · `-709` | `.XML` 元数据（自动解析 Gamma 曲线） |
| **DJI 全系列** | `DCIM/DJI_*` · `DCIM/100MEDIA` · `DCIM/*MEDIA` | `-livephoto` · `-dlog` · `-raw` (`.DNG`) · `-jpg` · `-709` | `.LRF` · `.SRT` |
| **Canon** | `DCIM/*CANON` · `CONTENTS/CLIPS*` | `-jpg` · `-raw` (`.CR3`/`.CR2`) · `-clog` · `-709` | `.THM` |
| **Fujifilm** | `DCIM/*_FUJI` | `-jpg` · `-raw` (`.RAF`) · `-flog` · `-709` | — |
| **Panasonic** | `PRIVATE/PANA_GRP` · `DCIM/*_PANA` | `-jpg` · `-raw` (`.RW2`) · `-vlog` · `-709` | — |

输出目录严格按照 **`{设备或机位别名}-{YYYYMMDD拍摄日}-{素材分类}-{出行备注}`** 原子创建；若同名目录已存在，自动递增 `-02`、`-03`，绝不覆盖已有素材。

### 2. 五大工作区一览
1. **`导卡`（一级安全归档台）**：多机并发识别、机位重命名记忆、多盘同步备份预设、圆环实时 `MB/s` 双拷速率表、全尺寸多线程 + 每满 `3 GB` 轻量抽样校验、可手动删除（彻底取消续传）的任务记录、点击「导入」弹窗可选同步直出 `-709-` 目录。
2. **`还原`（二级技术转码与 CST 台）**：内置**代理制作 / 存档备份 / 分发预览**三大预设，支持 **Apple ProRes 全系列**（Proxy / LT / 422 / HQ / 4444 / 4444 XQ）、**HandBrake 1.11.2**（`DNxHR` / `H.265 10-bit` / `x265 12-bit` / `SVT-AV1 10-bit` / `FFV1`）及 22 种色彩空间转换。
3. **`LUT`（三级创意胶片暗房）**：同时支持照片（JPG / HEIC / RAW 保留 EXIF）与视频批量染色，内置 **12 款** 富士（`Classic Neg` / `Classic Chrome` / `Eterna` / `Velvia 50` / `Pro 400H` / `ACROS 100`）、柯达（`Portra 400` / `Kodak 2383` / `Gold 200` / `CineStill 800T`）、拍立得（`SX-70` / `600`）3D LUT 及自定义 `.cube` 导入。
4. **`直播`（四级实时监看与灰片还原台）**：支持 USB 串流相机与采集卡低延迟监看、三分构图辅助线、实时挂载 Metal GPU **全厂商灰片 Log → Rec.709 CST** 与「按住灰片」瞬时对比。
5. **`设置`（左侧底部全局偏好与归档中心）**：集中管理开机自启、默认 `MD5 / SHA-256` 校验策略、拷卡报告 PDF 与甲方周报 PDF 导出、运行日志及一键废纸篓安全回滚脚本目录。

---

## 安装使用 Installation

### 方式 A：直接下载 `.dmg` 安装（推荐 · Apple Silicon & Intel 通用）
1. 前往本仓库 [Releases](../../releases) 下载最新 **`DITAutoImport-v2.1.0-Universal.dmg`**，双击挂载后将 **`DITAutoImport.app`** 拖入右侧 **`Applications`** 文件夹。
2. **首次打开若遇到 macOS Gatekeeper 提示「无法验证开发者 / 已损坏」**：
   因个人开源分发未附加付费 Apple 公证证书，在终端执行一条命令放行即可：
   ```bash
   xattr -dr com.apple.quarantine /Applications/DITAutoImport.app
   ```
   或在「应用程序」中按住 `Control` 键点击 `DITAutoImport.app` → 选择「打开」→「仍要打开」。

### 方式 B：从源码一键编译打包（无需完整 Xcode，仅需 Command Line Tools）
环境要求：**macOS 13.0+** · **Swift 5.9+**（执行过 `xcode-select --install` 即可，零第三方 Swift Package 依赖）。

```bash
git clone https://github.com/<your-username>/DITAutoImport.git
cd DITAutoImport

# 1. 拉取官方通用版 HandBrakeCLI 1.11.2 内核（首次编译自动拉取并校验）
./scripts/fetch-handbrake-cli.sh

# 2. 运行全量自动化自检套件（85+ 安全、多盘抽样重拷、转码、PDF 与直播 CST 用例，输出 ALL PASS）
swift run DITSelfTest

# 3. 一键制作双架构 Universal (arm64 + x86_64) .app 与 .dmg 安装包
./scripts/build-dmg.sh
```

> 构建产物：`build/DITAutoImport.app` 与 `build/DITAutoImport-v2.1.0-Universal.dmg`（附 `.sha256` 校验文件）。

---

## 无头命令行模式 Headless CLI

内置可执行文件同样支持脚本化无头归档调用：

```bash
/Applications/DITAutoImport.app/Contents/MacOS/DITAutoImport \
  --headless-import /Volumes/A6700_CARD \
  --note 阳朔旅拍 \
  --dest ~/Desktop
```

完整版本演进请见 [CHANGELOG.md](CHANGELOG.md)，安全架构规范请见 [docs/LOGIC_SPEC.md](docs/LOGIC_SPEC.md)。

---

## 开源协议与致谢 License & Attributions

- 本项目全部原生 Swift 源码与构建脚本采用 **MIT License** 开源，详见 [LICENSE](LICENSE)。
- 扩展编码调用的外部 CLI 为官方未修改版 **HandBrakeCLI 1.11.2**（GPLv2），字体与第三方声明详见 [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md)。
