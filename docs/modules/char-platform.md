# CharPlatform：macOS 平台交互、精确导航与形象资源系统

`CharPlatform` 模块（位于 [Sources/CharPlatform](../../Sources/CharPlatform)）封装所有与 macOS 系统服务、窗口焦点、第三方应用精确导航、全局热键、进程性能计量以及 `.charpet` 形象包格式校验和位图缓存相关的能力。

该模块仅依赖 `CharCore` 与 macOS 原生框架（`AppKit`、`ApplicationServices`、`Carbon`、`ServiceManagement`、`CoreServices`、`ImageIO`、`CryptoKit`、`Security`），通过清晰的主线程协议边界（`ApplicationRuntime`、`TabbitControlling`、`VSCodeControlling`、`WarpControlling`、`HomeHotKeyService`、`LoginService`）支持无副作用的替身测试。

---

## 四大子系统与源码文件清单

### 1. 前台窗口几何、应用激活与精确导航

| 文件 | 核心类型 | 职责概述 |
| --- | --- | --- |
| [Platform.swift](../../Sources/CharPlatform/Platform.swift) | `MacOSPlatform`, `ForegroundSnapshot`, `ForegroundDisplaySnapshot`, `ApplicationRuntime` | 平台总门面：协调应用激活、Warp 精确跳转、往返起点捕获（精确 vs 应用级）、返回锚点存活校验与回城执行 |
| [WorkspaceRuntime.swift](../../Sources/CharPlatform/WorkspaceRuntime.swift) | `WorkspaceRuntime` | 基于 `NSWorkspace`、`AXUIElement`（0.1s 超时）与 `CGWindowListCopyWindowInfo` 的真实应用运行时与激活确认 |
| [ForegroundFocusMonitor.swift](../../Sources/CharPlatform/ForegroundFocusMonitor.swift) | `ForegroundFocusMonitor` | 后台串行线程焦点窗口几何监听器：在多显示器下通过独立 `CFRunLoop` + `AXObserver` 订阅前台窗口变化（单屏自动静默，无 AX 权限时低频后台回退），彻底解耦主线程 UI |
| [DisplayFocusGeometry.swift](../../Sources/CharPlatform/DisplayFocusGeometry.swift) | `DisplayFocusGeometry`, `WindowGeometry`, `DisplayGeometry` | 纯数值窗口几何选屏算法：优先 AX 焦点窗口，无权限时取前台 PID 最前 `layer == 0` 普通窗口，按最大相交面积匹配显示器 |
| [WarpControl.swift](../../Sources/CharPlatform/WarpControl.swift) | `WarpControl`, `WarpPaneReference`, `WarpControlling` | Warp 终端精确分屏查找、窗口+分屏聚焦与当前键盘焦点 `session_uuid` 查询 |
| [WarpLocalTransport.swift](../../Sources/CharPlatform/WarpLocalTransport.swift) | `WarpLocalTransport` | 发现 `~/.warp/local-control` 下私有实例描述文件，通过 UNIX socket (`LOCAL_PEERPID` 校验) 向 broker 申请单次动作 bearer token |
| [WarpHTTPTransport.swift](../../Sources/CharPlatform/WarpHTTPTransport.swift) | `WarpHTTPTransport` | 无 Cookie/无代理/无重定向、限 512 KiB 响应与严格截止时间的 `127.0.0.1` loopback HTTP 客户端 |
| [TabbitAppleScript.swift](../../Sources/CharPlatform/TabbitAppleScript.swift) | `TabbitAppleScript`, `TabbitAutomationStatus` | 通过 `AEDeterminePermissionToAutomateTarget` 检查/申请自动化权限，使用 AppleScript 仅读写 Tabbit 标签的 opaque `id` |
| [VSCodeSocketBridge.swift](../../Sources/CharPlatform/VSCodeSocketBridge.swift) | `VSCodeSocketBridge` | 连接 `/tmp/char-vscode-<uid>/bridge-*.sock`（强制校验目录属主与 `0700` 权限），在唯一活跃窗口下捕获/聚焦编辑器标签或终端 |

### 2. 系统快捷键、登录项与性能计量

| 文件 | 核心类型 | 职责概述 |
| --- | --- | --- |
| [HomeShortcut.swift](../../Sources/CharPlatform/HomeShortcut.swift) | `HomeShortcutController`, `QuickCommandShortcutController`, `CarbonHomeHotKeyService` | 基于 Carbon `RegisterEventHotKey` (`kEventHotKeyExclusive`) 按需注册 `Ctrl+B`（仅 Hold 期间持有）与配对的 `Ctrl+Shift+B` 快速指挥环全局热键 |
| [LoginItem.swift](../../Sources/CharPlatform/LoginItem.swift) | `LoginItemController`, `MainAppLoginService` | 基于 `SMAppService.mainApp` 管理登录启动；仅允许安装在 `/Applications` 或 `~/Applications` 的 `Char.app` 操作，注册前刷新 `LSRegisterURL` |
| [ProcessPerformance.swift](../../Sources/CharPlatform/ProcessPerformance.swift) | `ProcessPerformanceSample`, `ProcessPerformanceStatistics` | 调用 `proc_pid_rusage(RUSAGE_INFO_V2)` 读取进程 `ri_phys_footprint`、RSS 与用户/内核态 Mach ticks，按时间加权聚合 CPU% 与采样均值/峰值 |

