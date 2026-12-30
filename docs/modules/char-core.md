# CharCore：核心领域模型与纯确定性状态机

`CharCore` 是整个项目的领域核心层（位于 [Sources/CharCore](../../Sources/CharCore)），仅依赖系统基础库（`Foundation`、`CoreGraphics`、`ImageIO` 及少量 `Darwin` 进程辅助），不依赖 `AppKit` 或 `SwiftUI`。

除配置与注册表的文件持久化存储、以及 `ExecutableLoungeBridge` 子进程执行器外，`CharCore` 中的路由器、反馈计时、桌宠几何、呈现姿态和滚轮策略全部是**无定时器、无隐式 I/O 的纯确定性状态机**——时间和外部观察结果全部由调用方作为显式输入传入，从而支持毫秒级确定性回归验证。

---

## 源码文件与职责清单

| 文件 | 核心类型 | 职责概述 |
| --- | --- | --- |
| [Models.swift](../../Sources/CharCore/Models.swift) | `WorkEnd`, `StopReason`, `SessionKey`, `SessionTarget`, `ObservationEvent`, `ReturnAnchor`, `NavigationOutcome`, `FocusContext` | 跨工作端会话标识、7 类停顿原因、观察事件、返回锚点与导航结果等基础值类型 |
| [SessionAccess.swift](../../Sources/CharCore/SessionAccess.swift) | `SessionVisit` | 封装一次点击或会话选择锁定的目标原生会话与待清除的停顿身份 |
| [AttentionRouter.swift](../../Sources/CharCore/AttentionRouter.swift) | `AttentionRouter`, `AttentionItem`, `AttentionBubble`, `HoldSnapshot`, `AttentionSnapshot` | 核心注意力路由器：会话状态转移、停顿过滤、按工作端聚合、优先级队列、实时在途请求同步、钉住起点（`isPinned`）、`nextDeadline` 截止期计算与 Lounge 同步 |
| [AttentionFeedback.swift](../../Sources/CharCore/AttentionFeedback.swift) | `AttentionOccurrence`, `AttentionNotice`, `AttentionEffect`, `AttentionFeedback` | 停顿身份建模、原因变化去重、250ms 批次声音合并、分级免打扰策略执行、300s 升级再次提醒与气泡平滑放大曲线 |
| [InlineFeedback.swift](../../Sources/CharCore/InlineFeedback.swift) | `InlineFeedbackRequest`, `FeedbackQuestion`, `FeedbackSubmission`, `FeedbackResult`, `InlineFeedbackLifecycle` | 实验性就地反馈请求格式校验、单选/多选/补充约束、提交在途跟踪与失效保护 |
| [ObservationGeneration.swift](../../Sources/CharCore/ObservationGeneration.swift) | `ObservationGeneration` | 插件热插拔与工作端启停时的配置代次水位线，拦截过期异步观察批次 |
| [Settings.swift](../../Sources/CharCore/Settings.swift) | `AppLanguage`, `AttentionDeliveryMode`, `CharSettings`, `CharSettingsStore` | 用户全局偏好模型（含按分组分级免打扰策略与快速指挥环开关）、异常数值归一化与 `settings.json` 原子读写 |
| [CompanionPreferences.swift](../../Sources/CharCore/CompanionPreferences.swift) | `CompanionPreferences` | 跨屏共享的桌宠放置方式、归一化坐标、大小（36–88 pt）、手动气泡距离覆盖（8–72 pt）与数量上限（2–12） |
| [CompanionGeometry.swift](../../Sources/CharCore/CompanionGeometry.swift) | `PetPlacement`, `CompanionGeometry`, `CompanionPlayback` | 420×420 局部画布几何、五种放置中心、气泡环形/内向弧轨道容量、折叠槽位与离场/进场缓动曲线 |
| [CompanionPresentation.swift](../../Sources/CharCore/CompanionPresentation.swift) | `CompanionPresentation` | 桌宠呈现深模块：统一管理放置迁移、拖动提交、Space/遮挡防抖与跨显示器焦点稳定选择 |
| [CompanionScrollPolicy.swift](../../Sources/CharCore/CompanionScrollPolicy.swift) | `CompanionScrollPolicy`, `AttentionPresentationGroup`, `CompanionSymbols` | 折叠气泡滚轮切换防抖（区分普通鼠标刻度、平滑插值脉冲与触控板累积/惯性）及三类呈现分组语义 |
| [CapabilityManifest.swift](../../Sources/CharCore/CapabilityManifest.swift) | `ClientInterface`, `PluginCapability`, `PluginConfigField`, `AdapterDescriptor` | 7 种进程插件能力枚举、声明式 `configSchema` 配置字段模型与运行时入口描述 |
| [IntegrationPlugins.swift](../../Sources/CharCore/IntegrationPlugins.swift) | `IntegrationPlugin`, `IntegrationPluginEntry`, `IntegrationPluginStore` | `schemaVersion: 3` 集成插件清单校验、用户配置覆盖持久化（`effectiveConfiguration`）、原子 `registry.json` 与内置插件 tombstone 管理 |
| [LoungeBridge.swift](../../Sources/CharCore/LoungeBridge.swift) | `BubbleVisualStyle`, `LoungeBridgeClient`, `ExecutableLoungeBridge`, `LoungePollBackoff`, `LoungeChoiceFormatting` | 开发版 Lounge (Cuckoo) 子进程桥接协议、指数退避状态机、多会话去重标题格式化与像素气泡视觉样式解析 |

