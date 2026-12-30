<p align="center">
  <img src="Resources/Icons/Char.png" width="136" alt="Char 方块桌宠" />
</p>
<h1 align="center">Char</h1>
<p align="center"><strong>Agent 需要你时看一眼，处理后回到原处。</strong></p>
<p align="center">A local macOS companion for your AI agents.</p>
<p align="center">
  <a href="https://github.com/CheeseFox259/Char/releases/latest"><img src="https://img.shields.io/github/v/release/CheeseFox259/Char?display_name=tag" alt="Release" /></a>
  <img src="https://img.shields.io/badge/macOS-13%2B-black" alt="macOS 13+" />
  <a href="LICENSE"><img src="https://img.shields.io/badge/license-MIT-blue" alt="MIT" /></a>
</p>
<p align="center">
  <a href="https://github.com/CheeseFox259/Char/releases/latest"><strong>下载 macOS 版</strong></a> ·
  <a href="docs/README.md">使用指南</a> ·
  <a href="examples/README.md">示例与开发指令</a> ·
  <a href="docs/release-notes-1.4.0.md">1.4.0 更新说明</a> ·
  <a href="https://github.com/CheeseFox259/Char/issues">反馈</a>
</p>

---

Char 是一个本地运行的 macOS 桌宠，把多个 AI Agent 工作端的实时注意力汇集到桌面。Agent 提问、请求审批、轮次结束或遇到异常时，对应工作端的注意力气泡会提醒你。

你可以在展开的**魔法气泡**中直接完成问卷、短回复或命令审批；也可以点击气泡直达原生会话，处理完按 **`Ctrl+B` 回城**（或按 **`Ctrl+Shift+B` 唤起快速指挥环**），回到离开前的往返起点。你继续使用原来的 Agent 客户端，Char 负责提醒、就地交互、跳转与返回。

<p align="center"><img src="docs/assets/companion-demo.png" width="520" alt="Char 桌宠与 Claude、Codex、pi、Kimi 四个图标气泡" /></p>

<p align="center">Claude Code · Codex · Kimi · DeepSeek · pi · Antigravity · MiniMax</p>

## 核心体验

- **跨端状态一眼可见。** 按工作端聚合注意力气泡（CLI 自动叠加终端角标），支持在途请求同步、停顿过滤与**交互 / 异常 / 轮次结束分级免打扰**。
- **魔法气泡就地回答与审批。** 默认开启；气泡平滑延展为毛玻璃圆角窗口，直接完成工具/命令审批、单选/多选问卷或短回复，支持同工作端连续作答，也可一键“进入 Agent”即时交回原生界面。
- **处理完一键回城（`Ctrl+B`）。** 连续查看多个 Agent 仍保留首次往返起点（可选最近起点或**钉住固定起点**）；任意普通应用免配置支持应用级回城，Tabbit 浏览器与 VS Code 支持精准标签级回城。
- **多屏丝滑跟随与 ProMotion 动画。** 桌面悬浮或四边探头，意图感知跨屏切换（点击/激活零驻留跟随，兼容 macOS 原生双屏全屏）；macOS 14+ 支持 `60–120Hz` ProMotion `CADisplayLink` 与 250 档分层视线跟随。
- **模块化外观与内置「菲比 v3.0」。** 开箱内置《鸣潮》菲比三主题分层形象（日光 / 月夜 / 菲比啾比）；支持桌宠、气泡、粒子、音效、脚本、图标**六槽位跨包混搭**与 `.charpreset.zip` 外观预设一键导入导出。
- **免编译插件生态与纯本地隐私。** 支持将 `.charintegration` / `.charpet` / `.charpreset`（目录或 `.zip`）直接拖入设置窗口导入；不调用模型、不发送遥测，普通气泡仅展示图标与计数，展开魔法气泡时才呈现当前请求内容。

## 安装与三步上手

支持 **macOS 13+、Apple Silicon 和 Intel（Universal）**。

