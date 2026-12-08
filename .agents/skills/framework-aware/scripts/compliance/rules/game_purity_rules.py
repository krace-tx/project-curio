# -*- coding: utf-8 -*-
"""3+1 & Addressables slice_plan.json symbol firewall, module class prefix, anti-God-class budget, and living doc gates (R17 ~ R20)."""

from __future__ import annotations

import json
import re
from typing import Dict, List, Optional, Tuple

from ..context import WorkspaceContext
from ..models import RuleResult, Violation
from .architecture_rules import (
    APP_SUBDIRS,
    FRAMEWORK_CORE_SUBDIRS,
    FRAMEWORK_DOMAIN_MODULES,
    FRAMEWORK_OPTIONAL_CORE_SUBDIRS,
    MODULE_DOMAIN_FOLDERS,
    strip_module_prefix,
)

# Relative path of generated ScenePaths registry inside src/
SCENE_PATHS_REL = "app/boot/generated/scene_paths.gd"
# Only scripts inside a feature module's dedicated api/ directory are externally reachable contracts
_PUBLIC_CONTRACT_RE = re.compile(r"^api/[a-z0-9_]+\.gd$")


def _strip_gd_strings(line: str) -> str:
    """Replace contents of single/double-quoted string literals with empty quotes."""
    out: List[str] = []
    in_single = False
    in_double = False
    escaped = False
    for ch in line:
        if escaped:
            escaped = False
            continue
        if ch == "\\":
            escaped = True
            continue
        if ch == "'" and not in_double:
            in_single = not in_single
            out.append(ch)
        elif ch == '"' and not in_single:
            in_double = not in_double
            out.append(ch)
        elif not in_single and not in_double:
            out.append(ch)
    return "".join(out)


def _snake_to_pascal(name: str) -> str:
    return "".join(part.capitalize() for part in name.split("_") if part)


def _allowed_prefixes_for_module(mod_name: str) -> Optional[Tuple[str, ...]]:
    short = strip_module_prefix(mod_name)
    return (_snake_to_pascal(short),)


def _is_public_contract(sub_rel: str) -> bool:
    """Return True when module-relative path resides in the dedicated api/ contract folder."""
    return bool(_PUBLIC_CONTRACT_RE.match(sub_rel))


def _check_features_to_features_ref(src_mod: str, src_sub_rel: str, tgt_mod: str, tgt_sub_rel: str, tgt_rel: str) -> Tuple[bool, str]:
    """Validate intra-module layer direction, features/core purity, and per-module api/ isolation."""
    if src_mod == tgt_mod:
        if src_sub_rel.startswith(("model/", "domain/", "data/")) and tgt_sub_rel.startswith(("views/", "flows/", "api/")):
            return False, f"Headless model/data cannot depend upward on api, flow, or presentation 'src/{tgt_rel}'"
        return True, ""
    if src_mod == "core":
        return False, f"Shared base 'features/core/' cannot depend upward on feature module '{tgt_mod}' via 'src/{tgt_rel}'"
    if src_sub_rel.startswith("api/") and tgt_mod != "core":
        return False, f"Module '{src_mod}/api/' may only dispatch internal '{src_mod}' layers or 'features/core/', never sibling '{tgt_mod}'"
    if tgt_mod != "core" and not _is_public_contract(tgt_sub_rel):
        return False, f"Module '{src_mod}' must link '{tgt_mod}' solely via '{tgt_mod}/api/', never internal 'src/{tgt_rel}'"
    return True, ""


def _check_app_to_features_ref(ctx: WorkspaceContext, src_sub: str, tgt_rel: str) -> Tuple[bool, str]:
    """Validate reference from src/app/ into src/features/."""
    if src_sub != "boot":
        return False, f"'src/app/{src_sub}/' cannot depend upward on 'src/features/'"
    tgt_mod, tgt_mod_sub = ctx.resolve_module_owner(f"src/{tgt_rel}")
    if tgt_mod and tgt_mod != "core" and not _is_public_contract(tgt_mod_sub):
        return False, f"'src/app/boot/' must access '{tgt_mod}' solely via '{tgt_mod}/api/', not 'src/{tgt_rel}'"
    return True, ""


