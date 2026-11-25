# Antigravity CLI 接入事实

- 客户端是 Google Antigravity CLI，可执行文件 `agy`，本机版本 `1.5.17`。清单使用本机 Warp OSS 的 `dev.warp.WarpOss`（应用 Info.plist），它是承载终端而非 Agent 身份；插件 ID 和动态工作端均为 `com.char.integration.antigravity-cli`。
- [Google 官方 Hook 文档](https://antigravity.google/docs/hooks)的 CLI 章节声明全局 Hook 位于 `~/.gemini/config/hooks.json`，命令读 stdin JSON，CLI 通过 `/hooks` 显示加载状态。与 App 和 IDE 共用该配置，因此按 `transcriptPath` 限定 CLI 数据根。`agy plugin validate --strict` 对实际生成的 Hook 声明通过；这不证明真实会话已运行 Hook。
- `conversationId` 是文档定义的 UUID。本机已确认存在 `~/.gemini/antigravity-cli/brain/<UUID>/.system_generated/logs/transcript.jsonl`；只检查路径，不读文件。仅接受 UUID 与此路径对应的事件。官方字段没有通用父/子标记；同路径格式的子会话行为未查证，不宣称完整子会话识别。
- [模拟样本](fixtures/pre-invocation.json)根据官方字段构建，提示词是测试哨兵。`PreInvocation` 在模型调用前发生。`Stop` 的 `fullyIdle` 必须是 `true` 才报告停止；`terminationReason` 用文档里的 `model_stop`、`error`、`max_steps_exceeded`；其他非空原因只记为未分类，不通过错误正文猜测。没有已证实的提问、审批、关闭或准确导航信号。
- 官方 [Antigravity 产品页](https://antigravity.google/)的 `rel=icon` 指向 [品牌 PNG](https://antigravity.google/assets/image/antigravity-logo.png)。2026-11-25 取得并打开核对，276×276；源文件与成品 SHA-256 均为 `193ba1805de11c23cd0c7a1df92aa0a886708e57350f6f7766100afe5befed73`。终端角标由 Char 添加。
