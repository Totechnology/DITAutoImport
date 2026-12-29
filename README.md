<div align="center">

<img src="Resources/Assets/app_icon.png" width="112" height="112" alt="DITAutoImport Icon" />

# DIT Auto Import (DITAutoImport) `v3.6.1`

**macOS 原生多盘极速安全导卡 · Apple 实况照片合成 · ProRes & 全厂商 Log 色彩还原 · 12 款胶片 LUT 调色 · 4K 超采 1080p30 多机位直播导播台**

*Zero-risk multi-destination camera card offload, DJI 3.04s Live Photo maker, ProRes / CST transcoder, 12-film-LUT 120fps studio, and 4K-to-1080p30 zero-copy Metal multicam live switcher & virtual audio mixer for macOS.*

[![Release v3.6.0](https://img.shields.io/badge/Release-v3.6.1-E2551D?style=flat-square)](../../releases)
[![macOS 13+](https://img.shields.io/badge/macOS-13.0%2B-1C1C1E?style=flat-square&logo=apple)](https://www.apple.com/macos/)
[![Universal Binary](https://img.shields.io/badge/Arch-Universal%20(Apple%20Silicon%20%2B%20Intel)-0D9488?style=flat-square)](#安装使用-installation)
[![Swift 5.9+](https://img.shields.io/badge/Swift-5.9%2B-F05138?style=flat-square&logo=swift)](https://swift.org)
[![License: MIT](https://img.shields.io/badge/License-MIT-1FA355?style=flat-square)](LICENSE)

</div>

---

## 为什么做这个工具？ Why DITAutoImport?

外出与片场拍摄把相机卡插上 Mac 时，摄影师与 DIT 最常遇到五大痛点：**误删原片、单盘拷卡慢且怕坏盘、文件夹命名混乱、大疆 Pocket 3 秒实况导进 iPhone 不会动、USB 连相机监看 S-Log3/C-Log3 灰片发灰看不准曝光色彩**。

**DITAutoImport `v3.6.1`** 采用纯原生 Swift / AppKit + SwiftUI 与 Metal GPU 打造（**纯暖瓷白 `#F8F8F5` + 釉面陶瓷质感按键**工业美学，零卡顿 120Hz 交互），在一套轻量原生应用内集齐 **「导卡 · 还原 · LUT · 直播 · 设置归档中心」**：

- **源卡 100% 只读 + 多盘同步双拷**：绝不修改或删除源存储卡任何字节；支持单次读卡并发写入多块硬盘（`A + B + C…`），常用多盘路径一键存为预设。
- **全文件多线程极速流式拷贝 + 每满 `3 GB` 轻量抽样校验**：多线程并发流式写入（实测 `1,200` 文件仅 `0.55s`、`2,100+ 文件/秒`），源端读取时零额外 I/O 同步计算采样摘要，每满 `3 GB` 自动执行首/中/尾轻量分片校验，遇到坏块自动重拷修复（支持 `MD5` / `SHA-256`）。
- **可控断点续传与干净历史**：中断任务跨重启保留续传，也支持一键手动删除（同步清理断点日志与目标盘 `.partial` 暂存目录，再次插卡不再自动续传）；已完成记录退出即清，同时持久归档 **A4 矢量拷卡报告 PDF 与甲方客户周报 PDF**。
- **大疆 3 秒短片无损转 Apple Live Photo**：自动筛选 `3.04 ± 0.005s` 单音轨短片，合成配对 `HEIC + MOV`（写入 `ContentIdentifier`），AirDrop 至 iPhone 即变原生可长按实况照片。
- **技术色彩还原（CST）与创意胶片 LUT 双体系**：支持导卡同步直出平级 `-709-` 目录、22 种厂商 Log 空间互转（含 `Apple ProRes` 全系列与 `RED Log3G10` / `ARRI LogC4` / `ACEScct`），以及内置 **12 款富士 / 柯达 / 拍立得 33³ 胶片 LUT** 的 120fps 左右滑动卷帘调色台。
- **离线色彩处理（`v2.2` 重写）**：Log → 显示渲染改为 **相机线性 → `AP1` → `ACES` 参考色域压缩 (`RGC`) → `Rec.2020` → `AgX` base → 输出 OETF**，超色域颜色被"压缩"而不是"裁掉"，高光自然向白去饱和；同时修正 `DJI D-Log` 偏移常数（原来整体暗约 `2.5` 档）并换用 Pocket 3 实测拟合的 `D-Log M` 曲线与原生色域。
- **4K→1080p30 零拷贝 Metal 多机位直播与专属虚拟声卡**：支持三路相机（可扩四路）4K 输入实时 GPU 融合超采至 1080p 4:4:4（Catmull-Rom / Mitchell / Lanczos-3 / Box 可选 + 33³ 四面体 3D LUT + ±0.5 LSB 抖动）、4K 竖屏直裁超采（1215×2160→1080×1920）、固定 30.000fps 节目时钟，以及与监看共享 `IOSurface` 的纯净输出窗口；内置专属 macOS 虚拟声卡驱动 **「DIT 的声音采集」**（48 kHz 立体声）、0–300 ms 推流音画同步延迟、可增删音频轨和 Aux 的窄条调音台、True Peak 真峰值电平表和爆音提示、第三方 AU 插件（Inserts A–D）、引用式背景音乐歌单、独立耳机独听（Cue）与零拷贝 H.264 MOV 录制。详细接线见 [直播接线与检查](docs/LiveStudio.md)。

## v3.6.1 安卓无线导播遥控器

- **局域网遥控开关（菜单栏默认关闭）**：打开 DIT 后点右上角菜单栏图标 → 勾选「开启局域网遥控（仅限同一 Wi-Fi）」，即可看到局域网地址与 6 位 PIN。不开启时与旧版完全一致，不监听任何端口。
- **Android 专用导播台**：下载 [DIT-Remote.apk](https://github.com/Totechnology/DITAutoImport/releases/download/v3.6.1/DIT-Remote.apk)（Android 8.0+）装到闲置手机，同一 Wi-Fi 下输入 PIN 即可遥控切机 `1–3`、纯画面 `4–6`、画中画 `Z–M`、AFV、静音/推子、节目窗口和录制，实时回显 Tally 并带切机震动。安卓工程源码见 [`android-remote/`](android-remote/)，详细说明见 [直播文档](docs/LiveStudio.md#局域网遥控与-android-导播台可选默认关闭)。
- **安全提醒**：`47832` 端口仅限同一局域网使用，请勿通过 frp 或路由器映射到公网。

## v3.6.0 直播更新

![直播画中画快捷键和声音跟随，使用内置样片与示例信号](site-feed/quad-1.webp)

- **画面直切，声音交叉叠化 0.5 秒**。AFV 开启时，`1` 选 A6700 和 TX3/4，`2` 选 Pocket 4 和 TX1/2，`3` 选 iPhone 画面和 TX1/2。关闭 AFV 可独立搭配麦克风。
- **六组画中画**。按 `Z / X / C / B / N / M` 直接选主副机位，也能在「输出」面板点击对应组合。[查看主副画面和麦克风对照表](docs/LiveStudio.md#导播快捷键与声音跟随)。
- **输出中接入相机**。相机掉线时保留机位和节目窗口。有其他可用机位时切到备用画面，原机恢复后可手动切回。混音时可给空轨或离线输入绑定设备。
- **增删轨道** · 混音台支持新增音频轨和 Aux，选中轨道后可删除。内置轨道可恢复，恢复时默认静音。已绑定设备的输入轨请先停止混音再移除。
- **True Peak** · 窄轨和固定主混音表使用 4 倍过采样显示 dBTP。达到 0 dBTP 时红色警告保留约 2 秒，点底部提示可定位轨道。推子下方的 dB 表示增益。

## 直播快速上手

1. Sony 开 USB 串流，Pocket 4 选摄像头模式，iPhone 使用连续互通相机。在“直播”中核对机位，启动后单击选择、双击放大；按 `1/2/3` 音画联动切机，按 `4/5/6` 只切画面保留混音，按 `0` 回 Pocket 机身声，`J/K/L` 单击叠加/静音、双击耳机独听。
2. 在“机位 → 采集”选择“横屏 4K”或“横屏 1080p”，可选择超采滤波（默认 `Catmull-Rom 双三次`）。4K 输入自动由 Metal GPU 零拷贝超采至 1080p 4:4:4，节目输出固定锁定 **1080p 30.000 fps**（竖屏裁满直接从 4K 原画 1215×2160 超采至 1080×1920）。
3. 在“混音”页点击 **「安装 DIT 的声音采集」**（输入管理员密码一次性安装 48 kHz 虚拟声卡；也可通过 DMG 内脚本安装），混音总线会自动绑定「DIT 的声音采集」；可随时新增音频轨 / Pro Tools 风格 Aux 轨、挂接第三方 AU 插件（如 FabFilter Pro-G / iZotope RX 11）与引用式背景音乐歌单，并可用「同步」滑块（0–300 ms）对齐推流音画（耳机耳返保持零延迟）。
4. 在“输出”页核对「抖音开播就绪检查」，一键开启 1:1 物理像素的 `DIT · Program · 竖屏`（1080×1920）或横屏 `DIT · Program`（1920×1080），在 macOS 抖音直播伴侣或 OBS 中选择该窗口与麦克风 **「DIT 的声音采集」**（关闭直播伴侣里的系统声音与自带降噪/美颜，编码器选硬件编码）。

## 界面预览 Screenshots (历史版本)

| 双盘同步导卡与速率圆环 | 横屏监看 · 16:9 等比铺满 |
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

| 竖屏信号 · `9:16` 画面和右侧控制栏 |
| :---: |
| ![Portrait Follow](docs/screenshots/tab4-live-preview-portrait.png) |

横屏和竖屏截图使用项目内置样片演示界面布局。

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
4. **`直播`** 支持四宫格监看、独立调色、窗口输出、立体声混音与录制。
5. **`设置`（左侧底部全局偏好与归档中心）**：集中管理开机自启、默认 `MD5 / SHA-256` 校验策略、拷卡报告 PDF 与甲方周报 PDF 导出、运行日志及一键废纸篓安全回滚脚本目录。

---

## 安装使用 Installation

### 方式 A：直接下载 `.dmg` 安装（推荐 · Apple Silicon & Intel 通用）
1. 下载 [DITAutoImport-v3.6.0-Universal.dmg](https://github.com/Totechnology/DITAutoImport/releases/download/v3.6.0/DITAutoImport-v3.6.0-Universal.dmg)，双击挂载后将 **`DITAutoImport.app`** 拖入 **`Applications`** 文件夹。
2. **首次打开若遇到 macOS Gatekeeper 提示「无法验证开发者 / 已损坏」**：
   因个人开源分发未附加付费 Apple 公证证书，在终端执行一条命令放行即可：
   ```bash
   xattr -dr com.apple.quarantine /Applications/DITAutoImport.app
   ```
   或在「应用程序」中按住 `Control` 键点击 `DITAutoImport.app` → 选择「打开」→「仍要打开」。

### 方式 B：从源码一键编译打包（无需完整 Xcode，仅需 Command Line Tools）
环境要求：**macOS 13.0+** · **Swift 5.9+**（执行过 `xcode-select --install` 即可，零第三方 Swift Package 依赖）。

```bash
git clone https://github.com/Totechnology/DITAutoImport.git
cd DITAutoImport

# 1. 拉取官方通用版 HandBrakeCLI 1.11.2 内核（首次编译自动拉取并校验）
./scripts/fetch-handbrake-cli.sh

# 2. 运行全量自动化自检套件（包含安全、多盘抽样重拷、转码、PDF、色彩科学与直播 CST 用例，输出 ALL PASS）
swift run DITSelfTest

# 3. 一键制作双架构 Universal (arm64 + x86_64) .app 与 .dmg 安装包
./scripts/build-dmg.sh
```

> 构建产物：`build/DITAutoImport.app` 与 `build/DITAutoImport-v3.6.0-Universal.dmg`（附 `.sha256` 校验文件）。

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


### macOS 27 命令行工具兼容说明

若当前 SDK 报缺少 SwiftUIMacros，且机器已安装 macOS 26.5 SDK，可在仓库目录运行以下命令。图形和媒体完整测试需要可用的 macOS 图形会话。

```bash
swift build --build-system native --sdk /Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk --product DITAutoImport
swift build --build-system native --sdk /Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk --product DITSelfTest
.build/debug/DITSelfTest --studio-logic-only
```
