# Skill Wiki · 分阶段工程组织、集合隔离与场景图架构规范 (`workspace_and_hierarchy_spec`)

> 📖 **定位**：终结「把百万面雕刻、烘焙笼、贴图与骨骼全塞进一个巨型 `.blend`」以及「扁平对象汤 / 蒙皮挂在 Empty 下触发 glTF 报警」两大工程反模式，建立从 **外部素材平台分阶段 DCC 工程** 到 **Blender 集合与父子树** 再到 **Godot 4 `Node3D / Skeleton3D`** 的工业级映射标准。

---

## 一、 分阶段磁盘工程管理与 `Link / Override` 协同

### 1. 标准目录拓扑，对齐 `R14` 源产分离契约

正式业务资产的 Blender 源工程由独立素材管理平台工作区托管，严禁 `.blend` / `.py` / `.spp` 混入 `src/` 运行时 `assets/`：

```text
<asset_platform_workspace>/models/<domain>/<subject>/
├── 00_refs/                                 # 正交三视图、材质参考板、asset_manifest.json
├── 01_highpoly/                             # 高模雕刻、MPFB2 素体基底与非破坏性硬表面
├── 02_lowpoly_uv/                           # 重拓扑低模、UV 拆分与高低模命名配对
├── 03_bake_work/                            # 高低模烘焙笼体与分层绘制工程
├── 04_textures/                             # 外置烘焙与绘制贴图，一律使用 // 相对路径引用
│   ├── tex_<domain>_<subject>_albedo.png    # sRGB
│   ├── tex_<domain>_<subject>_normalmap.png # Non-Color OpenGL +Y
│   └── tex_<domain>_<subject>_orm.png       # Non-Color R=AO, G=Roughness, B=Metallic
├── 05_rig/                                  # 最终材质挂载、骨骼蒙皮与 NLA 动作主干
├── scripts/                                 # 可确定性重跑的参数化构建与烘焙脚本
├── renders/                                 # 摄影棚三合一 LookDev 预览卡与 verify_report.json
└── _archive/                                # 历史里程碑归档

# ──► 唯一导出至 Godot 运行时的只读产物：
src/assets/<bundle>/models/<mdl|skm>_<bundle>_<subject>.glb
src/assets/<bundle>/textures/tex_<bundle>_<subject>_*.png
```

> **轻量单资产/测试原型模式**：对于纯参数化中低模道具或 `src/test/<domain>/` 下的测试原型，允许省略 `01~03` 中间子目录，在 `<asset_platform_workspace>/models/<domain>/<subject>/` 或 `src/test/<domain>/blender/` 直接维护 `build_<stem>.py` + `<stem>.blend` + `04_textures/` + `renders/`。

### 2. 版本与外部链接铁律
1. **主干无版本号命名**：当前生效的工序文件保持固定主干名（如 `skm_enemy_rusher.blend`，严禁带 `final`、`new`、`v2` 等 `R14` 禁用词）。需要留存历史快照时拷贝至 `_archive/`，保证下游 `File -> Link` 永不断链。
2. **多镜头动画解耦**：若同一角色需在多个独立场景中制作过场动画，在动画工程中通过 `File -> Link` 链接 `05_rig/<stem>.blend` 的 `01_Export_Hierarchy` 集合，并执行 `Object -> Library Override -> Make` 仅覆盖骨架姿态；当上游修模或更新贴图时，所有动画工程自动热更新。
3. **相对路径纪律**：外置贴图统一通过 `//../04_textures/...` 相对路径挂载（`bpy.ops.file.make_paths_relative()`），日常迭代**严禁长期将贴图 `Pack` 封死在 `.blend` 内部**，以便外部更新贴图后一键重载。

---

## 二、 Blender 内部双维结构（Collections × Scene Graph）

一个合规的 `.blend` 必须同时具备 **「横向隔离职责的集合树（Collections）」** 与 **「纵向表达变换关系的父子场景树（Parent-Child Scene Graph）」**。

### 维度 1：Outliner 三层隔离集合树（导出防污染屏障）

严禁将对象散落在默认 `Scene Collection` 根下。统一使用 `bpy.data.collections` 构建三层隔离容器：

