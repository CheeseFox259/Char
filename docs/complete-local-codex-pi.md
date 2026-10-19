# Codex Desktop 与 pi 本地插件补齐

用户确认本轮范围为本地常用能力：监控、主动问卷／短回复、原生审批、会话访问／可靠介入识别及安装维护。沿用 ADR 0011：只处理原生主动请求，不创建替代 Agent，不盲发按键；请求过期、结果未知或完整内容放不下一页时进入原生客户端。多个请求沿用宿主顺序展开，关闭丢弃草稿，不提交下一请求。远程、cloud、子 Agent、秘密输入不在本轮范围。

实现从 b589b84 开始，源码继续在 integrations/codex-desktop-feedback 与 integrations/pi。Codex 默认插件从 0.6.0 升为 0.7.0；pi 新默认包为 0.2.0，替换同 ID 的旧内置配置。保留用户导入包、启用状态和删除记录。

Codex 补齐完整、小型文件变更审批及已知额外权限 profile；原始 owner／请求／轮次、完整内容、单次范围及原生接收回执全部成立才提交。文件 diff 改变使旧请求失效；不提供持久授权。已有问卷和命令审批必须继续工作。会话访问使用已查证的 codex://threads/UUID 路由，无法证明键盘焦点时诚实返回 fallback；当前客户端没有查证的精确焦点查询接口，不声明 sessionFocus／origin。

pi 在既有进程的 ExtensionUIContext 上桥接 select、input、confirm 原始 Promise，用原生 AbortSignal 收起同一弹窗；保留原生操作、超时、取消和外部作答，竞争时只返回一个结果。仅 Agent 活动期间的原生扩展请求开放气泡反馈，空闲配置弹窗、editor/custom 不扩展。Pi 没有统一内置审批工具；原生 confirm 对应审批，select 保持问卷而不猜标题中的权限词。

Pi 私有注册文件只存身份、socket 地址和临时实例 nonce，不写正文、答案或 nonce 到事件日志。每个 Pi 进程使用已有 Node 运行时，不增加 daemon；Char 每包一个小型 Python adapter。限制连接、请求、缓存与帧大小，关闭／重载恢复 UI 方法并清理 endpoint。安装维护只修改 Char 所有文件，保留无关文件、私有备份和自定义目录，失败可恢复。

准确 Warp 访问和焦点查询复用已验收宿主能力。SDK adapter 事件必须传递 terminalSessionUUID／terminalIdentityObserved，并仅允许 CLI 的已知 WarpOss 承载变体，不允许任意 bundle 冒充。Pi 原生 interactive 输入及原生作答可发可靠 userInput；取消、超时与自行继续不能冒充用户介入。

验收使用既定公开 seams：adapter stdio、原生请求／回执、宿主 CapabilityHost 与 AttentionRouter。原生 Codex 使用用户授权的 Luna max 隔离聊天；Pi 使用真实安装 CLI 和 localhost 模型 fixture，不把 fixture 算真实模型。文件审批与额外权限无法由当前原生工具触发时标记未真实验收。最终完整包须通过 SDK 检查、相关回归、主仓库检查和成本采样；交付明确能力边界与 GUI 更新／回退步骤，不自动发布新 GitHub Release。

## 两轴审查与交付验证

固定点 b589b8474cfc0accf985bbbaf20cb338346530a2，包含工作树变更。

### Standards

订阅失败漏连接、发送不受总期限、失败初始化漏endpoint已修复；公开慢后端与私有目录错误用例通过。最终审查补出的 stop/start 缓存代次问题也已修复：停止同时清理连续停顿缓存，离线换题不会继承旧停顿。marker 枚举有界，64记录上限／崩溃遗留降级明确写入 README，不删除不明实例文件。

### Spec

不同submissionID复用旧成功、初始化失败残文件问题已修复；confirm保持原生范围，input保留格式提示，diff/revision变化失效。生产 Host/Router 检查发现 Pi 空标题会被 SDK 丢弃，现提供非空类别标题，各反馈种类均通过真实 decoder。最终复查未发现新的请求归属、原始回调竞争或默认身份错误；原生文件/profile和准确Desktop键盘焦点缺口仍保留，不能宣称全能力实机验收。adapter进程重启但Router仍保留旧提醒的自动恢复未验收，异常时仍进入原生客户端。

实现测试、真实客户端与GUI证据分别记录在两个集成的 VERIFICATION.md。此轮交付本地开发 App 和可导入包，不改已发布1.3.0的Release附件；日常安装/更新步骤见各包 USER-ACCEPTANCE.md。

2026-10-14最终验收发现宿主takeover时刻晚于monitor首个snapshot，会丢初始状态。生产Host现记录同活跃实例start前起点，Runtime由ObservationGeneration核验绑定起点（含JS毫秒精度余量），旧本地batch仍按代次拒绝。Pi订阅只刷新当前运行或待答状态；完成历史不刷新，缓存的用户介入不重播。当前待答 snapshot 为新订阅提供新鲜时间，不改变原始请求UUID、revision、Promise或其他订阅；adapter将同一连续停顿的反馈映射到最先观察到的停顿时间，避免Hook先到或socket重连造成错位。生产package→CapabilityHost→AttentionRouter→原始PiPromise回归覆盖先待答再启动Char、Hook先提醒再连通、选项、短回复及confirm；另覆盖离线换题、真实首事件及错代次。

## 最终产物与检查（2026-10-14）

- `bash scripts/check.sh` 通过：Codex 64项、Pi adapter 4项、原始UI回归、Swift Host/Router/Core/Observation/Platform、其余集成和82份公开文档。
- 真实安装 Pi CLI 的隔离 RPC 验收再次通过：原始 select/input/confirm 依次收到 Blue、完整短回复、false，工具结果到达 localhost 模型fixture。
- `bash scripts/build-app.sh` 生成 `build/Char.app`（开发版仍为1.3.0）；严格签名验证和默认两个包逐文件一致检查在运行前后通过。
- 构建产物 `--capability-smoke` 通过，确认 app-owned Codex 0.7.0、Pi 0.2.0 加载；动态插件导入／停用／更新／删除、Host→气泡往返通过，导航为模拟。
- 构建产物 `--interaction-smoke` 通过：延展中的blur opacity 0.249、Esc/重开、提交回执、多运行会话菜单、外部关闭、键盘选项及Hold往返。此次当前屏幕配置为1屏2处边缘；此前2屏4处证据保留，不把模拟导航算原生回答或Space/fullscreen验收。

实际使用步骤见 [Codex测试流程](../integrations/codex-desktop-feedback/USER-ACCEPTANCE.md) 与 [Pi测试流程](../integrations/pi/USER-ACCEPTANCE.md)。用户安装App、Pi日常扩展和GitHub Release本轮未修改。原生文件/profile及Desktop精确焦点仍保留上述边界；本机Homebrew Python下Codex RSS约30MiB、physical约18.7MiB，未达轻量目标，详见 [Codex验证记录](../integrations/codex-desktop-feedback/VERIFICATION.md)。

## Pi 实际扩展后续修复（2026-10-14）

用户重新导入后发现custom问卷仍不能通过气泡作答。默认Pi现更新为0.3.0，接入已核对questionnaire/question的原生custom回调和guardrails危险命令审批。上述0.2.0验收是历史范围；本轮原扩展、真实interactive CLI、权限语义和窗口替换证据见 [修复说明](pi-custom-feedback.md) 与 [Pi最新验证记录](../integrations/pi/VERIFICATION.md)。开发App已重新打包内置0.3.0，仍需用户升级日常Char、更新集成并在Pi reload；不改第三方扩展或安全配置。
