# pi 0.3.2 魔法气泡（2026-10-14）

用户已在原生 Pi 执行 `/reload`，确认选择选项后输入补充仍保留选择，提交验收通过。仅导入新版包、自检 ready 不会替已运行 Pi 重载扩展；未 reload 时旧实现的互斥行为不是新版回归。

- `custom-feedback.test.mjs`：生产包、真实 Pi Loader/Runner 与本机原始 question/questionnaire/guardrails。验证选项＋补充、Other、禁用 Other 时仍须选择、多题原 index、原 Promise 接收和权限 scope；危险命令没有执行。
- `native-custom.test.mjs`：隔离 interactive Pi CLI、localhost 模型 fixture、最终安装的 TS 模块图。问卷收到 `Blue because calm`，补充文字和拒绝危险命令结果送达原生工具；没有外部模型调用。
- Char `--interaction-smoke` 的问卷补充 fixture：保留文字再切选项、确认 adapter 收到组合答案；单页、关闭丢弃、续题和菜单路径通过。真实用户会话的端到端证据为上述用户验收。
- 魔法气泡开启前仍验证请求。起点捕获异步进行，进入 Agent 时再等待，关闭后释放迟到起点；反馈窗口继续从透明过渡到模糊。代表性预热点击至控件完成：432 → 330 ms，仅一次同条件短时对照，不是 p95 保证。
- `bash scripts/check.sh` 与 release 构建通过，内置包 Pi 0.3.2 / Codex 0.7.0。两轴复查均无必修问题。

本轮宿主性能优化、CPU 计量修正及真实占用见 [性能记录](../../docs/performance.md)。旧记录中把 `proc_pid_rusage` 的 Mach ticks 直接作纳秒的 CPU 数字已失效；内存、事件延迟与功能证据不受该换算错误影响。以下保留历史版本证据。

---

# pi 0.3.1 更新／重载修复（2026-10-14）

0.3.0独立进程的问卷／审批验收有效，但没有覆盖旧Pi进程内的安装升级和reload。用户实际更新／reload后仍跳转，已在本机复现：Pi等待question但没有feedback endpoint；真实加载器清扩展缓存后仍运行旧ESM模块。

- `node integrations/pi/reload.test.mjs <Pi包>`：真实目录发现与Loader/Runner，同一进程先加载旧index.js／observer.mjs，再使用生产安装器迁移为TS入口及整条依赖；第二次仅修改bridge依赖，clearExtensionCache后再次加载。两次均只建立一个endpoint、生成当前表单并把Blue送达原始Promise；关闭后清理endpoint。
- `node integrations/pi/native-custom.test.mjs <Pi CLI> <questionnaire.ts> <guardrails包>`：改用最终安装器生成的index.ts与整条TS依赖，真实interactive TUI问卷选项／文字、危险命令拒绝和原工具返回通过，未执行删除。
- Pi维护回归检查新入口、字节自检、旧入口备份／移除、无关文件保留；旧通用native维护同样更新到TS文件列表。

本机已从Char设置导入0.3.1并点击更新集成，UI显示“需要重载客户端”。当前旧请求须在原生处理后reload，不能向待答问卷盲发命令。日常用户的新请求气泡验收状态以本轮后续实际结果为准。以下保留0.3.0及0.2.0历史证据。

---

# pi 0.3.0 custom 问卷／权限验证（2026-10-14）

针对用户实际扩展重新验收，不把0.2.0的generic UI成功算custom成功。测试均隔离HOME/项目/配置，只更新临时Char扩展文件；用户questionnaire/question/guardrails源码与配置未修改。

