# Skill Wiki · Blender 3D 资产工程与角色构建正反范式库 (`asset_patterns`)

> 📖 **定位**：浓缩工业级 Blender 角色与道具生产中最常踩的 **6 大工程反模式（❌ Anti-Pattern）** 与 **标准黄金范式（✅ Golden Pattern）** 对照，编码或排查资产异常时直接查阅。

---

## 范例 1：角色蒙皮层级与被遮挡素体管理

### ❌ 典型反模式
```python
# 错误 1：将全身皮肤、面部、外套、眼镜和手持长剑全部 join() 成唯一死网格 —— 无法独立管理面部表情 Shape Keys，无法换装，长剑随手腕软化弯曲！
# 错误 2：或者在 ARM_Hero 与蒙皮网格 MSH_Hero_Body 之间垫一层 Empty (GRP_Anatomy) —— 导出 glTF 触发 WARNING: Armature must be the parent of skinned mesh！
# 错误 3：长袖外套底下保留完整裸体网格且不剔除 —— 跑动抬手时胸口与手肘肉体疯狂穿透衣服！
grp = bpy.data.objects.new("GRP_Anatomy", None)
grp.parent = arm_obj
body_obj.parent = grp  # ❌ Empty 隔断了 Skeleton3D 与蒙皮网格！
```

### ✅ 黄金范式
```python
# 正确：Outliner 用子集合分类，父子树让蒙皮子网格直挂 ARM_Hero；刚性武器挂 SOCKET_*；被衣服遮挡的躯干挂 Mask 修改器非破坏性剔除！
attach_child_keep_world_transform(msh_head, arm_obj, cols["export_anatomy"])
attach_child_keep_world_transform(msh_body, arm_obj, cols["export_anatomy"])
attach_child_keep_world_transform(msh_coat, arm_obj, cols["export_outfit"])

# 刚性挂件走 Bone Socket -> Godot BoneAttachment3D
sock_hand = create_bone_socket("SOCKET_Hand_R", arm_obj, "Hand_R", (0.58, -0.05, 1.02), cols["export_rig"])
attach_child_keep_world_transform(msh_sword, sock_hand, cols["export_outfit"])

# 非破坏性剔除完全被长外套覆盖的内部躯干面（导出 export_apply=True 时自动移除）
mask_mod = msh_body.modifiers.new(name="Cull_Under_Coat", type='MASK')
mask_mod.vertex_group = "VG_Occluded_Under_Coat"
mask_mod.invert_vertex_group = True
```

---

## 范例 2：材质槽收敛、程序化节点烘焙与 ORM 通道打包

### ❌ 典型反模式
```python
# 错误 1：为皮带、铜扣、袖扣、布料各建 1 个材质球，单角色高达 18 个 Material Slots（18 次 Draw Call）！
# 错误 2：把 Noise / Pointiness / ColorRamp 直接连进 Principled BSDF 后直接导出 .glb —— glTF 不支持 Blender 程序节点，进 Godot 后细节全部消失变纯色塑料！
# 错误 3：法线贴图与 ORM 贴图忘记设 Non-Color，默认的 sRGB 伽马变换导致模型全身 UV 接缝发黑、金属高光错误！
norm_img = bpy.data.images.load("//tex_hero_outfit_normalmap.png")
# ❌ 未设置 norm_img.colorspace_settings.name = 'Non-Color'！
```

### ✅ 黄金范式
```python
# 正确：全身收敛至 3~5 个材质槽（Head / Body / Hair / Outfit），通过 bake_and_pack_orm.py 将多材质或程序化细节烘焙为 Albedo(sRGB) + Normal(Non-Color, OpenGL +Y) + ORM(Non-Color, R=AO/G=Rough/B=Metal)，并单图双绑 glTF Material Output：
albedo_img = bpy.data.images.load("//../04_textures/tex_battle_hero_outfit_albedo.png", check_existing=True)
albedo_img.colorspace_settings.name = 'sRGB'

normal_img = bpy.data.images.load("//../04_textures/tex_battle_hero_outfit_normalmap.png", check_existing=True)
normal_img.colorspace_settings.name = 'Non-Color'

orm_img = bpy.data.images.load("//../04_textures/tex_battle_hero_outfit_orm.png", check_existing=True)
orm_img.colorspace_settings.name = 'Non-Color'

bind_pbr_orm_textures_to_material(mat_outfit, albedo_img, normal_img, orm_img)
mat_outfit.use_backface_culling = True
```

---

## 范例 3：对称镜像 UV 烘焙防黑斑（`U + 1.0` 象限偏移法）

