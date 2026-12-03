#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""工业级 Blender 3D 游戏资产 10 项全维度出库门禁审计器 (verify_blender_asset.py)。

覆盖出库七项硬性体检（扩展为 10 项自动化断言）：
1. 导出集合隔离审计 (`01_Export_Hierarchy` 零灯光/相机/布尔切割盒/参考高模泄漏)
2. 网格非空与拓扑健康度 (顶点数/面数、孤立无边顶点 Loose Verts、零面积退化面)
3. 变换与负缩放拦截 (拦截导致 glTF 法线翻转的负 Scale，警告未应用的缩放/旋转)
4. 场景图与 glTF 蒙皮直挂父节点审计 (蒙皮网格直接 parent 必须为 Armature，拦截中间 Empty 隔断)
5. UV 贴图完整性检查 (带材质导出网格必须含有效 UV 层)
6. 材质槽收敛预算与未烘焙程序节点拦截 (全身槽位上限检查，检测 glTF 会静默丢弃的 Noise/Pointiness/Bump 等节点)
7. 贴图色彩空间与外置文件落盘审计 (Normal/ORM 必为 Non-Color，Albedo 必为 sRGB，拦截未保存的内存生成图或断链路径)
8. 蒙皮权重与 4 骨骼上限审计 (零权重孤立点、单顶点 >4 根影响骨骼、权重未归一化、ShapeKeys 与生成类修改器冲突)
9. GLB 二进制头、内嵌 glTF JSON 泄漏扫描与 R14 资产命名字法校验 (`mdl_`/`skm_`、禁用词 `final`/`v1`)
10. 可选三视角透明底诊断渲染 (`--render-views`)

调用示例：
  Blender --background asset.blend \
    --python .agents/skills/blender-pipeline/scripts/verify_blender_asset.py -- \
    --output-dir renders --glb src/assets/shrine/models/skm_shrine_hero.glb [--render-views]
