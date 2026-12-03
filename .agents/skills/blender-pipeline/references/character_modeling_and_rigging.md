# Skill Wiki · 专业 3D 人物建模、分件遮挡剔除与骨骼蒙皮管线 (`character_modeling_and_rigging`)

> 📖 **定位**：定义工业级 3D 角色从 **A-Pose 素体基准 ➔ 解剖/服饰分层建模 ➔ 遮挡面剔除防穿模 ➔ 权重传递与 4 骨骼收敛 ➔ Blender 5.x Slotted Action NLA 动作压栈** 的全流程标准，兼容 DCC 手工精雕与 `bpy` 自动化管线。

---

## 一、 角色空间基准与三层装配式架构

### 1. 空间与姿态硬性基准
* **单位与原点**：`1 Blender Unit = 1 Meter`；双脚鞋底最低点严格贴合 `Z = 0.0`，左右对称轴为 `X = 0.0`，正脸朝向 **`-Y`**（导出至 Godot 4 后正前方自动对齐 `+Z`）。
* **标准绑定姿态（45° A-Pose 优先）**：
  * **严禁贴体垂直垂臂（0°）建模**：腋下与大腿内侧紧贴会导致法线/AO 烘焙相互投射黑斑，且自动权重绑定时手臂权重会粘连到肋骨上。
  * **优先采用 45° A-Pose**（上臂相对躯干下垂约 45°，手掌自然微张，双腿微开与肩同宽）：相比水平 90° T-Pose，A-Pose 在角色垂臂待机与大幅抬手时，肩部三角肌与锁骨的网格拉伸畸变最小。

### 2. 告别“一坨泥”单网格：三层装配式角色拆分

商业级角色绝不是将皮肤、头发、外套和武器焊死成单一网格，而是按**变形特性与换装边界**拆分为三类子结构（所有蒙皮网格均直挂 `ARM_Char_<Name>` 下，详见 [`workspace_and_hierarchy_spec.md`](./workspace_and_hierarchy_spec.md)）：

| 装配层级 | 标准对象拆分 | 核心工程管理规则 |
| :--- | :--- | :--- |
| **1. 解剖基底**<br>(Anatomy Layer) | `MSH_<Name>_Head`<br>`MSH_<Name>_Eyes`<br>`MSH_<Name>_Body`<br>`MSH_<Name>_Hair` | **头身分离铁律**：面部包含高密度眼轮匝肌/口轮匝肌环状拓扑及数十个表情 `Shape Keys`（形态键），必须将头部在颈部衣领接缝处（或下颌阴影处）拆为独立 `MSH_<Name>_Head`，避免全身数万顶点空跑形态键插值浪费显存；素体优先通过 **MPFB2** 或预置标准四边面素体库获取，**严禁用 Python 手写顶点硬捏有机人体**。 |
| **2. 模块化服饰**<br>(Layered Garments) | `MSH_<Name>_Outfit_Top`<br>`MSH_<Name>_Outfit_Bottom`<br>`MSH_<Name>_Shoes`<br>`MSH_<Name>_Armor_*` | 独立子网格建模或从素体顶点组剥离，调用 [`scripts/high_precision_refiner.py`](../scripts/high_precision_refiner.py) 自动注入开口边界折痕（`crease_edge`）、`Solidify` 真实厚度（`2mm~5mm`）与限权微倒角（`Bevel`），消除“AI 软塌肉感”。 |
| **3. 刚性配件/武器**<br>(Rigid Sockets) | `SOCKET_Head_Acc` ➔ 头饰/眼镜<br>`SOCKET_Back` ➔ 背包/刀鞘<br>`SOCKET_Hand_R` ➔ 武器/道具 | **严禁对硬质刚体刷软蒙皮权重**！一律通过 `parent_type='BONE'` 的 `SOCKET_*` 空节点挂载至目标骨骼，确保转头、挥砍时硬表面 100% 刚性无畸变，且支持 Godot 内通过 `BoneAttachment3D` 动态换装。 |

---

## 二、 拓扑重构、分件精加工与遮挡剔除（防穿模铁律）

### 1. 外部高模清理与四边面重拓扑（Retopology）
对于 ZBrush 雕刻或 AI 3D 扩散模型（Hunyuan3D / TRELLIS / Rodin）生成的分件三角面高模，进入动画管线前必须转换为规整四边面低模：
* **面数分配预算（游戏实时角色）**：主角 `25,000 ~ 50,000` Triangles，普通 NPC/敌人 `10,000 ~ 25,000` Triangles；密度集中在**面部五官、手指关节、发梢剪影与服装外轮廓折角**，平坦背部与小腿保持精简。
* **关节弯曲三环护线（3-Loop Joint Rule）**：肘部、膝盖、指关节及腋窝弯曲处必须至少保留 3 圈平行环线（中间主折线 + 上下支撑环），防止屈肘 90° 时体积塌陷成纸片。
* **自动化重拓扑与细节回投**：保留原始高模于 `02_Work_Helpers/COL_HighPoly_Sources`（命名为 `<part>_high`），对工作副本执行 `bmesh.ops.remove_doubles` + `quadriflow_remesh` 生成对称四边面 `<part>_low`，供后续法线与 ORM 烘焙提取雕刻细节。

