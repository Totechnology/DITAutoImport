# Changelog · 版本更新日志

本文件完整记录 **DIT Auto Import (`DITAutoImport`)** 从初始版本 `v1.0.0` 至最新版 `v2.1.0` 的每一次版本迭代与架构升级。

---

## [2.1.0] - 2026-12-10
### 新增与升级 (Added & Changed)
- **左侧底部「设置」中心卡片 (`SettingsView`)**：
  - 在左侧导航栏底部固定新增「设置」陶瓷卡片，将原先散落在导卡页顶栏的全局项（**开机自动启动**、**默认校验摘要算法 `MD5 / SHA-256`**、**拷卡报告 PDF 与客户周报中心**、**运行日志与回滚脚本目录**、**硬件加速状态与版本信息**）统一收纳管理。
  - 一级导卡页顶部工具栏精简为仅保留与当前存储卡直接相关的 `手动选卡` 与 `刷新`。
- **最近任务与断点待续传支持手动删除（彻底取消续传）**：
  - 导卡页右侧「最近 10 条任务与断点续传」列表支持单条点击 `×` 删除以及顶栏 `清空全部`。
  - 删除待续传任务时，通过 `JournalStore.deleteInterruptedJob` 同步清除断点日志（`journal.json` / `journal.deltas.jsonl`）及主盘与所有备盘上未提交的 `.partial` 暂存目录（全程绝不触碰源存储卡），后续再次插入该存储卡**不再自动触发断点续传**。
- **全文件多线程极速拷贝 + 每满 `3 GB` 轻量抽样校验 (`Copier` & `JobRunner`)**：
  - 放开大体积视频与 RAW 素材的全尺寸多线程并发流式拷贝池（根据 Apple Silicon / Intel 性能核自动调度并发工作线程，不再局限于 `<= 32 MiB` 小文件）。
  - 取消耗时的逐文件全盘重读哈希阶段：读取源卡时零额外 I/O 顺带在内存中计算首、中、尾各 `1 MiB` 采样窗口摘要；按累计拷贝量**每满 `3 GB`**（外加任务收尾时）触发一次毫秒级首/中/尾轻量抽样校验与目录字节长度复核，检测到写入异常仍自动重拷恢复（实测 `1,200` 文件并发归档仅需 `0.55s`，吞吐 `>2,100 文件/秒`）。
- **直播页灰片实时挂载色彩空间转换 (`LiveCameraPreview` & `LivePreviewView`)**：
  - 第四页「直播」顶栏新增灰片色彩还原选择器，支持 `原片直出 (Rec.709)` 以及 `Sony S-Log3 / S-Log3.Cine / S-Log2`、`DJI D-Log M / D-Log`、`Canon C-Log3 / C-Log2 / C-Log`、`Fujifilm F-Log2 / F-Log`、`Panasonic V-Log`、`Apple Log`、`ARRI LogC4 / LogC3`、`RED Log3G10`、`Nikon N-Log`、`BMD Film Gen 5`。
  - 灰片信号接入时通过共享 Metal GPU 上下文实时执行 `33³` 3D LUT 色彩空间还原至标准 `Rec.709` 监看（切换曲线无需重启相机采集会话，`Rec.709` 直出模式下零额外开销），并提供**「按住灰片」**胶囊键随时一键对比原始灰片与还原画面。

---

## [2.0.0] - 2026-12-10
### 新增与重构 (Added & Changed)
- **全新第四页「直播」相机实时监看台 (`LiveCameraPreview` + `LivePreviewView`)**：
  - 原生接入 `AVFoundation` 硬件采集管线，支持 Sony α6700 / FX3 等机身 **USB 串流 (USB Streaming)**、HDMI 视频采集卡以及内置摄像头零延迟直采监看。
  - 支持热插拔自动刷新、外接相机优先默认选中、摄像头权限引导以及一键开关 **三分法 + 中心十字 DIT 构图辅助线**；切离直播页或关闭窗口时自动安全释放相机占用。
