# 现有插件的魔法气泡能力与边界清单

更新日期：2026-12-29。**魔法气泡（就地反馈）已升级为默认开启的正式功能，并纳入所有 Agent 监控插件的标准功能要求。** 气泡展开界面、连续续题、关闭即丢弃输入与阻塞 Hook 交接均由宿主统一提供；下表汇总各内置及独立插件已实现的原生反馈通道、证据层级与已知客户端契约边界。通用实现规范见[魔法气泡接入指南](plugin-inline-feedback.md)。

| 插件 / 工作端 | 已实现的魔法气泡通道与证据 | 客户端原生契约边界 / 待用户日常验收项 |
| --- | --- | --- |
| Codex Desktop（内置 `0.7.1`） | 本地根会话异步问卷、无选项短回复、单次命令允许／取消及小型完整文件 diff / 已知 turn 权限 profile，启动支持在途请求同步（`liveSnapshot`） | 未知或超范围审批退回原生界面；远程／cloud、子 Agent、秘密输入不代办 |
| Claude Code CLI（内置 `0.2.0`） | [Claude 能力包](../integrations/claude/README.md)通过私有流式套接字桥接 `PermissionRequest`（工具/命令审批 `allow`/`deny`）与 `PreToolUse` 的 `AskUserQuestion`（1–4 题单选/多选与自由文本 `updatedInput.answers`），核验 Hook `stdout` 刷新回执并支持 `feedback.handoff` 即时释放终端 | MCP `Elicitation` 任意 schema 表单仍发提问提醒并直达终端；隔离进程与真实 Hook 子进程快测已通过，日常真实模型会话待用户 GUI 验收 |
| Codex CLI（内置 `0.2.0`） | [Codex CLI 能力包](../integrations/codex/README.md)按 `session_meta` 严格过滤本地 CLI 根会话，桥接 `PermissionRequest` 工具/命令审批（遵循 `0.175.0` 内置 JSON Schema），支持 `feedback.handoff` | `0.175.0` 的 `PreToolUse` 不支持 `permissionDecision:"allow"` 或 `request_user_input` 答案注入（见[事实记录](../integrations/codex/facts.md)），故提问保持提醒直达终端 |
| Kimi Code Desktop（内置 `0.3.0`） | [Kimi 能力包](../integrations/kimi/README.md)对接本地运行的 Kimi Agent Protocol（KAP `1.0.0`）服务（`server/instances/*.json` + `server.token`），支持启动在途请求同步（`liveSnapshot`）、工具审批、单选/多选问卷、带“其他”自由输入及短回复，由 `code === 0` 确认接收 | 仅连接本机回环 KAP 实例，绝不另起独立 `kimi web` 接管会话；隔离 KAP 服务与适配器协议测试已通过，真实桌面会话待用户 GUI 验收 |
| Kimi CLI（内置 `0.3.0`） | 同上接入本地 KAP `1.0.0` `interactions` 接口：当 CLI 会话由本地 KAP 实例承载（如 `kimi web` / Remote Control）时支持完整魔法气泡审批与问卷 | 纯独立终端 TUI 进程的 `PermissionRequest` 为 `fireAndForget` 且无跨进程交互端点（见[事实记录](../integrations/kimi/facts.md)），适配器自动不推送不可回答的 `feedback` 帧，点击气泡立即直达对应 Warp 窗格 |
| pi（内置 `0.3.3`） | [pi 扩展与能力包](../integrations/pi/README.md)复用原始 UI Promise 与已核验 `custom` 回调，支持问卷（含选项+补充文字）、短回复、`select`/`confirm`/`input` 与 `pi-guardrails` 危险命令单次审批 | 未知 `custom` 实现、`editor`、秘密输入与子 Agent 保留原生交互 |
| DeepSeek Harness Desktop（内置 `1.1.0`） | [DeepSeek 桌面扩展与能力包](../integrations/deepseek/README.md)在 Cordis 桌面宿主内桥接 `approval/request`（由同 `id` 的 `approval/decided` 确认回执）与 `user-questions/request`（含前台超时转 `continued` 后的 `ctx.userQuestions.answer` 续答），支持审批、单选/多选问卷与短回复 | 更新集成后需重载或重启 DeepSeek Harness Desktop 以挂载新桥接配置；隔离 Cordis 宿主与跨进程套接字测试已通过，真实桌面会话待用户 GUI 验收 |
| Antigravity CLI（独立包 `0.2.1`） | 未声明 `feedback`（仅声明 `monitor`、`lifecycle`，点击提醒直达对应 Warp 终端标签页） | `agy 1.6.4`/`1.6.5` 无 `PermissionRequest` Hook，`PreToolHookResult` 仅含 `deny`/`elicit`/`modified_tool_call`，返回 `{"decision":"allow"}` 无法跳过 `agy` 自身的 `"command"` 权限闸门，`ask_question` 亦无答案回传字段（见[事实记录](../integrations/antigravity/facts.md)） |
| MiniMax Code CLI / Desktop 示例 | [示例包](../examples/integrations/minimax-code/README.md)演示双端监控、导航与生命周期维护骨架 | 客户端原生问答/审批接口查证后可按[魔法气泡接入指南](plugin-inline-feedback.md)补齐 `feedback` |
| VS Code、Tabbit、微信及其他来源包 | 提供编辑器/浏览器标签或应用级回城，无 Agent 请求模型 | 不适用问卷／审批反馈 |
| feedback-fixture（开发夹具） | 验证宿主表单渲染、单次提交与回执生命周期 | 无真实 Agent 客户端，不作为生产客户端能力声明 |

## 标准准入与降级边界

新增或升级任何 Agent 监控插件时，均须按[能力插件开发指令](../examples/integrations/AGENTS.md)与[接入指南](plugin-inline-feedback.md)逐类核验原生请求身份、提交 API 与接收回执。如某类交互只能观察到“需要介入”而客户端无可靠回答/回执接口，在插件 `facts.md` 记录技术边界并保持点击直达 Agent，绝不通过模拟按键、静默重试或扩大审批权限拼凑。