```text
Scene Collection
└── COL_Asset_<Subject>                     # [资产总包集合]
    ├── 01_Export_Hierarchy                 # [导出层] ✅ 唯一参与导出 .glb 与出库体检的集合
    │   ├── COL_Export_Rig                  # 骨架 (ARM_*) 与骨骼刚性挂点 (SOCKET_*)
    │   ├── COL_Export_Anatomy              # 角色解剖层蒙皮网格 (Head / Body / Hair)
    │   └── COL_Export_Outfit               # 角色服饰装备层蒙皮网格或静态道具网格
    ├── 02_Work_Helpers                     # [辅助层] 🚫 hide_viewport=True, hide_render=True，严禁导出
    │   ├── COL_HighPoly_Sources            # 百万面雕刻/生成高模 (*_high / HIGH_*)
    │   ├── COL_Bake_Cages                  # 烘焙膨胀笼体 (*_cage / CAGE_*) 与法线传递代理球 (PROXY_*)
    │   ├── COL_Boolean_Cutters             # 布尔切割器 (CUT_*, display_type='WIRE')
    │   └── COL_Rig_Widgets                 # Rigify 控制器造型网格 (WGT_*) 与 Geometry Nodes 原型 (PROTO_*)
    └── 03_Studio_LookDev                   # [摄影棚层] 🚫 仅用于离线 LookDev 渲染，严禁导出
        └── Studio_Key / Fill / Rim / Cam   # 标准三点光源、测光球与检视相机
```

### 维度 2：Object 父子场景图契约（按资产类型严格区分）

> [!IMPORTANT]
> **glTF 2.0 & Godot 4 蒙皮父子硬性铁律**：
> 在 glTF 2.0 规范与 Godot 4 `Skeleton3D` 导入器中，**凡挂载了 `Armature` 修改器的蒙皮网格（`MSH_*`），其直接父节点（`obj.parent`）必须是该 `Armature` 对象（`ARM_*`）本身**！
> **严禁**在 `ARM_*` 与蒙皮 `MSH_*` 之间插入 `EMPTY` 分组节点（否则 Blender 导出会抛 `WARNING: Armature must be the parent of skinned mesh`，且破坏 Godot `Skeleton3D` 直属子节点契约）。角色部件的分组折叠统一通过上方 `01_Export_Hierarchy` 下的子集合实现！

#### 1. 带骨骼角色场景图（`skm_*` —— 蒙皮直挂 `Armature` + 刚性走 `SOCKET_*`）
```text
ROOT_Char_<Name>                            # [L0 资产总根] Empty (0, 0, 0), Facing -Y
└── ARM_Char_<Name>                         # [L1 骨架根] Armature ──► 导出为 Godot Skeleton3D
    ├── MSH_<Name>_Head                     # [L2 蒙皮网格] 直挂 ARM_*；独立承载面部表情 Shape Keys
    ├── MSH_<Name>_Eyes                     # [L2 蒙皮网格] 直挂 ARM_*；眼球与高光片
    ├── MSH_<Name>_Body                     # [L2 蒙皮网格] 直挂 ARM_*；裸露皮肤（含 Mask 修改器剔除被遮挡躯干）
    ├── MSH_<Name>_Hair                     # [L2 蒙皮网格] 直挂 ARM_*；主发团与发片
    ├── MSH_<Name>_Outfit_Top               # [L2 蒙皮网格] 直挂 ARM_*；上装/外套（支持运行期显隐换装）
    ├── MSH_<Name>_Outfit_Bottom            # [L2 蒙皮网格] 直挂 ARM_*；下装/鞋靴
    └── [L2 骨骼刚性插槽 —— parent_type='BONE'] ──► 导出为 Godot BoneAttachment3D
        ├── SOCKET_Head_Acc                 # [L2 插槽] 绑定至 Head 骨骼
        │   └── MSH_<Name>_Acc_Head         # [L3 刚性附件] 头饰/护目镜/眼镜（无软蒙皮权重，零拉扯畸变）
        └── SOCKET_Hand_R                   # [L2 插槽] 绑定至 Hand_R 骨骼
            └── MSH_Prop_Weapon             # [L3 手持道具] 武器/工具（Godot 运行期可动态替换子节点）
```

