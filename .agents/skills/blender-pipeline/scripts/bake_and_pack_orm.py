#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""工业级 Cycles 高低模配对烘焙与 glTF ORM 通道打包器 (bake_and_pack_orm.py)。

解决痛点：
1. 将 Blender 专属程序化节点（Noise / Voronoi / Pointiness / ColorRamp / 多材质槽）或百万面雕刻高模，
   一键烘焙为符合 `R14` 资产契约的三张标准贴图：
   - `<prefix>_albedo.png`    (sRGB)
   - `<prefix>_normalmap.png` (Non-Color, OpenGL +Y 绿通道向上)
   - `<prefix>_orm.png`       (Non-Color, R=AO, G=Roughness, B=Metallic 三通道合并)
2. 采用临时 Emission 直通路由法提取 Albedo / Roughness / Metallic，彻底避开 Cycles 金属度=1.0 时 Diffuse 变全黑的经典陷阱！
3. 支持 `--high <HighMesh>` 单对烘焙，或自动将烘焙结果通过 `glTF Material Output` 单图双绑回填至低模材质。

调用示例 A（将低模自身的程序化材质/多材质槽坍塌烘焙为单一 PBR ORM 贴图集）：
  Blender --background prop.blend \
    --python .agents/skills/blender-pipeline/scripts/bake_and_pack_orm.py -- \
    --low MSH_Prop_Altar --tex-dir art/models/stage/altar/04_textures \
    --prefix tex_stage_altar --size 2048 --bind-material --save

调用示例 B（将高模细节 Selected-to-Active 投射烘焙至低模）：
  Blender --background char_bake.blend \
    --python .agents/skills/blender-pipeline/scripts/bake_and_pack_orm.py -- \
    --high HIGH_Hero_Armor --low MSH_Hero_Armor --cage-extrusion 0.02 \
    --tex-dir art/models/battle/hero/04_textures --prefix tex_battle_hero_armor --size 2048 --bind-material --save
