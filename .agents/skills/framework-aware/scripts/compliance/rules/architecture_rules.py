# -*- coding: utf-8 -*-
"""Structural & architectural boundary rules for R05, R06, R09, R10, and R15."""

from __future__ import annotations

import json
import re
from pathlib import Path
from typing import Dict, Set

from ..context import MODULE_STRUCT_DIRS, WorkspaceContext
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
APP_SUBDIRS: Set[str] = {"boot", "settings", "account", "session", "ui"}
MODULE_DOMAIN_FOLDERS = ("core", "lobby", "meta", "gameplay", "content")
MODULE_CONTAINER_DOMAINS = {"meta", "gameplay", "content"}
SINGLE_MODULES = {"core", "lobby"}
PACKED_DOMAINS = {"gameplay", "content"}
MODULE_DOMAIN_PREFIXES = tuple(f"{d}_" for d in MODULE_DOMAIN_FOLDERS)


def strip_module_prefix(mod_name: str) -> str:
    for prefix in MODULE_DOMAIN_PREFIXES:
        if mod_name.startswith(prefix) and len(mod_name) > len(prefix):
            return mod_name[len(prefix) :]
    return mod_name


def module_asset_domain(mod_id: str) -> str:
    """Resolve canonical asset subject token from module id, stripping chapter prefixes like ch1_."""
    short = strip_module_prefix(mod_id)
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


def _validate_pack_manifest(
    mod_dir: Path,
    domain: str,
    short_name: str,
    rel_dir: str,
    re_snake: re.Pattern,
    seen_pack_ids: dict,
    res: RuleResult,
) -> None:
    pack_path = mod_dir / "pack.json"
    if not pack_path.is_file():
        return
    rel_pack = f"{rel_dir}/pack.json"
    try:
        data = json.loads(pack_path.read_text(encoding="utf-8"))
    except (OSError, json.JSONDecodeError) as exc:
        res.errors.append(Violation(location=rel_pack, message=f"Invalid JSON in pack.json: {exc}"))
        return

    if not isinstance(data, dict):
        res.errors.append(Violation(location=rel_pack, message="pack.json must be a JSON object"))
        return

    canonical_short = re.sub(r"^ch\d+_", "", short_name)
    pack_id = data.get("id")
    valid_id = (
        isinstance(pack_id, str)
        and pack_id != "base"
        and bool(re_snake.match(pack_id))
        and pack_id.startswith(f"{domain}_")
        and (pack_id == f"{domain}_{short_name}" or pack_id == f"{domain}_{canonical_short}")
    )
    if not valid_id:
        res.errors.append(
            Violation(
                location=rel_pack,
                message=f"'id' must be non-'base' snake_case matching '{domain}_{canonical_short}'",
            )
        )
    elif pack_id in seen_pack_ids:
        res.errors.append(
            Violation(
                location=rel_pack,
                message=f"Duplicate pack id '{pack_id}' (already at '{seen_pack_ids[pack_id]}')",
            )
        )
    else:
        seen_pack_ids[pack_id] = rel_dir

    if "stage" in data and data.get("stage") not in {"boot", "on_demand"}:
        res.errors.append(Violation(location=rel_pack, message="'stage' must be 'boot' or 'on_demand'"))
    if "ship_in_base" in data and not isinstance(data.get("ship_in_base"), bool):
        res.errors.append(Violation(location=rel_pack, message="'ship_in_base' must be a boolean"))
    if "restart_required" in data and not isinstance(data.get("restart_required"), bool):
        res.errors.append(Violation(location=rel_pack, message="'restart_required' must be a boolean"))
    if "dependencies" in data:
        deps = data.get("dependencies")
        if not isinstance(deps, list) or not all(isinstance(item, str) for item in deps):
            res.errors.append(Violation(location=rel_pack, message="'dependencies' must be an array of strings"))


def _dir_contains_module(directory: Path) -> bool:
    for child in directory.iterdir():
        if not child.is_dir() or child.name.startswith("."):
            continue
        if WorkspaceContext.is_module_dir(child):
            return True
        if _dir_contains_module(child):
            return True
    return False


