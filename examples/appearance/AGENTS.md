# Char 外观模块包与预设开发指令

根据当前用户的角色、风格、参考和需求制作免编译可导入的 `.charpet`（或 `.charpet.zip` / `.charpreset.zip`）。不预设造型，不将示例方块作为交付。目标是完成开发与基本验收，最后给用户完整 GUI 步骤，由用户验收实际使用。

## 1. 从这里开始

本文件上两级目录为 SDK 根，含 `Package.swift`；独立项目使用用户给出的 SDK 路径。首先阅读 SDK 根的 `docs/appearance-development.md`、`docs/pet-skin-format.md` 与 `docs/appearance-api.md`（完整 `schemaVersion: 3` 六模块字段、粒子发射器、计龄曲线、混搭预设、默认值与预算都在这里）。不遍历宿主 `Sources` 或历史会话；仅文档无法解释的具体契约缺口才定点查源码并报告宿主问题，包开发不修改 Char。

默认工作区 `Resources/Skins/<形象或模块slug>-work/`，用户指定独立目录则采用该目录。固定 SDK 根、工作区和输出绝对路径；参考、生成器、预览/报告留在工作区，最终包（及可选 `.zip`）输出到工作区 `packages/`。重建脚本从任意当前目录调用都产生相同包。

## 2. 最短制作路线（全能包与单项包通用）

1. **按需选择模块（`schemaVersion: 3`）**：
   - 若用户仅需定制某一部分（如单独制作气泡皮肤包、粒子特效包、语音包或图标包），在 `modules` 中**只声明对应模块**（`bubbles` / `effects` / `sounds` / `behavior` / `icon`），不要伪造无意义的桌宠动作帧。
   - 若需求包含桌宠角色，声明 `modules.pet`：先完成透明基准图和短 `idle`，在棋盘/黑/白背景及 `36 / 48 / 88 pt` 下检查，确认无误后再扩展七组基础动作（`idle`、`press`、`return`、`depart`、`arrive`、`edgePeek`、`edgeHide`）及自定义表情动作。若原画不希望叠加宿主默认的 `4.8s` 场景呼吸浮动，可设 `modules.effects.hostIdleMotion = false`。
2. **四边姿态与贴边染色柔光**：共用底边资源由宿主自动转向四边；独立每边美术在 `modules.pet.variants` 覆盖 `clips / anchor / rotation / mirrorX`，配合 `behavior.edgeInset` 预演真实裁切；需要边缘氛围时配置 `modules.effects.edgeBoundary`（支持自定义主题 `color`）或 `edgeAmbient` 粒子。
3. **原生分层跟随与同帧同步**：需要眼神跟随/八向转头时，分离底图与 `tracking` 的 `head` / `eyes`（含 `clipRegion` 眼眶遮罩）；身体有缩放/旋转/位移/渐隐时，用等长 `trackingFrames` 同步正向仿射 `transform`、连续半透明 `opacity (0…1)` 及 `tracking.states` 表情状态（闭眼状态清空虹膜层防双影）。
4. **气泡、声明式粒子、音效与脚本**：
   - 气泡皮肤（`modules.bubbles`）按需定制 `shell`、`overflowShell`（`+N` 折叠泡）、`cliBadge`、`statusColors`、字体与 `aging` 放大曲线。
   - 视觉与粒子特效（`modules.effects`）按需定制悬停果冻、破碎网格、轨道曲线与 `particles`（`petClick`、`bubbleShatter`、`attentionNotified`、`returnHome`、`edgeAmbient` 等触发器，支持 `32–256px` RGBA 粒子贴图或内置 `spark / circle / star / ring`）。
   - 音效（`modules.sounds`）优先保留宿主 Core Audio 原生支持的音频（≤ `60s` / `8 MiB`，最多 48 组、每组 1–24 随机池），通过 `soundBindings` 绑定提醒与互动事件。
   - 优先使用声明式 `bindings`；确需条件/状态去重时编写同步 `onEvent(event)` 脚本（≤ `128 KiB`，0.5s 预算，最多返回 16 个 Char 动作，无外部命令/文件/网络）。

## 3. 最少但有效的基本验收

按 `docs/plugin-basic-acceptance.md` 外观分支对最终目录或 `.zip` 执行生产校验：

```sh
swift run --package-path <SDK根> char-package-check skin <绝对包或zip路径>
```

（若交付自包含混搭预设包，执行 `char-package-check preset <绝对preset或zip路径>`。）

核算所有唯一 PNG 裸 RGBA 像素总量（≤ `16,777,216` 像素，完整角色包目标 ≤ `32 MiB` 裸 RGBA），优先共享未改变的身体帧、头眼层与主题资源。检查透明底、动作首尾衔接、跟随无双影及小尺寸辨识度。

## 4. 交付即进入用户验收

按 `docs/plugin-user-acceptance.md` 外观分支生成填好实际路径的 `USER-ACCEPTANCE.md`，最终回复直接给完整 GUI 步骤：
- 打开「设置 → 桌宠与交互 → 导入形象或预设…」，直接选择交付的 `.charpet` / `.charpreset` 目录或免解压 `.zip`（同 ID 更新直接覆盖，无需先删旧包）→ 脚本确认（若有）→ 检查主形象或「模块化槽位混搭」单独挂载效果 → 验证动作/跟随/气泡/粒子特效/音效/贴边与 Reduce Motion → 按需在「细粒度单项微调」做个人微调并「保存为预设…」→ 删除包验证回退恢复。

使用宿主 [性能面板](../../docs/performance-dashboard.md) 做 GUI 性能验收：解码缓存按实际混搭生效的模块包独立归因，脚本 helper 独立测量 `physical footprint`。默认由用户完成真实验收，不为给说明而擅自打开或改动用户运行中的宿主环境。
