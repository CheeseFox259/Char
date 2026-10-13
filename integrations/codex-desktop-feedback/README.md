# Codex Desktop 原生反馈插件

版本 **0.6.0**，自 Char **1.3.0 (15)** 起作为默认内置 Codex 插件；实验反馈仍需在设置主动开启。开发验收使用 Char **1.2.0 (14)**，本机测试包保持开启。2026-10-13在用户指定的本地 Luna max 聊天完成真实命令审批：点击原 Codex 气泡展开、允许本次并提交后，原聊天输出 `char-approval-bubble-check`；取消并提交后原生任务 interrupted/idle，未执行命令；Esc 关闭后仍待审批，重开无草稿。问卷/短回复、跨聊天续题及输入互斥沿用0.4.2的真实验收。额外文件／网络权限 profile 仍独立受开发核验门槛限制，不能与本次命令审批混为一类。

可直接导入：[codex-desktop-feedback.charintegration](packages/codex-desktop-feedback.charintegration)。完整无终端流程：[USER-ACCEPTANCE.md](USER-ACCEPTANCE.md)。来源及边界：[facts.md](facts.md)。检查记录：[VERIFICATION.md](VERIFICATION.md)。

## 能力矩阵

| 能力 | 测试包行为 | 验证层级 |
| --- | --- | --- |
| 原生问卷 | 现有本地根聊天的异步消息卡片 agentMessage.questions，以及旧 item/tool/requestUserInput；单选、自填、同一活跃轮次多题 | stdio/native wire契约通过；异步卡片真实气泡提交、跨聊天自动续题及多题收发通过，旧问卷为wire检查 |
| 短回复 | 一个无选项的问题，原文转交同一原生请求 | 异步无选项卡片真实提供、接收及原文复述通过；旧阻塞通道仍为契约检查 |
| 接收核验 | 异步卡片：定向owner、同turnId成功回执、匹配提交ID的 accepted 原生回答消息及同一问题/答案；旧问卷保留原request ID/completed/answers核验 | 异步卡片已核对原聊天最终输出；旧阻塞通道为契约检查 |
| 命令审批 | 本地单条 `item/commandExecution/requestApproval`：完整命令/原因/工作目录、无默认选择；仅提供原生实际存在的允许本次、拒绝或取消选项；更大授权范围进入Agent | 真实气泡允许/取消、原聊天结果、生产host及wire检查通过 |
| 命令接收核验 | 当前请求/owner、同owner的唯一无操作探针身份锚点、日志增量中的完全相同决定、同owner RPC及已移除请求；随机不存在请求形成日志顺序屏障，原请求空操作日志否决成功 | 真实允许及取消链路通过；外部相同决定先回答、错renderer、屏障缺失/迟到、轮转均unknown |
| 额外权限 profile | 默认仍跳转；隔离验收仅支持 `item/permissions/requestApproval`：本轮允许或拒绝、原始范围、网络逐命令复核 | wire/生产host通过；此类别真实收发未验收 |
| 文件修改审批、其他请求 | 仅提醒，进入Desktop；没有经过验收的完整反馈通道 | 未声明可气泡审批 |
| 跳转/回城 | 未声明visit/origin，宿主激活应用、应用级回城，不保证选中聊天 | 宿主已有能力；本包路径待用户 |
| 多个独立pending | 只走原生；提交期间出现下一请求，回落未知，不能清新提醒 | 竞态契约通过 |

不覆盖CLI、cloud/远程、子Agent、秘密输入、原生多选或准确聊天焦点。异步卡片在原界面回答后会从待反馈集合中移除；不将仅切到应用视为已查看。此包接管原来的 `builtin.agent.codexDesktop / codexDesktop` 条目，沿用应用图标。Char build 13及以上会停止该工作端的旧日志观察，避免两个来源争用停顿身份。观察到 running 转为 idle 时产生轮次结束提醒，点击进入原生界面；已加载 idle 保持订阅以捕捉快速下一轮；启动时已有 idle 不补播旧提醒。取消与成功结束目前统一为轮次结束提示，不声称完成分类验收。表单过大时宿主进入Agent；普通文字提问没有原生提交身份。

## 依赖和运行

本机Char **1.2.0 (14)**已包含interaction-v1及确认接收后的连续反馈；Desktop **26.1007.30912 (20156)**在 `/Applications/ChatGPT.app`，bundle `com.openai.codex`。系统Python **3.9.6**已存在，**3.13.5**也通过契约测试；只有标准库，无额外依赖。

连续反馈与互斥输入需要Char build14；0.6.0新增已验收的命令审批，不需重新编译Char。问卷提交格式沿用0.4.1。旧build13不会自动续题，也可能允许无效的选项加文字组合。