def _has_real_content(directory: Path) -> bool:
    for fp in directory.rglob("*"):
        if not fp.is_file():
            continue
        if fp.name in {".gitkeep", ".DS_Store", ".gdignore"} or fp.name.endswith((".uid", ".import")):
            continue
        if fp.name.startswith("_doc_") and fp.name.endswith(".md"):
            continue
        return True
    return False


def _validate_module_dir(
    mod_dir: Path,
    domain: str,
    root: Path,
    re_snake: re.Pattern,
    seen_pack_ids: dict,
    res: RuleResult,
) -> None:
    rel_dir = mod_dir.relative_to(root).as_posix()
    dir_name = mod_dir.name
    if not re_snake.match(dir_name):
        res.errors.append(Violation(location=rel_dir, message="Module directory name must be lowercase snake_case"))
        return

    if (mod_dir / "pack.json").is_file():
        res.errors.append(
            Violation(
                location=f"{rel_dir}/pack.json",
                message="Legacy pack.json is retired; configure groups in res://addressables/groups/",
            )
        )

    allowed_doc = f"_doc_{dir_name}.md"
    for child in sorted(mod_dir.iterdir()):
        if child.name.startswith("."):
            continue
        if child.is_file():
            is_allowed_root = (
                child.name == allowed_doc
                or child.name.endswith((".gd", ".gd.uid", ".tscn"))
            )
            if not is_allowed_root:
                res.errors.append(
                    Violation(
                        location=f"{rel_dir}/{child.name}",
                        message=f"Unexpected root file in module (allowed: {allowed_doc}, *.gd, *.tscn)",
                    )
                )
            continue

        if child.name not in MODULE_STRUCT_DIRS:
            res.errors.append(
                Violation(
                    location=f"{rel_dir}/{child.name}",
                    message=f"Non-standard module directory '{child.name}/' (allowed: {sorted(MODULE_STRUCT_DIRS)})",
                )
            )
            continue

        if child.name in {"api", "assets", "tables", "native"} and not _has_real_content(child):
            res.errors.append(
                Violation(
                    location=f"{rel_dir}/{child.name}",
                    message=f"Empty directory '{child.name}/' must not be pre-created without real files",
                )
            )


def _validate_container_domain(
    dom_dir: Path,
    root: Path,
    re_snake: re.Pattern,
    seen_pack_ids: dict,
    res: RuleResult,
) -> None:
    """Validate Level-2 container domain folder under src/features/ and any Level-3 child modules."""
    dom = dom_dir.name
    expected_doc = f"_doc_{dom}.md"
    for item in sorted(dom_dir.iterdir()):
        if item.name.startswith("."):
            continue
        if item.is_file():
            if item.name != expected_doc and not item.name.endswith(".uid"):
                res.errors.append(
                    Violation(
                        location=f"src/features/{dom}/{item.name}",
                        message=f"Container domain 'src/features/{dom}/' root may only hold '{expected_doc}' and child module folders",
                    )
                )
        else:
            _validate_module_dir(item, dom, root, re_snake, seen_pack_ids, res)


def _validate_features_dir(
    features_root: Path,
    root: Path,
    re_snake: re.Pattern,
    seen_pack_ids: dict,
    res: RuleResult,
) -> None:
    """Validate Level-2 domain closed set under src/features/."""
    allowed_domains = set(MODULE_DOMAIN_FOLDERS)
    for child in sorted(features_root.iterdir()):
        if child.name.startswith("."):
            continue
        if child.is_file():
            if child.name != "_doc_features.md" and not child.name.endswith(".uid"):
                res.errors.append(
                    Violation(
                        location=f"src/features/{child.name}",
                        message="Root of 'src/features/' may only contain '_doc_features.md' and Level-2 domain directories",
                    )
                )
            continue
        if child.name not in allowed_domains:
            res.errors.append(
                Violation(
                    location=f"src/features/{child.name}",
                    message=f"Unexpected directory inside 'src/features/'; allowed Level-2 domains: {sorted(allowed_domains)}",
                )
            )
            continue
        if child.name in MODULE_CONTAINER_DOMAINS:
            _validate_container_domain(child, root, re_snake, seen_pack_ids, res)
        else:
            _validate_module_dir(child, child.name, root, re_snake, seen_pack_ids, res)