### 3. 形象包契约（`schemaVersion: 2`）与安装图标同步

| 文件 | 核心类型 | 职责概述 |
| --- | --- | --- |
| [PetSkins.swift](../../Sources/CharPlatform/PetSkins.swift) | `PetSkinManifest`, `PetSkinAnimation`, `PetSkinStore` | `.charpet` 包完整静态校验（大小、条目数、8-bit RGBA PNG、唯一像素预算、音效解码时长）、原子导入与当前形象/主题选择管理 |
| [PetSkinFeatures.swift](../../Sources/CharPlatform/PetSkinFeatures.swift) | `PetSkinFeatures`, `PetSkinTracking`, `PetBubbleStyle`, `PetSkinBehavior`, `PetSkinPose` | `schemaVersion: 2` 扩展能力模型：五放置变体、多主题继承、头部 9 向与眼球遮罩跟随层、逐帧仿射 `trackingFrames`、气泡皮肤、边缘柔光、音效池与动作校验 |
| [PetSkinJSONContract.swift](../../Sources/CharPlatform/PetSkinJSONContract.swift) | `PetSkinJSONContract` | JSON 字段白名单预检器：拒绝任何拼写错误或未知字段，避免作者配置的字段被 `Codable` 静默忽略 |
| [InstalledAppearanceIcon.swift](../../Sources/CharPlatform/InstalledAppearanceIcon.swift) | `InstalledAppearanceIcon` | 在可写 ad hoc 签名的 `Char.app` 上，基于 Mach-O `LC_UUID` 原始备份、暂存区生成 `.icns`、重签与严格验签后事务替换 Finder/Launchpad 应用图标 |

### 4. 共享图形绘制与有界解码缓存

| 文件 | 核心类型 | 职责概述 |
| --- | --- | --- |
| [DecodedImageCache.swift](../../Sources/CharPlatform/DecodedImageCache.swift) | `DecodedImageCache` | 主线程显式 8-bit sRGB 位图缓存：关闭 AppKit 隐式多分辨率缓存（`cacheMode = .never`），按文件内容 SHA-256 + 最大像素尺寸去重、多 owner 引用计数与字节预算 LRU 淘汰 |
| [AttentionArtwork.swift](../../Sources/CharPlatform/AttentionArtwork.swift) | `AttentionArtwork` | 桌面气泡与设置面板共用的状态胶囊徽标绘制路径（形状与颜色双重表达待查看、等待确认、运行中与已恢复） |
| [PetIconArtwork.swift](../../Sources/CharPlatform/PetIconArtwork.swift) | `PetIconArtwork` | 默认方块桌宠身体矢量绘制，以及从形象右边缘探头帧自动派生 1024×1024 圆角应用图标 |
| [PixelBubbleArtwork.swift](../../Sources/CharPlatform/PixelBubbleArtwork.swift) | `PixelBubbleArtwork` | 将标准气泡图像下采样至 `22×22` 网格再以最近邻插值（`.none`）放大，生成保留原配色的像素风气泡壳体与图标（工作区新增模块） |

---

## 关键机制剖析

### 1. 隐私边界严明的导航与锚点设计

`CharPlatform` 在实现跨屏跟随与准确回城时，刻意避开任何可能读取用户文档或网页正文的路径：
- **窗口几何只读数值**：`WorkspaceRuntime` 仅读取窗口的 `PID`、`windowNumber`、`layer` 与 `CGRect` 坐标，从不请求 `kCGWindowName` 或屏幕截图。
- **Opaque Token 返回锚点**：
  - **Tabbit**：仅读取与聚焦 AppleScript 暴露的 `id of active tab`，不读 URL 或网页标题；被动检查权限使用 `askUser: false`，绝不在后台轮询中弹出系统授权框。
  - **VS Code**：当且仅当全局唯一运行实例且焦点明确归属单一文本标签或单一终端（两者不并存歧义）时，由扩展生成内存随机 UUID，通过 `0700` 私有目录 `/tmp/char-vscode-<uid>/` 下的 UNIX 域套接字通信。
  - **临时查询失败与确认关闭分离**：`MacOSPlatform.isAnchorValid(_:)` 返回三态 `Bool?`——当应用进程已退出或套接字文件被删除（`ENOENT`）时返回 `false` 立即释放 Hold；当进程存活但单次 IPC 超时（如 300ms socket 超时）时返回 `nil`，保留返回锚点供用户稍后重试。