#### 2. 静态与可动关节道具场景图（`mdl_*` —— 3 层动静分离与 `PIVOT_*` 枢轴）
对于无需软蒙皮的机械/家具/交互道具，使用局部原点位于物理转轴中心的 `PIVOT_*` 空节点驱动旋转/开合：
```text
ROOT_Prop_<Name>                            # [L0 道具总根] Empty, 底部中心 (0, 0, 0), Facing -Y
├── GRP_<Name>_StaticBase                   # [L1 静态基座组] Empty
│   └── MSH_<Name>_Frame                    # [L2 网格] 静态主体网格
├── PIVOT_<Name>_LidHinge                   # [L1 活动枢轴] Empty, 原点精确定位于合页/转轴物理中心
│   └── MSH_<Name>_Lid                      # [L2 网格] 随枢轴开合/旋转的活动部件
└── SOCKET_<Name>_MountTop                  # [L1 表面插槽] Empty, 供游戏内动态吸附放置子物品
```

#### 3. 模块化场地与建筑场景图（`mdl_*` —— 4 层功能分区与实例簇）
```text
ROOT_Venue_<Name>                           # [L0 场地总根] Empty (0, 0, 0)
├── GRP_01_Architecture_Shell               # [L1 建筑壳体层] 地面分区、墙柱结构、屋顶/幕墙
├── GRP_02_Functional_Zones                 # [L1 功能分区层]
│   └── ZONE_<AreaName>                     # [L2 空间分区]
│       └── CLUSTER_<Group_01>              # [L3 组合资产簇] 共享 Mesh Data 实例化已验收道具
└── GRP_03_Gameplay_Markers                 # [L1 逻辑锚点层] MARKER_Spawn_* / MARKER_Interact_*
```

---

## 三、 强制语义命名词法契约 (Naming Taxonomy)

所有集合与对象严禁残留 `Cube`、`Cylinder.001`、`Material.002` 等默认裸名：

| 前缀 / 后缀 | 对象类型 | 工程语义 | 允许进入 `01_Export` |
| :--- | :--- | :--- | :--- |
| `COL_` | `Collection` | Outliner 集合容器 | 容器本身不导出为节点 |
| `ROOT_` | `EMPTY` (`PLAIN_AXES`) | 资产唯一顶层根节点 `(0, 0, 0)` | ✅ 是 |
| `ARM_` | `ARMATURE` | 角色或机械骨骼系统 | ✅ 是（`Skeleton3D`） |
| `GRP_` / `ZONE_` / `CLUSTER_` | `EMPTY` | 静态道具或场地的逻辑分组节点（**严禁夹在 `ARM_` 与蒙皮 `MSH_` 之间**） | ✅ 是（`Node3D`） |
| `PIVOT_` | `EMPTY` (`ARROWS`) | 局部旋转/平移转轴节点（`Scale=(1,1,1)`） | ✅ 是 |
| `SOCKET_` / `MARKER_` | `EMPTY` (`CUBE`) | 骨骼挂点（`parent_type='BONE'`）或表面交互锚点 | ✅ 是 |
| `MSH_` | `MESH` | 最终游戏运行态低模网格 | ✅ 是（`MeshInstance3D`） |
| `*_low` / `*_high` | `MESH` | 按名称配对烘焙的低模与高模（烘焙期一一对应） | 仅 `MSH_*`（低模）可入导出集 |
| `HIGH_` / `CAGE_` / `PROXY_` | `MESH` | 原始高模源、烘焙膨胀笼、NPR 法线传递代理体 | 🚫 **否**（置于 `02_Work_Helpers`） |
| `CUT_` / `PROTO_` / `WGT_` | `MESH` | 布尔切割器、几何节点原型、Rigify 控制器网格 | 🚫 **否**（置于 `02_Work_Helpers`） |

---

## 四、 Pure `bpy.data` 层级构建标准工具函数

> [!WARNING]
> **父子挂载坐标跳变陷阱 (`matrix_parent_inverse`)**：
> 当父节点（如 `PIVOT_*` 或 `CLUSTER_*`）世界坐标不在 `(0, 0, 0)` 时，对已在世界坐标系建好模的子对象直接赋值 `child.parent = parent_obj` 会叠加父节点偏移导致部件飞出原位！必须同步计算 `matrix_parent_inverse` 锁定世界空间变换。

