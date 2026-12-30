# 能力适配器协议 v1

生产实现：`Sources/CharPluginHost/AdapterProcess.swift`、`CapabilityHost.swift`；应用接入：`Sources/CharApp/RuntimeCapabilities.swift`。适配器是包内独立进程，不加载进 Char 地址空间。

## 传输与上下文

stdin 接收 UTF-8 JSON Lines，stdout 仅发送完整 JSON Lines。每条都有整数 `version:1`。调试输出用 stderr（产品宿主丢弃它）；不要写终端 UI、网页/消息正文或凭证。启用时宿主先请求 `hello` 和 `inspect`；停用插件的显式维护进程握手后只执行所选维护方法。

请求：`{"version":1,"id":"唯一字符串","method":"方法名","params":{}}`

响应二选一：`{"version":1,"id":"同一字符串","result":{}}` 或 `{"version":1,"id":"同一字符串","error":"简短原因"}`。事件不带请求 ID。未知方法返回错误。请求可并发，按 ID 匹配；适配器自行保证客户端操作的顺序与资源生命周期。

| 环境变量 | 含义 |
| --- | --- |
| `CHAR_PLUGIN_ID`, `CHAR_PLUGIN_VERSION` | 当前包身份/版本 |
| `CHAR_PLUGIN_DIRECTORY` | 安装后的包根；工作目录也是包根 |
| `CHAR_WORK_END` | 清单声明的工作端，未声明为空 |
| `CHAR_PLUGIN_CONFIG` | configuration 的 JSON 字符串字典 |
| `CHAR_HOOK_BINARY`, `CHAR_HOOK_EVENTS` | 宿主解析的稳定 Hook 和事件入口 |
| `CHAR_SUPPORT_DIRECTORY` | 当前用户 Char 数据根 |
| `CHAR_NATIVE_ROOT` | 宿主部署的内置原生集成目录 |
| `HOME`, `PATH` | 当前用户、运行时查找路径；可选 `KIMI_CODE_HOME` |

不得把上述上下文固化为开发者用户名、项目绝对路径或 `build/Char.app`。第三方原生事件可直接由监控适配器推送；不要将 v1 事件 JSON 原样写进旧 Hook 流：旧流是另一种 Swift 编码契约。

## 方法

| 方法 | 能力 | params / result |
| --- | --- | --- |
| `hello` | 所有 | result 必须 `protocolVersion:1` |
| `inspect` | 所有 | result `status` 为 `ready`、`notInstalled`、`reloadRequired`、`unavailable`，可选 `detail` |
| `start` / `stop` | monitor | 幂等开始/停止原生订阅；成功 result `{}`；start 后持续推送事件 |
| `visit` | visit | params `nativeID`、`bundleIdentifier`，可选 `processID`、`tmuxPaneID`、`sourcePath`；result `outcome` |
| `capture` | origin | params `processID`、`bundleIdentifier`；result 非空 opaque `token`（≤4096字符）及同一 `processID` |
| `check` | origin | params `token`、`processID`；result `valid:true/false/null` 和 `active:true/false` |
| `focus` | origin | params `token`、`processID`；result `outcome` |
| `release` | origin | params `token`；释放该锚点，result `{}`；幂等，不关闭客户端内容 |
| `install` / `update` / `uninstall` | lifecycle | result 与 inspect 相同；可选 params `retainSharedIntegration` 为内置共享安装提示 |

`outcome` 只有 `exact`、`fallback`、`unavailable`。`exact` 响应必须附 `verified:true`，建议回显 `nativeID` 和目标应用的 `applicationProcessID`（CLI 进程 PID 不能代替终端应用 PID）。只激活应用是 fallback；失败是 unavailable，不能悄悄报告成功。实际运行时，visit 核对前台 bundle，exact 还核对回显的应用 PID 和存活实例；旧 adapter 没有应用 PID 时，仅在该 bundle 确实只有一个存活实例时认可 exact，回显会话不符一律拒绝。回城先确认来源 PID 仍存活并激活该实例，再 focus，再 check 确认 active 才认可 exact。插件负责使用客户端正式接口确认具体对象，宿主无法独立验证插件内部 API 的真实性。

