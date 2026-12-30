# CharObservations：本地会话增量观察与信号分类

`CharObservations` 模块（位于 [Sources/CharObservations](../../Sources/CharObservations)）负责在不托管客户端进程、不重放启动前历史的前提下，从各客户端本地会话日志与显式 Hook 元数据流中增量提取标准化的 `ObservationEvent`。

该模块只依赖 `CharCore`、`Foundation` 与 `Darwin`，内部**不持有任何后台线程或定时器**——所有文件发现与增量读取均由宿主 `ObservationWorker` actor 按周期驱动调用。

---

## 源码文件与职责清单

| 文件 | 核心类型 | 职责概述 |
| --- | --- | --- |
| [DirectoryChangeMonitor.swift](../../Sources/CharObservations/DirectoryChangeMonitor.swift) | `DirectoryChangeMonitor` | 基于 `kqueue` (`EVFILT_VNODE`) 的非阻塞目录变更提示器，严格限制文件描述符占用上限 |
| [JournalDirectoryIndex.swift](../../Sources/CharObservations/JournalDirectoryIndex.swift) | `JournalDirectoryIndex` | 结合 `kqueue` 提示与目录 `device/inode/mtime/ctime` 缓存的日志目录树索引，支持软链重解析与周期对账 |
| [JournalReadCursor.swift](../../Sources/CharObservations/JournalReadCursor.swift) | `JournalReadCursor` | 512 KiB 分批原始字节读取游标，仅在完整换行处切分记录，处理半行留存、16 MiB 超长行丢弃及截短/轮转重置 |
| [LocalObservationPoller.swift](../../Sources/CharObservations/LocalObservationPoller.swift) | `LocalObservationPoller` | 统一观察协调器：管理 Claude、Codex 日志索引、共享 `harness-hooks.jsonl` 分发及 `KimiObservationPoller` |
| [ObservationClassifier.swift](../../Sources/CharObservations/ObservationClassifier.swift) | `ObservationClassifier`, `CodexSession` | Claude Code / Codex 本地 JSONL 日志与 Hook 事件分类器、根/子会话识别、Warp 终端环境变量身份注入 |
| [KimiObservationPoller.swift](../../Sources/CharObservations/KimiObservationPoller.swift) | `KimiObservationPoller` | Kimi CLI / Desktop 混合观察器：通过 Hook `SessionStart` 绑定工作端身份，再增量解析主 Agent 的 `wire.jsonl` |
| [NewAgentHooks.swift](../../Sources/CharObservations/NewAgentHooks.swift) | `KimiHookRecord`, `NewAgentHooks` | Kimi Hook 绑定/审批信封与 DeepSeek Harness Desktop 事件解码器 |
| [PiObservationClassifier.swift](../../Sources/CharObservations/PiObservationClassifier.swift) | `PiObservationClassifier` | pi 客户端显式扩展写入的精简事件信封分类器 |

---

## 增量读取与目录发现管线

为了在数百个历史项目目录与大型会话 JSONL 文件下保持极低的空闲 CPU 与系统调用开销，`CharObservations` 采用三层增量设计：

```mermaid
flowchart LR
  KQueue["DirectoryChangeMonitor (kqueue EVFILT_VNODE, 最多 64 fd)"] --> Index["JournalDirectoryIndex (目录 inode/mtime/ctime 缓存 + 5s 对账)"]
  Index --> Files["已排序日志文件列表 (revision 变更才重建)"]
  Files --> Stat["每轮轻量 C stat() 检查 size 与 inode"]
  Stat --> Cursor["JournalReadCursor (单次最多 512 KiB, 换行切分, <= 16 MiB/行)"]
  Cursor --> Classifier["各工作端 Classifier (仅输出状态变化事件)"]
```

### 1. 有界 `kqueue` 与目录树缓存（`DirectoryChangeMonitor` & `JournalDirectoryIndex`）

