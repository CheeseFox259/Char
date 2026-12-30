# 气泡展开与原生反馈接入指南

Char 的统一气泡展开交互称为**魔法气泡**：会话选择、问卷和审批沿用同一气泡外观。**魔法气泡为默认开启的正式功能，也是所有 Agent 监控插件的标准功能要求。** 插件提供请求内容和可靠的回答通道，宿主负责显示、输入、提交、连续答题续展和交接回退。参考实现覆盖持久 IPC/服务桥接（[Codex Desktop](../integrations/codex-desktop-feedback/README.md)、[Kimi Code](../integrations/kimi/README.md)）、进程内 Promise/waterfall 桥接（[pi](../integrations/pi/README.md)、[DeepSeek Harness](../integrations/deepseek/README.md)）以及同步阻塞式 CLI Hook 桥接（[Claude Code](../integrations/claude/README.md)、[Codex CLI](../integrations/codex/README.md)）；各客户端支持矩阵与边界见[能力清单](plugin-feedback-gaps.md)。完整字段、方法与限额以 [interaction-v1 协议](capability-adapter-protocol.md)为准，产品规则见 [ADR 0011](adr/0011-request-scoped-native-feedback.md) 与 [ADR 0014](adr/0014-standard-magic-bubble-and-blocking-hook-handoff.md)。

## 1. 先成立原生能力，再开放按钮

一项反馈能力需要三个独立证据：

1. 当前原生请求属于哪个根会话、哪个轮次，由哪个客户端 owner 持有，是否仍有效。
2. 回答能送到这个既有请求；不能启动替代会话，也不能向前台窗口盲发按键。
3. 原生客户端确实接收了本次回答；原生 RPC 返回 ok、请求消失、Agent 恢复 running 都不足以单独证明。

只有三项成立，才声明该类别可提交。问卷、短回复、命令审批、文件修改审批及额外权限范围分别验收，不能以一种审批通过推导全部审批都可用。运行中任意追加指令不属于反馈；没有原生请求身份的普通文字提问仍进入 Agent。

## 2. 共用宿主气泡，保持一步可达

魔法气泡默认开启（使用者仍可在 **设置 → 注意力与声音 → 魔法气泡** 中关闭；设置 → 集成插件列表会为声明 `feedback` 的插件显示专属气泡图标）。有提醒时点击处理当前优先提醒：可靠反馈展开，否则直接进入 Agent。没有提醒且存在多个会话时才展开会话选择；单会话直接进入。插件不要再做独立窗口、额外入口或自行实现会话菜单。

所有点击气泡衍生的界面使用同一个气泡延展：保留图标与视觉风格，形状过渡为圆角矩形，背景由透明渐变到模糊。内容仅显示当前问题／完整审核主体，底部两个按钮：**进入 Agent、提交**。宿主处理布局、单页题目切换和高度适配，不出现滚动条；完整内容不能放入当前屏幕时进入 Agent，不截断危险命令或授权范围。

同一时间只有一个展开窗口。Esc 或点击外部关闭，丢弃所有未提交输入；再次展开重新读取当前请求。关闭审批界面不是拒绝或取消原生请求。尚未确认原生收到回答时保留提醒；展开本身不建立 Hold，实际跳转才沿用回城规则。

## 3. 请求身份比显示状态更重要

清单声明 `monitor`、`feedback` 和独立的 `workEnd`；hello 协商 `interaction-v1` 并报告实际支持的 feedbackKinds。只支持问卷时不要宣称 approval。每项反馈关联当前 sessionID、stoppedAt、adapter 实例、nativeRequestID 与 revision，身份贯穿 check、submit、result 和事件；进程重启或新停顿使旧对象失效。

`monitor` 上的 running / stopped 不能替代反馈集合。新版 Codex 异步问题放在活跃轮次的 `agentMessage.questions`，即使 `requests=[]`、运行状态仍为 active，也可能正在等待回答。必须查已回答集合并仅投影当前轮次；用会话标题、目录或“最后一条消息”猜请求会让不同聊天相互覆盖。

Codex 的异步问题身份是原生问题项 ID 序列化值，提交包含对应 questionItemId。标题缺失时提供可读回退，避免整个请求被宿主拒收。问题项、选项与回答分开保存，不用显示文字充当跨请求身份。

## 4. 表单与提交

按原生语义映射单选、多选和自填。Codex 单选的“选择选项”和“填写其他答案”互斥：编辑文字时清空选项，选择选项时清空文字；不要把两种答案拼接成客户端不支持的混合回答。无选项的问题可以表示明确请求的短回复。秘密输入、未知题型和未验证的多选回到原生界面。

