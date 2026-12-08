---
name: game-audio-pipeline
description: >-
  游戏音乐、音效与语音生产及母带后处理管线。在生成游戏 BGM/SFX/UI/语音、编写音频提示词、制作无缝循环、执行响度归一化或接入 Godot 4 App.audio 总线时触发。
---

# 游戏音乐与音效生产管线

## 一、参考分册

- 多引擎选型与调用命令：[references/engine_routing_matrix.md](references/engine_routing_matrix.md)
- 提示词蓝图与反向约束：[references/prompt_craft_guide.md](references/prompt_craft_guide.md)
- 响度预算、循环算法与 `App.audio` 接入：[references/mastering_and_godot_spec.md](references/mastering_and_godot_spec.md)

## 二、生产流程

1. **规格立项**：生成前锁定资产 ID `<type>_<scope>_<action>`、类别、调性/BPM、目标时长及落位目录 `src/assets/common/audio/` 或 `src/assets/<bundle>/audio/`。
2. **引擎路由**：
   - 可微调编曲与合成器效果链：优先 `REAPER` + `reaper` MCP。
   - 生成式 BGM 与氛围音：`gemini-api music` `lyria-3.5`、本地 `ACE-Step 1.5` 或 `ElevenLabs Music`。
   - SFX 与 UI 瞬态音：优先 REAPER / 程序化合成，或 `ElevenLabs Sound Effects`。
   - 角色语音：`gemini-api tts` `gemini-3.8-flash-tts` 或 `ElevenLabs TTS`。
3. **暂存生成**：原始候选音轨一律输出至 `build/audio_staging/`，严禁未处理原稿直接写入 `src/`。
4. **母带后处理与无缝循环**：
   ```bash
   python3 .agents/skills/game-audio-pipeline/scripts/audio_mastering.py master \
     --in build/audio_staging/raw_bgm.wav \
     --out src/assets/shrine/audio/bgm/bgm_shrine_night_loop.ogg \
     --type bgm --loop-crossfade 1.5

   python3 .agents/skills/game-audio-pipeline/scripts/audio_mastering.py master \
     --in build/audio_staging/raw_jump.wav \
     --out src/assets/parkour/audio/sfx/sfx_parkour_jump_01.wav \
     --type sfx --variants 3
   ```
5. **五道量化门禁**：
   ```bash
   python3 .agents/skills/game-audio-pipeline/scripts/audio_mastering.py audit \
     --path src/assets/shrine/audio/bgm/bgm_shrine_night_loop.ogg --type bgm
   ```
   | 门禁 | 阻断标准 |
   | :--- | :--- |
   | G1 格式与采样率 | 非 `44100/48000 Hz` 或 BGM 非 `ogg`、SFX/UI 非 `wav pcm_s16le` |
   | G2 真峰值防削波 | True Peak `> -0.5 dBTP` |
   | G3 响度预算 | 综合响度 `LUFS` 超出类别容差 |
   | G4 偏置与时长 | `|DC| >= 0.01` 或时长越界 |
   | G5 起音与命名 | 命名违反 `R14` 或 SFX/UI 开头静音 `> 50ms` |
6. **总线接入**：按 `res://addressables/groups/` 分包边界落位，统一调用 `App.audio.play_bgm(...)` 与 `App.audio.play_sfx(...)`，严禁篡改共享 `AudioStream.loop` 或自建孤立全局播放器。
