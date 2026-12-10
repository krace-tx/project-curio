# -*- coding: utf-8 -*-
"""Game 8-layer DAG symbol firewall, class naming alignment, anti-God-class budget, and living doc gates (R17 ~ R20)."""

from __future__ import annotations

import json
import re
from pathlib import Path
from typing import Dict, List, Optional, Tuple

from ..context import GAME_LAYER_FOLDERS, WorkspaceContext
from ..models import RuleResult, Violation
from .architecture_rules import (
    FRAMEWORK_CORE_SUBDIRS,
    FRAMEWORK_DOMAIN_MODULES,
    FRAMEWORK_OPTIONAL_CORE_SUBDIRS,
)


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


def _split_segments(rel_path: str) -> Tuple[str, str, str]:
    """Extract (top_layer, sub_layer, child_slice) from path relative to src/."""
    parts = rel_path.split("/")
    top = parts[0] if len(parts) >= 1 else ""
    sub = parts[1] if len(parts) >= 2 else ""
    child = parts[2] if len(parts) >= 3 else ""
    return top, sub, child


def _resolve_scene_role(rel_path: str) -> str:
    """Resolve 4-layer role ('controller', 'presentation', 'domain', 'runtime') inside game/scenes/<scene>/..."""
    parts = rel_path.split("/")
    if len(parts) < 4:
        return ""
    role = parts[3]
    if role in {"controller", "presentation", "domain", "runtime"}:
        return role
    return "controller"


def _check_scene_layer_ref(
    src_rel: str,
    src_child: str,
    tgt_rel: str,
    tgt_sub: str,
    tgt_child: str,
) -> Tuple[bool, str]:
    """Enforce cross-scene isolation and intra-scene 4-layer DAG (controller -> {presentation,runtime,domain} -> domain)."""
    if tgt_sub == "gameplay" and tgt_child and tgt_child != "core":
        return False, f"Out-of-match 'src/game/scenes/' cannot statically reference on-demand gameplay 'src/{tgt_rel}'"
    if tgt_sub == "scenes":
        if src_child and tgt_child and src_child != tgt_child:
            return (
                False,
                f"Scene 'scenes/{src_child}/' cannot directly reference sibling 'scenes/{tgt_child}/'; route via 'GameRouter'",
            )
        src_role = _resolve_scene_role(src_rel)
        tgt_role = _resolve_scene_role(tgt_rel)
        if src_role == "domain" and tgt_role != "domain":
            return False, f"Pure scene 'domain/' cannot depend upward on '{tgt_role}' via 'src/{tgt_rel}'"
        if src_role == "presentation" and tgt_role in {"controller", "runtime"}:
            return False, f"Scene 'presentation/' cannot depend on '{tgt_role}' via 'src/{tgt_rel}'"
        if src_role == "runtime" and tgt_role in {"presentation", "controller"}:
            return False, f"Scene 'runtime/' driver cannot depend on '{tgt_role}' via 'src/{tgt_rel}'"
        return True, ""

    src_role = _resolve_scene_role(src_rel)
    if src_role == "domain":
        if tgt_sub != "services" or tgt_child != "contracts":
            return False, f"Pure scene 'domain/' may only reference 'services/contracts/' in game, not 'src/{tgt_rel}'"
    elif src_role == "presentation":
        if tgt_sub == "router":
            return False, f"Scene 'presentation/' cannot call router 'src/{tgt_rel}'; emit signal to controller"
        if tgt_sub == "services" and tgt_child != "contracts":
            return (
                False,
                f"Scene 'presentation/' may only consume DTOs from 'services/contracts/', not 'src/{tgt_rel}'",
            )
    elif src_role == "runtime":
        if tgt_sub == "widgets":
            return False, f"Scene 'runtime/' driver cannot depend on UI widgets 'src/{tgt_rel}'"
    return True, ""


