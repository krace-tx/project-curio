# 多引擎路由矩阵与环境检测

根据资产类别、实时成本与本机环境，按优先级自动选择最优生成后端。

## 一、环境预检命令

执行生成前先一次性探测可用工具与凭证：

```bash
which gemini-api ffmpeg ffprobe python3
env | grep -E "^(GEMINI_API_KEY|ELEVENLABS_API_KEY|ACESTEP_API_URL)=" | cut -d= -f1
```

- `ffmpeg` 与 `ffprobe` 为母带处理与五道门禁硬依赖，缺失时先通过 `brew install ffmpeg` 安装。
- `gemini-api` 缺失但已有 `GEMINI_API_KEY` 时，可按 `gemini-api-cli` 技能指引安装 CLI，或直接通过 `google-genai` Python SDK 调用。

---

## 二、按类别路由矩阵

| 资产类别 | 首选引擎 | 备选引擎 | 离线兜底 | 选型理由 |
| :--- | :--- | :--- | :--- | :--- |
| `bgm` | `REAPER + reaper MCP` | `gemini-api music` / `lyria-3.5` | `ACE-Step 1.5` 本地服务 | 可视化分轨编曲、精准卡小节无缝循环、支持实时试听微调 |
| `ambience` | `REAPER + reaper MCP` | `ElevenLabs SFX` 或 `lyria-3.5` | `ffmpeg` 滤波噪声合成 | 多层音景叠加与实时滤波塑形可控，交叉淡化自然 |
| `sfx` | `REAPER + reaper MCP` | `ElevenLabs SFX` | `Python`/`ffmpeg` 物理合成 | 支持合成器与实录分层混音、瞬态清晰可控 |
| `ui` | `REAPER 合成器` 或 `Python`/`ffmpeg` | `ElevenLabs SFX` | 合成器波形包络 | 毫秒级精准起音与干净谐波，零扩散模型杂噪 |
| `voice` | `gemini-api tts` / `gemini-3.8-flash-tts` | `ElevenLabs TTS` | 本地开源 TTS | 支持多角色音色与情感韵律，直接输出 24kHz WAV |

---

## 三、标准调用模板

### 0. REAPER + TwelveTake MCP 交互式 DAW 闭环

- **本机安装**：`/Applications/REAPER.app` + `~/.local/bin/twelvetake-reaper-mcp`
- **自动桥接**：`~/Library/Application Support/REAPER/Scripts/__startup.lua` 已配置开机自启 `reaper_mcp_bridge.lua` 与 `twelvetake_mcp_analyzer.jsfx`
- **推荐免费插件**：`Surge XT`、`Dexed`、`Vital`、`Spitfire LABS`、`BBC Symphony Orchestra Discover`
- **标准操作流**：
  1. 先调用 `get_project_summary` 获取当前轨道、BPM、拍号与标记状态。
  2. 设定 BPM/拍号并按职责建轨，挂载 VST3/AU 合成器或 REAPER 内置 `ReaSynth`/`ReaSamplOmatic5000`/`ReaEQ`/`ReaComp`/`ReaVerbate`。
  3. 创建 MIDI Item 并批量写入和弦、旋律、贝斯与鼓组音符，执行 `humanize`、`quantize` 或 `velocity ramp`。
  4. 为无缝循环段创建 Region 标记，提示用户在 REAPER 中按空格试听微调，随后渲染至 `build/audio_staging/` 并执行 `audio_mastering.py` 五道门禁验收。

### 1. Lyria 3.5 音乐生成

```bash
mkdir -p build/audio_staging
gemini-api music \
  "Cozy Japanese shrine night ambience music, gentle koto arpeggios, soft bamboo flute, warm felt piano, 84 BPM, D major, seamless steady groove, instrumental only, no vocals, no abrupt ending" \
  --out build/audio_staging/bgm_shrine_night_raw.wav
```

### 2. Gemini 语音合成

```bash
gemini-api tts "Welcome back, traveler. The lanterns are lit." \
  -v Kore --out build/audio_staging/vo_shrine_welcome_raw.wav
```

### 3. ElevenLabs Sound Effects API

```bash
curl -sS -X POST "https://api.elevenlabs.io/v1/sound-generation" \
  -H "xi-api-key: ${ELEVENLABS_API_KEY}" \
  -H "Content-Type: application/json" \
  -d '{
    "text": "Crisp wooden button click for cozy puzzle UI, clean transient, dry studio recording, no reverb",
    "duration_seconds": 0.5,
    "prompt_influence": 0.55
  }' \
  --output build/audio_staging/ui_click_raw.mp3
```

### 4. 本地 ACE-Step 1.5 HTTP 服务

```bash
curl -sS -X POST "${ACESTEP_API_URL:-http://127.0.0.1:8001}/generate" \
  -H "Content-Type: application/json" \
  -d '{
    "prompt": "upbeat chiptune parkour game loop, 132 bpm, bright synth lead, punchy drums, instrumental",
    "audio_duration": 45,
    "audio_format": "wav"
  }' \
  --output build/audio_staging/bgm_parkour_raw.wav
```

### 5. 离线程序化 UI 音与基础提示音

无外部 API Key 或需要极净 UI 反馈时，直接用 `ffmpeg` 生成干净波形再走母带脚本：

```bash
# 清脆双音确认提示音：880Hz 过渡至 1320Hz，总长 140ms
ffmpeg -y -f lavfi -i "sine=frequency=880:duration=0.06" \
  -f lavfi -i "sine=frequency=1320:duration=0.08" \
  -filter_complex "[0:a]afade=t=in:d=0.004,afade=t=out:st=0.04:d=0.02[a];[1:a]afade=t=in:d=0.004,afade=t=out:st=0.02:d=0.06[b];[a][b]concat=n=2:v=0:a=1" \
  -ar 48000 -ac 1 build/audio_staging/ui_confirm_raw.wav
```
