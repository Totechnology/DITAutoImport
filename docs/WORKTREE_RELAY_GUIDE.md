# DITAutoImport v2.0 — 桌面总控接力与 Worktree 协作文档

> **文件位置**：本文件保存在桌面（`DITAutoImport_v2_接力文档.md`）及仓库 `docs/WORKTREE_RELAY_GUIDE.md`。无论使用 **Antigravity**、**Codex** 还是 **WorkBuddy**，均可直接读取本文件。

---

## 一、最新协作分工与 Worktree 路径总览

| 负责工具 | 分支名 | 本地绝对路径 | 职责边界 |
| :--- | :--- | :--- | :--- |
| **Antigravity（主力）** | `wt/ui` | `/Users/m1pro15/.gemini/antigravity/scratch/DITAutoImport-wt-ui` | **UI 布局与交互**：SwiftUI 页面结构、跷跷板/聚光交互、弹窗与列表排版 |
| **Antigravity（主力）** | `wt/theme` | `/Users/m1pro15/.gemini/antigravity/scratch/DITAutoImport-wt-theme` | **配色与材质**：`LinenTheme` 色板、毛玻璃参数、光效与按钮质感（无黑无纯白） |
| **Codex（主力）** | `wt/feature` | `/Users/m1pro15/.gemini/antigravity/scratch/DITAutoImport-wt-feature` | **功能设计与引擎**：`DITCore` 业务功能、性能/并发优化、`AppState` 状态与 `DITSelfTest` |
| **WorkBuddy（替补）** | 按需接入上述任意路径 | 没额度时接力对应 Worktree 或主仓库 | **额度耗尽时接力替补** + **主干合并与 DMG 打包** |
| **主干集成（发版用）** | `main` | `/Users/m1pro15/.gemini/antigravity/scratch/DITAutoImport` | 仅用于合并三路分支并运行 `./scripts/build-dmg.sh` |

---

## 二、给 Codex（功能设计与引擎 · `wt/feature`）的专属指令

在 Codex 打开 `/Users/m1pro15/.gemini/antigravity/scratch/DITAutoImport-wt-feature` 后，直接粘贴以下指令：

```text
你现在接手 DITAutoImport v2.0 的【功能设计与核心引擎组】，工作目录是：
/Users/m1pro15/.gemini/antigravity/scratch/DITAutoImport-wt-feature（分支 wt/feature）。

请先阅读本目录下的 AGENTS.md 和 docs/LOGIC_SPEC.md。你的职责边界与规范如下：
1. 你负责功能设计、业务逻辑与性能优化，只修改 Sources/DITCore/、AppDelegate.swift、AppState.swift、VolumeMonitor.swift、USBWatcher.swift、Sources/DITSelfTest/。
2. 严禁修改视图层的排版与配色（UI 与交互由 Antigravity 在 wt/ui 和 wt/theme 负责）；若新功能需要向 UI 暴露数据或操作，只在 AppState 中新增 @Published 属性或回调闭包，并在汇报中写明接口签名供 UI 侧对接。
3. 严守源存储卡只读隔离原则，禁止向相机卡写入任何文件；耗时 IO/转码必须异步执行，不得阻塞主线程。
4. 每次修改后必须运行全量编译与自检：
   swift build --product DITAutoImport && swift build --product DITSelfTest && .build/debug/DITSelfTest
   全部 PASS 后提交到 wt/feature 分支，并向我汇报改动文件、AppState 新增接口及测试结果。
```

---

## 三、给 WorkBuddy（额度不足时的替补接力）专属指令

平时有额度时由 **Antigravity 改 UI/交互/配色**、**Codex 设计并实现功能**。当你某天额度用完需要 **WorkBuddy** 顶上来接力时，按当前要接的活复制下面对应指令即可：

### 3.1 让 WorkBuddy 接力「UI / 交互 / 配色」（替补 Antigravity）
```text
我现在 Antigravity 额度不足，需要你接力完成 DITAutoImport v2.0 的 UI/交互/配色任务。
请进入目录：/Users/m1pro15/.gemini/antigravity/scratch/DITAutoImport-wt-ui（改配色则进 DITAutoImport-wt-theme）。
先阅读根目录 AGENTS.md。

接力规范：
1. 严禁修改 Sources/DITCore/ 核心逻辑；严格遵守 Linen & Clay 规范（无纯黑、无纯白底板、陶土色 Clay 为唯一主行动色、LUT 看片舞台保持中性灰且不加 3D 倾斜）。
2. 每次改完 SwiftUI 后必须执行真实渲染自检：
   swift build --product DITAutoImport
   mkdir -p /tmp/dit_preview && .build/debug/DITAutoImport --verify-gui-assets --render-preview /tmp/dit_preview
   检查 /tmp/dit_preview/ 截图确认无文字遮挡、无越界、色调和谐。
3. 确认无误后 git commit 到当前分支（wt/ui 或 wt/theme），并向我汇报改动内容与截图路径。
```

