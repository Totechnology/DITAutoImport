# DITAutoImport v2.0 — Antigravity / Codex / WorkBuddy 协作规范 (`AGENTS.md`)

> 本文件位于仓库根目录，**Antigravity**、**Codex** 与 **WorkBuddy** 在打开主仓库或任意 Worktree 时均须优先读取并严格遵守本规范。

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
