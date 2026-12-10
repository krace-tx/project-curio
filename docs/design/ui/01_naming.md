# 01 · 命名规范

> 一套名称贯穿 Figma 图层、Godot 节点、GDScript 字段、`.tscn` 文件与 `class_name`。

---

## 一、 字符铁律

1. **ASCII PascalCase**：Figma 中 Root 及以下图层与全部 Godot 节点名只允许 `A-Z a-z 0-9`，禁止中文、空格、`·`、连字符与全角符号。
2. **缩略词按单词处理**：`Hud`、`Id`、`Url`、`Fx`、`Npc`，禁止 `HUD`、`NPCName`。
3. **不复述父级**：`ProfilePanel` 内写 `PlayerNameLabel`，不写 `ProfilePlayerNameLabel`。单名 ≤ 32 字符。
4. **序号后置且禁编流程号**：Page、Section 与页面根禁止添加 `00`、`01A` 等流程前置编号；仅固定数量同构兄弟允许在后缀后追加两位序号 `StarSlot01`，运行时数量由数据决定的项改用 `*List` 容器。
5. **保留名**：`UI` 为场景内视图根的固定名称，沿用编码规范，不受缩略词规则约束。
6. **中文白名单**：仅 Figma Page 与 Section 标题允许中文，Section 固定为 `{Module} · 画面`、`{Module} · 组件` 与 `规范 · 色板字体`。

---

## 二、 节点名文法

```text
NodeName  := [Binding] Subject Suffix [Index]
Binding   := "%"            脚本需要读写、监听或替换的节点
Ignore    := "_" 任意       设计辅助层，导出与搭建时整层跳过
Subject   := PascalWord+    业务语义，不含角色词
Suffix    := 第三节闭集词表中的一个
Index     := 两位数字
```

| 正例 | 反例 | 问题 |
| :--- | :--- | :--- |
| `%ContinueButton` | `Menu_01_Continue` | 下划线编号，无角色后缀 |
| `%StarCountLabel` | `StarCount` | 缺少后缀，无法判定节点类型 |
| `StarJarIcon` | `ico_home_star_jar` | 资产 ID 充当节点名 |
| `%NoticeButton` | `Btn_公告` | 缩写与中文 |
| `ToolbarRow` | `Section_TopToolbar` | 前缀风格且后缀非闭集 |
| `_SafeAreaGuide` | `安全区参考线` | 辅助层未加 `_` 且含中文 |

### 1. 绑定规则

- 带 `%` 的节点在所属 `.tscn` 内必须唯一，Godot 设置 `unique_name_in_owner = true`。
- 只给脚本真正需要访问的节点加 `%`，纯结构容器与装饰层不加。
- `Decor`、`Effect`、`Backdrop`、`Spacer`、`Layer`、`Margin`、`Center` 禁止加 `%`；运行时需要换图的背景改用 `Image` 后缀。
- 预制体实例在父场景中按角色命名，如 `%ContinueButton` 实例自 `lobby_menu_item_button.tscn`。

### 2. 场景根与状态快照

```text
RootName := Subject RootSuffix [" [" StateName "]"]
```

`LobbyScreen [Continue]`、`SettingsDialog [AudioTab]`、`LoadingOverlay [Retry]`。方括号只用于 Figma 画面区区分快照，Godot 根节点名取 `LobbyScreen`。

---

## 三、 闭集后缀词表

后缀表达 UI 角色，词表之外的后缀一律视为违规。

### 1. 页面根

| 后缀 | 语义 | Godot 根类型 |
| :--- | :--- | :--- |
| `Screen` | 全屏路由界面 | `BaseScene` |
| `Dialog` | 模态弹窗 | `BaseDialog` |
| `Overlay` | 切场或全屏阻断覆盖层 | `BaseSceneLoadingOverlay` / `Control` |
| `Hud` | 游玩叠加界面 | `CanvasLayer` 下的 `Control` |
| `Popup` | 非模态浮层、气泡、下拉面板 | `PopupPanel` / `Control` |
| `Toast` | 瞬时提示 | `PanelContainer` |

### 2. 结构容器