def _check_app_layer_ref(ctx: WorkspaceContext, src_sub: str, tgt_layer: str, tgt_sub: str, tgt_rel: str) -> Tuple[bool, str]:
    """Validate reference originating from src/app/ into app sublayers or features."""
    if tgt_layer == "features":
        return _check_app_to_features_ref(ctx, src_sub, tgt_rel)
    if tgt_layer != "app" or src_sub == tgt_sub:
        return True, ""
    if src_sub == "ui" and tgt_sub in {"settings", "account", "session", "boot"}:
        return False, f"'src/app/ui/' cannot depend upward on 'src/app/{tgt_sub}/'"
    if src_sub in {"settings", "account"} and tgt_sub in {"session", "boot"} and tgt_rel != SCENE_PATHS_REL:
        return False, f"'src/app/{src_sub}/' cannot depend upward on 'src/app/{tgt_sub}/' via 'src/{tgt_rel}'"
    if src_sub == "session" and tgt_sub == "boot" and tgt_rel != SCENE_PATHS_REL:
        return False, f"'src/app/session/' cannot depend upward on 'src/app/boot/' via 'src/{tgt_rel}'"
    return True, ""


def _split_layer_sub(rel_path: str) -> Tuple[str, str]:
    """Extract top-level layer and optional second-level directory segment."""
    parts = rel_path.split("/")
    return parts[0], (parts[1] if len(parts) >= 2 else "")


def _is_allowed_layer_ref(ctx: WorkspaceContext, src_rel: str, tgt_rel: str) -> Tuple[bool, str]:
    """Enforce pack reachability, app/features layering, and per-module api/ firewall."""
    if src_rel == tgt_rel:
        return True, ""
    src_pack = ctx.resolve_pack_owner(src_rel)
    tgt_pack = ctx.resolve_pack_owner(tgt_rel)
    if not ctx.is_pack_reachable(src_pack, tgt_pack):
        return False, f"Pack firewall violation: '{src_pack}' cannot statically reference isolated pack '{tgt_pack}' via 'src/{tgt_rel}'"

    src_layer, src_sub = _split_layer_sub(src_rel)
    tgt_layer, tgt_sub = _split_layer_sub(tgt_rel)
    if src_layer == "app":
        return _check_app_layer_ref(ctx, src_sub, tgt_layer, tgt_sub, tgt_rel)
    if src_layer == "features" and tgt_layer == "app":
        allowed = tgt_sub != "boot" or tgt_rel == SCENE_PATHS_REL
        return (True, "") if allowed else (False, f"'src/features/' cannot reference internal boot script 'src/{tgt_rel}'")
    if src_layer == "features" and tgt_layer == "features":
        src_mod, src_sub_rel = ctx.resolve_module_owner(f"src/{src_rel}")
        tgt_mod, tgt_sub_rel = ctx.resolve_module_owner(f"src/{tgt_rel}")
        return _check_features_to_features_ref(src_mod, src_sub_rel, tgt_mod, tgt_sub_rel, tgt_rel)
    return True, ""


FRAMEWORK_DOMAIN_DAG: Dict[str, Tuple[str, ...]] = {
    "core": ("core",),
    "platform": ("core", "platform"),
    "device": ("core", "device"),
    "content": ("core", "platform", "content"),
    "systems": ("core", "content", "systems"),
    "media": ("core", "platform", "content", "media"),
    "runtime": ("core", "platform", "content", "media", "device", "systems", "runtime"),
}

CORE_SUBDIR_DAG: Dict[str, Tuple[str, ...]] = {
    "result": ("result",),
    "logging": ("logging",),
    "async": ("result", "logging", "async"),
    "codec": ("result", "codec"),
    "memory": ("memory",),
    "crypto": ("result", "crypto"),
    "lifecycle": ("result", "async", "lifecycle"),
    "math": ("result", "math"),
    "reactive": ("result", "lifecycle", "reactive"),
    "di": ("result", "lifecycle", "di"),
}