### 2. 被遮挡素体面非破坏性剔除（`Mask` Modifier Occlusion Culling）
角色穿戴长袖外套、长裤或重甲时，若保留衣服底下的完整裸体网格，任何跑跳扭腰动作都极易引发肉体穿透衣物。
* **专业做法**：在 `MSH_<Name>_Body` 上将**完全被不透明衣物覆盖且任何动作都不会外露**的内部顶点写入顶点组 `VG_Occluded_Under_Outfit`，挂载 `MASK` 修改器（勾选 `invert_vertex_group = True`）：
  * 工作期可随时开关修改器保留完整素体以供新时装复用；
  * 导出 `.glb` 时开启 `export_apply=True`，被遮挡面自动剔除，**100% 物理根治躯干穿模并立省 30%~50% 无效面数**。
  * 调用精加工脚本时附加 `--occlude-base` 参数即可在剥离服装分件的同时自动为素体挂载遮挡剔除修改器：
    ```bash
    Blender --background char.blend --python .agents/skills/blender-pipeline/scripts/high_precision_refiner.py -- \
      --target MSH_Hero_Body --extract-vgroup Jacket_Zone --occlude-base --thickness 0.004 --save
    ```

### 3. 面部 `Shape Keys`（形态键）与修改器兼容边界
> [!CAUTION]
> Blender 底层限制：**含有 `Shape Keys`（如眨眼 `Blink`、口型 `A/I/U/E/O`）的网格无法在导出时自动 Apply 改变顶点数量的生成类修改器（`Mirror`、`Solidify`、`Subsurf`、`Bevel`）**！
> 因此，`MSH_<Name>_Head` 必须在**完成并手动应用 `Mirror` 与 `Subsurf` 定型之后**，再开始制作面部表情 `Shape Keys`；其余无形态键的 `MSH_<Name>_Outfit_*` 则可全程保留非破坏性修改器栈直至导出。

---

## 三、 模块化蒙皮、衣服权重传递与 4 骨骼上限收敛

### 1. 杜绝多层衣物穿模：素体向服饰传递权重（`Data Transfer`）
千万不要对素体和外层衣服分别独立运行 `Bind With Automatic Weights`——由于内外网格厚度不同，独立算出的热力权重存在微小偏差，抬手屈膝必穿模！
**工业级标准蒙皮三步法**：
1. **第一步（绑素体）**：仅对 `MSH_<Name>_Body` 与 `MSH_<Name>_Head` 绑定 `ARM_Char_<Name>` 并精修关节平滑度；
2. **第二步（传衣服）**：为每件多层服饰（`MSH_<Name>_Outfit_Top` 等）添加 `Armature` 修改器指向同一 `ARM_Char_<Name>`，并调用下方函数从素体按**最近面插值（`POLYINTERP_NEAREST`）**无损拷贝全部骨骼顶点组权重；
3. **第三步（锁上限与归一）**：实时游戏引擎（Godot 4 / Unreal / Unity）标准单顶点最多受 **4 根变形骨骼**驱动（超出部分在着色器中会被截断导致爆点破面），绑定收尾必须强制执行 **`Limit Total = 4` + `Normalize All`**！