`valid:false` 仅表示确定关闭/失效；无法查询应为 null 或返回错误，保留重试。`active` 必须确认原 token 真正处于当前焦点。锚点绑定插件进程实例和来源应用 PID，不可跨进程重启复用；Char 自身不能成为起点。默认首次起点和连续访问规则在 Char 内核，插件不实现自己的导航栈。

`retainSharedIntegration` 当前仅由内置 Kimi CLI/Desktop 的宿主维护路径计算；它不是第三方共享资源引用计数接口。第三方双包共享扩展需自行协调拥有者和卸载顺序，或保留共享资源并提供最后清理操作。每个启用的 monitor 包各有一个进程；“混合包共享进程”只指同一包内的多种能力。

## 监控事件

事件帧 `{"version":1,"event":{...}}`，event 字段：

| 字段 | 契约 |
| --- | --- |
| `workEnd` | 必须等于清单声明值，不能发布其他插件的事件 |
| `nativeID` | 稳定原生根会话身份，非空，≤1024字符 |
| `timestamp` | 真实事件 ISO-8601 时间，可有小数秒 |
| `state` | `running` / `stopped` / `closed` |
| `reason` | stopped 必填：`question` / `approval` / `turnEnded` / `failure` / `rateLimit` / `contextExhausted` / `unclassified` |
| `isChild` | 可选布尔值，默认 false；子会话不进入提醒 |
| `target` | 可选对象，含 processID、tmuxPaneID、sourcePath 必要元数据；应用身份由清单覆盖 |

只使用可信原生事件或增量日志，正文关键词和“很久没输出”不能推断原因。启动/重新启用从新活动开始，不回放历史记录。日志实现保持完整行、EOF 基线、截短/轮转、关闭水位；公共过滤、排序、重复/乱序、已查看、声音与 Hold 交给 Char。

监控 target 可传 `terminalSessionUUID` 与 `terminalIdentityObserved:true`：仅转交原生观察的终端绑定，不用目录／标题猜 UUID。CLI 清单为 Warp Stable 时，宿主只对已观察绑定允许已知 `dev.warp.WarpOss` 变体；其他 bundle 仍必须匹配清单。准确访问和焦点继续由宿主 Warp 能力验证，单有字段不能宣称 exact。

## 交互扩展 interaction-v1

保留基础 JSONL `version:1`。`feedback`（魔法气泡，Agent 监控插件的标准功能要求）、`intervention`、`sessionFocus` 清单能力要求同包具备 `monitor` 和工作端身份；纯导航/配置旧清单无需升级。`hello` 响应必须显式包含 `extensions:["interaction-v1"]`，反馈还须包含实际可提交的 `feedbackKinds`（`approval`、`questionnaire`、`shortReply`）。没有协商时拒绝新方法和新语义，旧监控、访问与回城继续可用。

普通事件可增加 `target.sessionName`、`target.projectPath`。只有声明 `intervention` 且协商成功的 adapter 才能发送 `intervention:"userInput"`，证明用户在该根会话提交了新输入。事件时间必须是真实发生时间，不能用转发时间重放旧介入。工具继续和自动审批仍是普通 running。

反馈事件使用 `{"version":1,"feedback":{...}}`，内容为：`workEnd`、`nativeID`、`requestID`、`revision`、`stoppedAt`（ISO8601，本次停顿开始时间）、`kind`、完整 `title`、完整 `detail`、`questions`。每个问题含 `id`、完整 `prompt`、`options`（每项 `id/title/detail`）、`multiple`、`required`、`allowsText`、`defaults`（选项 ID 数组）。上述字段必须提供；另可提供 `allowsSupplement`（默认 false，Char 1.3.1 起支持）。它仅用于有选项的问卷，允许保留选项并输入补充文字；`allowsText` 控制是否允许完全自填。未声明时单选与自填仍互斥。插件必须将选项与补充按原生契约转换；审批不允许补充。不是短回复的问卷也可以在原生允许时包含文本。审批只能有一个单选问题，选项是原生支持的决定与范围；短回复只有一个允许文本的问题。

宿主覆盖工作端归属、插件 ID 和进程实例身份。反馈正文与组合答案各最多 256KiB，最多32问题、每问题64选项，其他身份最多1024 UTF-8字节；每进程解码后的待取反馈最多64项，router 当前记录及在途身份各最多64项，关闭会话、已查看或插件实例失效时清理。越界、容量不足或无法完整呈现时保留原生跳转，不开放反馈。输入不进入监控日志或形象事件；关闭窗口后的在途记录仅保留请求及提交身份。

