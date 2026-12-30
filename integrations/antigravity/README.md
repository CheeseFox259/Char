# Antigravity CLI / Desktop 集成（0.2.1）

让 Char 同时监控 Google Antigravity 的终端版 `agy` 与桌面版 `Antigravity.app`。两个独立包（[antigravity-cli.charintegration](packages/antigravity-cli.charintegration/) 与 [antigravity-desktop.charintegration](packages/antigravity-desktop.charintegration/)）可分别导入或拖入设置窗口，无需重装 Char 或 Antigravity。

| 能力 | Antigravity CLI | Antigravity Desktop |
| --- | --- | --- |
| 运行 | `PreInvocation`（仅接受 `~/.gemini/antigravity-cli` 数据根，兼容 `transcript_full.jsonl` 与 `transcript.jsonl`） | `PreInvocation`（仅接受 `~/.gemini/antigravity` 数据根，兼容两种转录文件名） |
| 提问提醒 | `PreToolUse`（`matcher: "ask_question\|ask_user"`）识别提问并发出“提问”提醒气泡，立即返回 `{"decision":"allow"}` 放行原生交互 | 同左 |
| 轮次结束 | 完全空闲的 `Stop`（`fullyIdle: true`）+ `NO_TOOL_CALL` / `TERMINAL_STEP_TYPE`（兼容 `model_stop`） | 同左 |
| 失败 / 未分类 | 完全空闲时的 `ERROR` / `MAX_INVOCATIONS` / `MAX_FORCED_INVOCATIONS` / `MAX_TOKEN_BUDGET_EXCEEDED`（兼容 `error` / `max_steps_exceeded`）映射为 `failure`；其余非空原因（如 `USER_CANCELED`）映射为 `unclassified` | 同左 |
| 点击 / 回城 | 在 Warp / Warp OSS 中采集 `WARP_TERMINAL_SESSION_UUID` 精确聚焦终端标签；其他终端回退至应用级激活，配对 `Ctrl+B` 回城 | 应用级激活 `com.google.antigravity`，配对 `Ctrl+B` 回城 |
| 原生边界（未声明 `feedback`） | Antigravity 无 `PermissionRequest` Hook，`PreToolUse` 返回 `{"decision":"allow"}` 无法跳过内置 `"command"` 权限闸门且 `ask_question` 无答案回传字段（详见[接入事实](facts.md)），故按 [ADR 0014](../../docs/adr/0014-standard-magic-bubble-and-blocking-hook-handoff.md) 保持点击直达工作端降级 | 同左；不读取聊天正文推断状态 |

## 包和身份

- `packages/antigravity-cli.charintegration`：`com.char.integration.antigravity-cli`，承载终端默认为 `dev.warp.WarpOss`（打包时可通过 `--bundle` 指定其他终端）。
- `packages/antigravity-desktop.charintegration`：`com.char.integration.antigravity-desktop`，目标应用为 `com.google.antigravity`。
- 两端共用官方 Antigravity 图标；CLI 终端角标由 Char 自动叠加，桌面包不带终端角标。
- 两个包各自拥有独立的 Python 适配器进程、版本化 helper 与私有流式套接字（`SOCK_STREAM`），并通过 `antigravity-maintenance.lock` 共享阻塞锁串行维护 `~/.gemini/config/hooks.json`。

## 安装、更新与撤回

从 **设置 → Agent 插件 → 导入插件…**（或直接拖拽至设置窗口）分别导入所需包，点击插件卡片内联横幅上的 **立即安装集成**（或更多菜单中的 **安装客户端集成**）。CLI 在新开 `agy` 会话中用 `/hooks` 核对；Desktop 需要正常退出并重开 Antigravity App 以加载最新 Hook。

每次实际修改 `~/.gemini/config/hooks.json` 前自动保存 `hooks.json.char-*.bak`，未知同名条目、外部修改和损坏配置会被拒绝覆盖。`hooksFile`、`cliRoot`、`appRoot` 可通过绝对路径字符串配置覆盖，默认无需设置。卸载任一端仅移除该端具名 Hook 条目，另一端与用户其他 Hook 继续保持可用。详见[用户验收](USER-ACCEPTANCE.md)。

## 构建和检查

从仓库根目录运行：

```sh
python3 integrations/antigravity/build-packages.py
python3 -m unittest discover -s integrations/antigravity/tests -v
swift run char-package-check integration integrations/antigravity/packages/antigravity-cli.charintegration
swift run char-package-check integration integrations/antigravity/packages/antigravity-desktop.charintegration
swift run char-plugin-check inspect integrations/antigravity/packages/antigravity-cli.charintegration
swift run char-plugin-check inspect integrations/antigravity/packages/antigravity-desktop.charintegration
swift run char-plugin-check replay integrations/antigravity/packages/antigravity-cli.charintegration integrations/antigravity/fixtures/sdk-replay.jsonl
swift run char-plugin-check replay integrations/antigravity/packages/antigravity-desktop.charintegration integrations/antigravity/fixtures/sdk-replay-desktop.jsonl
```

见[接入事实](facts.md)与[验证记录](VERIFICATION.md)。
