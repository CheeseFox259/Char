# 0.7.0 当前契约（2026-10-13）

Desktop **26.1007.30912 (20156)**，本地标准库适配器。同一 owner、原始请求／轮次／item 和接收证据仍是提交条件。下面较早版本记录为历史取证，其开发门槛不代表当前配置。

- `item/fileChange/requestApproval` 的整数 ID 与 startedAtMs、原 turn/item，对应活跃 `fileChange.changes` 中完整 path/kind/diff。新增／删除／修改／移动均原样展示；grantRoot、未知字段、过大正文整体回原生。revision 同时绑定 native 请求及完整表单，diff 变化使旧答失效。超大单项 diff 跳过投影，不断开监控。
- `thread-follower-file-approval-decision` 转交原整数 requestId，单次 accept/decline/cancel。和命令路径共用 owner 日志身份、原方法的精确决定及 no-op 否决／顺序屏障，通用 ok 不算 accepted。
- 已知 `item/permissions/requestApproval` 默认开放已知本地 turn／拒绝，移除隔离会话开关；完整 typed permissionRequest 完成回执必须匹配范围，网络 strictAutoReview 保留，未知别名／持久范围不开放。
- 原生 UUID 路由 `codex://threads/<UUID>` 使用指定 bundle 打开。当前没有经核实的准确键盘焦点查询，因此 visit 返回 fallback，不声明 sessionFocus/origin。
- 本轮真实 Luna max 问卷接收已通过；文件审批与额外 profile 的实际原生收发未验收。Luna 当前无原生文件审批工具，未执行文件操作或改变策略来造请求。

---

# Codex Desktop 反馈事实

## 0.5.0：原生权限申请适配（2026-10-13）

仍使用本机Desktop26.1007.30912 (20156)。当前安装CLI只生成experimental app-server JSON Schema，不调用模型；定点提取当前app.asar的 `pending-request-item-panel-770855267df2.js`、`src-BJv5Mk7n.js`，记录在本机 `.local-archive/codex-approval/`。

- `item/permissions/requestApproval`带threadId/turnId/itemId、cwd、permissions、reason和startedAtMs。权限仅使用查证的network.enabled与fileSystem.read/write/entries/globScanMaxDepth；绝对路径及绝对glob完整呈现，特殊根别名需要客户端解析，未知范围或远程环境回落原生。
- 当前UI在detailLevel不是STEPS_PROSE时才提供session范围；插件未核验该模式，只提供所有已查证模式共有的turn与拒绝。拒绝回复permissions={}、scope=turn。通过version1 `thread-follower-permissions-request-approval-response`定向当前owner，以原requestId转交response。网络授权保守保留strictAutoReview=true，并在选项中说明，不关闭客户端逐命令复核。
- owner的ky/J7t只在当前requestId且方法正确时dispatchAppServerResponse，然后写入permissionRequest（requestId、turnId、completed=true、response）、移除请求。新/旧history仅在已知permissionRequest类型的完整对象投影回执；字段级response增量无法判断item类型，全部跳过。提交收到owner成功回执后，在原总期限内请求新的typed snapshot核验，避免普通工具结果占用缓存。只有定向owner成功、原请求已移除、完整权限/范围相同的原请求原轮次完成回执，才返回accepted。通用ok、消失或running均不够。外部已完成的身份阻止旧表单提交，审批身份额外绑定聊天/轮次/item。
- 命令/文件审批有version1 follower接口，但Ey/M7t仅转交决定、移除请求，不保留可关联的决定回执；外层ok也会在请求不存在时返回。按已同意的可靠接收约束继续原生跳转，不声称本轮已实现危险命令审批。
- 正式包配置为空，hello不声明approval，也不发布审批表单；只有开发者permissionVerification=true并明确conversationIDs的隔离会话可验收。实际收发验收缺失时沿用原生跳转，符合已定发布门槛。本机当前0.4.2不替换。

同进程/连接、3秒总预算、未知不重发及成功续题均复用已有协议。权限未获默认选择；已无核验用途的历史权限回执正文丢弃，普通工具response跳过，预算没有放宽。

真实测试复用已授权聊天「Char 原生反馈验收（Luna max）」并显式gpt-6-luna/max，原轮次01a133aa-aa96-77c3-a1f5-945d56ff8d60。仅询问能否申请/tmp/char-native-approval-acceptance的读取权限，禁止修改安全策略或制造危险请求；模型报告没有request_permissions或等价工具，当前策略禁止升级申请。没有生成实际审批，没有权限授予/文件访问，原生审批收发仍待验收；不得把wire/生产host通过算作真实客户端接收。

