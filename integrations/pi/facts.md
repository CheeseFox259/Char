# Pi 原生契约

2026-10-13，从已安装 `@earendil-works/pi-coding-agent` **1.1.0** 的 ExtensionRunner、interactive 与 RPC UI 实现核对；[上游扩展文档](https://github.com/earendil-works/pi/blob/main/packages/coding-agent/docs/extensions.md)为可查阅入口，交付契约以本机核对版本为准。

`ctx.ui` 在当前 runner 中是共享、可修改的 UI 对象，select/input/confirm 返回 Promise，并支持 AbortSignal 和超时。交互模式与 RPC 模式均在 abort 后移除同一原生对话；桥接调用原方法，回答只完成原始调用。只读 UI、安装错误或不支持版本安全保留原生界面。

`ui_prompt_start/end` 只给类型和标题，不能证明答案送达。桥接为原始调用创建身份并在解析该 Promise 时确认结果。原生 confirm 的 false 无法区别拒绝与 Esc/超时，因此不标外部 userInput；由 Char 明确提交的 false 可确认拒绝。`input.source=interactive` 才识别普通用户介入。

agent_settled 的最终 assistant stopReason 提供结束／错误／未分类状态。rate limit、context exhaustion 不从错误文本推断。会话 ID 来源 sessionManager，Warp UUID 来源已观察终端环境，tmux pane 仅元数据。没有可靠子 Agent 标记、统一内置审批 API 或无障碍终端键盘焦点查询；不宣称这些能力。

图标复用仓库 `Resources/Icons/pi.png`，未新增外部素材。安装 wrapper 与完整运行模块随包发布，运行不依赖本源码目录、开发者路径或额外服务。

## 0.3.0：实际扩展 custom 契约（2026-10-14）

本机问卷为 `~/.pi/agent/extensions/questionnaire.ts`、`question.ts`，均使用 `ctx.ui.custom(factory)`，不调用 select/input。questionnaire 以 questions / answers / cancelled 返回，每项 answer 包含原 value、label、wasCustom、选项的1起始index；question 以 answer / wasCustom / index 返回。自填在原生 UI trim 后返回。普通 tool_call 不足以绑定最终参数，Char 使用 `tool_execution_start.args`，由真实 AgentSession转发到原扩展执行；tool_execution_end／轮次边界清理候选。

源码 SHA256：questionnaire `a305e4f19b45e05328599349da0d56377c1fd10cff14bfd8d629c20140532c4c`；question `c9a08fbcfb2a656185f21d2cf09cd035436d6de68a3efd59ca76219902f17812`。未改这些用户扩展文件。支持的运行 factory 指纹在 custom-requests.mjs；Jiti编译后的不同实现不猜测兼容，继续原生。

危险命令来自本机 `@aliou/pi-guardrails 0.19.0` 的 permission-gate，不是Pi核心通用confirm。原 handler 检查当前规则、已允许命令及 autoDeny，再通过 `guardrails:prompt:opened` 发布 source / feature / prompt UUID / action command / reason / context，调用原 custom factory，最后发布同UUID closed。custom Promise 原始结果为 allow、allow-session、deny、stop；allow-session会保存命令会话grant，Char不提供；stop由原handler ctx.abort并返回block。原始prompt.ts SHA256 `66445816c2cd70bced456758e7a12701073987a995e81773b203e2ab79c6872f`。未改guardrails源码、配置或判断规则。

custom API 虽没有 AbortSignal，却把同一 renderer 的 done 提供给factory。已核对这三个具体factory，Char转交同样形状的result给该done，等待原custom Promise解析并比较结果才确认accepted；未知factory不转交。不能据此声称任意custom UI都能安全回答或取消。select/input/confirm/custom/editor共享编辑器容器，互相替换时使旧请求过期；不同会话原始回调独立。RPC custom未创建factory时，其原生fallback菜单不会作为Char普通问卷发布。

复现命令使用真实 Loader/Runner + 原用户扩展，报告“custom UI已打开但没有feedback”；0.3.0通过同路径接收完整原结果。另用真实Pi CLI的interactive模式、隔离PTY、localhost模型fixture验证实际问卷及危险命令拒绝。`--approve`/`--no-approve`在此Pi版本仅控制项目文件信任，不是危险命令授权；测试没有用它改变危险命令策略。


## 0.3.1：真实更新／重载契约（2026-10-14）

用户已导入0.3.0、更新集成且执行 `/reload`，当前Pi仍只有Hook问卷停顿，未创建feedback目录或endpoint。真实Pi 1.1.0加载器在clearExtensionCache之后仍复用旧index.js／observer.mjs的Node原生ESM缓存：同进程改源码后仍返回旧版本，独立新进程的0.3.0测试未覆盖该路径。

Pi目录发现优先index.ts，再index.js；TypeScript完整本地依赖链通过jiti的moduleCache:false执行，同进程清缓存后更新生效。0.3.1安装器将Char所属入口和四个模块生成.ts文件，移除有备份的旧.js/.mjs所属文件，保留第三方扩展及用户文件。源码／运行包仍保留.mjs供adapter及测试使用。迁移后入口和依赖必须一起使用TS路径；只换index扩展名仍会缓存原.mjs依赖。真实discoverAndLoadExtensions回归覆盖旧ESM→新TS和第二次依赖修改，均建立一个endpoint并把Blue送回原始UI Promise。

## 2026-10-14：原生选项补充

本机原始 `question.ts` 的编辑动作以 `selected.label + " "` 预填；提交返回 trim 文本、wasCustom=true、不含 index。`questionnaire.ts` 的编辑提交返回相同合并文本为 value/label，wasCustom=true，并保留当前一基 index；Other 使用 options.length+1。allowOther=false 仅禁止完全自填，仍允许编辑选项。0.3.2 按此原生形状转换明确的 selected＋text；宿主1.3.1的 allowsSupplement 为可选 opt-in，旧插件默认false。来源仍为上文记录的原始扩展源码，未修改它们。
