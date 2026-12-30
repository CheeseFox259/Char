# 外观模块包与预设开发指南

Char 的免编译外观体系支持两类分发物：
- **外观包（`.charpet` 或 `.charpet.zip`，`schemaVersion: 3`）**：既可以是包含桌宠、气泡、粒子特效、音效、脚本和图标的**全能角色包**，也可以是只包含其中一项或几项的**轻量单项模块包**（例如纯气泡皮肤包、纯粒子特效包、纯语音包）。旧版 `schemaVersion: 2` 包在导入时由宿主自动迁移至 v3。
- **外观预设包（`.charpreset` 或 `.charpreset.zip`，`schemaVersion: 1`）**：将用户在设置中跨包混搭的 6 个槽位、细粒度微调参数及自定义音频一键打包为自包含归档，分享给其他用户直接导入复现。

先读本文制作流程，再按 [完整 API](appearance-api.md) 选用所需模块。

## 开发流程

1. **按需求选择模块范围**：
   - 若用户只需要一套新气泡皮肤、粒子特效或语音包，**仅声明对应的 `modules.bubbles`、`modules.effects` 或 `modules.sounds`**，无需绘制桌宠七组动作帧。
   - 若制作新桌宠角色，声明 `modules.pet`（及可选 `modules.icon` 等）：先完成透明基准图与短 `idle`，在棋盘/黑/白背景及 `36 / 48 / 88 pt` 下检查轮廓，再扩展 `idle`、`press`、`return`、`depart`、`arrive`、`edgePeek`、`edgeHide` 七组动作。坐标锚点以左上角为 `(0, 0)`，默认 `(0.5, 0.5)`。
2. **控制画布与资源预算**：
   - 帧画布 `32–512` 像素（推荐 `128×128` 或 `192×192`），粒子贴图 `32–256` 像素，静态 `appIcon` 正方形 `128 / 256 / 512 / 1024` 像素（推荐 `1024`），全部必须为单图 **8-bit RGBA PNG**。
   - 单 PNG ≤ `4 MiB`，`manifest.json` ≤ `128 KiB`，整包 ≤ `64 MiB`，目录项 ≤ `2200`，帧引用 ≤ `2048`，**所有唯一 PNG 总像素 ≤ `16,777,216`（16 MP）**。优先跨动作和跨主题复用未变化的静止帧与图层。
3. **按需叠加进阶表现**：
   - **四边姿态与染色边界光**：通用底边素材自动按左 `-90°`、右 `+90°`、上 `180°` 旋转；独立每边美术通过 `variants` 指定 `rotation: 0`、`anchor` 或 `mirrorX`，配合 `edgeInset` 控制露出比例，并可在 `modules.effects.edgeBoundary` 配置带主题 `color` 的贴边柔光。
   - **分层鼠标跟随与连续半透明**：分离底图与 `tracking` 的 `head`/`eyes` 图层；身体变形或渐隐时使用 `trackingFrames` 同步仿射矩阵、`opacity (0…1)` 和 `tracking.states` 表情状态。若不希望叠加宿主默认的 `4.8s` 场景呼吸浮动，设置 `modules.effects.hostIdleMotion = false`。
   - **气泡与粒子特效**：在 `modules.bubbles` 提供 `shell`、`overflowShell`（`+N` 折叠泡）、`cliBadge`、`statusColors` 与 `aging` 放大曲线；在 `modules.effects.particles` 为 `petClick`、`bubbleShatter`、`attentionNotified`、`returnHome`、`edgeAmbient` 等触发器配置贴图或内置星光粒子。
   - **音效与事件脚本**：音频使用系统 Core Audio 原生支持的格式（≤ `60s` / `8 MiB`），优先用 `soundBindings` 与声明式 `bindings`；仅在需要状态去重或条件记忆时编写纯净同步 `onEvent(event)` 脚本。
4. **生产校验与免解压分发**：
   - 使用 `char-package-check` 校验生成的目录或 `.zip` 包：
     ~~~sh
     swift run --package-path /absolute/path/Char char-package-check skin /absolute/path/your.charpet
     swift run --package-path /absolute/path/Char char-package-check skin /absolute/path/your.charpet.zip
     swift run --package-path /absolute/path/Char char-package-check preset /absolute/path/your.charpreset.zip
     ~~~
   - 可直接分发 `.charpet` 目录或 `.zip` 压缩包；用户在「设置 → 桌宠与交互 → 导入形象或预设…」中可直接选择 `.zip` 免解压导入，同 ID 包重导会自动执行原子热覆盖更新。

完整基础帧参考包见 [example.charpet](../Resources/Skins/example.charpet)，分层跟随、双主题、语音池与星光粒子的完整标杆见 [菲比](../examples/appearance/feibi/README.md)，格式细节见 [pet-skin-format.md](pet-skin-format.md)，Agent 制作规范见 [通用开发指令](../examples/appearance/AGENTS.md)。

## 验收、混搭与性能口径

- 开发者离线完成 `char-package-check` 生产校验、动作循环预览与像素预算核算（见 [基本验收的外观分支](plugin-basic-acceptance.md#7-外观包数据完整动画与预算)），随后按 [用户验收交付规范](plugin-user-acceptance.md#外观包应交付的完整步骤) 给出 GUI 导入、槽位混搭/微调、预设保存与删除回退步骤。
- 用户可在不改动包文件的情况下，通过「模块化槽位混搭」将该包的气泡、特效或音效单独挂载到其他桌宠上，或用「细粒度单项微调」覆写状态色与动效参数并另存为 `.charpreset.zip`。
- 宿主维护 `16 MiB` 动画与 `2 MiB` 界面解码缓存预算（详见 [性能说明](performance.md)），跨包混搭时按实际提供资源的模块包在性能面板中独立归因；全部可自定义能力与宿主保留合同见 [外观能力范围](appearance-customization.md)。
