# DITAutoImport v2.0 — Antigravity / Codex / WorkBuddy 协作规范 (`AGENTS.md`)

> 本文件位于仓库根目录，**Antigravity**、**Codex** 与 **WorkBuddy** 在打开主仓库或任意 Worktree 时均须优先读取并严格遵守本规范。

## 修改与交接日志（必做）

Codex、Gemini、Antigravity、WorkBuddy 共用 `AI_LOG.md`（位置见下方工作树说明）。按实际操作的工具署名，不能只写模型名。每个工具每轮有改动的任务各记一条，换工具前由上一位先写，涉及多个项目就分别记录。

1. **动手前**，先读最近几条日志和相关文件，核对已有改动及未完成项。保留用户和其他工具的工作。
2. **交付、提交或换手前**，核对自己的实际改动，按下方格式用中文追加到日志末尾。代码、界面、配置、脚本、资源、文档和回退都要记。部分完成或验证失败也要记录。仅讨论、查阅或检查且没有改动时免记。写日志本身不另记一条。
3. **只追加**。写前重读末尾，避免覆盖并行记录。更正时新增说明，保留历史。只写自己的改动，不记密钥、个人数据或本机绝对路径。不要用聊天回复、提交信息、工具私有记忆或版本发布日志代替。
4. **写后确认**，回读新增条目，在交付回复中注明日志路径和本条标题。若写入失败，说明原因并附完整待补条目，不能声称已记录。

```markdown
## YYYY-MM-DD HH:mm +08:00 | 实际工具名 | 一句话概括本次改动
- 目的：要解决什么问题。
- 改动：哪些行为从什么变成什么，影响哪个页面、功能或平台。
- 文件：列出相对路径及各自的改动，注明新增、修改、删除或重命名。
- 验证：实际执行的命令或手测步骤、结果及未覆盖项。没测就写明原因。
- 交接：遗留问题、风险与下一步。没有则写“无”。
```

时间按北京时间填写。文件不存在时先按本格式创建，标题用“项目名 · 开发日志”。

**DIT 的工作树**：在主目录使用本目录的 `AI_LOG.md`。在同级的 `DITAutoImport-wt-feature`、`DITAutoImport-wt-theme` 或 `DITAutoImport-wt-ui` 中，若同级主项目存在且允许读写，统一使用 `../DITAutoImport/AI_LOG.md`，标题附工作树名。主日志不可写时，在当前工作树根目录按同样格式记录，交接时说明待汇入主日志。合并时保留不同工具的记录，已汇入的条目不重复追加。沿用下方分工，Gemini 接手时遵循当前工作树的范围。

---

## 1. 角色总览（最新分工）
- **Antigravity（UI 与交互主力）**：主导 `wt/ui`（UI 布局/交互动效）与 `wt/theme`（配色与材质 Token）。
- **Codex（功能设计与引擎）**：主导 `wt/feature`（核心功能架构、`DITCore` 逻辑、性能与 `DITSelfTest` 单测）。
- **WorkBuddy（额度耗尽接力替补）**：仅在 Antigravity 或 Codex 额度不足时介入，按当前所在 Worktree 的职责边界无缝接力，或负责在 `main` 上合并发版。

## 2. 编译与自检基线
- **技术栈**：Swift 5.9 (`Package.swift`) · `DITCore`（核心库）+ `DITAutoImport`（SwiftUI 界面层）+ `DITSelfTest`（测试集）
- **当前版本**：`v2.0.0`（Linen & Clay 暖色低饱和毛玻璃 + 鼠标聚光 + 中心支点跷跷板物理交互）
- **验证命令**：
  ```bash
  swift build --product DITAutoImport
  swift build --product DITSelfTest && .build/debug/DITSelfTest
  ```

---

## 3. 三路 Worktree 职责隔离（严禁跨区越界修改）

