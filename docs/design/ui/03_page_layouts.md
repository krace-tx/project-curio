# 03 · 页面业务布局与拆解范式

> 规定各类页面的固定分层骨架、容器映射与八类业务页面的节点布局、锚定模式和文件拆分方式。锚点与拉伸规则详见 [04_anchors.md](04_anchors.md)。

---

## 一、 页面分层骨架

### 1. `Screen` 全屏页面

```text
XxxScreen                            # BaseScene，页面装配脚本
└── UI                               # 视图根，FullRect，挂 xxx_view.gd，负责刷新 ContentLayer 偏移
    ├── BackdropLayer                # Control FullRect，IGNORE：底色、大背景、纸张效果
    ├── StageLayer                   # Control FullRect，IGNORE：插画、视差、角色，可选
    ├── CoreLayer                    # Control 居中定尺 1920×1080，IGNORE：保持 Figma 构图的区块，可选
    ├── ContentLayer                 # Control FullRect + 安全区偏移，IGNORE：停靠与横贯元素
    └── OverlayLayer                 # Control FullRect，IGNORE：页内 Banner、Toast、引导
```

### 2. `Dialog` 模态弹窗

```text
XxxDialog                            # BaseDialog
├── DimBackdrop                      # ColorRect FullRect，STOP，半透明遮罩，点击可关闭
└── WindowCenter                     # CenterContainer FullRect，IGNORE
    └── WindowPanel                  # PanelContainer，宽度不超过核心区
        └── BodyColumn               # VBoxContainer
            ├── HeaderRow            # 标题与关闭按钮
            ├── ContentXxx           # 主体
            └── FooterRow            # 操作按钮，可选
```

### 3. `Overlay` 切场覆盖层

```text
XxxOverlay                           # BaseSceneLoadingOverlay，FullRect，STOP
├── BackdropLayer
├── ContentCenter                    # CenterContainer FullRect
└── OverlayLayer
```

### 4. `Hud` 游玩叠加层

```text
XxxHud                               # CanvasLayer，场景局部层 1 ~ 9，见 05_layers.md
└── UI                               # Control FullRect，IGNORE
    ├── ContentLayer                 # 安全区偏移，子节点按四角与边停靠
    └── OverlayLayer
```

### 5. 绘制顺序

- Figma 图层面板中**越靠上越在前景**；Godot 场景树中**越靠下越在前景**。
- 搭建时按 Figma 图层面板自下而上的顺序创建子节点，骨架层顺序固定为 `Backdrop ➔ Stage ➔ Core ➔ Content ➔ Overlay`，不需要的层直接省略。

---

## 二、 容器与尺寸映射

| Figma | Godot |
| :--- | :--- |
| Auto Layout Hug | `SIZE_SHRINK_BEGIN` / `SIZE_SHRINK_CENTER` / `SIZE_SHRINK_END` |
| Auto Layout Fill | `SIZE_EXPAND_FILL` |
| Auto Layout Fixed | `custom_minimum_size` |
| Fill 比例分栏 | `SIZE_EXPAND_FILL` + `size_flags_stretch_ratio` |
| Gap | `theme_override_constants/separation` |
| Padding | `MarginContainer` 常量或 `PanelContainer` StyleBox 内边距 |
| Clip content | `clip_contents = true` |

- 容器子节点由父容器接管位置，只能通过 `size_flags` 与 `custom_minimum_size` 控制。
- Figma Constraints 到 Godot 锚点的映射、增长方向与轴心见 [04_anchors.md](04_anchors.md) 第二、四节。

---

## 三、 场景包四层目录

```text
src/game/scenes/<scene>/
├── <scene>_scene.tscn / .gd         # 顶层 BaseScene 控制入口，通过 inject 接收最小服务依赖
├── controller/                      # 按需拆分的子控制器，继承 RefCounted
├── presentation/
│   ├── <scene>_view.gd              # 挂在 UI 节点，对控制层暴露 render_* 与意图信号
│   └── <unit>/
│       ├── <scene>_<unit>_<suffix>.tscn
│       └── <scene>_<unit>_<suffix>.gd
├── domain/                          # 按需：本场景纯状态与纯规则，0 Node / 0 I/O
└── runtime/                         # 按需：本场景局部播控与引擎适配驱动，随 _on_exit 销毁
```

---

## 四、 八类业务页面范式

节点注释中的 `Fill`、`Dock`、`Span`、`Center`、`Core` 为锚定意图。

### 1. 封面型 · Splash

**特征**：单一视觉焦点，居中主卡，跳过提示，失败重试。**锚定模式**：核心锁定。

```text
SplashScreen
└── UI
    ├── BackdropLayer
    │   └── PaperEffect              # Fill
    ├── ContentLayer
    │   ├── %CoverCard               # Center，Splash/CoverCard
    │   └── %SkipHintLabel           # Dock 底边中点
    └── OverlayLayer
        └── %ErrorBanner             # Dock 底边中点，Core/ErrorBanner，默认隐藏
```

