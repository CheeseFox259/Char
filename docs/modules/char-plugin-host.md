# CharPluginHost：进程能力插件宿主与协议传输

`CharPluginHost` 模块（位于 [Sources/CharPluginHost](../../Sources/CharPluginHost)）实现 [ADR 0008](../adr/0008-process-capability-plugins.md) 确立的进程能力插件宿主。它通过本地 `stdin`/`stdout` JSON Lines（协议版本 `1`）管理外部 Node.js、Python 3 或原生可执行适配器，使任何第三方客户端无需修改和重编译 Char 宿主即可接入状态监控、精确会话跳转、精确往返起点、就地反馈与客户端配置安装维护。

> **安全边界提示**：进程适配器隔离了语言 ABI 与宿主崩溃边界，但子进程以当前登录用户权限运行，**不是操作系统权限沙箱**。因此宿主在用户导入含 `adapter` 的 `.charintegration` 包时会弹出明确信任确认提示。

---

## 源码文件与职责清单

| 文件 | 核心类型 | 职责概述 |
| --- | --- | --- |
| [AdapterProcess.swift](../../Sources/CharPluginHost/AdapterProcess.swift) | `AdapterProcess`, `AdapterFailure` | 单子进程与有序管道传输层：进程拉起、JSONL 帧解析、请求/响应匹配、推送事件（含 `liveSnapshot`）与反馈队列、64 MiB 私有磁盘溢写缓冲、`interaction-v1` 能力协商，以及最多 32 行去敏有界 `stderr` 诊断环形缓冲 |
| [CapabilityHost.swift](../../Sources/CharPluginHost/CapabilityHost.swift) | `CapabilityHost`, `PluginReadiness`, `PluginHealth` | `@MainActor` 插件生命周期协调器：按需连接与握手、合并用户覆盖配置（`effectiveConfiguration`）热重启、常驻 vs 瞬态进程调度、有界诊断收集、方法级能力鉴权、外部监控流接管与就地反馈核验/提交 |
| [StableNativeDeployment.swift](../../Sources/CharPluginHost/StableNativeDeployment.swift) | `StableNativeDeployment` | 启动时将 App Bundle 内的 `char-hook` 与 `NativeIntegrations` 原子部署至 `~/Library/Application Support/Char/runtime/`，生成统一子进程环境变量 |

---

## JSON Lines v1 进程协议与能力矩阵

宿主向子进程 `stdin` 发送单行 JSON 请求 `{"version":1,"id":"<uuid>","method":"...","params":{...}}`，子进程在 `stdout` 输出单行响应或异步推送帧（单帧上限 **1 MiB**，`stderr` 定向至 `/dev/null`）：

| 声明能力 (`PluginCapability`) | 允许的方法 / 推送帧 | 进程驻留策略 | 超时预算 |
| --- | --- | --- | --- |
| *(基础握手)* | `hello`、`inspect` | 连接建立必调 | 3 秒 |
| `monitor` | `start`、`stop`；异步推送 `{"version":1,"event":{...}}` | 常驻（启用且 `inspect == .ready` 时保持运行） | 3 秒 |
| `visit` | `visit` | 若未声明常驻能力，单次请求完成后立即退出 | 3 秒 |
| `origin` | `capture`、`check`、`focus`、`release` | 常驻（持有 opaque 返回锚点 token 生命周期） | 3 秒 |
| `lifecycle` | `install`、`update`、`uninstall`（未启用插件也可通过瞬态进程执行） | 若仅声明 `lifecycle`，操作完成后立即 `defer` 终止 | **15 秒** |
| `feedback` *(需 `monitor` + `interaction-v1`)* | `feedback.check`、`feedback.submit`；异步推送 `{"version":1,"feedback":{...}}` | 常驻（绑定特定 `instanceID`） | 总计 3 秒截止期 |
| `sessionFocus` *(需 `monitor` + `interaction-v1`)* | `session.focus`（仅当前台键盘焦点应用匹配该插件 `bundleIdentifier` 时调用） | 随 `monitor` 常驻 | 3 秒 |
| `intervention` *(需 `monitor` + `interaction-v1`)* | 允许在推送 `event` 中携带 `"intervention":"userInput"` | 随 `monitor` 常驻 | — |

---

## 核心机制剖析

### 1. 有界内存队列与 64 MiB 磁盘溢写缓冲（`AdapterProcess.swift`）