| 后缀 | 语义 | Godot 节点 | Figma 建模 |
| :--- | :--- | :--- | :--- |
| `Layer` | 绝对定位绘制层 | `Control` FullRect | Frame 无 Auto Layout |
| `Margin` | 内边距或安全区 | `MarginContainer` | Frame + Padding 无填充 |
| `Center` | 居中容器 | `CenterContainer` | Frame，子层 Center 约束 |
| `Panel` | 有底板的功能区块 | `PanelContainer` | Frame + Fill + Padding |
| `Section` | 自带数据绑定的子页面 | `Control` / `PanelContainer` 子场景 | Frame，通常为分页内容 |
| `Card` | 有边界的复用单元 | `PanelContainer` 子场景 | Component |
| `Row` | 水平排布 | `HBoxContainer` | Auto Layout Horizontal |
| `Column` | 垂直排布 | `VBoxContainer` | Auto Layout Vertical |
| `Grid` | 固定列数网格 | `GridContainer` | Auto Layout Wrap，列数固定 |
| `Flow` | 自动换行流式排布 | `HFlowContainer` | Auto Layout Wrap |
| `ScrollView` | 滚动视口 | `ScrollContainer` | Frame + Clip content |
| `List` | 数据驱动的重复项容器 | `VBoxContainer` / `GridContainer` | 内含 1 个预览实例 |
| `Slot` | 固定数量占位格 | 子场景实例 | Component 实例 |
| `Stage` | 自由布局插画或视差区 | `Control` / `SubViewportContainer` | Frame 无 Auto Layout |
| `Spacer` | 弹性留白 | `Control` `SIZE_EXPAND_FILL` | 空 Frame，Fill |

### 3. 交互控件

| 后缀 | 语义 | Godot 节点 |
| :--- | :--- | :--- |
| `Button` | 点击触发 | `Button` / `TextureButton` / `BaseTextureButton` |
| `Toggle` | 开关 | `CheckButton` |
| `Tab` | 页签 | `Button` `toggle_mode` + `ButtonGroup` |
| `Slider` | 连续数值输入 | `HSlider` / `VSlider` |
| `Input` | 文本输入 | `LineEdit` / `TextEdit` |
| `Dropdown` | 选项下拉 | `OptionButton` |

### 4. 展示叶节点

| 后缀 | 语义 | Godot 节点 |
| :--- | :--- | :--- |
| `Label` | 单样式文本 | `Label` |
| `RichText` | 混排文本 | `RichTextLabel` |
| `Image` | 内容图，可运行时替换 | `TextureRect` |
| `Icon` | 语义小图标 | `TextureRect` |
| `Backdrop` | 铺底背景 | `TextureRect` / `NinePatchRect` |
| `Bar` | 数值进度或血量条 | `TextureProgressBar` / `ProgressBar` |
| `Badge` | 角标、红点、计数 | `Control` 子场景 |
| `Banner` | 行内消息条 | `PanelContainer` 子场景 |
| `Effect` | 着色器或材质表现层 | `ColorRect` + `ShaderMaterial` |
| `Decor` | 纯装饰，不响应不绑定 | `TextureRect` |

### 5. 非可视辅助节点

| 后缀 | Godot 节点 |
| :--- | :--- |
| `Canvas` | 场景内自建 `CanvasLayer`，层值规则见 [05_layers.md](05_layers.md) |
| `Animator` | `AnimationPlayer` / `AnimationTree` |
| `Timer` | `Timer` |
| `AudioPlayer` | `AudioStreamPlayer` |
| `VideoPlayer` | `VideoStreamPlayer` |

### 6. 校验正则

```regex
^(?:_.*|UI|%?(?:[A-Z][a-z0-9]+)+?(?:Screen|Dialog|Overlay|Hud|Popup|Toast|Layer|Margin|Center|Panel|Section|Card|Row|Column|Grid|Flow|ScrollView|List|Slot|Stage|Spacer|Button|Toggle|Tab|Slider|Input|Dropdown|Label|RichText|Image|Icon|Backdrop|Bar|Badge|Banner|Effect|Decor|Canvas|Animator|Timer|AudioPlayer|VideoPlayer)(?:\d{2})?)$
```

---

## 四、 组件与变体命名

```text
ComponentName := Namespace "/" Subject Suffix
Namespace     := Core | {ModulePascal} | Asset
```

| 命名空间 | 含义 | Godot 落点 |
| :--- | :--- | :--- |
| `Core/` | 跨模块零业务通用控件或复用业务组件 | `src/game/ui/` 或 `src/game/widgets/<kind>/` |
| `{ModulePascal}/` | 页面私有组件，等于场景子目录名 PascalCase | `src/game/scenes/<scene>/presentation/<unit>/` |
| `Asset/` | 切图与材质母组件，名称为资产文件 ID | `src/assets/<domain>/<media>/` |