- **文件描述符预算**：`DirectoryChangeMonitor` 以 `O_EVTONLY | O_CLOEXEC` 打开被监听目录，上限取 `min(64, RLIMIT_NOFILE / 8)`，每次以零超时 `kevent` 非阻塞拉取发生 `WRITE / DELETE / RENAME / REVOKE / ATTRIB` 的目录路径。
- **先挂监听再枚举**：`JournalDirectoryIndex` 在枚举新目录或 inode 变化的目录前先注册 `watch`，消除“列举目录与注册监听之间漏掉新子目录写入”的竞态窗口。
- **未覆盖路径兜底与软链感知**：每次轮询始终解析根目录软链并 `stat` 根目录及超出 `kqueue` 预算的未监听目录；同时每 **5 秒**执行一次全树 `stat` 对账（`reconcileAfter`），确保即使内核队列溢出也不会永久漏掉新日志文件。

### 2. 原始字节游标与积压分批（`JournalReadCursor`）

- **启动 EOF 基线**：`LocalObservationPoller.start()` 将所有既有文件的游标直接设为当前字节长度（Codex 日志仅用 `autoreleasepool` 读取首行前 128 KiB 提取 `session_meta`），严格实现 [ADR 0003](../adr/0003-only-new-observations.md)“不回放历史状态”。
- **半行安全与轮转恢复**：应用写入 JSONL 时可能尚未刷出末尾 `\n`。`JournalReadCursor` 将未闭合尾部暂存在 `partial` 缓冲，绝不把半个 JSON 交给解析器；若检测到 `size < offset` 或 `inode` 改变（文件截短或日志轮转），自动归零游标重新读取。
- **内存峰值保护**：单次 `read` 最多读取 **512 KiB**；若文件仍有剩余字节，置 `hasPendingData = true` 通知宿主立即续读完同一唤醒批次，再推进注意力时钟（避免把睡眠期间“先停顿、后已恢复”的会话误报为未查看提醒）。单行超过 **16 MiB**（例如含大型 base64 截图的日志行）时进入 `discarding` 流式跳过，向 stderr 输出一条不含路径与正文的固定诊断，避免主进程内存暴涨。

---

## 各工作端信号分类与身份规则

不同客户端的本地存储结构差异极大，分类器严守“**只观察本地根会话、忽略子 Agent 与远程会话、只采信结构化字段而非自然语言猜测**”的原则：

| 工作端 | 数据源 | 根会话与工作端识别 | 停顿与介入分类要点 |
| --- | --- | --- | --- |
| **Claude Code** (`claudeCode`) | `~/.claude/projects/**/*.jsonl` + 可选 `char-hook` | 拒绝 `isSidechain == true`、路径含 `/subagents/`、非 `cli` 入口或 Hook 含 `agent_id` 的子会话 | 日志识别 `user`（过滤 `<local-command-stdout>`，识别 `/exit`、`/quit` 为 `.closed`）与 `assistant` `end_turn`；安装 Hook 后额外识别 `AskUserQuestion`/`Elicitation`（提问）、`PermissionRequest`（审批）、`StopFailure`（限流/失败）及手动 `UserPromptExpansion` (`slash_command` → `.userInput` 介入) |
| **Codex CLI / Desktop** (`codexCLI`, `codexDesktop`) | `$CODEX_HOME/sessions/**/*.jsonl` + 可选 `char-hook --codex` | 解析日志首行 `session_meta`：`originator` 含 `"desktop"` 归为 `codexDesktop`，否则归为 `codexCLI`；排除 `remote`/`cloud` 及含 `parent_thread_id` / `agent_path` / `subagent` 的子会话 | 日志识别 `task_started`/`turn_started`（运行）、`task_complete`/`turn_complete`（轮次结束）、`turn_aborted`（未分类）及 `request_user_input` 工具调用对（提问 → 收到对应 `call_id` 输出恢复运行）；Codex Hook 本身不区分 CLI/Desktop，必须关联本地 `session_meta` 后才采信 |
| **Kimi CLI / Desktop** (`kimiCLI`, `kimiDesktop`) | `harness-hooks.jsonl` (`char.kimi-hook.v1`) + `$KIMI_CODE_HOME/sessions/**/agents/main/wire.jsonl` | CLI 与 Desktop 共用会话目录，因此**必须先由 Hook `SessionStart` 的 `client_type` 绑定归属工作端**；未绑定的磁盘字节保持未读直至绑定到达，且只读 `agents/main/wire.jsonl` | `wire.jsonl` 识别 `turn.prompt`/`turn.steer`/`step.begin`（运行）、前台 `AskUserQuestion`（提问，`background: true` 除外）、`turn.ended`（`completed` 需无未决提问才算轮次结束；`failed` 区分 `provider.rate_limit` 与 `context.overflow`；`cancelled`/`blocked` 算未分类）；审批由 Hook `PermissionRequest`/`PermissionResult` 按 `turn_id` 与 `approval_id` 配对 |
| **DeepSeek Harness** (`deepseekDesktop`) | Desktop Cordis 插件写入 `harness-hooks.jsonl` | 仅接受 `client_type == "deepseek_desktop"` 且 `root_session == true` 的记录 | 直接映射结构化 `kind`（`running`、7 类 `StopReason` 与 `closed`），绑定 `com.deepseek.dsh` |
| **pi** (`pi`) | `~/.pi/agent/extensions/char` 写入 `harness-hooks.jsonl`（或内置 `pi.charintegration` 进程推送） | `schema == 1` 的显式扩展事件信封 | 识别 `running`、`question`、`settled`（`turnEnded`/`failure`/`unclassified`）与 `closed` |

