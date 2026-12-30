# Antigravity CLI 集成（0.2.1）

让 Char 监控 Google Antigravity 的终端版 `agy`（支持运行/轮次结束/失败/提问提醒与 Warp 精准会话跳转）。[成品目录](packages/antigravity-cli.charintegration/)可独立导入，无需重装 Char 或 `agy`。

| 能力 | 支持范围 |
| --- | --- |
| 运行 | `PreInvocation`，即原生模型调用前（兼容 `1.6.4`+ `transcript_full.jsonl` 与 `1.5.x` `transcript.jsonl`） |
| 提问提醒 | `PreToolUse`（`matcher: "ask_question\|ask_user"`）识别提问时发出“提问”提醒气泡并立即返回 `{"decision":"allow"}` 放行原生终端交互 |
| 轮次结束 / 失败 | `Stop` 且 `fullyIdle: true`：兼容 `1.6.4`+（`NO_TOOL_CALL` / `TERMINAL_STEP_TYPE` → `turnEnded`，`ERROR` / `MAX_INVOCATIONS` → `failure`）与 `1.5.x`（`model_stop` / `error` / `max_steps_exceeded`） |
| 点击 / 回城 | 在 Warp / Warp OSS 中采集 `WARP_TERMINAL_SESSION_UUID` 支持精确终端会话定位；其他终端回退至承载终端应用激活，配对 `Ctrl+B` 回城 |
| 原生边界（未声明 `feedback`） | `agy 1.6.4`/`1.6.5` 无 `PermissionRequest` Hook，且 `PreToolUse` 返回 `{"decision":"allow"}` 无法跳过 `agy` 自身的 `"command"` 权限闸门、`ask_question` 无答案回传字段（详见[接入事实](facts.md)），故按 [ADR 0014](../../docs/adr/0014-standard-magic-bubble-and-blocking-hook-handoff.md) 保持点击直达终端降级 |

## 安装、更新与撤回

从 **设置 → 集成插件 → 导入插件…** 选整个 `.charintegration`，在 `Antigravity CLI` 的扳手菜单选 **安装**（已安装旧版的用户重导入 `0.2.1` 后点击 **更新集成** 即可原地升级 Hook）。在承载终端新开 `agy` 会话，输入 `/hooks` 核对 `com.char.integration.antigravity-cli`。详见[用户验收](USER-ACCEPTANCE.md)。

依赖 macOS、Python 3.9+ 和 `agy`（已核验 `agy` `1.6.4`/`1.6.5` 与 `1.5.17`）。安装仅合并 `~/.gemini/config/hooks.json` 中的具名条目，已有配置在实际变更前保存为 `hooks.json.char-*.bak`。

## 构建和检查

从仓库根目录运行：

```sh
python3 integrations/antigravity/build-packages.py
python3 -m unittest discover -s integrations/antigravity/tests -v
swift run char-package-check integration integrations/antigravity/packages/antigravity-cli.charintegration
swift run char-plugin-check inspect integrations/antigravity/packages/antigravity-cli.charintegration
swift run char-plugin-check replay integrations/antigravity/packages/antigravity-cli.charintegration integrations/antigravity/fixtures/sdk-replay.jsonl
```

见[接入事实](facts.md)与[验证记录](VERIFICATION.md)。
