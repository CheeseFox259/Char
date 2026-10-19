# 现有插件的气泡反馈能力与缺口

核对日期：2026-10-13；已发布 Char 1.3.0 与本轮开发包。此清单依据当前仓库实现与已有验收，不推断客户端没有接口。气泡展开 UI 已由宿主统一提供；下面列的是各插件尚需补齐的原生请求、提交与接收通道。通用流程见[接入指南](plugin-inline-feedback.md)。

| 插件 / 工作端 | 当前实现与证据 | 开放气泡反馈前还需完成 |
| --- | --- | --- |
| Codex Desktop（开发默认 0.7.0；发布 0.6.0） | 本地根聊天的异步问卷、无选项短回复、单次命令允许／取消真实收发通过；旧阻塞问卷、拒绝分支与竞态有 wire / host 检查 | 小型完整文件 diff 与已知 turn 权限 profile 已通过协议检查、默认接入，真实收发待验收；未知／过大范围回原生。UUID 会话路由已接入，准确键盘焦点仍缺可靠查询；远程／cloud、子 Agent、秘密输入、多选不在本轮范围 |
| Claude Code CLI | [Hook 安装器](../integrations/claude/install.py)注册 PermissionRequest、Elicitation、PreToolUse 等；现有 char-hook 仅写观察事件，slash command 介入有真实身份验证 | 为每类请求捕获稳定身份和完整内容，建立在原 Hook 生命周期内等待/返回答案的可靠通道，核验 CLI 原请求接收；当前不声明问卷或审批反馈 |
| Codex CLI | [Hook 安装器](../integrations/codex/install.py)与 char-hook 提供监控，PermissionRequest 事件可报告审批状态 | CLI 原请求身份、可回答 Hook / 持有者通道、同请求接收证据；不能用 Desktop 私有 IPC 替代，也不能新开 app-server 代表现有 CLI 会话 |
| Kimi CLI | [安装器](../integrations/kimi/install.py)注册 PermissionRequest / PermissionResult，观察器提供状态与终端绑定 | 完整请求内容、原始选项、同请求的回答回传及结果归属核验；PermissionResult 或 resumed 本身不能证明 Char 提交成功 |
| Kimi Desktop | 内置原生观察记录会话和停顿，未声明 feedback adapter | 分别查证 Desktop 请求持有者、问卷／审批身份、提交 API 和匹配回执；不要复用 CLI 路径假定可用 |
| pi | [0.3.0 插件](../integrations/pi/README.md)接入真实questionnaire/question custom回调与pi-guardrails 0.19.0危险命令审批，原Promise收发已验证；保留通用select/input/confirm、Warp UUID及维护 | 未核对的custom实现、editor、空闲／秘密／远程／子Agent仍原生；guardrails规则由原扩展控制。真实interactive CLI/PTY已测，日常Char鼠标→用户Pi仍待验收 |
| DeepSeek Harness | [原生扩展](../integrations/deepseek/index.js)识别 approval/asked、user-questions/request、callId 与原生 question reply，当前观察并透传 next() | 保留原请求可调用的回答对象／回调，跨进程桥接 Char 提交，核验 callId 与决定的归属；已有事件不是可提交协议 |
| MiniMax Code CLI / Desktop 示例 | [示例](../examples/integrations/minimax-code/README.md)提供监控、导航和维护能力，清单未声明 feedback | 按各自客户端查证问卷及审批接口；先实现一类可靠通道再增添 feedback 声明，CLI/Desktop 单独验收 |
| VS Code | [扩展](../integrations/vscode/package.json)提供编辑器／终端对象的准确返回；不是某一 Agent 的回答桥接 | 若接入某个 Agent 扩展，应新增该 Agent 的请求身份、回答和接收通道；不能把编辑器焦点算作反馈 |
| Tabbit、微信及其他应用级来源 | 提供原位置／应用回城，没有 Agent 请求模型 | 目前不适用问卷／审批。具体 Agent 产品有需求时独立接入，不扩大通用回城插件权限 |
| feedback-fixture（开发工具） | 证明宿主表单、模拟一次提交与回执 | 没有任何真实 Agent 端；不得作为生产原生能力声明或用户安装替代品 |

## 后续实施边界

本轮实现 Codex Desktop 与 pi；其余客户端保留缺口，不修改其 Hook 输出或自动启用未验证通道。每次新增一种客户端能力都按[接入指南](plugin-inline-feedback.md)逐项核验；新增可靠反馈不要求重新实现窗口、按钮、草稿、队列和动画。

如只能观察到“需要介入”，继续发提醒并进入 Agent。原生接口暂不可用、版本变化或接收结果未知也走同一路径，不通过按键、静默重试或更宽审批权限补齐。