---

## 核心子系统详解

### 1. 动态工作端与会话事件模型（`Models.swift`）

- **动态 `WorkEnd` 身份**：`WorkEnd` 是满足正则 `^[A-Za-z0-9][A-Za-z0-9._-]{0,127}$` 的字符串包装类型，而非封闭 `enum`。`WorkEnd.allCases` 列出 7 个内置自用工作端（`claudeCode`、`codexCLI`、`codexDesktop`、`deepseekDesktop`、`kimiCLI`、`kimiDesktop`、`pi`），外部 `.charintegration` 插件可以声明任意新 `workEnd` 身份而无需重新编译宿主。
- **7 种停顿原因（`StopReason`）**：
  - 高优先级交互类（优先级 `0`）：`question`（提问）、`approval`（审批请求）
  - 异常与资源限制类（优先级 `1`）：`failure`（失败）、`rateLimit`（限流）、`contextExhausted`（上下文耗尽）
  - 未知停顿（优先级 `2`）：`unclassified`（未分类停顿）
  - 常规完成（优先级 `3`）：`turnEnded`（轮次结束）
- **终端身份粘性保留**：在 `AttentionRouter.ingest(_:)` 中，若某 CLI 原生会话此前已通过 Hook 观察到明确的 `terminalSessionUUID`（且无 `tmuxPaneID`），后续仅来自本地日志、未携带终端环境的事件会自动继承先前的 `terminalSessionUUID` 与终端 `bundleIdentifier`，确保轮次结束时仍能精确聚焦原 Warp 面板。

### 2. 注意力路由器与往返状态机（`AttentionRouter.swift`）

`AttentionRouter` 在主线程单一执行器上维护所有活跃原生会话与注意力项：

```mermaid
stateDiagram-v2
  [*] --> Running: 观察到 running
  Running --> ConfirmingStop: 观察到 stopped(reason)
  ConfirmingStop --> Running: 过滤期内恢复 running
  ConfirmingStop --> ActiveItem: 持续停顿 >= filterSeconds
   [*] --> FilteredNewStop: 首次观察即为 stopped(reason)
  FilteredNewStop --> ActiveItem: 持续停顿 >= filterSeconds
  ActiveItem --> Viewed: 点击成功跳转 / 准确会话键盘焦点 / userInput 介入 / 就地反馈送达
  ActiveItem --> Ignored: 右键忽略
  ActiveItem --> PastItem: 会话恢复 running 或 closed（未查看）
  PastItem --> Viewed: 点击跳转（激活所属应用）或右键忽略
  PastItem --> ActiveItem: 再次停顿并通过 filterSeconds
```

- **连续气泡与停顿过滤期（`pendingCount`）**：曾被观察到处于 `running` 状态的会话进入 `.stopped` 后，在未满 `filterSeconds`（默认 10 秒）前计入 `AttentionBubble.pendingCount`——保留桌面气泡壳体并展示省略号“等待确认”徽标，避免运行气泡闪烁消失，但在过滤期满前不会创建注意力项或发出提醒音。
- **聚合排序规则（`precedes`）**：同一工作端内，当前仍在等待的项（`!isPast`）永远排在**已恢复注意力项**（`isPast == true`）之前；同状态下按 `StopReason` 优先级（0 → 3）、停顿时间 `stoppedAt` 升序、`nativeID` 字典序排列。
- **焦点自动已查看（`updateFocus`）**：仅当平台或插件提供经核验的精确键盘焦点会话（`FocusContext.exactSession`），或原生事件携带经验证的 `intervention == .userInput` 时，才自动清除对应提醒；仅把所属应用切到前台不会清除未点击的提醒。
- **Hold 状态与回城宽限期**：
  - 点击气泡成功切换应用（`.exact` 或 `.fallback`）后，根据 `OriginPolicy`（默认 `.original` 保留首次起点，可选 `.latest` 每次覆盖或 `.disabled` 不记录）建立 `HoldSnapshot`。
  - 当使用者停留在任一已启用的 Agent 应用前台（`focus.isAgent == true`）时，**Hold 宽限期**暂停计时；切往非 Agent 且非返回锚点的其他应用时累加 `elapsedGraceSeconds`，达到 `graceSeconds`（默认 300 秒）后自动结束 Hold。
  - 若使用者手动切回原返回锚点（`focus.sourceAnchorID == hold.anchor.id`），或点击桌宠 / 按 `Ctrl+B` 成功回城，Hold 自动结束。准确锚点回城失败但原界面仍存活时保留 Hold 供重试。

