# 开发反馈 adapter

此例仅用于 `interaction-v1` 宿主协议与 Char 原生窗口验证。它没有 Agent、不会执行命令或发送原生答案，不证明 Claude Code CLI 或 Codex Desktop 支持反馈。原生能力以[实机记录](../../../docs/native-interaction-capabilities.md)为准。

入口是标准库 Python `adapter.py`，声明 `monitor,visit,feedback`，工作端为开发者自行指定的测试身份。`configuration.kind` 可为 `approval/questionnaire/shortReply`，`configuration.result` 可为 `accepted/rejected/unknown/expired`。结果均为开发模拟，正文和输入不落盘。一个测试进程维护一个当前请求、一个提交回执；EOF/SIGTERM 退出，无子进程或额外轮询。`visit` 只返回降级，生产宿主仍核对真实前台应用。

应用内隔离验证通过 `Char --interaction-smoke` 建立临时 profile、导入该真实进程 adapter，并实际呈现原生窗口。测试退出时清理自身进程与临时目录。此入口不安装到用户应用或修改客户端配置。

在源码工作目录运行构建后的 `build/Char.app/Contents/MacOS/Char --interaction-smoke`；环境 `CHAR_FEEDBACK_FIXTURE` 可指定此源码，`CHAR_FEEDBACK_KIND` 分别选择上述三个类别。冒烟包含真实气泡命中、Esc/外部关闭、重新打开、匹配开发回执，以及无提醒多运行会话菜单、原生行点击和开发 Hold/回城。开发跳转不激活真实 Agent，不能作为原生客户端验收。

审批与问卷通过原生 checkbox 和提交按钮点击验证；短回复通过原生 NSTextView 的编辑通知与提交按钮验证绑定和关闭丢弃。`verifySmokeAnswers` 仅在隔离冒烟中核对固定开发值，不保留或输出答案。方向键/Enter 验证选中会话的实际 nativeID。当前实机只有一块显示器，两个边缘位置通过；多屏切换、Space 和全屏切换尚未验收。测试不伪造 WindowServer 的文本键盘焦点。

## 手动测试包

`packages/` 包含五个 1.0.0 手动测试包：审批、问卷、短回复、未知提交结果、提交过期。通过设置中的“导入插件…”选整个 `.charintegration` 目录，不需要安装客户端集成；每次只开启一个测试包。开启实验反馈后，导入会发布请求，等待当前停顿过滤时间加约2秒，再点击蓝底白 T 气泡。关闭测试插件再开启可创建新一轮请求。

成功包模拟匹配回执；未知/过期包保留提醒并让下一次点击回退到 WarpOss 应用，不定位任何真实 Agent。测试包没有 visit 能力，应用级回退由宿主完成。测试结束可停用或仅删除这些测试插件；不改变真实 Agent 插件。原生反馈支持仍以能力记录为准。

生成器 `build-packages.py` 复用当前 `adapter.py`，图标是自制的蓝底白 T；`check-packages.py` 只使用公开 JSONL 握手、自检和事件检查。包源码不会保存或输出用户答案。本机带实际路径的完整步骤单独保存于私有实施记录，并由本次交付回复提供。
