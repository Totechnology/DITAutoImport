# 核心安全逻辑与架构规格 (Core Safety & Logic Specification)

本软件围绕摄影现场 **DIT（数字影像工程师）数据零丢失** 原则设计，核心约束如下：

## 1. 源卡绝对只读不变量
- 源存储卡全程仅通过只读方式遍历和打开文件，**绝不存在任何写入、改名、覆盖、`moveItem` 或“拷后删”逻辑**。
- **同卷写入硬拒绝**：`Preflight` 通过卷 UUID（`URLResourceKey.volumeUUIDStringKey`）比对源卡与目标目录所在磁盘，拒绝同卷自拷与目录包含关系。
- **10 GB 安全余量空间预检**：拷贝开始前校验目标卷可用空间 `>= 导入素材总大小 + 10 GB`（含 DJI 实况生成所需估算缓存）。

## 2. 六阶段原子导入流水线
1. **只读扫描 (`Scanner`)**：忽略系统隐藏文件（`.` 开头、`._.Trashes`、`Spotlight-V100` 等），按品牌目录结构与日期分组，并将配套 Sidecar（如 Sony `.XML`、DJI `.LRF`/`.SRT`、Canon `.THM`）绑定主素材同行。
2. **`.partial` 暂存写入 (`Copier`)**：所有文件先行写入 `<目标名>.partial` 临时目录，单文件先校验大小并流式计算源/目标双端 **MD5**。
3. **断点续传 (`JournalStore`)**：每完成一个文件即原子写入 `~/Library/Application Support/DITAutoImport/jobs/<jobId>/journal.json`；若中途拔卡或重启软件，`.partial` 与中断任务持久保留，插卡后自动校验已完成文件并仅续传剩余文件。
4. **全量校验 (`Verifying`)**：拷贝阶段结束后重新遍历 `.partial` 目录，逐一核对文件总数、精确字节数与完整 MD5。
5. **Apple 实况自动生成 (`LivePhotoGenerator`)**：针对 DJI 卡片中精确满足 `3.04 ± 0.005s` 且 `音轨数 == 1` 的短片，提取关键帧生成 `HEIC` 静态图（写入 `MakerApple["17"] = UUID`）与 `MOV` 视频轨（写入 `mdta/com.apple.quicktime.content.identifier = UUID` & `still-image-time`），并独立回读配对验证通过。
6. **原子提交与独立复核 (`Committing + Audit`)**：通过后才将 `.partial` 原子重命名为正式目录（冲突自动追加 `-02`、`-03`），随后不复用任何内存计数器对磁盘正式目录执行独立复核，并生成带时间戳的运行日志与只操作目标端的废纸篓回滚脚本（需显式加 `--apply` 才会执行）。
