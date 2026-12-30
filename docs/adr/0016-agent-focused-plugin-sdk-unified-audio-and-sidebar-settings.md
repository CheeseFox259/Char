# 0016：纯净 Agent 插件目录、零依赖插件 SDK、统一 8 事件语音工坊与侧边栏设置工作台

- 日期：2026-12-30
- 状态：accepted
- 延续：[ADR 0007](0007-unified-integrations-and-free-origins.md)、[ADR 0008](0008-process-capability-plugins.md)、[ADR 0015](0015-modular-appearance-v3-particles-and-presets.md)。

## 背景与评估结论

随着魔法气泡（`interaction-v1`）与模块化外观 `schemaVersion: 3` 落地，Char 的两大核心生态与单页设置界面暴露出四类体验与工程摩擦：

1. **非 Agent 回城空壳与 Agent 插件混杂**：早期规划的微信、Safari 等零代码来源包仅声明应用身份，而宿主现已原生支持任意存活 macOS 进程的应用级回城（无需任何插件）；把微信、Tabbit、VS Code 与 AI Agent 工作端混排在插件列表中容易造成“支持监控微信消息或浏览器 AI”的误解。
2. **插件打包与开发样板门槛高**：`.charintegration` 仅支持文件夹导入（浏览器或聊天工具传输易丢失可执行位），第三方开发者需手写 JSONL v1 协议循环、`interaction-v1` 握手和幂等 Hook 合并逻辑，且设置界面把自检错误与原生信任步骤藏在微小的悬停提示里。
3. **外观素材格式严苛与双轨音频割裂**：`.charpet` 拒绝 Aseprite/Photoshop 常见的 24-bit RGB 或 8-bit 索引色 PNG、不支持 Sprite Sheet 精灵表、禁止包内携带 `README.md`/`LICENSE`；同时设置里的 3 类提醒单文件覆写（`attentionAudioPaths`）与外观包内的 8 事件随机语音池相互割裂，普通用户无法免写 JSON 为点击桌宠、回城或打开面板配置随机语音。
4. **单列长滚动设置过载**：单列 `560×680` 窗口堆叠了通用、外观、预设、插件、注意力、回城与性能监控，向下微调参数时顶部的桌宠预览直接滚出视野。

## 决策

### 1. 非 Agent 插件收敛：退场零代码回城空壳，精准标签回城下沉为系统回城开关

- 移除零代码应用级回城空壳（从 `IntegrationPluginStore.builtIns` 移除 `builtin.source.wechat`，删除 `Resources/Integrations/safari.charintegration`），任意普通应用继续由宿主原生建立应用级降级 Hold。
- 保留 **Tabbit**（AppleScript 标签 ID 跟随）与 **VS Code**（本地 `0600` UNIX socket 桥）两项真实跨标签精准回城能力，将其从内置插件列表迁入 `CharSettings`（`preciseTabbitReturnEnabled`、`preciseVSCodeReturnEnabled`），展示在 **设置 → 回城与快捷键 → 精准回城增强**；加载历史 `registry.json` 时自动无损迁移原启停状态并清理旧条目。
- 内置插件目录纯净聚焦于 **7 个 AI Agent 工作端**，同时保留协议层 `.origin` 扩展接口供确有文档/标签级精准定位需求的第三方工具按需接入。

### 2. 插件生态标准化：共享 `PackageArchiveIO`、`.charintegration.zip`、通用 `sharedGroup` 与零依赖 SDK

- 将安全 ZIP 归档预检与解包/压缩下沉至 `CharCore.PackageArchiveIO`，使 `.charintegration.zip`、`.charpet.zip`、`.charpreset.zip` 均支持按钮导入、设置全窗口拖拽导入、Finder 双击关联打开与一键导出。
- 扩展 `IntegrationPlugin` 清单可选字段 `author`、`summary`、`sharedGroup`（替代硬编码 Kimi 判断的通用多包共享 Hook 引用计数）与 `setupHint`（安装后原生客户端信任/重载常驻提示）。
- 提供零外部依赖单文件官方 SDK（`integrations/sdk/char_plugin_sdk.py` 与 `char_plugin_sdk.mjs`），升级 `scripts/new-capability-plugin.py` 支持 `--template skeleton|cli-hook|http-daemon|in-process-socket` 与 `--zip`，并在 `char-plugin-check` 新增 `feedback-check` 子命令。

### 3. 外观与音效生态深化：Sprite Sheet、宽容 PNG 归一化、统一 8 事件随机语音池与创作者实时热重载

- `modules.pet.clips` 新增单图网格精灵表（`sheet`、`columns`、`rows`、`frameCount`、`fps`），由 `DecodedImageCache` 按帧裁切并共享预算缓存；PNG 解码校验放宽至支持 8-bit RGBA、24-bit RGB、8-bit 索引色、灰度与 16-bit 静态 PNG（统一归一化为 8-bit 预乘 RGBA），并允许包根目录保留 `README.md`、`LICENSE*`、`NOTICE*`、`ASSET-NOTICES.md` 及清单创作者元数据。
- 将用户自定义音效统一收敛至 `AppearanceOverrides.customSoundPools`（托管在 `PetSkinStore/custom-sounds/<event>/`）与 `eventVolumes`，覆盖全部 8 类事件（`interaction`、`issue`、`ended`、`petClick`、`bubbleClick`、`panelOpen`、`returnHome`、`hoverEnter`），每项支持多选 1–24 条音频组建随机语音池；历史 `CharSettings.attentionAudioPaths` 启动自动无损迁入，导出 `.charpreset.zip` 时内嵌全部托管语音池并剥离本机路径。
- 新增 `AppearanceModuleExporter`（支持从设置将当前自定义音效、气泡配色或动效零代码导出为标准 v3 `.charpet.zip`）与 `AppearanceDevWatcher`（监听本地 `.charpet` 开发目录，文件保存 `< 0.5s` 自动校验热重载并在预览舞台叠加锚点/贴边线辅助标尺）。

### 4. 七栏侧边栏设置工作台与置顶交互预览舞台

重构 `SettingsView` 为可缩放双栏架构（默认 `900×660`，最小 `780×560`），左侧固定七大导航目录（`通用`、`外观与预设`、`音效与语音`、`Agent 插件`、`注意力与魔法气泡`、`回城与快捷键`、`性能与诊断`）及实时状态角标：

- **外观与预设**顶部固定 **Sticky 交互预览舞台**（包含实时动画桌宠、5 态气泡实时色板、五向放置切换、点击/回城动作触发及创作者标尺开关），下方滚动混搭与细粒度微调面板时舞台始终可见。
- **音效与语音**提供独立 8 事件语音工坊；**Agent 插件**采用富信息卡片与内联诊断/一键安装横幅，消除悬停盲区。
