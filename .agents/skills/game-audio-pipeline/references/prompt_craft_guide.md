# 游戏音乐与音效提示词工程指南

AI 音频模型的常见失败模式集中在：**意外人声**、**尾声自动淡出破坏循环**、**过度混响导致混音浑浊**、**SFX 前置静音与多余尾音**。编写提示词必须采用结构化英文槽位并显式声明约束。

## 一、BGM 结构化公式

```text
[Genre & Game Context], [Mood & Energy Curve], [Primary Instruments + Rhythm Section],
[Tempo BPM] + [Key & Mode], [Mix & Stereo Character], [Loop & Exclusion Constraints]
```

### 关键约束词

- **循环友好**：`steady groove throughout, consistent energy, seamless loopable arrangement, no intro buildup, no fade out, no final cadence`
- **纯器乐锁死**：`instrumental only, no vocals, no singing, no choir lyrics, no spoken words`
- **留出混音空间**：`clean midrange space for sound effects, controlled sub bass, balanced studio mix`

### 场景示例

- **温馨主界面 / 神社探索**：
  `Cozy indie adventure game town theme, peaceful nostalgic warmth, nylon acoustic guitar fingerpicking, soft felt piano chords, delicate woodwind countermelody, light brush shaker, 88 BPM, G major, warm intimate mix with open midrange for UI sounds, steady loopable energy, instrumental only, no vocals, no fade out`
- **快节奏跑酷关卡**：
  `High-energy stylized action platformer soundtrack, playful urgent momentum, bright analog synth lead, funky slap bass, crisp tight breakbeat drums, 134 BPM, E minor, punchy modern game mix, consistent loopable groove, instrumental only, no vocals, no dramatic ending`
- **Boss 战 / 高压战斗**：
  `Epic tactical RPG boss battle music, intense driving tension, rhythmic staccato strings, brass stabs, taiko percussion, pulsing sub synth, 148 BPM, D minor, wide cinematic mix, nonstop loopable energy, instrumental only, no speech`

---

## 二、SFX 拟音结构化公式

```text
[Core Physical Action & Material], [Transient Attack Character], [Body & Resonance],
[Tail & Decay Length], [Recording Perspective & Dryness]
```

### 关键约束词

- **干声防糊**：`dry studio foley recording, close-mic perspective, no room reverb, no background music, single isolated sound event`
- **利落起音**：`instant sharp transient, zero lead-in silence, crisp impact`

### 场景示例

- **角色二段跳**：
  `Stylized game character double jump swoosh, crisp air whoosh with subtle upward tonal chime, light cloth rustle, short 0.35 second decay, clean dry foley, isolated single sound, no reverb, no background music`
- **木质/石质脚步声**：
  `Single light footstep on dry stone courtyard tile, crisp heel tap and soft sole scuff, short natural decay, close-mic dry foley recording, isolated single step, no echo, no ambience`
- **收集金币/道具**：
  `Bright arcade pickup chime for collectible crystal, sparkling metallic bell attack followed by harmonic major fifth shimmer, crisp 0.6 second tail, clean studio sound design, no background noise`

---

## 三、UI 交互音提示词

UI 音效优先级是**低疲劳、短促、频段清晰、绝不抢戏**：

- **悬停 Hover**：`Ultra subtle soft wooden tick for game UI hover, muted high-mid tap, 60 milliseconds, clean dry studio sound, non-fatiguing`
- **确认 Confirm**：`Pleasant tactile glass marimba click for UI confirm button, warm resonant attack, crisp 150 milliseconds, dry studio recording`
- **取消 / 返回 Cancel**：`Soft downward muted woodblock pop for UI back action, gentle low-mid thud, 120 milliseconds, clean dry sound`
- **错误 / 禁用 Error**：`Gentle dull double low thump for UI invalid action, non-harsh muted tone, 200 milliseconds, dry studio sound`

---

## 四、Ambience 环境音景提示词

环境音用于铺底，必须**去突兀瞬态、去可辨人声、能量平稳**：

- **夜间微风与虫鸣**：
  `Seamless loopable night shrine courtyard ambience, gentle rustling cedar leaves in light breeze, distant soft crickets, faint wooden wind chime far away, calm flat dynamic bed, stereo field recording, no sudden loud events, no human voices, no music`

---

## 五、动态分层音乐技巧

需要实现探索态与战斗态无缝切换时，不要分别生成完全不相干的两首曲子：

1. 保持**完全一致的 BPM、调性与小节长度**，例如 `120 BPM, A minor`。
2. 探索版强调拨弦、铺底与轻打击乐；高潮版在同一骨架上声明叠加鼓组与铜管张力。
3. 导出前用 `audio_mastering.py` 裁剪至相同整数小节时长，确保交叉淡变时拍点对齐。
