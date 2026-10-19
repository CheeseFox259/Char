# 性能与测量范围

Char 优先使用原生事件、增量读取和原生动画。设置 → 性能可按需开启当前进程的 CPU/physical footprint 采样（RSS在详情中），展示当前、平均、峰值与有效样本数；关闭后停止采样，重置后开始新的统计窗口。默认不采集，不向网络发送统计。

## 2026-10-14：实现重构（1.3.3 / 18）

本地 `/Applications/Char.app` 已更新为 1.3.3（18），Pi adapter 0.3.3、Codex Desktop adapter 0.7.1。保留用户配置、启用状态、菲比日光／右边缘88pt；Pi客户端扩展仍为0.3.2，本次不需要重新导入或 `/reload`。这是本地开发版，未上传Release。

### 机制与复用

- 作品缓存使用带renderer、generation、尺寸、帧和跟随状态的类型化身份；未变帧先返回，再找资源。选中形象统一缓存pose和资源URL，避免60Hz路径拼接。保留60Hz过渡和原生帧率、8MiB合成预算；缺失资产继续动画fallback，每500ms重试恢复，不冻结或混用两类renderer。
- 日志目录采用有界kqueue目录提示、每次轮询的根／未监听目录检查和5秒全量revision补偿。无变化时复用聚合文件列表；监听不可用时按revision补偿，避免重复枚举。每个索引最多64个目录且受进程fd软限制约束；已知文件仍逐次检查追加，没有新线程或守护进程。
- Pi复用连接marker的目录revision和文件内容身份；Hook用两个vnode fd及时唤醒，500ms补偿，无法监听时保留50ms回退。stop/start的generation与输出原子发布，重新启用跳过停用历史，并保留新文件首事件、半UTF-8、截短和轮转。
- Pi与Codex共用规范源码 `integrations/native/char_adapter_runtime.py`，各独立包携带完全相同字节。复用JSONL、4 workers／16 pending、接收时起算时限、有界输出、EOF排空和SIGTERM清理；原生请求身份、审批范围和回执保留在各自adapter。输出拥塞关闭协议流触发宿主恢复，不静默丢事件。共享代码不等于共享Python进程或消除各进程内存。

### 日常采样

同机同配置、性能面板关闭，前后各约20秒，`ps`累计CPU差分／单调墙钟，100%表示一个逻辑核心。末次采样距新启动约一分钟；会话活动与系统压缩不是固定replay，所以只能描述这次实测。进程身份以实际包manifest核对，不能按启动顺序猜测。

| 指标 | 重构前 | 最终重构后 |
| --- | ---: | ---: |
| Char CPU | 10.801% | 7.368% |
| Pi adapter CPU | 0.597% | 0.100% |
| Codex adapter CPU | 0.199% | 0.199% |
| 形象helper CPU | 0.000% | 0.000% |
| Char 最大RSS | 90.45MiB | 92.27MiB |
| Pi 最大RSS | 12.16MiB | 17.45MiB |
| Codex 最大RSS | 21.64MiB | 22.19MiB |

最终physical单次读数：Char61.1MiB、形象helper4.7MiB、Pi13.5MiB、Codex18.8MiB。两个adapter均达到CPU≤0.5%和RSS≤25MiB；Pi达到physical≤15MiB，**Codex本次真实环境未达到physical目标**，未声称所有目标完成。旧进程已运行数小时且内存压缩不同，RSS增加不能直接归因于新代码，也不能据此声称RAM下降。

隔离88pt/right/day/30fps、8样本每阶段的首组对照：闲置CPU5.75→5.85%、设置6.16→6.50%、动作9.62→14.02%；physical均值分别47.63→50.33、70.35→77.84、74.17→80.78MiB。测量期间有并行回归与桌面活动，结果**未证明隔离渲染场景改善**，不能用日常CPU变化推广为所有场景性能保证。保留原始结果，不只挑选有利样本。当前日常栈中桌面焦点查询仍有明显CPU成本；此次没有以降低采样精度或动画流畅度换取降幅。

### 重构后的启动峰值分析

先安装重构再采样，启动仍出现230.4MiB physical峰值，随后才调查。只读公开方法probe：417个Codex日志头在无逐文件pool时74.48MiB、有pool时4.11MiB，两者识别417个会话一致。临时Foundation／JSON对象保留到整轮扫描结束；在 `ObservationClassifier.codexMetadata` 内加入局部autoreleasepool，保留128000字节上限、首行解析、会话身份和文件关闭行为。

