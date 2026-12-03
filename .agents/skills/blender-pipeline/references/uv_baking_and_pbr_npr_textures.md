# Skill Wiki · UV 规划、高低模配对烘焙与 PBR/NPR 贴图管理 (`uv_baking_and_pbr_npr_textures`)

> 📖 **定位**：解决 3D 资产管理中最致命的「材质槽爆炸导致 Draw Call 飙升」、「Blender 程序化节点导出 glTF 丢失」、「镜像 UV 烘焙黑斑」、「法线绿通道反转与色彩空间设错」四大顽疾，覆盖 **标准 glTF 2.0 PBR（ORM 通道打包）** 与 **二次元/风格化角色（NPR 三渲二）** 双管线。

---

## 一、 材质槽收敛预算与 Material ID 工作流

### 1. 核心铁律：「多物理材质质感 ≠ 多材质球槽位」
在实时引擎中，**网格上的每一个 Material Slot 都会拆分成独立的 Surface / Draw Call**。严禁为每颗纽扣、每条皮带、每块金属护片单独新建材质球！

| 资产类型 | 材质槽数量硬预算 | 标准槽位划分方案 |
| :--- | :--- | :--- |
| **3D 角色 (`skm_*`)** | **3 ～ 5 个**（上限 ≤ 6） | 1. `MAT_<Subj>_Head`（脸/耳/口腔，高纹素密度）<br>2. `MAT_<Subj>_Body`（裸露颈/手/腿皮肤）<br>3. `MAT_<Subj>_Hair`（发团/发片，专用高光或 Alpha Clip）<br>4. `MAT_<Subj>_Outfit`（**全身衣物、皮具、金属护甲合并共用 1～2 套贴图**）<br>5. `MAT_<Subj>_Trans`（可选：眼角膜折射层/镜片，半透明队列必须独立） |
| **单体道具 (`mdl_*`)** | **1 ～ 2 个** | `MAT_<Subj>_Main`（不透明主体全部合并为 1 套 UV + ORM 贴图）+ 可选 `MAT_<Subj>_Glass`（透明面板） |
| **模块化建筑/场地** | **按材质母版复用** | 共享少量可平铺材质（Tileable Materials）或 Trim Sheet（装饰条图集），严禁每个构件独立建材质 |

* **如何在单个 `MAT_<Subj>_Outfit` 中表现丝绸、皮革、黄铜与织物？**
  在高模阶段为不同子件指定不同纯色材质或顶点色，烘焙一张 **`_id.png`（Material ID 遮罩图）**；在 Substance Painter / Ucupaint（Blender 分层绘制插件）中用 ID 选区分别填充不同 Roughness / Metallic 图层，最终坍塌导出为**唯一一套** `_albedo` + `_normalmap` + `_orm` 贴图！
* **背面剔除纪律（`Backface Culling`）**：闭合的实心皮肤、护甲、道具开启 `mat.use_backface_culling = True`（导出 glTF 为 `doubleSided: false`，节省引擎 50% 背面片元开销）；单层披风下摆或薄发片保持 `False`。

---

## 二、 UV 拆分、纹素密度与镜像烘焙规范

1. **接缝隐藏原则（Seam Placement）**：UV 切割线（`Mark Seam`）必须藏在生理阴影或服装裁片缝合线处——手臂内侧、裤腿内缝、下颌底面与发际线后缘、领口/袖口折边处；**严禁在正脸中央、前胸或大腿正面横拉 UV 接缝**。
2. **层级化纹素密度（Priority Texel Density）**：先对同一材质槽内的所有 UV 岛执行 `Average Islands Scale` 统一密度，再将**面部五官/视觉焦点区域手动放大 `1.5x ~ 2.0x`**，将被遮挡底面（如鞋底、腋窝深处）缩小 `0.5x`。
3. **UV 边距扩边保护（Margin & Dilation）**：
   * 打包 UV 岛（Pack Islands）时必须预留像素级安全间距：`1024` 贴图留 **`8px`**（`margin ≈ 0.008`），`2048` 贴图留 **`16px`**，烘焙时设置 `bake.margin = 16` 像素扩边，彻底杜绝镜头拉远时 Mipmap 采样到黑色背景产生网格接缝黑丝！
4. **对称镜像 UV 的 `U + 1.0` 偏移烘焙铁律**：
   * 当左右对称的手臂、靴子、护肩共用镜像重叠 UV 以提升贴图精度时，若两片 UV 直接叠在 `[0, 1]` 象限内烘焙，左右两侧射线会互相覆盖产生严重黑斑！
   * **标准操作**：烘焙前选中其中一侧（如右侧 `+X`）的所有 UV 岛，沿 U 轴精确平移 **`+1.0`**（移至 `[1, 2]` 第二象限）；烘焙器仅向 `[0, 1]` 主象限写入像素，而运行时引擎纹理默认 `Repeat` 平铺，`[1, 2]` 象限无缝共享同一份高清贴图。
5. **游戏单象限 vs 影视 UDIM**：导出 Godot 4 实时资产统一使用标准 `[0, 1]` Texture Sets；仅纯离线 Cycles 影视渲染才启用 `1001 ~ 100N` UDIM 多象限。

