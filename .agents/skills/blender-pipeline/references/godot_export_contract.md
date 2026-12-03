# Skill Wiki · 出库七项体检、glTF/GLB 导出契约与 Godot 4 集成规范 (`godot_export_contract`)

> 📖 **定位**：定义 Blender 资产交付前的 **「七项硬性体检」**、对齐 `R14` 分包源产分离落点、精确的 `export_scene.gltf` 参数契约，以及在 Godot 4 中的换装与挂点装载规范。

---

## 一、 导出前「七项硬性体检清单」（Pre-Export Sanity Check）

任何角色、道具或场景在导出 `.glb` 前，必须通过 [`scripts/verify_blender_asset.py`](../scripts/verify_blender_asset.py) 逐项清零隐患：

1. **变换归零（Transforms Applied）**：`01_Export_Hierarchy` 内所有网格（`MSH_*`）与骨架（`ARM_*`）的 `Scale` 必须严格为 `(1.0, 1.0, 1.0)`（**严禁负缩放**，否则导出 glTF 法线直接翻转穿孔！），`Rotation` 为 `(0, 0, 0)`；仅 `PIVOT_*` 与 `SOCKET_*` 节点保留局部转轴/挂点位移坐标（`Scale` 仍为 `(1,1,1)`）。
2. **外表面法线一致（Face Orientation）**：闭合网格法线全部朝外，无零面积退化面与孤立无边废点（Loose Vertices）。
3. **UV 与边距完整**：所有带贴图网格必须至少包含 1 层有效 UV（`len(mesh.uv_layers) >= 1`），UV 岛预留 `8px ~ 16px` Padding 扩边。
4. **贴图色彩空间与程序节点清零**：
   * `_albedo` / `_emission` 必为 `sRGB`；`_normalmap`（OpenGL `+Y`）与 `_orm`（`R=AO, G=Roughness, B=Metallic`）必为 **`Non-Color`**；
   * 导出材质中**严禁残留未烘焙的 Blender 专属程序化节点**（`Noise`、`Voronoi`、`Pointiness`、`ColorRamp`、`Bump`）。
5. **蒙皮与 4 骨骼上限合规**：
   * 蒙皮网格直接挂载于 `ARM_*` 父节点下（中间无 `Empty` 隔断）；
   * 零权重孤立顶点数 `= 0`，单顶点受控变形骨骼数 **`<= 4`**，且顶点权重总和归一化为 `1.0`。
6. **修改器与形态键（Shape Keys）兼容边界**：
   * 无形态键的网格保留非破坏性修改器栈（含素体 `Mask` 遮挡剔除），导出时开启 `export_apply=True` 自动坍塌生成类修改器并完整保留 `Armature` 蒙皮；
   * 含表情 `Shape Keys` 的 `MSH_<Name>_Head` **必须在制作形态键前预先手动应用 `Mirror` / `Subsurf`**。
7. **集合隔离与孤立数据清理**：仅选中 `01_Export_Hierarchy` 导出，确保 `.glb` 内 **0 摄影棚灯光、0 预览相机、0 布尔切割盒、0 高模参考源**，清理所有 `.001` 废弃数据块。

---

## 二、 源产分离拓扑与 `R14` 资产命名契约

严格遵守 `R14` 分包资产治理模型，`.blend`、`.spp`、`.py` 等 DCC 源文件由外部独立素材管理平台托管，**严禁进入仓库 `src/assets/`**：

### 1. 正式业务资产从素材平台到分包运行仓 `assets/`
```text
<asset_platform_workspace>/
└── models/<domain>/<subject>/                   # 独立素材平台托管的 DCC 源工程
    ├── 00_refs/ ~ 05_rig/<stem>.blend
    ├── 04_textures/tex_<domain>_<subject>_*.png
    └── renders/<stem>_lookdev_card.png + verify_report.json

project-curio/
├── src/assets/common/                           # 跨模块共享运行时资产
│   ├── models/<mdl|skm>_common_<subject>.glb
│   └── textures/tex_common_<subject>_albedo|normalmap|orm.png
└── src/assets/<bundle>/                         # 专题/按需分包运行时资产（可选挂 pack.json）
    ├── models/
    │   └── <mdl|skm>_<mod>_<subject>.glb        # 唯一运行时模型产物
    └── textures/                                # 多资产共享外置贴图落盘此处
        └── tex_<mod>_<subject>_albedo|normalmap|orm.png
```

### 2. 独立测试原型（`src/test/<domain>/` 就近源产分离）
```text
src/test/<domain>/
├── blender/                                     # ⚠️ 必须放置 .gdignore 阻止 Godot 扫描 .blend
│   ├── .gdignore
│   ├── build_<stem>.py
│   ├── <stem>.blend
│   └── renders/
└── assets/models/
    └── <mdl|skm>_<domain>_<subject>.glb
```

* **命名字法红线**：全小写 `snake_case`，主干名 `<= 64` 字符，第 2 段 `<domain>` 必须与所在架构域目录名逐字一致，严禁出现 `final`、`new`、`copy`、`test`、`v1`、`v2` 等禁用词。

