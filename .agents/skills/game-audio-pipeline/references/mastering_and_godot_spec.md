# 母带响度规范、无缝循环与 Godot 4 交付标准

## 一、五类资产技术规格表

| 类别 | 交付格式 | 采样率 | 声道 | 目标响度 LUFS | 真峰值上限 dBTP | 典型时长 | 命名模式 |
| :--- | :--- | :--- | :--- | :--- | :--- | :--- | :--- |
| `bgm` | `.ogg` Vorbis Q6 | `48000 Hz` | 立体声 2ch | `-16.0 ± 2.5` | `-1.5` | `30 ~ 120s` | `bgm_<scope>_<mood>_loop.ogg` |
| `ambience` | `.ogg` Vorbis Q5 | `48000 Hz` | 立体声 2ch | `-22.0 ± 3.0` | `-2.0` | `15 ~ 90s` | `amb_<scope>_<scene>_loop.ogg` |
| `sfx` | `.wav` PCM 16-bit | `48000 Hz` | 单声道 1ch | `-14.0 ± 3.5` | `-1.0` | `0.08 ~ 5.0s` | `sfx_<scope>_<action>_01.wav` |
| `ui` | `.wav` PCM 16-bit | `48000 Hz` | 单声道 1ch | `-18.0 ± 3.5` | `-1.5` | `0.04 ~ 1.0s` | `sfx_<scope>_ui_<action>_01.wav` |
| `voice` | `.ogg` Vorbis Q5 | `48000 Hz` | 单声道 1ch | `-16.0 ± 2.5` | `-1.0` | `0.3 ~ 30.0s` | `vo_<char>_<line>_01.ogg` |

设计原则：

- **BGM 与 Ambience 用 OGG**：文件体积小，适合流式解码且跨平台兼容。
- **SFX 与 UI 用 WAV PCM 16-bit**：内存常驻零解码延迟，契合 `SfxPool` 同步缓存热路径瞬发需求；3D 空间音效须为单声道才能被 `AudioStreamPlayer3D` 正确做声像衰减。
- **响度阶梯**：核心动作 SFX `-14 LUFS` > BGM 与语音 `-16 LUFS` > UI 交互 `-18 LUFS` > 环境铺底 `-22 LUFS`，无需手动调推子即可天然分层。

---

## 二、无缝循环等功率交叉淡化算法

原始 AI 音乐往往首尾不衔接。`audio_mastering.py` 对 `bgm` / `ambience` 执行以下无接缝算法：

1. 切除开头与末尾超过阈值的死寂段。
2. 取尾段时长 `D` 作为交叉区，主循环体取 `[D, Total - D]`。
3. 将开头 `[0, D]` 与末尾 `[Total - D, Total]` 按等功率三角曲线 `acrossfade=d=D:c1=tri:c2=tri` 叠加生成平滑过渡尾段并接在主体之后。
4. 结果时长为 `Total - D`，首帧与末帧连续衔接，零咔嗒声且无需依赖引擎端 `.loop` 属性篡改。

---

## 三、项目目录与分包落位规范

严格对齐 `src/assets/` 统一资产池与 `Addressables` 分包热更边界：

```text
src/assets/common/audio/                   # 公共层：全局 BGM、开屏标识与通用 UI 音效，文件须以 bgm_common_ / sfx_common_ 开头
├── bgm/
└── sfx/

src/assets/<bundle>/audio/                # 专题/分包层：由 res://addressables/groups/ 编排打入独立 .spck 热更包
├── bgm/
└── sfx/

build/audio_staging/                      # 临时区：AI 原始多版本产物，已被 .exportignore 排除
```

---

## 四、Godot 4 `App.audio` 接入范式

本项目音频总线由 `AudioSystem` 自动维护 `Master`、`BGM`、`SFX` 三条总线，业务层统一走 `App.audio` 门面：

```gdscript
# 1. 场景入场播放循环 BGM，1.0 秒交叉淡入
App.audio.play_bgm("res://src/assets/shrine/audio/bgm/bgm_shrine_night_loop.ogg", 0.0, 1.0, true)

# 2. 高频动作播放 SFX，叠加多变体与微小音高随机防听觉疲劳
const JUMP_SFX: Array[String] = [
	"res://src/assets/parkour/audio/sfx/sfx_parkour_jump_01.wav",
	"res://src/assets/parkour/audio/sfx/sfx_parkour_jump_02.wav",
]
App.audio.play_sfx(JUMP_SFX.pick_random(), 0.0, randf_range(0.95, 1.05))

# 3. 剧情语音或过场视频期间正交压低 BGM，绝不污染用户设置
App.audio.duck_bgm(0.25, 0.35)
App.audio.unduck_bgm(0.4)
```

---

## 五、Godot `.import` 核对要点

- **WAV 文件**：确认未开启多余 `force/loop_mode`，保持 `compress/mode=0` 保证瞬发低延迟。
- **OGG 文件**：保持 `loop=false`，由 `BgmPlayer` 的 `finished` 信号精确控制循环状态，兼顾一次性胜利号角与循环配乐。
