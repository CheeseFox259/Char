> 2026-10-14 计量更正：旧 `proc_pid_rusage` CPU 测量把 Mach ticks 当作纳秒，相关 CPU 数字失效；脚本现按 `mach_timebase_info` 换算并记录原始 ticks/timebase。内存与功能证据不变，日常实測及范围见 [性能记录](../../docs/performance.md)。

# 0.7.0 本地补齐验证（2026-10-13）

开发构建默认版本 0.7.0，已发布 Char 1.3.0 默认仍为 0.6.0。本轮未替换用户安装应用或发布新 Release。以下当前证据优先，后文保留历史记录。

- 公开 adapter stdio／native wire **64 项通过**：完整文件 diff 与原 follower 请求、diff 内容变化／grantRoot 扩大使旧提交 expired 且未 dispatch、大型 diff 保留审批提醒不断线、已知权限 profile 默认接入、同一 pending 中间快照不误使问卷 unknown，既有 owner／原请求／接收竞态继续通过。
- 新隔离聊天「Char 本地插件验收（Luna max）」明确使用 **gpt-6-luna/max**。实际 0.7.0 adapter 返回问卷 accepted，同一原生聊天输出 Blue，结束等待。初次实际出现 unknown 但原聊天收到 Blue，定位为 form-bearing revision 与 raw-native revision 混比；已分离两者并加公开回归，第二次真实接受通过。
- 命令允许／取消保持 0.6.0 真实气泡证据，当前协议回归通过；不以它证明文件审批或额外 profile。当前 Luna 无原生文件审批工具，未申请、未修改文件；这两类真实收发仍未运行。
- 指定 UUID 的 Desktop 路由已实现；准确键盘焦点没有查证接口，不声明 sessionFocus／origin，只返回 fallback。CUA 被工具明确禁止控制 com.openai.codex，因此未进行本轮自操作 Desktop UI 验收；没有通过其他 UI 手段绕过。
- 本轮本地客户端延迟 fixture p95 **0.276ms**，40帧／685440字节突发全部收到；它证明 wire→adapter，不包括宿主500ms调度和动画。

- 性能：最终系统 Python adapter 预热3秒＋20秒，单核CPU **0.0753%**、RSS **20.94MiB**、physical **16.03MiB**、启动50ms、退出0。相同系统 Python 空运行时对照为 CPU0%、RSS7.75MiB、physical4.73MiB；0.6.0 旧样本 RSS12.44MiB，但原生会话集合已变化，不算严格版本对比。CPU/RSS/延迟达到轻量目标，physical 比15MiB目标高约1MiB，明确未达；有界缓存保留正确请求，不为达标删除有效状态。本机实际宿主 PATH 优先 Homebrew Python 3.13.5；该运行时采样 CPU **0.0443%**、RSS **30.02MiB**、physical **18.67MiB**、启动42ms，空运行时对照 RSS13.66MiB／physical6.58MiB。此配置 CPU/延迟达标，RSS 与physical未达轻量目标；保留当前标准库实现及可靠状态边界，不以系统Python样本冒充默认成本。测量不含Char UI/Desktop/模型/WindowServer。发现SQLite连接只提交但未显式close，已修复生产发现与测试fixture；未把修复当作全部内存归因。

原始去敏记录在本机 `.local-archive/complete-codex-pi/`；完整使用流程见 [USER-ACCEPTANCE.md](USER-ACCEPTANCE.md)。

---

# Char 1.3.0 默认集成检查

2026-10-13，默认运行包保持 0.6.0；本次不发新的模型请求，复用下述真实 Luna max 收发证据。

- 生产 IntegrationPluginStore：新安装、旧内置更新、后续版本资源迁移、启用状态、删除及恢复、同 ID 自行导入替代包保留均通过。
- 公开生产 host：先隐藏临时原生 socket，确认插件不可用时保留本地观察；恢复 socket 后，自检本身不接管，成功 start 才切换提供者，原问卷仍完成关联接收。未知原生参数未开放。
- Python 适配器以 `-B` 启动，公开 host 检查禁止写入包内缓存；默认包随应用资源保持只读。
- 实际构建的 Char.app 使用临时配置启动，确认 canonical 0.6.0 的 app-owned package 加载进默认目录；动态导入、禁用、更新、删除及模拟往返通过，未触碰用户目录。
- 真实 AppKit 开发反馈窗口验收通过：模糊透明度在延展过程中为 0.274、Esc 重开与提交回执、多会话气泡菜单、外部关闭及两屏四处边缘；模拟 Agent 不替代原生结果。
- 项目完整检查与最终包58项 wire 检查通过；自检/启动回归随后通过生产 host 快测。Universal 发行附件按发布工作流再次构建、校验后公开，产物验证不替代 Intel 实机验收。