- 原始复现红：真实Pi 1.1.0 Loader/Runner加载本机questionnaire.ts，原custom窗口打开，但没有feedback。修复后同路径绿色。
- `node integrations/pi/custom-feedback.test.mjs <Pi包> <questionnaire.ts> <question.ts> <guardrails包>`：生产0.3.0包、真实Loader/Runner与三种原扩展。多题原value/label/index、自填形状、单题修改文字、两会话、select→custom及custom→select替换、RPC权限菜单保留原生、原生先答、幂等/过期、rm -rf的allow/deny/stop全部通过；原stop handler调用ctx.abort，allow后再次同命令仍提问（未保存session grant）。没有执行bash或删除。
- `node integrations/pi/native-custom.test.mjs <真实pi CLI> <questionnaire.ts> <guardrails包>`：真实interactive CLI + 隔离PTY + localhost模型fixture。原custom问卷收到Blue与补充，原工具结果到达模型；真实guardrails判断rm -rf并等待审批，Char拒绝后原工具返回User denied dangerous command，没有删除执行。此证据包含真实TUI创建／关闭，不等于日常Char按钮鼠标验收。
- `node integrations/pi/custom-requests.test.mjs`：原生结果形状、多题、自填trim/互斥、未知内容/原scope不明/未知factory拒绝。默认check流程包含此项，实际本机扩展/模型fixture为按需命令。
- 生成包0.3.0包含custom-requests模块；维护安装/更新/移除把该所属文件纳入inspect、备份与恢复。旧select/input/confirm、冷启动/Hook-first、日志隐私继续回归；Agent已结束的旧窗口不能提交，迟到的原生完成不改写结束状态，custom通用UI事件不覆盖危险命令审批类型。

本机实际Homebrew Python3.13.5，预热3秒＋20秒累计差分：单核CPU **0.0043%**、RSS最大 **22.06MiB**、physical最大 **12.44MiB**、启动 **80ms**；前版对应0.0059%／21.92MiB／12.08MiB／73ms，达到既定轻量目标。事件到adapter stdout p95 **0.085ms**、40条突发全到；不含宿主500ms调度。隔离Node API context中初始化分配heap约82.7KiB／RSS增量432KiB（前版约78KiB／496KiB），仅分配对照，不代表真实PiTUI/模型/WindowServer稳态。没有新增常驻进程；原始样本在本机 `.local-archive/pi-custom-repair/`。

`bash scripts/check.sh`完整通过：0.3.0 SDK包格式、Pi维护／协议、公开Host→Router、其余客户端、Swift检查、83份文档。真实本机扩展和interactiveCLI按需验收单独通过，不作为CI必需安装依赖。

完整GUI准备及用户验收见 [USER-ACCEPTANCE.md](USER-ACCEPTANCE.md)。扩展源码指纹改变、未知custom、重叠窗口均回原生。下面保留0.2.0的历史证据，不能把当时不支持custom的范围当作本次验收结果。

最终工作树两轴复查：Standards无必修问题；Spec指出的mixed UI旧回调关闭新窗口已修复，两个方向及RPC降级回归通过，复查无新增请求归属／权限语义问题。开发App重新构建并严格签名验证；内置Codex0.7.0／Pi0.3.0逐文件一致。App的`--capability-smoke`确认默认Pi0.3.0从应用包加载，动态导入／访问／停用／更新／删除通过；导航为fixture模拟，不冒充实际Warp导航。日常App与Pi扩展没有自动替换。

---

# pi 0.2.0 验证记录

2026-10-13，Pi **1.1.0**，本机用户安装的 `pi` CLI；所有原生 fixture 均隔离 HOME、扩展目录、项目及模型入口，不修改日常 Pi 配置。

## 已验证

