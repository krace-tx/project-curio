# Skill Wiki · 概念先导、硬表面修改器栈与程序化建模规范 (`procedural_and_hardsurface_modeling`)

> 📖 **定位**：定义单体道具、武器护甲与模块化 3D 场地的工业级建模标准——严格执行 **「2D 概念图先导 ➔ `70/20/10` 三级体块拆解 ➔ 非破坏性修改器栈与 BMesh 连续放样 ➔ 摄影棚 LookDev 卡比对」**，彻底终结“火柴盒拼凑感”与“细分缩水脱节”。

---

## 一、 概念先导与自底向上四阶生产流

**严禁在无视觉基准的情况下直接凭空手写全场景基础几何体脚本**。任何多资产 3D 任务必须按自底向上顺序推进：

```text
[Stage 1: 00_refs 概念先导] ➔ [Stage 2: 单体道具 LookDev] ➔ [Stage 3: 角色装配与绑定] ➔ [Stage 4: 场地模块化总装]
```

1. **视觉锚定（`00_refs/`）**：建模前先准备或使用 `image-generator` 产出正交三视图/轴测设定图与 `asset_manifest.json`（明确每个资产的目标包围盒 `(W, D, H)`、材质槽预算与三级结构拆解）。
2. **`70 / 20 / 10` 三级几何层次铁律（与材质槽解耦！）**：
   * **Primary 大轮廓 (70%)**：决定剪影辨识度与物理长宽高比例的主体结构；
   * **Secondary 中结构 (20%)**：决定工业设计感或奇幻机械感的转折件、支架、包边、铰链（挂载于 `PIVOT_*` 可动轴）；
   * **Tertiary 微点缀 (10%)**：赋予真实尺度感的铆钉、散热槽、卡扣、缝线（高模期用布尔/几何节点生成，低模期烘焙入 `_normalmap` 与 `_orm`，**切勿为每个小零件新建独立材质球**！）。
3. **单体摄影棚验收（`render_lookdev_card.py`）**：每完成一个单体道具或角色静模，必须渲染 `Front + Side + Iso34` 三合一预览卡与设定图同屏核验，达标后方可进入总装。

---

## 二、 BMesh 连续环截面放样（根除缩水与缩放偏移）

在构建管线、握柄、枪管、护栏、触角或流线型柱体时：
* ❌ **严禁**：用多个独立球体串成“串珠”，或对 8 顶点的裸 `Cube` 直接挂 `SUBSURF`（Catmull-Clark 细分会使 8 顶点立方体各维度剧烈收缩约 `25%~30%`，导致连接处悬空脱节）。
* ❌ **严禁对世界空间生成的 BMesh 事后设 `obj.scale` 并 `transform_apply`**：顶点已在 `(x, y, z)` 世界位置而对象原点在 `(0,0,0)` 时，缩放并应用变换会将坐标直接乘上缩放系数导致部件错位！
* ✅ **标准做法**：直接用 `bmesh` 按空间截面序列（Lofting）一步生成正确尺寸的连续四边面网格：

```python
import math
import bpy
import bmesh
from mathutils import Vector


def create_lofted_tube(
    name: str,
    profile_points: list[tuple[Vector, float]],
    segments: int = 16,
    cap_ends: bool = True,
    target_col: bpy.types.Collection | None = None,
) -> bpy.types.Object:
    """沿任意空间路径与半径序列 [(center_vec, radius), ...] 放样生成连续四边面管状网格。"""
    bm = bmesh.new()
    rings = []

    for idx, (pt, radius) in enumerate(profile_points):
        if idx + 1 < len(profile_points):
            tangent = (profile_points[idx + 1][0] - pt).normalized()
        elif idx > 0:
            tangent = (pt - profile_points[idx - 1][0]).normalized()
        else:
            tangent = Vector((0.0, 0.0, 1.0))

        up_ref = Vector((0.0, 1.0, 0.0)) if abs(tangent.z) > 0.9 else Vector((0.0, 0.0, 1.0))
        side = tangent.cross(up_ref).normalized()
        binorm = side.cross(tangent).normalized()

        ring = [
            bm.verts.new(
                pt + (side * math.cos(2.0 * math.pi * j / segments) + binorm * math.sin(2.0 * math.pi * j / segments)) * radius
            )
            for j in range(segments)
        ]
        rings.append(ring)

    for i in range(len(rings) - 1):
        for j in range(segments):
            jn = (j + 1) % segments
            bm.faces.new((rings[i][j], rings[i][jn], rings[i + 1][jn], rings[i + 1][j]))

    if cap_ends and rings:
        bm.faces.new(list(reversed(rings[0])))
        bm.faces.new(rings[-1])

    for f in bm.faces:
        f.smooth = True

    mesh = bpy.data.meshes.new(f"{name}_Mesh")
    bm.to_mesh(mesh)
    bm.free()

    obj = bpy.data.objects.new(name, mesh)
    (target_col or bpy.context.scene.collection).objects.link(obj)
    return obj
```