完整 `LocalObservationPoller.start` probe从75.61降到5.56MiB；正常应用新启动前15秒采样，系统记录的生命周期physical峰值从230.41降到158.88MiB，采样结束约60MiB。不能将剩余158.88MiB全部称为日志开销或泄漏。Xcode Allocations录制无法attach，未取得剩余峰值的完整分配栈；此处只声称已复现并修复日志头临时对象积累，未声称消除所有启动峰值。

### 验证与回退

两次 `bash scripts/check.sh` 通过，末次补丁另跑4项共享runtime、5项Pi公开协议和Swift observation checks；release构建、严格签名、两个包版本与规范字节检查通过。`--feibi-check`30组作品像素与旧release完全一致，并验证缺失资源fallback动画和同状态恢复。真实AppKit `--interaction-smoke`验证问卷／审批fixture、续题、菜单、Esc／外部关闭、透明到模糊过渡、四边缘双屏；可见展开约67ms、控件约335ms。正常原生App外观／设置和独立进程性能行已检查，临时采样已关闭。规范和需求两轴审查无未解决发现。

没有新建模型聊天或重新验收真实危险命令；native问答／审批沿用此前有效证据与本次wire回归。未测长期增长、全部客户端组合、Space／全屏、GPU／WindowServer／电池。原始证据在本机 `.local-archive/performance-refactor/`：before-live、after-live-final、after-memory-final、startup-memory、startup-fixed-memory、metadata-without/with-pool、observation-startup-probe-after、perf-before/after、interaction及artwork-final；仅本地存放，不随包发布。

回退：退出Char，以 `/Applications/Char-before-performance-refactor.app`（1.3.2/17）替换安装；在设置导入旧Pi/Codex包（备份位于上述归档的installed-catalog-before），保持其原启用状态，不删除用户配置。当前包仍可配合旧客户端扩展，通常无需回退插件；备份保存了完整旧包及registry，以备维护恢复。

## 2026-10-14：前一轮优化（1.3.2）

前一轮将日常 `/Applications/Char.app` 更新为本地开发版 1.3.2（17）；当前版本见上文。配置、形象和插件保持原样。用户已验收 Pi 0.3.2 的选项补充。下面是当前机器的测量，不能把旧 demo 的低占用数字作为日常环境保证。

### CPU 计量更正

`proc_pid_rusage` 的 `ri_user_time/ri_system_time` 是 Mach 时间刻度，旧宿主面板、memory-check 和 Desktop 测量脚本直接除以 1e9，Apple Silicon 上会低报。本机 `mach_timebase_info` 为 125/3，旧数字约低报 41.7 倍。新实现统一先按 timebase 换算秒；公开 reader 与独立 POSIX `getrusage` 的真实进程对照，旧实现红、新实现绿。累计计数先转 Double，避免相加溢出。

