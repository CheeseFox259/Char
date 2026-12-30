# Claude Code CLI 集成（0.2.0）

内置 `builtin.agent.claudeCode` 能力包，为 Claude Code CLI 提供实时 Hook 监控、已验证的斜杠命令介入识别、Warp 精确终端绑定及**魔法气泡（工具审批 + `AskUserQuestion` 问卷/自定义输入）**。

- 在 **设置 → 集成插件 → Claude Code** 的扳手菜单点击 **安装**（或 **更新集成**）即可将旧版被动 `char-hook` 平滑升级为支持魔法气泡的桥接 Hook，保留 `~/.claude/settings.json` 中的其他偏好与第三方 Hook。
- 当使用者在魔法气泡中点击 **进入 Agent**、直接切回对应 Warp 终端窗格或关闭魔法气泡开关时，宿主立即触发 `feedback.handoff` 释放阻塞连接，使终端即刻展示 Claude Code 原生提示。
- 兼容保留 `integrations/claude/install.py` 供纯被动 `char-hook` 契约测试使用。详见[接入事实](facts.md)。