---

## 三、 标准 glTF 2.0 / GLB 确定性导出封装

无论导出静态道具还是带骨骼与 NLA 动作的角色，统一通过递归选中 `01_Export_Hierarchy` 集合并开启 **`export_tangents=True`**（确保烘焙的 MikkTSpace 切线空间法线与 Godot 4 像素级对齐）执行导出：

```python
import bpy


def export_clean_glb(
    glb_path: str,
    export_col_name: str = "01_Export_Hierarchy",
    is_skinned: bool = False,
    export_morphs: bool = True,
) -> None:
    """仅选中 01_Export_Hierarchy 集合中的有效资产树，导出零污染的工业级 .glb。"""
    export_col = bpy.data.collections.get(export_col_name)
    if export_col is None:
        raise RuntimeError(f"未找到标准导出集合 '{export_col_name}'，禁止盲目全场景导出！")

    if bpy.context.active_object and bpy.context.active_object.mode != 'OBJECT':
        bpy.ops.object.mode_set(mode='OBJECT')

    bpy.ops.object.select_all(action='DESELECT')
    exported_objs = []
    for obj in export_col.all_objects:
        if obj.type in {'LIGHT', 'CAMERA'}:
            continue
        obj.hide_set(False)
        obj.select_set(True)
        exported_objs.append(obj)

    if not exported_objs:
        raise RuntimeError(f"导出集合 '{export_col_name}' 为空！")
    bpy.context.view_layer.objects.active = exported_objs[0]

    bpy.ops.export_scene.gltf(
        filepath=glb_path,
        export_format='GLB',
        use_selection=True,
        export_apply=True,                # 自动坍塌无形态键网格的 Mirror/Solidify/Subsurf/Mask，同时完整保留 Armature 蒙皮
        export_normals=True,
        export_tangents=True,             # 锁定 MikkTSpace 切线，保证 OpenGL 法线贴图在 Godot 4 零接缝伪影
        export_materials='EXPORT',
        export_image_format='AUTO',
        export_skins=is_skinned,
        export_def_bones=is_skinned,      # 若使用 Rigify，自动过滤控制器骨仅导出变形骨
        export_animations=is_skinned,
        export_animation_mode='NLA_TRACKS',
        export_morph=export_morphs,       # 导出 MSH_Head 的面部表情 Shape Keys
        export_morph_normal=export_morphs,
    )
```

---

## 四、 Godot 4 运行时挂载、换装与骨骼挂点集成契约

在 Godot 4 业务视图或舞台中（联动 [`framework-aware`](../../framework-aware/SKILL.md) 与 [`godot-scene-pipeline`](../../godot-scene-pipeline/SKILL.md)）：

1. **资源预加载与安全生成**：遵循 `R14` 私有路径常量规范，通过 `NodeTree.spawn` 实例化 `.glb`：
   ```gdscript
   const _SKM_HERO_PATH: String = "res://src/assets/battle/models/skm_battle_vanguard.glb"
   const _MDL_SWORD_PATH: String = "res://src/assets/battle/models/mdl_battle_broadsword.glb"

   func _mount_character(stage_root: Node3D) -> void:
   	var hero_scene := App.asset.load(_SKM_HERO_PATH) as PackedScene
   	var spawn_res := NodeTree.spawn(hero_scene, stage_root, "VanguardActor")
   	if spawn_res.is_err():
   		App.logger.error("BattleView", "角色加载失败: %s" % str(spawn_res.error))
   		return

   	var actor: Node3D = spawn_res.value
   	# 1. 模块化换装：直接控制 Skeleton3D 下直属 MSH_* 子节点的 visible
   	var cloak_mesh := actor.find_child("MSH_Vanguard_Outfit_Cloak", true, false) as MeshInstance3D
   	if cloak_mesh != null:
   		cloak_mesh.visible = false

   	# 2. 刚性武器挂载：Blender 的 SOCKET_Hand_R 原生导入为 BoneAttachment3D
   	var hand_socket := actor.find_child("SOCKET_Hand_R", true, false) as Node3D
   	var sword_scene := App.asset.load(_MDL_SWORD_PATH) as PackedScene
   	if hand_socket != null and sword_scene != null:
   		NodeTree.spawn(sword_scene, hand_socket, "EquippedWeapon")

   	# 3. 激活循环 NLA 动作
   	var anim_player := actor.find_child("AnimationPlayer", true, false) as AnimationPlayer
   	if anim_player != null and anim_player.has_animation("Idle"):
   		var idle_anim := anim_player.get_animation("Idle")
   		if idle_anim != null:
   			idle_anim.loop_mode = Animation.LOOP_LINEAR
   		anim_player.play("Idle", 0.2)
   ```
2. **外置贴图导入预设（若未内嵌于 `.glb`）**：
   * `tex_*_albedo.png` / `tex_*_orm.png`：`compress/mode = VRAM Compressed`，`mipmaps/generate = true`；
   * `tex_*_normalmap.png`：`compress/normal_map = Enable`（RGTC 法线专用压缩）。