def _validate_app_dir(app_root: Path, res: RuleResult) -> None:
    """Validate L1 src/app/ second-level skeleton directories and root living doc."""
    allowed_files = {"_doc_app.md"}
    for child in sorted(app_root.iterdir()):
        if child.name.startswith("."):
            continue
        if child.is_dir():
            if child.name not in APP_SUBDIRS:
                res.errors.append(
                    Violation(
                        location=f"src/app/{child.name}",
                        message=f"Unexpected subdirectory inside 'src/app/'; allowed: {sorted(APP_SUBDIRS)}",
                    )
                )
        elif child.name not in allowed_files and not child.name.endswith(".uid"):
            res.errors.append(
                Violation(
                    location=f"src/app/{child.name}",
                    message="Root of 'src/app/' may only contain '_doc_app.md' and standard subdirs",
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


def _validate_assets_dir(ctx: WorkspaceContext, assets_root: Path, re_snake: re.Pattern, seen_pack_ids: dict, res: RuleResult) -> None:
    """Validate src/assets/ root purity, snake_case bundles, zero GDScript files, and flexible pack.json specs."""
    allowed_root_files = {"_doc_assets.md", "pack.json"}
    for child in sorted(assets_root.iterdir()):
        if child.name.startswith("."):
            continue
        if child.is_file():
            if child.name not in allowed_root_files and not child.name.endswith((".uid", ".import")):
                res.errors.append(
                    Violation(
                        location=f"src/assets/{child.name}",
                        message="Root of 'src/assets/' may only contain '_doc_assets.md', 'pack.json', and bundle/media dirs",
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
            continue
        if fp.name != "pack.json":
            continue
        try:
            data = json.loads(fp.read_text(encoding="utf-8"))
        except (OSError, json.JSONDecodeError) as exc:
            res.errors.append(Violation(location=rel_fp, message=f"Invalid JSON in pack.json: {exc}"))
            continue
        if not isinstance(data, dict):
            res.errors.append(Violation(location=rel_fp, message="pack.json must be a JSON object"))
            continue
        pack_id = data.get("id")
        if not (isinstance(pack_id, str) and pack_id != "base" and bool(re_snake.match(pack_id))):
            res.errors.append(
                Violation(location=rel_fp, message="'id' must be a non-'base' lowercase snake_case string")
            )
        elif pack_id in seen_pack_ids:
            res.errors.append(
                Violation(
                    location=rel_fp,
                    message=f"Duplicate pack id '{pack_id}' (already at '{seen_pack_ids[pack_id]}')",
                )
            )
        else:
            seen_pack_ids[pack_id] = fp.parent.relative_to(ctx.root).as_posix()
        if "stage" in data and data.get("stage") not in {"boot", "on_demand"}:
            res.errors.append(Violation(location=rel_fp, message="'stage' must be 'boot' or 'on_demand'"))
        if "ship_in_base" in data and not isinstance(data.get("ship_in_base"), bool):
            res.errors.append(Violation(location=rel_fp, message="'ship_in_base' must be a boolean"))
        if "restart_required" in data and not isinstance(data.get("restart_required"), bool):
            res.errors.append(Violation(location=rel_fp, message="'restart_required' must be a boolean"))
        if "dependencies" in data:
            deps = data.get("dependencies")
            if not isinstance(deps, list) or not all(isinstance(item, str) for item in deps):
                res.errors.append(Violation(location=rel_fp, message="'dependencies' must be an array of strings"))


def check_five_layer_architecture(ctx: WorkspaceContext) -> RuleResult:
    """R06: Enforce 6-domain + runtime framework layout and 5-domain template topology under src/{framework,app,assets,features,test}."""
    res = RuleResult(
        rule_id="R06",
        title="Framework 6-Domain & Template Topology",
        pass_summary="6-domain framework layout and template topology under framework/app/assets/features/test verified",
        fail_header="Framework 6-domain topology, template directory topology, pack.json, or legacy path violation",
    )

    src_root = ctx.root / "src"
    allowed_src_dirs: Set[str] = {"framework", "app", "assets", "features", "test"}
    required_src_dirs: Set[str] = {"framework"}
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
            if active_fp.name == "mod.json":
                res.errors.append(
                    Violation(
                        location=active_fp.relative_to(ctx.root).as_posix(),
                        message="Legacy 'mod.json' is forbidden; use pack.json on on-demand packs",
                    )
                )

    fw_root = src_root / "framework"
    if fw_root.is_dir():
        _validate_framework_topology(fw_root, res)

    re_snake = re.compile(r"^[a-z][a-z0-9]*(_[a-z0-9]+)*$")
    seen_pack_ids: dict = {}
    fw_pack_fp = fw_root / "pack.json"
    if fw_pack_fp.is_file():
        try:
            pdata = json.loads(fw_pack_fp.read_text(encoding="utf-8"))
            if not isinstance(pdata, dict) or pdata.get("id") != "framework":
                res.errors.append(Violation(location="src/framework/pack.json", message="'id' must be 'framework'"))
            else:
                seen_pack_ids["framework"] = "src/framework"
        except (OSError, json.JSONDecodeError) as exc:
            res.errors.append(Violation(location="src/framework/pack.json", message=f"Invalid JSON in pack.json: {exc}"))

    app_root = src_root / "app"
    if app_root.is_dir():
        _validate_app_dir(app_root, res)

    assets_root = src_root / "assets"
    if assets_root.is_dir():
        _validate_assets_dir(ctx, assets_root, re_snake, seen_pack_ids, res)

    features_root = src_root / "features"
    if features_root.is_dir():
        _validate_features_dir(features_root, ctx.root, re_snake, seen_pack_ids, res)

    if src_root.is_dir():
        for dir_fp in ctx.iter_active_dirs(src_root):
            if dir_fp.name == "ext":
                res.errors.append(
                    Violation(
                        location=dir_fp.relative_to(ctx.root).as_posix(),
                        message="Legacy C++ 'ext/' directory forbidden; rename to 'native/'",
                    )
                )

    for sf in ctx.iter_files(prefixes=("src/app/", "src/features/", "src/test/"), exts=(".gd", ".tscn", ".tres")):
        if "/native/" in f"/{sf.rel_path}":
            res.errors.append(
                Violation(location=sf.rel_path, message="Pure C++ 'native/' directory must not contain GDScript or Godot scene/resource files")
            )
    for sf in ctx.iter_files(prefixes=("src/",), exts=(".gd", ".tscn", ".tres")):
        if sf.ext == ".tscn" and "/domain/" in sf.rel_path and sf.rel_path.startswith(("src/app/", "src/features/")):
            res.errors.append(
                Violation(location=sf.rel_path, message="Forbidden .tscn scene inside headless 'domain/' directory")
            )

    re_legacy_res_path = re.compile(
        r"res://src/(?:shared|game|resources|modules/(?:boot|hub|game)|framework/(?:contracts|infra|util|modules|servers|core/(?:utils|types|object|io)))/"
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
        r"src/(?:shared/|modules/(?:boot|hub|game)/|game/(?:shared|features|bootstrap)/|"
        r"framework/(?:contracts|infra|util|modules|servers|core/(?:utils|types|object|io))/|"
        r"framework/[a-z0-9_]+/[a-z0-9_]+/impl/|framework/runtime/impl/)"
    )
    re_legacy_mvc = re.compile(
        r"src/(?:game|modules|features|shared|app)/[A-Za-z0-9_/<>*]+/(service|services|presenter|presenters|entities)/"
    )
    for sf in ctx.iter_files(
        prefixes=("src/framework/", "src/app/", "src/assets/", "src/features/", "src/test/", "docs/"),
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
                        message=f"Legacy MVC/service path detected: {text.strip()}",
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
    """R10: Block external references to any framework internal/ class from bootstrap, modules, or test."""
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
    for sf in ctx.iter_files(prefixes=("src/app/", "src/features/", "src/test/"), exts=(".gd",)):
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