1. 从 [Release](https://github.com/CheeseFox259/Char/releases/latest) 下载 `Char-1.4.0-macos-universal.dmg`，将 **Char.app 拖入“应用程序”**；也可下载 ZIP 解压安装。
2. 打开 Char，从状态栏图标或桌宠右键菜单进入设置，在 **Agent 插件** 中启用所需客户端（有安装按钮的插件可点击卡片横幅上的 **立即安装集成** 并重载客户端）。
3. **点击气泡 / 在魔法气泡内处理 → `Ctrl+B` 回城**（右键气泡可忽略提醒；`Ctrl+Shift+B` 唤起快速指挥环）。

> macOS 发行包目前采用 ad hoc 签名、未经 Apple 公证，首次启动可能需要在 Finder 中右键应用选择“打开”。遇到首次启动、辅助功能或自动化权限问题，请查看 [安装指南](docs/macos-release.md)。

## 支持的客户端

| 客户端 | 分发方式 | 监控与魔法气泡能力 | 指南 |
| --- | --- | --- | --- |
| Claude Code | 内置（`0.2.0`） | 实时监控、斜杠命令介入识别、工具审批 + `AskUserQuestion` 问卷魔法气泡 | [Claude 指南](integrations/claude/README.md) |
| Codex CLI | 内置（`0.2.0`） | 按 `session_meta` 过滤本地根会话、`PermissionRequest` 命令/工具审批魔法气泡 | [Codex CLI 指南](integrations/codex/README.md) |
| Codex Desktop | 内置（`0.7.1`） | 实时监控、在途请求同步、问卷/短回复/审批魔法气泡 | [接入说明](docs/observation-integration.md) |
| Kimi CLI / Kimi Code App | 内置（`0.3.0`） | 实时监控、KAP 1.0.0 审批与问卷魔法气泡 | [Kimi 指南](integrations/kimi/README.md) |
| DeepSeek Harness Desktop | 内置（`1.1.0`） | 实时监控、Cordis 审批/问卷/短回复魔法气泡 | [DeepSeek 指南](integrations/deepseek/README.md) |
| pi | 内置（`0.3.3`） | 实时监控、审批与 `custom` 问卷魔法气泡扩展 | [pi 指南](integrations/pi/README.md) |
| Antigravity CLI (`agy`) / Desktop | 示例包导入（`0.2.1`） | 运行、轮次结束/失败、`ask_question` 提醒与 Warp 精确跳转 | [Antigravity 指南](integrations/antigravity/README.md) |
| MiniMax Code CLI / Desktop | 示例包导入 | 监控、提醒与客户端集成示例 | [MiniMax 指南](examples/integrations/minimax-code/README.md) |
| 其他客户端 | 自行制作导入 | 零依赖 Python / Node 插件 SDK，免重编译接入 | [插件开发指南](docs/plugin-development.md) |

- **终端与精准回城**：CLI 精准跳转支持 **Warp** 和 **Warp + tmux**。普通应用（微信、浏览器、文档工具等）无需插件即可使用应用级回城；**Tabbit 浏览器**与 **VS Code** 可在 **设置 → 回城与快捷键** 开启精准标签级回城。详见 [回城指南](docs/attention-trip.md) 与 [提醒类型](docs/signal-feasibility.md)。
- **魔法气泡边界**：仅在插件具备可靠请求身份、提交与原生接收确认时展开就地反馈；关闭即丢弃输入，点击“进入 Agent”或发生异常时立即释放同步 Hook 并切回原生会话。各客户端真实支持范围见 [原生交互能力记录](docs/native-interaction-capabilities.md) 与 [能力缺口](docs/plugin-feedback-gaps.md)。
- **已查看与会话入口**：无提醒时点击气泡，单个运行会话直达、多个会话展开选择；有提醒仍优先直达。应用在前台或 Agent 自行继续运行不会被视为已查看。

<details>
<summary>开发版入口：Lounge (Cuckoo) 远程 / 多端桥接</summary>

如需接入 Lounge Cuckoo 管理的远程/多端 Agent 会话，当前为**开发版**入口（不提供 GUI 设置）。不要使用 `open -a Char` 传递环境变量（LaunchServices 不会可靠转发 shell 环境），请从 Lounge 源码脚本或 shell 直接启动二进制：

- **推荐体验入口（Lounge 源码目录）**：在两个终端依次运行 `tools/lounge-test open <试用ID>` 与 `tools/lounge-test char <同一试用ID>`。
- **手工启动**：
  ```bash
  swift build --product Char
  CHAR_LOUNGE_BRIDGE=/path/to/Agent_Lounge/tools/cuckoo-char "$(swift build --show-bin-path)/Char"
  ```
- 未设置 `CHAR_LOUNGE_BRIDGE` 时完全禁用；启用时注入 `LOUNGE_CUCKOO_LIVE_ONLY=1` 仅接管在线 daemon，以像素风格气泡展示（点击降级跳转，支持 `Ctrl+B` 回城，`list` 失败按 `4 → 8 → 16 → 30 秒` 指数退避）。
- 验证命令：`swift run char-core-checks` 与 `"$(swift build --show-bin-path)/Char" --smoke --lounge-check`（配置 `CHAR_LOUNGE_BRIDGE` 后可用 `--lounge-live-check`）。

</details>

## 模块化外观、内置菲比与预设混搭

<p align="center"><img src="docs/assets/feibi-companion-demo.png" width="520" alt="菲比形象与 Claude、Codex、pi、Kimi 四个图标气泡" /></p>

`schemaVersion: 3` 外观系统将形象拆分为六个独立槽位：**桌宠本体**（逐帧序列或 Sprite Sheet）、**气泡皮肤**、**粒子与视觉特效**、**音效与语音池**、**交互脚本**、**软件图标**。

- **开箱内置「菲比 · Phoebe（`v3.0.0`）」**：无需手动导入，在 **设置 → 外观与预设** 选中即可启用。提供**圣祈凝辉·日光**、**星海晚祷·月夜**、**菲比啾比·团子**三套主题，15 组动作、无缝面部遮罩与九向转头、夏弥尔星眸跟随、镜之环主气泡与 `+N` 折叠泡、8 触发粒子、18 条语音 + 2 条水晶微音及 0.9s 双击 `chupi` 团子摇彩蛋。详见 [菲比说明](examples/appearance/feibi/README.md) 与 [验收步骤](examples/appearance/feibi/USER-ACCEPTANCE.md)。
- **六槽位混搭与预设分享**：可将不同形象包的桌宠、气泡、粒子和语音自由组合，为 8 类事件绑定自定义随机语音池，并一键导出包含所有依赖与音频的自包含 **`.charpreset.zip`** 跨机分享。
- **制作自己的角色**：把参考图与需求交给开发助手，让它读取 [examples/appearance/AGENTS.md](examples/appearance/AGENTS.md)。详见 [制作指南](docs/appearance-development.md) 与 [可自定义范围](docs/appearance-customization.md)。

> `Char-1.4.0-examples.zip` 包含 MiniMax CLI / Desktop 与 Antigravity CLI / Desktop 可导入包及菲比许可说明；菲比形象已随 `Char.app` 内置。软件图标同步若影响辅助功能信任，按 [安装指南](docs/macos-release.md) 重新授权即可。

## 七分区设置速览

从状态栏图标或桌宠右键菜单打开设置，全部修改即时生效并保存：

| 设置分区 | 可调整内容 |
| --- | --- |
| 通用 | 语言（中文 / English）、登录时启动、桌宠位置（桌面 / 四边探头）与大小（36–88 pt） |
| 外观与预设 | 内置/导入形象选择、主题切换、六槽位跨包混搭、气泡距离（8–72 pt）与数量上限（自动或 2–12）、`.charpreset.zip` 预设导入导出 |
| 音效与语音 | 全局静音、提醒音与 8 类事件自定义随机语音池、音量与冷却控制 |
| Agent 插件 | 内置与第三方插件的拖拽导入、启停、可视化参数配置、内联一键安装集成、诊断日志与删除 |
| 注意力与魔法气泡 | 魔法气泡开关、停顿过滤时间（默认 10 秒）、交互 / 异常 / 轮次结束分级免打扰策略 |
| 回城与快捷键 | 首次 / 最近起点或不记录起点、钉住固定起点、应用级起点、Hold 宽限期、`Ctrl+B` / `Ctrl+Shift+B` 快速指挥环、Tabbit / VS Code 精准回城增强 |
| 性能与诊断 | 实时与平均 CPU、physical footprint / RSS 采样、缓存明细与桌宠通知时间线 |

手动设置的**气泡距离和数量上限优先于形象偏好**；距离点“重置”、数量选“自动”即可恢复形象默认值。“当前布局容量”会随桌宠大小、距离和放置方式动态计算，超出容量时自动折叠为 `+N` 入口并支持滚轮切换。

## 接入新软件与扩展开发

不用自己手写胶水代码——让开发助手读取对应的开发指令，描述软件名称与需求即可交付可导入包：

| 制作目标 | 开发指令入口 | 参考示例 |
| --- | --- | --- |
| 接入新客户端（监控 / 魔法气泡 / 跳转 / 回城 / 安装维护） | [examples/integrations/AGENTS.md](examples/integrations/AGENTS.md) | [MiniMax CLI/Desktop](examples/integrations/minimax-code/README.md) · [Antigravity](integrations/antigravity/README.md) |
| 制作角色、动作、主题、气泡皮肤、粒子与音效 | [examples/appearance/AGENTS.md](examples/appearance/AGENTS.md) | [菲比 v3.0](examples/appearance/feibi/README.md) |
| 调整已有内置客户端的名称、图标与目标终端 | [examples/configuration/AGENTS.md](examples/configuration/AGENTS.md) | [示例总览](examples/README.md) |

详细契约与零依赖 Python / Node SDK 见 [插件开发指南](docs/plugin-development.md) 与 [气泡反馈指南](docs/plugin-inline-feedback.md)。第三方插件会运行本机代码，请仅导入可信来源。

## 性能与资源占用

内置客户端共用原生观察器，不额外常驻多余进程；跨屏焦点查询在 AX 边界命中时惰性跳过全量窗口枚举；形象包采用 `.validated-stamps.json` 与 PNG `IHDR` CRC32 快速启动校验、预乘 sRGB BGRA8 解码、Sprite Sheet 瞬态复用及静息缓存自动修剪。

| 隔离测量场景（Release `--memory-check`，macOS arm64） | 启动 / 均值 footprint | 备注 |
| --- | ---: | --- |
| 启动完成（内置菲比 `88pt` 右探头 / `30fps` / 7 工作端） | `34.6 MiB` | `init.begin → init.complete` 约 `6.6 ms` |
| 静息（`idle`） | `44.8 MiB` | 离屏合成 `0` 次 |
| 视线跟随（`gaze`，250 档分层高精度） | `46.9 MiB` | `60–120Hz CADisplayLink`（macOS 14+） |

打开 **设置 → 性能与诊断**（见 [性能面板说明](docs/performance-dashboard.md)）可随时采样当前进程的 CPU、physical footprint、RSS 与独立缓存明细。完整测量条件与历史基线见 [性能说明](docs/performance.md)。

## 参与项目与许可

欢迎提交 Issue、插件、形象包与改进建议。开发环境与构建流程见 [贡献指南](CONTRIBUTING.md)，技术架构见 [实现架构](docs/architecture.md)，安全策略见 [SECURITY.md](SECURITY.md)，Windows 评估见 [平台评估](docs/windows-feasibility.md)。

- 源码许可：[MIT](LICENSE) © 2026 CheeseFox。客户端名称、图标与角色素材权利归各自权利人。
- 菲比语音来自 [Genius-Society/phoebe_chubby](https://github.com/Genius-Society/phoebe_chubby)，遵循 [CC BY-NC-SA 4.0](https://github.com/Genius-Society/phoebe_chubby/blob/main/LICENSE)；素材来源与许可见 [菲比素材说明](examples/appearance/feibi/ASSET-NOTICES.md)。
- 最新发行版本：**Char 1.4.0** — [更新说明](docs/release-notes-1.4.0.md) · [安装与发布](docs/macos-release.md)。