def _check_game_to_game_ref(
    src_rel: str,
    src_sub: str,
    src_child: str,
    tgt_sub: str,
    tgt_child: str,
    tgt_rel: str,
    is_resource_file: bool,
) -> Tuple[bool, str]:
    """Validate strict 8-layer unidirectional DAG inside src/game/{bootstrap,ui,composition,router,services,gameplay,scenes,widgets}."""
    if src_sub == "bootstrap":
        if is_resource_file and tgt_rel.startswith("game/composition/") and tgt_rel.endswith("_manifest.tres"):
            return True, ""
        if tgt_sub != "bootstrap":
            return False, f"Boot skeleton 'src/game/bootstrap/' cannot depend upward on 'src/{tgt_rel}'"
        return True, ""

    if src_sub == "ui":
        if tgt_sub != "ui":
            return False, f"Reusable host 'src/game/ui/' cannot depend on 'src/{tgt_rel}'"
        return True, ""

    if src_sub == "composition":
        if tgt_sub == "gameplay" and tgt_child and tgt_child != "core":
            return (
                False,
                f"Top-level 'src/game/composition/' cannot statically reference on-demand gameplay pack 'src/{tgt_rel}'; target 'gameplay/core' contracts instead",
            )
        return True, ""

    if tgt_sub in {"bootstrap", "composition"}:
        return False, f"Layer 'src/game/{src_sub}/' cannot reverse-depend on '{tgt_sub}/' via 'src/{tgt_rel}'"

    if src_sub == "services":
        if tgt_sub != "services":
            return False, f"Headless 'src/game/services/' cannot depend upward on 'src/{tgt_rel}'"
        if src_child == "contracts" and tgt_child and tgt_child != "contracts":
            return False, f"Shared 'services/contracts/' cannot depend on concrete service slice 'src/{tgt_rel}'"
        if src_child and tgt_child and src_child != tgt_child and tgt_child != "contracts":
            return (
                False,
                f"Service slice 'services/{src_child}/' cannot directly cross-reference sibling 'services/{tgt_child}/'; wire cross-service events in 'game/composition/'",
            )
        return True, ""

    if src_sub == "widgets":
        if tgt_sub in {"router", "scenes", "gameplay"}:
            return False, f"Pure presentation 'src/game/widgets/' cannot depend on 'src/{tgt_rel}'"
        if tgt_sub == "services" and tgt_child != "contracts":
            return (
                False,
                f"Pure presentation 'src/game/widgets/' may only consume DTOs from 'services/contracts/', not 'src/{tgt_rel}'",
            )
        return True, ""

    if src_sub == "router":
        if tgt_sub in {"scenes", "gameplay", "widgets"}:
            return False, f"'src/game/router/' cannot statically depend on presentation or gameplay 'src/{tgt_rel}'"
        return True, ""

    if src_sub == "gameplay":
        if tgt_sub in {"services", "scenes", "widgets"}:
            return False, f"Isolated 'src/game/gameplay/' cannot depend on out-of-match layer 'src/{tgt_rel}'"
        if src_child == "core" and tgt_sub == "gameplay" and tgt_child and tgt_child != "core":
            return False, f"Shared base 'gameplay/core/' cannot depend on concrete mode 'src/{tgt_rel}'"
        if (
            src_child
            and src_child != "core"
            and tgt_sub == "gameplay"
            and tgt_child
            and tgt_child not in {"core", src_child}
        ):
            return False, f"Gameplay mode 'gameplay/{src_child}/' cannot depend on sibling mode 'src/{tgt_rel}'"
        return True, ""

    if src_sub == "scenes":
        return _check_scene_layer_ref(src_rel, src_child, tgt_rel, tgt_sub, tgt_child)

    return True, ""