---

## 三、 高低模按名配对烘焙与 ORM 通道打包铁律

> [!CAUTION]
> **glTF 2.0 程序化节点丢失禁区**：
> Blender 的 `ShaderNodeTexNoise`、`Voronoi`、`NewGeometry (Pointiness)`、`ColorRamp`、`ShaderNodeBump` 等程序化材质节点**无法直接导出至 `.glb`**（导出器会直接丢弃它们，导致进 Godot 后变成毫无细节的塑料纯色块）！
> 凡使用了程序化磨损/毛孔节点的材质，或存在百万面雕刻高模，**导出 `.glb` 前必须通过 [`scripts/bake_and_pack_orm.py`](../scripts/bake_and_pack_orm.py) 烘焙固化为标准图像贴图**！

### 1. `_high` ↔ `_low` 按名称隔离配对烘焙（告别手动炸开模型）
将高模与低模对应子部件严格命名为 `<part>_high`（置于 `02_Work_Helpers/COL_HighPoly_Sources`）与 `<part>_low`（置于 `01_Export_Hierarchy`）。调用 [`scripts/bake_and_pack_orm.py`](../scripts/bake_and_pack_orm.py) 的 `--match-by-name` 模式，脚本会自动逐对隔离隐藏其余部件并配合 `cage_extrusion`（`0.01m ~ 0.025m`）投射烘焙，从根源上杜绝大腿内侧、并拢手指、胸前飘带互相串色印出错误阴影！

### 2. 标准贴图命名、ORM 通道打包与色彩空间契约（对齐 `R14`）

外置贴图命名严格对齐 `R14` 资产治理的 `tex_<domain>_<subject>[_<slot>]_<channel>.png` 语法：

| 贴图后缀 | 承载内容与通道分配 | Blender `colorspace` | 行业致命防坑红线 |
| :--- | :--- | :--- | :--- |
| **`_albedo.png`** | 基础反射色（去高光、去死黑阴影的纯漫反射色） | **`sRGB`** | PBR 电介质基础色明度控制在 `0.04 ~ 0.80` 物理区间，严禁 `1.0` 纯白导致引擎 Bloom 过曝。 |
| **`_normalmap.png`** | 切线空间法线贴图（MikkTSpace） | **`Non-Color`** | **严禁设为 `sRGB`**（会导致法线整体偏白、UV 接缝产生明显折痕）！Blender 与 Godot 4 均采用 **OpenGL 标准（`+Y` 绿通道向上）**；若引入外部 DirectX（`-Y`）贴图，必须翻转 G 通道。 |
| **`_orm.png`** | **三合一通道合并图**：<br>• **R** = Ambient Occlusion (AO)<br>• **G** = Roughness (粗糙度)<br>• **B** = Metallic (金属度) | **`Non-Color`** | 将 3 张灰度图合并为 1 张 RGB 图，**立减 66% 显存与纹理采样器开销**；严禁设为 `sRGB`（伽马曲线会扭曲粗糙度导致高光失真）。 |
| **`_emission.png`** | 自发光遮罩与色彩（仅存在发光部件时按需输出） | **`sRGB`** | 无自发光的普通衣物/皮肤无需生成空贴图，直接在 BSDF 上设 `Emission Strength = 0`。 |

### 3. 在 Blender 中正确连接单张 `_orm.png` 以原生导出 glTF 双槽位

如何让 Blender 导出 `.glb` 时将同一张 `_orm.png` 同时写入 glTF 的 `occlusionTexture`（读 R）和 `metallicRoughnessTexture`（读 G/B）且**不重复打包两份图片**？标准节点连接写法如下（已内置于 [`scripts/bake_and_pack_orm.py`](../scripts/bake_and_pack_orm.py)）：

