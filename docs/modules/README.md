# Char 项目分模块文档总览

Char 是一个纯本地运行的 macOS 跨工作端注意力路由器（Cross-Harness Attention Router）。它以旁路方式观察同时运行于不同终端或桌面应用中的**原生会话**，按**工作端**在桌宠旁聚合为**注意力气泡**，支持单击直达、实验性**魔法气泡**（会话选择与**就地反馈**），以及通过单一**返回锚点**（**Hold 状态** + `Ctrl+B`）**回城**到离开前的工作界面。

本目录按源码工程模块拆解 Char 的职责边界、核心类型、状态机与数据流，并将仓库现有的 40+ 篇专题文档与 11 篇架构决定（ADR）映射到对应模块。领域概念统一遵循根目录 [CONTEXT.md](../../CONTEXT.md) 的术语表。

---

## 核心设计原则

| 原则 | 说明 | 决策依据 |
| --- | --- | --- |
| 旁路观察，不托管会话 | Char 只读取本地日志或接收显式原生 Hook/插件信号，不接管 Agent 的启动、生命周期或对话上下文 | [ADR 0001](../adr/0001-observe-native-sessions.md)、[ADR 0006](../adr/0006-own-harness-adapters.md) |
| 仅提醒运行期新事件 | 启动时将本地日志定位到 EOF，不回放启动前的历史等待或旧轮次结束；睡眠唤醒作为同一连续批次处理 | [ADR 0003](../adr/0003-only-new-observations.md) |
| 会话数据纯本机处理 | 无网络遥测、无云端同步、不调用模型；状态气泡仅显示图标与计数，就地反馈仅在有效当前请求内展示 | [ADR 0004](../adr/0004-local-only-session-data.md) |
| 单一返回锚点贯穿往返 | 首次（或按设置选最近）切往 Agent 前记录**往返起点**，连续查看多个 Agent 不覆盖首次锚点，避免逐级后退迷失在中间 Agent | [ADR 0002](../adr/0002-direct-bubbles-and-exact-return.md)、[ADR 0005](../adr/0005-single-return-anchor.md)、[ADR 0007](../adr/0007-unified-integrations-and-free-origins.md) |
| 进程隔离与按能力扩展 | 新增客户端无需重编译宿主，通过 `schemaVersion: 3` 集成包与 JSON Lines v1 进程协议接入；形象脚本运行于无 OS 桥的独立 JSC 进程 | [ADR 0008](../adr/0008-process-capability-plugins.md)、[ADR 0009](../adr/0009-appearance-capabilities-and-installed-icons.md) |
| 深模块与请求级原生反馈 | `AttentionFeedback` 与 `CompanionPresentation` 收敛提醒计龄与跨屏/姿态时钟；就地反馈严格绑定原生请求身份与送达回执 | [ADR 0010](../adr/0010-attention-feedback-and-companion-presentation.md)、[ADR 0011](../adr/0011-request-scoped-native-feedback.md) |

---

## 模块依赖与架构分层

`Package.swift` 将宿主工程划分为 4 个核心库 Target、1 个主应用 Target、4 个 CLI 辅助可执行 Target 和 4 个回归测试 Target，外加 `integrations/` 与 `examples/` 外部进程生态：

```mermaid
flowchart TD
  subgraph External["外部客户端与独立子进程"]
    Journals["客户端本地日志 / harness-hooks.jsonl"]
    Hook["CharHook (char-hook)"]
    Adapters["进程能力插件 (.charintegration / Node / Python)"]
    Lounge["Lounge Cuckoo 桥接子进程 (CHAR_LOUNGE_BRIDGE)"]
    JSHelper["CharAppearanceScript (JavaScriptCore helper)"]
    OSApps["macOS 前台窗口 / Warp / Tabbit / VS Code"]
  end

  subgraph AppLayer["应用宿主层"]
    CharApp["CharApp (Char.app 主进程)"]
  end

  subgraph ServiceLayer["平台、观察与进程宿主层"]
    CharObservations["CharObservations (增量日志读取与分类)"]
    CharPlatform["CharPlatform (macOS 导航、快捷键、形象与缓存)"]
    CharPluginHost["CharPluginHost (JSONL v1 进程协议与部署)"]
  end

  subgraph DomainLayer["纯确定性领域层"]
    CharCore["CharCore (路由器、反馈、几何、呈现、插件注册表、LoungeBridge)"]
  end

  Hook -->|flock 追加元数据| Journals
  Journals -->|512 KiB 增量字节游标| CharObservations
  Adapters <-->|stdin/stdout JSONL v1| CharPluginHost
  Lounge <-->|list / visit JSON 子进程| CharCore
  JSHelper <-->|有界事件/动作 JSONL| CharApp
  OSApps <-->|AX / CGWindow / AppleScript / UNIX Socket| CharPlatform

  CharApp --> CharObservations
  CharApp --> CharPlatform
  CharApp --> CharPluginHost
  CharApp --> CharCore

  CharObservations --> CharCore
  CharPlatform --> CharCore
  CharPluginHost --> CharCore
```

