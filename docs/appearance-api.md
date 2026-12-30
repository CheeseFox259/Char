# Char 外观能力与预设 API（schemaVersion 3）

所有模块化外观包均使用 **`schemaVersion: 3`**（导入 `schemaVersion: 2` 旧包时由宿主自动无损迁移至 v3），无需重新编译 Char 即可直接导入目录或 `.zip` 使用。基础字段与像素预算见 [基础格式](pet-skin-format.md)。

## 六大模块槽位与解析优先级

v3 清单由 `modules` 承载 6 个正交槽位，包作者可按需实现其中任意一个或多个模块（例如制作**纯气泡皮肤包**、**纯粒子特效包**、**纯语音包**或**完整角色包**）：

- `modules.pet`：桌宠画布、锚点、七组基础动作及额外动作、`loopingClips`、五种放置变体 `variants`、分层鼠标跟随 `tracking`、不规则命中区 `hitRegions`。
- `modules.bubbles`：气泡外壳 `shell`、`+N` 折叠汇总泡外壳 `overflowShell`、CLI 终端角标 `cliBadge`、5 类状态色 `statusColors`、系统字体 `fontName`/`fontSize`、等待计龄放大曲线 `aging`。
- `modules.effects`：气泡悬停轮廓与果冻振幅、破碎网格与飞散参数、轨道轮换曲线、彩色贴边边界光 `edgeBoundary`、宿主默认呼吸微动开关 `hostIdleMotion`、声明式粒子发射器 `particles`。
- `modules.sounds`：最多 48 组单文件或随机池音效 `sounds`，以及 8 类交互/提醒语义绑定 `soundBindings`。
- `modules.behavior`：点击/回城/拖拽/轨道几何偏好 `behavior`、声明式事件动作映射 `bindings`、隔离进程 JavaScriptCore 脚本 `script`。
- `modules.icon`：独立应用与状态栏静态图标 `appIcon`。

**主题与跨包合成优先级**：
1. **单包内解析**：`modules.<slot>` → `variants[placement]`（`pet` 槽位） → `themes[activeTheme].<slot>` → `themes[activeTheme].pet.variants[placement]`。`bubbles`、`effects`、`sounds` 在主题内按非空字段增量合并，`clips` 按动作名合并。
2. **跨包槽位混搭与 UI 微调合成（`AppearanceComposer`）**：
   `设置面板细粒度微调覆写 (AppearanceOverrides)` > `该槽位显式选定包及子主题` > `主桌宠槽位包对应模块（当副槽位处于默认“跟随主形象”时）` > `宿主原生默认`。

```json
{
  "schemaVersion": 3,
  "id": "studio.neon-bubbles",
  "name": "Neon Bubble Pack",
  "modules": {
    "bubbles": {
      "shell": "bubbles/shell.png",
      "overflowShell": "bubbles/overflow.png",
      "cliBadge": "bubbles/cli.png",
      "statusColors": { "interaction": "#5BC0FF", "issue": "#FF647C", "ended": "#4CD995" },
      "fontName": "Menlo",
      "fontSize": 11,
      "aging": { "enabled": true, "maxScale": 1.65, "duration": 240, "curve": "spring" }
    }
  }
}
```

## 鼠标跟随与分层动画同步

### Sprite Sheet 精灵表动画（`sheet`）

除逐帧 PNG 列表 `frames` 外，任意 `clips.<name>` 均可直接引用单张网格精灵表（与 `frames` 二选一），大幅简化 Aseprite / Spine / Live2D 导出的帧管理：

```json
{
  "fps": 24,
  "sheet": "sheets/idle.png",
  "columns": 6,
  "rows": 2,
  "frameCount": 10
}
```

- `sheet`：精灵表 PNG 相对路径，图片像素尺寸须严格等于 `(columns × canvasSize.width, rows × canvasSize.height)`（单边 ≤ `4096`）。
- `columns` / `rows`：列数与行数（各 `1…64`）；`frameCount`：实际有效帧数（默认 `columns × rows`，范围 `2…120` 且 `≤ columns × rows`），按从左到右、从上到下行主序切分缓存。仍可与等长 `trackingFrames` 配合同步眼神/头部变换。

