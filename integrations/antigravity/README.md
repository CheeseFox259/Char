# Antigravity CLI / Desktop 集成（0.1.0）

让 Char 监控 Google Antigravity 的终端版 `agy` 和桌面 App。两个独立 `.charintegration` 可分别导入，无需重装 Char 或 Antigravity。2026-11-27 用户报告原生验收全部通过，覆盖导入、自检、自然事件气泡、应用级点击、Ctrl+B、显式交接和热维护；详见[验证记录](VERIFICATION.md)。

| 能力 | Antigravity CLI | Antigravity Desktop |
| --- | --- | --- |
| 运行 | `PreInvocation` | 同左，仅接受 App 数据根事件 |
| 轮次结束 | 完全空闲的 `Stop` + `NO_TOOL_CALL`（兼容 `model_stop`） | 同左 |
| 失败 | 完全空闲时的 `ERROR` / `MAX_INVOCATIONS` / `MAX_FORCED_INVOCATIONS` / `MAX_TOKEN_BUDGET_EXCEEDED`（兼容 `error` / `max_steps_exceeded`）；其余非空原因为未分类 | 同左 |
| 点击 / 回城 | 应用级激活承载终端；Ctrl+B 使用 Char 起点 | 应用级激活 `com.google.antigravity`；Ctrl+B 使用 Char 起点 |
| 不承诺 | 审批、提问、限流分类、完整子会话识别、精确 pane / 聊天跳转和魔法气泡 | 同左；不读取聊天正文推断状态 |

## 包和身份

- `packages/antigravity-cli.charintegration`：`com.char.integration.antigravity-cli`，承载终端默认为 Warp OSS。
- `packages/antigravity-desktop.charintegration`：`com.char.integration.antigravity-desktop`，目标应用为 `com.google.antigravity`。
- 两端共用官方 Antigravity 图标；CLI 角标由 Char 添加。桌面包不带 CLI 角标。
- 两个包各有一个休眠的 Python 适配器进程；启用两端就是两个进程，不共享守护进程。

## 安装、更新与撤回

从 **设置 → 集成插件 → 导入插件…** 分别选整个包，在对应条目的扳手菜单选 **安装**，再 **自检**。CLI 在新开 `agy` 会话中用 `/hooks` 核对；Desktop 需要正常退出并重开 Antigravity App，再在下一轮自然任务中确认事件。

CLI 和 Desktop 都合并 `~/.gemini/config/hooks.json` 中各自具名条目，并按官方生命周期 Hook 契约直接生成 `PreInvocation` / `Stop` 命令数组（各用自己的数据根、套接字和版本化 helper）。每次实际变更前保存 `hooks.json.char-*.bak`，共享锁串行两端维护，未知同名条目、外来修改和损坏配置会被拒绝。`hooksFile`、`cliRoot`、`appRoot` 可用绝对路径字符串覆盖；默认无需设置。

同 ID 重导入完整包即可更新；只有自检要求时才点击 **更新集成**。暂停只需关闭开关。卸载任一端只删除自己的 Hook 条目，另一端和无关配置继续可用；备份与版本化兼容脚本保留。共享维护锁是协调文件，不参与事件采集。详见[用户验收](USER-ACCEPTANCE.md)。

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
python3 integrations/antigravity/tests/benchmark.py
python3 integrations/antigravity/tests/benchmark_desktop.py
```

生成器从同一适配器和 Hook 源码输出两个包。Hook 只转发 UUID、时间和状态，限制 stdin 为 1 MiB；不读转录、提示词、错误正文或历史，异常时安静放行。适配器不轮询。普通请求和进程清理由 Char 协议运行时约束。见[验证记录](VERIFICATION.md)与[客户端事实](facts.md)。
