# 02 · 组件类型与拆解规范

> 规定组件分级、何时拆分为独立 `.tscn`、各类组件的标准节点模板、默认属性与脚本契约。

---

## 一、 四级组件模型

| 级别 | 典型后缀 | 本地节点预算 | 职责 | Figma 形态 |
| :--- | :--- | :---: | :--- | :--- |
| **Leaf 原子** | `Button` `Label` `Icon` `Slider` `Bar` | 1 ~ 5 | 单一语义展示或交互 | 图层或小型 Component |
| **Prefab 组件** | `Card` `Slot` `Badge` `Banner` `Row` 型复合件 | 3 ~ 15 | 输入展示数据，输出语义信号，无业务流程 | Component / ComponentSet |
| **Zone 区块** | `Panel` `Section` | 10 ~ 30 | 组合多个组件形成功能区，可持有局部状态 | Frame 或 Organism Component |
| **Root 页面** | `Screen` `Dialog` `Overlay` `Hud` | 8 ~ 25 | 分层骨架与区块装配，不直接堆叠叶节点 | 画面区整屏画板 |

单个 `.tscn` 本地节点超过 40 视为违规，必须继续拆分。

---

## 二、 拆解判定

```mermaid
flowchart TD
    A["Figma 中的一组图层"] --> B{"同构结构出现 ≥ 2 次"}
    B -->|是| P["拆为 Prefab 组件"]
    B -->|否| C{"本地节点 > 15 或拥有独立状态机"}
    C -->|是| D{"自行加载或保存领域数据"}
    D -->|是| S["拆为 Section"]
    D -->|否| Z["拆为 Panel 区块"]
    C -->|否| I["保留在父场景内联"]
    P --> E{"被 ≥ 2 个场景复用"}
    E -->|是| CORE["上提至 game/ui 或 game/widgets"]
    E -->|否| MOD["留在场景 presentation/"]
```

| 判定结果 | 文件落点 | 示例 |
| :--- | :--- | :--- |
| 内联 | 父 `.tscn` 内 | 标题行、单个版本号 `Label` |
| Prefab | `presentation/<unit>/<scene>_<unit>_<suffix>.tscn` | `lobby_menu_item_button.tscn` |
| Panel | `presentation/<unit>/<scene>_<unit>_panel.tscn` | `lobby_profile_panel.tscn` |
| Section | `presentation/<name>/<scene>_<name>_section.tscn` | `settings_audio_section.tscn` |
| Core 控件 | `src/game/ui/` 或 `src/game/widgets/<kind>/` | `confirm_dialog.tscn`、通用按钮 |

---

## 三、 通信契约

| 方向 | 规则 | 命名 |
| :--- | :--- | :--- |
| 父 ➔ 子 | 调用子组件强类型公开方法 | `apply(data: XxxData)`、`set_state(state)`、`set_count(n)` |
| 子 ➔ 父 | 只发信号，禁止 `get_parent()`、`owner` 穿透 | 叶与组件：过去分词 `pressed`、`selected`、`value_changed` |
| 视图 ➔ 页面 | 视图根 `UI` 将交互收敛为意图信号 | `continue_requested`、`chapter_changed` |
| 页面 ➔ 服务与路由 | 页面脚本连接视图信号并调度注入的 `services` 或 `GameRouter` | 页面脚本有效行 ≤ 140 |

- 组件只接收展示数据 `*Data`，不直接访问 `App.storage`、`App.net`、`App.auth`。
- `Section` 依赖由所属 `Dialog` 或 `Screen` 通过 `setup()` 注入。

---

## 四、 默认属性矩阵

