# -*- coding: utf-8 -*-
"""Structural & architectural boundary rules for R05, R06, R09, R10, and R15."""

from __future__ import annotations

import re
from pathlib import Path
from typing import Dict, Set

from ..context import GAME_LAYER_FOLDERS, WorkspaceContext
from ..models import RuleResult, Violation

FRAMEWORK_LAYERS: Set[str] = {"core", "platform", "content", "media", "device", "systems", "runtime"}
FRAMEWORK_CORE_SUBDIRS: Set[str] = {"result", "logging", "lifecycle", "async", "codec", "memory", "crypto", "math"}
FRAMEWORK_OPTIONAL_CORE_SUBDIRS: Set[str] = {"di", "reactive"}
FRAMEWORK_DOMAIN_MODULES: Dict[str, Set[str]] = {
    "platform": {"io", "env", "logger", "network", "storage", "auth"},
    "content": {"asset", "patch", "scene"},
    "media": {"audio", "video", "shader"},
    "device": {"display", "input", "cursor", "haptic"},
    "systems": {"clock", "locale"},
}
FRAMEWORK_CAPABILITY_MODULES: Set[str] = {"platform/io"}
FRAMEWORK_MODULE_ROOT_SCRIPTS: Dict[str, Set[str]] = {
    "platform/env": {"runtime_environment.gd"},
    "platform/logger": set(),
    "platform/network": {"base_network_client.gd"},
    "platform/storage": {"base_storage_system.gd"},
    "platform/auth": {"auth_system.gd"},
    "content/asset": {"base_asset_system.gd"},
    "content/patch": {"base_patch_system.gd"},
    "content/scene": {"scene_router.gd", "base_scene.gd", "base_scene_loading_overlay.gd"},
    "media/audio": {"audio_system.gd"},
    "media/video": {"video_player.gd"},
    "media/shader": {"shader_system.gd"},
    "device/display": {"display_system.gd"},
    "device/input": {"base_input_system.gd"},
    "device/cursor": {"cursor_system.gd"},
    "device/haptic": {"haptic_feedback.gd"},
    "systems/clock": {"clock_system.gd"},
    "systems/locale": {"localization_system.gd"},
}
GAME_LAYERS: Set[str] = set(GAME_LAYER_FOLDERS)
SCENE_SUBLAYERS: Set[str] = {"controller", "presentation", "domain", "runtime"}


def module_asset_domain(bundle_name: str) -> str:
    """Resolve canonical asset subject token from bundle id, stripping prefix tags like gameplay_ or ch1_."""
    short = bundle_name
    for prefix in ("gameplay_", "game_", "assets_"):
        if short.startswith(prefix) and len(short) > len(prefix):
            short = short[len(prefix) :]
            break
    return re.sub(r"^ch\d+_", "", short)


def check_display_video_ui_decoupling(ctx: WorkspaceContext) -> RuleResult:
    """R05: Ensure framework display and video modules contain no business UI dialog, toast, or overlay scripts."""
    res = RuleResult(
        rule_id="R05",
        title="Display & Video Layer UI Decoupling",
        pass_summary="Display and video modules contain zero hardcoded UI overlays or dialogs",
        fail_header="Business UI dialog, toast, or overlay scripts found in 'framework/device/display' or 'framework/media/video'",
    )
    re_ui_script = re.compile(r"(dialog|modal|toast|overlay)", re.IGNORECASE)
    for sf in ctx.iter_files(
        prefixes=("src/framework/device/display/", "src/framework/media/video/"),
        exts=(".gd",),
    ):
        if re_ui_script.search(sf.path.name):
            res.errors.append(Violation(location=sf.rel_path, message="Forbidden UI script in framework module"))
    return res