def _is_allowed_framework_ref(src_fw_rel: str, tgt_fw_rel: str) -> Tuple[bool, str]:
    """Enforce framework 6-domain + runtime unidirectional DAG, core internal DAG, and submodule internal isolation."""
    if src_fw_rel == tgt_fw_rel:
        return True, ""

    src_parts = src_fw_rel.split("/")
    tgt_parts = tgt_fw_rel.split("/")
    src_layer = src_parts[0]
    tgt_layer = tgt_parts[0]

    allowed_targets = FRAMEWORK_DOMAIN_DAG.get(src_layer)
    if allowed_targets is not None and tgt_layer not in allowed_targets:
        return (
            False,
            f"Domain '{src_layer}/' cannot depend on '{tgt_layer}/' via 'src/framework/{tgt_fw_rel}' "
            f"(allowed: {list(allowed_targets)})",
        )

    if src_layer == "core" and tgt_layer == "core" and len(src_parts) >= 2 and len(tgt_parts) >= 2:
        src_sub = src_parts[1]
        tgt_sub = tgt_parts[1]
        allowed_core_subs = CORE_SUBDIR_DAG.get(src_sub)
        if allowed_core_subs is not None and tgt_sub not in allowed_core_subs:
            return (
                False,
                f"Core subdomain 'core/{src_sub}/' cannot depend on 'core/{tgt_sub}/' via 'src/framework/{tgt_fw_rel}'",
            )
        return True, ""

    if src_layer != "runtime" and "/internal/" in f"/{tgt_fw_rel}":
        src_mod = f"{src_layer}/{src_parts[1]}" if len(src_parts) >= 2 else src_layer
        tgt_mod = f"{tgt_layer}/{tgt_parts[1]}" if len(tgt_parts) >= 2 else tgt_layer
        if src_mod != tgt_mod:
            return (
                False,
                f"Module '{src_mod}' cannot reach into '{tgt_mod}/internal/' via 'src/framework/{tgt_fw_rel}'",
            )

    return True, ""