| 后缀 | `mouse_filter` | 尺寸策略 | 其他必设项 |
| :--- | :--- | :--- | :--- |
| `Layer` `Margin` `Center` `Row` `Column` `Grid` `Flow` `List` `Stage` | `IGNORE` | 由锚点或父容器决定 | 无 |
| `Backdrop` `Decor` `Effect` `Icon` `Label` `RichText` `Image` | `IGNORE` | `Image` 与 `Icon` 设 `expand_mode` 与 `stretch_mode` | 动态文本设截断或换行 |
| `Panel` `Section` `Card` | `STOP` 阻断穿透，可点击 `Card` 同为 `STOP` | 内容自适应或 `custom_minimum_size` | 底板使用主题 StyleBox |
| `Button` `Toggle` `Tab` `Slider` `Input` `Dropdown` | `STOP` | `custom_minimum_size` ≥ `44×44` | 设置 `focus_mode` 支持手柄导航 |
| `ScrollView` | `PASS` | 必须有确定高度或 `SIZE_EXPAND_FILL` | 关闭不需要的滚动轴 |
| `Overlay` `Dialog` 遮罩层 | `STOP` | FullRect | 阻断底层输入 |
| `Hud` 内区块 | 非交互区域 `IGNORE` | 角落锚定 | 禁止 FullRect 拦截游戏输入 |

文本规则：
- 单行动态文本：`text_overrun_behavior = OVERRUN_TRIM_ELLIPSIS`，`clip_text = true`。
- 段落文本：`autowrap_mode = AUTOWRAP_WORD_SMART`，父容器给定宽度。
- 字号与颜色只通过 `theme_type_variation` 引用字体 Token。

---

## 五、 组件标准节点模板

模板左侧为 Figma 图层树，节点名即 Godot 节点名；`#` 后为 Godot 节点类型与要点。

### 1. 文本按钮 `Button`

```text
Core/TextButton                      ComponentSet: State=Normal|Hover|Pressed|Disabled|Focused
└── TextButton                       # Button，内置 text，theme_type_variation=UiButton
```

- 单纯文字按钮使用 `Button` 内置文本，不额外挂 `Label`。
- 状态外观全部来自主题 StyleBox，脚本不切颜色。

### 2. 图文复合按钮 `Button`

```text
Lobby/MenuItemButton                 ComponentSet: State × Selected
└── MenuItemButton                   # BaseTextureButton
    └── ContentRow                   # HBoxContainer，IGNORE
        ├── FocusDecor               # TextureRect，选中笔刷，visible 随 Selected
        ├── %TitleLabel              # Label
        └── %HintBadge               # Core/CountBadge 实例
```

脚本契约：`apply(title: String, badge_count: int)`，信号沿用 `pressed`。

### 3. 图标按钮 `Button`

```text
Core/IconButton
└── IconButton                       # TextureButton，ignore_texture_size，stretch_mode=KEEP_ASPECT_CENTERED
    └── %DotBadge                    # Core/DotBadge 实例，右上角锚定
```

### 4. 开关与页签 `Toggle` `Tab`

```text
SettingsDialog
└── TabColumn                        # VBoxContainer
    ├── %GeneralTab                  # Button toggle_mode，共用 ButtonGroup
    ├── %AudioTab
    └── %DisplayTab
```

```text
Core/SwitchRow
└── SwitchRow                        # HBoxContainer
    ├── %TitleLabel                  # Label，SIZE_EXPAND_FILL
    └── %ValueToggle                 # CheckButton
```

### 5. 数值滑条行 `Slider`

```text
Settings/VolumeRow
└── VolumeRow                        # HBoxContainer，separation=space/12
    ├── %TitleLabel                  # Label，custom_minimum_size.x 固定，对齐成列
    ├── %ValueSlider                 # HSlider，SIZE_EXPAND_FILL
    └── %ValueLabel                  # Label，固定宽度，右对齐
```

### 6. 进度条 `Bar`

```text
Loading/ProgressBar
└── ProgressBar                      # TextureProgressBar
                                     # texture_under=Track，texture_progress=Fill，可选 nine_patch_stretch
```

Figma 中以 `TrackImage` 与 `FillImage` 两层表达，Godot 合并为单个 `TextureProgressBar`。

### 7. 输入框 `Input`

```text
Core/LabeledInput                    ComponentSet: State=Empty|Filled|Focused|Error
└── LabeledInput                     # VBoxContainer
    ├── %TitleLabel                  # Label，CaptionMeta
    ├── %ValueInput                  # LineEdit
    └── %ErrorLabel                  # Label，danger 色，默认隐藏
```

### 8. 卡片 `Card`

