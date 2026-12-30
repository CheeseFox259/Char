# 客户端集成、定制包生态、CLI 工具与构建脚本

除宿主 Swift 模块外，Char 仓库还包含 4 个辅助命令行可执行目标、`integrations/` 客户端原生集成源码、`examples/` 与 `Resources/` 定制包 SDK 体系，以及 `scripts/` 与 `tools/` 构建、性能剖析与发布验证流水线。

---

## 四个 CLI 辅助可执行目标

定义于 [Package.swift](../../Package.swift)，分别服务于运行时信号写入、形象脚本隔离与外部包开发者自检：

| 可执行产物 | 源码入口 | 打包进 `Char.app` | 职责与运行边界 |
| --- | --- | --- | --- |
| `char-hook` | [Sources/CharHook/main.swift](../../Sources/CharHook/main.swift) | 是（并部署至 `runtime/char-hook`） | 从 `stdin` 读取客户端原生 Hook JSON，按 `--kimi` / `--deepseek` / `--pi` / `--codex` / 默认 Claude 分支分类并注入 Warp/tmux 终端身份，通过 `flock(LOCK_EX)` 互斥追加单行元数据到 `harness-hooks.jsonl`（未识别事件静默 `exit(0)`，绝不阻断客户端） |
| `char-appearance-script` | [Sources/CharAppearanceScript/main.swift](../../Sources/CharAppearanceScript/main.swift) | 是（`Contents/MacOS/`） | 纯净 `JavaScriptCore` 子进程：不挂载任何文件、网络、进程或原生对象桥，仅执行形象包脚本的 `onEvent(event)`（源码 ≤ 128 KiB，输出 JSON ≤ 32 KiB），将动作数组返回宿主二次白名单校验 |
| `char-package-check` | [Sources/CharPackageCheck/main.swift](../../Sources/CharPackageCheck/main.swift) | 否（SDK 开发工具） | 调用生产级 `IntegrationPluginStore.importPackage`（临时隔离目录）、`PetSkinStore.validatePackage` 或 `AppearancePresetStore.validatePresetPackage` 校验 `.charintegration`、`.charpet`、`.charpreset` 目录及 `.zip` 包格式 |
| `char-plugin-check` | [Sources/CharPluginCheck/Entry.swift](../../Sources/CharPluginCheck/Entry.swift) | 否（SDK 开发工具） | 支持 `inspect <pkg-or-zip>`（握手与自检）、`feedback-check <pkg-or-zip>`（校验 `interaction-v1` 与 `feedbackKinds` 契约）以及 `replay <pkg-or-zip> <events.jsonl>`（验证事件线协议契约及路由聚合结果） |

---

## `integrations/`：客户端集成与共享协议底座

[integrations/](../../integrations) 目录存放各工作端的原生扩展、Hook 安装器与内置/独立进程能力包源码：