升级前停用 0.2.0 的独立 **Codex Desktop 原生反馈** 条目，再导入本包更新原有 **Codex**。不需要选择第二个气泡。Char 1.3.0 删除本包后可通过 **恢复内置插件** 恢复随应用发布的原生反馈插件；旧版 Char 恢复的是日志观察入口；仅关闭实验开关会保留原生观察并改为跳转。

导入后一个Python观察进程由Char管理，连接当前用户的 `~/.codex/ipc/ipc.sock`，只读 `~/.codex/state_*.sqlite` 发现最近64个Desktop根聊天。原生推送读取状态；一个共同循环每5秒发现，未找到owner的同元数据最多10秒重探，元数据更新提前重探。不需客户端扩展、重启Desktop或另启app-server。

内部IPC非公开稳定API。版本/字段、请求/owner、回执或期限不成立即回落原生。配置默认空，协商approval用于已验收的命令审批；开发可选字符串 `socketPath`、`codexRoot`、`desktopLogRoot`、逗号分隔 `conversationIDs`，用户无需填写。仅开发核验配置 `permissionVerification=true` 且明确 `conversationIDs` 时开放额外权限 profile 的指定会话。扩大授权范围、写入 stdin、远程、未知请求字段及过长命令均进入原生。

命令核验按需读取当前用户 Desktop 主日志。定向同一会话owner的唯一UUID字符串不存在请求，只生成原生“请求不存在”记录，绑定当前renderer和日志；重新核对请求后才提交一次真实决定，随后用另一个唯一无操作请求形成日志顺序屏障。此机制不依赖通知，当前会话在前台也可气泡审批；不授予额外权限或执行额外命令。日志缺失、轮转或字段不匹配时保留原生跳转，不改通知或安全设置，不在后台轮询日志。

正文/答案只在内存；不写日志或草稿，完成轮次清理，当前活跃轮次保留已回答的问题身份以免复现提醒；权限回执正文在无需核验后丢弃，仅留完成身份；未知仅保留当前进程的必要核验状态，无自动重发。

## 成本和边界

45MiB原生帧上限与安装客户端一致；64KiB分段投影，跳过历史正文，单帧投影及每会话累计缓存预算各512KiB。反馈最多256KiB、32题/64选项；订阅/反馈/提交各最多64。stdin16在途、4个worker，从收到请求起共享2.7秒期限；native写入非阻塞最多0.4秒。越界保留原生，不截短表单。EOF/SIGTERM/stop退订并关闭所属连接，无后台daemon/helper。

20秒原生默认发现模式、一次空Python对照、模拟wire突发见VERIFICATION。0.6.0默认只读采样单核CPU0.064%、最大RSS12.44MiB、最大physical12.94MiB。日志核验在请求worker中使用原2.7秒总期限；候选最多128个、只读取最近8份，每份尾部最多2MiB，提交增量最多256KiB，不占用事件读取线程或状态锁。慢文件系统检查期间仍收到原生结束事件的公开进程检查通过。完整Char UI、模型与Desktop额外成本、整套UI延迟未测。

## 源码和开发检查

唯一实现 `adapter/`，官方资源 `icons/`，生成器复制运行文件；包不含测试/取证数据。

```sh
python3 integrations/codex-desktop-feedback/build-packages.py
python3 -m unittest discover -s integrations/codex-desktop-feedback/tests -v
.build/debug/char-package-check integration integrations/codex-desktop-feedback/packages/codex-desktop-feedback.charintegration
.build/debug/char-plugin-check inspect integrations/codex-desktop-feedback/packages/codex-desktop-feedback.charintegration
```

默认测试用临时目录、真实Python进程和模拟Unix wire，不访问用户Desktop。`tests/measure_performance.py desktop`为显式只读原生采样；`measure_latency.py`仅模拟wire。两者不会创建聊天、调用模型或提交答案。真实验收记录见VERIFICATION；更多版本及真实原生权限审批仍需分别验证。不为生成测试提示修改用户安全策略。

## 默认发布与升级

应用打包时从本工作区生成运行包，放在 `Contents/Resources/Integrations/codex-desktop-feedback.charintegration`；源码仍只有 `adapter/` 一份。新安装启用该 Codex 条目；升级旧内置条目保留启用状态，删除记录不自动恢复。用户自行导入的同 ID 包继续保留，应用更新不覆盖；若要回到官方内置版本，在设置删除导入的 Codex 插件，再点击恢复内置插件。不要同时保留旧的独立测试条目。

宿主与其他插件复用方式见[就地反馈接入指南](../../docs/plugin-inline-feedback.md)和[当前能力缺口](../../docs/plugin-feedback-gaps.md)。