### 原生鼠标跟随（`modules.pet.tracking`）

`tracking` 使用透明 PNG 叠加在移除对应五官的基础身体帧上；所有 `rect`、`clipRegion` 与 `hitRegions` 均采用**完整画布左上角归一化坐标**（`0…1`，`shape` 为 `"rect"` 或 `"ellipse"`）：

- `head`：最多 9 方向（`center` 必需，`n/ne/e/se/s/sw/w/nw` 可选，方向阈值 `±0.25`）。
- `eyes`：最多 8 层，`travelX/travelY` 范围 `0…0.15`（默认 `0.025`），可选 `clipRegion` 在固定眼眶内裁切移动瞳孔。
- `states`：最多 16 组命名表情层组合（如 `blink` 使用无虹膜闭眼头图并将 `eyes` 置 `[]`）。

### 分层动画的同帧同步（`trackingFrames`）

当身体帧有呼吸缩放、旋转、位移或半透明渐隐时，在动作对象内声明与 `frames` 等长的 `trackingFrames`：

```json
{
  "fps": 30,
  "frames": ["body/a.png", "body/b.png"],
  "trackingFrames": [
    { "transform": [1, 0, 0, 1, 0, 0], "opacity": 1 },
    { "transform": [1.04, 0, 0, 0.96, -0.02, 0.03], "opacity": 0.65, "state": "blink" }
  ]
}
```

- `transform`：正向仿射 `[a, b, c, d, tx, ty]`（各分量绝对值 ≤ `4`）。
- `opacity`：`0…1`（默认 `1`），`CALayer` 实时图层与光栅缓存路径均按连续半透明同步绘制，`0` 时隐藏跟随层防止迁移末帧残留。
- `state`：切换当前姿态 `tracking.states` 中的命名头眼状态。

## 气泡皮肤与计龄放大曲线（`modules.bubbles`）

Agent 中心官方图标由集成插件（`.charintegration`）提供，气泡皮肤负责外壳、汇总泡、角标与等待放大节奏：

| 字段 | 类型 / 范围 / 默认 |
| --- | --- |
| `shell` | 透明 PNG 路径，44pt 主气泡与魔法气泡九宫格拉伸底壳 |
| `overflowShell` | 可选透明 PNG 路径，定制超出容量时的 `+N` 折叠汇总泡底壳（省略时回退 `shell` 或默认玻璃壳） |
| `cliBadge` | 可选透明 PNG 路径，替换 CLI 终端左上角标记 |
| `statusColors` | `pending` / `running` / `issue` / `interaction` / `ended` → `#RRGGBB` 或 `#RRGGBBAA` |
| `fontName` / `fontSize` | 本机已安装字体 PostScript 名（≤ 80 字符，缺失回退等宽数字系统字体）/ 字号 `8…14`（默认 `10`） |
| `aging.enabled` | `true/false`，默认 `true`；是否随未查看等待时间放大视觉气泡 |
| `aging.maxScale` | `1.0…2.0`，默认 `1.5`（44pt 最高放大至 `44 × maxScale` pt） |
| `aging.duration` | `30…900` 秒，默认 `300` 秒 |
| `aging.curve` | `"easeOut"`（默认三次缓出）、`"linear"` 或 `"spring"` |

此外，用户或集成插件仍可通过每-Agent `bubbleVisualStyle`（`"standard"` / `"pixel"`）单独启用 `22×22` 网格最近邻像素化渲染。

## 视觉动效、染色边界光与声明式粒子系统（`modules.effects`）

### 悬停、破碎、轨道与宿主微动控制

| 字段 | 类型 / 范围 / 默认 |
| --- | --- |
| `hostIdleMotion` | `true/false`，默认 `true`；设为 `false` 时关闭宿主默认的 `4.8s` 场景呼吸浮动与摇摆，100% 忠实呈现原画帧 |
| `hoverColor` / `hoverGlow` | 悬停轮廓色（`#RRGGBB[AA]`）/ 白色边缘光透明度 `0…0.5`（默认 `0.16`） |
| `hoverAmplitude` / `hoverDuration` | 果冻形变幅度 `0…0.2`（默认 `0.075`）/ 周期 `0.4…4` 秒（默认 `1.6s`） |
| `shatterDivisions` | `1…4`（默认 `3`，点击/清除时裂解为 `N×N` 碎片） |
| `shatterDuration` / `shatterTravel` | `0.15…1` 秒（默认 `0.4s`）/ 飞散距离 `0…40` pt（默认 `17pt`） |
| `orbitDuration` / `orbitCurve` | `0.12…0.7` 秒（默认 `0.24s`）/ `"smooth"` 或 `"spring"` |

