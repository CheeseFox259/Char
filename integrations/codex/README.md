# Codex CLI 集成（0.2.0）

内置 `builtin.agent.codexCLI` 能力包，为本地 Codex CLI 根会话提供 Hook 监控、Warp 精确终端绑定与**魔法气泡 `PermissionRequest` 工具/命令审批**。

- 在 **设置 → 集成插件 → Codex CLI** 的扳手菜单点击 **安装**（或 **更新集成**）即可写入/升级 `~/.codex/hooks.json`，自动跳过 Codex Desktop 与子线程会话，互不干扰。
- **首次或更新后的原生信任确认（`codex 0.175.0+`）**：由于 Codex 对新增或变更的 `hooks.json` 启用 `.hook-trust` 审查，安装/更新后首次在终端启动交互式 `codex` 时会出现 `Hooks need review` 提示，请选择 **`Trust all and continue`**，此后监控与魔法气泡审批即正常生效。
- `request_user_input` 提问因 Codex CLI `0.175.0` 的 `PreToolUse` 不支持注入答案，按规范发提问提醒并直达终端作答。详见[接入事实](facts.md)。
