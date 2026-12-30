# Antigravity CLI / Desktop 用户验收（0.2.1）

已核对依赖：Antigravity CLI `1.6.4` / `1.6.5`（兼容 `1.5.18`）、Antigravity Desktop `2.35.2`、Python 3.13、Warp OSS。2026-11-27 Desktop 原生验收与 `0.2.1` CLI 实机验收均已通过；本文作为双端安装、升级与恢复操作说明。

## 第一轮：导入与加载

1. 打开 Char **设置 → Agent 插件 → 导入插件…**（或直接将包目录拖入设置窗口），按需导入仓库 [`integrations/antigravity/packages/`](packages/) 下的两个包：
   - `integrations/antigravity/packages/antigravity-cli.charintegration`
   - `integrations/antigravity/packages/antigravity-desktop.charintegration`
2. 确认信任后，核对 **Antigravity CLI**（带终端角标）和 **Antigravity Desktop**（无终端角标）两张卡片并保持开关开启。
3. 点击每张卡片内联横幅上的 **立即安装集成**（已装旧版则点 **更新客户端集成**），再点 **自检**，预期状态均为「就绪」。
4. CLI 在 Warp OSS 新开 `agy` 会话，输入 `/hooks`，确认 `com.char.integration.antigravity-cli`（含 `PreInvocation`、`PreToolUse`、`Stop`）已加载；Desktop 正常退出并重新打开 Antigravity App。

## 第二轮：Desktop 原生任务与回城

1. 在 Antigravity Desktop 新建或继续一个常规只读任务后切到其他应用。
2. 模型运行时显示 Antigravity Desktop 运行状态；任务停稳后出现 **Antigravity Desktop「轮次结束」**（或调用 `ask_question` 时的「提问」）提醒气泡。
3. 点击气泡应激活 Antigravity Desktop 并清除该提醒；随后按 **Ctrl+B** 应回城至点击前的原应用。

## 第三轮：CLI 运行、提问提醒与 Warp 精准跳转

1. 在 Warp OSS 新开 `agy` 会话，提交短问题后切到浏览器或编辑器。回答完成后出现带终端角标的 **Antigravity CLI「轮次结束」**气泡；点击气泡应直接聚焦该 Warp OSS 标签页，按 **Ctrl+B** 回城。
2. 让 `agy` 调用 `ask_question` 提问并切到其他应用：Char 弹出 Antigravity CLI「提问」气泡，同时终端原生提问界面无阻塞显示；点击气泡直达原 Warp OSS 标签页作答。

## 第四轮：双端热维护与撤回

1. 关闭任一包开关后，新活动不再产生该端提醒，另一端与其他插件不受影响。
2. 同 ID 重导入完整包会原地替换并保留启停状态；需要升级 Hook 时点 **更新客户端集成**，CLI 新开会话、Desktop 重启后生效。
3. 两端并存时卸载任一端（卡片菜单 → **删除此插件… → 卸载客户端集成并删除**）仅删除该端具名 Hook 条目，另一端及用户其他 Hook 原样保留。
