# Antigravity CLI 集成（0.1.0 测试包）

让 Char 监控 Google Antigravity 的终端版 `agy`。[成品目录](packages/antigravity-cli.charintegration/)可独立导入，无需重装 Char 或 `agy`。本机 Char 1.3.4 已热导入并显示「配置可用」；真实模型轮次到桌宠气泡仍待验收。

| 能力 | 支持范围 |
| --- | --- |
| 运行 | `PreInvocation`，即原生模型调用前 |
| 轮次结束 | `Stop`，且 `fullyIdle: true` + `model_stop` |
| 失败 | 完全空闲时的 `error` / `max_steps_exceeded`；其余非空原因按未分类 |
| 点击 / 回城 | 点击仅打开承载终端（成品为 Warp OSS）；Ctrl+B 使用 Char 原有的起点设置。不定位标签、会话或 tmux pane |
| 未承诺 | 审批、提问、限流分类、退出清理、完整子会话识别、App/IDE/远程 ACP、精确跳转和魔法气泡 |

## 安装、更新与撤回

从 **设置 → 集成插件 → 导入插件…** 选整个 `.charintegration`，在 `Antigravity CLI` 的扳手菜单选 **安装**。在承载终端新开 `agy` 会话，输入 `/hooks` 核对 `com.char.integration.antigravity-cli`。已开启的旧 `agy` 会话可能需要退出重开；Char 不用重启。详见[用户验收](USER-ACCEPTANCE.md)。

依赖 macOS、可由 Char 找到的 Python 3.9+ 和 `agy`；已用 Python 3.13.5、`agy` 1.5.17 验证。安装仅合并 `~/.gemini/config/hooks.json` 中的具名条目，已有配置在实际变更前保存为 `hooks.json.char-*.bak`。未知同名条目、外来修改和损坏配置会被拒绝。清单可用绝对路径字符串 `hooksFile`、`cliRoot` 覆盖 Hook 配置和 CLI 数据根；默认无需设置。其他终端可用生成器的 `--bundle <终端 bundle ID>` 重建包，采集不依赖终端，点击落点由该字段决定。

更新时同 ID 重导入完整包；只有自检要求时才点击 **更新集成** 并新开 `agy`。暂停只需关闭开关。彻底撤回选垃圾桶 → **卸载集成并删除**，只移除本插件的 Hook 条目并保留备份和旧会话可能还会引用的版本化脚本；**仅删除插件**不会移除 `agy` 的 Hook 配置。恢复时重导入并安装即可。

## 构建和检查

从仓库根目录运行：

```sh
python3 integrations/antigravity/build-packages.py
python3 -m unittest discover -s integrations/antigravity/tests -v
swift run char-package-check integration integrations/antigravity/packages/antigravity-cli.charintegration
swift run char-plugin-check inspect integrations/antigravity/packages/antigravity-cli.charintegration
swift run char-plugin-check replay integrations/antigravity/packages/antigravity-cli.charintegration integrations/antigravity/fixtures/sdk-replay.jsonl
python3 integrations/antigravity/tests/benchmark.py
```

生成器把适配器、Hook、共享 Python 协议模块及 [Google 官方图标](facts.md)复制进成品。启用时一个 Python 适配器常驻，在私有 Unix 数据报套接字上休眠等待；不轮询、不读转录、不存提示词、错误正文或历史。每次 Hook 临时启动一个 Python 进程，限制 stdin 为 1 MiB，只转发 UUID、时间和状态；没有观察者、内核队列满、文件缺失或异常输入时安静放行，不阻断 CLI。停用无回放，过滤和已查看由 Char 处理。见[验证记录](VERIFICATION.md)。