- **Warp 本地控制安全校验**：`WarpLocalTransport` 不仅要求发现目录与 `.broker.sock` 属主为当前 `uid` 且无组/其他用户权限（`mode & 0o077 == 0`），还在连接 broker 套接字后通过 `getsockopt(..., LOCAL_PEERPID, ...)` 验证对端进程 PID 与实例声明一致，随后才携带单次动作授权 token 请求 `http://127.0.0.1:<port>/v1/control` 聚焦目标窗口与分屏，并在激活后二次调用 `focusedUUID` 核验键盘焦点确实落在该 `WARP_TERMINAL_SESSION_UUID` 上，才报告 `.exact`（否则诚实降级为 `.fallback`）。

### 2. 形象包 `schemaVersion: 2` 严格契约与内存预算

`PetSkinStore.validatePackage(at:)` 是生产与 CLI 校验器共用的唯一格式契约实现，强制执行以下硬边界：
- **目录与文件安全**：真实目录、禁止任何符号链接、总文件数 ≤ 2200、总大小 ≤ 64 MiB、`manifest.json` ≤ 128 KiB；仅允许 `.png`、`.js`（UTF-8 且 ≤ 128 KiB）与受支持的 Core Audio 音频（≤ 8 MiB 且 `NSSound` 实际可解码、时长 0–30 秒）。
- **零孤儿资源与像素上限**：包内所有 PNG 与脚本/音频必须与清单引用集合**严格相等**（既不能缺文件，也不能塞入未引用资源）；7 个基础动作（`idle`、`press`、`return`、`depart`、`arrive`、`edgePeek`、`edgeHide`）必须齐全，单帧必须为单图 8-bit RGBA PNG（32–1024 px），总帧引用 ≤ 2048，包内所有唯一 PNG 累计裸像素不超过 **16,777,216 像素**（即 64 MiB RGBA）。
- **分层姿态合并顺序**：`PetSkinManifest.pose(placement:theme:)` 按 **基础清单 → 基础 `variants[placement]` → 选中 `themes[theme]` → 主题内 `variants[placement]`** 逐层覆盖合并，并在导入阶段静态遍历全部“主题 × 五种放置”组合，确保任何 `trackingFrames.state` 引用在解析后姿态中均存在。
- **双缓存隔离**：`PetSkinStore` 默认使用 **16 MiB** `DecodedImageCache` 缓存当前形象的动画与跟随层帧（按实际显示尺寸 `petSize * 2.2` 缩略解码，而非原图全尺寸常驻），并与宿主的 **2 MiB** `interfaceImages` 图标缓存分开计量；切换形象或收到系统内存压力警告时立即淘汰非当前资源。

### 3. 安装包图标事务同步（`InstalledAppearanceIcon.swift`）

为了让选中形象同步更新 Finder 与 Launchpad 中的 `Char.app` 图标，同时不破坏 macOS 严格代码签名验证（Finder 资源叉方式会使签名失效）：
1. 仅对目录可写且为 `Signature=adhoc` 的 `Char.app` 执行，绝不静默改签 Developer ID 发行版。
2. 解析 Fat/Thin Mach-O 二进制中所有架构的 `LC_UUID` 生成代码身份指纹，首次修改前将原始包备份为 `Char-<version>-<codeHash>-pristine.zip`（确保同版本号重新编译升级后不会错误恢复旧二进制）。
3. 在同目录隐藏事务文件夹 `.char-icon-<uuid>/` 中解压原始备份、用 `iconutil` 生成 10 档分辨率 `.icns`、更新 `Info.plist`、重新 `codesign --force --sign -` 并执行 `--verify --deep --strict` 校验。
4. **保留运行中宿主磁盘实体**：若当前正在运行的进程正是该 `Char.app`，原子替换后将旧 bundle 暂留在 `.char-icon-<uuid>/previous/Char.app` 并写入 `owner.json`（记录 PID），待下次进程退出（`kill(pid, 0) == ESRCH`）后再清理，防止 macOS `NSOpenPanel` 与辅助功能因运行中磁盘可执行文件被删而拒绝识别进程身份。

---

## 验证与关联文档

- **回归测试**：运行 `swift run char-platform-checks`（源码位于 [Tests/CharPlatformChecks](../../Tests/CharPlatformChecks)，覆盖 `Ctrl+B` 热键状态机、解码缓存预算与共享归属、安装图标 Mach-O 与实时替换、性能统计、形象包 v2 全量校验、插件平台协作及 Warp 本地会话控制）。
- **关联文档**：
  - [platform-integration.md](../platform-integration.md) · [native-navigation-feasibility.md](../native-navigation-feasibility.md) · [macos-release.md](../macos-release.md)
  - [pet-skin-format.md](../pet-skin-format.md) · [appearance-api.md](../appearance-api.md) · [appearance-development.md](../appearance-development.md) · [performance.md](../performance.md)
  - [ADR 0009](../adr/0009-appearance-capabilities-and-installed-icons.md) · [ADR 0010](../adr/0010-attention-feedback-and-companion-presentation.md)