def _validate_game_dir(
    ctx: WorkspaceContext,
    game_root: Path,
    re_snake: re.Pattern,
    res: RuleResult,
) -> None:
    """Validate Level-2 closed architectural layers under src/game/ and root purity."""
    for child in sorted(game_root.iterdir()):
        if child.name.startswith("."):
            continue
        if child.is_file():
            if child.name != "_doc_game.md" and not child.name.endswith(".uid"):
                res.errors.append(
                    Violation(
                        location=f"src/game/{child.name}",
                        message="Root of 'src/game/' may only contain '_doc_game.md' and the 8 standard layer directories",
                    )
                )
            continue
        if child.name not in GAME_LAYERS:
            res.errors.append(
                Violation(
                    location=f"src/game/{child.name}",
                    message=f"Unexpected directory inside 'src/game/'; allowed layers: {sorted(GAME_LAYERS)}",
                )
            )
            continue
        if child.name == "scenes":
            _validate_scenes_layer(ctx, child, re_snake, res)
        for sub_dir in ctx.iter_active_dirs(child):
            if not re_snake.match(sub_dir.name):
                res.errors.append(
                    Violation(
                        location=sub_dir.relative_to(ctx.root).as_posix(),
                        message="Game subdirectory name must be lowercase snake_case",
                    )
                )
    for req_layer in sorted(GAME_LAYERS):
        if not (game_root / req_layer).is_dir():
            res.errors.append(
                Violation(location=f"src/game/{req_layer}", message=f"Missing required game layer 'src/game/{req_layer}/'")
            )


def _validate_scenes_layer(
    ctx: WorkspaceContext,
    scenes_root: Path,
    re_snake: re.Pattern,
    res: RuleResult,
) -> None:
    """Validate 4-layer vertical scene package layout under src/game/scenes/<scene_name>/."""
    for item in sorted(scenes_root.iterdir()):
        if item.name.startswith("."):
            continue
        if item.is_file():
            if item.name != "_doc_scenes.md" and not item.name.endswith(".uid"):
                res.errors.append(
                    Violation(
                        location=f"src/game/scenes/{item.name}",
                        message="Root of 'src/game/scenes/' may only contain '_doc_scenes.md' and '<scene_name>/' packages",
                    )
                )
            continue
        scene_name = item.name
        rel_scene = item.relative_to(ctx.root).as_posix()
        if not re_snake.match(scene_name):
            continue
        allowed_doc = f"_doc_{scene_name}.md"
        for sub in sorted(item.iterdir()):
            if sub.name.startswith("."):
                continue
            if sub.is_file():
                is_allowed_root_file = (
                    sub.name == allowed_doc
                    or sub.name.endswith((".gd", ".gd.uid", ".tscn"))
                )
                if not is_allowed_root_file:
                    res.errors.append(
                        Violation(
                            location=f"{rel_scene}/{sub.name}",
                            message=f"Scene root '{rel_scene}/' may only hold '{allowed_doc}', entry '*.gd', and entry '*.tscn'",
                        )
                    )
            elif sub.name not in SCENE_SUBLAYERS:
                res.errors.append(
                    Violation(
                        location=f"{rel_scene}/{sub.name}",
                        message=f"Non-standard scene sublayer '{sub.name}/' (allowed: {sorted(SCENE_SUBLAYERS)}; co-locate sub-prefabs inside 'presentation/')",
                    )
                )


