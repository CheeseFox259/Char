# CharApp：主应用运行时、图层渲染与交互界面

`CharApp` 是最终生成的 `Char.app` 可执行目标（位于 [Sources/CharApp](../../Sources/CharApp)）。它以 `.accessory` 激活策略运行（不占用 Dock 图标与 `Cmd+Tab` 栏，仅常驻桌面悬浮面板与菜单栏状态项），将 `CharCore`、`CharObservations`、`CharPlatform` 与 `CharPluginHost` 装配为完整的桌面伴侣体验。

---

## 源码文件分类清单

### 1. 运行时协调与扩展中心

| 文件 | 核心类型 / 扩展 | 职责概述 |
| --- | --- | --- |
| [Entry.swift](../../Sources/CharApp/Entry.swift) | `CharEntry`, `AppDelegate` | 应用启动入口，设置 `.accessory` 激活策略并在退出时清理全部插件子进程 |
| [Runtime.swift](../../Sources/CharApp/Runtime.swift) | `ObservationWorker`, `CompanionRuntime` | 核心协调器：500ms 观察调度循环、Lounge 异步轮询与非阻塞跳转、会话访问与回城编排、跨屏焦点追踪、内存压力响应及 `--smoke` 回归入口 |
| [RuntimeCapabilities.swift](../../Sources/CharApp/RuntimeCapabilities.swift) | `CompanionRuntime` (能力扩展) | 内置客户端生命周期桥接、进程插件配置热刷新、异步起点捕获（防面板抢焦点）、精确会话跳转与键盘焦点验证 |
| [RuntimePlugins.swift](../../Sources/CharApp/RuntimePlugins.swift) | `CompanionRuntime` (插件与资源扩展) | `registry.json` 修改时间热重载、插件/形象 GUI 导入（含安全确认弹窗）、各工作端图标与 Lounge 占位图标解析、气泡视觉样式决策 |
| [RuntimeAppearance.swift](../../Sources/CharApp/RuntimeAppearance.swift) | `CompanionRuntime` (形象扩展) | 形象姿态/主题/行为覆盖计算、形象事件与脚本动作分发、提醒与互动音效解析、安装图标后台同步、9 向头部与眼球遮罩矢量/位图绘制 |
| [AppearanceScriptHost.swift](../../Sources/CharApp/AppearanceScriptHost.swift) | `AppearanceScriptHost`, `AppearanceIconWorker` | 管理单个进程外 `char-appearance-script` 辅助进程（最多 32 排队事件、单次 0.5s 硬超时、最多返回 16 动作）及后台图标同步 actor |
| [CompanionAudio.swift](../../Sources/CharApp/CompanionAudio.swift) | `CompanionAudio` | 全局唯一原生音频播放器：提醒批次严格串行且播放前重验有效性；桌宠互动音效遵守冷却时间并可被下一次点击或高优先级提醒抢占 |
| [Localization.swift](../../Sources/CharApp/Localization.swift) | `NavigationPresentation`, `CompanionRuntime` (本地化) | 中英双语即时切换（无需重启应用）及导航精度统一 SF Symbol 词汇 |

### 2. 桌面悬浮画布、分层渲染与交互面板

| 文件 | 核心类型 | 职责概述 |
| --- | --- | --- |
| [CompanionPanel.swift](../../Sources/CharApp/CompanionPanel.swift) | `CompanionPanel`, `CompanionSurface`, `GraphicButton`, `BubbleDrawing` | 420×420 非激活透明 `NSPanel`、60Hz 指针穿透与视线/悬停平滑时钟、共享 `scene` 变换与可用桌面遮罩、气泡状态过渡及破碎碎片动画 |
| [PetLayers.swift](../../Sources/CharApp/PetLayers.swift) | `PetLayers` | 动态分层 Core Animation 渲染器：运动或视线移动期间独立更新身体、头部与眼眶遮罩子图层，避免高频合成整张新位图 |
| [PetArtworkCache.swift](../../Sources/CharApp/PetArtworkCache.swift) | `PetArtworkFrame`, `PetArtworkKey`, `PetArtworkCache` | 8 MiB LRU 桌宠合成帧缓存：自动裁剪四周全透明像素（保留原锚点与点击几何），大幅降低静止呼吸态纹理内存 |
| [CompanionEdgeBoundary.swift](../../Sources/CharApp/CompanionEdgeBoundary.swift) | `CompanionEdgeBoundary` | 四边贴边模式下的静止桌面接缝柔光层（位于桌面裁切层之外，不拦截任何鼠标命中） |
| [LayerGeometry.swift](../../Sources/CharApp/LayerGeometry.swift) | `LayerGeometry` | 读取 `CALayer` 二维平面缩放 `hypot(m11, m12)`，避免三维聚合缩放导致折叠微缩泡比例失真 |
| [OrbitPathInspection.swift](../../Sources/CharApp/OrbitPathInspection.swift) | `OrbitPathInspection` | 直接读取已提交至 Core Animation 的 `orbit` 关键帧轨迹与缩放样本，供折叠滚动方向回归诊断 |
| [CompanionInteractionPanel.swift](../../Sources/CharApp/CompanionInteractionPanel.swift) | `CompanionInteractionPanel`, `SessionChoicesView` | **魔法气泡**圆角悬浮面板：从被点击气泡位置平滑展开（支持标准与像素九宫格壳体、键盘上下翻页、Esc 与外部点击自动收起） |
| [QuickCommandView.swift](../../Sources/CharApp/QuickCommandView.swift) | `QuickCommandView`, `QuickCommandRow` | **快速指挥环**视图与键盘交互：通过 `Ctrl+Shift+B` 唤起按紧急度编号 `1–9` 的工作端列表，支持回车首选直达、`P` 键钉住起点及无鼠标转入就地反馈审批 |
| [InlineFeedbackView.swift](../../Sources/CharApp/InlineFeedbackView.swift) | `InlineFeedbackView`, `InlineReplyEditor` | 就地反馈表单视图：承载单选/多选问卷、短回复 `NSTextView` 与审批操作（支持回车 / `⌘⏎` 快捷提交），处理提交前二次校验与同工作端连续续题 |