### 3. 注意力反馈与就地反馈状态机（`AttentionFeedback.swift` & `InlineFeedback.swift`）

- **`AttentionFeedback`（深模块 1）**：
  - 以 `AttentionOccurrence(key, stoppedAt)` 作为**停顿身份**。同一停顿期间原因变化（如从未分类变为提问）只更新原因并发出新原因首次通知，不重置停顿身份；恢复运行后再次停下才构成新停顿。
  - 将待发通知按 `AttentionPresentationGroup`（`interaction` 需关注、`issue` 发生问题、`ended` 轮次结束）做 **0.25 秒窗口合并**，避免并发停顿造成声音轰炸。
  - 每个工作端最早仍在等待的注意力项驱动气泡随等待时长平滑放大（`scale(age:)` 在 **300 秒**内按三次缓出从 `1.0×` 增长至 `1.5×`），并在满 300 秒时发出唯一一次 `.escalation` 再次提醒。静音（`soundEnabled == false`）只将 `audible` 置为 `false`，不影响气泡计龄放大与形象事件。
  - 正在展开就地反馈窗口的 `AttentionOccurrence` 会进入 `paused` 集合，暂停发出升级提醒。
- **`InlineFeedbackLifecycle`（请求级就地反馈）**：
  - 严格校验 `InlineFeedbackRequest.isValid`：各 ID 非空且 ≤1024 字节、整体 JSON ≤256 KiB、最多 32 题、每题最多 64 选项；`approval` 必须单题单选无文本，`shortReply` 必须单题无选项纯文本；单选问题默认选项与自定义文本互斥，仅当 `allowsSupplement == true`（且 `kind == .questionnaire`）时允许“单选选项 + 补充说明”。
  - 提交期间（`inFlight`）即使原生会话已提前恢复 `running`，仍保持提交中禁用态窗口直至收到回执；当收到 `.accepted` 回执且窗口未被用户关闭时，`AttentionRouter.completeFeedback` 会自动在同一工作端按优先级打开下一个有效待回答请求（连续续题）。任何失效或异常都会将该记录降级为 `visitOnly`，点击气泡直接跳转原生会话。

### 4. 桌宠几何、呈现姿态与滚轮策略（`CompanionGeometry` / `CompanionPresentation` / `CompanionScrollPolicy`）

- **轨道几何与容量**：`CompanionGeometry` 在固定 `420×420` 局部画布内计算桌宠帧与气泡槽位。桌面放置使用 360° 整圆轨道（至少 3 槽），四边贴边放置使用朝向桌面内部的有界圆弧（默认 140°，受边缘安全弦长约束，至少 2 槽）。当活跃工作端数量超出容量时，最后一个槽位自动转为折叠入口并展示最多 3 个 `18×18` 微缩预览泡。
- **手动覆盖与形象偏好优先级**：`CompanionPreferences` 维护 `customBubbleDistance` 与 `bubbleLimit`。用户手动拖动气泡距离或指定数量上限（2–12）时优先于形象包的 `behavior` 偏好；点击“重置”或选“自动”后恢复形象偏好或系统默认值。
- **`CompanionPresentation`（深模块 2）**：
  - 收敛普通拖动、跨模式迁移（`depart`/`edgeHide` 五次曲线离场 + `arrive`/`edgePeek` 阻尼弹性进场）和短反馈动作时钟。
  - **Space 与跨屏防闪烁设计**：系统 Space 切换或窗口遮挡（`occlusion`）通知绝不修改桌宠透明度、缩放或缩回量（交由 macOS WindowServer 原生呈现），仅用于设置 `displayHoldUntil` 暂缓跨屏跟随（Space 切换暂缓 `0.55s`，可见性变化暂缓 `0.40s`）。新焦点屏幕必须在可见且稳定后连续观察满 **`0.45s`** 才会触发跨屏迁移（详见 [ADR 0010](../adr/0010-attention-feedback-and-companion-presentation.md)）。
