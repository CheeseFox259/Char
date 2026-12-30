# 菲比 · Char 官方模块化外观示例（v3.0.0）

融合《鸣潮》黎那汐塔·隐海修会教士**菲比（Phoebe）**官方圣职者设定与社区现象级二创**「菲比啾比」**（Q 版团子反差萌）的全模块 `schemaVersion: 3` 桌面伙伴。支持独立槽位混搭、免解压 `.charpet.zip` 直接导入，以及三套风格鲜明且不干扰日常编码的主题。

![日光与月夜、桌面与四边姿态](../../../docs/assets/feibi-themes-edges.png)

![日光闲置](../../../docs/assets/feibi-idle.webp)

![表情与动作](../../../docs/assets/feibi-expressions.png)

## 使用与验收

包目录：`packages/feibi.charpet`（同时生成免解压压缩包 `packages/feibi.charpet.zip`）；包 ID：`feibi.pet`（`v3.0.0`）。

**现已作为 Char 内置形象随应用直接提供**：安装并打开 Char 后，直接在 **设置 → 外观与预设** 的「桌宠主形象」中选择 **菲比 · Phoebe** 即可开箱使用（无需手工导入），也可在「模块化槽位混搭」中单独挂载菲比的「镜之环气泡皮肤」、「圣祈凝辉粒子特效」或「菲比啾比语音池」。若你基于本目录源码做了二次修改，可通过 **导入形象或预设…**（或直接拖入设置窗口）覆盖内置版本，随时点击「恢复内置」即可还原。完整验收清单见 [GUI 验收说明](USER-ACCEPTANCE.md)。

## 全模块角色设计（`schemaVersion: 3`）

| 模块 / 维度 | 角色贴合设计与日常防打扰边界 |
| --- | --- |
| **三套主题（`themes`）** | **① 圣祈凝辉 · 日光（`day`）**：修会金白蓝主色调与衍射圣辉（对应官方【赦罪】形态）；**② 星海晚祷 · 月夜（`night`）**：拉古那彩窗深蓝紫低眩光夜景（对应【告解】形态，保护暖肤色不泛灰）；**③ 菲比啾比 · 团子（`chupi`）**：常驻夏弥尔星眸、暖粉腮红点缀、发卡蓝金气泡与团子欢呼回城音 |
| **动作与表情（`pet`）** | 15 组动作（7 组基础动作 + `curious`、`focus`、`concern`、`celebrate`、`drag` + 新增 **`pray` 圣祈微祷**、**`sparkle` 圣辉星眸**、**`chupi` 菲比啾比 Q 弹团子摇**）；新增 **`starry` 夏弥尔四芒星瞳** 与 **`chupi` 红晕弯眼笑颜** 分层状态；192×192、30 fps |
| **分层跟随与四边** | 身体、八向转头、眼白/眼睑、双瞳/高光独立分层与眼眶椭圆遮罩；桌面与左/右/上/下四边独立锚点、倾斜、镜像与 `edgeInset = 0.09` 探出接缝 |
| **镜之环气泡皮肤（`bubbles`）** | **主气泡壳 `shell`**：半透明「镜之环」双圈金蓝细丝与对角夏弥尔四芒星（中心 78% 纯净留白保证 Agent 图标与魔法气泡高可读）；**折叠泡 `overflowShell`**：独立 8 方位棱晶法阵与顶冠圣星区分 `+N` 汇总入口；**CLI 角标 `cliBadge`**：深蓝修会珐琅底配金色提示符与圣星微标；**计龄曲线 `aging`**：240s 柔和放大至 `1.38×`，醒目但不遮挡代码 |
| **衍射粒子与贴边圣光（`effects`）** | 自带 3 张 64×64 高清 RGBA 粒子贴图（**夏弥尔四芒圣星 `✦`**、**圣祈凝辉棱晶 `◇`**、**啾比 `÷` 发卡光羽**），完整覆盖全部 8 类触发器（点击升腾圣星、气泡破碎棱晶飞散、`Ctrl+B` 光羽回城、极克制的 1.1/s 贴边微尘与悬停微闪），遵循 Reduce Motion 与遮挡自动停发 |
| **分场景音效与语音池（`sounds`）** | 保留 18 条 `CC BY-NC-SA 4.0`「菲比啾比」原声并按语义分组（提问提醒 `phoebe_0..2`、异常提醒 `phoeba_chubby_1..2`、轮次结束 `phoebe_chubby_4 / chubby_0..1`、点击桌宠 18 条全随机零冷却可打断）；另以纯数学谐波合成 2 条超轻柔水晶微音（展开魔法气泡 `prism_open.wav`、日常回城 `mirror_return.wav`，22%–25% 音量），**悬停与点击气泡保持静音**，日常编码零语音惊扰 |
| **交互脚本与连戳彩蛋（`behavior`）** | 纯事件驱动（无定时器/轮询）：悬停专注、客户端提问星眸好奇、异常担忧、完成庆祝（同状态自动去重）；**单击桌宠保持原回城/轻按反馈不变，0.9 秒内连戳两下唤醒 `chupi`「菲比啾比团子摇」彩蛋**；二次提醒升级触发 `sparkle` 星眸提醒 |
| **软件图标与预览（`icon` / `preview`）** | 三套主题各自配备带夏弥尔圣星点缀的右探头软件图标（`day`/`night` 1024×1024，`chupi` 512×512）及 256×256 镜之环角色预览卡 `preview.png` |

## 从源码可复现构建

`art/master.png` 为唯一角色原画基准，`generator/`（`showcase.py`、`motifs.py`、`build.py`、`art.py`、`behavior.js`、`showcase_preview.py`）确定性生成分层帧、镜之环气泡、粒子贴图、谐波微音、预览卡及 `.charpet` / `.charpet.zip`：

```sh
uv run --with pillow --with numpy sh examples/appearance/feibi/generator/make.sh
```

任意当前目录执行 `generator/make.sh` 均自动定位工作区并运行 `char-package-check skin` 生产校验，审计报告输出至 `reports/package-audit.json`（严格受控于 32 MiB 裸 RGBA 预算内）。性能测量方法与历史基线见 [性能说明](PERFORMANCE.md)。

## 素材与许可说明

角色原画参考由使用者提供，角色相关权利归原权利人（KURO GAMES《鸣潮》）。18 条「菲比啾比」MP3 语音来自 [Genius-Society/phoebe_chubby](https://github.com/Genius-Society/phoebe_chubby)（CC BY-NC-SA 4.0，原样打包未剪辑转码）；2 条水晶棱晶 `.wav` 微音、镜之环气泡与粒子几何贴图由生成器代码（MIT）纯数学合成。完整版权声明已随包内置于 `ASSET-NOTICES.md` 与 `LICENSE-CC-BY-NC-SA-4.0.txt`，详见[素材说明](ASSET-NOTICES.md)。