## 0.4.2 / Char build14：连续反馈（2026-10-13）

本轮两个真实聊天仍用gpt-6-luna/max。用户补充「选项加额外文字」，与原生单选语义冲突：旧宿主允许该组合，适配器明确拒绝。真实界面现双向互斥；成功回执后直接展开同工作端剩余问题，关闭/异常不继续、不自动切应用。独立问题的新表单不继承草稿，结束提醒仍在。

实际Luna输出：A「Char 续题 A 收到： 蓝色，附注：保持原文 🌈 方形」；B「Char 续题 B 收到：保持原文 🌈，连续反馈正常。」。真实CUA操作已安装Char和0.4.2包，B提交后自动展开A，无第二次气泡点击。独立原生入口回答C红色后，Char撤销未提交表单，Luna输出「Char 外部作答 C 收到：红色」；不将IPC入口验证宣称为原生问卷按钮点击。详情与本轮其他检查见VERIFICATION.md。用户插件启用、外观保留，原安装均有备份。

## 0.4.1：真实收发（2026-10-13）

用户授权新建真实测试聊天，测试模型限定 **gpt-6-luna / max**；已通过create_thread显式指定，并在各轮send_message_to_thread保持此设置。聊天「Char 原生反馈验收（Luna max）」只提出颜色/短回复卡片，不读写文件或运行项目命令。

0.4.0真实复现：feedback.check valid=true，submit unknown，之后仍valid=true；本机原生RPC返回 `Cannot read properties of undefined (reading 'length')`。当前客户端app-shared里的 Fm 对text输入直接访问 `e.text_elements.length`；0.4.0只传type/text，未提供text_elements。该异常发生在原生steer输入解析、执行端接收之前。0.4.1添加 `text_elements: []`，不改请求/答案/回执语义。模拟broker新增相同的必填字段拒绝约束，防止测试继续接受原生无效输入。

真实结果：A通过实际适配器提交蓝色，owner及原轮次/提交ID回执accepted、原卡片失效，Luna输出「Char 验收 A 收到：蓝色」；B通过生产CapabilityHost及公开Router转交红色，Luna输出对应红色；C使用已安装0.4.1包经同链路转交「保持原文 🌈，不修改文件。」，Luna完整复述原文。未向其他用户工作聊天提交答案。

原生收发与UI证据分开：真实模型接收已经通过；解锁后CUA确认气泡展开为验收 D 问卷、红色可选择。用户协助完成最终交互并确认正常，原聊天实际收到蓝色、输出「Char 验收 D 收到：蓝色」并结束等待。本轮不声称CUA独立完成提交按钮点击。已用生产IntegrationPluginStore更新既有插件，保留启用状态，验证新适配器PID加载0.4.1包；旧registry/包备份在本机 `.local-archive/codex-native-submit/installed-before-0.4.1/`。

## 0.4.0：新版异步卡片（2026-10-12）

当前安装 `/Applications/ChatGPT.app` 为 **26.1007.30912 (20156)**、bundle `com.openai.codex`。下方26.1002记录是旧版本取证，不能作为新版卡片的实际验收。

用户报告本地代码聊天有选项/输入框卡片时仍显示running。只读原生 version11 snapshot 确认 `requests=[]`、`turns=[]`，活跃轮次位于 `turnHistory.history.entitiesByKey`，`agentMessage` 包含 `id/questions`；每题为 `title/options`，options是字符串数组。原生runtime仍为active。去敏结构记录 `.local-archive/codex-question-still-running/native-questions.jsonl`。不保存正文/答案，不创建聊天或提交消息。

定点读取当前app.asar中的 `app-shared-8bd9d0399038.js`、`app-primary-6f60e9ac4103.js`、`app-initial-6350d04672d0.js`：