---

## 三、 非破坏性硬表面分层修改器栈

制作武器、机甲护具、精密仪器或硬表面家具时，**严禁在工作工程中过早坍塌网格**，严禁保留 `90°` 绝对锋利直角（真实世界一切物体边缘均有受光微倒角）。统一使用 `obj.modifiers.new` 按严格顺序挂载修改器栈：

```python
import bpy


def apply_hardsurface_modifier_stack(
    obj: bpy.types.Object,
    use_mirror: bool = False,
    solidify_thickness: float = 0.0,
    cutter_objs: list[bpy.types.Object] | None = None,
    bevel_width: float = 0.0025,
    bevel_segments: int = 3,
    subsurf_levels: int = 0,
) -> None:
    """
    标准非破坏性硬表面修改器栈：
    Mirror ➔ Solidify ➔ Boolean (EXACT) ➔ Bevel (ANGLE + MITER_ARC) ➔ Weighted Normal ➔ [Subsurf]
    """
    if use_mirror:
        m_mir = obj.modifiers.new(name="01_Mirror", type='MIRROR')
        m_mir.use_axis[0] = True
        m_mir.use_clip = True

    if solidify_thickness > 0.0:
        m_sol = obj.modifiers.new(name="02_Solidify", type='SOLIDIFY')
        m_sol.solidify_mode = 'NON_MANIFOLD'
        m_sol.thickness = solidify_thickness
        m_sol.use_even_offset = True

    for idx, cutter in enumerate(cutter_objs or []):
        m_bool = obj.modifiers.new(name=f"03_Boolean_{idx:02d}", type='BOOLEAN')
        m_bool.operation = 'DIFFERENCE'
        m_bool.solver = 'EXACT'
        m_bool.object = cutter
        cutter.display_type = 'WIRE'
        cutter.hide_render = True  # 切割器必须置于 02_Work_Helpers/COL_Boolean_Cutters

    m_bev = obj.modifiers.new(name="04_Bevel", type='BEVEL')
    m_bev.width = bevel_width
    m_bev.segments = bevel_segments
    m_bev.limit_method = 'ANGLE'
    m_bev.angle_limit = 0.523599  # 30°
    m_bev.miter_outer = 'MITER_ARC'
    m_bev.use_clamp_overlap = True

    m_wn = obj.modifiers.new(name="05_WeightedNormal", type='WEIGHTED_NORMAL')
    m_wn.mode = 'FACE_AREA_WITH_ANGLE'
    m_wn.keep_sharp = True

    if subsurf_levels > 0:
        m_sub = obj.modifiers.new(name="06_Subsurf", type='SUBSURF')
        m_sub.levels = subsurf_levels
        m_sub.render_levels = subsurf_levels
```

---

## 四、 Geometry Nodes 顶点组锚定泊松盘微观实例化

对于铆钉阵列、锁子甲鳞片、建筑穿孔板或地表碎石等高频重复结构，结合**命名顶点组空间锚点**与 Blender 4.0+/5.x `GeometryNodeTree` 接口自动沿表面法线对齐撒点（作为高模源烘焙入法线/AO，或经 `Realize Instances` 后受控导出）：

