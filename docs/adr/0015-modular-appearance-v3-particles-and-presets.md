# 0015：模块化外观 v3、声明式粒子特效与自包含预设包

- 日期：2026-12-29
- 状态：accepted
- 延续：[ADR 0009](0009-appearance-capabilities-and-installed-icons.md)、[ADR 0010](0010-attention-feedback-and-companion-presentation.md)。

## 背景与痛点

`schemaVersion: 2` 将桌宠七组动作、气泡底壳、动效参数、音效池、事件脚本与软件图标强绑定在单一 `selectedSkin` 包内：

1. 创作者无法发布轻量单项模块包（例如纯气泡皮肤包、纯粒子特效包或纯语音包），使用者也无法在不更换当前桌宠（含内置矢量桌宠 `char.default`）的前提下单独替换气泡皮肤或特效。
2. 调整气泡状态色、破碎网格、贴边光晕色或计龄放大曲线必须手改只读包内的 `manifest.json`，缺少宿主 UI 侧的非破坏性微调层。
3. 缺少多套混搭快照的保存、快捷切换与跨机器免编译打包分享机制，且不支持 `.zip` 直接导入或同 ID 热覆盖更新。

## 决策

### 1. 统一 `schemaVersion: 3` 模块化契约与 `v2 → v3` 自动迁移

将 `.charpet` 清单升级为统一的 `schemaVersion: 3`，顶层由 `modules` 承载六个正交能力模块：`pet`、`bubbles`、`effects`、`sounds`、`behavior`、`icon`（以及按相同子模块组织的 `themes`）。包只需声明**至少一个非空模块**；仅当声明 `modules.pet` 时才要求提供七组基础帧动画。

运行时仅维护一套 v3 合成模型。`AppearancePackageMigrator` 在启动扫描或导入旧版 `schemaVersion: 2` 包时，先执行完整 v2 严格校验，再确定性地将其拆分升级为 v3 结构落盘，保证历史包零修改可用且不污染运行时分支。

### 2. `AppearanceComposer` 六槽位合成与非破坏性微调 seam

在 `CharPlatform` 引入 `AppearanceComposer` deep module：

- `pet` 为主槽位，其余五个副槽位默认取 `.followPet`（切换完整角色包时自动联动），也可单独指定任意已安装模块包或 `.defaultBuiltIn`。
- 在槽位资源之上叠加 `AppearanceOverrides`（气泡状态色、角标字号、计龄放大曲线、宿主默认呼吸微动开关、粒子密度、悬停/破碎/轨道/染色贴边光、主音量、静音绑定与贴边轨道几何），合成唯一的 `ResolvedAppearance` 供渲染、声音、脚本与图标同步消费，解码图片缓存与脚本子进程按实际来源包 ID 独立计费归因。

### 3. 原生 `CAEmitterLayer` 声明式粒子与进阶呈现

在 `modules.effects.particles` 开放声明式粒子发射器（支持 `petClick`、`petHover`、`bubbleHover`、`bubbleShatter`、`attentionNotified`、`attentionEscalated`、`returnHome`、`edgeAmbient` 八类触发器，包内 PNG 贴图或内置几何贴图，以及运动学漂移加速度，不引入刚体物理引擎）。粒子由 WindowServer 合成器驱动，遵循 `Reduce Motion` 与窗口遮挡自动停发。同时开放 `bubbles.overflowShell`（`+N` 折叠泡外壳）、`bubbles.aging` 放大曲线、`edgeBoundary.color` 染色边界光、`effects.hostIdleMotion` 开关，并统一 `PetLayers` 与光栅合成路径的 `trackingFrames.opacity` 连续半透明绘制。

### 4. 自包含预设库（`.charpreset`）与免解压 `.zip` 归档 IO

`AppearancePresetStore` 在本机维护多套命名预设（支持设置面板、桌宠右键与状态栏菜单一键切换）。导出预设时打包为自包含 `.charpreset.zip`，自动内嵌所引用的非内置 `.charpet` 模块包与自定义提醒音频，消除本机绝对路径依赖；`AppearanceArchiveIO` 在解包前扫描 ZIP 中央目录拦截路径穿越、符号链接与体积超限，使任何免编译 Char 均可一键导入 `.charpet`、`.charpreset` 或 `.zip` 并支持同 ID 热覆盖更新。