下面保留已完成原生验收和历史检查，版本日期与客户端边界各自适用。

# 0.6.0 命令审批：真实气泡允许／取消通过

2026-10-13，用户提供本地聊天 `01a13007-6515-7d00-98f8-0bc17a8b9deb` 并授权代测。所有原生测试明确使用 **gpt-6-luna / max**，不改安全策略、不保存规则、不访问文件，仅提出 `/bin/echo` 的审批。Char **1.2.0 (14)**、Desktop **26.1007.30912 (20156)**，当前安装插件 **0.6.0** 且开启。

根因：前版只接入 `item/permissions/requestApproval`，用户实际测试的是 `item/commandExecution/requestApproval`，所以点击走原生。命令 follower 的通用ok对不存在请求仍成功，不能单独视为收到答案。

| 层级 | 实际结果 | 范围 |
| --- | --- | --- |
| 真实原生收发 | 原始审批728经正式适配器确认accepted；同聊天最终输出 `char-approval-native-check` | 提交绑定原thread/turn/item/request/owner，未保存规则 |
| 真实气泡允许 | 点击既有Codex气泡，完整命令/原因/目录，无默认；允许本次→提交；原生817 accept与日志屏障对应，原聊天最终输出 `char-approval-bubble-check`；随后将原聊天置前台，最终版也能展开并提交 `char-approval-foreground-check` | 使用当前安装包，不靠测试fixture替代原生 |
| 真实关闭／取消 | Esc关闭仍待审批，重开无选择；选择取消→提交后原聊天turn interrupted、thread idle | 原命令未执行；保留原生cancel语义 |
| 空操作取证 | 已完成728再发相同决定仍ok；原生同步记录 `Request not found requestId=728`，紧随其后的随机不存在请求记录同renderer | 证明仅靠决定日志/请求消失会误认外部作答，新增日志屏障与否决 |
| 最终生成包 | 系统Python3.9.6公开stdio/native wire **58项通过，59.50秒** | 外部同决定+no-op、错决定/renderer、无屏障、屏障后迟到、inode轮转、旧范围失效、重复提交、已有问卷等 |
| 事件与总期限 | 文件系统open故障注入0.6秒，原生结束事件先于check结果到达，旧check返回false | 不mock适配器内部；日志核验在worker且不持状态锁，原2.7秒总期限 |
| SDK／项目 | 最终包格式通过；`bash scripts/check.sh`通过，包含生产host→Router→command receipt分支 | Native broker为隔离fixture，与真实UI证据分别记录 |
| 审查 | 固定点0.5.0工作副本，两轴发现同决定竞态、读取线程阻塞和stat轮转错误；修复后无剩余Spec/Standards问题 | 未审查本轮无关的历史改动 |
| 性能 | 最终默认发现模式，预热3秒＋20秒采样：单核CPU **0.0636%**，最大RSS **12.44MiB**，最大physical **12.94MiB**，退出0 | 系统Python；不包含Char UI/模型/Desktop成本，不代表提交延迟测量 |
| 安装 | 通过生产IntegrationPluginStore把既有Codex升级0.6.0，热加载ready说明已核对 | 保留启用状态、实验开关、桌宠形象/主题，无Desktop重启 |

接收核验要求：当前有效请求和同owner RPC成功、定向同owner、同会话的唯一不存在请求所建立的live renderer/log锚点（不依赖通知）、同日志inode水位之后且屏障之前的唯一原始决定、fresh同owner已移除原请求。随机UUID字符串的不存在请求形成同owner日志屏障；任何原请求不存在、方法异常或会话丢失记录否决成功。屏障缺失或超时结果unknown，不能自动重发或续题。日志只按需有界读取，Char不保存命令、草稿或自己的审批日志；客户端会留下少量原生无操作错误记录。