def _validate_framework_topology(fw_root: Path, res: RuleResult) -> None:
    """Validate 6-domain + runtime orthogonal topology inside src/framework."""
    allowed_root_files = {"_doc_framework.md", "_doc_module_standard.md"}
    for child in sorted(fw_root.iterdir()):
        if child.name.startswith("."):
            continue
        if child.is_dir():
            if child.name not in FRAMEWORK_LAYERS:
                res.errors.append(
                    Violation(
                        location=f"src/framework/{child.name}",
                        message=f"Forbidden framework directory '{child.name}'; allowed: {sorted(FRAMEWORK_LAYERS)}",
                    )
                )
        elif child.name not in allowed_root_files and not child.name.endswith(".uid"):
            res.errors.append(
                Violation(
                    location=f"src/framework/{child.name}",
                    message="Unexpected root file inside 'src/framework/'",
                )
            )
    for req_layer in sorted(FRAMEWORK_LAYERS):
        if not (fw_root / req_layer).is_dir():
            res.errors.append(
                Violation(location=f"src/framework/{req_layer}", message=f"Missing required framework layer '{req_layer}/'")
            )

    allowed_core_subdirs = FRAMEWORK_CORE_SUBDIRS | FRAMEWORK_OPTIONAL_CORE_SUBDIRS
    core_root = fw_root / "core"
    if core_root.is_dir():
        for child in sorted(core_root.iterdir()):
            if child.name.startswith("."):
                continue
            if child.is_dir():
                if child.name not in allowed_core_subdirs:
                    res.errors.append(
                        Violation(
                            location=f"src/framework/core/{child.name}",
                            message=f"Unexpected core subdirectory '{child.name}'; allowed: {sorted(allowed_core_subdirs)}",
                        )
                    )
                else:
                    gd_files = [p for p in child.glob("*.gd") if p.is_file()]
                    if len(gd_files) < 1:
                        res.errors.append(
                            Violation(
                                location=f"src/framework/core/{child.name}",
                                message="Empty core subdomain folder forbidden inside 'core/'",
                            )
                        )
            elif child.name != "_doc_core.md" and not child.name.endswith(".uid"):
                res.errors.append(
                    Violation(
                        location=f"src/framework/core/{child.name}",
                        message="Unexpected file at root of 'src/framework/core/'",
                    )
                )
        for req_sub in sorted(FRAMEWORK_CORE_SUBDIRS):
            if not (core_root / req_sub).is_dir():
                res.errors.append(
                    Violation(location=f"src/framework/core/{req_sub}", message=f"Missing core subdomain '{req_sub}/'")
                )

    for domain, allowed_mods in sorted(FRAMEWORK_DOMAIN_MODULES.items()):
        dom_root = fw_root / domain
        if not dom_root.is_dir():
            continue
        expected_dom_doc = f"_doc_{domain}.md"
        for child in sorted(dom_root.iterdir()):
            if child.name.startswith("."):
                continue
            if child.is_file():
                if child.name != expected_dom_doc and not child.name.endswith(".uid"):
                    res.errors.append(
                        Violation(
                            location=f"src/framework/{domain}/{child.name}",
                            message=f"Root of 'src/framework/{domain}/' may only contain '{expected_dom_doc}' and module folders",
                        )
                    )
                continue
            mod = child.name
            dom_mod_key = f"{domain}/{mod}"
            if mod not in allowed_mods:
                res.errors.append(
                    Violation(
                        location=f"src/framework/{dom_mod_key}",
                        message=f"Unexpected module '{mod}/' inside '{domain}/'; allowed: {sorted(allowed_mods)}",
                    )
                )
                continue
            allowed_doc = f"_doc_{mod}.md"
            if dom_mod_key in FRAMEWORK_CAPABILITY_MODULES:
                gd_files = [p for p in child.glob("*.gd") if p.is_file()]
                if len(gd_files) < 1:
                    res.errors.append(
                        Violation(location=f"src/framework/{dom_mod_key}", message="Empty capability module forbidden")
                    )
                for sub in sorted(child.iterdir()):
                    if sub.name.startswith("."):
                        continue
                    if sub.is_dir() or not (sub.name == allowed_doc or sub.name.endswith((".gd", ".gd.uid"))):
                        res.errors.append(
                            Violation(
                                location=f"src/framework/{dom_mod_key}/{sub.name}",
                                message=f"Capability module '{dom_mod_key}' may only hold '{allowed_doc}' and '*.gd' files",
                            )
                        )
                continue

            for sub in sorted(child.iterdir()):
                if sub.name.startswith("."):
                    continue
                if sub.is_dir():
                    if sub.name == "impl":
                        res.errors.append(
                            Violation(
                                location=f"src/framework/{dom_mod_key}/impl",
                                message="Legacy 'impl/' directory forbidden; rename to 'internal/'",
                            )
                        )
                    elif sub.name not in {"types", "internal"}:
                        res.errors.append(
                            Violation(
                                location=f"src/framework/{dom_mod_key}/{sub.name}",
                                message=f"Unexpected subdirectory '{sub.name}/' inside '{dom_mod_key}'",
                            )
                        )
                else:
                    allowed_scripts = FRAMEWORK_MODULE_ROOT_SCRIPTS.get(dom_mod_key, set())
                    base_gd = sub.name[:-4] if sub.name.endswith(".gd.uid") else sub.name
                    is_allowed = sub.name == allowed_doc or base_gd in allowed_scripts
                    if not is_allowed:
                        res.errors.append(
                            Violation(
                                location=f"src/framework/{dom_mod_key}/{sub.name}",
                                message=f"Subsystem '{dom_mod_key}' root may only hold '{allowed_doc}' and approved facade scripts {sorted(allowed_scripts)}",
                            )
                        )

    runtime_root = fw_root / "runtime"
    if runtime_root.is_dir():
        allowed_rt_dirs = {"autoload", "types", "internal"}
        allowed_rt_files = {
            "_doc_runtime.md",
            "framework_runtime.gd",
            "framework_runtime.gd.uid",
        }
        for child in sorted(runtime_root.iterdir()):
            if child.name.startswith("."):
                continue
            if child.is_dir():
                if child.name == "impl":
                    res.errors.append(
                        Violation(
                            location="src/framework/runtime/impl",
                            message="Legacy 'impl/' directory forbidden; rename to 'internal/'",
                        )
                    )
                elif child.name not in allowed_rt_dirs:
                    res.errors.append(
                        Violation(
                            location=f"src/framework/runtime/{child.name}",
                            message=f"Unexpected subdirectory inside 'src/framework/runtime/'; allowed: {sorted(allowed_rt_dirs)}",
                        )
                    )
            elif child.name not in allowed_rt_files:
                res.errors.append(
                    Violation(
                        location=f"src/framework/runtime/{child.name}",
                        message="Unexpected file in 'src/framework/runtime/'",
                    )
                )


