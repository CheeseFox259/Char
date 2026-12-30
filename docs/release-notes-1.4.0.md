# Char 1.4.0 — 全端魔法气泡、内置菲比 v3 模块化外观与 ProMotion 极速响应

版本 `1.4.0`（build `21`），macOS 13+ Universal（Apple Silicon / Intel）。

## 魔法气泡（就地反馈）套件全面内置

默认开启**魔法气泡**，注意力气泡平滑延展为毛玻璃圆角窗口，支持同工作端多条请求连续作答，也可随时点击“进入 Agent”即时释放同步 Hook 并回退原生界面。

- **Claude Code（内置 `0.2.0`）**：工具/命令审批（`PermissionRequest`）与 `AskUserQuestion` 问卷魔法气泡，支持斜杠命令介入识别与 Warp 绑定。
- **Codex CLI（内置 `0.2.0`）**：按 `session_meta` 严格过滤本地 CLI 根会话，支持 `PermissionRequest` 命令/工具审批魔法气泡。
- **Codex Desktop（内置 `0.7.1`）**：受支持的问卷、短回复与审批魔法气泡，支持在途请求同步与接收核验。
- **Kimi CLI & Kimi Code App（内置 `0.3.0`）**：KAP 1.0.0 审批与问卷魔法气泡集成。
- **DeepSeek Harness Desktop（内置 `1.1.0`）**：Cordis 审批、问卷与短回复魔法气泡集成。
- **pi（内置 `0.3.3`）**：审批与 `custom` 问卷魔法气泡扩展。

各客户端实际支持的原生交互范围与通道限制，详见 [原生交互能力记录](native-interaction-capabilities.md)、[气泡反馈指南](plugin-inline-feedback.md) 与 [能力缺口清单](plugin-feedback-gaps.md)。

## 内置「菲比 · Phoebe（v3.0.0）」与模块化外观预设

- **开箱内置 `feibi.pet`（`v3.0.0`）**：随 `Char.app` 内置于 `Contents/Resources/Skins/feibi.charpet`，包含**圣祈凝辉·日光**、**星海晚祷·月夜**、**菲比啾比·团子**三套主题，无缝高斯羽化面部遮罩、九向转头与夏弥尔星眸跟随、镜之环主气泡与 `+N` 折叠泡、8 触发衍射粒子、18 条语音 + 2 条水晶棱晶微音与双击团子摇彩蛋。支持用户导入同名包覆盖并随时恢复内置。详见 [菲比说明](../examples/appearance/feibi/README.md)。
- **`schemaVersion: 3` 六槽位混搭与外观预设**：桌宠本体（逐帧或 Sprite Sheet）、气泡皮肤、粒子特效、音效语音池、交互脚本、软件图标可跨包独立混搭；导出为自包含 `.charpreset.zip` 时自动内嵌所引用的模块包与托管音频池，支持跨机免编译导入。详见 [外观自定义范围](appearance-customization.md)。
- **拖拽直导与类型注册**：支持 `.charintegration`、`.charpet`、`.charpreset` 目录或 `.zip` 直接拖入设置窗口导入。

## 七分区侧边栏设置、注意力控制与回城增强

- 重构为「**通用、外观与预设、音效与语音、Agent 插件、注意力与魔法气泡、回城与快捷键、性能与诊断**」七分区侧边栏。
- 新增**交互 / 异常 / 轮次结束**三级免打扰策略、**钉住固定起点**、**`Ctrl+Shift+B` 快速指挥环**、8 类事件自定义随机语音池。
- 插件卡片支持可视化参数配置、运行状态诊断与内联横幅一键安装客户端集成。

## Antigravity 双端插件与零依赖插件 SDK

- 提供独立可导入的 [Antigravity CLI / Desktop 插件（`0.2.1`）](../integrations/antigravity/README.md)，随 `Char-1.4.0-examples.zip` 一并分发，支持 `agy` 与 `Antigravity.app` 的运行、轮次结束/失败与 `ask_question` 提问提醒。
- 提供零依赖 Python / Node 插件 SDK 与脚手架（`scripts/new-capability-plugin.py`），接入新客户端无需重编译 Char。

## 全链路性能、多屏切换与 ProMotion 动画升级

- **意图感知跨屏切换**：主动激活/点击驻留 `0ms`、窗口焦点变化 `100ms`、被动信号保留 `450ms` 防抖，支持 A→B→A 平滑逆转与 `≤80ms` 跨屏退场；修复 macOS 原生双屏全屏下透明 `NSToolbarFullScreenWindow` 导致的跨屏跟随异常，并在 AX 边界命中时惰性跳过全量窗口枚举（微基准耗时降低 `99.97%`）。
- **ProMotion 与渲染精度**：macOS 14+ 切换至 `CADisplayLink`（活跃 `60–120Hz`，静息按形象原生帧率渲染且取消 `24fps` 硬上限）；设置页预览帧率从 `12fps` 提升至 `15–30fps`；分层形象视线量化精度从 `20` 档提升至 `250` 档（矢量 `30` → `60` 档）。
- **启动速度与多状态内存**：引入 `.validated-stamps.json` 与 PNG `IHDR` CRC32 快速启动校验、预乘 sRGB BGRA8 解码、Sprite Sheet 瞬态复用、静息/遮挡缓存自动修剪及日志轮询 `stat` 快跳与局部 `autoreleasepool`；同机隔离 A/B 实测（`88pt / 右探头 / 30fps / 菲比`）：
  - 交互气泡展开至控件可用中位数：`310ms → 226ms`（−27.1%）。
  - `init.begin → init.complete`：`23.13ms → 6.60ms`（−71.5%）；内置菲比冷加载：`28.11ms → 15.83ms`（−43.7%）。
  - 多状态 physical footprint 均值：静息 `48.85 → 44.79 MiB`（−8.3%）、视线跟随 `54.72 → 46.89 MiB`（−14.3%）、设置页 `86.36 → 77.56 MiB`（−10.2%）、动作切换 `90.76 → 81.41 MiB`（−10.3%）；静息离屏合成 `19 → 0` 次。
  - 2048×1024（8×4）32 帧精灵图解码：`237.70ms → 139.56ms`（−41.3%）；1,001 文件空轮询 100 次：`107.18ms → 86.87ms`（−18.9%）。

详见 [性能与测量范围](performance.md)。注：开启更高帧率与 12.5× 视线精度后，`gaze`、`settings`、`actions` 阶段的 CPU 较旧版略有上升（约 +0.6～+3.1 pp）。

## 兼容、附件与验证边界

- **系统要求**：macOS 13+，Universal（Apple Silicon + Intel）；`CADisplayLink` ProMotion 在 macOS 14+ 生效，macOS 13 自动回退定时器。
- **发行附件**：`Char-1.4.0-macos-universal.dmg`、`Char-1.4.0-macos-universal.zip`、`Char-1.4.0-examples.zip`（含 MiniMax CLI/Desktop、Antigravity CLI/Desktop 可导入包及菲比素材许可说明）与 `SHA256SUMS`。
- **签名与验收边界**：发行包使用 **ad hoc 签名，未经过 Developer ID 签名或 Apple 公证**；Intel 架构为交叉编译与静态检查通过，**未做 Intel 实机运行验收**；菲比已随应用内置，更新前无需手工导入。