**未验收／保留原生：** 额外文件／网络权限 profile 仍需 `permissionVerification=true` 且明确隔离会话；文件修改审批、永久/本会话扩大授权、stdin、远程、未知字段/过大表单未开放。锚点/日志不可得或轮转时直接进入Agent。前台会话已真实气泡提交并接收；无通知日志的公开回归先红后绿。外部同决定竞态通过公开wire及真实no-op日志取证验证，未伪称同时操作两个真实UI的竞态已经实测。原聊天当前idle，无待审批。

本机证据 `.local-archive/codex-command-approval/`：固定点baseline-0.5.0、native-result.json、final-package-tests.log、performance.json、升级前registry。当前运行包与源码/生成包逐文件匹配；历史记录如下，旧版本的能力门槛不代表0.6.0现状。

# 0.5.0 历史：权限 profile 代码完成，原生验收未完成

2026-10-13，用户授权继续权限审批适配、代测，模型仍限定gpt-6-luna/max。源代码及生成包0.5.0完成，**正式配置不声明approval、不发布权限表单**；没有替换本机已通过真实问卷验收的0.4.2。

| 层级 | 实际检查与结果 | 边界 |
| --- | --- | --- |
| 当前原生契约 | 当前Desktop26.1007.30912安装CLI生成JSON Schema、ASAR定点源码证明permissions请求、turn/session及permissionRequest完成回执；follower方法version1 | 查证协议，不代表本轮原生接收通过 |
| 请求与决定 | 原范围完整呈现、无默认、仅本轮允许/拒绝；权限变化使旧表单过期；外部完成即禁止旧提交；拒绝授予空权限；网络保留strictAutoReview | 临时Python进程/Unix wire，非真实授权 |
| 接收与资源 | owner成功+同一请求/轮次/完整范围的typed snapshot回执，3秒共享期限；ok单独无效、unknown不能重发、下一请求不能被旧回执清除；跳过普通工具的大snapshot/response增量 | 最终系统Python包44项通过，30.65秒；大增量回归防断开连接 |
| 默认能力门槛 | 正式空配置不协商approval；只有permissionVerification=true且明确conversationIDs的指定隔离会话才开放核验 | 公开hello回归，正式包保持原生跳转 |
| 生产宿主 | 最终包搬到临时目录，CapabilityHost解码 → Router审批表单/无默认 → 一次提交 → 同范围回执accepted；原问卷同组通过 | 是完整Char生产链路，native broker仍为fixture |
| 项目 | bash scripts/check.sh与生产格式/inspect通过 | 不替代真实Desktop授权验收 |
| 审查 | Standards发现普通工具response增量可导致投影溢出；Spec发现未验收仍开放审批及原生部分模式无session选项；三项均修复、两轴复核无剩余缺陷 | 固定点0.4.2工作副本diff，不涉及其他历史变更 |
| 轻量性能 | 最终默认包20秒只读原生观察：单核CPU0.0543%，最大RSS16.34MiB、最大physical12.59MiB，退出0 | 系统Python3.9.6，21样本/1秒、预热3秒；不测UI成本/提交延迟，空Python对照复用此前同运行时 |
| 真实审批 | 已授权Luna max聊天报告没有request_permissions或等价工具，当前策略禁止权限升级；未生成审批，未授予权限/访问目录 | **未验收**，没有用问卷、fixture或通用ok冒充真实审批 |
| 当前安装 | 保留Char1.2.0(14)和插件0.4.2，0.5.0代码/包留工作区 | 不修改用户配置/安全策略，不关闭其他聊天 |

真实受限轮次01a133aa-aa96-77c3-a1f5-945d56ff8d60；仅拟请求/tmp/char-native-approval-acceptance读取权限，明确禁止修改策略或制造危险命令。指定隔离native请求尚不可得，所以不能宣称权限审批已可用。命令/文件审批缺可关联决定的回执仍原生处理；原生detailLevel未核验，不提供更宽的session授权。后续仅在确有原生请求时验证真实决定与执行端接收，再开启正式能力。

本机证据 `.local-archive/codex-approval/`：baseline-0.4.2、schema、red.log、permissions-green.log、review-fixes.log、final-package-tests.log、full-check.log、performance.json、review.diff。仅本机日志/合成数据，不进运行包。测试辅助进程已退出，原验收聊天idle，无待审批/待答请求。

以下为此前版本的历史记录。

# 0.4.2 / Char build14 连续反馈与混合输入修复

2026-10-13，用户补充两个聊天同时待反馈、选择选项并输入文字后回答无效。本轮原生模型均显式使用 gpt-6-luna / max，不提交到其他工作聊天。

