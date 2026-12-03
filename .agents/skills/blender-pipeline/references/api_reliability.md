# Skill Wiki · Blender 4.2～5.x API 兼容、上下文安全与坐标系契约 (`api_reliability`)

> 📖 **定位**：定义面向 **Blender 4.2 LTS ～ 5.2+ LTS** 的零警告、零上下文崩溃 Python 编写铁律，以及 **Blender ➔ glTF 2.0 ➔ Godot 4** 的确定性空间坐标映射。

---

## 一、 Blender 4.2 ～ 5.2+ LTS 破坏性变更兼容矩阵

Blender 4.1 至 5.2 LTS 移除了大量旧版属性并引入了 **Slotted Actions（分层槽位动作）**。所有脚本**必须**采用右侧零警告写法：

| 变更领域 | ❌ 已废弃 / 必崩写法 | ✅ Blender 4.2 ～ 5.2+ 工业级兼容写法 |
| :--- | :--- | :--- |
| **材质 / 世界节点树** | `mat.use_nodes = True` 或 `if not mat.use_nodes:`（Blender 5.2 读取即抛 `DeprecationWarning`，6.0 移除；5.x 新建材质默认已含 `node_tree`） | **先判 `node_tree` 是否为空**：<br>`if mat.node_tree is None: mat.use_nodes = True` |
| **Action 动画曲线访问** | `action.fcurves.new(...)`（**Blender 5.0+ 已彻底移除 `Action.fcurves` 属性**，直接抛 `AttributeError`！） | 优先使用 `obj_or_bone.keyframe_insert(data_path=..., frame=...)` 自动创建 `ActionSlot` 与 `Channelbag`；底层遍历需经 `action.layers ➔ strips ➔ channelbags` |
| **网格自动平滑法线** | `mesh.use_auto_smooth = True`（Blender 4.1+ 已移除） | 用 `bmesh` 标记 `edge.smooth = False` 配合 `face.smooth = True`，或挂载 `WEIGHTED_NORMAL` (`keep_sharp=True`) |
| **BMesh 折痕与倒角层** | `bm.edges.layers.crease.verify()`（4.0+ 迁入泛型浮点属性层） | `bm.edges.layers.float.get("crease_edge") or bm.edges.layers.float.new("crease_edge")`（倒角同理用 `"bevel_weight_edge"`） |
| **Principled BSDF 端口** | `bsdf.inputs["Specular"]` / `bsdf.inputs["Emission"]` / `bsdf.inputs["Subsurface"]` | 使用 `"Specular IOR Level"`、`"Emission Color"` + `"Emission Strength"`、`"Subsurface Weight"` + `"Subsurface Scale"` |
| **透明混合模式** | 仅写 `mat.blend_method = 'BLEND'` | 优先设置 `if hasattr(mat, "surface_render_method"): mat.surface_render_method = 'BLENDED'`（Alpha 裁剪用 `'DITHERED'`） |
| **EEVEE 渲染引擎名** | 硬编码 `'BLENDER_EEVEE_NEXT'`（Blender 5.0+ 已统一回 `'BLENDER_EEVEE'`） | 动态检测：`enum_ids = {e.identifier for e in bpy.types.RenderSettings.bl_rna.properties['engine'].enum_items}` |

---

## 二、 Pure Data API 优先原则与上下文安全守则

### 1. 强制优先 `bpy.data` / `bmesh`，严禁滥用 `bpy.ops`
`bpy.ops.*` 强依赖 UI 鼠标所在区域上下文（Area/Region），在 `--background` 或 Blender MCP 异步调用中极易抛 `RuntimeError: Operator bpy.ops.xxx.poll() failed, context is incorrect`，且每次调用均触发全图 `depsgraph` 重算。

| 常见操作 | ❌ 脆弱算子 (`bpy.ops`) | ✅ 零上下文数据接口 (`bpy.data` / `bmesh`) |
| :--- | :--- | :--- |
| **新建基础网格** | `bpy.ops.mesh.primitive_cube_add()` | `bm = bmesh.new(); bmesh.ops.create_cube(bm, size=1.0); bm.to_mesh(mesh)` |
| **焊接重叠顶点** | `bpy.ops.mesh.remove_doubles()` | `bmesh.ops.remove_doubles(bm, verts=bm.verts, dist=1e-4)` |
| **挂载修改器** | `bpy.ops.object.modifier_add()` | `obj.modifiers.new(name=..., type=...)` |
| **复制对象及数据** | `bpy.ops.object.duplicate()` | `dup = obj.copy(); dup.data = obj.data.copy(); col.objects.link(dup)` |
| **删除对象** | `bpy.ops.object.delete()` | `bpy.data.objects.remove(obj, do_unlink=True)` |