| 拆分 | 文件 |
| :--- | :--- |
| 封面主卡 | `views/cover/splash_cover_card.tscn` |
| 闪烁装饰 | 主卡内 `Effect` 或 `Decor`，不单独成页 |

### 2. 进度型 · Loading

**特征**：过场阻断，阶段插画，进度与里程碑，失败重试。**锚定模式**：核心锁定。

```text
LoadingOverlay
├── BackdropLayer
│   └── PaperEffect                  # Fill
├── ContentCenter                    # Center
│   └── BodyColumn
│       ├── %StripCard               # Loading/StripCard，阶段插画
│       └── %ProgressPanel           # Loading/ProgressPanel
│           ├── %StageLabel
│           ├── %ProgressBar         # TextureProgressBar
│           └── %MilestoneRow        # Loading/MilestoneSlot × 固定数量
└── OverlayLayer
    └── %ErrorBanner                 # Dock 底边中点
```

| 拆分 | 文件 |
| :--- | :--- |
| 阶段插画卡 | `views/strip/loading_strip_card.tscn` |
| 进度区块 | `views/progress/loading_progress_panel.tscn` |
| 里程碑槽位 | `views/progress/loading_milestone_slot.tscn` |

### 3. 舞台操作型 · Login

**特征**：大面积插画舞台，角落操作区，舞台与交互分层。**锚定模式**：混合。

```text
LoginScreen
└── UI
    ├── BackdropLayer
    │   └── PaperEffect              # Fill
    ├── StageLayer
    │   └── %DeskStage               # Core，Login/DeskStage，居中定尺 1920×1080，插画可出血到扩展带
    ├── ContentLayer
    │   ├── %ActionPanel             # Dock 右下，Login/ActionPanel
    │   │   ├── UtilityRow
    │   │   │   ├── %NoticeButton
    │   │   │   ├── %SettingsButton
    │   │   │   └── %QuitButton
    │   │   └── %GuestLoginButton
    │   └── %VersionLabel            # Dock 左下
    └── OverlayLayer
        └── %ErrorBanner             # Dock 底边中点
```

- 插画元素在 `DeskStage` 内部按 Figma 坐标摆放，宽屏下构图不变，两侧露出出血部分。
- 交互元素全部进入 `ContentLayer`，宽屏下贴合安全区。

| 拆分 | 文件 |
| :--- | :--- |
| 桌面舞台 | `views/desk/login_desk_stage.tscn` |
| 操作区 | `views/action/login_action_panel.tscn` |

### 4. 枢纽型 · Lobby

**特征**：左右分区构图，导航菜单，内容卡与收藏区，工具栏。**锚定模式**：混合。

```text
LobbyScreen
└── UI
    ├── BackdropLayer
    │   ├── PaperEffect              # Fill
    │   ├── RightRealmBackdrop       # Fill，KEEP_ASPECT_COVERED
    │   └── BotanicalDecor           # Dock 左下
    ├── CoreLayer
    │   └── RealmRow                 # Core，HBoxContainer 铺满核心区
    │       ├── LeftRealmColumn      # SIZE_EXPAND_FILL
    │       │   ├── %ProfilePanel    # Lobby/ProfilePanel
    │       │   ├── WordmarkImage
    │       │   └── %MainMenuColumn  # Lobby/MainMenuColumn
    │       └── RightRealmColumn     # SIZE_EXPAND_FILL
    │           ├── %ChapterPanel    # Lobby/ChapterPanel：翻页按钮 + ChapterCard
    │           └── %CuriosPanel     # Lobby/CuriosPanel：CurioList
    ├── ContentLayer
    │   ├── ToolbarRow               # Dock 右上
    │   │   ├── %NoticeButton
    │   │   └── %CompassButton
    │   └── %VersionLabel            # Dock 左下
    └── OverlayLayer
```

- 左右分区构图属于 Core，宽屏下两区块不被拉开；工具栏与版本号属于 Dock，跟随屏幕边缘。
- 每个功能区块为独立 `Panel` 预制体，页面根只负责排布。
- 左右分区用 `Row` + 两个 `SIZE_EXPAND_FILL` 的 `Column`，禁止用绝对坐标对半切。

| 拆分 | 文件 |
| :--- | :--- |
| 档案区 | `views/profile/lobby_profile_panel.tscn` |
| 主菜单 | `views/menu/lobby_main_menu_column.tscn` + `lobby_menu_item_button.tscn` |
| 章节区 | `views/chapter/lobby_chapter_panel.tscn` + `lobby_chapter_card.tscn` |
| 奇物区 | `views/curio/lobby_curios_panel.tscn` + `lobby_curio_slot.tscn` |

### 5. 分页设置型 · Settings

**特征**：模态窗口，左侧页签，右侧分页内容，底部确认操作。**锚定模式**：核心锁定。

