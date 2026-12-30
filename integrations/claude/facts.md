# Claude Code CLI 接入事实

- 客户端为 Claude Code CLI，本机核验版本 `2.1.357`（二进制位于 `~/.local/share/claude/versions/2.1.357`）。内置插件 ID 为 `builtin.agent.claudeCode`，工作端 `claudeCode`，默认终端承载 `dev.warp.Warp-Stable`（在 Warp / Warp OSS 中采集 `WARP_TERMINAL_SESSION_UUID` 与 `WARP_FOCUS_URL` 绑定精确终端会话身份）。
- Hook 配置文件为 `~/.claude/settings.json` 中的 `hooks` 对象。仅处理 `agent_id == null` 且 `transcript_path` 不含 `/subagents/` 的本地根会话，子 Agent 事件静默放行。
- **魔法气泡审批（`PermissionRequest`）**：`2.1.357` 内置 Hook 校验器要求输出 `{"hookSpecificOutput": {"hookEventName": "PermissionRequest", "decision": {"behavior": "allow"}}}` 或 `{"behavior": "deny", "message": "..."}`；退出码 `0` 且空 stdout 时立即回退至 Claude Code 原生终端审批提示。
- **魔法气泡问卷（`PreToolUse` 拦截 `AskUserQuestion`）**：`2.1.357` 中 `AskUserQuestion`（1–4 题，支持 `multiSelect` 与自由输入自定义答案）通过 `PreToolUse` 输出 `{"hookSpecificOutput": {"hookEventName": "PreToolUse", "permissionDecision": "allow", "updatedInput": { ...tool_input, "answers": { "<question>": "<answer>" } }}}` 直接注入答案并跳过终端阻塞提问；对 `AskUserQuestion` 的后续 `PermissionRequest` 不重复拦截，保证点击“进入 Agent”或未启用魔法气泡时原终端提问只出现一次。
- **用户介入识别（`UserPromptExpansion`）**：保留实机已验证的 `expansion_type == "slash_command"` → `intervention: "userInput"` 语义；通过魔法气泡成功提交并确认 stdout 刷新回执（`{"status": "flushed"}`）后亦发出已恢复运行事件。
- **尚未覆盖**：MCP `Elicitation` 的任意 schema 表单（目前报告 `question` 停顿提醒并直达原终端交互）。
