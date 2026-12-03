---
name: game-audio-pipeline
description: >-
  专业级游戏音乐、音效、环境声与语音 AI 生产、母带后处理及 Godot 4 交付管线。在用户要求生成游戏 BGM、编写或优化音乐音效提示词、制作无缝循环配乐、批量产出 UI 与战斗音效、执行响度归一化与去爆音母带处理、验收音频资产质量，或将音频接入 Godot 4 App.audio 总线时自动触发。强制执行「音频规格立项 ➔ 引擎路由与提示词构建 ➔ 原始音轨生成 ➔ 母带后处理与无缝循环 ➔ 五道量化质量门禁 ➔ Godot 4 分包落位」六步闭环，严禁把未裁剪、未归一、带静音延迟或爆音的原始 AI 音频直接放入项目资产目录。
---

# 游戏音乐与音效 AI 生产管线

围绕 **规格先行**、**多引擎精准路由**、**工程化母带后处理** 与 **量化质量门禁** 四个核心环节，将生成式音频转化为可直接上线 Godot 4 项目的工业级资产。

## 触发条件

满足以下任一意图时强制激活本技能：

- 为场景、关卡、界面或战斗设计并生成 BGM、Ambience、SFX、UI 反馈音或角色语音
- 编写面向 Lyria 3.5、ElevenLabs、ACE-Step 或程序合成的专业音乐音效提示词
- 对 AI 产出的原始音频执行无缝循环拼接、前后静音切除、微淡入淡出防爆音与 LUFS 响度对齐
- 校验项目音频文件的采样率、声道、真峰值、响度、开头延迟与命名规范
- 将音频资产按分包边界落位并接入 `App.audio` 总线播放系统

## 知识索引

```text
.agents/skills/game-audio-pipeline/
├── SKILL.md                                # 六步闭环、核心红线与交付标准
├── references/
│   ├── engine_routing_matrix.md            # 多引擎选型矩阵、本地工具检测与调用命令
│   ├── prompt_craft_guide.md               # BGM / SFX / Ambience / UI / Voice 提示词蓝图与反向约束
│   └── mastering_and_godot_spec.md         # 响度预算、无缝循环算法、分包目录与 App.audio 接入规范
└── scripts/
    └── audio_mastering.py                  # 基于 ffmpeg/ffprobe 的母带处理与五道量化门禁脚本
```

按当前阶段按需读取对应参考文档：

- 选型与引擎调用：查阅 [engine_routing_matrix.md](references/engine_routing_matrix.md)
- 提示词设计与反幻觉约束：查阅 [prompt_craft_guide.md](references/prompt_craft_guide.md)
- 母带参数、命名与 Godot 接入：查阅 [mastering_and_godot_spec.md](references/mastering_and_godot_spec.md)

---

## 六步生产闭环

### 1. 音频规格立项

生成前必须先输出精简的《音频资产规格表》，锁定以下字段后再调用任何生成工具：

| 字段 | 说明 |
| :--- | :--- |
| 资产 ID | 严格遵守 `<type>_<scope>_<action>_<variant>`，如 `bgm_shrine_night_loop`、`sfx_parkour_jump_01` |
| 类别 | `bgm` / `ambience` / `sfx` / `ui` / `voice` |
| 情绪与配器 | 风格、调性、BPM、核心乐器或物理材质来源 |
| 时长与循环 | BGM `30 ~ 90s` 无缝循环；Ambience `20 ~ 60s` 循环；SFX `0.15 ~ 2.5s`；UI `0.05 ~ 0.4s` |
| 落位分包 | 公共资源入 `src/assets/common/audio/`；专题/分包入 `src/assets/<bundle>/audio/` |

### 2. 引擎路由与提示词构建

查阅 [engine_routing_matrix.md](references/engine_routing_matrix.md) 检查本机可用引擎与凭证，按类别路由：

- **交互编曲与可微调 BGM / 效果链**：优先走 **REAPER + `reaper` MCP** 闭环，直接在时间轴建轨、写 MIDI、挂合成器与效果链、标区域并渲染分轨，用户可在 REAPER 实时试听微调。
- **生成式 BGM 与长氛围音**：可用 `gemini-api music` 调用 `lyria-3.5`，或本地 `ACE-Step 1.5`，备选 `ElevenLabs Music`。
- **写实 SFX 与环境拟音**：优先 REAPER 合成与分层混音，或 `ElevenLabs Sound Effects`、离线 `ffmpeg`/`Python` 程序合成。
- **极简 UI 反馈音**：优先 REAPER 合成器或程序化合成精确瞬态，避免扩散模型生成浑浊尾音。
- **角色语音与播报**：优先 `gemini-api tts` 调用 `gemini-3.8-flash-tts`，备选 `ElevenLabs TTS`。