```text
SettingsDialog
├── DimBackdrop                      # Fill
└── WindowCenter                     # Center
    └── WindowPanel
        └── BodyColumn
            ├── HeaderRow
            │   ├── %TitleLabel
            │   ├── Spacer
            │   └── %CloseButton
            ├── ContentRow           # SIZE_EXPAND_FILL
            │   ├── TabColumn
            │   │   ├── %GeneralTab
            │   │   ├── %AudioTab
            │   │   └── %DisplayTab
            │   └── %SectionLayer    # Control，同一时刻只显示一个 Section
            │       ├── %GeneralSection
            │       ├── %AudioSection
            │       └── %DisplaySection
            └── %ConfirmRow          # Settings/ConfirmRow
```

| 拆分 | 文件 |
| :--- | :--- |
| 每个分页 | `sections/<name>/settings_<name>_section.tscn` |
| 通用行 | `views/row/settings_volume_row.tscn`、`settings_keybind_row.tscn` |
| 确认行 | `views/confirm/settings_confirm_row.tscn` |

- 分页内容超过一屏时放入 `Section` 自身的 `ScrollView`，不滚动整个窗口。
- 未打开的 `Section` 可延迟实例化以降低弹窗首开耗时。

### 6. 列表详情型 · Notice

**特征**：模态窗口，左列表右详情，条目数量由数据驱动。**锚定模式**：核心锁定。

```text
NoticeDialog
├── DimBackdrop                      # Fill
└── WindowCenter                     # Center
    └── WindowPanel
        └── BodyColumn
            ├── HeaderRow
            └── ContentRow
                ├── EntryScrollView  # 固定宽度
                │   └── %EntryList   # 运行时实例化 Notice/EntryCard
                └── DetailScrollView # SIZE_EXPAND_FILL
                    └── DetailColumn
                        ├── %TitleLabel
                        ├── %DateLabel
                        └── %BodyRichText
```

| 拆分 | 文件 |
| :--- | :--- |
| 列表条目 | `views/entry/notice_entry_card.tscn` |
| 详情区 | 内联于弹窗，超过 15 节点时拆为 `notice_detail_panel.tscn` |

### 7. 轻量反馈型 · Confirm 与 Toast

```text
ConfirmDialog                        # Core 控件，BaseDialog
├── DimBackdrop                      # Fill
└── WindowCenter                     # Center
    └── WindowPanel
        └── BodyColumn
            ├── %TitleLabel
            ├── %MessageRichText
            └── ActionRow
                ├── Spacer
                ├── %CancelButton
                └── %ConfirmButton
```

```text
MessageToast                         # Core 控件，挂入当前页面 OverlayLayer，Dock 顶边中点
└── ContentRow
    ├── StatusIcon
    └── %MessageLabel
```

- 二者按通用性放置于 `src/game/ui/` 或 `src/game/widgets/`，业务场景只传文案与回调。
- `OverlayLayer` 不带安全区偏移，Toast 自身需按安全区设置顶部偏移。

### 8. 游玩叠加型 · Hud

**特征**：不遮挡游戏画面，四角停靠，非交互区域不拦截输入。**锚定模式**：边缘跟随。

```text
BattleHud
└── UI                               # IGNORE
    ├── ContentLayer
    │   ├── %StatusPanel             # Dock 左上：头像、血条 Bar、状态图标
    │   ├── %PauseButton             # Dock 右上
    │   └── %SkillRow                # Dock 底边中点：SkillSlot × 固定数量
    └── OverlayLayer
        └── %HintBanner              # Dock 顶边中点
```

- 只有按钮与可交互槽位使用 `STOP`，其余全部 `IGNORE`。
- 高频刷新数值使用信号驱动或节流，禁止在 `_process` 中逐帧重设文本。

---

## 五、 页面验收清单

| 维度 | 检查项 |
| :--- | :--- |
| 命名 | 全部节点通过 `01_naming.md` 校验正则，`%` 仅用于脚本访问节点 |
| 骨架 | 骨架层顺序为 `Backdrop ➔ Stage ➔ Core ➔ Content ➔ Overlay` |
| 拆分 | 同构结构 ≥ 2 次已组件化，单 `.tscn` 本地节点 ≤ 40 |
| 锚定 | 每个顶层节点有且只有一种锚定意图，增长方向背离锚定边 |
| 布局 | 只有 `CoreLayer` 与 `Stage` 内允许 Figma 坐标，其余层无手填坐标 |
| 输入 | 装饰与容器为 `IGNORE`，交互热区 ≥ `44×44`，支持焦点导航 |
| 文本 | 动态文本均有截断或换行策略，字体来自 Type Variation |
| 适配 | 通过 `04_anchors.md` 第八节验收矩阵 |
| 对齐 | Figma 画面区快照与 Godot 渲染截图逐区块比对一致 |