### 端到端运行期数据流

```mermaid
sequenceDiagram
  participant Src as 原生会话 / 插件 / Lounge
  participant Obs as ObservationWorker / CapabilityHost
  participant Rt as CompanionRuntime (@MainActor)
  participant Router as AttentionRouter (CharCore)
  participant Plat as MacOSPlatform (CharPlatform)
  participant UI as CompanionPanel / CompanionAudio

  Src->>Obs: 追加本地 JSONL / 推送进程事件 / Lounge list
  Rt->>Obs: 500ms tick 拉取批次 (直至 hasPendingData 清零)
  Obs-->>Rt: ObservationEvent[] + InlineFeedbackRequest[]
  Rt->>Router: ingest(events) (按观察代次过滤，时间稳定排序)
  Rt->>Plat: 验证当前 Hold 锚点有效性 + 精确键盘焦点会话
  Plat-->>Rt: FocusContext (isAgent, sourceAnchorID, exactSession)
  Rt->>Router: updateFocus(focus, at: verifiedAt) / advance(to: now)
  Router-->>Rt: AttentionSnapshot + drainEffects()
  Rt->>UI: 刷新桌宠/气泡图层、Hold 快捷键 (Ctrl+B) 与串行提醒音效
```

---

## 分模块文档导航

| 模块分册 | 涵盖源码目录 | 核心职责 | 对应测试入口 |
| --- | --- | --- | --- |
| [CharCore：核心领域与状态机](char-core.md) | [Sources/CharCore](../../Sources/CharCore) | 工作端与事件模型、`AttentionRouter`、`AttentionFeedback`、`InlineFeedback`、桌宠几何与呈现姿态、插件注册表、`LoungeBridge` | [Tests/CharCoreChecks](../../Tests/CharCoreChecks) |
| [CharObservations：增量观察与信号分类](char-observations.md) | [Sources/CharObservations](../../Sources/CharObservations) | `kqueue` 目录索引、512 KiB 行游标、Claude/Codex/Kimi/DeepSeek/pi 日志与 Hook 分类、Warp 终端身份识别 | [Tests/CharObservationChecks](../../Tests/CharObservationChecks) |
| [CharPlatform：macOS 平台与形象资源](char-platform.md) | [Sources/CharPlatform](../../Sources/CharPlatform) | 焦点几何选屏、Warp/Tabbit/VS Code 精确控制、`Ctrl+B` 热键、登录项、性能采样、`schemaVersion: 2` 形象校验、像素气泡与安装图标同步 | [Tests/CharPlatformChecks](../../Tests/CharPlatformChecks) |
| [CharPluginHost：进程能力插件宿主](char-plugin-host.md) | [Sources/CharPluginHost](../../Sources/CharPluginHost) | JSONL v1 进程管道与磁盘溢写、能力鉴权、常驻与按需生命周期、`interaction-v1` 反馈回执核验、`runtime/` 稳定部署 | [Tests/CharPluginChecks](../../Tests/CharPluginChecks) |
| [CharApp：主应用宿主与交互界面](char-app.md) | [Sources/CharApp](../../Sources/CharApp) | `CompanionRuntime` 调度、420×420 穿透面板、Core Animation 分层跟随与气泡破碎、魔法气泡面板、6 分类设置、声音与内置冒烟套件 | `Char --smoke` 系列参数 |
| [客户端集成、定制生态与工具链](integrations-and-customization.md) | [integrations](../../integrations)、[examples](../../examples)、[Resources](../../Resources)、[scripts](../../scripts)、[tools](../../tools) | 4 个 CLI 可执行工具、各客户端适配器实现、三类 `AGENTS.md` 定制开发契约、MiniMax/菲比示例、打包发布与验收脚本 | [scripts/check.sh](../../scripts/check.sh) |

