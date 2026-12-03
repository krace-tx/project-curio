#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""工业级 Blender 资产摄影棚 LookDev 三视图预览卡合成器 (render_lookdev_card.py)。

特性：
1. 严格遵循集合级渲染隔离：仅渲染 `01_Export_Hierarchy`（或非隐藏工作集合）中的有效网格，
   绝不把 `02_Work_Helpers` 里的百万面参考高模、布尔切割器或 Rigify 控制器拍进预览图！
2. 纯 `bpy.data` / `bmesh` 临时摄影棚构建（零 `bpy.ops` 上下文污染、零 Blender 5.x `use_nodes` 废弃警告，且不修改原 `.blend`）。
3. 自动静音多余 NLA 轨道，架设正交相机渲染 `Front + Side + Iso34` 并横向拼接为 1920x640 的 `<name>_lookdev_card.png`。

调用示例：
  Blender --background asset.blend \
    --python .agents/skills/blender-pipeline/scripts/render_lookdev_card.py -- \
    --out-dir renders --name skm_battle_hero
"""

from __future__ import annotations

import argparse
import math
import os
import sys
import bpy
import bmesh
from mathutils import Vector


def parse_args() -> argparse.Namespace:
    argv = sys.argv[sys.argv.index("--") + 1 :] if "--" in sys.argv else []
    parser = argparse.ArgumentParser(description="Render 3-view LookDev studio contact card.")
    parser.add_argument("--out-dir", "--output-dir", dest="out_dir", default="", help="Output directory for PNG renders")
    parser.add_argument("--name", "--asset-name", dest="name", default="asset", help="Asset stem name")
    parser.add_argument("--res", "--resolution", dest="res", type=int, default=640, help="Tile resolution (default 640 -> 1920x640)")
    return parser.parse_args(argv)


def collect_export_render_meshes() -> list[bpy.types.Object]:
    """仅筛选实际导出的可见网格，严格剔除 02_Work_Helpers / 03_Studio_LookDev 等隐藏辅助集合中的高模与切割盒。"""
    hidden_objs: set[bpy.types.Object] = set()
    helper_prefixes = ("02_Work", "03_Studio", "COL_HighPoly", "COL_Bake", "COL_Boolean", "COL_Rig_Widgets")
    helper_obj_prefixes = ("HIGH_", "CAGE_", "CUT_", "PROTO_", "WGT_", "PROXY_", "__LookDev_", "Verify_")

    for col in bpy.data.collections:
        if col.hide_render or col.name.startswith(helper_prefixes):
            hidden_objs.update(col.all_objects)
        elif col != bpy.data.collections.get("01_Export_Hierarchy"):
            # 若不在导出集合但本身未隐藏，保留以兼容简单场景
            pass

    export_col = bpy.data.collections.get("01_Export_Hierarchy")
    if export_col is not None:
        # 临时隐藏非导出集合，防止渲染时穿透重叠
        export_set = set(export_col.all_objects)
        for obj in bpy.data.objects:
            if obj not in export_set and obj.type == 'MESH':
                obj.hide_render = True
        candidates = [o for o in export_col.all_objects if o.type == 'MESH' and not o.hide_render]
    else:
        for obj in hidden_objs:
            obj.hide_render = True
        candidates = [
            o for o in bpy.data.objects
            if o.type == 'MESH' and o not in hidden_objs and not o.hide_render and not o.name.startswith(helper_obj_prefixes)
        ]
    return candidates


def mute_extra_nla_tracks() -> None:
    """若角色含多条 NLA 动作轨，仅保留 Idle（或首条轨道）激活，防止多动作叠加扭曲。"""
    for arm in (o for o in bpy.data.objects if o.type == 'ARMATURE'):
        if arm.animation_data and arm.animation_data.nla_tracks:
            tracks = list(arm.animation_data.nla_tracks)
            chosen = tracks[0]
            for t in tracks:
                if "idle" in t.name.lower():
                    chosen = t
                    break
            for t in tracks:
                t.mute = (t != chosen)


def compute_scene_aabb(mesh_objects: list[bpy.types.Object]) -> tuple[Vector, Vector]:
    min_co = Vector((1e9, 1e9, 1e9))
    max_co = Vector((-1e9, -1e9, -1e9))
    for obj in mesh_objects:
        for corner in obj.bound_box:
            w = obj.matrix_world @ Vector(corner)
            min_co.x = min(min_co.x, w.x)
            min_co.y = min(min_co.y, w.y)
            min_co.z = min(min_co.z, w.z)
            max_co.x = max(max_co.x, w.x)
            max_co.y = max(max_co.y, w.y)
            max_co.z = max(max_co.z, w.z)
    return min_co, max_co


def setup_studio_environment(
    studio_col: bpy.types.Collection,
    center: Vector,
    max_span: float,
    min_z: float,
) -> None:
    """使用 Pure Data API / BMesh 构建标准无影棚背景、接触阴影底盘与三点布光。"""
    scene = bpy.context.scene
    if scene.world is None:
        scene.world = bpy.data.worlds.new("__LookDev_World")
    if scene.world.node_tree is None:
        scene.world.use_nodes = True
    bg = scene.world.node_tree.nodes.get("Background")
    if bg:
        bg.inputs["Color"].default_value = (0.86, 0.87, 0.89, 1.0)
        bg.inputs["Strength"].default_value = 0.85

    for obj in bpy.data.objects:
        if obj.type == 'LIGHT':
            obj.hide_render = True

    # Pure BMesh 圆盘接触阴影地板（零 bpy.ops 上下文依赖）
    bm = bmesh.new()
    bmesh.ops.create_cone(
        bm,
        cap_ends=True,
        cap_tris=False,
        segments=64,
        radius1=max_span * 3.5,
        radius2=max_span * 3.5,
        depth=0.02,
    )
    floor_mesh = bpy.data.meshes.new("__LookDev_Floor_Mesh")
    bm.to_mesh(floor_mesh)
    bm.free()

    floor_obj = bpy.data.objects.new("__LookDev_Floor", floor_mesh)
    floor_obj.location = (center.x, center.y, min_z - 0.011)
    studio_col.objects.link(floor_obj)

    floor_mat = bpy.data.materials.new("__LookDev_FloorMat")
    if floor_mat.node_tree is None:
        floor_mat.use_nodes = True
    bsdf = floor_mat.node_tree.nodes.get("Principled BSDF")
    if bsdf:
        bsdf.inputs["Base Color"].default_value = (0.78, 0.80, 0.82, 1.0)
        bsdf.inputs["Roughness"].default_value = 0.85
    floor_mesh.materials.append(floor_mat)

    dist = max(max_span * 2.5, 2.5)
    light_specs = [
        ("__LookDev_Key", 3.4, (1.0, 0.97, 0.92), 12.0, True, Vector((-dist, -dist, dist * 1.2)), (46, 0, -36)),
        ("__LookDev_Fill", 1.2, (0.85, 0.92, 1.0), 35.0, False, Vector((dist, -dist * 0.6, dist * 0.7)), (60, 0, 45)),
        ("__LookDev_Rim", 1.8, (1.0, 0.98, 1.0), 10.0, False, Vector((0.0, dist, dist)), (-45, 0, 0)),
    ]
    for l_name, energy, color, angle_deg, shadow, offset, rot_deg in light_specs:
        l_data = bpy.data.lights.new(name=l_name, type='SUN')
        l_data.energy = energy
        l_data.color = color
        l_data.angle = math.radians(angle_deg)
        l_data.use_shadow = shadow
        l_obj = bpy.data.objects.new(l_name, l_data)
        l_obj.location = center + offset
        l_obj.rotation_euler = tuple(math.radians(a) for a in rot_deg)
        studio_col.objects.link(l_obj)


def stitch_horizontal_images(img_paths: list[str], out_path: str, tile_res: int) -> None:
    loaded = [bpy.data.images.load(p) for p in img_paths]
    total_w = tile_res * len(loaded)
    total_h = tile_res

    canvas = bpy.data.images.new(name="__LookDev_Card", width=total_w, height=total_h, alpha=True)
    out_pixels = [0.92, 0.93, 0.94, 1.0] * (total_w * total_h)
    tile_buffers = [list(img.pixels[:]) for img in loaded]

    for idx, buf in enumerate(tile_buffers):
        x_offset = idx * tile_res
        for row in range(total_h):
            src_start = row * tile_res * 4
            src_end = src_start + tile_res * 4
            dst_start = (row * total_w + x_offset) * 4
            dst_end = dst_start + tile_res * 4
            out_pixels[dst_start:dst_end] = buf[src_start:src_end]
            if idx > 0:
                sep_idx = (row * total_w + x_offset) * 4
                out_pixels[sep_idx : sep_idx + 8] = [0.76, 0.78, 0.81, 1.0] * 2

    canvas.pixels[:] = out_pixels
    canvas.filepath_raw = out_path
    canvas.file_format = 'PNG'
    canvas.save()

    for img in loaded:
        bpy.data.images.remove(img)
    bpy.data.images.remove(canvas)


def main() -> None:
    args = parse_args()
    out_dir = args.out_dir
    if not out_dir:
        blend_dir = os.path.dirname(os.path.abspath(bpy.data.filepath)) if bpy.data.filepath else os.getcwd()
        out_dir = os.path.join(blend_dir, "renders")
    os.makedirs(out_dir, exist_ok=True)

    mesh_objs = collect_export_render_meshes()
    if not mesh_objs:
        print("❌ [LookDev] 导出集合中没有可渲染的 MESH 对象！")
        sys.exit(1)

    mute_extra_nla_tracks()
    bpy.context.view_layer.update()

    min_co, max_co = compute_scene_aabb(mesh_objs)
    center = (min_co + max_co) * 0.5
    size = max_co - min_co
    max_span = max(size.x, size.y, size.z, 0.25)

    studio_col = bpy.data.collections.new("__LookDev_TempStudio")
    bpy.context.scene.collection.children.link(studio_col)
    setup_studio_environment(studio_col, center, max_span, min_co.z)

    scene = bpy.context.scene
    avail_engines = {e.identifier for e in bpy.types.RenderSettings.bl_rna.properties['engine'].enum_items}
    for eng in ('BLENDER_EEVEE', 'BLENDER_EEVEE_NEXT', 'CYCLES'):
        if eng in avail_engines:
            scene.render.engine = eng
            break

    scene.render.resolution_x = args.res
    scene.render.resolution_y = args.res
    scene.render.film_transparent = False
    scene.render.image_settings.file_format = 'PNG'
    scene.render.image_settings.color_mode = 'RGBA'

    is_character = size.z > size.x * 1.35
    cam_data = bpy.data.cameras.new("__LookDev_Cam")
    cam_data.type = 'ORTHO'
    cam_data.ortho_scale = max_span * (1.18 if is_character else 1.32)
    cam_data.clip_start = 0.05
    cam_data.clip_end = max(max_span * 25.0, 200.0)
    cam_obj = bpy.data.objects.new("__LookDev_Cam", cam_data)
    studio_col.objects.link(cam_obj)
    scene.camera = cam_obj

    dist = max(max_span * 3.0, 3.0)
    views = [
        ("front", Vector((0.0, -1.0, 0.06)).normalized()),
        ("side", Vector((1.0, 0.0, 0.06)).normalized()),
        (
            "iso34",
            Vector((-0.55, -0.84, 0.14)).normalized() if is_character else Vector((0.72, -0.72, 0.52)).normalized(),
        ),
    ]

    rendered_paths = []
    for tag, direction in views:
        cam_obj.location = center + direction * dist
        look_vec = (center - cam_obj.location).normalized()
        cam_obj.rotation_euler = look_vec.to_track_quat('-Z', 'Y').to_euler()
        out_path = os.path.join(out_dir, f"{args.name}_{tag}.png")
        scene.render.filepath = out_path
        bpy.ops.render.render(write_still=True)
        rendered_paths.append(out_path)
        print(f"📸 [LookDev] 已渲染 {tag} 视图: {out_path}")

    card_path = os.path.join(out_dir, f"{args.name}_lookdev_card.png")
    stitch_horizontal_images(rendered_paths, card_path, args.res)
    print(f"✨ [LookDev] 已合成三合一 LookDev 预览卡: {card_path}")


if __name__ == "__main__":
    main()
