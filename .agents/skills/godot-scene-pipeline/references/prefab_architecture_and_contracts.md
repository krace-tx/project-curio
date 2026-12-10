# 声明式预制体分层与脚本解耦契约

## 1. 根入口 + `presentation/` 预制体就近配对铁律

路由级全屏场景位于 `src/game/scenes/<scene>/`（实时游玩舞台位于 `src/game/gameplay/<mode>/stage/`），跨场景复用业务组件位于 `src/game/widgets/`，场景专属子预制体与表现脚本按语义单元子目录成对内聚在 `presentation/` 下，禁止仿照 Unity 额外拆分平行的 `prefabs/` 或 `scenes/` 镜像目录：

```text
src/game/scenes/<scene>/
├── <scene>_scene.tscn                        # 路由级唯一顶层入口场景（根节点继承 BaseScene）
├── <scene>_scene.gd                          # 控制层根脚本（≤ 140 有效行：通过 inject 接收服务并协调各层）
├── controller/                               # [按需] 复杂交互拆出的 RefCounted 子控制器
├── presentation/
│   ├── <scene>_view.gd                       # 根视图协调器（挂载于 $UI，向控制层暴露 render_* API 与交互信号）
│   ├── <panel_domain>/                       # 区域级复合面板单元（≤ 30 本地节点，.tscn 与 .gd 同目录成对）
│   │   ├── <scene>_<panel>_panel.tscn
│   │   └── <scene>_<panel>_panel.gd
│   └── <atom_domain>/                        # 叶级原子组件单元（≤ 15 本地节点）
│       ├── <scene>_<atom>_card.tscn
│       └── <scene>_<atom>_card.gd
├── domain/                                   # [按需] 本场景纯状态与纯规则（0 Node / 0 App / 0 I/O）
└── runtime/                                  # [按需] 本场景局部播控与引擎适配器（非可视，随 _on_exit 销毁）
```

- **跨模块原语升级**：若某纯视觉组件零游戏业务耦合，上提至宿主级 `src/game/ui/`；跨多个局外页面复用的业务组件归入 `src/game/widgets/`；跨玩法共享的局内基座组件上提至 `src/game/gameplay/core/`。
- **路由与组件路径规范**：路由级 `BaseScene` / `BaseDialog` 与同名 `.gd` 同目录配对，通过 `Addressables.resolve_path` 或模块 `api/` 的 `SCENE_PATH` 路由；可复用 `.tscn` 组件在自身脚本声明 `const SCENE_PATH: String` 常量管理。

---

## 2. 三层节点预算与何时必须拆分组件

| 层级 | 本地节点预算 | 职责定义 | 强制拆分红线 |
| :--- | :---: | :--- | :--- |
| **Atom / Molecule（叶组件）** | `3 ~ 15` | 槽位卡、货币胶囊、属性词条、血条、交互道具 | 内部不含业务逻辑，输入纯展示 DTO/标量，输出语义化 `signal` |
| **Organism（区域面板）** | `10 ~ 30` | 顶栏、装备栏、背包网格面板、技能选择栏、关卡区块 | 同构子节点重复 **≥ 2 次**时，严禁复制粘贴子树，必须抽离叶组件 `.tscn` |
| **Stage（顶层舞台/弹窗）** | `8 ~ 25` | `BaseScene` 全屏舞台、`BaseDialog` 模态弹窗 | 本地节点数 **> 40** 时由 `audit_scene.gd` 告警拦截 |

---

## 3. 声明式 `.tscn` vs. 运行时 `.gd` 的绝对边界

### 必须写在 `.tscn` 中的内容（编辑器零运行可见）
1. **全部静态容器骨架**：`MarginContainer`、`VBoxContainer`、`HBoxContainer`、`GridContainer`、`PanelContainer`、`CanvasLayer`、`WorldEnvironment`、灯光与相机。
2. **默认占位态**：标题文本、按钮文案、图标默认尺寸（`custom_minimum_size`）、固定槽位数量的子预制体实例（例如固定 3 格装备栏或固定 16 格快捷背包，直接在 `.tscn` 中实例化好子槽位，打开编辑器即可直观看到完整矩阵）。
3. **样式与布局标志**：锚点预设、`size_flags`、边距与基础 `StyleBox`。

### 允许写在 `.gd` 中的内容（动态数据绑定与交互状态）
1. **唯一名引用绑定**：
   ```gdscript
   @onready var _title_label: Label = %TitleLabel
   @onready var _equip_panel: InventoryEquipPanel = %EquipPanel
   ```
2. **动态变长列表的预制体实例化**：当列表项数量由运行时存档/配置动态决定时，通过 `@export var item_card_scene: PackedScene` 在脚本中调用 `item_card_scene.instantiate()`（**实例化的是声明式 `.tscn` 预制体，而非手写 `PanelContainer.new()` 拼装十几个子节点！**）。
3. **状态态视觉切换**：根据选中/悬停/禁用/品质色动态切换 `modulate`、边框高亮或播放 `Tween` 微动效。
4. **自定义画布绘制**：网格底板线、技能范围指示扇形、曲线连线等纯几何图形，封装在专职小控件的 `_draw()` 中。

---

## 4. 父子组件通信铁律（下行调方法，上行发 `signal`）

- **严禁向上穿透**：子组件 `.gd` 内严禁出现 `get_parent()`、`owner.xxx()` 或跨级查找兄弟节点。
- **下行更新**：父面板调用子组件显式强类型公开方法（如 `slot_card.apply_item(view_data)`）。
- **上行通知**：子组件仅定义过去分词 `signal`（如 `signal slot_clicked(slot_idx: int, button: int)`），由父面板在 `_ready()`（或 `.tscn` 持久化连接）中统一监听并逐级收敛至模块根调度层（`<feature>_scene.gd` / `<feature>_dialog.gd`）。