---

## 本机运行期存储与状态生命周期

Char 严格区分**持久化用户配置**与**内存瞬态注意力记录**（重启 Char 后注意力项与 Hold 状态全部清空）：

| 路径（位于 `~/Library/Application Support/Char/` 下） | 所属模块 | 内容与生命周期 |
| --- | --- | --- |
| `settings.json` | `CharCore` (`CharSettingsStore`) | 停顿过滤阈值、Hold 宽限期、起点策略、声音路径、语言、魔法气泡开关、各工作端气泡视觉样式覆盖 |
| `companion.json` | `CharCore` / `CharApp` | 全局放置方式（桌面/四边）、归一化坐标、桌宠大小、气泡距离覆盖与数量上限 |
| `integrations/registry.json`、`packages/` | `CharCore` (`IntegrationPluginStore`) | `schemaVersion: 3` 插件注册表、启停状态、已删内置插件 `tombstones` 及导入的 `.charintegration` 副本 |
| `skins/selection.json`、`*.charpet` | `CharPlatform` (`PetSkinStore`) | 当前选中形象、主题、形象行为偏好开关及已导入的 `.charpet` 包 |
| `runtime/char-hook`、`runtime/native-integrations/` | `CharPluginHost` (`StableNativeDeployment`) | 每次启动原子同步的稳定二进制与原生脚本入口，供外部客户端配置长期引用 |
| `integration-backups/` | `integrations/native` | 执行插件显式安装、更新、卸载前自动创建的客户端原配置私有备份（`0700`/`0600`） |
| `harness-hooks.jsonl` | `CharHook` / `CharObservations` | 显式原生 Hook 写入的白名单元数据流（`flock` 互斥追加，不含会话正文） |
| `ReleaseBackups/AppearanceIcons/` | `CharPlatform` (`InstalledAppearanceIcon`) | 首次同步自定义安装图标前按版本号与 Mach-O `LC_UUID` 保存的原始 `Char.app` 备份 |
| `presentation-trace.log` | `CharApp` (`CompanionRuntime`) | 用户主动开启“记录桌宠通知时间线”时写入的可见性、Space 与拖动诊断轨迹 |

---

## 既有 `docs/` 文档与 ADR 全量分类索引

仓库 `docs/` 目录下沉淀了大量设计规格、协议契约、可行性评估与版本记录。下表按所属模块整理归类，便于快速查阅：

### 1. 领域模型、交互设计与注意力往返（映射 `CharCore` / `CharApp`）

- **领域与总览**：[CONTEXT.md](../../CONTEXT.md)（项目标准术语表）、[architecture.md](../architecture.md)（整体机制摘要）、[README.md](../README.md)（用户与开发者文档入口）
- **交互规格**：[attention-trip.md](../attention-trip.md)（回城状态转移与起点策略）、[agent-interaction-design.md](../agent-interaction-design.md)（桌宠交互设计演进）、[specs/agent-access-and-inline-feedback.md](../specs/agent-access-and-inline-feedback.md)（会话访问与就地反馈完整规格）
- **体验验收**：[experience-verification.md](../experience-verification.md)、[experience-acceptance.md](../experience-acceptance.md)
- **相关 ADR**：[0001](../adr/0001-observe-native-sessions.md)、[0002](../adr/0002-direct-bubbles-and-exact-return.md)、[0003](../adr/0003-only-new-observations.md)、[0004](../adr/0004-local-only-session-data.md)、[0005](../adr/0005-single-return-anchor.md)、[0007](../adr/0007-unified-integrations-and-free-origins.md)、[0010](../adr/0010-attention-feedback-and-companion-presentation.md)、[0011](../adr/0011-request-scoped-native-feedback.md)、[0012](../adr/0012-pinned-origin-and-live-request-sync.md)、[0013](../adr/0013-event-driven-scheduling-and-quick-command-ring.md)

### 2. 本地会话观察与客户端信号（映射 `CharObservations` / `integrations`）