- F5t 用 `JSON.stringify(["request_user_input_async", agentMessage.id, questionIndex])` 生成问题身份。
- V5t 仅取inProgress轮次，减去G5t/K5t已答身份；steeringUserMessage只有status=accepted才算，userMessage.content也可表明已答。历史未答但已完成的卡片不属于活跃待答集合。
- I5t 将 `[{questionItemId,question,answer}]` 包在 `<send_user_message_question_reply>` 标签中；原生问卷UI按这条消息通道发送，不走旧的submit-user-input请求ID。
- 原生UI构造turnTrigger=send_user_message_async_question及restoreMessage，当前owner经 `thread-follower-steer-turn` 调用steerTurn。owner回应 `result.result.turnId`；失败或下一轮ID不能确认当前答案接收。该接口只有聊天定向，不提供原子性的问题ID条件写入；提交前刷新快照，提交后必须核对原turnId及原问题身份，跨轮次结果只能unknown。
- Qun先插入pending steeringUserMessage，再在原生turn/steer成功后标accepted。实际只读样本已确认本机accepted消息有clientUserMessageId；普通userMessage没有该关联ID。0.4.0仅以同提交ID、同轮次、同题目及同答案的accepted消息，加owner成功回执和问题已移除来认定accepted；同文其他消息、pending占位、outer ack、running均不足。仍待用户确认真实Char答案送达。

生产投影只保留问题和回答标签消息，跳过普通用户/Agent正文和工具输出，沿用64KiB读取、单帧512KiB预算。状态仅保留活跃轮次和在途/未知提交必要轮次。新版与旧阻塞问卷同时支持；并存审批回落原生。新卡片到达的snapshot及patch、外部已回答、unknown不重发、pending/他人同答案不能确认、同轮次下一卡片不可被旧回执清除均有公开进程wire检查。

## 0.6.0：原生命令审批与日志接收证明（2026-10-13）

版本/身份沿用上述Desktop26.1007.30912，正式原请求样本来自用户指定本地聊天，模型Luna max。原生方法 `item/commandExecution/requestApproval`，整数request ID、thread/turn/item、startedAtMs、kind=command、environmentId=local、完整command/cwd/reason和availableDecisions。本机样本决策为accept、acceptWithExecpolicyAmendment对象、cancel；Char只提供原生存在的单次accept/decline/cancel，不保存或扩大规则。额外权限profile与文件修改方法独立，不能用此验收代替。

当前ASAR定点源码 `src-BJv5Mk7n.js`：`thread-follower-command-approval-decision` version1，参数conversationId/requestId/decision，指定targetClientId；owner调用replyWithCommandExecutionApprovalDecision，然后总是返回ok。Ey仅对仍存在且method相符请求记录Sending server response、dispatch、remove；不存在请求同步记录Request not found(requestId)，会话不存在记录Conversation state not found(conversationId)。收到通用ok不足以证明dispatch。

`app-initial-6350d04672d0.js`：原生通知received approval记录conversationId/requestId/kind，electron增加rendererWebContentsId/rendererWindowId。通知抑制发生在此记录之前；默认主日志不写debug suppressed approval。因此最终版不使用该通知锚点：先给已验证owner/会话发送唯一不存在UUID字符串request ID，按同owner成功回执及原生missing-request日志建立live renderer/log身份，刷新原请求后再提交。原生通知开关与前台会话不影响核验。

主日志实际位置 `~/Library/Logs/com.openai.codex/YYYY/MM/DD/codex-desktop-…-t0-….log`。原始728通知时间11:18:32.987Z，对应startedAtMs=1791890312925；发送决定日志带同整数id、method、renderer与完整response。真实已处理728重发仍RPC ok，但11:46:08.792Z原生日志记录Request not found(requestId=728)，11:46:08.794Z记录随机UUID不存在请求的同renderer错误。该有序日志屏障用于等待此前决定/no-op日志落盘，否决外部已作答导致的空操作；不靠固定延时判定成功，不执行任何额外命令。

已安装0.6.0实际Char UI允许链：原生817 accept，11:52:28.553Z决定日志→.595Z唯一屏障；原Luna聊天输出char-approval-bubble-check。另一路真实cancel经气泡提交后turn interrupted/thread idle；Esc关后仍待审批、重开无选择。接收证明与下游执行结果分别记录，取消不冒充工具成功。日志版本、身份或权限边界不成立时原生降级；采集有界、按需，不保存一般会话正文。

## 0.3.0及以前的历史取证


2026-10-12；测试包0.3.0已实现，**真实请求与答案接收待用户验收**，未在用户Char导入/启用。取证、契约测试和原生端到端分别记证据。

## 安装及公开接口