def _is_allowed_layer_ref(
    ctx: WorkspaceContext,
    src_rel: str,
    tgt_rel: str,
    is_resource_file: bool = False,
) -> Tuple[bool, str]:
    """Enforce pack reachability and intra-game 8-layer unidirectional DAG."""
    if src_rel == tgt_rel:
        return True, ""
    src_pack = ctx.resolve_pack_owner(src_rel)
    tgt_pack = ctx.resolve_pack_owner(tgt_rel)
    if not ctx.is_pack_reachable(src_pack, tgt_pack):
        return (
            False,
            f"Pack firewall violation: '{src_pack}' cannot statically reference isolated pack '{tgt_pack}' via 'src/{tgt_rel}'",
        )

    src_top, src_sub, src_child = _split_segments(src_rel)
    tgt_top, tgt_sub, tgt_child = _split_segments(tgt_rel)

    if src_top == "game" and tgt_top == "game":
        return _check_game_to_game_ref(src_rel, src_sub, src_child, tgt_sub, tgt_child, tgt_rel, is_resource_file)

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
    """R17: Enforce framework 6-domain DAG, Game 8-layer DAG, Addressables slice_plan.json firewall, and layer purity."""
    res = RuleResult(
        rule_id="R17",
        title="Framework 6-Domain & Game 8-Layer Symbol Firewall",
        pass_summary="Framework 6-domain DAG, Game 8-layer firewall, and layer purity contracts verified",
        fail_header="Framework 6-domain DAG, cross-pack, cross-layer, or folder purity contract violation",
    )

    fw_symbol_to_rel: Dict[str, str] = {}
    symbol_to_rel: Dict[str, str] = {}
    for res_path, cls_name in ctx.global_classes.items():
        if res_path.startswith("res://src/framework/"):
            fw_symbol_to_rel[cls_name] = res_path[len("res://src/framework/") :]
        elif res_path.startswith("res://src/game/"):
            symbol_to_rel[cls_name] = res_path[len("res://src/") :]

    re_ident = re.compile(r"\b([A-Z][A-Za-z0-9_]*)\b")
    re_fw_path = re.compile(r"res://src/framework/([A-Za-z0-9_\-./]+)")
    re_src_path = re.compile(r"res://src/(game/[A-Za-z0-9_\-./]+)")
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

    re_headless_node_ext = re.compile(
        r"^extends\s+(Node|Control|CanvasItem|CanvasLayer|Node2D|Node3D|CharacterBody2D|CharacterBody3D|"
        r"RigidBody2D|RigidBody3D|StaticBody2D|StaticBody3D|Area2D|Area3D|Viewport|SubViewport|Window|"
        r"BaseScene|BaseModalView)\b"
    )
    re_headless_node_new = re.compile(
        r"\b(Node|Control|CanvasItem|CanvasLayer|Node2D|Node3D|CharacterBody2D|CharacterBody3D|"
        r"RigidBody2D|RigidBody3D|StaticBody2D|StaticBody3D|Area2D|Area3D|SubViewport)\.new\s*\("
    )
    re_pure_domain_suffixes = ("_rule.gd", "_graph.gd", "_builder.gd", "_evaluator.gd", "_engine.gd")
    re_pure_side_effect = re.compile(r"\b(App|EventBus)\b")
    re_widget_violation = re.compile(r"\bApp\.(storage|net|auth)\b")

    biz_checked = 0
    for sf in ctx.iter_files(prefixes=("src/game/",), exts=(".gd", ".tscn", ".tres")):
        biz_checked += 1
        src_rel = sf.rel_path[len("src/") :]
        is_res_file = sf.ext == ".tres"
        is_scene_pure_domain = (
            src_rel.startswith(("game/scenes/", "game/gameplay/")) and "/domain/" in src_rel
        )
        is_headless_unit = src_rel.startswith("game/services/") or is_scene_pure_domain
        is_pure_domain_algo = is_scene_pure_domain or (
            src_rel.startswith("game/services/")
            and (
                sf.path.name.endswith(re_pure_domain_suffixes)
                or (src_rel.startswith("game/services/contracts/") and sf.path.name != "base_game_service.gd")
            )
        )
        is_dumb_widget = (
            src_rel.startswith("game/widgets/")
            or (src_rel.startswith("game/scenes/") and "/presentation/" in src_rel)
            or (src_rel.startswith("game/gameplay/") and ("/hud/" in src_rel or "/presentation/" in src_rel))
        )

        for ln, line in sf.code_lines:
            for m_path in re_src_path.finditer(line):
                tgt_rel = m_path.group(1)
                ok, reason = _is_allowed_layer_ref(ctx, src_rel, tgt_rel, is_res_file)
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
                    ok, reason = _is_allowed_layer_ref(ctx, src_rel, tgt_rel_sym, False)
                    if not ok:
                        res.errors.append(
                            Violation(location=f"{sf.rel_path}:{ln}", message=f"Forbidden symbol '{sym}': {reason}")
                        )

            if is_headless_unit:
                if re_headless_node_ext.match(stripped_code) or re_headless_node_new.search(stripped_code):
                    res.errors.append(
                        Violation(
                            location=f"{sf.rel_path}:{ln}",
                            message=f"Headless service/domain script must not inherit or instantiate Node: {stripped_code}",
                        )
                    )
                if is_pure_domain_algo:
                    m_se = re_pure_side_effect.search(stripped_code)
                    if m_se:
                        res.errors.append(
                            Violation(
                                location=f"{sf.rel_path}:{ln}",
                                message=f"Pure domain algorithm/contract script cannot touch '{m_se.group(0)}'",
                            )
                        )

            if is_dumb_widget:
                m_wv = re_widget_violation.search(stripped_code)
                if m_wv:
                    res.errors.append(
                        Violation(
                            location=f"{sf.rel_path}:{ln}",
                            message=f"Pure presentation widget/HUD cannot touch '{m_wv.group(0)}'; emit signal upward",
                        )
                    )

    res.pass_summary = (
        f"Framework 6-domain DAG and Game 8-layer firewall verified across {fw_checked} framework and {biz_checked} game files"
    )
    return res