根因已复现：宿主允许单选的选项和自填同时提交，但插件按原生二选一语义拒绝，导致结果未知、该提醒成为仅跳转并挡在下一题之前。Core回归修前明确失败，修后禁用这种组合；真实UI双向互斥，输入文字取消选项，选选项清空文字。插件0.4.2另修正多题空header被拼成「 / 」的标题；原生答案格式沿用0.4.1。

成功续题遵循同工作端的当前有效请求队列，仅accepted触发。原生恢复/结束先于回执时保留禁用提交窗口；Esc、外部点击、准确原生介入、实验关闭、实例更换及失败/未知不续题。下一题核验期间可关闭；过期/异常/过大只收起保留提醒，不自动切应用。原轮次结束长回复提醒保留。

| 检查 | 实际结果 | 证据边界 |
| --- | --- | --- |
| 修前双聊天纯选项 | A蓝色、B红色均在原聊天收到 | 不将两个聊天本身误判为提交根因 |
| 最终真实UI连续反馈 | B短回复提交后无需再点击，直接展开A的两题问卷；A新表单空白，末题提交后收起 | CUA操作真正已安装Char/插件，真实Desktop与Luna接收 |
| 单选/自填 | 选择蓝色→输入取消蓝色；自填→选择红色清空文字；最终自填再取消红色 | 完整真实控件状态，未拼接客户端不支持的组合 |
| 多题与原文 | A收到「蓝色，附注：保持原文 🌈」及「方形」；B收到「保持原文 🌈，连续反馈正常。」 | 原聊天逐字复述，均结束等待 |
| 关闭无草稿 | B输入临时草稿、Esc关闭、重开为空；仍可正常回答 | 真正Char界面 |
| 外部回答 | C表单留有未提交草稿；独立原生入口提交红色后Char撤销表单，Luna输出「Char 外部作答 C 收到：红色」 | 独立IPC ingress，非原生卡片按钮点击；没有经Char提交草稿 |
| 失败/未知/过期/关闭 | Core公开输入输出覆盖停止续队、其他聊天仍可打开、保留结束提醒；最终包wire覆盖外部回答、unknown不重发、同轮下一请求及审批并存降级 | 无人为断线/危险审批/取消用户任务 |
| 原生UI审批/问卷 | 两种隔离开发fixture通过真实AppKit交互smoke，包括Esc、提交/回执、菜单与2屏4边缘 | 宿主控件验证，不是Codex审批授权；Codex审批仍仅进入Agent |
| 回归 | 最终系统Python包28项、Core、生产host及bash scripts/check.sh全部通过 | 首轮Warp既有fixture遇空JSON竞态；单独及完整复测通过，未修改无关生产代码 |
| 审查 | Standards无发现；Spec两项续题关闭/自动跳转问题已修，复查通过 | 对本轮固定点的工作树diff |
| 安装 | Char1.2.0(14)、Codex插件0.4.2已安装且启用；外观图标保留、签名验证与去签名执行码比对通过 | 原应用/registry/插件均备份，未重启Codex Desktop |

日志及合成测试记录位于本机 `.local-archive/codex-feedback-queue/`。独立入口诊断脚本首次缺restoreMessage被拒绝；补齐后回执、原聊天及旧UI撤销已确认。其退出时Python后台线程stderr竞争已在辅助脚本清理阶段修正，并以不发送答案的只读探测验证正常退出；没有再次发送已接收答案。临时脚本未进入交付包。两个测试聊天现已idle，不留待回答请求。常驻监控机制未改，性能证据复用0.4.0；不声称新的UI延迟、原生审批、跨工作端自动续题或其他Desktop版本验收。

以下是此前版本的历史记录。

# 0.4.1 原生提交修复与真实验收

2026-10-13；用户移交真实测试权利，要求新会话使用Luna max。已新建「Char 原生反馈验收（Luna max）」并显式使用gpt-6-luna/max，不采用Sol测试会话，不触碰其他工作聊天的请求。

根因：0.4.0向steer发送的文本输入缺少text_elements。原生Fm在该字段上访问.length并返回错误，问卷仍待答。0.4.1补齐空数组。公开wire回归修前None≠[]，修后通过；broker也拒绝缺失字段，模拟服务不再默许真实客户端无效格式。