```python
import bpy


def bind_pbr_orm_textures_to_material(
    mat: bpy.types.Material,
    albedo_img: bpy.types.Image | None,
    normal_img: bpy.types.Image | None,
    orm_img: bpy.types.Image | None,
) -> None:
    """构建 100% 符合 glTF 2.0 官方导出器契约的 Albedo + Normal(OpenGL) + ORM 单贴图材质树。"""
    if mat.node_tree is None:
        mat.use_nodes = True
    nodes = mat.node_tree.nodes
    links = mat.node_tree.links
    nodes.clear()

    out_node = nodes.new("ShaderNodeOutputMaterial")
    bsdf = nodes.new("ShaderNodeBsdfPrincipled")
    links.new(bsdf.outputs["BSDF"], out_node.inputs["Surface"])

    if albedo_img is not None:
        albedo_img.colorspace_settings.name = 'sRGB'
        n_alb = nodes.new("ShaderNodeTexImage")
        n_alb.image = albedo_img
        links.new(n_alb.outputs["Color"], bsdf.inputs["Base Color"])
        if albedo_img.channels == 4 and "Alpha" in bsdf.inputs:
            links.new(n_alb.outputs["Alpha"], bsdf.inputs["Alpha"])

    if normal_img is not None:
        normal_img.colorspace_settings.name = 'Non-Color'
        n_nrm_tex = nodes.new("ShaderNodeTexImage")
        n_nrm_tex.image = normal_img
        n_nrm_map = nodes.new("ShaderNodeNormalMap")
        links.new(n_nrm_tex.outputs["Color"], n_nrm_map.inputs["Color"])
        links.new(n_nrm_map.outputs["Normal"], bsdf.inputs["Normal"])

    if orm_img is not None:
        orm_img.colorspace_settings.name = 'Non-Color'
        n_orm = nodes.new("ShaderNodeTexImage")
        n_orm.image = orm_img

        n_sep = nodes.new("ShaderNodeSeparateColor")
        n_sep.mode = 'RGB'
        links.new(n_orm.outputs["Color"], n_sep.inputs["Color"])
        links.new(n_sep.outputs["Green"], bsdf.inputs["Roughness"])
        links.new(n_sep.outputs["Blue"], bsdf.inputs["Metallic"])

        # 官方 io_scene_gltf2 约定：名为 "glTF Material Output" 的节点组输入端口 "Occlusion" 自动映射至 occlusionTexture
        gltf_ng = bpy.data.node_groups.get("glTF Material Output")
        if gltf_ng is None:
            gltf_ng = bpy.data.node_groups.new("glTF Material Output", "ShaderNodeTree")
            gltf_ng.interface.new_socket(name="Occlusion", in_out='INPUT', socket_type='NodeSocketFloat')
        n_gltf_out = nodes.new("ShaderNodeGroup")
        n_gltf_out.node_tree = gltf_ng
        links.new(n_sep.outputs["Red"], n_gltf_out.inputs["Occlusion"])
```

---

## 四、 二次元 / 风格化角色（NPR 三渲二）扩展规范

当项目角色采用二次元赛璐璐（Cel-Shading）或轻卡通风格时，在遵守上述材质槽收敛与 UV 规范的基础上，额外执行以下三项专业工艺：

### 1. 面部平滑法线球传递（消除侧光阴阳脸碎影）
二次元角色真实的鼻翼、眼窝与嘴角凹陷在平行光下会产生写实恐怖谷黑影。
* **标准工序**：在 `02_Work_Helpers/COL_Bake_Cages` 中创建一个包覆脸部前方的光滑椭球体 `PROXY_Face_NormalSphere`；在 `MSH_<Name>_Head` 上创建顶点组 `VG_Face_SmoothNormals`（脸颊与额头权重 `1.0`，鼻梁尖、唇缝、耳廓过渡至 `0.0`），挂载 `DATA_TRANSFER` 修改器传递自定义拆边法线（`CUSTOM_NORMAL`）：
  ```python
  def apply_anime_face_normal_transfer(head_obj: bpy.types.Object, proxy_sphere: bpy.types.Object, vg_name: str) -> None:
      """将平滑椭球法线投射至二次元面部顶点组，获得干净柔顺的赛璐璐侧脸二分光影。"""
      dt = head_obj.modifiers.new(name="NPR_FaceSmoothNormal", type='DATA_TRANSFER')
      dt.object = proxy_sphere
      dt.use_loop_data = True
      dt.data_types_loops = {'CUSTOM_NORMAL'}
      dt.loop_mapping = 'NEAREST_POLYNOR'
      if vg_name in head_obj.vertex_groups:
          dt.vertex_group = vg_name
      bpy.ops.object.select_all(action='DESELECT')
      bpy.context.view_layer.objects.active = head_obj
      head_obj.select_set(True)
      bpy.ops.object.modifier_apply(modifier=dt.name)
  ```
* 导出 `.glb` 时确保 `export_normals=True`，自定义平滑法线将 100% 无损带入 Godot 4！

### 2. 反转背面描边（Inverted-Hull Outline）粗细控制
若采用几何体背面法线外扩描边方案：
* 为网格第 2 个材质槽挂载纯色单面剔除材质 `MAT_<Subj>_Outline`（`use_backface_culling = True`）；
* 添加 `SOLIDIFY` 修改器：`thickness = -0.0018`（负值外翻）、`offset = 1.0`、`use_flip_normals = True`、`use_rim = False`、`material_offset = 1`；
* **描边权重控制**：绑定顶点组 `VG_Outline_Width`——外轮廓设为 `1.0`，眼睑边缘、鼻尖、唇线、手指缝设为 `0.0 ~ 0.25`，避免近景特写五官线条糊成黑团。

### 3. ILM 光照遮罩图与 Godot Shader 交接
* 二次元贴图组除手绘柔和体积底色的 `_albedo.png`（`sRGB`）外，可将高光阈值、阴影常驻区（下巴/锁骨投影）、边缘光遮罩与线条内描边打包为一张通道图 `tex_<domain>_<subject>_ilm.png`（`Non-Color`）；
* 在 Godot 4 侧将角色材质替换为 `src/assets/<bundle>/shaders/shd_<bundle>_toon.gdshader`（或公共 `src/assets/common/shaders/shd_common_toon.gdshader`，遵循 `R14` 资产规范），读取自定义顶点法线与 `_ilm` 通道实现硬边阶梯光影。