- `node integrations/pi/feedback.test.mjs`：公开 UI 调用与真实 adapter stdio，包括 Pi 已待回答后才启动 Char 的新鲜状态／同 occurrence；选项返回 Blue，confirm 返回 false，原生 input 作答使旧表单失效；原始回调只解析一次，同 submissionID 重取回执、新提交拒绝；注册失败清理、socket／UI 恢复、事件日志无正文。
- `python3 integrations/pi/adapter.test.py`：安装／更新／移除只操作所属文件，保留用户文件与私有备份；慢订阅重复尝试不泄漏 socket；对方不读的 220KB 写入仍在总期限内结束。4 项通过（包括排队等待不重获期限）。
- `CHAR_PI_PACKAGE=.../pi-coding-agent node integrations/pi/observer.test.mjs`：真实已安装 ExtensionLoader／ExtensionRunner 契约，生命周期、最终停顿、安静失败与隐私检查通过。
- `node integrations/pi/native-feedback.test.mjs <真实 pi CLI> <char-hook>`：真实 Pi CLI RPC、原生 UI select/input/confirm、production package adapter、原始工具结果及 localhost 模型 fixture 完整收发通过。依次收到 Blue、`extra detail from Char`、false。没有外部模型调用；不能把本地 fixture 说成真实模型验收。
- 公开 Swift 插件 Host 传递 terminalSessionUUID／terminalIdentityObserved 与已观察 WarpOss 变体检查通过；宿主准确 Warp 访问复用此前实机验收。

2026-10-14 补充：`swift run char-plugin-checks` 通过生产包 → CapabilityHost decoder → AttentionRouter → 原始 Pi UI Promise。覆盖待答后才启动 Char、Hook 先产生提醒随后接入 socket、选项 Blue/Red、短回复及 confirm 拒绝；非空类别标题符合 SDK。stdio 回归同时覆盖停止期间原生已换题、重新启动不继承旧停顿、不重播缓存 userInput、不刷新历史完成提醒。

## 未运行／边界

本轮没有重测 Warp TUI 的实际鼠标／键盘与气泡按钮端到端；真实 CLI RPC 证明原始 Promise 收到答案，不能代替终端视觉证据。tmux 精准定位未声明。editor/custom、空闲配置、秘密输入、远程／子 Agent 不适用本轮。没有统一 Pi 内置权限 API，因此 confirm 与 select 扩展审批保持原生内容和语义。

adapter进程重启而Router仍保留旧提醒的自动恢复未验收；断线或身份不匹配时按异常降级进入原生会话。

## 成本

最终系统 Python 3.9.6 adapter，预热 3 秒＋20 秒累计差分：单核 CPU **0.0044%**、RSS 最大 **14.25MiB**、physical 最大 **10.45MiB**、含隔离安装启动 **81ms**、退出 0。机制调整前对应 CPU 0.0074%、RSS 14.09MiB、physical 10.28MiB；均满足轻量目标。事件桥接到 adapter stdout 的 p95 **0.469ms**，40 条突发全部收到；不含500ms宿主调度。隔离 Node 26.5.0 API context 中，桥接初始化分配 heap 约78KiB／RSS 差分496KiB，只是分配对照，不代表真实 Pi 稳态总成本。成本不含已有 Pi Node／Char／WindowServer，也本机宿主 PATH 优先 Homebrew Python 3.13.5，另采样得到 CPU **0.0059%**、RSS **21.92MiB**、physical **12.08MiB**、启动73ms，同样达到目标。

原始样本及红绿记录在本机 `.local-archive/complete-codex-pi/`，这些私有运行记录不随包发布。完整 GUI 步骤见 [USER-ACCEPTANCE.md](USER-ACCEPTANCE.md)。

## 2026-10-14 adapter 0.3.3：共享运行与性能重构

共用JSONL运行模块的有界请求／原始接收时限、过长帧、未读取stdout和并发输出失败时EOF恢复共4项检查通过；Pi公开协议5项及Codex原生wire64项回归通过。EOF排空、SIGTERM清理和原生回执判定保持独立；不新增共享daemon。生成包和App内置包的规范字节检查通过。本轮未新建真实模型问答／审批会话，不能把fixture当新一轮原生模型验收。日常性能数据、未达标项和本地更新／回退见 [性能记录](../../docs/performance.md)。