| 检查 | 结果与证据 | 范围 |
| --- | --- | --- |
| 原生红→绿 | A：旧包unknown且check仍valid；修正后accepted、check失效、Luna准确复述蓝色 | 真实Desktop/执行端，不是模拟broker |
| 最终包与生产宿主 | B：CapabilityHost→Router打开/提交→原生红色accepted→Luna复述红色 | 真正宿主及原聊天，UI点击不在此项 |
| 已安装包短回复 | C：已安装0.4.1包→CapabilityHost→Router→中文Emoji原文→Luna完整复述，提醒确认清除 | 真正原生无选项卡片及执行端 |
| 用户安装更新 | 生产IntegrationPluginStore替换既有Codex，保留enabled=true，观察到新包PID启动 | 原注册表及旧包已备份；未重启工作客户端 |
| 回归与项目检查 | 最终包27项wire检查、生产host解码/router检查及scripts/check.sh | 详细结果见本轮日志 |
| 界面交互 D | 解锁后CUA展开真实问卷并选择红色；用户协助完成最终交互并确认正常，原聊天收到蓝色、结束等待 | 用户完整交互验收通过；不声称CUA独立点击提交；UI代码未改 |

本机日志 `.local-archive/codex-native-submit/`：real-red.log、real-diagnostic-2.log、real-green-A.log、real-host-green-B.log、real-host-green-C.log、final-package-0.4.1.log、full-check-0.4.1.log。测试仅有合成颜色/句子，原生报错调试代码只在本机临时诊断副本，未进入交付包。监控/缓存机制与0.4.0相同，复用上一版性能采样；本轮不声称新的UI端到端延迟。旧阻塞问卷、审批及原生多人/多请求竞态没有新增真实测试声明。

以下记录是0.4.0及更早版本的历史检查，不能覆盖0.4.1真实验收结论。

# 0.4.0 新版异步卡片修复验收

2026-10-12—13；本次只交付测试包，用户插件未被自动导入/启用，未创建聊天、调用模型或提交真实答案。

用户精确症状已复现：Desktop 26.1007.30912 的 active 本地聊天，`requests=[]`，`turnHistory.history.entitiesByKey` 内存在 `agentMessage.questions`。公开Python进程wire回放修前输出running，修后为stopped/question并提供正确身份的反馈。新通道沿用原Codex工作端和图标。

| 检查 | 实际结果 | 边界 |
| --- | --- | --- |
| 最新原生结构 | 只读snapshot和当前安装资源证明新问题身份、已回答集合及steer提交序列；生产投影能排除已有聊天中已回答卡片 | 没有发送答案；本轮收尾时现有问题已处理，未制造新问题 |
| 宿主实际接入 | 最终Python包搬到临时目录，生产CapabilityHost → feedback解码 → Router展开 → 一次提交 → 同owner/turn/问题/答案/clientUserMessageId回执通过 | Unix原生wire fixture，不是用户Desktop答案接收；空标题修前宿主拒收，已红→绿 |
| 最终包进程检查 | 系统Python3.9可搬迁包27项通过 | 含新卡片snapshot/patch、外部答案失效、unknown不重试、pending/他人同文不误认成功、同轮次下一题保护 |
| 累计预算 | 分批20个30KiB小patch跨越512KiB，修前无降级、修后保留question提醒并撤销可操作投影 | 公开wire regression；整块丢弃，不截短表单 |
| SDK格式/inspect/replay | canonical包VALID，readiness=ready，fixture 1 event/1 bubble/1 attention item | 临时catalog，只读握手；未启动真实提交或导航 |
| 项目要求 | `bash scripts/check.sh` 全部通过 | 包含新增真实宿主解码回归及公开文档检查 |
| 两轴审查 | Standards发现累计缓存越界、Spec发现空标题拒收；都已修，复查无剩余实质问题 | 本轮变化 |

最终源码与包为0.4.0，Char仍为1.2.0 (13)，不需更新/重启Char或Desktop。系统Python3.9原生默认发现采样：启动/hello/inspect/start 38.0ms；预热3秒，21个每秒样本形成连续20秒；单核CPU区间增量0.016%，最大RSS17.63MiB、最大physical13.84MiB，正常EOF退出0。只采适配器，未测完整Char/模型/客户端成本或真实问卷UI延迟；旧通道模拟延迟证据复用。完整数据及检查日志在本机 `.local-archive/codex-question-still-running/`，最终文件为 `performance-0.4.0-final.json`、`final-package-tests.log`、`host-red.log`、`host-green.log`、`full-check.log`。