check 在显示前和提交前重新核对请求及 revision。提交开始后禁用重复提交，每次生成唯一 submissionID。身份变化、超时、窗口关闭和外部作答都不能把旧回答发给下一题；未知结果不自动重发。普通请求从入队起共享协议规定的总期限，不给每个子操作重新计时。

Codex 异步通道向同一 owner 发送 `thread-follower-steer-turn`；文本项必须含 `text_elements: []`，答案使用原生 `<send_user_message_question_reply>` 结构。缺字段曾导致表面提交、原生仍等待。accepted 要同时匹配原轮次、提交消息 ID、原生 accepted 回答消息及问题／答案；旧阻塞问卷另有 request/completed/answers 回执，不能混用证据。

## 5. 命令审批：完整范围和真正回执

Codex 已验收的本地 `item/commandExecution/requestApproval` 显示完整命令、工作目录、原因和本次授权范围，无默认选择。仅投影客户端 availableDecisions 中存在的允许本次、拒绝、取消；长期规则、会话授权、网络扩展及额外文件权限不由该路径代办。未知字段、远程执行、stdin 或过大正文均回到原生。

这一客户端对已消失的审批请求也可能返回 ok。参考实现因此在按需请求 worker 中使用有界的原生主日志增量核验：先通过唯一不存在的字符串请求绑定同一 renderer 和日志位置，重新检查原请求，发送一次真实决定，再用另一个唯一不存在请求作为日志顺序屏障。只有屏障之前同 ID／方法／renderer 的完全相同决定、同 owner RPC 和请求移除同时成立才确认。原请求“Request not found”否决成功；外部先作出同样决定也不能误算 Char 成功。字符串探针不会匹配该类别的整数原生请求，不执行额外命令。

这属于 **Codex 当前版本的实现细节**，其他插件优先使用正式原生确认回调，不复制私有方法或日志格式。没有可靠回执便保持提醒、进入 Agent。日志缺失、轮转、身份改变、顺序屏障未到或结果未知都不重发。原生通知可能因目标聊天在前台而被抑制，不能拿通知事件作为必需身份锚点。

## 6. 连续问题与外部介入

成功核验后收起已回答请求，再按注意力顺序查找同一工作端下一项有效反馈，直接展开；支持来自不同聊天的顺序处理。不能继续使用第一次打开的 session/request，也不能仅因第一个提醒已查看而把第二个当运行会话跳转。等待下一请求时保留关闭能力；使用者关闭后不再自动展开。任何错误恢复普通提醒路径，不自动跳到另一个请求。

用户在原生界面回答时，可靠的当前请求接收事件使该请求过期。仅将应用切到前台不等于准确会话已查看；精确焦点或可信用户介入才清除对应提醒。Agent 自己继续运行不能冒充用户介入。新停顿仍产生新提醒，旧回执不能清掉它。

## 7. 性能、私密内容与测试层级

默认 monitor 不就绪时保留内置观察；宿主每10秒重探未就绪 monitor，待原客户端出现再切换观察代际，旧批次不能跨代进入。

原生事件读取线程不能等待日志扫描、RPC 或提交，也不能在共享状态锁内做文件 I/O；慢磁盘曾使结束事件错过期限。使用有界 worker、会话／请求缓存、帧和投影预算，超出预算整体撤销操作能力，不截短请求继续提交。Codex 常驻一个标准库 Python 进程，命令日志仅按需读取；正文与草稿不由 Char 持久化，不自动记录答案。宿主以 `python3 -B` 运行 Python 适配器，避免导入产生缓存、修改签名 App 内的插件资源；最终 App 运行后还要复验签名与资源字节。

按以下层级验收最终生成包：

| 层级 | 必须证明 |
| --- | --- |
| SDK / stdio 契约 | hello、清单、check/submit/result、一次提交、超时、EOF、外部处理、错 owner/revision、下一停顿、未知不重发；包搬离源码仍运行 |
| 生产 host / router | 正确工作端解码、实验开关、输入语义、旧回执不能清新提醒、多个会话顺序展开、关闭中止自动续题 |
| 真实 Char 控件 | 同气泡延展、透明到模糊、完整内容无滚动、Esc/外部关闭无草稿、提交时不可重复点击 |
| 真实客户端 | 原请求收到原文答案并继续原聊天；审批允许的命令仅一次执行、取消不执行；目标在前台仍有效；分别记录版本、类别和结果 |