### 贴边边界光（`edgeBoundary`）

贴边放置时在可用桌面边缘绘制两端渐细的光线与外扩柔光，不阻挡鼠标点击：
- `color`：`#RRGGBB` 或 `#RRGGBBAA`（默认 `#FFFFFF`，可定制主题光色，如月夜蓝紫光 `#C9D4FF`）。
- `width`：`0.5…2` 倍桌宠尺寸（默认 `1.25`）；`thickness`：48pt 下 `0.5…3` pt（默认 `1.2`）；`opacity`：`0…1`（默认 `0.55`）；`glowOpacity`：`0…0.3`（默认 `0.12`）；`glowRadius`：48pt 下 `0…10` pt（默认 `4`）。

### 声明式粒子发射器（`particles`）

`particles` 为触发器名称到发射器配置对象的映射（最多 12 个），由原生 `CAEmitterLayer` 在系统合成器上渲染，自动适配 `Reduce Motion` 与窗口遮挡休眠：

- **支持的触发器键**：
  - 瞬时爆发（默认 `"mode": "burst"`）：`petClick`（点击桌宠）、`bubbleShatter`（气泡消除破碎位置）、`attentionNotified`（新提醒气泡位置）、`attentionEscalated`（二次提醒气泡位置）、`returnHome`（执行回城）。
  - 持续氛围（默认 `"mode": "continuous"`）：`petHover`（悬停桌宠期间）、`bubbleHover`（悬停气泡期间）、`edgeAmbient`（贴边落位期间沿边缘缓慢飘散）。

| 粒子字段 | 范围 / 默认与说明 |
| --- | --- |
| `image` | 可选包内安全相对 PNG 路径（`32…256` 像素 8-bit RGBA） |
| `shape` | 未提供 `image` 时使用的内置矢量粒子：`"spark"`（四芒星，默认）、`"circle"`（柔光圆）、`"star"`（五角星）、`"ring"`（光环） |
| `mode` | `"burst"` 或 `"continuous"` |
| `count` / `birthRate` | 爆发粒子数 `1…48`（默认 `10`）/ 持续每秒发射数 `0.5…30`（默认 `6`），受用户粒子密度滑块（`0%–200%`）缩放 |
| `lifetime` / `lifetimeRange` | 存活时长 `0.15…4.0` 秒（默认 `0.75`）/ 随机浮动 `0…2.0` 秒（默认 `0.2`） |
| `speed` / `speedRange` | 初速度 `0…240` pt/s / 随机浮动 `0…120` pt/s |
| `angle` / `spread` | 发射角 `-360…360` 度（默认 `90`）/ 扇形扩散角 `0…360` 度 |
| `accelerationX` / `accelerationY` | 运动学漂移加速度 `-300…300` pt/s²（实现上浮星尘或微重力下落，无刚体碰撞开销） |
| `scale` / `scaleRange` / `scaleSpeed` | 初始缩放 `0.05…2.0` / 随机范围 `0…1.0` / 每秒缩放变化 `-2.0…2.0`（默认 `-0.35`） |
| `alphaSpeed` / `spin` / `color` | 每秒透明度衰减 `-4.0…0.0`（默认 `-1.2`）/ 自转角速度 `-720…720` 度/秒 / 染色 `#RRGGBB[AA]` |

```json
{
  "particles": {
    "petClick": { "shape": "star", "mode": "burst", "count": 12, "lifetime": 0.8, "speed": 52, "color": "#FFE699" },
    "edgeAmbient": { "shape": "spark", "mode": "continuous", "birthRate": 4.5, "lifetime": 1.2, "accelerationY": 16, "color": "#B8ECFF" }
  }
}
```

