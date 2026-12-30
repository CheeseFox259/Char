# Char 形象与模块包格式（schemaVersion 3）

`.charpet` 是包含 `manifest.json` 与所引用资源的目录（或免解压 `.charpet.zip` 压缩包）。当前统一格式为 **`schemaVersion: 3`**，支持**全能角色包**与**纯单项模块包**（例如仅含气泡皮肤、仅含粒子特效或仅含音效的轻量包）。旧版 `schemaVersion: 2` 包在导入或启动扫描时会自动校验并无损迁移为 `schemaVersion: 3`。

完整可选能力、粒子特效、六槽位混搭及预设包（`.charpreset`）规范见 [外观 API](appearance-api.md)。

## Manifest（完整角色模块示例）

```json
{
  "schemaVersion": 3,
  "id": "studio.my-pet",
  "name": "My pet",
  "modules": {
    "pet": {
      "canvasSize": { "width": 128, "height": 128 },
      "anchor": { "x": 0.5, "y": 0.5 },
      "clips": {
        "idle": { "fps": 24, "frames": ["frames/idle-000.png", "frames/idle-001.png"] },
        "press": { "fps": 24, "frames": ["frames/press-000.png", "frames/press-001.png"] },
        "return": { "fps": 24, "frames": ["frames/return-000.png", "frames/return-001.png"] },
        "depart": { "fps": 24, "frames": ["frames/depart-000.png", "frames/depart-001.png"] },
        "arrive": { "fps": 24, "frames": ["frames/arrive-000.png", "frames/arrive-001.png"] },
        "edgePeek": { "fps": 24, "frames": ["frames/peek-000.png", "frames/peek-001.png"] },
        "edgeHide": { "fps": 24, "frames": ["frames/hide-000.png", "frames/hide-001.png"] }
      }
    },
    "icon": {
      "appIcon": "icon.png"
    }
  }
}
```

单项模块包（例如纯气泡皮肤包）无需包含 `modules.pet` 或七组动画，只需声明对应模块（如 `"modules": { "bubbles": { ... } }`）。可运行完整参考包见 [example.charpet](../Resources/Skins/example.charpet)。

| 字段 | 规则 |
| --- | --- |
| `schemaVersion` | 整数 `3`（导入 `2` 时自动校验并升级为 `3`；其余版本拒绝）。 |
| `id` | 2–64 个 ASCII 字符：小写字母开头，后续小写字母、数字、`.` 或 `-`，不含 `..`，不可与 `char.default` 重名。GUI 导入同 ID 包直接支持原子热覆盖更新。 |
| `name` | 去除首尾空白后非空，最多 80 字符。 |
| `author` / `version` / `license` | 可选创作者署名（≤ 120）、版本号（≤ 40）与许可证标识（≤ 120）。 |
| `description` / `preview` | 可选包说明（≤ 400）与可选预览缩略图 PNG 相对路径（`preview.png`）。 |
| `modules` | 必填对象，包含 `pet`、`bubbles`、`effects`、`sounds`、`behavior`、`icon` 中的**至少一项非空模块**。 |
| `modules.pet.canvasSize` | 整数宽高，各 `32–512` 像素；逐帧 PNG 需匹配该尺寸，Sprite Sheet 精灵表宽高须分别为 `columns × width` 与 `rows × height`。 |
| `modules.pet.anchor` | 左上角起算的归一化坐标 `[0, 1]`，渲染器将该锚点对齐桌宠中心。 |
| `modules.pet.clips` | 声明 `pet` 模块时必须提供上述 7 组基础动作，可额外声明英文标识动作；每组 `2–120` 帧、`1–60` fps；既可使用逐帧数组 `frames`，也可使用单张精灵表 `{"sheet":"sheets/idle.png","columns":6,"rows":2,"frameCount":12,"fps":24}`；全包帧引用总数 ≤ `2048`。 |
| `modules.icon.appIcon` | 可选安全相对 PNG 路径，正方形 `128 / 256 / 512 / 1024` 像素（推荐 `1024`），独立于帧画布。省略且含 `pet` 模块时自动由 `edgePeek` 末帧派生右探边图标。 |

## 资源与归档限制

- 图片资源支持 **8-bit RGBA、24-bit RGB、8-bit 索引调色板（Aseprite 像素画直出）、灰度及 16-bit 静态单图 PNG**（宿主解码层自动归一化为 8-bit 预乘 RGBA sRGB）；仅拒绝多帧 APNG 或损坏文件。
- 单张 PNG ≤ `4 MiB`（单边 ≤ `4096px` 以容纳 Sprite Sheet），`manifest.json` ≤ `128 KiB`，整个 `.charpet`（目录或解压后 `.zip`）≤ `64 MiB`、目录项 ≤ `2200`，**所有唯一 PNG 总像素 ≤ `16,777,216`（16 MP）**。
- 包内除 `manifest.json` 及被清单引用的资源外，根目录允许携带白名单说明与版权文件（`README.md`、`LICENSE*`、`NOTICE*`、`ASSET-NOTICES.md`）；仍禁止其他未引用杂项文件、符号链接、绝对路径或 `..` 路径穿越。
- 用户在「设置 → 外观与预设」中可直接选择 `.charpet` / `.charpreset` 目录或 **`.zip` 压缩包**（亦支持直接拖入设置窗口或双击打开），还可通过「导出当前配置为模块包…」零代码生成可分享的 `.charpet.zip`，或挂载本地开发目录开启 `< 0.5s` **实时热重载预览**。

## 动画、分层同步与软件图标

`idle` 及 `modules.pet.loopingClips` 中的动作循环播放，其余动作播放一次后停在末帧并由宿主切回 `idle`。分层形象可通过 `trackingFrames` 的正向仿射 `transform`、连续半透明 `opacity (0…1)` 与 `state` 同帧同步身体、头部、瞳孔与表情（详见 [外观 API](appearance-api.md#分层动画的同帧同步)）。若原画不希望叠加宿主默认的 `4.8s` 场景呼吸浮动，可在 `modules.effects` 中声明 `"hostIdleMotion": false`。

选中形象、单独更换「软件图标」槽位或切换主题时，会立即更新运行中 Dock 图标、状态栏图标与设置预览，并通过暂存重签事务同步可写 ad hoc 安装包的 Finder / Launchpad 图标（切回默认或删除包自动无损还原）。

开发流程见 [appearance-development.md](appearance-development.md)，提示词模板见 [development-prompts.md](development-prompts.md)。使用以下命令校验目录或 `.zip` 包：

```sh
swift run char-package-check skin /absolute/path/your.charpet
swift run char-package-check preset /absolute/path/your.charpreset.zip
```