| Worktree 路径 | 分支名 | 主导工具（替补） | 允许修改的文件范围 | 严禁触碰 |
| :--- | :--- | :--- | :--- | :--- |
| `/Users/m1pro15/.gemini/antigravity/scratch/DITAutoImport-wt-ui` | `wt/ui` | **Antigravity**（WorkBuddy 替补） | `MainWindowView.swift`、`TranscodeView.swift`、`LUTStudioView.swift`、`CopySpeedRingView.swift`、`ReportExportSheet.swift` 中的排版/视图结构/交互 | `Sources/DITCore/**` 业务逻辑、硬编码色值（必须引用 `LinenTheme`） |
| `/Users/m1pro15/.gemini/antigravity/scratch/DITAutoImport-wt-theme` | `wt/theme` | **Antigravity**（WorkBuddy 替补） | `BraunControls.swift` 中的 `LinenTheme` / `BraunTheme` / `AmbientLinenBackground` / `SeesawGlassCardModifier`、`NanoButton.swift` 色彩与材质、`scripts/make_dmg_background.swift` | `Sources/DITCore/**`、业务状态逻辑、`AppDelegate.swift` |
| `/Users/m1pro15/.gemini/antigravity/scratch/DITAutoImport-wt-feature` | `wt/feature` | **Codex**（WorkBuddy 替补） | `Sources/DITCore/**`、`AppDelegate.swift`、`AppState.swift`、`VolumeMonitor.swift`、`USBWatcher.swift`、`DITSelfTest/**` | 各 View 的视觉样式、毛玻璃参数、配色 Token |
| `/Users/m1pro15/.gemini/antigravity/scratch/DITAutoImport` | `main` | **主干集成与发版** | 仅用于合并 `wt/ui`、`wt/theme`、`wt/feature` 并执行 `./scripts/build-dmg.sh` | 禁止直接在 `main` 上做日常零散开发 |

---

## 4. 核心设计红线与工程铁律

1. **配色红线（`wt/theme` 与 `wt/ui` 必守）**
   - **严禁出现纯黑（`#000000` / `Color.black`）或大面积深暗块**，最深色为可可棕 `LinenTheme.ink`（`#4A4038`，仅用于文字）。
   - **严禁出现纯白（`#FFFFFF` / `Color.white`）做大面积底板**，卡片统一用暖纸色 `LinenTheme.surface`（`#FAF7F1`）+ `.ultraThinMaterial`。
   - **行动色唯一原则**：陶土色 `LinenTheme.clay`（`#C27C5A`）是唯一主行动色；`LinenTheme.slate` 仅作备盘 B 区分；`LinenTheme.sage` 仅作连接/校验通过状态。
   - **LUT 看片舞台保护**：`LUTStudioView` 中的对比舞台 `InteractiveLUTCompareCanvas` 故意**不启用跷跷板 3D 倾斜与光标聚光**，避免透视畸变和色偏干扰调色判断；其衬底保持中性灰 `LinenTheme.mat`（`#DAD6CF`）。

2. **交互与安全红线（`wt/feature` 与 `wt/ui` 必守）**
   - **源存储卡只读隔离**：绝不修改、删除或向源相机卡写入任何文件。
   - **所有状态回调统一走 `AppState`**：UI 层不得直接阻塞主线程；耗时 IO、哈希、转码与 Metal 渲染必须在后台执行。
   - **跷跷板方向校验**：`SeesawGlassCardModifier` 的 `axis: (x: -dy, y: dx, z: 0)` 已实测，保证鼠标移向哪侧边缘，该侧下沉、对侧翘起，禁止随意反转符号。
   - **窗口拖拽约束**：仅顶部 Header 允许拖动窗口（`isMovableByWindowBackground = false`）。

3. **提交与合并前必跑检查**
   - 每次在 Worktree 改完代码，必须先在**当前 Worktree 目录**下运行编译或测试，确认通过后再 `git commit` 到对应分支。
