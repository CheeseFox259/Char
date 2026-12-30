# Kimi Code（Desktop 与 CLI）接入事实

- 本机核验版本：Kimi Code CLI `2.11.0`（`~/.kimi-code/bin/kimi`）与 Kimi Code Desktop（`/Applications/Kimi Code.app`），内置 Kimi Agent Protocol（KAP）`1.0.0`（自 Kimi CLI `>= 2.7.0` / Desktop `>= 1.4.0` 提供）。
- **监控与工作端区分**：`config.toml` 的 `[[hooks]]`（`SessionStart`、`PermissionRequest`、`PermissionResult`、`SessionEnd`）通过原生 `client_type`（`kimi_code_desktop` vs `kimi_code_cli`）区分 `kimiDesktop` 与 `kimiCLI`，并递归定位 `sessions/<workspace_id>/<session_id>/agents/main/wire.jsonl`（兼容单层 `sessions/<session_id>/agents/main/wire.jsonl`）分类根会话状态；`kimiCLI` 绑定 Warp `WARP_TERMINAL_SESSION_UUID` 精确终端身份。
- **Hook 与 KAP 1.0.0 能力核验**：
  - 核验 `agent-core-v2` 源码确认：`PermissionRequest` 与 `PermissionResult` 外部 Hook 为 `this.fireAndForget(...)`，不读取 Hook stdout 决策；`PreToolUse` 仅支持拒绝（`permissionDecision: "deny"`）与参数改写，无法跳过 `AgentToolApprovalService` 审批提示或直接注入 `AskUserQuestion` 回答。
  - 同时，Kimi 官方内置本地 **KAP `1.0.0` 服务**（实例发现文件 `${KIMI_CODE_HOME:-~/.kimi-code}/server/instances/*.json`，由客户端以默认 `0644` 写出并受 `0700` `~/.kimi-code` 保护，校验当前 UID 所有权且禁组/全局可写；配合私有 `0600` 令牌 `${KIMI_CODE_HOME:-~/.kimi-code}/server.token`）暴露了完整的原生在途交互查询与回答 REST 接口：
    - `GET /api/v1/sessions/{session_id}/interactions`：返回当前根会话未解决的 `approval` 与 `question`（含 `interaction_id`、`tool_name`、`action`、`tool_input_display`、`questions[].id`、`options[].id`、`multi_select`、`allow_other`）。
    - `POST /api/v1/sessions/{session_id}/interactions/{interaction_id}`：提交 `{"kind": "approval", "decision": "approved" | "rejected"}` 或 `{"kind": "question", "answers": ...}`，由返回信封 `code === 0` 给出确定性接收回执（`40404` / `40902` / `41001` 对应 `expired`，`40001` 对应 `rejected`）。
- **产品行为边界**：
  - **Kimi Code Desktop（`kimiDesktop`）**：桌面端常驻运行本地 `kimi-code-desktop` KAP 实例，全面支持启动在途请求同步（`liveSnapshot`）与魔法气泡审批、单选/多选问卷、带自由输入的“其他”选项及短回复；且仅向本机回环地址（`127.0.0.1` / `[::1]`）发送令牌，绝不新建独立 `kimi web` 子进程接管会话。
  - **Kimi CLI（`kimiCLI`）**：当会话由本地运行的 KAP 实例承载（如 `kimi web` / Remote Control）时同样支持完整魔法气泡审批与问卷；若会话运行于未挂载 KAP 实例的纯独立终端进程（`GET .../interactions` 无对应内存交互项），适配器只发出 `stopped` 提醒事件而不推送不可回答的 `feedback` 帧，点击气泡立即直达对应 Warp 终端窗格。