| 子目录 | 适用工作端 / 应用 | 形态与机制 | 说明文档 |
| --- | --- | --- | --- |
| [integrations/sdk](../../integrations/sdk) | 官方插件 SDK | 零外部依赖单文件插件开发库 `char_plugin_sdk.py`（Python 3）与 `char_plugin_sdk.mjs`（Node ESM），封装 JSONL v1 读写循环、`interaction-v1` 魔法气泡问卷/审批/短回复构建器、幂等 JSON Hook 合并卸载器与阻塞 Hook 交接桥 | [开发指南](../plugin-development.md) |
| [integrations/native](../../integrations/native) | 共享底座 | Node `adapter.mjs`、`event-writer.mjs`、Python `char_adapter_runtime.py`（单进程 4 线程、16 并发信号量、200ms 非阻塞写截止期）与 `char_hook_feedback.py`（同步阻塞 CLI Hook 的私有流式套接字桥、`stdout` 刷新回执确认及 `feedback.handoff` 即时交接回退） | — |
| [integrations/codex-desktop-feedback](../../integrations/codex-desktop-feedback) | `codexDesktop` (`com.openai.codex`) | 构建随 App 内置的 `codex-desktop-feedback.charintegration`（v0.7.1）：订阅本地根会话、在途请求同步、桥接异步问卷/短回复/命令审批/小型文件变更审批，并通过 `codex://threads/<UUID>` 跳转 | [README](../../integrations/codex-desktop-feedback/README.md) · [facts](../../integrations/codex-desktop-feedback/facts.md) |
| [integrations/pi](../../integrations/pi) | `pi` (CLI) | 构建随 App 内置的 `pi.charintegration`（v0.3.3）与 `~/.pi/agent/extensions/char` 扩展：桥接 `questionnaire`/`question` custom UI（支持选项 + 补充文本）、`select`/`input`/`confirm` 及 `pi-guardrails` 危险命令单次审批 | [README](../../integrations/pi/README.md) · [facts](../../integrations/pi/facts.md) |
| [integrations/claude](../../integrations/claude) | `claudeCode` (CLI) | 构建随 App 内置的 `claude-code.charintegration`（v0.2.0）：管理 `~/.claude/settings.json` Hook，支持实时状态、斜杠命令介入识别、Warp 精确终端绑定，以及 `PermissionRequest` 审批与 `PreToolUse`（`AskUserQuestion`）问卷魔法气泡 | [README](../../integrations/claude/README.md) · [facts](../../integrations/claude/facts.md) |
| [integrations/codex](../../integrations/codex) | `codexCLI` (CLI) | 构建随 App 内置的 `codex-cli.charintegration`（v0.2.0）：按 `session_meta` 过滤本地 CLI 根会话，桥接 `$CODEX_HOME/hooks.json` 的 `PermissionRequest` 魔法气泡命令/工具审批 | [README](../../integrations/codex/README.md) · [facts](../../integrations/codex/facts.md) |
| [integrations/kimi](../../integrations/kimi) | `kimiCLI`, `kimiDesktop` | 构建随 App 内置的 `kimi-desktop.charintegration` 与 `kimi-cli.charintegration`（v0.3.0）：维护 `config.toml` Hook 监听 `wire.jsonl`，并对接本地 Kimi Agent Protocol（KAP `1.0.0`）服务实现桌面在途同步与审批/问卷/短回复魔法气泡 | [README](../../integrations/kimi/README.md) · [facts](../../integrations/kimi/facts.md) |
| [integrations/deepseek](../../integrations/deepseek) | `deepseekDesktop` (`com.deepseek.dsh`) | 构建随 App 内置的 `deepseek-desktop.charintegration`（v1.1.0）与 Cordis 桌面扩展 `index.js`：桥接 `approval/request`（匹配 `approval/decided` 落盘回执）与 `user-questions/request`（含超时后 `continued` 续答）实现魔法气泡 | [README](../../integrations/deepseek/README.md) · [facts](../../integrations/deepseek/facts.md) |
| [integrations/vscode](../../integrations/vscode) | VS Code (`com.microsoft.VSCode`) | VS Code 扩展 `extension.js`：在 `/tmp/char-vscode-<uid>/` 创建 `0600` UNIX socket，为无歧义的活跃文本编辑器标签或终端生成准确返回锚点 | [平台说明](../platform-integration.md) |
| [integrations/antigravity](../../integrations/antigravity) | `antigravity-cli` (`agy`), `antigravity-desktop` (`com.google.antigravity`) | 独立可热导入双包 `antigravity-cli.charintegration` 与 `antigravity-desktop.charintegration`（v0.2.1）：通过 `~/.gemini/config/hooks.json` 与共享锁分别监听 CLI/Desktop 数据根的 `PreInvocation`/`Stop`（兼容 `transcript_full.jsonl`）并在 `PreToolUse` 非阻塞识别 `ask_question` 提问提醒，CLI 配对 Warp 精准跳转 | [README](../../integrations/antigravity/README.md) · [facts](../../integrations/antigravity/facts.md) |

---

## `examples/` 与 `Resources/`：三类定制包 SDK 体系

Char 将自身仓库设计为面向开发 Agent 与创作者的只读 SDK。根据根目录 [AGENTS.md](../../AGENTS.md) 约定，制作定制作品时直接以对应目录下的 `AGENTS.md` 为契约入口，无需通读宿主源码：

| 定制目标 | 开发指令入口 | 随仓成品 / 示例源码 | 关键产出格式 |
| --- | --- | --- | --- |
| **新增软件集成插件**（监控、跳转、准确回城、就地反馈或安装维护） | [examples/integrations/AGENTS.md](../../examples/integrations/AGENTS.md) | [MiniMax Code CLI + Desktop](../../examples/integrations/minimax-code/README.md)（共用源码构建双包）、[feedback-fixture](../../examples/integrations/feedback-fixture) | `<slug>.charintegration` 或 `.charintegration.zip`（`schemaVersion: 3`，含 `adapter`） |
| **已有能力配置包**（重命名内置 Agent 名称、更换图标或改绑承载终端） | [examples/configuration/AGENTS.md](../../examples/configuration/AGENTS.md) | [插件格式契约](../integration-plugin-format.md) | `<slug>.charintegration` 或 `.charintegration.zip`（`schemaVersion: 3`，纯 `manifest.json` + PNG） |
| **自定义桌宠形象与模块包**（角色帧序列/Sprite Sheet、四边姿态、分层眼神/转头跟随、粒子特效、气泡皮肤、8 事件随机语音池与脚本） | [examples/appearance/AGENTS.md](../../examples/appearance/AGENTS.md) | [菲比官方分层示例](../../examples/appearance/feibi/README.md)、[Resources/Skins/example.charpet](../../Resources/Skins/example.charpet) | `<slug>.charpet` / `.charpet.zip`（`schemaVersion: 3`）及 `.charpreset.zip` |

