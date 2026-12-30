# Antigravity CLI 用户验收（0.2.1）

已核对依赖：Antigravity CLI `1.6.4` / `1.6.5`、Python 3.13、Warp OSS。

1. 在 Finder 中打开仓库里的 [`integrations/antigravity/packages`](packages/)，找到 `antigravity-cli.charintegration`。从 **设置 → 集成插件 → 导入插件…** 选整个包导入（若已导入旧版则替换更新），在扳手菜单点 **安装**（或 **更新集成**），然后 **自检**，预期「配置可用」。
2. 在 Warp OSS 新开一个 `agy` 会话，输入 `/hooks`，确认 `com.char.integration.antigravity-cli`（含 `PreInvocation`、`PreToolUse`、`Stop`）已加载。
3. **运行与结束提醒验收**：提交一个短问题后切到浏览器或编辑器。模型开始执行时 Char 显示 Antigravity 运行计数，回答完成后出现 Antigravity「轮次结束」提醒气泡；点击气泡应直接聚焦到该 Warp OSS 标签页，按 **Ctrl+B** 可回城到原工作窗口。
4. **提问提醒直达终端验收**：让 `agy` 调用 `ask_question` 向你提问并切到其他应用，Char 应弹出 Antigravity「需关注（提问）」气泡，同时终端原生提问界面已无阻塞显示；点击气泡直达原 Warp OSS 标签页即可作答。
5. 要撤回：在设置中点 `Antigravity CLI` 的垃圾桶 → **卸载集成并删除**，仅移除本插件的 Hook 条目并保留备份。
