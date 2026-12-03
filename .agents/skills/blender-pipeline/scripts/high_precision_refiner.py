#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""工业级高精度角色服饰与硬表面分件精加工器 (high_precision_refiner.py)。

核心能力：
1. BMesh 拓扑分析：自动识别开口边界边 (Boundary Edges) 与流形结构转折边 (Sharp Edges)，
   注入 Subdivision Crease (`crease_edge`) 与 Bevel Weight (`bevel_weight_edge`)，并仅平滑内部非边界顶点消除橘皮噪点。
2. 非破坏性高模修改器栈：
   HP_Weld ➔ HP_Solidify (NON_MANIFOLD 双面物理厚度) ➔ HP_MicroBevel (WEIGHT 限权微倒角 + MITER_ARC)
   ➔ HP_Subsurf (Catmull-Clark 细分 + PRESERVE_CORNERS) ➔ [可选] HP_MicroDisplace ➔ HP_WeightedNormal。
3. 顶点组分件剥离与素体遮挡剔除 (`--extract-vgroup` + `--occlude-base`)：
   从素体指定顶点组自动剥离生成贴合身体的独立服饰/护甲分件，并可选在素体内部顶点自动挂载 `MASK` 修改器防动作穿模。

调用示例：
  Blender --background char.blend \
    --python .agents/skills/blender-pipeline/scripts/high_precision_refiner.py -- \
    --target MSH_Hero_Body --extract-vgroup Jacket_Zone --occlude-base --thickness 0.004 --save
