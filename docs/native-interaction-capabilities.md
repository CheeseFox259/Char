# 原生访问与就地反馈能力记录

日期：2026-10-13。关联规格 [#24](https://github.com/CheeseFox259/Char/issues/24) 与能力探查 [#25](https://github.com/CheeseFox259/Char/issues/25)、[#26](https://github.com/CheeseFox259/Char/issues/26)、[#27](https://github.com/CheeseFox259/Char/issues/27)。本记录区分安装事实、宿主实现和原生验收，未验证不代表不存在接口。

| 路径 | 已核实事实与实际结果 | 产品支持结论 |
| --- | --- | --- |
| 直接 Warp | Stable 控制 CLI 可调用但无可发现实例；授权的独立 WarpOss 构建启用 Scripting，新增已有 pane 的持久 UUID 与真实键盘焦点字段。实机验证分屏、跨标签/窗口、UUID URI、关闭 pane；Char 公共平台接口已验证 exact 到达及关闭后 fallback。 | 新版 WarpOss 直接终端接入已实现：Claude/Codex CLI Hook、Pi 扩展及 Kimi CLI Hook 绑定 UUID，后续 transcript 保留绑定，显式未知 Hook 或 closed 后重新出现撤销旧绑定。旧版本/字段缺失继续应用级降级。真实 Claude 根会话的 SessionStart/SessionEnd Hook 已绑定对应 UUID，并通过 Char 平台接口确认准确到达；2026-10-12 使用者确认精准跳转验收通过；Char 自动清除整条路径仍待日常验收。tmux 不声明准确支持。 |
| Warp + tmux | 两个独立、已清理的临时 server 都分配 `%0`，各自 active=1、attached=0。证明 pane ID 和 active 不具有前台 Warp 身份语义。 | 不凭这些标志宣称准确；两个自有 attached client 已证明分别映射不同 Warp UUID；完整产品链未实现。用户要求以 Warp 精准定位为验收重点，停止额外多客户端实验；自有 server/client 已清理。 |
| Claude Code CLI | 本机已核验 `2.1.357`。保留已验证的手动 slash command `UserPromptExpansion` 介入与 Warp UUID 绑定；内置 `claude-code.charintegration`（`0.2.0`）接入 `PermissionRequest` 审批与 `PreToolUse`（`AskUserQuestion` `updatedInput.answers`）问卷魔法气泡，配对 `feedback.handoff` 释放终端。 | 内置默认声明 `monitor`、`lifecycle`、`feedback`、`intervention`；隔离真实 Hook 子进程契约已通过，日常真实模型会话待用户验收。MCP `Elicitation` 保持直达原终端。 |
| Codex CLI | 本机已核验 `0.175.0` 内置 JSON Schema。内置 `codex-cli.charintegration`（`0.2.0`）按 `session_meta` 严格限定本地 CLI 根会话，接入 `PermissionRequest` 审批魔法气泡与 `feedback.handoff`。`0.175.0` 的 `PreToolUse` 拒绝 `permissionDecision:"allow"`，无法注入 `request_user_input` 答案。 | 内置默认声明 `monitor`、`lifecycle`、`feedback`（`approval`）；`request_user_input` 提问保持提醒直达原终端。 |
| Codex Desktop | 已发布 Char 1.3.0 默认 0.6.0；当前内置 `0.7.1`，本地 Desktop 私有 IPC，原生异步问卷／短回复与单次命令审批已有真实答案接收证据，并支持启动在途请求同步（`liveSnapshot`）。 | 原 Codex 气泡展开、跨聊天续题、输入互斥、完整命令允许／取消及前台目标均已验收。小型文件 diff／已知 turn 权限 profile 默认接入。详见[反馈验收记录](../integrations/codex-desktop-feedback/VERIFICATION.md)。 |
| Kimi Code（Desktop & CLI） | 本机已核验 Kimi CLI `2.11.0` 与 Kimi Code App（内置 KAP `1.0.0`）。外部 `PermissionRequest` Hook 为 `fireAndForget`，而本地 KAP `1.0.0` 服务（`server/instances/*.json` + `server.token`）提供 `GET/POST /api/v1/sessions/{id}/interactions` 完整审批、问卷与短回复接口及 `code===0` 回执。 | 内置 `kimi-desktop` 与 `kimi-cli`（`0.3.0`）接入 KAP `1.0.0` 魔法气泡与桌面启动在途同步；未挂载 KAP 实例的纯独立 CLI 终端会话自动降级为点击直达 Warp 窗格。 |
| DeepSeek Harness Desktop | 本机已核验 `0.2.0-rc.2` Cordis 桌面模块（`@deepseek-ai/dsh-user-approval` 与 `@deepseek-ai/dsh-user-questions`）。扩展在桌面宿主内桥接 `approval/request`（匹配 `approval/decided` 落盘回执）与 `user-questions/request`（含超时后 `ctx.userQuestions.answer` 续答）。 | 内置 `deepseek-desktop`（`1.1.0`）声明 `monitor`、`lifecycle`、`feedback`、`intervention`，覆盖审批、问卷与短回复；更新配置并重载 Desktop 后生效。 |
| Antigravity CLI | 本机已核验 `agy 1.6.4`/`1.6.5` 实机载荷与 `PreToolHookResult`：CLI 会话 `transcriptPath` 为 `transcript_full.jsonl`（兼容 `1.5.x` `transcript.jsonl`）；`agy` 无 `PermissionRequest` Hook，且 `PreToolUse` 返回 `{"decision":"allow"}`（含 `permissionOverrides`）无法跳过 `agy` 自身的 `"command"` 权限闸门，`ask_question` 亦无答案回传字段。 | 独立可导入包 `antigravity-cli.charintegration`（`0.2.1`）声明 `monitor`、`lifecycle`，按 ADR 0014 保持点击直达 Warp 终端降级；`ask_question` 非阻塞报告提问提醒并立即放行原生终端。 |
| pi | 0.3.3 复用 Pi 1.1.0 的原始 Promise 及已核对 custom done；真实 interactive CLI 问卷／危险命令拒绝收到原结果，原 guardrails 拦截器 allow/deny/stop 通过。 | 原请求可气泡反馈，原生介入与 Warp UUID 接入。未知 custom/editor 与 tmux 精度不声明；详见[验证](../integrations/pi/VERIFICATION.md)。 |
| Char 开发反馈 adapter | 独立进程、明确请求身份、一次提交及匹配回执可通过公开 router 与进程契约验证；内容明确标记开发模拟。 | 只证明宿主协议和原生 Char 控件，不证明任何 Agent 支持。 |

## 已完成的宿主路径

无提醒时单活跃会话直接进入，多会话才展开选择；有提醒仍直接处理优先项。明确选中的身份贯穿访问调用，旧访问结果不能清除新停顿。成功跳转才创建 Hold，选择或反馈窗口本身不建立往返。

Claude 的 UserPromptExpansion（slash_command）保留已验证的介入语义；需通过正常安装/更新加载新 Hook。普通 UserPromptSubmit、工具继续、普通 running、应用前台和可见 pane 不算已查看。Codex Hook 未独立证明用户来源，不推断介入。可选 `interaction-v1` 提供插件请求、提交及前台准确焦点契约，按声明能力与实际握手协商启用。原生能力缺失时不会靠模拟按键、目录匹配或替代会话补齐。

魔法气泡已作为正式功能默认开启（仍可在设置中关闭），并纳入 Agent 插件的标准能力要求。统一窗口支持完整审批内容、问卷、多选、补充文字及明确请求短回复，关闭丢弃输入，未知结果不重试，同一异常请求仅跳转。用户阅读不持有宿主普通插件请求；同步阻塞式 CLI Hook 在点击“进入 Agent”、聚焦原终端或关闭开关时经 `feedback.handoff` 立即释放回退原生提示。内置 Claude Code、Codex CLI、Codex Desktop、Kimi（Desktop/KAP）、DeepSeek Harness 与 pi 均已内置魔法气泡能力包；独立 Antigravity CLI 包因 `agy 1.6.x` `PreToolUse` 无权限放行与答案回传通道，按规范记录事实并保持直达终端降级。通用经验及各端边界见[接入指南](plugin-inline-feedback.md)与[能力清单](plugin-feedback-gaps.md)。

## 验收与恢复

执行记录、隔离临时 server 输出和去敏失败摘要保存在本机开发记录中。运行 `bash scripts/check.sh` 验证宿主公开行为和进程协议；`Char --interaction-smoke` 验证原生 Char 窗口，需在源码工作目录提供开发 fixture。两者均不能代替下面的原生验收。

审批、问卷与短回复的开发进程路径均通过 Char 原生窗口验证。菜单鼠标点击、方向键/Enter、Esc、外部关闭及两处单屏边缘位置通过；短回复通过 NSTextView 编辑通知验证绑定与丢弃输入。多屏、Space/全屏切换和真实文本键盘/输入法路径尚未验收。标准库 Python 开发 adapter 的20秒测量为平均 RSS 15.02 MiB、空闲单核 CPU 0%、事件传送 p95 0.154 ms；这只涵盖一个开发 adapter 进程，未测物理 footprint，也不代表原生客户端成本。

要宣称准确 Warp 或真实反馈支持，必须在可丢弃既有原生会话中取得身份绑定、到达/请求有效性和答案接收的完整证据，分别记录直接 Warp、tmux、Claude 与 Desktop 的实际类别。未取得证据的任务保持未完成；能力缺口不阻塞已经成立的其他改进。关闭实验即可恢复全部请求直接进入 Agent；Char 已更新到本机 `/Applications/Char.app`，原应用及配置已备份；Warp 源码构建与迁移已获使用者授权，当前原 Stable 仍保留。

## 来源与边界

[Warp URI 官方文档](https://docs.warp.dev/terminal/more-features/uri-scheme)明确已有 tab/pane 不在 URI 控制范围；[Warp Control 官方方案](https://github.com/warpdotdev/warp/blob/master/specs/warp-control-cli/PRODUCT.md)与[技术入口说明](https://github.com/warpdotdev/warp/blob/master/specs/warp-control-cli/TECH.md)提供了 `--warpctrl` 查证入口。本机已确认这个模式可调用；技术说明要求通过 Warp 界面启用控制服务，而当前 Stable 没有相应页面。

使用者确认当前 Stable 设置没有 Scripting 页面。2026-10-10 查证官方源码修订 `2055f0f4878e32aad05eea8583179905c95b8f80`：[页面仅在 WarpControlCli 开关开启时显示](https://github.com/warpdotdev/warp/blob/2055f0f4878e32aad05eea8583179905c95b8f80/app/src/settings_view/scripting_page.rs)，该开关在[内部 dogfood 列表](https://github.com/warpdotdev/warp/blob/2055f0f4878e32aad05eea8583179905c95b8f80/crates/warp_features/src/lib.rs)中，且 [Cargo 默认功能](https://github.com/warpdotdev/warp/blob/2055f0f4878e32aad05eea8583179905c95b8f80/app/Cargo.toml)不包含 `warp_control_cli`。这与页面缺失相符，但不替代对安装二进制运行开关的直接证明。未找到现有 Stable 的受支持强制启用参数；普通 `settings.toml`、`defaults write` 或安装 CLI wrapper 无法同时打开功能开关和受保护的[本地控制设置](https://github.com/warpdotdev/warp/blob/2055f0f4878e32aad05eea8583179905c95b8f80/app/src/settings/local_control.rs)。2026-10-12 已按使用者授权从该官方修订构建启用 `gui,warp_control_cli` 的独立 OSS 版本；Rust 1.92.0、Xcode 27.1 与 Metal 工具链已验证。发布版、签名与 `/Applications/WarpOss.app` 安装通过。当前源码包含两个本地只读元数据补充：终端持久 UUID 访问器，以及 `pane.list` 中的 `session_uuid`、`has_keyboard_focus`。使用者重启、处理系统钥匙串授权并启用 Scripting 后，新字段经实机验证；正常退出重启后控制仍启用。

原 Stable、配置、偏好和受保护历史库均有备份。布局重启后曾变成单终端；额外同配置实例存在覆写布局的风险，已停止。恢复候选只采用原备份布局表，保留当前其他30张表，完整性/外键检查通过；恢复后原生界面及正常 Cmd+Q 验证9标签/pane、650命令块和19 Agent会话。独立 OSS 主题图片路径修复后背景显示正常。原终端活进程无法通过数据副本迁移。

该修订另外实现了终端环境中的 `WARP_TERMINAL_SESSION_UUID` 和 `WARP_FOCUS_URL`，以及按持久 UUID 查找已有 pane 的 [session URI 处理器](https://github.com/warpdotdev/warp/blob/2055f0f4878e32aad05eea8583179905c95b8f80/app/src/uri/mod.rs)。该 URI 已在原生分屏中实测聚焦已有 pane。原接口 `session.list` 的 session_id 是运行时 pane ID，不能替代持久 UUID；`app.active` 的选中位置也不能代替键盘焦点。本地补充字段已区分前台终端、后台可见 pane 和设置页。跨窗口验收发现 pane.focus 不激活窗口，Char 先调用同实例的 window.focus，再 fully scoped pane.focus，并查证前台 PID 和 UUID；关闭目标不重建。

[Claude Code Hook 参考](https://code.claude.com/docs/en/hooks#tools-that-require-user-interaction)描述候选问卷与审批机制。[Codex app-server 参考](https://learn.chatgpt.com/docs/app-server#approvals)描述请求和回答协议，其中请求 resolved 也可能代表取消或轮次清理；不能把它单独当作 Char 答案被接收，更不能以独立 app-server 代替现有 Desktop 会话。

2026-10-12 追加隔离审批探查：认证状态命令报告存在登录凭据；关闭用户配置加载的探查实际返回未登录。保留用户认证配置后，模型请求收到 HTTP 429 并重试，60 秒内未产生原生 Hook 请求，已停止本次自己的测试进程。该结果是当前后端请求阻塞，不能解释为 Hook 不支持审批。当前官方 [Hook 参考](https://code.claude.com/docs/en/hooks#permissionrequest)明确 PermissionRequest 输入不带 `tool_use_id`，实现需另行证明当前请求与接收结果的可靠关联；该能力仍未验收。

[Claude UserPromptSubmit 参考](https://code.claude.com/docs/en/hooks#userpromptsubmit)明确自动任务、后台 Agent 与其他会话消息也会触发该 Hook；[UserPromptExpansion](https://code.claude.com/docs/en/hooks#userpromptexpansion)是用户命令展开的独立事件。此次只对实机验证的 `slash_command` 开放介入，未验证的类别保持普通状态更新。


## 直接 Warp 成本与传输验证

Char 内部直接使用官方私有发现记录、Unix broker 与 localhost HTTP 协议，不反复启动 warpctrl 子进程；broker 对端 PID、记录所有者、路径与请求回执需匹配。令牌仅在内存传递。能力由协议版本和必要返回字段实际验证，旧字段缺失即降级。

真实 Warp 20秒、40次焦点查询：平均4.40ms、p95 5.61ms、单核CPU 0.019%，自有检查进程 RSS 19.77MiB、物理footprint 6.20MiB，辅助进程0；跨窗口重复为平均5.33ms、p95 6.26ms、CPU 0.023%。这是公共平台检查进程的测量，不代表完整桌宠的总资源成本。无相关待查看会话时不执行 Warp 焦点查询。

独立传输 fixture 验证 broker/HTTP 持续滴流仍受绝对期限限制，以及 chunked 正文超过512KiB时在完整下载前取消；它不算原生客户端能力验收。`bash scripts/check.sh` 完整通过；真实 Warp 复现使用 `CHAR_NATIVE_WARP_UUID=<自有测试pane UUID> swift run char-platform-checks`，关闭目标使用额外 `CHAR_NATIVE_WARP_EXPECT_CLOSED=1`。该模式会激活所给目标，只用于自己的可丢弃会话。
