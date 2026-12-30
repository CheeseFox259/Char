# 验证记录

2026-11-27，macOS 27.0.1 arm64、Python 3.13.5、Antigravity CLI 1.5.18、Antigravity Desktop 2.35.2。CLI 的 2026-11-25 热导入记录保留；Desktop 0.1.0 已由用户完成原生验收。

| 证据 | 结果 |
| --- | --- |
| Desktop 骨架 | 生产格式 VALID，握手与 `notInstalled` 自检通过；不视为功能完成 |
| 两端真实适配器与 Hook 快测 | 当前修正后的实现重新运行 7 项，全部通过：Desktop 安装、事件（含 `transcript_full.jsonl` 与 `NO_TOOL_CALL`/`ERROR`/`MAX_INVOCATIONS`/`USER_CANCELED`）、停止与旧嵌套配置升级迁移，双端共享维护，CLI 并发、所有权、监控和 SIGTERM |
| 双端并发维护 | 连续 20 次通过（初始交付时测得；共同锁与维护逻辑未改，两种卸载顺序并在单测复验通过） |
| 两包生产格式 | `char-package-check integration` 均为 VALID，独立 ID / workEnd / clientInterface / bundle / 图标 |
| 隔离检查 | 临时 `HOME` 中协议安装前 `notInstalled`、安装后 `ready`；`char-plugin-check inspect` 校验 `PROTOCOL VALID`（已安装真实 `hooks.json` 时因临时支持目录无所有权标记而报 `unavailable`） |
| `agy plugin validate --strict` | CLI 与修正后 Desktop 导出的扁平 `PreInvocation` / `Stop` 声明均通过（`hooks 1`，`Validation passed`） |
| SDK 合成回放 | 每端 2 条合法事件、1 个气泡、1 个待查看项；不代表原生收集 |
| Desktop 原生加载与自然气泡 | 2026-11-27 首次实机因嵌套 `hooks` 包装与仅认 `transcript.jsonl` 未产生气泡；修正并重建后，用户报告重导入、更新集成、重启 App 及后续原生验收全部通过，包括自然事件、气泡、应用级点击、Ctrl+B、显式交接和热维护。证据为用户明确反馈，无独立截图或原生日志 |

## 一次轻量双端采样

`tests/benchmark.py` 与 `benchmark_desktop.py` 在初次构建时（修正 `expected_hooks` JSON 形状前，运行时路径与 `hook.py` 相同）使用各自隔离配置、真实适配器和 Hook。每端预热一次，15 次 Hook 启动→退出，30 次本地数据报发送→协议读取，随后连续约 20 秒空闲采样。原始结果见 `tests/benchmark-cli-result.json` 和 `benchmark-desktop-result.json`。

| 测量 | CLI | Desktop |
| --- | ---: | ---: |
| 空闲时长 / CPU 增量 | 20.240 s / 0.000 s | 20.222 s / 0.000 s |
| 常驻 RSS | 23,008 KiB | 23,008 KiB |
| 物理内存占用 | 13 MiB | 13 MiB |
| Hook 启动→退出中位数 | 23.301 ms | 23.304 ms |
| 数据报→stdout p95 | 0.080 ms | 0.074 ms |
| start 请求 | 0.757 ms | 0.498 ms |

两端合计启用时是两个独立 Python 进程，上述内存数值需分别计算，不能把共享源码当作共享内存。CPU 为同一进程采样区间的累计差分，RSS 含共享映射。测量不包含模型、Char 调度、UI 动画或真实桌面事件；Hook 进程峰值内存未测。没有额外常驻 Antigravity 或守护进程。