- Figma 命名空间必须与 Godot 模块目录一致：大厅模块目录为 `lobby`，Figma 使用 `Lobby/`，不使用 `Home/`。
- 变体属性与取值均为 PascalCase，并映射到 Godot 状态：

| Figma 变体 | Godot 落地 |
| :--- | :--- |
| `State=Normal / Hover / Pressed / Disabled / Focused` | 按钮主题 `normal / hover / pressed / disabled / focus` StyleBox 或纹理 |
| `Selected=True / False` | `toggle_mode` + `button_pressed` |
| `State=Empty / Filled / Locked` | 组件脚本 `enum State` + `apply_state()` |
| `Size=Small / Medium / Large` | Theme Type Variation 或独立预制体 |

---

## 五、 资产命名

- 资产文件沿用 `<prefix>_<module>_<subject>`：`spr_` 插画精灵、`tex_` 大图纹理、`ui_` 界面切图、`ico_` 图标、`mat_` 材质、`shd_` 着色器。
- Figma 组件区为每个资产建立母组件 `Asset/ico_home_star_jar`，画面区使用其实例并按节点语义重命名为 `StarJarIcon`。
- 九宫格与着色器参数写在母组件描述字段：`@slice=16,16,16,16`、`@shader=shd_shared_paper`。

---

## 六、 名称机械派生

| 下游标识 | 派生规则 | `%ContinueButton` | `Lobby/MenuItemButton` |
| :--- | :--- | :--- | :--- |
| Godot 节点名 | 去 `%` | `ContinueButton` | — |
| 唯一名寻址 | 保留 `%` | `%ContinueButton` | — |
| GDScript 字段 | `_` + snake_case | `_continue_button` | — |
| 场景与脚本文件 | 模块前缀 + snake_case | — | `lobby_menu_item_button.tscn` / `.gd` |
| `class_name` | 模块前缀 + PascalCase | — | `LobbyMenuItemButton` |
| 所在目录 | `presentation/<subject 首词 snake>/` | — | `presentation/menu_item/` |

```gdscript
@onready var _continue_button: LobbyMenuItemButton = %ContinueButton
@onready var _star_count_label: Label = %StarCountLabel
```

---

## 七、 Design Token 命名

Token 使用全小写斜杠路径，与 PascalCase 节点名形成视觉区隔。

| 类型 | Figma 载体 | 命名示例 | Godot 落地 |
| :--- | :--- | :--- | :--- |
| 颜色 | Variables | `color/surface/paper`、`color/ink/primary`、`color/accent/gold`、`color/state/danger` | 主题颜色项与 `StyleBoxFlat` 颜色 |
| 字体 | Text Styles | `Display/Title`、`Heading/Section`、`Ui/Button`、`Body/Default`、`Caption/Meta` | Theme Type Variation `DisplayTitle`、`HeadingSection`、`UiButton`、`BodyDefault`、`CaptionMeta` |
| 间距 | Variables | `space/4` … `space/48` | `separation` 与 Margin 常量 |
| 圆角 | Variables | `radius/sm`、`radius/md`、`radius/lg`、`radius/pill` | `StyleBoxFlat.corner_radius_*` |

- 字体 Token 对应 Godot Theme Type Variation，`Label` 通过 `theme_type_variation` 引用，禁止逐节点覆写字号与颜色。
- 共享主题资源放置于 `src/assets/common/themes/`，模块专属变体放置于 `src/assets/<domain>/themes/`。

---

## 八、 现存场景迁移对照

| 现有名称 | 问题 | 建议名称 |
| :--- | :--- | :--- |
| `lobby_profile_hud.tscn` | `Hud` 为页面根后缀 | `lobby_profile_panel.tscn` |
| `lobby_chapter_postcard.tscn` | `Postcard` 非闭集后缀 | `lobby_chapter_card.tscn` |
| `lobby_curio_tray.tscn` | `Tray` 非闭集后缀 | `lobby_curio_panel.tscn` |
| `lobby_stepped_menu.tscn` | `Menu` 非闭集后缀 | `lobby_main_menu_column.tscn` |
| `login_desk_board.tscn` | `Board` 非闭集后缀 | 并入 `login_desk_stage.tscn` |
| `login_action_dock.tscn` | `Dock` 非闭集后缀 | `login_action_panel.tscn` |
| `login_error_bar.tscn` | `Bar` 专指数值条 | `login_error_banner.tscn` |
| `settings_confirm_bar.tscn` | `Bar` 专指数值条 | `settings_confirm_row.tscn` |