def check_game_domain_and_folder_purity(ctx: WorkspaceContext) -> RuleResult:
    """R17: Enforce framework 6-domain DAG, 3+1 and Addressables slice_plan.json symbol/path firewall, and folder purity."""
    res = RuleResult(
        rule_id="R17",
        title="Framework 6-Domain & 3+1 Symbol Firewall",
        pass_summary="Framework 6-domain DAG, 3+1 pack firewall, and folder purity contracts verified",
        fail_header="Framework 6-domain DAG, cross-pack, cross-module, or folder purity contract violation",
    )

    fw_symbol_to_rel: Dict[str, str] = {}
    symbol_to_rel: Dict[str, str] = {}
    for res_path, cls_name in ctx.global_classes.items():
        if res_path.startswith("res://src/framework/"):
            fw_symbol_to_rel[cls_name] = res_path[len("res://src/framework/") :]
        elif res_path.startswith(("res://src/app/", "res://src/features/")):
            symbol_to_rel[cls_name] = res_path[len("res://src/") :]

    re_ident = re.compile(r"\b([A-Z][A-Za-z0-9_]*)\b")
    re_fw_path = re.compile(r"res://src/framework/([A-Za-z0-9_\-./]+)")
    re_src_path = re.compile(r"res://src/((?:app|features)/[A-Za-z0-9_\-./]+)")
    re_self_class = re.compile(r"^class_name\s+([A-Za-z_][A-Za-z0-9_]*)")

    fw_checked = 0
    for sf in ctx.iter_files(prefixes=("src/framework/",), exts=(".gd", ".tscn", ".tres")):
        fw_checked += 1
        src_fw_rel = sf.rel_path[len("src/framework/") :]
        for ln, line in sf.code_lines:
            for m_path in re_fw_path.finditer(line):
                tgt_fw_rel = m_path.group(1)
                ok, reason = _is_allowed_framework_ref(src_fw_rel, tgt_fw_rel)
                if not ok:
                    res.errors.append(Violation(location=f"{sf.rel_path}:{ln}", message=reason))
            if sf.ext != ".gd":
                continue
            stripped_code = _strip_gd_strings(line).strip()
            if re_self_class.match(stripped_code):
                continue
            for m_id in re_ident.finditer(stripped_code):
                sym = m_id.group(1)
                tgt_fw_sym = fw_symbol_to_rel.get(sym)
                if tgt_fw_sym:
                    ok, reason = _is_allowed_framework_ref(src_fw_rel, tgt_fw_sym)
                    if not ok:
                        res.errors.append(
                            Violation(location=f"{sf.rel_path}:{ln}", message=f"Forbidden symbol '{sym}': {reason}")
                        )

    re_domain_node_ext = re.compile(
        r"^extends\s+(Node|Control|CanvasItem|CanvasLayer|Node2D|Node3D|CharacterBody2D|CharacterBody3D|"
        r"RigidBody2D|RigidBody3D|StaticBody2D|StaticBody3D|Area2D|Area3D|Viewport|SubViewport|Window|"
        r"BaseScene|BaseView|BaseDialog)\b"
    )
    re_domain_node_new = re.compile(
        r"\b(Node|Control|CanvasItem|CanvasLayer|Node2D|Node3D|CharacterBody2D|CharacterBody3D|"
        r"RigidBody2D|RigidBody3D|StaticBody2D|StaticBody3D|Area2D|Area3D|SubViewport)\.new\s*\("
    )
    re_rule_side_effect = re.compile(r"\b(App|EventBus)\b")
    re_view_violation = re.compile(r"\b(CommandBus|[A-Z][A-Za-z0-9_]*Cmd)\b|\bApp\.(storage|net|auth)\b")

    biz_checked = 0
    for sf in ctx.iter_files(prefixes=("src/app/", "src/features/"), exts=(".gd", ".tscn", ".tres")):
        biz_checked += 1
        src_rel = sf.rel_path[len("src/") :]
        src_mod, src_sub_rel = ctx.resolve_module_owner(sf.rel_path) if src_rel.startswith("features/") else ("", "")
        is_headless_data = bool(src_mod and src_sub_rel.startswith(("domain/", "data/")))
        is_pure_rule = is_headless_data and sf.path.name.endswith("_rule.gd")
        is_dumb_view = bool(src_mod and (src_sub_rel.startswith("views/") or src_sub_rel.startswith("hud/")))
        is_scene_paths = src_rel == SCENE_PATHS_REL

        for ln, line in sf.code_lines:
            if not is_scene_paths:
                for m_path in re_src_path.finditer(line):
                    tgt_rel = m_path.group(1)
                    ok, reason = _is_allowed_layer_ref(ctx, src_rel, tgt_rel)
                    if not ok:
                        res.errors.append(Violation(location=f"{sf.rel_path}:{ln}", message=reason))

            if sf.ext != ".gd":
                continue

            stripped_code = _strip_gd_strings(line).strip()
            if re_self_class.match(stripped_code):
                continue

            for m_id in re_ident.finditer(stripped_code):
                sym = m_id.group(1)
                tgt_rel_sym = symbol_to_rel.get(sym)
                if tgt_rel_sym:
                    ok, reason = _is_allowed_layer_ref(ctx, src_rel, tgt_rel_sym)
                    if not ok:
                        res.errors.append(
                            Violation(location=f"{sf.rel_path}:{ln}", message=f"Forbidden symbol '{sym}': {reason}")
                        )

            if is_headless_data:
                if re_domain_node_ext.match(stripped_code) or re_domain_node_new.search(stripped_code):
                    res.errors.append(
                        Violation(
                            location=f"{sf.rel_path}:{ln}",
                            message=f"Headless data script must not inherit or instantiate Node: {stripped_code}",
                        )
                    )
                if is_pure_rule:
                    m_se = re_rule_side_effect.search(stripped_code)
                    if m_se:
                        res.errors.append(
                            Violation(
                                location=f"{sf.rel_path}:{ln}",
                                message=f"Pure rule script cannot touch '{m_se.group(0)}'",
                            )
                        )

            if is_dumb_view:
                m_vv = re_view_violation.search(stripped_code)
                if m_vv:
                    res.errors.append(
                        Violation(
                            location=f"{sf.rel_path}:{ln}",
                            message=f"Pure presentation view cannot touch '{m_vv.group(0)}'; emit signal upward",
                        )
                    )

    res.pass_summary = (
        f"Framework 6-domain DAG and 3+1 firewall verified across {fw_checked} framework and {biz_checked} business files"
    )
    return res


