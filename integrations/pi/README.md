# pi 本地反馈插件

版本 **0.3.3**；可导入 [pi.charintegration](packages/pi.charintegration)。原生契约核对 **Pi 1.1.0**、本机 `questionnaire.ts`／`question.ts` 和 **@aliou/pi-guardrails 0.19.0**。本轮开发 App 默认内置，尚未发布新 Release。

0.3.3 优化 adapter 文件观察与连接标记缓存，并复用公共协议运行模块。客户端扩展仍为 0.3.2、内容未变；仅更新此包不需要重新安装集成或 `/reload`。

## 安装与更新

Char 设置 → 插件 → 导入整个包 → 替换 **pi** → 启用 → 该行工具菜单 **安装／更新集成**，然后在已有 Pi 中执行 `/reload`。打开 **注意力与声音 → 实验：魔法气泡**。仅导入包不会重载 Pi 已运行的扩展；自检 ready 只代表安装文件一致。

选项＋补充需要本轮 Char 1.3.1 和 Pi 插件0.3.2，同时更新 App、插件及集成，再执行 `/reload`。旧1.2.0宿主仍需要准确WarpOss身份字段补丁。普通反馈不需要修改问卷或 guardrails 源码／配置。未知客户端或扩展实现仍跳转原生。

安装只操作 `~/.pi/agent/extensions/char` 所有文件，保留无关文件和私有备份，失败恢复。支持 manifest configuration 的 `extensionDirectory`、`feedbackDirectory` 绝对目录。更新包含 `custom-requests.mjs`；不安装、卸载或改写第三方问卷／安全扩展。

## 本地能力

| 能力 | 原始请求及行为 |
| --- | --- |
| 监控 | agent_start、最终 agent_settled、UI start/end、session_shutdown；停顿与可靠用户介入独立 |
| 扩展问卷 | 已核对 `questionnaire` / `question` 的 custom UI；多题、原选项值、序号及自填保持原扩展结果形状；支持选项补充；完全自填遵循 Other 规则 |
| 通用短反馈 | 活动 Agent 的 select/input/confirm 原始 Promise；输入保留原文，confirm 保留 true/false 语义 |
| 危险命令审批 | guardrails permissionGate 原生检测后，捕获同一 prompt 的完整原因、工作目录和命令；允许本次、拒绝、拒绝并停止，无默认、不提供会话持久授权 |
| 介入识别 | 可确认的原生作答及 interactive 输入；超时／取消／Agent 自行运行不冒充用户输入 |
| 访问／焦点 | 已观察 Warp UUID 交给新版宿主；普通 Warp、旧宿主或绑定缺失降级，tmux 不声明准确支持 |

审批条件由已安装 guardrails 控制，如递归强制删除；Char 不检测命令危险性、不绕过其自动拒绝或 grant，不执行命令。允许本次只返回原 handler 的 `allow`；拒绝为 `deny`，停止为 `stop` 并由原 handler 调用 ctx.abort。原生仍可自行使用其完整审批界面。

## custom UI 的可靠边界

扩展工具的最终执行参数／guardrails opened 事件建立请求内容；只有匹配已核对原生 factory 指纹时才桥接其 `done`。同一个原终端窗口继续可用，Char 提交通过同一 done 收起窗口并解析原始 Promise；只有 Promise 实际收到相同结果才返回 accepted。不会按弹窗标题猜协议，也不发按键。扩展实现改变／未知 factory、并发来源不唯一或同会话窗口重叠时回原生；select/input/confirm/custom/editor 互相替换均使旧请求失效，避免旧回调关闭新窗口。不同会话仍独立顺序回答。guardrails 的 RPC 降级菜单留在原生界面，不将其中持久会话授权作为普通问卷开放提交。

关闭气泡丢弃草稿，不取消原生请求。原生作答与 Char 提交单一胜者；同 submissionID 重取回执幂等，新 ID 不重用成功。实例／UUID／revision 与原会话绑定，重载恢复 UI 方法并清理 endpoint。参数和答案只在现有 Pi 内存及私有 socket 暂存，事件日志没有正文或答案；完成后释放 custom 回调与结果 Promise 引用。

Char 每包一个标准库 Python adapter，复用现有 Pi Node，无新增常驻进程。最多64注册记录、16候选 custom 来源、64请求／回执；正文与帧有界，普通操作共用三秒预算。注册记录过多、断线或身份不明保留原生／观察降级，不删除不明实例文件。editor、未知 custom、空闲配置、秘密输入、远程／子 Agent 不在本轮支持。

[完整 GUI 测试流程](USER-ACCEPTANCE.md) · [验证记录](VERIFICATION.md) · [契约及指纹来源](facts.md)。

魔法气泡支持先选择选项，再输入补充；切换选项保留补充。Pi 收到“选项 label＋补充”的原生 amended 答案；questionnaire 保留该选项 index。原生禁止 Other 时，仍须选择一个选项。关闭窗口不保留草稿。