真实Char展开及蓝/红答案送达原聊天仍待用户按USER-ACCEPTANCE.md核对。关闭实验即可恢复原生跳转。原生IPC是内部接口，未来变更仍可能需要适配；异常/回执不能证明接收时回落原生，无自动重发。

## 历史验收记录

# 0.3.0 原工作端与菜单修正验收

2026-10-12；真实 Codex 问卷生成与原聊天答案接收仍待用户。本轮没有导入/启用用户插件、新建聊天、调用模型或提交真实答案。

| 检查 | 本轮结果 | 边界 |
| --- | --- | --- |
| Python 3.13 源码及 3.9 最终可搬迁包 wire 契约 | 各18项通过；最终包移到带空格的临时路径验证 | 临时 SQLite 发现和模拟 Unix broker；不是原生执行端接收 |
| 原 Codex 工作端 | 生产 catalog 导入替换原条目，公开 host → router → 反馈接收通过 | 开发 Node fixture；canonical id/workEnd 来自交付 manifest |
| 观察器切换 | Core 代际检查通过；原工作端保留，日志观察排除，旧批次拒绝，恢复内置后日志重启 | 公开 ObservationGeneration 输入输出 |
| 请求处理及结束提醒 | 问卷/审批直接 idle、空闲保持订阅后短轮次通过；回执与终态两种到达顺序均保留长回复提醒 | 进程 wire + 公开 router |
| Char 原生 UI | 模拟包使用 canonical 工作端；气泡渐入、Esc/外部点击、鼠标选择、方向键/回车、跨页选择、单会话直达通过；2屏4个边缘位置通过 | 真正 Char AppKit/SwiftUI 控件，未操作真实 Agent |
| 真实 Desktop 只读自检 | canonical 包 readiness=ready；未请求 start/install/navigation | 不证明回答送达 |
| 项目检查 | `bash scripts/check.sh` 全部通过 | 含公开文档检查 |
| 审查 | Standards / Spec 均无剩余实质问题；已修两轴发现的结束提醒问题 | 限本轮变化 |

只读原生20秒采样仍不发送答案；结果保存在本机 `.local-archive/codex-canonical-and-menus/performance.json`。菜单截图和 native UI smoke 在同目录；正文/答案未记录。已加载 idle 会话现在保留订阅，仍限制最近64个根聊天。首次看到历史 idle 不补播；取消和完成统一产生轮次结束提示，细分故障/结束分类未验收。Spaces/fullscreen 转换未重测。发布构建的相同 UI smoke 通过，最终可搬迁包在系统 Python3.9 上18项通过。Char build13 已安装，签名验证通过；保留皮肤图标后重新签名，除签名块外的可执行代码与已验证发布构建匹配；安装后最后一次 CUA 读取遇到锁屏，实际生产界面复查未完成。

0.3.0 必须配合 Char **1.2.0 (13)**，并停用旧 0.2.0 的独立条目。包使用 `builtin.agent.codexDesktop / codexDesktop`，没有自定义图标；宿主沿用原应用图标。旧独立包不会被自动删除或停用。原生验收步骤见 USER-ACCEPTANCE.md。

## 0.2.0 历史检查（独立气泡，已替代）

### 0.2.0 开发与基本验收记录

2026-10-12。交付状态：**待用户验收测试包**，没有新建聊天、启用插件、调用模型或发送真实答案。当前用户原生Desktop只读连接与问卷模拟协议分别记录。

## 检查结果

| 检查 | 实际结果 | 边界 |
| --- | --- | --- |
| Python3.13.5源码进程契约 | 13项通过 | 临时HOME相关配置/Unix端点，模拟native wire；不是执行端接收 |
| Python3.9.6最终包 | 搬到带空格临时目录后13项通过，退出/退订通过 | 可搬迁，不依赖工作区路径 |
| char-package-check integration | VALID char.codex.desktop.feedback | 临时catalog；导入时仍会查当前catalog冲突 |
| char-plugin-check inspect | PROTOCOL VALID，ready，未请求install/start/navigation | 真实现有Desktop只读握手；非问卷验收 |
| char-plugin-check replay | 1 valid event、1 bubble、1 attention item | 真实适配器生成的模拟wire事件，宿主生产解码/路由；不是GUI |
| 图标 | 官方资源原样复制，PNG/包校验通过 | 小尺寸气泡呈现待用户 |
| 代码审查 Standards | 排队期限与stop总时限问题已修，复查无剩余实质问题 | 独立审查记录在本任务 |
| 代码审查 Spec | 单选语义、并存审批、连续请求竞态已修，复查通过 | 模拟协议回归，原生仍待验收 |