### 3. 设置窗口、状态栏与性能诊断

| 文件 | 核心类型 | 职责概述 |
| --- | --- | --- |
| [StatusBarController.swift](../../Sources/CharApp/StatusBarController.swift) | `StatusBarController` | 系统菜单栏图标（随选中形象与主题动态切换 18×18 图标）与快捷菜单（显示桌宠、设置、回城、静音、退出） |
| [SettingsView.swift](../../Sources/CharApp/SettingsView.swift) | `SettingsView` | 6 大可折叠分类设置表单（通用、桌宠与交互、注意力与声音、回城、集成插件、性能与诊断），关闭窗口即释放 `NSHostingView` |
| [PluginSettingsView.swift](../../Sources/CharApp/PluginSettingsView.swift) | `PluginSettingsView`, `AppearanceSettingsView`, `PetPreviewView` | 插件启停/自检/安装维护/删除列表、桌宠外观参数调节及独立 12Hz AppKit 形象预览视图（不触发 SwiftUI 整表重排） |
| [PerformanceMonitor.swift](../../Sources/CharApp/PerformanceMonitor.swift) | `PerformanceMonitor`, `PerformanceTarget` | 按需开启的 1Hz 性能采集器：分别统计宿主进程、形象脚本子进程与各运行中插件子进程的 CPU、physical footprint、RSS 与宿主内图片缓存归属 |
| [PerformanceSettingsView.swift](../../Sources/CharApp/PerformanceSettingsView.swift) | `PerformanceSettingsView` | 性能与诊断设置面板 UI，明确区分进程 physical footprint 与已包含在宿主内的共享解码缓存估算 |
| [PerformanceWork.swift](../../Sources/CharApp/PerformanceWork.swift) | `PerformanceWork` | 通过 `CHAR_PERFORMANCE_WORK=1` 启用的零隐私内部工作量计数器（统计纹理上传、合成次数与启动各阶段内存水位） |

### 4. 内置隔离冒烟与截图导出套件

- [RuntimeCapabilitySmoke.swift](../../Sources/CharApp/RuntimeCapabilitySmoke.swift)（`--capability-smoke`）：进程能力插件全链路冒烟
- [RuntimeInteractionSmoke.swift](../../Sources/CharApp/RuntimeInteractionSmoke.swift)（`--interaction-smoke`）：会话选择与就地反馈交互面板冒烟
- [RuntimeAppearanceSmoke.swift](../../Sources/CharApp/RuntimeAppearanceSmoke.swift) / [RuntimeAppearanceV2Smoke.swift](../../Sources/CharApp/RuntimeAppearanceV2Smoke.swift)（`--appearance-v2-check`、`--appearance-edge-check`）：形象 v2 全特性与贴边裁切冒烟
- [RuntimeFeibiCheck.swift](../../Sources/CharApp/RuntimeFeibiCheck.swift)（`--feibi-check`）：官方菲比分层形象实测检查
- [RuntimeMemoryCheck.swift](../../Sources/CharApp/RuntimeMemoryCheck.swift)（`--memory-check`）：图像缓存与渲染内存工作负载检查
- [RuntimeDocumentationDemo.swift](../../Sources/CharApp/RuntimeDocumentationDemo.swift)（`--documentation-demo`、`--documentation-export`）：在隔离临时配置下渲染并导出 4× 高清文档演示截图

---

## 核心运行时机制

### 1. 非叠加 500ms 观察调度循环（`CompanionRuntime.tick()`）