使用生成式引擎时查阅 [prompt_craft_guide.md](references/prompt_craft_guide.md) 编写结构化英文提示词，明确锁定 BPM、调性、无干声人声、无淡出尾声或干声无混响等边界。

### 3. 原始音轨生成与暂存

所有原始生成产物与多备选版本**一律输出到暂存目录 `build/audio_staging/`**，严禁直接写入 `src/`。

- 对关键 BGM 与高频 SFX 至少生成 `2 ~ 3` 个候选版本择优。
- 生成后先用 `ffprobe` 核对原始时长、声道与是否存在明显静音断层。

### 4. 母带后处理与无缝循环

调用 [audio_mastering.py](scripts/audio_mastering.py) 执行标准化母带处理：

```bash
# BGM：双遍 -16 LUFS 响度对齐 + 1.5s 等功率首尾交叉无缝循环 + OGG 编码
python3 .agents/skills/game-audio-pipeline/scripts/audio_mastering.py master \
  --in build/audio_staging/raw_bgm.wav \
  --out src/assets/shrine/audio/bgm/bgm_shrine_night_loop.ogg \
  --type bgm --loop-crossfade 1.5

# SFX：切除首尾静音 + 去爆音微淡入淡出 + 单声道 -14 LUFS + WAV 编码 + 3 个音高变体
python3 .agents/skills/game-audio-pipeline/scripts/audio_mastering.py master \
  --in build/audio_staging/raw_jump.wav \
  --out src/assets/parkour/audio/sfx/sfx_parkour_jump_01.wav \
  --type sfx --variants 3
```

### 5. 五道量化质量门禁

所有拟交付资产必须通过自动化门禁审计，任一 `FAIL` 项阻断交付：

```bash
python3 .agents/skills/game-audio-pipeline/scripts/audio_mastering.py audit \
  --path src/assets/shrine/audio/bgm/bgm_shrine_night_loop.ogg \
  --type bgm
```

| 门禁 | 检验指标 | 阻断标准 |
| :--- | :--- | :--- |
| G1 格式与采样率 | 容器、编码、采样率与声道数 | 非 `44100/48000 Hz` 或 BGM 非 `ogg`、SFX/UI 非 `wav pcm_s16le` |
| G2 真峰值防削波 | `ebur128` True Peak `dBTP` | 真峰值 `> -0.5 dBTP` |
| G3 响度预算 | 综合响度 `LUFS` 相对目标偏差 | 超出对应类别容差区间 |
| G4 直流偏置与时长 | `DC offset` 与合理时长上下限 | `|DC| >= 0.01` 或时长明显越界 |
| G5 零延迟起音与命名 | 命名规范与 SFX/UI 开头静音长度 | 命名违规或 SFX/UI 开头死寂 `> 50ms` |

### 6. Godot 4 分包落位与总线接入

- 按五层垂直切片与 `pack.json` 边界落位，禁止玩法模块跨包引用其他玩法模块的音频文件。
- 播放一律经由 `App.audio` 门面：`App.audio.play_bgm(path, 0.0, 1.0, true)` 与 `App.audio.play_sfx(path, 0.0, randf_range(0.95, 1.05))`，严禁绕过框架手建孤立 `AudioStreamPlayer` 节点管理全局背景乐或常规音效。
- 交付后清理或保留 `build/audio_staging/` 均不会进入导出包，但必须确认 `src/` 内零未处理原稿。

---

## 不可妥协红线

1. **禁止原稿直出**：未经过去静音、微淡入淡出与响度母带处理的原始 AI 音频不得进入 `src/`。
2. **禁止直改流循环属性**：`BgmPlayer` 通过 `finished` 信号无损循环，循环逻辑必须依赖音频自身无缝接缝与 `play_bgm(..., loop=true)`，禁止在业务代码中篡改共享 `AudioStream` 的 `.loop`。
3. **禁止高频 UI/SFX 出现起音死寂**：超过 `50ms` 的开头空白会让玩家产生操作卡顿错觉，必须切除。
4. **禁止单条音效高频重复无变体**：脚步、跳跃、点击、受击等高频动作须提供多变体或配合 `pitch_scale` 随机微调。
5. **禁止跨分包资产泄漏**：通用 UI 音效归属 `src/assets/common/audio/`，专题 BGM/SFX 归属对应 `src/assets/<bundle>/audio/`。