### 3.2 让 WorkBuddy 接力「功能开发」（替补 Codex）
```text
我现在 Codex 额度不足，需要你接力完成 DITAutoImport v2.0 的功能开发。
请进入目录：/Users/m1pro15/.gemini/antigravity/scratch/DITAutoImport-wt-feature（分支 wt/feature）。
先阅读根目录 AGENTS.md 和 docs/LOGIC_SPEC.md。

接力规范：
1. 只修改 Sources/DITCore/、AppDelegate.swift、AppState.swift、VolumeMonitor.swift、USBWatcher.swift、Sources/DITSelfTest/，不碰 UI 样式。
2. 严守源卡只读隔离与异步后台处理。
3. 改完必须跑通：
   swift build --product DITAutoImport && swift build --product DITSelfTest && .build/debug/DITSelfTest
   全部 PASS 后 git commit 到 wt/feature。
```

### 3.3 让 WorkBuddy 负责「合并分支 & 打包桌面 App」
```text
请进入主仓库目录：/Users/m1pro15/.gemini/antigravity/scratch/DITAutoImport（分支 main）。
先阅读 AGENTS.md。请依次将 wt/theme、wt/ui、wt/feature 合并回 main：
1. 执行：
   git merge --no-ff wt/theme -m "merge: theme"
   git merge --no-ff wt/ui -m "merge: ui"
   git merge --no-ff wt/feature -m "merge: feature"
   如遇冲突，严格按「Theme 保留 LinenTheme/材质、UI 保留视图布局/交互、Feature 保留 AppState/DITCore 逻辑」解决。
2. 跑通测试并打包双架构 DMG + 同步桌面 App：
   swift build --product DITSelfTest && .build/debug/DITSelfTest
   ./scripts/build-dmg.sh && cp -R build/DITAutoImport.app /Users/m1pro15/Desktop/DITAutoImport.app
```

---

## 四、当前接力状态与待办任务清单（开工前看这里）

> **说明**：前面一～三节是「固定规则」，**本节是每次开工的「实时任务单」**。下次发给 Codex 或 WorkBuddy 前，只需改一下这里的勾选和需求描述即可。

### 4.1 当前状态面板
- **目前代码基线**：`v2.0.0`（暖瓷白 + 釉面陶瓷按钮 + 零卡顿按需弹簧跷跷板 + 第四张卡片「直播」USB 相机直采监看，本机 `DITSelfTest` 与 `--live-camera-only` 全量通过）
- **当前接力安排**：
  - `wt/feature`（功能设计）：由 **Codex** 负责
  - `wt/ui` / `wt/theme`（UI 与配色）：由 **Antigravity** 负责（如 Antigravity 没额度，由 **WorkBuddy** 顶替进入对应目录）
- **给 Codex 的已知环境提示（重要）**：
  - 本机终端实测 `DITSelfTest`（含 A6700 测试视频生成）**已全量通过**。若 Codex 在**云端/隔离沙盒**中运行测试，macOS 沙盒可能拦截 `AudioToolbox` 导致 `AVAssetWriter` 无法添加 AAC 音轨；**不要为了绕过沙盒去改动 `FixtureGenerator` 的真实编码参数**，请在代码层按正常 macOS 环境编写并在最终由本机终端跑通 `DITSelfTest`。

### 4.2 当前待办需求池（把你要做的写在这里）
- [ ] **功能 1（给 `wt/feature` · Codex）**：*（待填写你的下一个功能想法，例如：新增某种相机格式识别 / 导出速度优化 / 新策略等）*
- [ ] **UI / 配色 1（给 `wt/ui` 或 `wt/theme` · Antigravity / WorkBuddy）**：*（待填写你要微调的界面细节，若暂无改动则先待命）*

---

## 五、日常一句话记忆法

- **Antigravity** → 打开 `wt-ui` / `wt-theme`：**做 UI、交互、配色**
- **Codex** → 打开 `wt-feature`：**设计功能、写核心逻辑和单测**
- **WorkBuddy** → **备用替补**：哪边没额度就打开对应的 Worktree 顶上，或者最后在主目录合并打包