13项用例覆盖现有请求完整字段/跳过历史、同请求同答案接收、原值request ID与选项文字、幂等/result不重发、外层ok不足、未知不重试、过期、变成秘密请求后旧表单无效、子会话、短回复UTF-8原文、自填单选互斥、并存审批降级、R1回执不能清R2、排队总预算及stop/EOF。最终生成包测试日志 `.local-archive/codex-native-feedback/final-package-tests.log`。

`fixtures/monitor-events.jsonl`由实际适配器处理模拟native snapshot后捕获，只含虚构身份/标题，说明为契约fixture。

## 性能

一个Python标准库观察进程，4个worker上限，无自有helper/daemon。系统 `/usr/bin/python3` 3.9.6，原生连接默认最近64根候选发现配置，stdin保持打开，输出只统计/排空，不保存会话内容。预热3秒、每秒一次、21个原始样本形成连续约20秒；CPU为proc_pid_rusage user+system纳秒累计差分除以单调墙钟、单核百分比。RSS/physical在相同时点取值，不是ps进程启动平均。

| 指标 | 首轮原生观察 | 最终投影实现采样 | 目标/结论 |
| --- | --- | --- | --- |
| 空闲单核CPU | 0.0359% | 0.0366% | ≤0.5%，通过 |
| RSS平均/最大 | 20.67 / 21.45MiB | 14.62 / 16.91MiB | 最大≤25MiB，通过 |
| 最大physical footprint | 17.58MiB | 12.80MiB | ≤15MiB；首轮未达，最终达到 |
| hello/inspect/start合计 | 74.73ms | 35.40ms | 含Python启动及连接；无真实答题 |
| 退出码 | 0 | 0 | 采样后EOF，未强杀 |

首轮physical超目标后做**一次**空Python对照：CPU0%、最大RSS7.77MiB、最大physical4.77MiB，同样预热/20秒。Python本身不是全部成本；缓存、标准库、线程及native输入也有成本。首轮与最终值的变化不声称全部由某项优化造成，系统内存压力会影响RSS/physical。最终测量包含增量投影预算与历史清理；之后仅调整pending请求身份/回执判定分支，没有改变该无新待答请求采样的常驻机制。

模拟wire→适配器stdout：20个正常patch，p95 **0.267ms**，目标≤100ms；一次40帧、685440字节突发（超过两批64KiB），无后续输入仍完整收到40份原文。开始计时在fake broker发送前，结束在stdout完整JSONL被解析后。没有把它宣称为真实Desktop/Char UI端到端延迟。发现新owner需另外5秒循环/最多10秒重探；不包含Char停顿过滤和500ms调度。

原始数据在 `.local-archive/codex-native-feedback/`：`performance-desktop.json`、`performance-baseline.json`、`performance-desktop-final.json`、`performance-latency-final.json`。只测一个适配器；Desktop、模型、完整Char、WindowServer和其他插件未测，RSS含共享映射不能当作新增独占RAM。

## 用户验收与恢复

真实问卷生成、气泡展开/提交、原聊天显示蓝/红答案、短回复、异常跳转/回城和热维护待用户按 [USER-ACCEPTANCE.md](USER-ACCEPTANCE.md) 执行。审批只进入原生，多独立pending请求不就地处理，准确聊天导航/外部介入不声明。关闭插件或实验开关即恢复原交互；没有客户端安装文件需清理。用户配置、Char安装和正在工作的Desktop会话未被修改。

## 2026-10-14 adapter 0.7.1：共享运行与性能重构

共用JSONL运行模块的有界请求／原始接收时限、过长帧、未读取stdout和并发输出失败时EOF恢复共4项检查通过；Pi公开协议5项及Codex原生wire64项回归通过。EOF排空、SIGTERM清理和原生回执判定保持独立；不新增共享daemon。生成包和App内置包的规范字节检查通过。本轮未新建真实模型问答／审批会话，不能把fixture当新一轮原生模型验收。日常性能数据、未达标项和本地更新／回退见 [性能记录](../../docs/performance.md)。