- **`CompanionScrollPolicy`**：仅在气泡发生折叠（`count > capacity`）时响应滚动；忽略触控板惯性阶段（`momentum`），识别部分鼠标驱动发出的无手势阶段平滑脉冲束（65ms 窗口仅消费起始一次），并对触控板精确滚动按首步 `6pt`、后续 `36pt` 距离阈值及 `180ms` 步进冷却节流。

### 5. 集成插件注册表（`IntegrationPlugins.swift`）

- `IntegrationPluginStore` 管理 `schemaVersion: 3` 的统一 Agent 插件目录（7 个内置 AI Agent 工作端条目，支持 `.charintegration` 目录与 `.charintegration.zip` 归档导入/导出，并在升级加载旧 `registry.json` 时自动将历史 `builtin.source.{tabbit,vscode,wechat}` 条目无损迁移至系统回城设置并清理）。
- `PackageArchiveIO` 提供供插件、形象与预设共享的 ZIP 中央目录预检（拒绝路径穿越、绝对路径、符号链接与体积/条目超限）与安全解包/打包基础设施。
- **冲突不变量**：同一时刻已启用的插件中，每个 `workEnd` 最多只能由一个插件拥有；每个目标应用 `bundleIdentifier` 最多只能启用一个精确回城适配器（`returnAdapter` 为 `tabbit`/`vscode` 或声明 `.origin` 能力）。
- **安全导入与 Tombstone**：`loadPackage` 拒绝任何包含符号链接、超过 8 MiB、入口不可执行或图标超过 `2048×2048` 的包；导入时先复制到临时 UUID 目录二次校验，再原子写入 `registry.json`。删除内置插件会记录到 `tombstones`，重启不会自动复活，只有用户显式点击“恢复已删除的内置插件”（`restoreBuiltIns()`）才会在不抢占用户替代插件的前提下恢复。

### 6. Lounge (Cuckoo) 开发版桥接（`LoungeBridge.swift`）

> 注：`LoungeBridge.swift` 及配套的 `BubbleVisualStyle` 像素气泡开关包含当前工作区未提交的开发版改动。

- **显式环境变量启用**：仅当环境变量 `CHAR_LOUNGE_BRIDGE` 指向可执行桥接程序（如 `cuckoo-char`）时启用；未设置时不注册工作端、不轮询。`WorkEnd.loungeCuckoo`（`"lounge.cuckoo"`）刻意不加入 `WorkEnd.allCases`，保证默认自用工作端列表与内置插件计数不受影响。
- **子进程隔离与超时边界**：`ExecutableLoungeBridge` 每次调用子进程时继承环境并强制注入 `LOUNGE_CUCKOO_LIVE_ONLY=1`（仅接管在线 daemon），限制 stdout 最大 2 MiB；`list` 默认 3 秒超时，`visit <id> <noticeId>` 默认 25 秒超时（超时后先 `SIGTERM`，150ms 后 `SIGKILL`）。
- **指数退避与状态同步**：`LoungePollBackoff` 正常以 `2.0s` 间隔轮询；失败时保留现有气泡不闪退，按 `4 → 8 → 16 → 30 秒` 指数退避，并仅在故障类型变化或恢复时向 stderr 输出一条去敏状态日志。`AttentionRouter.syncLoungeNotices` 将返回的 `LoungeBridgeNotice` 直接同步为注意力项（跳过本地 10s 停顿过滤，因远端 daemon 已完成停顿判定）；魔法气泡对 `isLoungeManaged` 自动降级为会话选择或直接跳转。
- **气泡视觉样式解析**：`BubbleVisualStyle.resolve` 按“用户设置 `agentBubbleStyles` 单端覆盖 → 插件清单 `bubbleVisualStyle` 声明 → `lounge.cuckoo` 默认 `.pixel` / 其余默认 `.standard`”三级优先级决定气泡渲染风格。

---

## 验证与关联文档

- **回归测试**：运行 `swift run char-core-checks`（源码位于 [Tests/CharCoreChecks](../../Tests/CharCoreChecks)，覆盖注意力路由、几何轨道、偏好覆盖、呈现防抖、就地反馈、观察代次、起点策略、插件注册表、设置归一化与 Lounge 桥接）。
- **关联文档**：
  - [CONTEXT.md](../../CONTEXT.md) · [attention-trip.md](../attention-trip.md) · [specs/agent-access-and-inline-feedback.md](../specs/agent-access-and-inline-feedback.md)
  - [integration-plugin-format.md](../integration-plugin-format.md) · [ADR 0002](../adr/0002-direct-bubbles-and-exact-return.md) · [ADR 0005](../adr/0005-single-return-anchor.md) · [ADR 0007](../adr/0007-unified-integrations-and-free-origins.md) · [ADR 0010](../adr/0010-attention-feedback-and-companion-presentation.md) · [ADR 0011](../adr/0011-request-scoped-native-feedback.md)