```text
Lobby/ChapterCard
└── ChapterCard                      # PanelContainer，StyleBox 提供内边距
    └── BodyColumn                   # VBoxContainer
        ├── %CoverImage              # TextureRect，expand_mode=IGNORE_SIZE，KEEP_ASPECT_COVERED
        ├── %TitleLabel              # Label，HeadingSection
        └── StarRow                  # HBoxContainer
            ├── %StarSlot01          # Core/StarSlot 实例
            ├── %StarSlot02
            └── %StarSlot03
```

脚本契约：`apply(data: ChapterCardData)`；可点击时发 `selected`。

### 9. 槽位 `Slot`

```text
Core/StarSlot                        ComponentSet: State=Empty|Filled|Locked
└── StarSlot                         # Control，custom_minimum_size 固定
    ├── FrameDecor                   # TextureRect
    └── %ContentIcon                 # TextureRect，Empty 时隐藏
```

脚本契约：`set_state(state: State)`。

### 10. 数据列表 `List`

```text
Notice/EntryScrollView
└── EntryScrollView                  # ScrollContainer，horizontal_scroll_mode=DISABLED
    └── %EntryList                   # VBoxContainer，Figma 内放 1 个 EntryCard 预览实例
```

- Godot 中 `%EntryList` 保持为空，脚本通过 `@export var entry_card_scene: PackedScene` 实例化。
- Figma 预览实例仅用于视觉校对，搭建时剔除。
- 条目数量较多时，复用已实例化节点并按需刷新，避免整表重建。

### 11. 角标 `Badge`

```text
Core/CountBadge
└── CountBadge                       # Control，custom_minimum_size=24×24
    ├── BubbleBackdrop               # Panel 或 TextureRect
    └── %CountLabel                  # Label，居中
```

脚本契约：`set_count(n: int)`，`n <= 0` 时隐藏，超过上限显示 `99+`。

### 12. 消息条 `Banner`

```text
Core/ErrorBanner
└── ErrorBanner                      # PanelContainer，底部或顶部锚定
    └── ContentRow                   # HBoxContainer
        ├── StatusIcon               # TextureRect
        ├── %MessageLabel            # Label，SIZE_EXPAND_FILL，autowrap
        └── %RetryButton             # Core/TextButton 实例
```

信号：`retry_requested`。

### 13. 区块 `Panel`

```text
Lobby/ProfilePanel
└── ProfilePanel                     # PanelContainer
    └── ContentRow                   # HBoxContainer
        ├── %AvatarImage             # TextureRect
        └── InfoColumn               # VBoxContainer
            ├── %PlayerNameLabel     # Label
            └── StarCountRow         # HBoxContainer
                ├── StarJarIcon      # Asset/ico_home_star_jar 实例
                └── %StarCountLabel  # Label
```

### 14. 子页面 `Section`

```text
Settings/AudioSection
└── AudioSection                     # Control，作为 Dialog Body 中的一页
    └── ContentScrollView            # ScrollContainer
        └── RowColumn                # VBoxContainer
            ├── %MasterVolumeRow     # Settings/VolumeRow 实例
            ├── %MusicVolumeRow
            └── %SfxVolumeRow
```

脚本契约：`setup(api)` 注入依赖，`apply_settings(data)` 刷新，信号 `settings_changed(data)`。

### 15. 表现层 `Effect` 与 `Decor`

```text
PaperEffect                          # ColorRect + ShaderMaterial(shd_shared_paper)，IGNORE
BotanicalDecor                       # TextureRect，IGNORE
```

- 大面积纯装饰合并为单张贴图，禁止把几十个碎片图层原样搬入场景树。
- 程序化效果优先 `Effect`，不导出整屏 PNG。

---

## 六、 Figma 建模禁则

| 禁则 | 正确做法 |
| :--- | :--- |
| 使用 `Group` | 一律使用 `Frame` |
| 裸 Text 或裸矩形充当按钮 | 使用 `Button` ComponentSet 实例，热区 ≥ `44×44` |
| 同构结构复制粘贴改名 | 建立 Component，使用 Instance |
| Auto Layout 中使用 Absolute position 子层 | Godot 容器子节点无法自由定位，改为外包 `Layer` 或拆出独立层 |
| 无意义单子 Frame 套娃 | 删除，或赋予边距与布局意义 |
| 文本与按钮使用 `Scale` 约束 | 使用 Left / Right / Center / Left&Right |
| 颜色字号间距写裸值 | 绑定 Variables 与 Text Styles |