def _validate_assets_dir(ctx: WorkspaceContext, assets_root: Path, re_snake: re.Pattern, res: RuleResult) -> None:
    """Validate src/assets/ root purity, snake_case bundles, zero GDScript files, and zero legacy pack.json files."""
    allowed_root_files = {"_doc_assets.md"}
    for child in sorted(assets_root.iterdir()):
        if child.name.startswith("."):
            continue
        if child.is_file():
            if child.name not in allowed_root_files and not child.name.endswith((".uid", ".import")):
                res.errors.append(
                    Violation(
                        location=f"src/assets/{child.name}",
                        message="Root of 'src/assets/' may only contain '_doc_assets.md' and bundle/media dirs",
                    )
                )
            continue
        if not re_snake.match(child.name):
            res.errors.append(
                Violation(
                    location=f"src/assets/{child.name}",
                    message="Asset bundle/container directory name must be lowercase snake_case",
                )
            )

    for fp in ctx.iter_active_files(assets_root):
        rel_fp = fp.relative_to(ctx.root).as_posix()
        if fp.suffix == ".gd":
            res.errors.append(
                Violation(location=rel_fp, message="GDScript files are forbidden inside 'src/assets/'")
            )


def check_five_layer_architecture(ctx: WorkspaceContext) -> RuleResult:
    """R06: Enforce 6-domain + runtime framework layout and topology under src/{framework,assets,game,test}."""
    res = RuleResult(
        rule_id="R06",
        title="Framework 6-Domain & Game 8-Layer Topology",
        pass_summary="6-domain framework layout and topology under framework/assets/game/test verified",
        fail_header="Framework 6-domain topology, game 8-layer topology, or legacy path violation",
    )

    src_root = ctx.root / "src"
    allowed_src_dirs: Set[str] = {"framework", "assets", "game", "test"}
    required_src_dirs: Set[str] = {"framework", "game"}
    if src_root.is_dir():
        for child in sorted(src_root.iterdir()):
            if child.name.startswith("."):
                continue
            if child.is_dir():
                if child.name not in allowed_src_dirs:
                    res.errors.append(
                        Violation(
                            location=f"src/{child.name}",
                            message=f"Forbidden top-level src directory '{child.name}'; allowed: {sorted(allowed_src_dirs)}",
                        )
                    )
            elif not child.name.endswith(".uid"):
                res.errors.append(
                    Violation(
                        location=f"src/{child.name}",
                        message="Root of 'src/' may only contain template layer directories",
                    )
                )
        for req in sorted(required_src_dirs):
            if not (src_root / req).is_dir():
                res.errors.append(Violation(location=f"src/{req}", message=f"Missing required layer '{req}/'"))

        for active_fp in ctx.iter_active_files(src_root):
            if active_fp.name in {"mod.json", "pack.json"}:
                res.errors.append(
                    Violation(
                        location=active_fp.relative_to(ctx.root).as_posix(),
                        message=f"Legacy '{active_fp.name}' is retired; configure groups in res://addressables/groups/",
                    )
                )

    fw_root = src_root / "framework"
    if fw_root.is_dir():
        _validate_framework_topology(fw_root, res)

    re_snake = re.compile(r"^[a-z][a-z0-9]*(_[a-z0-9]+)*$")

    assets_root = src_root / "assets"
    if assets_root.is_dir():
        _validate_assets_dir(ctx, assets_root, re_snake, res)

    game_root = src_root / "game"
    if game_root.is_dir():
        _validate_game_dir(ctx, game_root, re_snake, res)

    if src_root.is_dir():
        for dir_fp in ctx.iter_active_dirs(src_root):
            if dir_fp.name == "ext":
                res.errors.append(
                    Violation(
                        location=dir_fp.relative_to(ctx.root).as_posix(),
                        message="Legacy C++ 'ext/' directory forbidden; rename to 'native/'",
                    )
                )

    for sf in ctx.iter_files(prefixes=("src/game/", "src/test/"), exts=(".gd", ".tscn", ".tres")):
        if "/native/" in f"/{sf.rel_path}":
            res.errors.append(
                Violation(location=sf.rel_path, message="Pure C++ 'native/' directory must not contain GDScript or Godot scene/resource files")
            )
    for sf in ctx.iter_files(prefixes=("src/game/services/", "src/game/composition/"), exts=(".tscn",)):
        res.errors.append(
            Violation(location=sf.rel_path, message="Forbidden .tscn scene inside headless 'services/' or 'composition/' directory")
        )
    for sf in ctx.iter_files(prefixes=("src/game/scenes/", "src/game/gameplay/"), exts=(".tscn",)):
        if any(seg in sf.rel_path for seg in ("/controller/", "/domain/", "/runtime/")):
            res.errors.append(
                Violation(
                    location=sf.rel_path,
                    message="Forbidden .tscn inside 'controller/', 'domain/', or 'runtime/'; place root scene at package root and sub-prefabs in 'presentation/'",
                )
            )

    re_legacy_res_path = re.compile(
        r"res://src/(?:shared|app|features|resources|modules/(?:boot|hub|game)|"
        r"framework/(?:contracts|infra|util|modules|servers|core/(?:utils|types|object|io)))/"
    )
    for sf in ctx.iter_files(prefixes=("src/",), exts=(".gd", ".tscn", ".tres")):
        for ln, text in sf.code_lines:
            if re_legacy_res_path.search(text):
                res.errors.append(
                    Violation(
                        location=f"{sf.rel_path}:{ln}",
                        message=f"Legacy resource path detected: {text.strip()}",
                    )
                )

    re_legacy_dir = re.compile(
        r"src/(?:shared/|app/|features/|modules/(?:boot|hub|game)/|"
        r"game/(?:shared|features|assembly|modules|domain|flows)/|"
        r"framework/(?:contracts|infra|util|modules|servers|core/(?:utils|types|object|io))/|"
        r"framework/[a-z0-9_]+/[a-z0-9_]+/impl/|framework/runtime/impl/)"
    )
    re_legacy_mvc = re.compile(
        r"src/game/[A-Za-z0-9_/<>*]+/(presenter|presenters|entities)/"
    )
    for sf in ctx.iter_files(
        prefixes=("src/framework/", "src/assets/", "src/game/", "docs/"),
        exts=(".gd", ".md", ".tscn"),
    ):
        for ln, text in enumerate(sf.lines, start=1):
            if sf.ext == ".md" and text.strip().startswith("|"):
                continue
            if re_legacy_dir.search(text):
                res.errors.append(
                    Violation(
                        location=f"{sf.rel_path}:{ln}",
                        message=f"Legacy directory reference detected: {text.strip()}",
                    )
                )
            elif re_legacy_mvc.search(text):
                res.errors.append(
                    Violation(
                        location=f"{sf.rel_path}:{ln}",
                        message=f"Legacy presenter/entities path detected: {text.strip()}",
                    )
                )
    return res


