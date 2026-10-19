# Pi 扩展问卷与危险命令审批修复

2026-10-14，用户实测0.2.0气泡无反应，要求完整接入extension问卷与rm -rf类危险命令审批。此轮仍保持原生会话、同一请求、少点击、无草稿和未知即原生的既定边界。

## 复现与原因

真实Pi 1.1.0 Loader/Runner加载用户questionnaire.ts，custom终端窗口已打开，但生产adapter没有feedback。这是遗漏实际custom API，不是仅换气泡样式。此前select/input/confirm测试没有覆盖用户真正的扩展。危险命令来自已安装pi-guardrails 0.19.0的permissionGate，同样使用custom；普通confirm不能代替此审批。

本机已安装Char仍为1.2.0，尚无本轮WarpOss身份字段宿主补丁。新插件不能自动补上旧应用SDK；须交付更新App与0.3.0包，并说明包导入、集成更新、Pi reload三个不同步骤。

## 实现

- 原工具最终execution_start参数与guardrails的原prompt UUID建立表单；严格校验类型、完整内容、单选／自填规则。只匹配已核对factory指纹，没有标题推断。
- 调用同一renderer的done，原终端UI正常关闭，原Promise必须实际收到相同结果才accepted；回调调用本身不算成功。不新建Agent、不盲发按键。
- questionnaire多题、原option value／label／index、自填wasCustom及cancelled形状保持；question保持其单题形状。0.3.2支持选项与补充并存，按原编辑动作合并label与trim后的文本，保持wasCustom及index；完全自填仍受allowOther控制。
- 原guardrails仍检测危险命令。完整显示command/reason/cwd，Char仅提供allow／deny／stop；不提供allow-session，不改危险规则、自动拒绝或权限配置。stop仍由原handler中止Agent。
- Native／Char单一胜者，提交ID回执幂等，旧请求不能换新提交ID重复成功。未知／过期回原生；同会话的select/input/confirm/custom/editor替换使旧请求过期，不调用旧done关闭另一个窗口。RPC权限降级菜单保留原生，避免把持久会话授权当普通问卷开放。不同会话独立。
- 原生custom的通用UI事件不覆盖已识别审批类型；Agent结束后旧窗口不能重新提交，迟到的窗口完成也不把结束状态改为运行。
- 增加一个小型标准库custom-requests模块；无新常驻进程，候选／请求／回执／正文有界。完成释放原结果Promise与回调引用，轮次／重载清候选；private socket保留当前请求，元数据日志不写正文答案。

## 验证与边界

真实原扩展Runner验证多题、单题自填、两会话、外部作答、回执、危险命令允许本次／拒绝／停止；只调用审批拦截器，未执行shell。真实interactive Pi CLI + PTY + localhost模型fixture验证问卷选项／补充、rm -rf原生拒绝及原工具结果。没有外部模型调用，未执行删除。日常Char鼠标→用户Pi的验收仍按USER-ACCEPTANCE.md执行，不把fixture当成该鼠标路径。

扩展改版、不同factory／未知custom、并发来源不唯一、editor、secret、远程／子Agent不自动扩展。guardrails被关闭或本来自动拒绝时，Char不制造允许入口。适用源码／原生契约及真实结果见integrations/pi/facts.md和VERIFICATION.md。

0.3.1的TS完整模块图修复已经用户reload后实测成功。0.3.2配合Char1.3.1增加上述选项补充，统一命名魔法气泡并缩短展开等待；详细新证据见Pi VERIFICATION.md。