- **纯暖瓷白 (`#F8F8F5`) 视觉体系与纯矢量釉面陶瓷按键 (`NanoButton`)**：
  - 全局升级为高明度纯净**暖瓷白 (`#FCFCFA → #F8F8F5 → #F3F3EF`)** 与纯白釉面卡片 (`#FFFFFF`)、微凹白瓷槽 (`#F0F0EC`)，彻底去除偏棕暗沉底色与生硬纯黑色块。
  - 重写 `NanoButtonStyle` 为纯矢量 Retina 釉面陶瓷键帽（顶部高光釉边 + 1.5mm 瓷厚下沿微倒角 + 按压物理下沉反馈），告别位图拉伸模糊。
- **零卡顿 120Hz 渲染架构优化 (`BraunControls` & `MainWindowView`)**：
  - 移除根窗口级 `.onContinuousHover` 逐像素状态广播与全部 17 处 `.ultraThinMaterial` 高斯背景模糊重合成层；将未连卡设备轮播定时器下沉至独立子视图 `DisconnectedShowcaseCarouselView`。
  - 新增 `LinenHoverDriver` 半隐式欧拉弹簧驱动器（悬停静止即自动停表零开销 + 亚像素抖动过滤），固定卡片阴影半径消除逐帧离屏高斯重光栅化，界面全程丝滑跟手。

---

## [1.7.0] - 2026-12-08
### 性能与引擎架构升级 (Performance & Architecture)
- **彻底消除千级大文件量导卡 $O(N^2)$ 元数据瓶颈（实测 `1,200` 文件 `0.53s`，`2,249+ 文件/秒`）**：
  - **增量 JSONL 断点日志 (`IncrementalJournalWriter`)**：将每拷完 1 个文件就格式化重写整份 `journal.json` 升级为 $O(1)$ 单行 `~110B` 增量追加（`journal.deltas.jsonl`）+ 定时紧凑快照与断电自动回放恢复。
  - **流式追加运行日志 (`RunLog`)**：改用持久打开的 `FileHandle` 流式追加写入与环形缓冲，告别逐文件重拼整份 `.log`。
  - **单通哈希复核与小文件并发池**：消除拷贝后重复双倍读盘算哈希的冗余 I/O，并对中小文件引入多核并发拷贝池。
- **极速 Rec.709 视频色彩还原管线 (`Rec709ImportExporter` & `ColorPipeline`)**：
  - **本地高速 SSD 源复用**：导卡选择「原片与 Rec.709 两者都出」时，709 转码直接读取刚落盘的高速目标 SSD 副本（`copiedFileURLMap`），不再回读慢速存储卡。
  - **硬件直解 + 单通 3D LUT 融合 + 双路并行 H.265 10-bit 硬编**：无旋转素材绕过 `AVMutableVideoComposition` 直走 `AVAssetReaderTrackOutput`；`ColorPipeline.fuseCubes` 将技术 CST 与创意 LUT 预融合为单次 GPU `CIColorCube` 采样；支持 Apple Silicon 双路视频并行 VideoToolbox 硬件编码。
- **大队列 UI 虚拟化与 15Hz 节流**：
  - 全应用队列列表升级为 `LazyVStack` 按需虚拟化渲染，批量照片调色改为 $O(1)$ UUID 哈希表索引与 `15Hz` 进度节流刷新。

---

## [1.6.0] - 2026-12-03
### 新增 (Added)
- **多路径同步备份与目的地预设一键跑 (`DestinationPresetStore`)**：
  - 支持将一张素材卡/目录单次读取并同时并发写入多个目标磁盘（主盘 `A` + 备盘 `B` + `C`…），减少源卡读取磨损并对所有目标盘独立执行空间与防自拷预检。
  - 支持将常用多盘路径组合保存为命名预设（`存预设`），下次一键切换调用。
- **双端哈希比对（`MD5` / `SHA-256`）与自动重拷防损坏**：
  - 支持高速 `MD5` 与严格 `SHA-256` 算法切换；发现目标盘哈希或字节不匹配时自动删除损坏文件并重拷恢复（最多重试 3 次），彻底防范花屏与静默坏块。