def check_module_dependency_manifests(ctx: WorkspaceContext) -> RuleResult:
    """R09: Verify all 17 core subsystems declare MODULE_ID, REQUIRED_MODULES, and OPTIONAL_MODULES."""
    server_impls = (
        "platform/env/runtime_environment.gd",
        "platform/logger/internal/framework_logger.gd",
        "systems/clock/clock_system.gd",
        "content/asset/internal/asset_system.gd",
        "device/input/internal/input_system.gd",
        "device/haptic/haptic_feedback.gd",
        "platform/network/internal/network_client.gd",
        "content/patch/internal/patch_system.gd",
        "platform/auth/auth_system.gd",
        "platform/storage/internal/storage_system.gd",
        "systems/locale/localization_system.gd",
        "media/shader/shader_system.gd",
        "content/scene/scene_router.gd",
        "device/display/display_system.gd",
        "device/cursor/cursor_system.gd",
        "media/audio/audio_system.gd",
        "media/video/video_player.gd",
    )
    total = len(server_impls)
    res = RuleResult(
        rule_id="R09",
        title="Framework Subsystem Dependency Manifests",
        pass_summary=f"Framework subsystem dependency manifests verified for {total}/{total} subsystems",
        fail_header="Framework subsystem dependency manifest violation",
    )
    required_consts = ("MODULE_ID", "REQUIRED_MODULES", "OPTIONAL_MODULES")
    for rel_srv in server_impls:
        full_path = ctx.root / "src" / "framework" / rel_srv
        if not full_path.is_file():
            res.errors.append(Violation(location=f"src/framework/{rel_srv}", message="Missing framework subsystem implementation file"))
            continue
        text = full_path.read_text(encoding="utf-8", errors="replace")
        missing = [c for c in required_consts if not re.search(rf"const\s+{c}\b", text)]
        if missing:
            res.errors.append(
                Violation(location=f"src/framework/{rel_srv}", message=f"Missing manifest constants: {', '.join(missing)}")
            )
    return res