---

## `scripts/` 与 `tools/`：构建、验证、性能与发布工具链

### 1. 构建与发布脚本

- [scripts/check.sh](../../scripts/check.sh)：全仓库一键门禁脚本，依次运行 Python/Node 协议运行时单测、重新构建并校验 `pi` 与 `codex-desktop-feedback` 内置包、执行 4 组 Swift 检查套件（`char-plugin-checks` / `char-core-checks` / `char-observation-checks` / `char-platform-checks`）、`char-hook` 契约测试、VS Code 扩展单测、`char-appearance-script` 隔离测试、MiniMax 与菲比示例包生产校验，最后执行 `check-public-docs.py`。
- [scripts/build-app.sh](../../scripts/build-app.sh) & [scripts/copy-app-resources.sh](../../scripts/copy-app-resources.sh) & [scripts/copy-native-integrations.sh](../../scripts/copy-native-integrations.sh)：构建当前架构 Release 版 `build/Char.app`，打包 `Char`、`char-hook`、`char-appearance-script`、内置集成包、示例包与 `NativeIntegrations`（自动剔除 `.DS_Store` 与开发用 `AGENTS.md`）并完成 ad hoc 签名。
- [scripts/package-release.sh](../../scripts/package-release.sh)：分别编译 `arm64` 与 `x86_64` Release 产物，通过 `lipo` 合并为 Universal 通用二进制，严格验签后生成 `Char-<version>-macos-universal.zip`、`.dmg`、`-examples.zip` 及 `SHA256SUMS`。
- [scripts/check-public-docs.py](../../scripts/check-public-docs.py)：扫描公开 Markdown 文档，拦截任何意外泄露的开发者本机主目录绝对路径以及失效的本地相对链接。

### 2. 脚手架、性能剖析与开发探针

- **插件与形象脚手架**：
  - [scripts/new-capability-plugin.py](../../scripts/new-capability-plugin.py)：基于官方 SDK 快速生成 `skeleton`、`cli-hook`、`http-daemon`、`in-process-socket` 四类客户端能力插件模板，并支持 `--zip` 直接产出 `.charintegration.zip`。
  - [scripts/make-appearance-fixture.py](../../scripts/make-appearance-fixture.py)、[scripts/build-appearance-preview.sh](../../scripts/build-appearance-preview.sh)、[tools/appearance/prepare-seed-frames.py](../../tools/appearance/prepare-seed-frames.py)：形象帧预处理、测试夹具生成与独立预览构建工具。
  - [scripts/generate-app-icon.swift](../../scripts/generate-app-icon.swift) & [scripts/generate-app-icons.sh](../../scripts/generate-app-icons.sh)：生成默认方块桌宠 `.icns` 与 PNG 图标资源。
- **性能采样与专项检查**：
  - [scripts/profile-char.py](../../scripts/profile-char.py)、[scripts/soak-char.py](../../scripts/soak-char.py)、[scripts/performance_session.py](../../scripts/performance_session.py)、[scripts/compare-performance.py](../../scripts/compare-performance.py)：自动化性能采样、长稳浸泡测试与优化前后基线对比工具。
  - [scripts/analyze-wheel-trace.py](../../scripts/analyze-wheel-trace.py)、[scripts/analyze-marked-wheel.py](../../scripts/analyze-marked-wheel.py)、[scripts/check-orbit-inspection.swift](../../scripts/check-orbit-inspection.swift)、[scripts/check-planar-layer-scale.swift](../../scripts/check-planar-layer-scale.swift)、[scripts/check-bundled-codex.py](../../scripts/check-bundled-codex.py)：滚轮脉冲轨迹分析、折叠轨道动画与内置包一致性专项验证脚本。
- **平台实验探针（`tools/`）**：
  - [tools/native-probe.swift](../../tools/native-probe.swift) 与 [tools/vscode-anchor-probe](../../tools/vscode-anchor-probe)：用于前期查证 macOS 原生窗口/焦点属性与 VS Code 标签锚点可行性的独立探针工具。