- **三大场景化自定义转码 (`TranscodeScenario`)**：
  - 转码页新增 **代理制作**（1080p ProRes Proxy 轻量剪辑）、**存档备份**（原画幅 ProRes 422 HQ 原音直通）、**分发预览**（H.265 10-bit 体积码率平衡）一键场景预设，帧率（`24/25/30/60 fps`）、音频与码率策略均可自由微调。
- **拷卡报告 PDF 与甲方客户周报 PDF (`OffloadReportStore` + `PDFReportGenerator`)**：
  - 持久归档每次导卡校验记录，支持按日期范围（今日 / 本周 / 近 30 天 / 全部）与备注关键词筛选，一键导出排版精美的矢量 A4 **拷卡报告 PDF**（含多盘路径、速率、哈希清单）与 **客户周报 PDF**（含机型统计与每日数据量图表）。
- **圆环进度条与双拷左右分弧实时速率表 (`CopySpeedRingView`)**：
  - 导卡页采用以底部 6 点钟圆点为终点的精密圆环进度条并实时显示 `MB/s` 传输速率；双盘同步拷贝时左半圆代表**拷贝 A（博朗橙）**、右半圆代表**拷贝 B（精密青）**，双弧同步向底部终点汇聚。

---

## [1.5.0] - 2026-11-30
### 新增与优化 (Added & Improved)
- **导卡三模式确认弹窗与独立 `-709-` 平级归档目录 (`Rec709ImportExporter`)**：
  - 主操作按钮精简为 **「导入」**；检测到常规视频素材时自动弹出确认面板，提供 **1. `仅导出原片（默认）`**、**2. `仅导出还原 Rec.709`**（跳过灰片原片，直出 `{设备}-{YYYYMMDD}-709-{备注}`）、**3. `原片与 Rec.709 两者都出`**。
- **顶栏居中光学图标与品牌签名设计**：
  - 将应用镜头图标居中置顶，左侧配精密状态与硬件加速徽章，右侧配花体 `DIT Auto Import` 签名；窗口仅允许拖拽顶栏移动，彻底解决拖拽预览分割线时误拖整个窗口的问题。
- **固定几何画布 `LUT` 胶片调色台（内置 12 款大师胶片曲线 + 120fps 实时滑动对比）**：
  - 扩充至 **12 款** 内置 `33³` 3D LUT：**富士 6 款**（`Classic Neg`、`Classic Chrome`、开源 `Eterna` 电影软片、`Velvia 50`、`Pro 400H`、`ACROS 100`）、**柯达 4 款**（`Portra 400`、`Kodak 2383` 院线拷贝、`Gold 200`、`CineStill 800T`）、**拍立得 2 款**（`Polaroid SX-70`、`Polaroid 600`），并支持导入第三方 `.cube`。
  - 锁定工作台几何尺寸（缩放窗口不变形），升级为**实时左右滑动分割线对比** + **「按住看原图」**瞬时对比键 + GPU 图层透明度无极强度调节。
- **全局硬件加速中枢 (`HardwareAccelerator`) 与窗口内零延迟下拉框 (`BraunDropdownHost`)**：
  - 启动自动识别 Metal GPU、CPU 性能核与 VideoToolbox 硬件编码器；采用 Apple `Accelerate (vDSP)` SIMD 加速 LUT 强度混合；以窗口内 GPU 浮层替代原生延迟较高的 `NSPopover`。

---

## [1.4.0] - 2026-11-30
### 新增与修复 (Added & Fixed)
- **「技术色彩还原」与「创意 LUT 染色」双体系解耦**：
  - **导卡页**：专注安全归档与视频色彩模式自动识别（自动解析 Sony `M4ROOT/CLIP/*.XML` `CaptureGammaEquation` 及各品牌机型 Log 曲线，一键还原标准 `Rec.709`）。
  - **转码还原页**：专注专业编码格式转换与技术 CST 色彩空间转换。
  - **LUT 染色页**：独立为左侧第三页，统一支持 **照片（JPG / HEIC / RAW）** 与 **视频（MP4 / MOV / MXF）** 创意胶片染色导出。