## 音效与统一 8 事件语音工坊（`modules.sounds` 与设置覆写）

- `sounds`：最多 **48 个**音效 ID；支持 `wav/wave`、`aiff/aif/aifc`、`m4a`、`mp3`、`aac`、`caf`、`flac`，单文件 ≤ `8 MiB`、时长 ≤ `60` 秒。可指定单文件 `file` 或 `1…24` 条音频组成的随机池 `files`，`volume`（`0…1`）、`cooldown`（`0…60` 秒，支持 `0` 零冷却打断）。
- `soundBindings`：支持绑定全部 8 类语义事件：`interaction`（待回复/审批提醒）、`issue`（异常/限流提醒）、`ended`（轮次结束提醒）、`petClick`（点击桌宠）、`bubbleClick`（点击气泡）、`panelOpen`（展开魔法气泡/指挥环）、`returnHome`（执行回城）、`hoverEnter`（鼠标悬停桌宠）。
- **免手写 JSON 的设置语音工坊**：「设置 → 音效与语音」直接支持为全部 8 类事件导入 1–24 条本地音频组建**随机语音池**（托管存储于 `custom-sounds/<event>/`，支持单事件独立音量倍率、静音与试听），并可点击 **「导出当前音效为模块包 (.charpet.zip)…」** 一键生成标准 `schemaVersion: 3` 音效模块包。

## 行为偏好与隔离脚本（`modules.behavior`）

- `behavior`：同原有布局与点击偏好（`click`、`bubbleClick`、`returnPolicy`、`followFocus`、`edgeSnapDistance`、`edgeInset`、`collision`、`bubbleDistance`、`bubbleCapacity`、`bubbleArcDegrees`、`bubbleStartDegrees`、`bubbleClockwise`）。
- `bindings` 与 `script`：监听 13 类宿主事件（`select`、`theme`、`hoverEnter`、`hoverLeave`、`dragStart`、`dragEnd`、`click`、`attention`、`attentionNotified`、`attentionEscalated`、`spaceChanged`、`return`、`placement`）。`script`（≤ `128 KiB` UTF-8 `.js`）运行在纯净 `char-appearance-script` 子进程中，同步 `onEvent(event)` 返回最多 16 个白名单动作（`playClip`、`setTheme`、`playSound`、`setPlacement`、`returnHome`、`endHold`、`showSettings`、`visitAgent`、`ignoreAgent`、`cycleBubbles`），单次上限 `0.5s`，无文件/网络/命令接口。

## 外观预设包（`.charpreset` / `.charpreset.zip`）与创作者工具

用户可在「设置 → 外观与预设」（配备置顶交互舞台）及「设置 → 音效与语音」中任意混搭 6 个模块槽位、调整颜色/粒子/动效滑块或配置 8 事件随机语音池，随后点击 **「保存为预设…」**（支持从设置、桌宠右键菜单或状态栏菜单一键切换），也可通过 **「导出当前配置为模块包 (.charpet.zip)…」** 将自定义气泡色、特效或音效零代码导出为独立模块包。创作者开发 `.charpet` 时可在设置中 **「挂载开发目录（实时热重载）」**，保存 `manifest.json` 或替换贴图/音频后 `< 0.5s` 自动重校验刷新并叠加锚点十字准星与贴边线辅助线。

点击预设的 **「导出 (.zip)…」** 会生成自包含的 `<id>.charpreset.zip`（上限 `96 MiB`）：
- `preset.json`（`schemaVersion: 1`）：记录 6 个槽位选择、`AppearanceOverrides` 微调参数、桌宠尺寸/气泡间距/每-Agent 像素风设置及相对音频池映射（自动剥离本机绝对路径）。
- `packages/<pkg-id>.charpet/`：自动内嵌所引用的全部非内置 `.charpet` 模块包。
- `audio/<event>/`：自动内嵌全部 8 类事件的自定义随机语音池音频，消除本机路径依赖。

接收方无需预装前置包、无需解压或重新编译，直接通过「导入形象或预设…」选择 `.charpreset.zip` 即可一键完整复现。性能归因按混搭中实际生效的各模块包在 [性能面板](performance-dashboard.md) 独立计量。