```python
import bpy


def transfer_weights_from_body_to_garment(
    body_obj: bpy.types.Object,
    garment_obj: bpy.types.Object,
    arm_obj: bpy.types.Object,
) -> None:
    """将标准素体的骨骼蒙皮权重精确投射至外层独立服装/护甲，根除动作穿模。"""
    # 1. 使用 Data Transfer 修改器按最近面插值传递全部顶点组
    dt_mod = garment_obj.modifiers.new(name="Temp_WeightTransfer", type='DATA_TRANSFER')
    dt_mod.object = body_obj
    dt_mod.use_vert_data = True
    dt_mod.data_types_verts = {'VGROUP_WEIGHTS'}
    dt_mod.vert_mapping = 'POLYINTERP_NEAREST'

    bpy.ops.object.select_all(action='DESELECT')
    bpy.context.view_layer.objects.active = garment_obj
    garment_obj.select_set(True)
    bpy.ops.object.datalayout_transfer(modifier=dt_mod.name)
    bpy.ops.object.modifier_apply(modifier=dt_mod.name)

    # 2. 确保挂载共享 Armature 修改器且位于修改器栈末端
    arm_mod = next((m for m in garment_obj.modifiers if m.type == 'ARMATURE'), None)
    if arm_mod is None:
        arm_mod = garment_obj.modifiers.new(name="Armature", type='ARMATURE')
    arm_mod.object = arm_obj


def enforce_game_skin_weight_budget(
    mesh_obj: bpy.types.Object,
    arm_obj: bpy.types.Object,
    max_influences: int = 4,
    min_weight: float = 1e-4,
) -> None:
    """Pure Data API 强制收敛单顶点最大影响骨骼数 (<= 4) 并精确归一化总权重至 1.0。"""
    deform_bone_names = {b.name for b in arm_obj.data.bones if b.use_deform}
    valid_vg_map = {vg.index: vg for vg in mesh_obj.vertex_groups if vg.name in deform_bone_names}
    if not valid_vg_map:
        return

    fallback_vg = next(iter(valid_vg_map.values()))
    for v in mesh_obj.data.vertices:
        # 提取有效变形骨骼权重并按权重降序截断前 max_influences 项
        pairs = [(g.group, g.weight) for g in v.groups if g.group in valid_vg_map and g.weight >= min_weight]
        pairs.sort(key=lambda item: item[1], reverse=True)
        kept = pairs[:max_influences]

        # 先从所有变形骨骼组移除当前顶点旧权重
        for vg_idx, vg in valid_vg_map.items():
            vg.remove([v.index])

        if not kept:
            fallback_vg.add([v.index], 1.0, 'REPLACE')
            continue

        total = sum(w for _, w in kept)
        for vg_idx, w in kept:
            valid_vg_map[vg_idx].add([v.index], w / total, 'REPLACE')
```

---

## 四、 骨骼局部轴向（Bone Roll）与 Blender 5.x 多轨 NLA 动画规范

### 1. 骨骼连接与局部轴向对齐守则
1. **关节链强制物理连接（`use_connect = True`）**：`Forearm` 接 `UpperArm`、`Shin` 接 `Thigh`、`Head` 接 `Neck` 必须设置 `eb.use_connect = True`，从物理上锁死肘膝关节零位移脱节。
2. **统一骨骼扭转角（`align_roll`）**：在 A-Pose 下手写构建骨骼时，切勿保留随机默认 `roll`（会导致屈肘屈膝斜向劈叉）。统一调用 `eb.align_roll(Vector((0, 1, 0)))` 或显式校准弯曲主轴，并固定 `pose_bone.rotation_mode = 'XYZ'`（或 `'QUATERNION'`）。
3. **Rigify 控制器隔离**：使用 Rigify 生成控制器骨架时，所有 `WGT-*` 控制器形状网格必须归入 `02_Work_Helpers/COL_Rig_Widgets`；导出 `.glb` 时勾选 `export_def_bones=True`（仅导出变形骨骼 `DEF-*`），将百余根控制器辅助骨精简为纯净的游戏运行态骨骼树。

### 2. 兼容 Blender 4.4+ / 5.x Slotted Actions 的 NLA 压栈规范
Blender 5.0+ 将动作系统全面升级为 **Slotted Actions（槽位分层动作）**。当一个角色需打包 `Idle`、`Walk`、`Run`、`Attack` 多套动作进同一 `.glb` 时，必须按如下标准流程将每套动作独立压入 NLA 轨道并绑定 `action_slot`：

```python
import bpy


def push_action_to_nla_track(
    arm_obj: bpy.types.Object,
    action: bpy.types.Action,
    track_name: str | None = None,
    start_frame: int = 1,
) -> bpy.types.NlaTrack:
    """兼容 Blender 4.x 与 5.x Slotted Actions，将动作安全压入独立 NLA 轨道并清空活动 Action。"""
    if arm_obj.animation_data is None:
        arm_obj.animation_data_create()
    anim_data = arm_obj.animation_data

    # 记录当前对象在 Blender 5.x 下关联的 ActionSlot
    active_slot = getattr(anim_data, "action_slot", None)
    if active_slot is None and hasattr(action, "slots") and len(action.slots) > 0:
        active_slot = action.slots[0]

    name = track_name or action.name
    track = anim_data.nla_tracks.new()
    track.name = name
    strip = track.strips.new(name, start_frame, action)
    strip.name = name
    if active_slot is not None and hasattr(strip, "action_slot"):
        strip.action_slot = active_slot

    # 压轨后置空活动动作，确保导出 NLA_TRACKS 时各轨道互不串扰
    anim_data.action = None
    return track
```

> ⚠️ **离线渲染预览防叠加提醒**：Blender 中多条 `mute = False` 的 NLA 轨道会自下而上叠加混合姿态。在渲染静帧或 LookDev 预览图前，务必仅保留单条目标预览轨道（如 `Idle`）为 `mute = False`，将其余 NLA 轨道临时设为 `track.mute = True`！