来源：[Apple XNU 的 rusage 实现](https://github.com/apple-oss-distributions/xnu/blob/main/osfmk/kern/bsd_kern.c#L1187) 和[时钟刻度说明](https://github.com/apple-oss-distributions/xnu/blob/main/doc/observability/recount.md)。下文历史部分和旧插件记录里使用错误 reader 的 CPU 值失效；未保存 timebase 的旧样本不作精确重算。内存、功能与延迟检查不受此错误影响。使用系统 `ps` 累计 CPU 差分的记录不受影响。

### 日常环境

macOS 27.0.1，双显示器；日光菲比、右边缘 88 pt、形象行为开启、全部既有内置观察器以及用户启用的 Pi / Codex adapter，性能面板关闭。每次连续约20秒，以 `ps time` 累计 CPU 差分除以单调墙钟；RSS 为区间最大值，physical 为 `vmmap -summary` 单次读数。当前聊天与日志活动不是固定 replay，因此这是同机同配置的实测对照，不是严格受控性能保证。

| 进程 / 指标 | 修改前 | 修改后 |
| --- | ---: | ---: |
| Char 平均单核 CPU | 34.884% | 11.050% |
| Char 最大 RSS | 175.09 MiB | 57.97 MiB |
| Char physical footprint 单次 | 约113 MiB | 72.3 MiB |
| Char 生命周期 physical 峰值 | 236.5 MiB | 230.6 MiB |
| Codex adapter 平均 CPU / 最大 RSS | 0.199% / 22.23 MiB | 0.199% / 18.66 MiB |
| Pi adapter 平均 CPU / 最大 RSS | 0.547% / 14.80 MiB | 0.597% / 12.30 MiB |
| 形象脚本平均 CPU / 最大 RSS | 约0% / 8.11 MiB | 约0% / 6.12 MiB |

宿主平均 CPU 约减少68%，但仍有动画、AppKit/Core Animation 及观察成本，未达到无动画小工具的接近零占用。Pi日常样本略超插件默认0.5%目标，其adapter代码本轮未改；不以旧错误换算宣称达标。RSS包含共享映射，且重启、预热、系统压缩与活动会改变内存；不将全部内存差额归于改动或声明长期固定占用。启动峰值仍约231 MiB，尚未解决。客户端、WindowServer、GPU、电池功耗不在上述范围。

### 原因与改动

- 主因在宿主动画：旧绘制不断合成含大量透明padding的位图并交给Core Animation转换/上传。保持原2倍像素密度与帧率，改用明确的sRGB premultiplied BGRA8格式；复用已合成帧，只上传包含可见像素的紧凑位图。透明像素按原字节重建检查一致；固定父层保留原anchor、动画pivot和命中区域，裁剪不移动桌宠。
- 新合成帧缓存固定 **8 MiB**，按实际行宽×高度记账、LRU淘汰；形象代次、主题、尺寸、位置改变清旧代缓存，内存压力释放。当前显示帧可继续持有。宿主和形象的性能行均显示此缓存，不能把它视为另一个进程或两份物理内存。
- 场景clock保持60Hz采样、作品保持原帧率。相同transform/opacity不再开启重复CATransaction；位置和透明度变化照常提交，Core Animation的idle动画独立运行。
- 日志路径次要成本：本机Kimi历史有653个目录，旧每轮在Foundation URL文件系统转换和路径访问上重复工作。缓存路径字符串和排序路径，使用原生stat检查。仍每500ms检查目录身份/修改时间与已知日志追加；没有增加发现等待。FSEvents原型因即时新文件测试漏事件而撤回，正式实现不依赖有延迟的通知。

### 同条件隔离对照

相同release、菲比日光、右边缘88pt、30fps、7个fixture工作端；不接入真实观察器、客户端或安装图标。每阶段预热2秒、8个间隔1秒样本。前测原始Mach计数按本轮同机已知125/3更正，后测使用修复后的reader；没有将早期错误48pt/desktop试跑算入此对照。

| 阶段 | 前 / 后 CPU 单核 | 前 / 后 physical 均值 |
| --- | ---: | ---: |
| 闲置 | 19.46% / 4.40% | 47.59 / 47.95 MiB |
| 设置打开 | 21.81% / 9.40% | 66.63 / 71.65 MiB |
| 动作切换 | 19.35% / 18.14% | 66.44 / 73.62 MiB |

静态循环受益较大；动作切换需合成新帧，收益较小，缓存提高这组短时工作负载的内存，不能宣称所有场景的内存都下降。复测 `--smoke --memory-check`，除已有package/output环境变量外，可指定 `CHAR_APPEARANCE_CHECK_SIZE=88`、`CHAR_APPEARANCE_CHECK_PLACEMENT=right`。不是新默认runtime配置。

### 验证、原始证据与回退

已验证：`bash scripts/check.sh`全部通过；release构建、严格签名检查；公开观察器即时新文件、Unicode目录、symlink retarget、删除重建、追加/截短/轮转；CPU reader红绿对照；`--feibi-check`30组主题/位置/尺寸、紧凑像素重建、合成复用、预算淘汰与压力清理；`--interaction-smoke`问卷补充和审批、透明→模糊、续题/关闭、会话菜单、原fixture回执、四边缘双屏；原生工具查看日常菲比和运行中Codex气泡，以及设置性能行实时采样并关闭。此轮fixture不冒充新的Pi/Codex真实审批验收；原生回答功能复用此前有效证据。

未运行：长期内存增长、启动峰值优化、WindowServer/GPU/电池及所有插件组合；没有新建模型聊天或发送真实危险命令。

本机原始样本在 `.local-archive/pi-custom-repair/`：`char-live-before.json`、`char-live-transform-final.json`、对应CPU sample/vmmap、`perf-before-88`、`perf-transform-final-88`、`cpu-units-red/green.log`、`raster-cache.log`、`magic-final-ui.log`、`magic-final-approval.log`、`performance-final-check.log`。仅性能/fixture元数据，不公开本机聊天内容。

开发版已安装，不需要重新导入或reload客户端插件。回退：退出Char，用同目录 `Char-before-performance.app`（1.3.1/16）替换 `/Applications/Char.app` 后重新打开；不删除用户配置。回退会恢复旧CPU计量错误，不能用旧面板与新面板直接比较。

## 成本归属

| 部分 | 运行方式 | 成本与边界 |
| --- | --- | --- |
| Char 宿主 | 单一进程，AppKit/SwiftUI/Core Animation | 窗口、日志解析、焦点查询、形象解码与共享渲染；不能全部归给某个插件 |
| 内置集成 | 共享宿主观察器 | 不为每个内置客户端常驻一个适配器；安装维护的 Node/Python 按需退出 |
| pi / DeepSeek 扩展 | 客户端已有运行时 | 写白名单元数据，不再每条事件启动 char-hook；不额外启动运行时 |
| Claude / Codex / Kimi Hook | 短暂原生可执行文件 | 客户端要求命令 Hook 时保留最小入口，不启动完整客户端 SDK |
| MiniMax 示例 | 每个启用工作端一个原生适配器 | CLI/Desktop 分别计费；维护/导航 Node helper 按需运行 |
| 形象脚本 | 选中形象按需启动受限执行器 | 高频动画留在宿主；脚本只接收事件、调用 Char 动作 |
| 外部开销 | 客户端、WindowServer、GPU | 不包含在 Char 的进程行中 |

CPU 用累计 user+system 时间差除以墙钟时间，100% 表示占满一个逻辑核心。RSS 包含共享映射，不等于独占物理内存，也不能把 RSS 总和称为系统实际新增 RAM。面板统计范围与归属见 [性能面板](performance-dashboard.md)。

## 运行机制

- **变化才刷新**：不变的提醒快照不重复提交桌宠/状态栏，效果队列仍排空；语言、设置、插件与主题变更显式刷新。
- **按显示尺寸解码**：形象/跟随层按绘制尺寸载入；相同图标通过内容哈希复用8位RGBA位图。软件界面图标使用36/128/256像素版本，1024原文件留给安装图标生成。避免大图交给AppKit后形成隐式高分辨率位图。
- **缓存预算与生命周期**：动画源图片16 MiB、界面图标2 MiB，按实际解码行宽×高度计费并LRU淘汰；当前循环频繁访问的帧保持热度。主题、形象、尺寸和插件变化释放失效资源；系统内存压力清理缓存，当前显示纹理仍可用。PNG完整解码校验和安装图标的临时对象使用局部生命周期。图层、AppKit和系统绘制不在此预算内；冷帧再次使用需要解码，缓存释放不保证RSS立即降低。
- **分批日志**：每文件每批最多 512 KiB，保留半行原始字节，完整后再解码。截短/轮转重置半行；启动跳过旧记录。积压分批让出 UI 执行器，全部读取完才推进提醒时钟，不把过时的中间停顿误当最终状态。单行超过 16 MiB 会跳过并输出不含正文/路径的诊断；批次限制不会丢弃正常完整事件。
- **共享解析**：Kimi 与其他内置集成共用一次 Hook 流读取；Kimi Hook 只解码一次。跳过已关闭 Kimi wire、按轮次清理审批去重缓存；复用 decoder 与固定日期 formatter，Claude/Codex 无关记录不进行日期解析。目录条目缓存沿用 inode/mtime/ctime 检查，路径字符串复用，已知文件仍检查追加，维持发现可靠性。
- **客户端直接追加**：pi/DeepSeek 在现有运行时中以单次 `O_APPEND` 写入小型元数据，写后关 fd，兼容轮转，无队列、子进程或每会话 timer。超过 16 KiB 的元数据和写失败使用一次客户端拥有的警告，不向 TUI 原始输出。同步本地 I/O 的代价是异常缓慢文件系统可能延迟客户端回调；目标是本机私有支持目录。
- **维护完整收尾**：维护适配器 EOF 后排空已接受的请求，限制 helper 输出缓冲；退出回收所属子进程。不会把低频维护变成新的常驻服务。

升级到此版本后，pi/DeepSeek 的已有客户端会话仍持有旧代码；从插件维护菜单更新所属集成，再由用户重载客户端。Kimi/Claude/Codex 的日志观察改进随 Char 更新生效，不要求改写其 Hook。

## 隔离实测

2026-10-07，Mac16,12、macOS 26.5.1、Apple Silicon，10 个逻辑 CPU。原始过程/样本本地归档，不包含用户转录，公开文档保留口径和可运行工具。

### 宿主呈现样本

v1.0.0 Release 构建、独立 bundle ID 与随机临时配置，默认方块、桌面 48 pt、20 pt 气泡距离、4 个演示气泡、插件设置可见，性能面板关闭。没有真实日志观察/焦点查询、模型请求或客户端集成安装。预热后连续 20.06 秒，宿主平均 CPU **0.073% 单核**、RSS **27.6–27.7 MiB**。

此场景仅覆盖呈现/设置的稳态成本，不是完整用户环境的占用，不与旧版本真实观察样本相减。更换形象、历史日志数量、启用适配器与权限会增加成本；用户实际配置应看性能面板。

### 内置事件写入

同一进程测试入口、同一本机临时目录、同一元数据；每模式 5 次预热、60 个事件。旧路径调用 Release 构建的原生 char-hook，新路径调用实际共享写入器。

| 工作端 | 旧进程路径中位 / p95 | 新运行时路径中位 / p95 |
| --- | ---: | ---: |
| pi | 5.40 / 6.22 ms | 0.048 / 0.073 ms |
| DeepSeek Desktop | 3.61 / 3.81 ms | 0.037 / 0.050 ms |

这是**单条本地写入**测量，不包含宿主 500 ms 观察调度、UI 动画、模型响应或客户端自身运行开销；不据此宣称整体 CPU/RSS 同比例下降。复测：`node integrations/native/benchmark.mjs /absolute/char-hook`，只写临时文件，不安装客户端、不调用模型。

### MiniMax 示例

同机隔离的原生入口约 **9.6 MiB RSS/端**、3.3 MiB physical footprint/端，空闲平均 CPU <0.01% 单核，本地追加→协议帧 p95 <2 ms。Node 参考入口约 52.9 MiB RSS，常驻 RSS 约减少 82%。按需自检 helper 总耗时约 118 ms、生命周期 RSS 高水位约 49.1 MiB。安装/导航峰值未测。方法、工具和缓存边界见 [示例说明](../examples/integrations/minimax-code/README.md)。

### 菲比分层形象的内存对比

2026-10-07，同机release、隔离demo、日光、桌面48pt、30fps、7个演示工作端；不接入真实客户端。相同工作负载：导入后读取启动计账，每阶段预热2秒、采8次（间隔1秒），依次闲置、设置打开、关闭设置并切换动作。性能面板关闭。脚本保持事件驱动。

| 阶段 | 优化前footprint | 优化后footprint | 前/后CPU（单核） |
| --- | ---: | ---: | ---: |
| 闲置均值 | 57.00 MiB | 30.08 MiB | 0.262% / 0.249% |
| 设置打开均值 | 88.75 MiB | 56.26 MiB | 0.300% / 0.316% |
| 动作切换均值 | 84.18 MiB | 52.07 MiB | 0.319% / 0.327% |
| 启动阶段系统峰值 | 99.69 MiB | 31.02 MiB | — |
| 全流程系统峰值 | 99.69 MiB | 60.31 MiB | — |

峰值读取原生`ri_lifetime_max_phys_footprint`，不同于面板开启期间的采样峰值。分配栈将旧32 MiB块定位到`refreshSkins → NSApplication._updateIconImageFromOriginal → lockFocus → NSNewBitmapBackingStore`：将1024逻辑尺寸图标设为应用图标形成隐式位图。新版设置阶段CG image区域约2.86 MiB，旧版约32.9 MiB。对象堆仍包含SwiftUI/AppKit等共享成本，未将它们全部归给形象或声称发生泄漏。

这些是同条件短时隔离测量，不是真实配置的固定占用保证；CPU未显示持续解码增长。可用release应用的`--smoke --memory-check`复测，环境变量`CHAR_APPEARANCE_CHECK_PACKAGE`和`CHAR_APPEARANCE_CHECK_OUTPUT`均为绝对路径。该入口仅使用临时配置、演示事件和本地资源，不安装客户端集成或同步正式图标。

## 验证与后续优化

版本门禁检查事件格式与 Swift 分类器等价、混合并发完整追加、半行/UTF-8/轮转、禁用/重新启用基线、完整积压后的状态，以及缓存预算/重载和不变状态不刷新。真实模型触发与具体客户端 GUI 行为由用户验收；本轮未替用户发起请求。

减少扫描可进一步采用文件事件提示、焦点事件订阅；需要保留遗漏事件的补扫与轮转发现。降低动画帧率可以省资源，但会影响流畅度；不作为默认优化。长时内存、GPU/WindowServer、电池功耗和所有插件组合没有统一基准，不能把短时单机场景推广为固定占用保证。插件作者使用 [性能开发契约](plugin-performance.md)。
