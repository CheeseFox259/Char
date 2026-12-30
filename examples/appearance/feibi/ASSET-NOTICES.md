# 菲比示例素材说明

本示例包括用户提供的角色参考图、从参考制作的形象分层动画、镜之环气泡与衍射粒子几何贴图、图标、提醒与互动音效，以及可复现的生成代码。

## 提醒、互动语音与合成微音

- **社区语音包（MP3）**：
  - 提供项目：Genius-Society / Phoebe Chubby，https://github.com/Genius-Society/phoebe_chubby
  - 原文件：该项目 `audio` 目录的 18 条 MP3，保留原文件名。按语义分为需关注提醒池（`phoebe_0..2`）、异常提醒池（`phoeba_chubby_1..2`）、轮次结束提醒池（`phoebe_chubby_4`、`chubby_0..1`）、啾比主题回城欢呼池（`chubby_0..2`）及桌宠点击全量随机互动池。
  - Char 修改：原样提供 MP3，不剪辑或转码音频；播放音量与冷却由包清单声明。
  - 上游许可：Creative Commons Attribution-NonCommercial-ShareAlike 4.0 International（CC BY-NC-SA 4.0），https://creativecommons.org/licenses/by-nc-sa/4.0/ 。保留署名、仅限非商业使用，改编遵循相同许可。上游许可全文见包内及 `audio/LICENSE-CC-BY-NC-SA-4.0.txt`（发行附件中为 `FEIBI-AUDIO-LICENSE.txt`）。
  - 上游语音来源记录：https://github.com/Genius-Society/phoebe_chubby#voice-sources--语音来源 。上游注明《鸣潮》角色相关版权属于 KURO GAMES；此处不声明官方合作或额外授权。
- **合成水晶微音（WAV）**：
  - `audio/prism_open.wav`（面板展开微音）与 `audio/mirror_return.wav`（镜之环回城微音）由 `generator/motifs.py` 基于正弦泛音包络纯数学合成，不含任何第三方音频采样，适用仓库 MIT 许可证。

随包（`feibi.charpet` / `feibi.charpet.zip`）、App 和示例 ZIP 一起提供 `ASSET-NOTICES.md` 与许可全文；单独再分发此形象时也应附带这些说明。

仓库 MIT 许可证覆盖代码与数学合成几何/微音资产，不自动授予角色、参考图或其他第三方素材的商标/著作权。角色素材的权利属于原权利人；对外再分发或商业使用时，应自行取得相应许可。示例用于演示 Char 的模块化外观格式与开发流程，不代表与角色权利人的官方合作。