模拟 wire 或 UI fixture 只能证明其对应层，不等于原生能力。[feedback-fixture](../examples/integrations/feedback-fixture/README.md)用于 UI 开发；[Codex 验收记录](../integrations/codex-desktop-feedback/VERIFICATION.md)区分真实问答、命令审批和未验证权限。性能实现未变时复用采样，声明适配器成本与整套 UI／模型成本的区别。

开发顺序：先确认一类真实请求 → 用公开协议做一次完整收发 → 核验原客户端结果 → 补竞态与资源限制 → 声明该类别 → 从唯一源码生成包。宿主交互已存在，其他插件只需补齐自己的原生通道。

## Pi 的原始 Promise 桥接经验

Pi 1.1.0 的 select/input/confirm 可以保留原生弹窗，并给同一调用增加 Char 入口。桥接返回的 Promise 完成后，原始工具继续；使用原生 AbortSignal 收起同一弹窗。先占有 pending 再 abort，防止关闭事件先把回答改成取消。原生作答与 Char 提交竞赛只允许一个结果，新 submissionID 不能复用已完成请求的 accepted；同 ID 同语义仅重取回执。

不要把 generic confirm 标成“允许本次”：原始正文可能有其他范围，按钮只能保留确认／拒绝语义。select 也不能按标题猜权限；input 的 placeholder 是格式提示，需一起显示。false 可能来自原生 Esc／超时，不能当作可靠外部用户介入。editor/custom 没有相同可中止契约，保留原生。

endpoint 初始化包括 socket、权限、注册文件、UI 包装；任一步失败都回滚、恢复原生 UI、清理自有资源。连接失败必须关闭已建立 socket；写入、读取、锁等待共享绝对期限，慢订阅与 hook 事件读取分离。注册记录含私有实例 nonce，正文与答案只在内存，不写事件 spool。维护自检文件一致也不等于旧 Pi 已重载，用户需 `/reload`。

## 选项与补充文字

默认单选与自填互斥，保持 Codex 的原生答题规则。Pi 的已识别 `question`／`questionnaire` 扩展支持编辑选项：问题提供 `allowsSupplement: true` 后，宿主保留 `selected` 和 `text`，切换选项也保留补充。`allowsText: false` 时仍必须选项，不允许以补充替代选项。原生不支持的插件不要声明该字段。

Pi 将选项 label 与 trim 后的补充以空格连接，并以原生 `wasCustom` 答案返回；questionnaire 保留对应一基 index，完全自填使用 Other 的 index。question 的自定义答案按原契约省略 index。关闭窗口仍丢弃全部输入，审批仍只传原生决定。

魔法气泡在展开前仍核验当前请求；起点捕获不阻塞展开，只在进入 Agent 时等待结果。关闭时释放迟到的起点，不将其带入新窗口；回城规则沿用当前设置。透明至模糊过渡和单页完整内容检查继续生效。

## 同步阻塞式 CLI Hook 与 `feedback.handoff` 交接

Claude Code CLI（`PermissionRequest`、`PreToolUse` 的 `AskUserQuestion`）、Codex CLI（`PermissionRequest`）与 Antigravity CLI（`PreToolUse`）通过同步阻塞命令 Hook 等待决策。接入此类通道时必须遵守三条规则：

1. **等待期留在适配器套接字，不占用宿主 RPC 预算**：短生命周期 Hook 子进程连接到常驻适配器的私有 `0600` Unix 流式套接字（可复用 `integrations/native/char_hook_feedback.py`），宿主 `feedback.check` 与 `feedback.submit` 仍是毫秒级普通 RPC。
2. **内核管道刷新后才确认 `accepted`**：Hook 子进程收到适配器下发的 JSON 后，先写入自身 `stdout` 并完成 `flush()`，再向套接字回传 `{"status":"flushed"}` 确认；管道断裂或子进程提前退出（如终端 `Ctrl+C`）只能记为 `unknown` 或 `canceled`。
3. **即时交接回退（`feedback.handoff`）**：同步 Hook 阻塞期间，CLI 往往尚未渲染自身的终端确认提示。当使用者点击魔法气泡的 **进入 Agent**、直接切回对应精确 Warp 终端窗格或在设置中关闭魔法气泡时，宿主会调用 `feedback.handoff`（`params: {"nativeID": ...}`），适配器立即通知阻塞中的 Hook 以原生回退输出退出（如空 `stdout` 或 `{"decision":"ask"}`）并将请求置为 `expired`，保证终端切到前台时原生交互提示立即可用。