> **例外白名单**：仅当调用无底层 Data API 替代的重算法算子（`quadriflow_remesh`、`uv.smart_project`、`object.bake`、`pose.rigify_generate`、`export_scene.gltf`）时使用 `bpy.ops`，且调用前必须显式设置 `active_object` 与 `select_set(True)`。

### 2. `EditBone` 悬空引用禁区
`arm_obj.data.edit_bones` **仅在 `EDIT` 模式内存有效**！切回 `OBJECT` 或 `POSE` 模式后所有 `EditBone` 指针立即失效（读取即段错误崩溃）。跨模式传递骨骼信息**只能保存骨骼名称字符串 `str`**。

### 3. 递归判定集合级可见性（防止把隐藏辅助层当成导出层）
在 Blender 中将父集合设为 `col.hide_render = True`（如 `02_Work_Helpers`）时，子对象自身的 `obj.hide_render` 属性依然是 `False`！任何渲染预览或质检脚本筛选有效网格时，**必须递归检查所属集合链**：

```python
import bpy


def get_renderable_export_objects(
    prefer_export_col: str = "01_Export_Hierarchy",
) -> list[bpy.types.Object]:
    """精准获取参与导出/渲染的对象列表，严格排除 02_Work_Helpers、03_Studio_LookDev 及任何隐藏集合。"""
    export_col = bpy.data.collections.get(prefer_export_col)
    if export_col is not None:
        return [o for o in export_col.all_objects if not o.hide_render]

    # 回退：构建「被隐藏集合包含的对象黑名单」
    hidden_objs: set[bpy.types.Object] = set()
    excluded_prefixes = ("02_Work", "03_Studio", "COL_HighPoly", "COL_Bake", "COL_Boolean", "COL_Rig_Widgets")
    for col in bpy.data.collections:
        if col.hide_render or col.name.startswith(excluded_prefixes):
            hidden_objs.update(col.all_objects)

    return [o for o in bpy.data.objects if o not in hidden_objs and not o.hide_render]
```

### 4. 幂等场景重置（消除 `.001` 孤立数据块污染）
从零构建资产的参数化脚本必须在入口清空残留数据块，防止重复运行时对象与材质被自动追加 `.001` 后缀：

```python
def reset_scene_idempotent() -> None:
    """幂等清空当前 .blend 场景全部对象与孤立数据块。"""
    if bpy.context.active_object and bpy.context.active_object.mode != 'OBJECT':
        bpy.ops.object.mode_set(mode='OBJECT')
    for obj in list(bpy.data.objects):
        bpy.data.objects.remove(obj, do_unlink=True)
    for col in list(bpy.data.collections):
        bpy.data.collections.remove(col)
    for datablocks in (
        bpy.data.meshes,
        bpy.data.armatures,
        bpy.data.materials,
        bpy.data.textures,
        bpy.data.images,
        bpy.data.actions,
        bpy.data.node_groups,
        bpy.data.lights,
        bpy.data.cameras,
    ):
        for block in list(datablocks):
            datablocks.remove(block)
```

---

## 三、 Blender ➔ glTF 2.0 ➔ Godot 4 跨引擎空间坐标契约

Blender 采用右手系 **Z-Up**，glTF 2.0 与 Godot 4 采用右手系 **Y-Up**。开启 glTF 默认 `+Y Up` 导出时严格遵循以下映射：

| 空间语义 | Blender 建模空间 | glTF 2.0 / Godot 4 运行空间 | 硬性对齐准则 |
| :--- | :--- | :--- | :--- |
| **上方 (Up)** | **`+Z`** | **`+Y`** | 角色鞋底、道具底面、建筑首层地面严格贴合 `Z = 0.0` |
| **右方 (Right)** | **`+X`** | **`+X`** | 左右对称以 `X = 0` 为镜像面（角色左肢在 `+X`、右肢在 `-X`？注意：**角色自身面向 `-Y` 时，世界 `+X` 是角色左侧 `_L`，世界 `-X` 是角色右侧 `_R`**，完美对齐 Blender X-Mirror 与 Rigify `.L` / `.R` 约定！） |
| **正前方 (Forward)** | **`-Y`** | **`+Z`** | 角色正脸、道具正立面统一朝向 **`-Y`** |
| **正后方 (Back)** | **`+Y`** | **`-Z`** | 背部、披风外侧朝向 **`+Y`** |

### 💡 Godot 4 侧角色朝向偏航角公式
由于角色在 Blender 面向 `-Y` 导出后，在 Godot 4 中局部正前方为 `+Z`，驱动角色平滑转向世界移动方向 `move_dir` 时：
```gdscript
var target_yaw: float = atan2(move_dir.x, move_dir.z)
visual_root.rotation.y = lerp_angle(visual_root.rotation.y, target_yaw, delta * 12.0)
```
