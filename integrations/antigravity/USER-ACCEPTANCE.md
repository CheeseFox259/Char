# Antigravity CLI / Desktop 用户验收

当前交付的是 **0.1.0**。依赖已核对：Char 1.3.4、Antigravity CLI 1.5.18、Antigravity Desktop 2.35.2、Python 3.13.5、Warp OSS。2026-11-27 用户报告以下原生验收流程全部成功；本文保留为后续重装、升级和恢复指南。该结论来自用户明确反馈，没有独立截图或原生日志。

## 第一轮：导入与加载

1. 从桌宠菜单或状态栏打开 **设置 → 集成插件 → 导入插件…**。文件选择框按 **⌘⇧G**，分别粘贴并选择两个完整目录：
   - `/Users/superhacker/Codefield/worktrees/char-antigravity-desktop/integrations/antigravity/packages/antigravity-cli.charintegration`
   - `/Users/superhacker/Codefield/worktrees/char-antigravity-desktop/integrations/antigravity/packages/antigravity-desktop.charintegration`
2. 确认信任后，核对 **Antigravity CLI** 和 **Antigravity Desktop** 两行并打开开关。官方 Antigravity 图标应一致；CLI 的终端角标在后续气泡中检查。
3. 在每行的**扳手与螺丝刀菜单 → 安装**，再点**自检**。预期均为「配置可用 / ready」。这表示具名 Hook、helper 和依赖已核对，不证明正在运行的客户端已经加载。
4. CLI 在 Warp OSS 新开 `agy`，输入 `/hooks`，应看到 `com.char.integration.antigravity-cli`。Desktop 正常退出并重开 Antigravity App；不要清空缓存或修改整个配置目录权限。

第一轮反馈：`两包导入___；图标/CLI角标___；安装___；自检状态/悬停说明___；客户端加载___`。

## 第二轮：Desktop 原生任务、气泡与交接

1. 在 Antigravity Desktop 打开或创建受信任的 **Agent_Lounge** 工作区，只授权本次需要的 `Char`、`Agent_Lounge` 和对应 worktree，不开启全局非工作区访问。
2. 新建名为 **Char Desktop Plugin Acceptance** 的任务。让 Agent 在 **Minimal Coding** 环境下完成一个只读小任务：读取 Char 的 `integrations/antigravity/README.md` 与 Agent Lounge 的 `harnesses/antigravity/README.md`，核对 Desktop 插件入口并报告差异。该任务会使用你的模型服务，不需要修改文件。
3. 切到另一个 App，等待约 12 秒（当前机器过滤阈值 10 秒加处理余量；其他环境以你的设置为准）。应出现 **Antigravity Desktop「轮次结束」**气泡和官方图标。它只表示本轮回复结束，不代表整个验收任务完成。
4. 点击气泡，应激活 Antigravity Desktop 并清除该提醒；只承诺应用级到达，不要求选中特定聊天。先从桌宠菜单「结束回城」，再从另一应用点击气泡并按实体 **Ctrl+B**，应回到点击前的来源。
5. 回到原 Desktop 任务，确认两个项目的读取结果仍属于同一任务上下文。让 Agent 生成显式交接，内容包括目标、两个 worktree、已确认决策、验证证据和待办。保留原会话，在另一个 Harness 中新建会话并只交接这些内容，核对能继续任务；不复制整个历史。

Desktop 反馈：`工作区授权___；任务名称/两项目上下文___；自然事件/气泡___；图标/状态___；点击去向/清除___；Ctrl+B___；显式交接/原会话保留___`。

## 第三轮：CLI 最小使用

1. 在 Warp OSS 新开普通 `agy` 会话，自行提交一个安全短任务（会使用你的模型服务），切到另一个 App。
2. 等待约 12 秒，应出现带官方图标和 CLI 角标的 **Antigravity CLI「轮次结束」**气泡。点击应激活 Warp OSS 并清除提醒，不承诺具体标签或 pane。
3. 按上面的相同方法验证 **Ctrl+B** 应用级回城。

CLI 反馈：`/hooks加载___；气泡/图标/状态___；点击去向/清除___；Ctrl+B___；失败步骤/时间___`。

## 第四轮：热维护与恢复

1. 关闭任一包开关后，新活动不产生该工作端的新提醒，另一端和其他插件继续正常。重新启用只观察之后的活动，不期待补播历史。
2. 保持 Char 运行，同 ID 重导入完整包，应仍只有一行并保留启停意图。需要更新 Hook 时用对应菜单**更新集成**，CLI 新开会话、Desktop 正常重启后再次自检。
3. 两端都安装时，先卸载 CLI，Desktop 应继续可用；恢复 CLI 后再先卸载 Desktop，CLI 应继续可用。备份、无关配置和旧会话兼容脚本保留是预期行为。
4. 「仅删除插件」不会移除客户端 Hook。彻底撤回选择**卸载集成并删除**。恢复时重导入 → 安装/加载 → 自检；不要清理无关缓存或市场文件。

维护反馈：`停用/恢复___；重导入/更新___；两种卸载顺序___；全部卸载/恢复___`。

失败时请提供端（CLI/Desktop）、环境、失败步骤、时间、状态图标悬停说明或截图；不用发送对话正文或运行日志命令。保留现场，不扩大清理范围。