当被监控客户端在短时间内爆发大量状态事件时，若无限制解码进内存会导致宿主内存激增，若阻塞管道又会卡死 RPC 响应（如 `feedback.check` 或 `visit`）：
- **双层缓冲架构**：`AdapterProcess` 在私有串行队列 `Char.plugin.transport` 上维护最多 **4096 条**解码后 `ObservationEvent` 与 **64 条** `InlineFeedbackRequest`。
- **临时文件溢写与原地压缩**：一旦内存队列满（或已有未读溢写记录），后续推送行会带 4 字节大端长度头写入权限 `0600` 的临时文件 `char-adapter-backlog-<uuid>`（总上限 **64 MiB**），同时请求响应（带 `id` 的回复帧）依然直通 `CheckedContinuation`，不受事件积压阻塞。宿主每次 `drainEvents()` / `drainFeedbackRequests()` 时自动回填内存队列，并在已读偏移超过 1 MiB 且过半时原地紧凑截短文件，全部读空后立即删除临时文件。
- **身份越权拦截**：`decodeEvent` 与 `decodeFeedback` 强制核对推送帧中的 `workEnd` 必须严格等于该插件清单声明的 `plugin.workEnd`——任何插件都无法伪造其他工作端的事件或接管任意 `bundleIdentifier`（仅对声明 `dev.warp.Warp-Stable` 的 CLI 插件放行已核实的 `dev.warp.WarpOss` 变体）。

### 2. 连接握手、内置接管与反馈事务核验（`CapabilityHost.swift`）

```mermaid
sequenceDiagram
  participant Host as CapabilityHost (@MainActor)
  participant Proc as AdapterProcess
  participant Router as AttentionRouter

  Host->>Proc: 启动进程 (注入 CHAR_PLUGIN_ID / CHAR_WORK_END / CHAR_PLUGIN_CONFIG 等)
  Host->>Proc: request("hello") (3s)
  Proc-->>Host: {protocolVersion: 1, extensions: ["interaction-v1"], feedbackKinds: [...]}
  Host->>Proc: request("inspect") (3s)
  Proc-->>Host: {status: "ready" | "notInstalled" | "reloadRequired" | "unavailable"}
  opt 具备 monitor 能力且 status == ready
    Host->>Proc: request("start")
    Note over Host: 将 workEnd 加入 monitoredWorkEnds，接管内置日志观察流
  end
  Proc-->>Host: 推送 event / feedback -> 触发 onDataAvailable 唤醒宿主 tick
  opt 用户提交就地反馈 (submitFeedback，共用 3s deadline)
    Host->>Proc: feedback.check (核验 instanceID / requestID / revision 仍有效)
    Host->>Proc: feedback.submit (携带 submissionID 与 answers)
    Proc-->>Host: {status: "accepted" | "rejected" | "expired" | "externallyAnswered" | ...}
    Host->>Router: completeFeedback(submission, result)
  end
```

- **无缝接管内置观察流（`monitoredWorkEnds`）**：只有当声明 `.monitor` 的插件完成 `hello` → `inspect == .ready` → `start` 且当前进程存活、`instanceID` 匹配时，`CapabilityHost.monitoredWorkEnds` 才会包含该 `WorkEnd`。此时宿主才会停用该工作端的内置日志观察器；若插件未安装或异常退出，健康状态记为 `.unavailable` 并可无缝回退或等待 10 秒重试周期重连。
- **实例级失效保护**：每个 `AdapterProcess` 拥有唯一 `instanceID`。一旦插件重启、停用、重导入或配置变更，绑定旧 `instanceID` 的精确返回锚点（`CapabilityOrigin`）和在途/打开的就地反馈请求（`invalidateFeedbackInstances`）立即失效，绝不跨进程实例混用 opaque token。

### 3. 稳定原生运行目录部署（`StableNativeDeployment.swift`）

早期开发中客户端配置若直接写入开发构建路径（如 `build/Char.app/...`）或临时挂载路径，移动或升级应用后客户端 Hook 就会失效。`StableNativeDeployment.prepare(bundle:support:)` 在每次启动时：
1. 创建权限 `0700` 的 `~/Library/Application Support/Char/runtime/` 目录。
2. 对比字节内容变化后，以 `.atomic` 方式将 Bundle 内的 `Contents/MacOS/char-hook`（`0700`）与 `Contents/Resources/NativeIntegrations/`（`0600`）同步到该稳定目录。
3. 向所有插件进程统一注入 `CHAR_HOOK_BINARY`、`CHAR_HOOK_EVENTS`、`CHAR_NATIVE_ROOT`、`CHAR_SUPPORT_DIRECTORY` 及包含 `/opt/homebrew/bin`、`/usr/local/bin` 的 `PATH`，确保插件的 `install`/`update` 写入外部客户端配置的永远是跨升级稳定的用户支持目录路径。

---

## 验证与关联文档

- **回归测试**：
  - `swift run char-plugin-checks`（源码位于 [Tests/CharPluginChecks](../../Tests/CharPluginChecks)，覆盖协议握手、反馈核验与提交、Codex 异步卡片及 pi 反馈适配器契约）
  - `swift run char-plugin-check inspect <package>` / `swift run char-plugin-check replay <package> <events.jsonl>`
- **关联文档**：
  - [capability-adapter-protocol.md](../capability-adapter-protocol.md) · [plugin-development.md](../plugin-development.md) · [plugin-inline-feedback.md](../plugin-inline-feedback.md) · [plugin-performance.md](../plugin-performance.md)
  - [ADR 0008](../adr/0008-process-capability-plugins.md) · [ADR 0011](../adr/0011-request-scoped-native-feedback.md)