"""

from __future__ import annotations

import argparse
import os
import sys
import bpy


def parse_args() -> argparse.Namespace:
    argv = sys.argv[sys.argv.index("--") + 1 :] if "--" in sys.argv else []
    parser = argparse.ArgumentParser(description="Bake PBR maps and pack ORM texture for glTF 2.0 / Godot 4.")
    parser.add_argument("--low", required=True, help="Target low-poly mesh object name (must have UV map)")
    parser.add_argument("--high", default="", help="Optional high-poly source mesh name for Selected-to-Active baking")
    parser.add_argument("--tex-dir", required=True, help="Output directory for baked PNG textures")
    parser.add_argument("--prefix", required=True, help="Texture stem prefix, e.g. tex_battle_hero_outfit")
    parser.add_argument("--size", type=int, default=2048, help="Bake resolution (1024 / 2048 / 4096)")
    parser.add_argument("--margin", type=int, default=16, help="UV island dilation margin in pixels (prevents mipmap seams)")
    parser.add_argument("--cage-extrusion", type=float, default=0.02, help="Ray extrusion distance for High-to-Low baking (m)")
    parser.add_argument("--ao-samples", type=int, default=16, help="Cycles samples for Ambient Occlusion pass")
    parser.add_argument("--auto-uv", action="store_true", help="Auto-generate Smart UV Project if low-poly has no UV map")
    parser.add_argument("--bind-material", action="store_true", help="Replace low-poly material with clean glTF ORM material")
    parser.add_argument("--mat-name", default="", help="Optional name for bound material (defaults to MAT_<low_name>)")
    parser.add_argument("--save", action="store_true", help="Save .blend file after baking and relative-path binding")
    return parser.parse_args(argv)


def _ensure_uv_layer(low_obj: bpy.types.Object, auto_uv: bool) -> None:
    if len(low_obj.data.uv_layers) > 0:
        return
    if not auto_uv:
        raise RuntimeError(f"低模 '{low_obj.name}' 缺少 UV 层！请先手工拆分 UV 或传入 --auto-uv。")
    if bpy.context.active_object and bpy.context.active_object.mode != 'OBJECT':
        bpy.ops.object.mode_set(mode='OBJECT')
    bpy.ops.object.select_all(action='DESELECT')
    bpy.context.view_layer.objects.active = low_obj
    low_obj.select_set(True)
    bpy.ops.object.mode_set(mode='EDIT')
    bpy.ops.mesh.select_all(action='SELECT')
    bpy.ops.uv.smart_project(angle_limit=1.15192, island_margin=0.008)
    bpy.ops.object.mode_set(mode='OBJECT')
    print(f"[BakeORM] 已为 '{low_obj.name}' 自动生成 Smart UV 投影。")


def _prepare_bake_target_nodes(
    low_obj: bpy.types.Object,
    target_img: bpy.types.Image,
) -> list[tuple[bpy.types.Material, bpy.types.Node, bpy.types.Node | None]]:
    """在低模所有材质中临时插入激活的 Image Texture 节点以接收 Cycles 烘焙像素。"""
    records = []
    if len(low_obj.data.materials) == 0:
        default_mat = bpy.data.materials.new(name=f"TempBake_{low_obj.name}")
        low_obj.data.materials.append(default_mat)

    for mat in low_obj.data.materials:
        if mat is None:
            continue
        if mat.node_tree is None:
            mat.use_nodes = True
        nodes = mat.node_tree.nodes
        prev_active = nodes.active
        tex_node = nodes.new("ShaderNodeTexImage")
        tex_node.name = "__Temp_Bake_Target"
        tex_node.image = target_img
        for n in nodes:
            n.select = False
        tex_node.select = True
        nodes.active = tex_node
        records.append((mat, tex_node, prev_active))
    return records


def _cleanup_bake_target_nodes(records: list[tuple[bpy.types.Material, bpy.types.Node, bpy.types.Node | None]]) -> None:
    for mat, tex_node, prev_active in records:
        nodes = mat.node_tree.nodes
        if tex_node.name in nodes:
            nodes.remove(tex_node)
        if prev_active and prev_active.name in nodes:
            nodes.active = prev_active


def _route_bsdf_input_to_emit(
    source_objs: list[bpy.types.Object],
    socket_name: str,
    fallback_val: float | tuple[float, float, float, float],
) -> list[tuple[bpy.types.Material, bpy.types.Node, bpy.types.NodeSocket | None]]:
    """将源材质 Principled BSDF 的指定输入通道临时桥接至 Emission 输出，实现零光照干扰、支持纯金属的精确通道烘焙。"""
    restore_list = []
    visited_mats: set[bpy.types.Material] = set()

    for obj in source_objs:
        for mat in obj.data.materials:
            if mat is None or mat in visited_mats:
                continue
            visited_mats.add(mat)
            if mat.node_tree is None:
                mat.use_nodes = True
            nodes = mat.node_tree.nodes
            links = mat.node_tree.links

            out_node = next((n for n in nodes if n.type == 'OUTPUT_MATERIAL' and n.is_active_output), None)
            if out_node is None:
                out_node = next((n for n in nodes if n.type == 'OUTPUT_MATERIAL'), None)
            if out_node is None:
                continue

            orig_from_socket = out_node.inputs["Surface"].links[0].from_socket if out_node.inputs["Surface"].is_linked else None
            emit_node = nodes.new("ShaderNodeEmission")
            emit_node.name = "__Temp_Channel_Emit"
            emit_node.inputs["Strength"].default_value = 1.0

            bsdf = next((n for n in nodes if n.type == 'BSDF_PRINCIPLED'), None)
            if bsdf and socket_name in bsdf.inputs:
                inp = bsdf.inputs[socket_name]
                if inp.is_linked:
                    links.new(inp.links[0].from_socket, emit_node.inputs["Color"])
                else:
                    val = inp.default_value
                    if isinstance(val, (int, float)):
                        emit_node.inputs["Color"].default_value = (float(val), float(val), float(val), 1.0)
                    else:
                        emit_node.inputs["Color"].default_value = (val[0], val[1], val[2], 1.0)
            else:
                if isinstance(fallback_val, (int, float)):
                    v = float(fallback_val)
                    emit_node.inputs["Color"].default_value = (v, v, v, 1.0)
                else:
                    emit_node.inputs["Color"].default_value = fallback_val

            links.new(emit_node.outputs["Emission"], out_node.inputs["Surface"])
            restore_list.append((mat, emit_node, orig_from_socket))
    return restore_list


def _restore_bsdf_surface_links(restore_list: list[tuple[bpy.types.Material, bpy.types.Node, bpy.types.NodeSocket | None]]) -> None:
    for mat, emit_node, orig_from_socket in restore_list:
        nodes = mat.node_tree.nodes
        links = mat.node_tree.links
        out_node = next((n for n in nodes if n.type == 'OUTPUT_MATERIAL'), None)
        if out_node and orig_from_socket:
            links.new(orig_from_socket, out_node.inputs["Surface"])
        if emit_node.name in nodes:
            nodes.remove(emit_node)


def _select_for_bake(low_obj: bpy.types.Object, high_obj: bpy.types.Object | None) -> None:
    bpy.ops.object.select_all(action='DESELECT')
    if high_obj is not None:
        high_obj.hide_render = False
        high_obj.hide_set(False)
        high_obj.select_set(True)
    low_obj.hide_render = False
    low_obj.hide_set(False)
    low_obj.select_set(True)
    bpy.context.view_layer.objects.active = low_obj


def bind_gltf_orm_material(
    low_obj: bpy.types.Object,
    mat_name: str,
    albedo_img: bpy.types.Image,
    normal_img: bpy.types.Image,
    orm_img: bpy.types.Image,
) -> bpy.types.Material:
    """构建标准 glTF 2.0 单 ORM 贴图双槽位（metallicRoughness + occlusionTexture）材质并赋给低模。"""
    mat = bpy.data.materials.get(mat_name) or bpy.data.materials.new(name=mat_name)
    if mat.node_tree is None:
        mat.use_nodes = True
    mat.use_backface_culling = True

    nodes = mat.node_tree.nodes
    links = mat.node_tree.links
    nodes.clear()

    out_node = nodes.new("ShaderNodeOutputMaterial")
    out_node.location = (420, 0)
    bsdf = nodes.new("ShaderNodeBsdfPrincipled")
    bsdf.location = (100, 0)
    links.new(bsdf.outputs["BSDF"], out_node.inputs["Surface"])

    n_alb = nodes.new("ShaderNodeTexImage")
    n_alb.location = (-360, 260)
    n_alb.image = albedo_img
    links.new(n_alb.outputs["Color"], bsdf.inputs["Base Color"])

    n_nrm_tex = nodes.new("ShaderNodeTexImage")
    n_nrm_tex.location = (-560, -280)
    n_nrm_tex.image = normal_img
    n_nrm_map = nodes.new("ShaderNodeNormalMap")
    n_nrm_map.location = (-220, -280)
    links.new(n_nrm_tex.outputs["Color"], n_nrm_map.inputs["Color"])
    links.new(n_nrm_map.outputs["Normal"], bsdf.inputs["Normal"])

    n_orm = nodes.new("ShaderNodeTexImage")
    n_orm.location = (-560, -20)
    n_orm.image = orm_img
    n_sep = nodes.new("ShaderNodeSeparateColor")
    n_sep.mode = 'RGB'
    n_sep.location = (-260, -20)
    links.new(n_orm.outputs["Color"], n_sep.inputs["Color"])
    links.new(n_sep.outputs["Green"], bsdf.inputs["Roughness"])
    links.new(n_sep.outputs["Blue"], bsdf.inputs["Metallic"])

    gltf_ng = bpy.data.node_groups.get("glTF Material Output")
    if gltf_ng is None:
        gltf_ng = bpy.data.node_groups.new("glTF Material Output", "ShaderNodeTree")
        gltf_ng.interface.new_socket(name="Occlusion", in_out='INPUT', socket_type='NodeSocketFloat')
    n_gltf_out = nodes.new("ShaderNodeGroup")
    n_gltf_out.node_tree = gltf_ng
    n_gltf_out.location = (100, -320)
    links.new(n_sep.outputs["Red"], n_gltf_out.inputs["Occlusion"])

    low_obj.data.materials.clear()
    low_obj.data.materials.append(mat)
    return mat


def main() -> None:
    args = parse_args()
    low_obj = bpy.data.objects.get(args.low)
    if low_obj is None or low_obj.type != 'MESH':
        raise RuntimeError(f"未找到有效的低模 MESH 对象: '{args.low}'")

    high_obj = None
    if args.high:
        high_obj = bpy.data.objects.get(args.high)
        if high_obj is None or high_obj.type != 'MESH':
            raise RuntimeError(f"未找到有效的高模 MESH 对象: '{args.high}'")

    os.makedirs(args.tex_dir, exist_ok=True)
    _ensure_uv_layer(low_obj, args.auto_uv)

    scene = bpy.context.scene
    prev_engine = scene.render.engine
    scene.render.engine = 'CYCLES'
    scene.cycles.device = 'CPU'

    use_s2a = high_obj is not None
    scene.render.bake.use_selected_to_active = use_s2a
    scene.render.bake.cage_extrusion = args.cage_extrusion
    scene.render.bake.margin = args.margin
    # OpenGL 切线空间法线标准 (+X, +Y, +Z)，完美对齐 Blender 与 Godot 4
    scene.render.bake.normal_space = 'TANGENT'
    scene.render.bake.normal_r = 'POS_X'
    scene.render.bake.normal_g = 'POS_Y'
    scene.render.bake.normal_b = 'POS_Z'

    source_objs = [high_obj] if high_obj is not None else [low_obj]
    w, h = args.size, args.size

    def _new_img(name: str, colorspace: str) -> bpy.types.Image:
        old = bpy.data.images.get(name)
        if old is not None:
            bpy.data.images.remove(old)
        img = bpy.data.images.new(name=name, width=w, height=h, alpha=False, float_buffer=False)
        img.colorspace_settings.name = colorspace
        return img

    albedo_img = _new_img(f"{args.prefix}_albedo", 'sRGB')
    normal_img = _new_img(f"{args.prefix}_normalmap", 'Non-Color')
    ao_tmp = _new_img("__tmp_ao", 'Non-Color')
    rough_tmp = _new_img("__tmp_rough", 'Non-Color')
    metal_tmp = _new_img("__tmp_metal", 'Non-Color')

    try:
        # 1. Bake Albedo (via 1-sample Emission routing -> zero metallic darkening!)
        scene.cycles.samples = 1
        rec = _prepare_bake_target_nodes(low_obj, albedo_img)
        rest = _route_bsdf_input_to_emit(source_objs, "Base Color", (0.75, 0.75, 0.75, 1.0))
        _select_for_bake(low_obj, high_obj)
        bpy.ops.object.bake(type='EMIT')
        _restore_bsdf_surface_links(rest)
        _cleanup_bake_target_nodes(rec)

        # 2. Bake Roughness (via 1-sample Emission routing)
        rec = _prepare_bake_target_nodes(low_obj, rough_tmp)
        rest = _route_bsdf_input_to_emit(source_objs, "Roughness", 0.5)
        _select_for_bake(low_obj, high_obj)
        bpy.ops.object.bake(type='EMIT')
        _restore_bsdf_surface_links(rest)
        _cleanup_bake_target_nodes(rec)

        # 3. Bake Metallic (via 1-sample Emission routing)
        rec = _prepare_bake_target_nodes(low_obj, metal_tmp)
        rest = _route_bsdf_input_to_emit(source_objs, "Metallic", 0.0)
        _select_for_bake(low_obj, high_obj)
        bpy.ops.object.bake(type='EMIT')
        _restore_bsdf_surface_links(rest)
        _cleanup_bake_target_nodes(rec)

        # 4. Bake Tangent-Space Normal Map (OpenGL +Y)
        scene.cycles.samples = 4
        rec = _prepare_bake_target_nodes(low_obj, normal_img)
        _select_for_bake(low_obj, high_obj)
        bpy.ops.object.bake(type='NORMAL')
        _cleanup_bake_target_nodes(rec)

        # 5. Bake Ambient Occlusion
        scene.cycles.samples = args.ao_samples
        rec = _prepare_bake_target_nodes(low_obj, ao_tmp)
        _select_for_bake(low_obj, high_obj)
        bpy.ops.object.bake(type='AO')
        _cleanup_bake_target_nodes(rec)

        # 6. Pack ORM (R = AO, G = Roughness, B = Metallic)
        orm_img = _new_img(f"{args.prefix}_orm", 'Non-Color')
        ao_px = list(ao_tmp.pixels[:])
        rg_px = list(rough_tmp.pixels[:])
        mt_px = list(metal_tmp.pixels[:])
        orm_px = [1.0] * len(ao_px)
        orm_px[0::4] = ao_px[0::4]  # Red   <- AO
        orm_px[1::4] = rg_px[0::4]  # Green <- Roughness
        orm_px[2::4] = mt_px[0::4]  # Blue  <- Metallic
        orm_img.pixels[:] = orm_px

        # Save 3 standard textures to disk
        albedo_path = os.path.abspath(os.path.join(args.tex_dir, f"{args.prefix}_albedo.png"))
        normal_path = os.path.abspath(os.path.join(args.tex_dir, f"{args.prefix}_normalmap.png"))
        orm_path = os.path.abspath(os.path.join(args.tex_dir, f"{args.prefix}_orm.png"))

        for img, path, cs in (
            (albedo_img, albedo_path, 'sRGB'),
            (normal_img, normal_path, 'Non-Color'),
            (orm_img, orm_path, 'Non-Color'),
        ):
            img.filepath_raw = path
            img.file_format = 'PNG'
            img.save()
            img.filepath = path
            img.reload()
            img.colorspace_settings.name = cs
            print(f"[BakeORM] 已落盘贴图 ({cs}): {path}")

        for tmp in (ao_tmp, rough_tmp, metal_tmp):
            bpy.data.images.remove(tmp)

        if args.bind_material:
            mat_name = args.mat_name or f"MAT_{low_obj.name.removeprefix('MSH_')}"
            bind_gltf_orm_material(low_obj, mat_name, albedo_img, normal_img, orm_img)
            print(f"[BakeORM] 已为 '{low_obj.name}' 挂载标准 glTF 单 ORM 材质: {mat_name}")

        if bpy.data.filepath:
            try:
                bpy.ops.file.make_paths_relative()
            except Exception:
                pass
            if args.save:
                bpy.ops.wm.save_mainfile()
    finally:
        scene.render.engine = prev_engine

    print(f"✅ [BakeORM] '{low_obj.name}' Albedo + Normal(OpenGL +Y) + ORM 烘焙打包全部完成！")


if __name__ == "__main__":
    main()