"""

from __future__ import annotations

import argparse
import math
import sys
import bpy
import bmesh


REFINE_CONFIG: dict = {
    "sharp_angle_deg": 35.0,
    "boundary_crease": 0.85,
    "sharp_edge_crease": 0.75,
    "interior_smooth_factor": 0.35,
    "add_thickness": True,
    "thickness_val": 0.004,
    "bevel_width": 0.0012,
    "bevel_segments": 3,
    "subdiv_levels_viewport": 2,
    "subdiv_levels_render": 3,
    "add_micro_displace": False,
    "displace_strength": 0.0005,
    "displace_noise_scale": 0.015,
    "displace_vgroup": "",
}


def ensure_object_mode() -> None:
    if bpy.context.active_object and bpy.context.active_object.mode != 'OBJECT':
        bpy.ops.object.mode_set(mode='OBJECT')


def _get_or_create_edge_float_layer(bm: bmesh.types.BMesh, attr_name: str, legacy_layer_attr: str):
    """兼容 Blender 4.x/5.x 泛型浮点属性层与旧版层。"""
    layer = bm.edges.layers.float.get(attr_name)
    if layer is not None:
        return layer
    if hasattr(bm.edges.layers, legacy_layer_attr):
        return getattr(bm.edges.layers, legacy_layer_attr).verify()
    return bm.edges.layers.float.new(attr_name)


def inject_precision_creases_and_seams(obj: bpy.types.Object, config: dict | None = None) -> tuple[int, int]:
    """扫描网格开口边界与转折硬边注入折痕/倒角权重，并平滑内部顶点消除表面噪点。"""
    cfg = {**REFINE_CONFIG, **(config or {})}
    mesh = obj.data
    bm = bmesh.new()
    bm.from_mesh(mesh)

    crease_layer = _get_or_create_edge_float_layer(bm, "crease_edge", "crease")
    bevel_layer = _get_or_create_edge_float_layer(bm, "bevel_weight_edge", "bevel_weight")

    angle_rad = math.radians(cfg["sharp_angle_deg"])
    boundary_count = 0
    sharp_count = 0

    for edge in bm.edges:
        if edge.is_boundary:
            edge[crease_layer] = cfg["boundary_crease"]
            edge[bevel_layer] = 1.0
            edge.smooth = False
            boundary_count += 1
        elif edge.is_manifold:
            if edge.calc_face_angle(0.0) >= angle_rad:
                edge[crease_layer] = cfg["sharp_edge_crease"]
                edge[bevel_layer] = 0.8
                edge.smooth = False
                sharp_count += 1
            else:
                edge.smooth = True

    interior_verts = [v for v in bm.verts if not v.is_boundary]
    if interior_verts and cfg.get("interior_smooth_factor", 0.0) > 0.0:
        bmesh.ops.smooth_vert(
            bm,
            verts=interior_verts,
            factor=cfg["interior_smooth_factor"],
            use_axis_x=True,
            use_axis_y=True,
            use_axis_z=True,
        )

    for face in bm.faces:
        face.smooth = True

    bm.to_mesh(mesh)
    bm.free()
    mesh.update()
    print(f"[Refiner] '{obj.name}': 已锁定 {boundary_count} 条边界边与 {sharp_count} 条结构折边。")
    return boundary_count, sharp_count


def build_high_poly_modifier_stack(obj: bpy.types.Object, config: dict | None = None) -> None:
    """挂载非破坏性高精度修改器栈 (Weld -> Solidify -> Bevel -> Subsurf -> [Displace] -> WeightedNormal)。"""
    cfg = {**REFINE_CONFIG, **(config or {})}

    for mod_name in (
        "HP_Weld",
        "HP_Solidify",
        "HP_MicroBevel",
        "HP_Subsurf",
        "HP_MicroDisplace",
        "HP_WeightedNormal",
    ):
        if mod_name in obj.modifiers:
            obj.modifiers.remove(obj.modifiers[mod_name])

    weld = obj.modifiers.new(name="HP_Weld", type='WELD')
    weld.merge_threshold = 0.0001

    if cfg["add_thickness"]:
        solid = obj.modifiers.new(name="HP_Solidify", type='SOLIDIFY')
        solid.solidify_mode = 'NON_MANIFOLD'
        solid.thickness = cfg["thickness_val"]
        solid.offset = 0.0
        solid.use_rim = True
        solid.bevel_convex = 0.5

    bevel = obj.modifiers.new(name="HP_MicroBevel", type='BEVEL')
    bevel.limit_method = 'WEIGHT'
    bevel.width = cfg["bevel_width"]
    bevel.segments = cfg["bevel_segments"]
    bevel.profile = 0.7
    bevel.miter_outer = 'MITER_ARC'
    bevel.use_clamp_overlap = True

    subsurf = obj.modifiers.new(name="HP_Subsurf", type='SUBSURF')
    subsurf.subdivision_type = 'CATMULL_CLARK'
    subsurf.levels = cfg["subdiv_levels_viewport"]
    subsurf.render_levels = cfg["subdiv_levels_render"]
    subsurf.use_creases = True
    subsurf.boundary_smooth = 'PRESERVE_CORNERS'

    if cfg.get("add_micro_displace") and abs(cfg.get("displace_strength", 0.0)) > 1e-6:
        tex_name = f"Tex_MicroGrain_{obj.name}"
        grain_tex = bpy.data.textures.get(tex_name) or bpy.data.textures.new(name=tex_name, type='VORONOI')
        if hasattr(grain_tex, "noise_scale"):
            grain_tex.noise_scale = cfg.get("displace_noise_scale", 0.015)
        disp = obj.modifiers.new(name="HP_MicroDisplace", type='DISPLACE')
        disp.texture = grain_tex
        disp.strength = cfg["displace_strength"]
        disp.mid_level = 0.5
        if cfg.get("displace_vgroup") and cfg["displace_vgroup"] in obj.vertex_groups:
            disp.vertex_group = cfg["displace_vgroup"]

    wn = obj.modifiers.new(name="HP_WeightedNormal", type='WEIGHTED_NORMAL')
    wn.mode = 'FACE_AREA_WITH_ANGLE'
    wn.weight = 50
    wn.keep_sharp = True


def attach_occlusion_mask_for_extracted_zone(
    base_obj: bpy.types.Object,
    source_vgroup_name: str,
    weight_threshold: float = 0.5,
) -> int:
    """在素体上识别完全位于服装覆盖区内部（收缩 1 环安全边界防止领口/袖口露缝）的顶点，挂载非破坏性 Mask 修改器。"""
    src_vg = base_obj.vertex_groups.get(source_vgroup_name)
    if src_vg is None:
        return 0

    src_idx = src_vg.index
    bm = bmesh.new()
    bm.from_mesh(base_obj.data)
    bm.verts.ensure_lookup_table()
    deform_layer = bm.verts.layers.deform.active
    if not deform_layer:
        bm.free()
        return 0

    in_zone = {v.index for v in bm.verts if src_idx in v[deform_layer] and v[deform_layer][src_idx] > weight_threshold}
    # 排除与区外顶点相邻的 1 环过渡顶点，保留领口/袖口安全内延搭接区
    safe_interior = [
        v.index
        for v in bm.verts
        if v.index in in_zone and all(e.other_vert(v).index in in_zone for e in v.link_edges)
    ]
    bm.free()

    if not safe_interior:
        return 0

    occ_vg_name = f"VG_Occluded_{source_vgroup_name}"
    occ_vg = base_obj.vertex_groups.get(occ_vg_name) or base_obj.vertex_groups.new(name=occ_vg_name)
    occ_vg.add(safe_interior, 1.0, 'REPLACE')

    mod_name = f"Mask_Cull_{source_vgroup_name}"
    mask_mod = base_obj.modifiers.get(mod_name) or base_obj.modifiers.new(name=mod_name, type='MASK')
    mask_mod.vertex_group = occ_vg_name
    mask_mod.invert_vertex_group = True
    print(f"[Occlusion] '{base_obj.name}': 已通过 '{mod_name}' 非破坏性剔除 {len(safe_interior)} 个被衣服遮挡的内部顶点。")
    return len(safe_interior)


def create_procedural_submesh_panel(
    base_obj: bpy.types.Object,
    vertex_group_name: str,
    panel_name: str = "MSH_Char_SubPanel",
    parent_obj: bpy.types.Object | None = None,
    target_col: bpy.types.Collection | None = None,
    surface_offset: float = 0.002,
    occlude_base: bool = False,
    config: dict | None = None,
) -> bpy.types.Object | None:
    """从角色素体的指定顶点组自动剥离生成贴合身体的独立服饰/护甲分件，保持正确的 Armature / 层级父节点。"""
    vg = base_obj.vertex_groups.get(vertex_group_name)
    if not vg:
        return None

    vg_idx = vg.index
    bm = bmesh.new()
    bm.from_mesh(base_obj.data)
    deform_layer = bm.verts.layers.deform.active
    if not deform_layer:
        bm.free()
        return None

    verts_to_keep = {v for v in bm.verts if vg_idx in v[deform_layer] and v[deform_layer][vg_idx] > 0.5}
    if not verts_to_keep:
        bm.free()
        return None

    verts_to_del = [v for v in bm.verts if v not in verts_to_keep]
    bmesh.ops.delete(bm, geom=verts_to_del, context='VERTS')

    new_mesh = bpy.data.meshes.new(name=f"{panel_name}_Mesh")
    bm.to_mesh(new_mesh)
    bm.free()

    panel_obj = bpy.data.objects.new(name=panel_name, object_data=new_mesh)
    panel_obj.matrix_world = base_obj.matrix_world.copy()

    col = target_col or (base_obj.users_collection[0] if base_obj.users_collection else bpy.context.scene.collection)
    col.objects.link(panel_obj)

    effective_parent = parent_obj or base_obj.parent
    if effective_parent is not None:
        bpy.context.view_layer.update()
        world_mat = panel_obj.matrix_world.copy()
        panel_obj.parent = effective_parent
        panel_obj.matrix_parent_inverse = effective_parent.matrix_world.inverted()
        panel_obj.matrix_world = world_mat

    sw = panel_obj.modifiers.new(name="Snap_To_Body", type='SHRINKWRAP')
    sw.target = base_obj
    sw.wrap_method = 'NEAREST_SURFACEPOINT'
    sw.offset = surface_offset

    inject_precision_creases_and_seams(panel_obj, config)
    build_high_poly_modifier_stack(panel_obj, config)

    if occlude_base:
        attach_occlusion_mask_for_extracted_zone(base_obj, vertex_group_name)

    return panel_obj


def parse_cli_args() -> argparse.Namespace:
    argv = sys.argv[sys.argv.index("--") + 1 :] if "--" in sys.argv else []
    parser = argparse.ArgumentParser(description="High-precision character garment & hard-surface sub-mesh refiner.")
    parser.add_argument("--target", default="", help="Target mesh object name (defaults to active_object)")
    parser.add_argument("--extract-vgroup", default="", help="Optional vertex group on target body to peel off as garment/armor")
    parser.add_argument("--occlude-base", action="store_true", help="Attach non-destructive MASK modifier on base body for extracted zone")
    parser.add_argument("--refine-target", action="store_true", help="Also inject creases & modifier stack directly on --target when extracting")
    parser.add_argument("--thickness", type=float, default=REFINE_CONFIG["thickness_val"], help="Solidify thickness (m)")
    parser.add_argument("--bevel-width", type=float, default=REFINE_CONFIG["bevel_width"], help="Micro-bevel width (m)")
    parser.add_argument("--displace-strength", type=float, default=0.0, help="Micro-displacement strength (m)")
    parser.add_argument("--save", action="store_true", help="Save blend file after refinement")
    return parser.parse_args(argv)


def main() -> None:
    args = parse_cli_args()
    obj = bpy.data.objects.get(args.target) if args.target else bpy.context.active_object
    if not obj or obj.type != 'MESH':
        raise RuntimeError("请通过 --target <MeshName> 指定有效的 MESH 对象！")

    ensure_object_mode()
    bpy.ops.object.select_all(action='DESELECT')
    bpy.context.view_layer.objects.active = obj
    obj.select_set(True)
    bpy.ops.object.transform_apply(location=False, rotation=True, scale=True)

    cfg = dict(REFINE_CONFIG)
    cfg["thickness_val"] = args.thickness
    cfg["bevel_width"] = args.bevel_width
    if args.displace_strength > 0.0:
        cfg["add_micro_displace"] = True
        cfg["displace_strength"] = args.displace_strength

    if args.extract_vgroup:
        if args.extract_vgroup not in obj.vertex_groups:
            raise RuntimeError(f"目标网格 '{obj.name}' 上不存在顶点组 '{args.extract_vgroup}'！")
        panel = create_procedural_submesh_panel(
            obj,
            args.extract_vgroup,
            panel_name=f"MSH_{obj.name.removeprefix('MSH_')}_{args.extract_vgroup}",
            occlude_base=args.occlude_base,
            config=cfg,
        )
        if panel:
            print(f"[Refiner] 已剥离独立高精度分件: {panel.name}")
        if args.refine_target:
            inject_precision_creases_and_seams(obj, cfg)
            build_high_poly_modifier_stack(obj, cfg)
    else:
        inject_precision_creases_and_seams(obj, cfg)
        build_high_poly_modifier_stack(obj, cfg)

    if args.save and bpy.data.filepath:
        bpy.ops.wm.save_mainfile()
    print(f"[Refiner] '{obj.name}' 精加工完成。")


if __name__ == "__main__":
    main()