def check_facade_boundary_isolation(ctx: WorkspaceContext) -> RuleResult:
    """R10: Block external references to any framework internal/ class from app, game, or test."""
    internal_symbols: Dict[str, str] = {}
    for res_path, cls_name in ctx.global_classes.items():
        if res_path.startswith("res://src/framework/") and "/internal/" in res_path:
            internal_symbols[cls_name] = res_path

    res = RuleResult(
        rule_id="R10",
        title="Facade Boundary Isolation",
        pass_summary=f"Facade boundary isolation verified across {len(internal_symbols)} internal classes",
        fail_header="Direct reference to framework internal/ class outside framework",
    )
    if not internal_symbols:
        return res

    re_ident = re.compile(r"\b([A-Z][A-Za-z0-9_]*)\b")
    for sf in ctx.iter_files(prefixes=("src/game/", "src/test/"), exts=(".gd",)):
        for ln, line in sf.code_lines:
            stripped = WorkspaceContext.strip_gd_strings(line)
            for m in re_ident.finditer(stripped):
                sym = m.group(1)
                if sym in internal_symbols:
                    res.errors.append(
                        Violation(
                            location=f"{sf.rel_path}:{ln}",
                            message=f"Forbidden internal class '{sym}' from '{internal_symbols[sym]}'",
                        )
                    )
    return res


def check_global_class_references(ctx: WorkspaceContext) -> RuleResult:
    """R15: Forbid redundant preload/load aliases of scripts that already declare class_name."""
    res = RuleResult(
        rule_id="R15",
        title="Global Class Reference",
        pass_summary="Global class reference (zero redundant preload aliases of class_name scripts)",
        fail_header="Redundant script preload/load alias of a global class_name (reference the class directly)",
    )
    re_load = re.compile(r'\b(?:pre)?load\(\s*"(res://src/[^"]+\.gd)"\s*\)')
    for sf in ctx.iter_files(prefixes=("src/",), exts=(".gd",)):
        for ln, line in sf.code_lines:
            for m in re_load.finditer(line):
                target = m.group(1)
                if target in ctx.global_classes:
                    res.errors.append(
                        Violation(
                            location=f"{sf.rel_path}:{ln}",
                            message=f"Use global '{ctx.global_classes[target]}' instead of loading '{target}'",
                        )
                    )
    return res