| 方法 | 参数与结果 |
| --- | --- |
| `feedback.check` | params：`nativeID/requestID/revision`；result：相同 `requestID/revision` 和 `valid:true/false`。核验真实未处理的请求，不凭缓存猜有效。 |
| `feedback.submit` | 同上，增加 `submissionID` 及 `answers`：以问题 ID 为键，每个值为 `selected`（选项 ID 数组）和可选 `text`。adapter 必须再次原子核验身份与有效性，只应用一次；result 回显 `requestID/revision/submissionID` 和 `status`。 |
| `feedback.result` | 用相同身份查询原生提交结果；不得通过再次提交实现查询。适配器按实际机制提供，宿主不自动重试未知提交。 |
| `feedback.handoff` | params：`nativeID`，可选 `requestID`；result：`{}`。当使用者点击“进入 Agent”、直接聚焦对应终端会话或关闭魔法气泡时由宿主最佳努力调用；同步阻塞式 CLI Hook 适配器须立即释放等待中的连接以回退至原生交互提示，并将对应请求置为失效。持久进程内 UI 适配器可返回 `{}` 无操作。 |
| `session.focus` | params：前台应用 `processID`；result：真正键盘焦点会话的 `nativeID/processID/verified:true`。不能确认则返回 `verified:false`。后台 active 或可见 pane 不够。 |

提交 `status` 为 `accepted/rejected/unknown/expired/externallyAnswered/canceled`。`accepted` 必须证明原生客户端接收该次答案，`externallyAnswered` 必须证明用户已在其他入口回答该请求；请求消失、自动审批、取消或工具继续不能冒充接收。普通请求仍为3秒，提交前核验与提交共享同一三秒截止时间；用户阅读期间没有在途宿主请求，桥接由 adapter 管理。提交核验超时归为未知，宿主禁止重发。反馈进程随请求通道保持存活，由宿主管理并清理。

宿主同一时间只展示一个窗口，关闭丢弃输入但不取消已发送的原生动作。窗口打开时仅核验该请求，准确焦点只查询前台相关工作端，均共用现有调度。实机能力记录与开发进程 fixture 分别验收；协商成功本身不证明客户端能力。

## 生命周期与成本

- monitor 适配器启用后建立一个进程；ready 才 start。origin 适配器捕获时保留进程以维护 opaque 状态。visit/lifecycle-only 操作按需启动，结束即退出。混合包共享一个适配器进程。
- 自检可能执行，因此导入可信代码后明确授权运行。进程隔离不提供权限沙箱；适配器有当前用户的文件/进程能力。产品没有自动下载运行时或网络遥测。
- 每个请求默认超时 3 秒，生命周期 15 秒；超时拒绝该请求，后续可重试。退出/格式错会失败并清理。帧缓冲≤1MiB，解码后的待取事件≤4096、反馈≤64。超量完整记录按原序暂存到仅当前用户可读写的临时文件（每进程≤64MiB，排空或停止后删除，并回收已消费前缀）；继续读取 RPC 回执。宿主排空本轮本地与插件记录后才推进业务时间。暂存损坏、读取/写入失败或超过预算会报告 unavailable 并终止协议实例，保留已解码记录，排空后允许重连；故障恢复不保证重放无法保存的记录。不要用协议承载大文件或无限突发流。
- 禁用/删除/更新/Char 退出会关闭宿主所属进程。不支持插件自行派生脱离宿主的常驻守护程序；stdin EOF/SIGTERM 后应退出并取消订阅/子进程。
- 不给每个插件添加高频轮询；事件通过 pipe 推送，宿主沿现有500ms批次取出。当前准确 Hold 的存活/焦点检查共享该调度，不遍历所有客户端。
- install/update 必须备份并幂等维护自己所属的记录；uninstall 只移除自己的 Hook/资源，保留用户配置、原生会话和其他插件。不自动启动模型或退出工作客户端。配置就绪不等于已运行会话已重载。

可从 Node/Python 开发，也可带可执行入口（整包受8MiB限制）。缺少运行时应显示 unavailable，不能假装 ready。协议版本1是当前唯一支持版本。