```python
import bpy
from mathutils import Matrix, Vector


def ensure_collection(
    name: str,
    parent_col: bpy.types.Collection | None = None,
    hide_From_render: bool = False,
) -> bpy.types.Collection:
    """获取或创建集合，并设置渲染与视口隔离标记。"""
    col = bpy.data.collections.get(name) or bpy.data.collections.new(name)
    target_parent = parent_col or bpy.context.scene.collection
    if col.name not in target_parent.children:
        target_parent.children.link(col)
    col.hide_render = hide_From_render
    col.hide_viewport = hide_From_render
    return col


def create_asset_collection_tree(subject_name: str) -> dict[str, bpy.types.Collection]:
    """初始化标准三层隔离集合树：01_Export_Hierarchy / 02_Work_Helpers / 03_Studio_LookDev。"""
    root_col = ensure_collection(f"COL_Asset_{subject_name}")
    export_col = ensure_collection("01_Export_Hierarchy", root_col, hide_From_render=False)
    work_col = ensure_collection("02_Work_Helpers", root_col, hide_From_render=True)
    studio_col = ensure_collection("03_Studio_LookDev", root_col, hide_From_render=False)
    return {
        "root": root_col,
        "export": export_col,
        "export_rig": ensure_collection("COL_Export_Rig", export_col, hide_From_render=False),
        "export_anatomy": ensure_collection("COL_Export_Anatomy", export_col, hide_From_render=False),
        "export_outfit": ensure_collection("COL_Export_Outfit", export_col, hide_From_render=False),
        "work": work_col,
        "highpoly": ensure_collection("COL_HighPoly_Sources", work_col, hide_From_render=True),
        "cages": ensure_collection("COL_Bake_Cages", work_col, hide_From_render=True),
        "cutters": ensure_collection("COL_Boolean_Cutters", work_col, hide_From_render=True),
        "widgets": ensure_collection("COL_Rig_Widgets", work_col, hide_From_render=True),
        "studio": studio_col,
    }


def attach_child_keep_world_transform(
    child_obj: bpy.types.Object,
    parent_obj: bpy.types.Object,
    target_col: bpy.types.Collection | None = None,
) -> None:
    """将已在世界空间定型的对象挂载至父节点下，严格保持世界空间坐标与朝向不偏移。"""
    bpy.context.view_layer.update()
    world_mat = child_obj.matrix_world.copy()
    child_obj.parent = parent_obj
    child_obj.matrix_parent_inverse = parent_obj.matrix_world.inverted()
    child_obj.matrix_world = world_mat

    if target_col is not None and child_obj.name not in target_col.objects:
        for c in list(child_obj.users_collection):
            c.objects.unlink(child_obj)
        target_col.objects.link(child_obj)


def create_bone_socket(
    socket_name: str,
    arm_obj: bpy.types.Object,
    bone_name: str,
    world_loc: tuple[float, float, float],
    target_col: bpy.types.Collection | None = None,
) -> bpy.types.Object:
    """在指定骨骼上创建刚性挂点插槽 (SOCKET_*)，导出 glTF 自动映射为 Godot BoneAttachment3D。"""
    sock = bpy.data.objects.new(socket_name, None)
    sock.empty_display_type = 'CUBE'
    sock.empty_display_size = 0.04
    col = target_col or (arm_obj.users_collection[0] if arm_obj.users_collection else bpy.context.scene.collection)
    col.objects.link(sock)

    bpy.context.view_layer.update()
    sock.parent = arm_obj
    sock.parent_type = 'BONE'
    sock.parent_bone = bone_name
    pose_bone = arm_obj.pose.bones[bone_name]
    bone_tail_mat = arm_obj.matrix_world @ Matrix.Translation(pose_bone.tail - pose_bone.head) @ pose_bone.matrix
    sock.matrix_parent_inverse = bone_tail_mat.inverted()
    sock.matrix_world = Matrix.Translation(Vector(world_loc))
    return sock
```