### ❌ 典型反模式
```python
# 错误：角色左右对称靴子共用镜像 UV 并直接叠放在 [0, 1] UV 主象限内执行 Cycles 法线/AO 烘焙
# 后果：左靴与右靴的环境光射线同时往同一块像素反复覆写，导致靴面出现大片交错黑斑与法线接缝！
bpy.ops.object.bake(type='NORMAL')
```

### ✅ 黄金范式
```python
# 正确：烘焙前用 BMesh 将 X < 0（右侧）镜像半边的 UV 岛整体平移 U + 1.0 至 [1, 2] 第二象限；
# Cycles 仅向 [0, 1] 主象限干净写入左半边烘焙结果，而运行时 Repeat 采样让左右两边无缝共享同一张高清贴图！
bm = bmesh.new()
bm.from_mesh(low_obj.data)
uv_layer = bm.loops.layers.uv.verify()
for face in bm.faces:
    if face.calc_center_median().x < -1e-4:
        for loop in face.loops:
            loop[uv_layer].uv.x += 1.0
bm.to_mesh(low_obj.data)
bm.free()
```

---

## 范例 4：多层服装权重绑定与 4 骨骼上限收敛

### ❌ 典型反模式
```python
# 错误：对素体 MSH_Body 和外层风衣 MSH_Coat 分别独立调用 parent_set(type='ARMATURE_AUTO')
# 后果：内外层热力扩散权重不一致，屈膝抬手必穿模；且复杂关节处单顶点受 7~8 根骨骼影响，进 Godot 被截断为 4 根后出现尖刺破面！
for obj in (msh_body, msh_coat):
    # ❌ 各自独立自动刷权重！
    ...
```

### ✅ 黄金范式
```python
# 正确：仅对标准素体绑定并精修权重，外层服装全部通过 Data Transfer 最近面插值继承素体权重，最后强制执行 Limit Total = 4 与归一化！
transfer_weights_from_body_to_garment(msh_body, msh_coat, arm_obj)
enforce_game_skin_weight_budget(msh_body, arm_obj, max_influences=4)
enforce_game_skin_weight_budget(msh_coat, arm_obj, max_influences=4)
```

---

## 范例 5：Blender 5.x 材质与 Slotted Action 零警告写法

### ❌ 典型反模式
```python
# 错误 1：访问 mat.use_nodes 在 Blender 5.2 LTS 抛 DeprecationWarning（6.0 移除）
if not mat.use_nodes:
    mat.use_nodes = True

# 错误 2：直接访问 action.fcurves 在 Blender 5.0+ 直接抛 AttributeError 崩溃！
fcurve = action.fcurves.new(data_path='pose.bones["Pelvis"].location', index=2)
```

### ✅ 黄金范式
```python
# 正确 1：仅在 node_tree 为 None 时回退设置 use_nodes，Blender 5.x 全程零警告
if mat.node_tree is None:
    mat.use_nodes = True

# 正确 2：通过 keyframe_insert 自动创建 ActionSlot 与 Channelbag，并通过 push_action_to_nla_track 绑定 strip.action_slot
arm_obj.animation_data_create()
act = bpy.data.actions.new(name="Idle")
arm_obj.animation_data.action = act

pb = arm_obj.pose.bones["Pelvis"]
pb.location = (0.0, 0.0, 0.0)
pb.keyframe_insert(data_path="location", frame=1)
pb.location = (0.0, 0.0, -0.025)
pb.keyframe_insert(data_path="location", frame=15)
pb.location = (0.0, 0.0, 0.0)
pb.keyframe_insert(data_path="location", frame=30)

push_action_to_nla_track(arm_obj, act, track_name="Idle", start_frame=1)
```

---

## 范例 6：集合隔离导出 vs 预览灯光/辅助高模污染 `.glb`

### ❌ 典型反模式
```python
# 错误：在默认集合里添加 300W 摄影棚灯光、检视相机和百万面参考高模，直接 use_selection=False 全场景导出 .glb！
# 后果：.glb 暴涨至 80MB，导入 Godot 4 后附带额外强光把整个游戏关卡照到过曝发白！
bpy.ops.export_scene.gltf(filepath=glb_path, use_selection=False)
```

### ✅ 黄金范式
```python
# 正确：高模/布尔刀/笼体锁死在 02_Work_Helpers (hide_render=True)，灯光相机锁死在 03_Studio_LookDev，
# 导出时仅精确选中 01_Export_Hierarchy 且显式过滤 LIGHT/CAMERA！
export_clean_glb(
    glb_path="src/assets/battle/models/skm_battle_vanguard.glb",
    export_col_name="01_Export_Hierarchy",
    is_skinned=True,
)
```