```python
import bpy


def add_poisson_surface_detail_geonodes(
    target_obj: bpy.types.Object,
    proto_obj: bpy.types.Object,
    vertex_group_name: str,
    distance_min: float = 0.02,
    density_max: float = 800.0,
) -> bpy.types.Modifier:
    """在 target_obj 指定顶点组区域按泊松盘分布实例化 proto_obj（proto_obj 置于 02_Work_Helpers）。"""
    ng = bpy.data.node_groups.new(name=f"GN_Detail_{vertex_group_name}", type='GeometryNodeTree')
    ng.interface.new_socket(name="Geometry", in_out='INPUT', socket_type='NodeSocketGeometry')
    in_sel = ng.interface.new_socket(name="Selection", in_out='INPUT', socket_type='NodeSocketFloat')
    ng.interface.new_socket(name="Geometry", in_out='OUTPUT', socket_type='NodeSocketGeometry')

    nodes, links = ng.nodes, ng.links
    n_in = nodes.new('NodeGroupInput')
    n_out = nodes.new('NodeGroupOutput')
    n_join = nodes.new('GeometryNodeJoinGeometry')
    n_dist = nodes.new('GeometryNodeDistributePointsOnFaces')
    n_dist.distribute_method = 'POISSON'
    n_dist.inputs["Distance Min"].default_value = distance_min
    n_dist.inputs["Density Max"].default_value = density_max

    n_align = nodes.new('FunctionNodeAlignEulerToVector')
    n_align.axis = 'Z'
    n_info = nodes.new('GeometryNodeObjectInfo')
    n_info.inputs["Object"].default_value = proto_obj
    n_info.transform_space = 'RELATIVE'

    n_inst = nodes.new('GeometryNodeInstanceOnPoints')
    n_real = nodes.new('GeometryNodeRealizeInstances')

    links.new(n_in.outputs["Geometry"], n_join.inputs["Geometry"])
    links.new(n_in.outputs["Geometry"], n_dist.inputs["Mesh"])
    links.new(n_in.outputs["Selection"], n_dist.inputs["Selection"])
    links.new(n_dist.outputs["Normal"], n_align.inputs["Vector"])
    links.new(n_dist.outputs["Points"], n_inst.inputs["Points"])
    links.new(n_info.outputs["Geometry"], n_inst.inputs["Instance"])
    links.new(n_align.outputs["Rotation"], n_inst.inputs["Rotation"])
    links.new(n_inst.outputs["Instances"], n_real.inputs["Geometry"])
    links.new(n_real.outputs["Geometry"], n_join.inputs["Geometry"])
    links.new(n_join.outputs["Geometry"], n_out.inputs["Geometry"])

    mod = target_obj.modifiers.new(name=f"GN_{vertex_group_name}", type='NODES')
    mod.node_group = ng
    mod[f"{in_sel.identifier}_use_attribute"] = 1
    mod[f"{in_sel.identifier}_attribute_name"] = vertex_group_name
    return mod
```

---

## 五、 游戏世界通用物理尺度基准表 (`1 Unit = 1 Meter`)

| 资产类别 | 标准物理尺寸区间 | 建模与枢轴（Pivot）规范 |
| :--- | :--- | :--- |
| **成年人形角色** | 高 `1.65m ~ 1.85m`（Q版/潮玩按头身比设定 `1.1m ~ 1.5m`） | 脚底贴合 `Z = 0.0`，面向 `-Y` |
| **单扇通行门洞** | 宽 `0.95m ~ 1.10m`，高 `2.10m ~ 2.30m` | 门扇挂载于门框侧边 `PIVOT_Door_Hinge` |
| **标准台阶 / 楼梯** | 踏步高 `0.15m ~ 0.17m`，踏步深 `0.28m ~ 0.30m` | 确保 Godot `CharacterBody3D` 台阶跨越高度匹配 |
| **桌案 / 操作台** | 台面高 `0.74m ~ 0.85m` | 顶部中心放置 `SOCKET_Top_Mount` 供吸附子物品 |
| **座椅 / 坐具** | 座面高 `0.43m ~ 0.48m` | 旋转件独立挂入 `PIVOT_Seat_Swivel` |
| **模块化墙体/地板砖** | 网格模数 `2.0m × 2.0m` 或 `4.0m × 4.0m`，层高 `3.2m ~ 4.0m` | 原点设在网格角点或底边中点，支持整数步长无缝拼接 |