def check_module_class_prefixes(ctx: WorkspaceContext) -> RuleResult:
    """R18: Enforce PascalCase module prefix on class_name declarations under src/features/."""
    res = RuleResult(
        rule_id="R18",
        title="Module Namespace Class Prefix",
        pass_summary="Module class_name namespace prefixes (100% aligned with module names)",
        fail_header="Module class_name prefix mismatch under 'src/features/'",
    )
    re_class = re.compile(r"^class_name\s+([A-Za-z_][A-Za-z0-9_]*)")
    checked = 0
    for sf in ctx.iter_files(prefixes=("src/features/",), exts=(".gd",)):
        mod_name, sub_rel = ctx.resolve_module_owner(sf.rel_path)
        if not mod_name:
            continue
        allowed_prefixes = _allowed_prefixes_for_module(mod_name)
        if allowed_prefixes is None:
            continue
        for ln, line in sf.code_lines[:40]:
            m = re_class.match(line.strip())
            if m:
                checked += 1
                cls_name = m.group(1)
                if not any(cls_name.startswith(p) for p in allowed_prefixes):
                    res.errors.append(
                        Violation(
                            location=f"{sf.rel_path}:{ln}",
                            message=f"Class '{cls_name}' in '{mod_name}' must start with one of {allowed_prefixes}",
                        )
                    )
                break
    res.pass_summary = f"Module class_name namespace prefixes ({checked} classes verified)"
    return res


def check_anti_god_class_budgets(ctx: WorkspaceContext) -> RuleResult:
    """R19: Enforce anti-God-class effective line budgets on files and functions inside app/features."""
    res = RuleResult(
        rule_id="R19",
        title="Anti-God-Class File & Function Line Breakers",
        pass_summary="Anti-God-class line breakers (shell <= 140, script <= 220, func <= 55 effective lines)",
        fail_header="God-class file or monolithic function line budget exceeded",
    )
    shell_max = 140
    script_max = 220
    func_max = 55
    re_func = re.compile(r"^(?:@abstract\s+|@rpc[^\s]*\s+|static\s+)*func\s+([A-Za-z_][A-Za-z0-9_]*)\s*\(")

    checked_files = 0
    max_seen_lines = 0
    for sf in ctx.iter_files(
        prefixes=("src/app/", "src/features/"),
        exts=(".gd",),
    ):
        fname = sf.path.name
        checked_files += 1
        eff_lines = len(sf.code_lines)
        if eff_lines > max_seen_lines:
            max_seen_lines = eff_lines
        is_shell = fname.endswith(("_screen.gd", "_stage.gd", "_actor.gd", "_module.gd")) or fname in {
            "boot_scene.gd",
            "bootstrap_scene.gd",
        }
        budget = shell_max if is_shell else script_max
        if eff_lines > budget:
            kind = "Assembly shell" if is_shell else "App/module script"
            res.errors.append(
                Violation(
                    location=sf.rel_path,
                    message=f"{kind} has {eff_lines} effective lines (hard limit <= {budget}; decompose responsibilities)",
                )
            )

        active_func: Optional[Tuple[str, int, int, int]] = None
        for ln, raw_code in sf.code_lines:
            stripped = raw_code.lstrip("\t ")
            indent = len(raw_code) - len(stripped)
            if active_func is not None:
                fn_name, fn_ln, fn_indent, fn_count = active_func
                if indent > fn_indent or stripped.startswith(")"):
                    active_func = (fn_name, fn_ln, fn_indent, fn_count + 1)
                    continue
                if fn_count > func_max:
                    res.errors.append(
                        Violation(
                            location=f"{sf.rel_path}:{fn_ln}",
                            message=f"Function '{fn_name}()' has {fn_count} effective lines (hard limit <= {func_max})",
                        )
                    )
                active_func = None

            m_fn = re_func.match(stripped)
            if m_fn:
                active_func = (m_fn.group(1), ln, indent, 1)

        if active_func is not None:
            fn_name, fn_ln, _, fn_count = active_func
            if fn_count > func_max:
                res.errors.append(
                    Violation(
                        location=f"{sf.rel_path}:{fn_ln}",
                        message=f"Function '{fn_name}()' has {fn_count} effective lines (hard limit <= {func_max})",
                    )
                )

    res.pass_summary = (
        f"Anti-God-class budgets ({checked_files} scripts verified, max file {max_seen_lines} lines <= 220, func <= 55)"
    )
    return res