- **全局统一自定义下拉与分段控件 (`BraunControls`)**：全面替换系统原生灰底菜单，统一视觉语言并修复队列改参后直接重新导出的交互闭环。

---

## [1.3.0] - 2026-11-29
### 新增 (Added)
- **全厂商色彩空间转换引擎 (`ColorPipeline` CST)**：预设 22 种相机与电影工作色彩空间（覆盖 Sony / DJI / Canon / Fujifilm / Panasonic / RED Log3G10 / ARRI LogC3 & LogC4 / DaVinci Wide Gamut / ACEScct / Apple Log / Nikon N-Log / BMD Gen 5），默认带高光电影感滚降还原至 `Rec.709`，勾选「进阶」支持任意色彩空间互转。
- **照片无损套 LUT 导出 (`PhotoLUTProcessor`)**：支持 JPG / HEIC 及 macOS 原生 `CIRAWFilter` 解码相机 RAW，完整保留拍摄 EXIF / TIFF / GPS 元数据并输出至 `/lut` 子目录（提供 `仅 JPG` / `仅 RAW` / `两者同时处理` 三种策略）。

---

## [1.2.0] - 2026-11-26
### 新增与优化 (Added & Changed)
- **双架构 Universal `.dmg` 安装包流水线**：新增 `scripts/build-dmg.sh` 与 `scripts/fetch-handbrake-cli.sh`，一键构建同时原生支持 Apple Silicon (`arm64`) 与 Intel (`x86_64`) 的拖拽式 `.dmg` 镜像与 SHA-256 校验文件。
- **Apple ProRes 全系列 + RED Log3G10 + 扩展编码矩阵**：原生 GPU 加速支持 `ProRes 422 Proxy / LT / 422 / HQ / 4444 / 4444 XQ`，并扩展 HandBrake `DNxHR`、`H.265 10-bit`、`x265 10/12-bit`、`SVT-AV1 10-bit`、`VP9 10-bit` 与数学无损 `FFV1`。
- **Nano Banana 设备轮播与动态绿线接入态**：未插卡时轮播展示各品牌器材插画，插卡后按实际接入台数动态展示绿线接通卡片；已完成记录退出软件自动清空，中断任务跨重启持久保留续传。

---

## [1.1.0] - 2026-11-26
### 新增 (Added)
- **五大相机厂商自动识别与型号握手**：支持 **Sony · DJI · Canon · Fujifilm · Panasonic** 目录特征、IOKit USB 硬件握手及 EXIF / XML / MP4 机型名称自动提取。
- **持久化设备与存储卡自定义命名 (`DeviceAliasStore`)**：支持按「仅此存储卡」或「同型号相机」永久记忆机位别名（如 `A机-R5`、`B机-FX3`）。
- **二级视频转码工作台**：集成左侧页面导航与官方 `HandBrakeCLI 1.11.2` 视频转码引擎。

---

## [1.0.0] - 2026-11-26
### 初始发布 (Initial Release)
- **源存储卡 100% 只读安全导卡流水线**：同卷自拷硬拒绝、磁盘可用空间预检、`.partial` 暂存目录拷贝、文件数/字节数/MD5 校验、原子改名提交与独立目录复核。
- **大疆 Pocket `3.04s` 短片自动合成 Apple Live Photo (`LivePhotoGenerator`)**：精准识别 `3.04 ± 0.005s` 单音轨素材，无损生成配对 `HEIC + MOV`（写入 `ContentIdentifier` 实况标识），导入 macOS / iOS「照片」即可长按播放。
- **审计日志与一键废纸篓安全回滚 (`RunLog`)**：每次导卡自动生成时间戳日志与 `--apply` 回滚脚本（仅将目标盘本次新建归档移入废纸篓，绝不触碰源卡）。