`CompanionRuntime` 通过 `polling`、`tickRequested` 与 `tickScheduled` 三个布尔标志保证观察循环**绝不并发重入或堆积定时器**：
1. 后台 `ObservationWorker` actor 拉取本地日志增量批次，同时主线程从 `CapabilityHost` 排空插件推送事件与反馈请求，并按需触发独立的 `scheduleLoungePoll()`。
2. 依据 `ObservationGeneration` 过滤掉已被停用或旧配置代次的事件，合并排序后一次性送入 `router.ingest(...)`。
3. **唤醒积压优先排空**：若 `batch.hasPendingData` 或 `capabilityHost.hasPendingData` 为真，立即置 `tickRequested = true` 进入下一轮拉取，**暂不推进焦点与注意力时钟**，保证睡眠唤醒或大日志积压下的状态先后关系完全忠实于真实事件时间。
4. 积压排空后：若当前打开了就地反馈窗口且未处于提交中，向插件核验请求有效性；随后验证当前 Hold 返回锚点存活状态与精确键盘焦点会话（`exactCapabilityFocus()`），最后在同一时刻调用 `router.updateFocus(focus, at: verifiedAt)` 并 `publish()`。

### 2. 非阻塞并发导航与起点预捕获

- **面板打开前锁定来源（`beginVisitSourceCapture`）**：点击多会话气泡或魔法气泡时，一旦 `CompanionInteractionPanel` 成为 key window，前台焦点状态就会改变。因此宿主在展开交互面板**之前**立即同步快照前台应用并启动异步精确锚点捕获任务（`interactionSourceTask`）；若用户按 `Esc` 取消面板，后台捕获到的 token 会在 `discardInteractionSource()` 中自动调用 `releaseOrigin` 释放。
- **Lounge 慢跳转不阻塞自用客户端**：普通本地跳转耗时极短，使用 `busy` 互斥；而 Lounge `visit` 最长可能等待 25 秒，因此单独记入 `loungeVisitsInFlight`（期间暂停 `list` 轮询防止旧快照闪回），同时递增 `navigationGeneration`。若用户在 Lounge 跳转尚未返回时又点击了本地 CLI 气泡，较新的本地跳转正常建立 Hold，稍后完成的过期 Lounge 跳转只清除该条 Lounge 提醒而不覆盖较新的 Hold 起点。

### 3. 低开销透明穿透与混合渲染管线

- **单时钟指针穿透与命中一致性**：透明 `NSWindow` 仅靠 `hitTest` 无法把空白处点击穿透给底层应用，必须动态切换 `window.ignoresMouseEvents`。`CompanionSurface` 使用单一 60Hz 轻量时钟计算鼠标位置，并通过 `GraphicButton.containsSurfacePoint` 直接在**当前 `CALayer.presentation()` 变换树**上做逆变换命中检测（包含呼吸浮动、气泡随时间放大 1.5×、折叠旋转动画及自定义 `hitRegions`），只有布尔状态变化时才更新 `window.ignoresMouseEvents`。
- **静止紧凑帧缓存 vs 运动分层合成**：
  - 当桌宠处于稳定 `idle` 且视线已收敛（`!gazeIsMoving`）时，`GraphicButton` 将合成图像经 `PetArtworkFrame` 裁去四周透明像素后存入 8 MiB `PetArtworkCache`，后续帧仅由 WindowServer 执行 GPU 合成器呼吸关键帧（零 CPU 重绘、零纹理上传）。
  - 当鼠标移动引发眼球/头部跟随或播放动作反馈时，自动切换到 `PetLayers` 分层模式，仅更新眼珠图层 `frame` 或方向头部纹理引用，避免每个细微视线角度都生成新的合成位图。
- **零重绘气泡悬停与破碎动画**：气泡壳体（含像素风 `PixelBubbleArtwork`）与右下角状态徽标分属 `textureLayer` 与 `statusLayer`；悬停环形柔光使用预设 `shadowPath` 的独立 `CAShapeLayer`；点击成功消除提醒时，`dismissalFragments` 直接复用已有 `renderedImage` 并通过 `contentsRect` 切分为最多 `3×3`（或皮肤自定义最多 `4×4`）碎片层播放散落淡出，遵循系统“减少动态效果”（Reduce Motion）自动退化为单片淡出。

---

## 验证与关联文档

- **冒烟检查命令**（均使用临时目录隔离配置，不触碰用户真实 `~/Library/Application Support/Char`）：
  ```bash
  swift build --product Char
  "$(swift build --show-bin-path)/Char" --smoke
  "$(swift build --show-bin-path)/Char" --smoke --interaction-smoke
  "$(swift build --show-bin-path)/Char" --smoke --lounge-check
  ```
- **关联文档**：
  - [architecture.md](../architecture.md) · [performance.md](../performance.md) · [performance-dashboard.md](../performance-dashboard.md)
  - [experience-verification.md](../experience-verification.md) · [experience-acceptance.md](../experience-acceptance.md)
  - [ADR 0002](../adr/0002-direct-bubbles-and-exact-return.md) · [ADR 0010](../adr/0010-attention-feedback-and-companion-presentation.md) · [ADR 0011](../adr/0011-request-scoped-native-feedback.md)