- **接入与信号**：[observation-integration.md](../observation-integration.md)（Claude/Codex/Kimi/pi 等客户端接入说明）、[signal-feasibility.md](../signal-feasibility.md)（各工作端 7 种停顿原因可行性矩阵）、[new-agent-observation.md](../new-agent-observation.md)（新增客户端信号调研）
- **原生反馈专题**：[native-interaction-capabilities.md](../native-interaction-capabilities.md)（各客户端真实反馈能力边界）、[complete-local-codex-pi.md](../complete-local-codex-pi.md)（Codex 与 pi 本地闭环记录）、[pi-custom-feedback.md](../pi-custom-feedback.md)（pi custom UI 桥接设计）、[plugin-feedback-gaps.md](../plugin-feedback-gaps.md)（现有插件反馈能力缺口）
- **相关 ADR**：[0001](../adr/0001-observe-native-sessions.md)、[0003](../adr/0003-only-new-observations.md)、[0006](../adr/0006-own-harness-adapters.md)

### 3. macOS 平台导航、发布与跨平台评估（映射 `CharPlatform`）

- **平台导航**：[platform-integration.md](../platform-integration.md)（应用激活、Tabbit AppleScript、VS Code 扩展与权限说明）、[native-navigation-feasibility.md](../native-navigation-feasibility.md)（Warp/桌面端精确跳转技术可行性边界）
- **安装发布与跨平台**：[macos-release.md](../macos-release.md)（DMG/ZIP 安装、ad hoc 签名、辅助功能与自动化授权）、[windows-feasibility.md](../windows-feasibility.md)（Windows 移植可行性评估）

### 4. 集成插件 SDK 与进程协议（映射 `CharPluginHost` / `CharCore`）

- **开发契约**：[plugin-development.md](../plugin-development.md)（能力插件完整开发指南）、[capability-adapter-protocol.md](../capability-adapter-protocol.md)（JSON Lines v1 进程协议规范）、[integration-plugin-format.md](../integration-plugin-format.md)（`schemaVersion: 3` 清单格式）、[plugin-inline-feedback.md](../plugin-inline-feedback.md)（`interaction-v1` 就地反馈接入指南）、[plugin-icon-sourcing.md](../plugin-icon-sourcing.md)（官方图标获取规范）
- **性能与验收**：[plugin-performance.md](../plugin-performance.md)（插件常驻预算与采样标准）、[plugin-basic-acceptance.md](../plugin-basic-acceptance.md)（开发者基本验收清单）、[plugin-user-acceptance.md](../plugin-user-acceptance.md)（交付用户的无命令行 GUI 验收模板）、[development-prompts.md](../development-prompts.md)（驱动开发 Agent 的三类入口说明）
- **相关 ADR**：[0007](../adr/0007-unified-integrations-and-free-origins.md)、[0008](../adr/0008-process-capability-plugins.md)、[0011](../adr/0011-request-scoped-native-feedback.md)

### 5. 形象包定制系统（映射 `CharPlatform` / `CharApp`）

- **外观契约**：[appearance-customization.md](../appearance-customization.md)（用户侧可自定义范围概览）、[appearance-development.md](../appearance-development.md)（形象制作流程指南）、[pet-skin-format.md](../pet-skin-format.md)（`.charpet` 包目录与资源约束）、[appearance-api.md](../appearance-api.md)（`schemaVersion: 2` 全量字段、分层跟随、主题、音效与脚本动作 API）
- **相关 ADR**：[0009](../adr/0009-appearance-capabilities-and-installed-icons.md)、[0010](../adr/0010-attention-feedback-and-companion-presentation.md)

### 6. 性能计量、优化记录与项目治理（映射全栈）

- **性能体系**：[performance.md](../performance.md)（渲染、缓存、日志游标与子进程成本说明）、[performance-dashboard.md](../performance-dashboard.md)（设置内性能面板说明）、[performance-optimization-plan-2026-10-15.md](../performance-optimization-plan-2026-10-15.md)、[performance-optimization-results-2026-10-15.md](../performance-optimization-results-2026-10-15.md)
- **发布记录**：[release-notes-1.0.0.md](../release-notes-1.0.0.md)、[release-notes-1.1.0.md](../release-notes-1.1.0.md)、[release-notes-1.2.0.md](../release-notes-1.2.0.md)、[release-notes-1.3.0.md](../release-notes-1.3.0.md)、[release-notes-1.3.4.md](../release-notes-1.3.4.md)、[release-notes-1.4.0.md](../release-notes-1.4.0.md)
- **协作与安全**：[CONTRIBUTING.md](../../CONTRIBUTING.md)、[SECURITY.md](../../SECURITY.md)、[AGENTS.md](../../AGENTS.md)、[agents/domain.md](../agents/domain.md)、[agents/issue-tracker.md](../agents/issue-tracker.md)、[agents/triage-labels.md](../agents/triage-labels.md)