def check_living_docs_and_links(ctx: WorkspaceContext) -> RuleResult:
    """R20: Verify living _doc_*.md coverage, markdown link targets, ScenePaths targets, and keyword_matrix.md."""
    res = RuleResult(
        rule_id="R20",
        title="Living Architecture Docs & Link Integrity",
        pass_summary="Living _doc_*.md coverage, markdown links, ScenePaths, and keyword_matrix.md verified",
        fail_header="Missing _doc_*.md architecture guide or broken documentation target",
    )

    src_root = ctx.root / "src"
    fw_root = src_root / "framework"
    required_docs = [
        fw_root / "_doc_framework.md",
        fw_root / "_doc_module_standard.md",
        fw_root / "core" / "_doc_core.md",
        fw_root / "runtime" / "_doc_runtime.md",
        fw_root / "runtime" / "autoload" / "_doc_autoload.md",
    ]
    for sub in sorted(FRAMEWORK_CORE_SUBDIRS):
        required_docs.append(fw_root / "core" / sub / f"_doc_{sub}.md")
    for opt_sub in sorted(FRAMEWORK_OPTIONAL_CORE_SUBDIRS):
        opt_dir = fw_root / "core" / opt_sub
        if opt_dir.is_dir():
            required_docs.append(opt_dir / f"_doc_{opt_sub}.md")
    for domain, mods in sorted(FRAMEWORK_DOMAIN_MODULES.items()):
        dom_root = fw_root / domain
        required_docs.append(dom_root / f"_doc_{domain}.md")
        for mod in sorted(mods):
            required_docs.append(dom_root / mod / f"_doc_{mod}.md")
    if (src_root / "test").is_dir():
        required_docs.append(src_root / "test" / "_doc_test.md")

    has_app = (src_root / "app").is_dir()
    has_assets = (src_root / "assets").is_dir()
    has_features = (src_root / "features").is_dir()
    if has_app:
        required_docs.append(src_root / "app" / "_doc_app.md")
        for sub in sorted(APP_SUBDIRS):
            sub_dir = src_root / "app" / sub
            if sub_dir.is_dir():
                required_docs.append(sub_dir / f"_doc_{sub}.md")
    if has_assets:
        required_docs.append(src_root / "assets" / "_doc_assets.md")
    if has_features:
        required_docs.append(src_root / "features" / "_doc_features.md")
        for dom in MODULE_DOMAIN_FOLDERS:
            dom_dir = src_root / "features" / dom
            if dom_dir.is_dir():
                required_docs.append(dom_dir / f"_doc_{dom}.md")
        for _, mod_dir, _ in ctx.module_dirs:
            required_docs.append(mod_dir / f"_doc_{mod_dir.name}.md")

    required_docs = list(dict.fromkeys(required_docs))

    for doc_fp in required_docs:
        if not doc_fp.is_file():
            rel = doc_fp.relative_to(ctx.root).as_posix()
            res.errors.append(Violation(location=rel, message="Missing mandatory living architecture document"))

    catalog_fp = ctx.root / "addressables" / "runtime_catalog.json"
    checked_scene_consts = 0
    if catalog_fp.is_file():
        try:
            cat_data = json.loads(catalog_fp.read_text(encoding="utf-8"))
            entries = cat_data.get("entries", {}) if isinstance(cat_data, dict) else {}
            if isinstance(entries, dict):
                for key_name, meta in entries.items():
                    if not isinstance(meta, dict):
                        continue
                    vpath = str(meta.get("path", ""))
                    if vpath.startswith("res://"):
                        checked_scene_consts += 1
                        rel_target = vpath[len("res://") :]
                        if not (ctx.root / rel_target).is_file():
                            res.errors.append(
                                Violation(
                                    location="addressables/runtime_catalog.json",
                                    message=f"Addressable entry '{key_name}' target missing on disk: '{vpath}'",
                                )
                            )
        except (OSError, json.JSONDecodeError) as exc:
            res.errors.append(
                Violation(location="addressables/runtime_catalog.json", message=f"Invalid runtime_catalog.json: {exc}")
            )

    re_inline_code = re.compile(r"`[^`]*`")
    re_md_link = re.compile(r"!?\[[^\]]*\]\(([^)]+)\)")
    re_fence = re.compile(r"^\s*(`{3,}|~{3,})")
    checked_links = 0

    for sf in ctx.iter_files(
        prefixes=("src/framework/", "src/app/", "src/assets/", "src/features/", "src/test/", "docs/"),
        exts=(".md",),
    ):
        in_fence = False
        fence_marker = ""
        for ln, raw_line in enumerate(sf.lines, start=1):
            m_f = re_fence.match(raw_line)
            if m_f:
                marker = m_f.group(1)
                if not in_fence:
                    in_fence = True
                    fence_marker = marker[0] * len(marker)
                elif raw_line.lstrip().startswith(fence_marker):
                    in_fence = False
                continue
            if in_fence:
                continue

            scrubbed = re_inline_code.sub("", raw_line)
            for m_lnk in re_md_link.finditer(scrubbed):
                raw_target = m_lnk.group(1).strip()
                if not raw_target:
                    continue
                target = raw_target.split()[0]
                if target.startswith(("http://", "https://", "mailto:", "conversation://", "#")):
                    continue
                target = target.split("#", 1)[0]
                if not target or any(ch in target for ch in ("<", ">", "*", "{", "}")):
                    continue
                if target.startswith("res://"):
                    resolved = (ctx.root / target[len("res://") :]).resolve()
                elif target.startswith("file:///"):
                    resolved = (ctx.root / target[len("file:///") :]).resolve()
                else:
                    resolved = (sf.path.parent / target).resolve()
                checked_links += 1
                if not resolved.exists():
                    res.errors.append(
                        Violation(
                            location=f"{sf.rel_path}:{ln}",
                            message=f"Broken markdown link target '{raw_target}'",
                        )
                    )

    kw_matrix = ctx.root / ".agents" / "skills" / "framework-aware" / "references" / "keyword_matrix.md"
    re_repo_path = re.compile(r"`((?:src|addons|addressables|docs|art|\.agents)/[A-Za-z0-9_./\-]+)`")
    checked_matrix_paths = 0
    if kw_matrix.is_file():
        for ln, line in enumerate(kw_matrix.read_text(encoding="utf-8", errors="replace").splitlines(), start=1):
            for m_p in re_repo_path.finditer(line):
                rel_p = m_p.group(1)
                checked_matrix_paths += 1
                if not (ctx.root / rel_p).exists():
                    res.errors.append(
                        Violation(
                            location=f".agents/skills/framework-aware/references/keyword_matrix.md:{ln}",
                            message=f"Non-existent path in keyword matrix: '{rel_p}'",
                        )
                    )
    else:
        res.errors.append(
            Violation(
                location=".agents/skills/framework-aware/references/keyword_matrix.md",
                message="Missing keyword_matrix.md routing index",
            )
        )

    res.pass_summary = (
        f"Living _doc_*.md & link integrity ({len(required_docs)} docs, {checked_scene_consts} Addressables entries, "
        f"{checked_links} links, {checked_matrix_paths} matrix paths verified)"
    )
    return res