- `/Applications/ChatGPT.app`实际为Codex Desktop，bundle `com.openai.codex`，版本26.1002.52244、build13536。
- 内置CLI在 `Contents/Resources/codex-cli/CodexCLI.app/Contents/MacOS/codex`；生成ToolRequestUserInputParams/Response schema，不调用模型。请求有threadId/turnId/itemId/isBlocking、问题ID/选项/自填/秘密标志；响应按问题ID包含字符串数组。
- [公开app-server协议](https://learn.chatgpt.com/docs/app-server)描述问卷/审批/resolved。本机Desktop没有默认公开app-server-control socket；另启服务器不等于已有聊天。
- [官方Plan模式说明](https://developers.openai.com/blog/run-long-horizon-tasks-with-codex)确认App可用 `/plan`。是否真正生成某类工具问卷仍由用户验收，普通文字不算原生请求。

## 内部通道与发现

Desktop实际拥有 `~/.codex/ipc/ipc.sock`，目录0700、socket0600，当前用户所有。内部接口不承诺版本稳定、不提供OS沙箱；适配器拒绝符号链接、非当前用户及组/其他用户可写端点，不宣称另有签名对端验证。

只读完成initialize，订阅已有本地聊天得到version11 snapshot，再次following=true会刷新snapshot，退出following=false。没有新聊天、消息、答案修改或正文落盘。去敏取证：`.local-archive/feedback-visual-and-codex/desktop-readonly-probe.log`。

帧4字节little-endian长度+UTF-8 JSON，安装资源上限45MiB。正式实现64KiB分段跳过历史正文，保留投影增量≤512KiB；不沿用临时探查的全历史解码。

只读state SQLite的id/updated_at，条件 `archived=0 AND originator='Codex Desktop' AND source='vscode'`，最近64候选。CLI/JSON subagent来源不纳入，原生parentThreadId非空不发布；仅跟随有Desktop owner的会话，idle/notLoaded且无请求时取消默认订阅。生产包无自定义配置。

## 定点资源契约

只提取app.asar的 `.vite/build/main-B6ZOwXa3.js`、`bootstrap-CTpobVUg.js`、`src-BPM2XJL0.js`相关片段；索引/片段留在本机开发记录，不进包。

- initialize分配clientId；envelope有method/requestId/sourceClientId/targetClientId/version/timeoutMs/params。
- thread-owner-discovery查本地owner；thread-stream-following-changed广播conversationId/hostId/following。
- version11流包含snapshot或baseRevision/revision+Immer patches。基线断裂或owner变化时缓存无效，要求新snapshot。
- thread-follower-submit-user-input定位原owner，以conversationId、**原值native requestId**及原问题ID/选项**文字**转交，不发Char选项编号。
- owner的replyWithUserInputResponse核对当前id及方法，发原生响应，更新userInputResponse并移除请求。未回答时已有completed=false/answers={}占位，答案可能由嵌套answers/completed patch写入。
- 外层ok立即返回；resolved也可能取消/轮次清理。适配器须同时核对定向owner回执、连续新鲜状态、原请求消失、同requestId/turnId completed=true及**同一答案**，不能靠ok/消失/running认定接收。
- 连续停顿保留宿主stoppedAt，不虚构running；在途出现另一pending永久标记，不能返回accepted清掉后续提醒。
- 审批有follower方法，但没有验证过的决定接收契约；首版不开放。

以上支持实现和模拟wire测试，**不能证明真实执行端已收到Char答案**；用户须在原聊天核对收到的答案与输出。

## 图标

官方安装资源 `/Applications/ChatGPT.app/Contents/Resources/icon-codex-light.png` 原样复制到源码和包内 `icons/client.png`。已打开核对图像，PNG格式检查通过。原始/交付SHA256均 `de7d43f3386105ab20952958c2c25beb0d903e2aeb6e1aef57c49a648c0d1c07`。气泡小尺寸呈现待用户。

## 未验收范围

真实问卷/短回复生成、Char交互、原聊天接收、异常跳转/回城、热维护待用户。审批、秘密输入、多选、cloud/远程、子Agent、准确聊天导航/焦点及外部用户介入不列首版支持。并存独立pending或表单过大只走原生；不兼容/超时/未知不盲发按键、不重试。

## 原工作端接入修正

0.2.0 使用独立 workEnd，用户点击旧 Codex 气泡时没有反馈能力，这是本次失败路径。0.3.0 沿用 `builtin.agent.codexDesktop / codexDesktop`，导入替换原条目；不声明包图标，使用原应用图标。Char build 13 对显式 monitor 接管的工作端停用对应日志观察，并拒绝旧批次；恢复内置插件后日志观察恢复。已观察 active／待反馈→idle 时产生 turnEnded 提醒；冷启动 idle 不补播。已加载 idle 保持订阅，仍最多64个根聊天。旧问卷回执与终态先后两种顺序都不会清掉长回复提醒。真实问题与答案接收仍待用户，取消/完成分类及原生故障恢复未验收。