"""

from __future__ import annotations

import argparse
import json
import os
import re
import struct
import sys
import bpy
import bmesh
from mathutils import Vector

FORBIDDEN_R14_TOKENS = {"final", "new", "old", "copy", "tmp", "temp", "bak", "backup", "test"}
HELPER_OBJ_PREFIXES = ("HIGH_", "CAGE_", "CUT_", "PROTO_", "WGT_", "PROXY_")
HELPER_COL_PREFIXES = ("02_Work", "03_Studio", "COL_HighPoly", "COL_Bake", "COL_Boolean", "COL_Rig_Widgets")
UNBAKED_PROCEDURAL_NODE_TYPES = {
    "TEX_NOISE",
    "TEX_VORONOI",
    "TEX_MUSGRAVE",
    "TEX_WAVE",
    "TEX_MAGIC",
    "TEX_BRICK",
    "NEW_GEOMETRY",
    "BUMP",
}
GENERATIVE_MODIFIER_TYPES = {"MIRROR", "SOLIDIFY", "SUBSURF", "MULTIRES", "BEVEL", "BOOLEAN", "ARRAY", "WELD", "NODES"}


def parse_args() -> argparse.Namespace:
    argv = sys.argv[sys.argv.index("--") + 1 :] if "--" in sys.argv else []
    parser = argparse.ArgumentParser(description="10-point industrial gate verifier for Blender 3D game assets.")
    parser.add_argument("--output-dir", "--out-dir", dest="output_dir", default="", help="Directory for verify_report.json & diagnostic views")
    parser.add_argument("--glb", "--expected-glb", dest="expected_glb", default="", help="Exported .glb path to audit")
    parser.add_argument("--max-materials", type=int, default=6, help="Max allowed unique materials across export asset (default 6)")
    parser.add_argument("--render-views", action="store_true", help="Render Front/Side/Iso34 diagnostic PNGs")
    parser.add_argument("--strict", action="store_true", help="Treat warnings as gate-failing errors")
    return parser.parse_args(argv)


def resolve_export_scope() -> tuple[list[bpy.types.Object], bool, list[str], list[str]]:
    """锁定待审计的导出对象集合，并检查 01_Export_Hierarchy 是否混入非法辅助对象。"""
    errors: list[str] = []
    warnings: list[str] = []
    export_col = bpy.data.collections.get("01_Export_Hierarchy")

    if export_col is not None:
        objs = list(export_col.all_objects)
        for o in objs:
            if o.type in {"LIGHT", "CAMERA"}:
                errors.append(f"导出集合 '01_Export_Hierarchy' 内混入了灯光/相机 '{o.name}' ({o.type})，会污染 Godot 场景！")
            if o.name.startswith(HELPER_OBJ_PREFIXES) or o.name.endswith("_high"):
                errors.append(f"导出集合 '01_Export_Hierarchy' 内混入了工作辅助对象 '{o.name}'，请移入 '02_Work_Helpers'！")
        return objs, True, errors, warnings

    warnings.append("未检测到标准 '01_Export_Hierarchy' 集合，已回退扫描非隐藏集合对象（建议按 workspace_and_hierarchy_spec.md 建立三层集合隔离）。")
    excluded: set[bpy.types.Object] = set()
    for col in bpy.data.collections:
        if col.hide_render or col.name.startswith(HELPER_COL_PREFIXES):
            excluded.update(col.all_objects)

    objs = [
        o
        for o in bpy.data.objects
        if o not in excluded
        and not o.hide_render
        and not o.name.startswith((*HELPER_OBJ_PREFIXES, "__LookDev_", "Verify_"))
        and not o.name.endswith("_high")
    ]
    return objs, False, errors, warnings


def compute_scene_aabb(mesh_objs: list[bpy.types.Object]) -> dict:
    min_v = Vector((float("inf"), float("inf"), float("inf")))
    max_v = Vector((float("-inf"), float("-inf"), float("-inf")))
    for obj in mesh_objs:
        for corner in obj.bound_box:
            w = obj.matrix_world @ Vector(corner)
            min_v.x, min_v.y, min_v.z = min(min_v.x, w.x), min(min_v.y, w.y), min(min_v.z, w.z)
            max_v.x, max_v.y, max_v.z = max(max_v.x, w.x), max(max_v.y, w.y), max(max_v.z, w.z)
    size = max_v - min_v
    center = (min_v + max_v) * 0.5
    return {
        "min": [round(min_v.x, 4), round(min_v.y, 4), round(min_v.z, 4)],
        "max": [round(max_v.x, 4), round(max_v.y, 4), round(max_v.z, 4)],
        "size": [round(size.x, 4), round(size.y, 4), round(size.z, 4)],
        "center": [round(center.x, 4), round(center.y, 4), round(center.z, 4)],
    }


def _classify_image_usage(mat: bpy.types.Material, tex_node: bpy.types.Node) -> set[str]:
    """追踪 ShaderNodeTexImage 输出最终流入了 Principled BSDF / glTF Material Output 的哪些语义通道。"""
    usages: set[str] = set()
    if mat.node_tree is None:
        return usages

    # BFS 沿节点连线向下游搜索最多 6 层
    queue = [(link.to_node, link.to_socket.name, 0) for out in tex_node.outputs for link in out.links]
    visited: set[tuple[str, str]] = set()
    while queue:
        node, sock_name, depth = queue.pop(0)
        key = (node.name, sock_name)
        if key in visited or depth > 6:
            continue
        visited.add(key)

        if node.type == "BSDF_PRINCIPLED":
            if sock_name in {"Base Color", "Emission Color", "Emission"}:
                usages.add("SRGB_COLOR")
            elif sock_name in {"Metallic", "Roughness", "Normal", "Alpha", "Subsurface Weight"}:
                usages.add("NON_COLOR_DATA")
        elif node.type == "NORMAL_MAP":
            usages.add("NON_COLOR_DATA")
        elif node.type == "GROUP" and node.node_tree and node.node_tree.name == "glTF Material Output":
            if sock_name == "Occlusion":
                usages.add("NON_COLOR_DATA")
        else:
            for out in node.outputs:
                for lk in out.links:
                    queue.append((lk.to_node, lk.to_socket.name, depth + 1))
    return usages


def audit_materials_and_textures(
    used_materials: set[bpy.types.Material],
    max_materials: int,
    errors: list[str],
    warnings: list[str],
) -> dict:
    if len(used_materials) > max_materials:
        warnings.append(
            f"导出资产共使用了 {len(used_materials)} 个独立材质球（超出推荐预算上限 {max_materials}），"
            "会导致过多 Draw Calls，请按 uv_baking_and_pbr_npr_textures.md 合并 UV 与 ORM 贴图集。"
        )

    checked_images: set[str] = set()
    unbaked_procedural_mats: list[str] = []

    for mat in sorted(used_materials, key=lambda m: m.name):
        if mat.name.endswith((".001", ".002", ".003")):
            warnings.append(f"材质 '{mat.name}' 带有重复数字后缀 (.00x)，疑似残留重复材质副本。")
        if mat.node_tree is None:
            warnings.append(f"材质 '{mat.name}' 未初始化节点树。")
            continue

        nodes = mat.node_tree.nodes
        if not any(n.type == "BSDF_PRINCIPLED" for n in nodes):
            warnings.append(f"材质 '{mat.name}' 未包含标准 Principled BSDF 节点，导出 glTF 可能退化。")

        proc_types = sorted({n.type for n in nodes if n.type in UNBAKED_PROCEDURAL_NODE_TYPES})
        if proc_types:
            unbaked_procedural_mats.append(f"{mat.name}({','.join(proc_types)})")

        for n in nodes:
            if n.type != "TEX_IMAGE":
                continue
            img = n.image
            if img is None:
                errors.append(f"材质 '{mat.name}' 的图像节点 '{n.name}' 未绑定任何图片 (Empty Image Texture)。")
                continue

            checked_images.add(img.name)
            cs = img.colorspace_settings.name
            usages = _classify_image_usage(mat, n)
            lower_name = img.name.lower() + " " + (img.filepath or "").lower()

            # 校验色彩空间契约
            is_data_map = "NON_COLOR_DATA" in usages or any(
                k in lower_name for k in ("_normal", "_nrm", "_orm", "_rough", "_metal", "_ao", "_ilm")
            )
            is_color_map = "SRGB_COLOR" in usages and not is_data_map

            if is_data_map and "NON_COLOR_DATA" in usages and "SRGB_COLOR" not in usages and cs != "Non-Color":
                errors.append(
                    f"材质 '{mat.name}' 的数据贴图 '{img.name}' (法线/ORM/粗糙度/金属度) 色彩空间误设为 '{cs}'，必须设为 'Non-Color'！"
                )
            elif is_color_map and cs == "Non-Color":
                warnings.append(f"材质 '{mat.name}' 的漫反射/自发光贴图 '{img.name}' 色彩空间设为 'Non-Color'，通常应为 'sRGB'。")

            # 校验图片是否已落盘或已封包（防止仅存在于 Blender 内存中的烘焙临时图在重开或外部引用时丢失）
            if img.packed_file is None:
                raw_path = img.filepath or img.filepath_raw
                if not raw_path:
                    errors.append(
                        f"贴图 '{img.name}' (材质 '{mat.name}') 仅存在于内存缓冲中，既未保存到磁盘也未 Pack，请先落盘至 04_textures/！"
                    )
                else:
                    abs_img_path = bpy.path.abspath(raw_path)
                    if not os.path.isfile(abs_img_path):
                        errors.append(f"贴图 '{img.name}' 磁盘文件缺失断链: {abs_img_path}")
                    elif bpy.data.filepath and not raw_path.startswith("//"):
                        warnings.append(f"贴图 '{img.name}' 使用了绝对路径 '{raw_path}'，建议执行 Make Paths Relative 转为 '//' 相对路径。")

    if unbaked_procedural_mats:
        warnings.append(
            f"检测到未烘焙的 Blender 程序化材质节点 {unbaked_procedural_mats} —— glTF 2.0 导出器会直接丢弃它们！"
            "请运行 scripts/bake_and_pack_orm.py 烘焙为 Albedo + Normal + ORM 贴图。"
        )

    return {
        "unique_export_materials": len(used_materials),
        "material_names": [m.name for m in sorted(used_materials, key=lambda x: x.name)],
        "referenced_image_count": len(checked_images),
        "unbaked_procedural_materials": unbaked_procedural_mats,
    }


def audit_export_scene(max_materials: int) -> tuple[dict, list[str], list[str]]:
    export_objs, has_export_col, errors, warnings = resolve_export_scope()
    mesh_objs = [o for o in export_objs if o.type == "MESH"]
    arm_objs = [o for o in export_objs if o.type == "ARMATURE"]

    if not mesh_objs:
        errors.append("导出范围内不存在任何 MESH 网格对象。")
        return {}, errors, warnings

    total_verts = 0
    total_faces = 0
    total_tris = 0
    zero_area_faces = 0
    loose_verts = 0
    unweighted_verts_total = 0
    over_4_bone_verts_total = 0
    unnormalized_verts_total = 0
    used_materials: set[bpy.types.Material] = set()

    for obj in mesh_objs:
        mesh = obj.data
        total_verts += len(mesh.vertices)
        total_faces += len(mesh.polygons)
        total_tris += sum(max(0, len(p.vertices) - 2) for p in mesh.polygons)

        # 1. Transform 缩放与旋转审计
        sx, sy, sz = obj.scale
        if sx < 0 or sy < 0 or sz < 0:
            errors.append(f"网格 '{obj.name}' 存在负缩放 ({sx:.3f}, {sy:.3f}, {sz:.3f})，会导致导出 glTF 法线翻转穿孔！")
        elif abs(sx - 1.0) > 1e-2 or abs(sy - 1.0) > 1e-2 or abs(sz - 1.0) > 1e-2:
            warnings.append(f"网格 '{obj.name}' 存在未应用的缩放 ({sx:.3f}, {sy:.3f}, {sz:.3f})，请执行 transform_apply。")

        # 2. 材质槽收集与空槽检查
        if len(obj.material_slots) == 0:
            warnings.append(f"网格 '{obj.name}' 未分配任何材质。")
        for slot in obj.material_slots:
            if slot.material is None:
                errors.append(f"网格 '{obj.name}' 存在空材质槽 (Empty Material Slot)。")
            else:
                used_materials.add(slot.material)

        # 3. UV 层存在性检查（若使用了带贴图的材质则必选 UV）
        has_tex_mat = any(
            s.material and s.material.node_tree and any(n.type == "TEX_IMAGE" for n in s.material.node_tree.nodes)
            for s in obj.material_slots
        )
        if len(mesh.uv_layers) == 0:
            if has_tex_mat:
                errors.append(f"网格 '{obj.name}' 挂载了图像贴图材质但没有任何 UV 层 (uv_layers 为空)！")
            else:
                warnings.append(f"网格 '{obj.name}' 尚未拆分 UV 层 (uv_layers 为空)。")

        # 4. Shape Keys 与生成类修改器冲突检查
        if mesh.shape_keys and len(mesh.shape_keys.key_blocks) > 1:
            gen_mods = [m.name for m in obj.modifiers if m.type in GENERATIVE_MODIFIER_TYPES]
            if gen_mods:
                errors.append(
                    f"含面部/表情形态键 (Shape Keys) 的网格 '{obj.name}' 同时挂载了生成类修改器 {gen_mods}，"
                    "Blender 无法在导出时自动应用它们，请在制作 Shape Keys 前预先塌陷修改器！"
                )

        # 5. BMesh 拓扑健康度检查
        bm = bmesh.new()
        bm.from_mesh(mesh)
        for v in bm.verts:
            if len(v.link_edges) == 0:
                loose_verts += 1
        for f in bm.faces:
            if f.calc_area() < 1e-9:
                zero_area_faces += 1
        bm.free()

        # 6. 蒙皮父子关系、零权重、4骨骼上限与归一化审计
        arm_mods = [m for m in obj.modifiers if m.type == "ARMATURE" and m.object is not None]
        if arm_mods:
            arm_target = arm_mods[0].object
            if obj.parent != arm_target:
                errors.append(
                    f"蒙皮网格 '{obj.name}' 的直接父节点为 '{obj.parent.name if obj.parent else None}' 而非骨架 '{arm_target.name}'！"
                    "这违反 glTF 2.0 与 Godot Skeleton3D 契约，请将蒙皮网格直接 parent 到 Armature（用子集合分类而非 Empty 分组）。"
                )

            deform_bones = {b.name for b in arm_target.data.bones if b.use_deform}
            valid_vg_indices = {vg.index for vg in obj.vertex_groups if vg.name in deform_bones}
            unweighted = 0
            over_4 = 0
            unnorm = 0
            for v in mesh.vertices:
                weights = [g.weight for g in v.groups if g.group in valid_vg_indices and g.weight > 1e-4]
                w_sum = sum(weights)
                if w_sum < 1e-4:
                    unweighted += 1
                else:
                    if len(weights) > 4:
                        over_4 += 1
                    if abs(w_sum - 1.0) > 0.02:
                        unnorm += 1

            unweighted_verts_total += unweighted
            over_4_bone_verts_total += over_4
            unnormalized_verts_total += unnorm

            if unweighted > 0:
                errors.append(f"蒙皮网格 '{obj.name}' 存在 {unweighted} 个 0 权重孤立顶点，动画时必产生原点拉扯破面！")
            if over_4 > 0:
                warnings.append(
                    f"蒙皮网格 '{obj.name}' 有 {over_4} 个顶点受超过 4 根骨骼影响，进游戏引擎会被截断，请执行 Limit Total = 4。"
                )
            if unnorm > 0:
                warnings.append(f"蒙皮网格 '{obj.name}' 有 {unnorm} 个顶点骨骼权重总和未归一化至 1.0，请执行 Normalize All。")

    if loose_verts > 0:
        warnings.append(f"检测到 {loose_verts} 个孤立无边废点 (Loose Vertices)。")
    if zero_area_faces > 0:
        warnings.append(f"检测到 {zero_area_faces} 个零面积退化面 (Zero-Area Faces)。")

    # 7. 骨架缩放与 NLA 动作审计
    armature_summary = []
    for arm in arm_objs:
        ax, ay, az = arm.scale
        if abs(ax - 1.0) > 1e-3 or abs(ay - 1.0) > 1e-3 or abs(az - 1.0) > 1e-3:
            errors.append(f"骨架 '{arm.name}' 存在未应用的缩放 ({ax:.3f}, {ay:.3f}, {az:.3f})，会导致导出动画位移畸变！")
        nla_tracks = [t.name for t in arm.animation_data.nla_tracks] if (arm.animation_data and arm.animation_data.nla_tracks) else []
        armature_summary.append(
            {
                "name": arm.name,
                "bone_count": len(arm.data.bones),
                "deform_bone_count": sum(1 for b in arm.data.bones if b.use_deform),
                "nla_tracks": nla_tracks,
            }
        )
        if not nla_tracks and len(bpy.data.actions) == 0:
            warnings.append(f"骨架 '{arm.name}' 尚未压入任何 NLA 轨道或 Action。")

    # 8. 场景层级与命名字法检查
    def _depth(o: bpy.types.Object) -> int:
        d, cur = 0, o.parent
        while cur is not None and d < 32:
            d += 1
            cur = cur.parent
        return d

    max_depth = max((_depth(o) for o in export_objs), default=0)
    unparented_meshes = [m.name for m in mesh_objs if m.parent is None]
    raw_prefixes = ("Cube", "Cylinder", "Sphere", "Cone", "Plane", "Torus", "Icosphere")
    raw_named = [m.name for m in mesh_objs if m.name.startswith(raw_prefixes) or re.search(r"\.\d{3}$", m.name)]

    if len(mesh_objs) >= 2 and len(unparented_meshes) == len(mesh_objs):
        warnings.append(
            f"导出层级完全扁平 ({len(unparented_meshes)}/{len(mesh_objs)} 个 MESH 无父节点)，请构建 ROOT_* -> ARM_*/GRP_*/PIVOT_* -> MSH_* 场景树。"
        )
    if raw_named:
        warnings.append(f"检测到裸几何体名或残留 '.00x' 后缀网格: {raw_named[:6]}，请统一使用 MSH_<Subj>_<Part> 语义命名。")

    mat_audit = audit_materials_and_textures(used_materials, max_materials, errors, warnings)
    aabb = compute_scene_aabb(mesh_objs)

    stats = {
        "blender_version": bpy.app.version_string,
        "has_export_collection": has_export_col,
        "mesh_object_count": len(mesh_objs),
        "total_vertices": total_verts,
        "total_polygons": total_faces,
        "total_triangles": total_tris,
        "zero_area_faces": zero_area_faces,
        "loose_vertices": loose_verts,
        "unweighted_skinned_vertices": unweighted_verts_total,
        "over_4_bone_vertices": over_4_bone_verts_total,
        "unnormalized_weight_vertices": unnormalized_verts_total,
        "materials": mat_audit,
        "armatures": armature_summary,
        "hierarchy": {
            "max_depth": max_depth,
            "unparented_mesh_count": len(unparented_meshes),
            "collections": [c.name for c in bpy.data.collections],
        },
        "aabb": aabb,
    }
    return stats, errors, warnings


def verify_glb_and_r14_contract(
    glb_path: str,
    has_armature: bool,
    errors: list[str],
    warnings: list[str],
) -> dict:
    if not glb_path:
        return {"checked": False}
    if not os.path.isfile(glb_path):
        errors.append(f"期望导出的 GLB 文件不存在: {glb_path}")
        return {"checked": True, "exists": False, "path": glb_path}

    # 1. R14 文件命名字法校验
    filename = os.path.basename(glb_path)
    stem, ext = os.path.splitext(filename)
    if ext != ".glb":
        warnings.append(f"导出文件扩展名为 '{ext}'，项目规范要求统一使用二进制 '.glb'。")
    if not re.match(r"^[a-z][a-z0-9]*(_[a-z0-9]+)*$", stem):
        warnings.append(f"GLB 主干名 '{stem}' 不符合 R14 全小写 snake_case 规范（严禁大写、连字符或多余点号）。")
    tokens = set(stem.split("_"))
    bad_tokens = tokens & FORBIDDEN_R14_TOKENS or {t for t in tokens if re.match(r"^v\d+$", t)}
    if bad_tokens:
        errors.append(f"GLB 主干名 '{stem}' 包含 R14 严禁的版本/临时禁用词: {sorted(bad_tokens)}！")
    if has_armature and stem.startswith("mdl_"):
        warnings.append(f"带骨骼角色资产 '{stem}.glb' 使用了静态前缀 'mdl_'，按 R14 规范应使用 'skm_'。")
    elif not has_armature and stem.startswith("skm_"):
        warnings.append(f"无骨骼静态资产 '{stem}.glb' 使用了骨骼前缀 'skm_'，按 R14 规范应使用 'mdl_'。")

    # 2. 二进制头与内嵌 glTF 2.0 JSON 结构审计
    size_bytes = os.path.getsize(glb_path)
    if size_bytes < 128:
        errors.append(f"GLB 文件体积异常过小 ({size_bytes} bytes): {glb_path}")
        return {"checked": True, "exists": True, "size_bytes": size_bytes}

    gltf_summary: dict = {}
    with open(glb_path, "rb") as f:
        magic, version, _ = struct.unpack("<III", f.read(12))
        if magic != 0x46546C67 or version != 2:
            errors.append(f"GLB 魔数头校验失败 (magic={hex(magic)}, version={version}): {glb_path}")
            return {"checked": True, "exists": True, "size_bytes": size_bytes}

        chunk_len, chunk_type = struct.unpack("<II", f.read(8))
        if chunk_type == 0x4E4F534A:  # 'JSON'
            gltf_doc = json.loads(f.read(chunk_len).decode("utf-8"))
            cams = gltf_doc.get("cameras", [])
            lights = gltf_doc.get("extensions", {}).get("KHR_lights_punctual", {}).get("lights", [])
            if cams:
                errors.append(f"GLB 内嵌了 {len(cams)} 个预览相机节点，违反纯净资产导出契约！")
            if lights:
                errors.append(f"GLB 内嵌了 {len(lights)} 个预览灯光 (KHR_lights_punctual)，会严重污染 Godot 关卡光照！")

            gltf_summary = {
                "meshes": len(gltf_doc.get("meshes", [])),
                "materials": len(gltf_doc.get("materials", [])),
                "textures": len(gltf_doc.get("textures", [])),
                "images": len(gltf_doc.get("images", [])),
                "skins": len(gltf_doc.get("skins", [])),
                "animations": [a.get("name", "") for a in gltf_doc.get("animations", [])],
            }

    return {
        "checked": True,
        "exists": True,
        "path": glb_path,
        "size_bytes": size_bytes,
        "gltf_version": version,
        "gltf_contents": gltf_summary,
    }


def render_diagnostic_views(output_dir: str, aabb: dict) -> list[str]:
    """使用 Pure Data API 架设临时光源与三视角相机输出透明底诊断图。"""
    os.makedirs(output_dir, exist_ok=True)
    center = Vector(aabb["center"])
    size = Vector(aabb["size"])
    dist = max(size.x, size.y, size.z, 0.5) * 1.85

    diag_col = bpy.data.collections.new("Verify_TempDiag")
    bpy.context.scene.collection.children.link(diag_col)

    for arm in (o for o in bpy.data.objects if o.type == "ARMATURE"):
        if arm.animation_data and arm.animation_data.nla_tracks:
            tracks = list(arm.animation_data.nla_tracks)
            chosen = next((t for t in tracks if "idle" in t.name.lower()), tracks[0])
            for t in tracks:
                t.mute = t != chosen

    if len(bpy.data.lights) == 0:
        sun_data = bpy.data.lights.new("Verify_Sun", type="SUN")
        sun_data.energy = 3.0
        sun_obj = bpy.data.objects.new("Verify_Sun", sun_data)
        sun_obj.location = (center.x - dist, center.y - dist, center.z + dist)
        sun_obj.rotation_euler = (center - sun_obj.location).to_track_quat("-Z", "Y").to_euler()
        diag_col.objects.link(sun_obj)

    cam_data = bpy.data.cameras.new("Verify_Diag_Camera")
    cam_data.lens = 50
    cam_data.clip_end = max(500.0, dist * 5.0)
    cam_obj = bpy.data.objects.new("Verify_Diag_Camera", cam_data)
    diag_col.objects.link(cam_obj)

    scene = bpy.context.scene
    avail_engines = {e.identifier for e in bpy.types.RenderSettings.bl_rna.properties["engine"].enum_items}
    for eng in ("BLENDER_EEVEE", "BLENDER_EEVEE_NEXT", "CYCLES"):
        if eng in avail_engines:
            scene.render.engine = eng
            break
    scene.camera = cam_obj
    scene.render.resolution_x = 768
    scene.render.resolution_y = 768
    scene.render.film_transparent = True

    views = [
        ("verify_front.png", Vector((center.x, center.y - dist, center.z + size.z * 0.08))),
        ("verify_side.png", Vector((center.x + dist, center.y, center.z + size.z * 0.08))),
        ("verify_iso34.png", Vector((center.x - dist * 0.68, center.y - dist * 0.78, center.z + dist * 0.32))),
    ]
    rendered = []
    for fname, pos in views:
        cam_obj.location = pos
        cam_obj.rotation_euler = (center - pos).to_track_quat("-Z", "Y").to_euler()
        out_path = os.path.join(output_dir, fname)
        scene.render.filepath = out_path
        bpy.ops.render.render(write_still=True)
        rendered.append(out_path)
    return rendered


def main() -> None:
    args = parse_args()
    stats, errors, warnings = audit_export_scene(args.max_materials)
    has_arm = bool(stats.get("armatures"))
    glb_info = verify_glb_and_r14_contract(args.expected_glb, has_arm, errors, warnings)

    if args.strict and warnings:
        errors.extend([f"[Strict] {w}" for w in warnings])

    rendered_views = []
    if args.render_views and args.output_dir and stats.get("aabb"):
        rendered_views = render_diagnostic_views(args.output_dir, stats["aabb"])

    passed = len(errors) == 0
    report = {
        "passed": passed,
        "error_count": len(errors),
        "warning_count": len(warnings),
        "errors": errors,
        "warnings": warnings,
        "stats": stats,
        "glb_verification": glb_info,
        "diagnostic_renders": rendered_views,
    }

    if args.output_dir:
        os.makedirs(args.output_dir, exist_ok=True)
        report_path = os.path.join(args.output_dir, "verify_report.json")
        with open(report_path, "w", encoding="utf-8") as f:
            json.dump(report, f, ensure_ascii=False, indent=2)
        print(f"📋 质检报告已落盘: {report_path}")

    print("========================================================")
    print("🔍 [Blender-Pipeline] 10 项出库门禁审计摘要:")
    print(
        f"   - 导出网格: {stats.get('mesh_object_count', 0)} | 顶点: {stats.get('total_vertices', 0)} "
        f"| 四边/多边面: {stats.get('total_polygons', 0)} | 三角面: {stats.get('total_triangles', 0)}"
    )
    if stats.get("materials"):
        m_info = stats["materials"]
        print(f"   - 材质槽数: {m_info['unique_export_materials']} ({m_info['material_names']}) | 外置/内嵌贴图: {m_info['referenced_image_count']}")
    if stats.get("aabb"):
        print(f"   - 世界包围盒尺寸 (X, Y, Z): {stats['aabb']['size']} m | 接地最低点 Z_min={stats['aabb']['min'][2]} m")
    for arm in stats.get("armatures", []):
        print(f"   - 骨架 '{arm['name']}': 变形骨 {arm['deform_bone_count']}/{arm['bone_count']} | NLA 轨道: {arm['nla_tracks']}")
    if glb_info.get("checked") and glb_info.get("gltf_contents"):
        gc = glb_info["gltf_contents"]
        print(
            f"   - GLB 内容 ({glb_info['size_bytes']} B): meshes={gc['meshes']}, mats={gc['materials']}, "
            f"images={gc['images']}, skins={gc['skins']}, anims={gc['animations']}"
        )
    for w in warnings:
        print(f"   ⚠️  WARN : {w}")
    for e in errors:
        print(f"   ❌ ERROR: {e}")
    print("========================================================")

    if not passed:
        print("🚫 [BLENDER_GATE_FAIL] 3D 资产未通过出库质量门禁，请按上方 ERROR 逐项修复！")
        sys.exit(1)
    print("✅ [BLENDER_GATE_PASS] 3D 资产全部结构、材质色彩空间、蒙皮与 GLB 断言通过！")


if __name__ == "__main__":
    main()