### Warp 终端精确会话身份注入（`withTerminalIdentity`）

当 `char-hook` 在终端内被 CLI 客户端调用时，`ObservationClassifier.withTerminalIdentity(_:environment:)` 会检查环境变量：
1. 若存在 `TMUX_PANE`，记录 `tmuxPaneID`（此时无法一对一映射为独立 Warp 原生 pane，不设置 `terminalSessionUUID`）。
2. 若 `TERM_PROGRAM == "WarpTerminal"`，校验 32 位十六进制 `WARP_TERMINAL_SESSION_UUID` 与 `WARP_FOCUS_URL`（匹配 `warp://session/<uuid>` → `dev.warp.Warp-Stable`，或 `warposs://session/<uuid>` → `dev.warp.WarpOss`），在非 tmux 场景下写入 `terminalSessionUUID`，供 `CharPlatform` 中的 `WarpControl` 实现精确到具体终端标签/分屏的跳转与焦点核验。

---

## 按工作端独立热启停

`LocalObservationPoller.setEnabledWorkEnds(_:at:)` 支持在运行期单独停用或重新启用某个工作端：
- 停用某工作端时清除其 `lastEvents` 水位，但不触碰其他仍启用工作端的文件游标。
- 重新启用某工作端时，仅将该工作端对应的数据源重设到当前磁盘 EOF 基线并记录 `enabledAfter[end] = date`，既不重放停用期间的旧日志，也不打断其他正在观察的客户端。
- 当某个内置工作端被启用了 `monitor` 能力的进程插件（如 `codex-desktop-feedback.charintegration` 或 `pi.charintegration`）接管时，`CompanionRuntime` 会将其从 `localEnabled` 中剔除，避免本地日志轮询与进程适配器重复上报。

---

## 验证与关联文档

- **回归测试**：
  - `swift run char-observation-checks`（源码位于 [Tests/CharObservationChecks](../../Tests/CharObservationChecks)，覆盖目录发现、文件截短/超长行游标、Claude `/exit`、Kimi 绑定竞态与游标、DeepSeek/Kimi 新信号、pi 分类与插件接管）
  - `python3 Tests/check_hook_contracts.py "$(swift build --show-bin-path)/char-hook"`
  - `python3 Tests/check_new_agent_hooks.py "$(swift build --show-bin-path)/char-hook"`
- **关联文档**：
  - [observation-integration.md](../observation-integration.md) · [signal-feasibility.md](../signal-feasibility.md) · [new-agent-observation.md](../new-agent-observation.md)
  - [ADR 0001](../adr/0001-observe-native-sessions.md) · [ADR 0003](../adr/0003-only-new-observations.md) · [ADR 0004](../adr/0004-local-only-session-data.md) · [ADR 0006](../adr/0006-own-harness-adapters.md)