def check_module_class_prefixes(ctx: WorkspaceContext) -> RuleResult:
    """R18: Enforce 1:1 filename <-> class_name alignment in src/game and mode prefix on on-demand gameplay packs."""
    res = RuleResult(
        rule_id="R18",
        title="Game Class Alignment & Gameplay Pack Namespace",
        pass_summary="Game class_name alignment and gameplay pack namespace prefixes verified",
        fail_header="Class name mismatch or gameplay mode prefix violation under 'src/game/'",
    )
    re_class = re.compile(r"^class_name\s+([A-Za-z_][A-Za-z0-9_]*)")
    checked = 0
    for sf in ctx.iter_files(prefixes=("src/game/",), exts=(".gd",)):
        stem_flat = sf.path.stem.replace("_", "").lower()
        parts = sf.rel_path.split("/")
        gameplay_mode: Optional[str] = None
        if len(parts) >= 4 and parts[0] == "src" and parts[1] == "game" and parts[2] == "gameplay":
            if parts[3] != "core":
                gameplay_mode = parts[3]

        for ln, line in sf.code_lines[:40]:
            m = re_class.match(line.strip())
            if m:
                checked += 1
                cls_name = m.group(1)
                if cls_name.replace("_", "").lower() != stem_flat:
                    res.errors.append(
                        Violation(
                            location=f"{sf.rel_path}:{ln}",
                            message=f"Class '{cls_name}' must align 1:1 with filename '{sf.path.name}'",
                        )
                    )
                if gameplay_mode:
                    expected_prefix = _snake_to_pascal(gameplay_mode)
                    if not cls_name.startswith(expected_prefix):
                        res.errors.append(
                            Violation(
                                location=f"{sf.rel_path}:{ln}",
                                message=f"On-demand gameplay class '{cls_name}' in 'gameplay/{gameplay_mode}/' must start with '{expected_prefix}'",
                            )
                        )
                break
    res.pass_summary = f"Game class_name alignment & gameplay prefixes ({checked} classes verified)"
    return res


def check_anti_god_class_budgets(ctx: WorkspaceContext) -> RuleResult:
    """R19: Enforce anti-God-class effective line budgets on files and functions inside src/game."""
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
        prefixes=("src/game/",),
        exts=(".gd",),
    ):
        fname = sf.path.name
        checked_files += 1
        eff_lines = len(sf.code_lines)
        if eff_lines > max_seen_lines:
            max_seen_lines = eff_lines
        is_shell = fname.endswith(("_screen.gd", "_scene.gd", "_stage.gd", "_actor.gd")) or fname in {
            "boot_scene.gd",
            "game_assembler.gd",
            "game_manifest.gd",
        }
        budget = shell_max if is_shell else script_max
        if eff_lines > budget:
            kind = "Assembly shell" if is_shell else "Game script"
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
    """R20: Verify living _doc_*.md coverage, markdown link targets, Addressables catalog targets, and keyword_matrix.md."""
    res = RuleResult(
        rule_id="R20",
        title="Living Architecture Docs & Link Integrity",
        pass_summary="Living _doc_*.md coverage, markdown links, Addressables entries, and keyword_matrix.md verified",
        fail_header="Missing _doc_*.md architecture guide or broken documentation target",
    )

    src_root = ctx.root / "src"
    fw_root = src_root / "framework"
    required_docs: List[Path] = [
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

    if (src_root / "assets").is_dir():
        required_docs.append(src_root / "assets" / "_doc_assets.md")
    if (src_root / "game").is_dir():
        required_docs.append(src_root / "game" / "_doc_game.md")
        for layer in GAME_LAYER_FOLDERS:
            layer_dir = src_root / "game" / layer
            if layer_dir.is_dir():
                required_docs.append(layer_dir / f"_doc_{layer}.md")
        for _, slice_name, slice_dir, _ in ctx.game_slices:
            required_docs.append(slice_dir / f"_doc_{slice_name}.md")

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
        prefixes=("src/framework/", "src/assets/", "src/game/", "src/test/", "docs/"),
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
