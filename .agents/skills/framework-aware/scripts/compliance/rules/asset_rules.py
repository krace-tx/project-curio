# -*- coding: utf-8 -*-
"""Per-package asset & resource topology, naming grammar, and ownership checker (R14)."""

from __future__ import annotations

import re
from pathlib import Path
from typing import Dict, Set, Tuple

from ..context import WorkspaceContext
from ..models import RuleResult, Violation
from .architecture_rules import module_asset_domain

ASSET_CONTAINERS: Dict[str, Tuple[Set[str], Set[str]]] = {
    "textures": (
        {"png", "svg", "webp", "jpg", "jpeg", "exr", "hdr", "tres"},
        {"tex", "spr", "sht", "atl", "ui", "btn", "ico", "fx"},
    ),
    "spines": ({"skel", "spine-json", "atlas", "png", "tres"}, {"spn"}),
    "models": ({"glb", "gltf", "bin"}, {"mdl", "skm"}),
    "materials": ({"tres"}, {"mat", "ptc"}),
    "shaders": ({"gdshader", "gdshaderinc"}, {"shd"}),
    "themes": ({"tres"}, {"thm", "sbx"}),
    "fonts": ({"ttf", "otf", "woff", "woff2", "tres"}, {"fnt"}),
    "audio/bgm": ({"ogg", "mp3"}, {"bgm"}),
    "audio/sfx": ({"wav", "ogg"}, {"sfx"}),
    "audio/vox": ({"ogg", "mp3"}, {"vox"}),
    "audio/amb": ({"ogg"}, {"amb"}),
    "videos": ({"ogv", "mp4", "webm"}, {"vid"}),
}

RESOURCE_CONTAINERS: Dict[str, Tuple[Set[str], Set[str]]] = {
    "envs": ({"tres", "json"}, {"env"}),
    "locales": ({"csv", "po", "translation", "tres"}, {"loc"}),
    "presets": ({"tres"}, {"prs"}),
    "tables": ({"json", "csv", "bin"}, {"tbl"}),
    "defs": ({"tres"}, {"def"}),
    "stages": ({"tres", "json"}, {"stg", "tls"}),
}


MEDIA_TOP_DIRS: Set[str] = {
    "textures",
    "spines",
    "models",
    "materials",
    "shaders",
    "themes",
    "fonts",
    "audio",
    "videos",
}
_FORBIDDEN_ASSET_TOKENS: Set[str] = {"final", "new", "old", "copy", "tmp", "temp", "bak", "backup", "test"}
_RE_SNAKE = re.compile(r"^[a-z][a-z0-9]*(_[a-z0-9]+)*$")


def _is_ignored_meta(name: str) -> bool:
    return (
        name.endswith((".import", ".uid"))
        or name in {".gitkeep", ".gdignore"}
        or (name.startswith("_doc_") and name.endswith(".md"))
    )


def _audit_asset_file(
    ctx: WorkspaceContext,
    fp: Path,
    container_root: Path,
    expected_domain: str,
    res: RuleResult,
) -> None:
    rel_repo = fp.relative_to(ctx.root).as_posix()
    rel = fp.relative_to(container_root).as_posix()
    parts = rel.split("/")
    container, offset = parts[0], 1
    if container == "audio" and len(parts) >= 2:
        container, offset = f"audio/{parts[1]}", 2
    if container not in ASSET_CONTAINERS:
        res.errors.append(Violation(location=rel_repo, message=f"Unknown media container '{container}'"))
        return
    depth = len(parts) - offset
    if depth < 1 or depth > 2:
        res.errors.append(
            Violation(location=rel_repo, message="Invalid depth (expect <container>/[<group>/]<file>)")
        )
        return
    name = fp.name
    if "." not in name or name.startswith("."):
        res.errors.append(Violation(location=rel_repo, message="Missing file extension"))
        return
    stem, ext = name.split(".", 1)
    allowed_exts, allowed_prefixes = ASSET_CONTAINERS[container]
    if ext not in allowed_exts:
        res.errors.append(
            Violation(location=rel_repo, message=f"Extension '.{ext}' not allowed in '{container}/'")
        )
        return
    if not _RE_SNAKE.match(stem) or len(stem) > 64:
        res.errors.append(Violation(location=rel_repo, message="Stem must be lowercase snake_case <= 64 chars"))
        return
    tokens = stem.split("_")
    bad_tok = next(
        (t for t in tokens if t in _FORBIDDEN_ASSET_TOKENS or re.match(r"^v\d+$", t) or re.match(r"^\d$", t)),
        None,
    )
    if bad_tok:
        res.errors.append(
            Violation(location=rel_repo, message=f"Forbidden/invalid token '{bad_tok}' in asset stem")
        )
        return
    if tokens[0] not in allowed_prefixes:
        res.errors.append(
            Violation(location=rel_repo, message=f"Prefix '{tokens[0]}_' not allowed in '{container}/'")
        )
        return
    if expected_domain:
        expected_head = f"{tokens[0]}_{expected_domain}_"
        if not stem.startswith(expected_head) or len(stem) <= len(expected_head):
            res.errors.append(
                Violation(location=rel_repo, message=f"Name must start with '{expected_head}<subject>'")
            )
    elif len(tokens) < 3:
        res.errors.append(
            Violation(location=rel_repo, message="Name must follow '<prefix>_<domain>_<subject>'")
        )


def _audit_asset_root(
    ctx: WorkspaceContext,
    asset_root: Path,
    expected_domain: str,
    res: RuleResult,
) -> int:
    if not asset_root.is_dir():
        return 0
    count = 0
    for fp in sorted(asset_root.rglob("*")):
        if not fp.is_file() or _is_ignored_meta(fp.name):
            continue
        count += 1
        _audit_asset_file(ctx, fp, asset_root, expected_domain, res)
    return count


def _audit_assets_pool(ctx: WorkspaceContext, assets_root: Path, res: RuleResult) -> int:
    """Recursively audit unified src/assets/ pool supporting flexible pack.json bundle subtrees."""
    if not assets_root.is_dir():
        return 0
    count = 0

    def _walk(cur: Path) -> None:
        nonlocal count
        for child in sorted(cur.iterdir()):
            if child.name.startswith("."):
                continue
            if child.is_dir():
                if (child / ".gdignore").is_file():
                    continue
                if child.name in MEDIA_TOP_DIRS:
                    expected_domain = module_asset_domain(cur.name) if cur != assets_root else ""
                    for fp in sorted(child.rglob("*")):
                        if not fp.is_file() or _is_ignored_meta(fp.name):
                            continue
                        count += 1
                        _audit_asset_file(ctx, fp, cur, expected_domain, res)
                else:
                    if not _RE_SNAKE.match(child.name):
                        res.errors.append(
                            Violation(
                                location=child.relative_to(ctx.root).as_posix(),
                                message="Asset bundle directory name must be lowercase snake_case",
                            )
                        )
                    _walk(child)
            elif child.is_file() and not _is_ignored_meta(child.name) and child.name != "pack.json":
                res.errors.append(
                    Violation(
                        location=child.relative_to(ctx.root).as_posix(),
                        message="Loose file under 'src/assets/' must be placed inside a media container",
                    )
                )

    _walk(assets_root)
    return count


def _audit_resource_root(ctx: WorkspaceContext, resource_root: Path, res: RuleResult) -> int:
    if not resource_root.is_dir():
        return 0
    count = 0
    for child in sorted(resource_root.iterdir()):
        if child.is_dir() and not child.name.startswith(".") and child.name not in RESOURCE_CONTAINERS:
            res.errors.append(
                Violation(
                    location=child.relative_to(ctx.root).as_posix(),
                    message=f"Unknown resource container '{child.name}' (allowed: {sorted(RESOURCE_CONTAINERS)})",
                )
            )
    for fp in sorted(resource_root.rglob("*")):
        if not fp.is_file() or _is_ignored_meta(fp.name):
            continue
        count += 1
        rel_repo = fp.relative_to(ctx.root).as_posix()
        rel = fp.relative_to(resource_root).as_posix()
        container = rel.split("/")[0]
        if container not in RESOURCE_CONTAINERS:
            continue
        stem, ext = fp.name.split(".", 1) if "." in fp.name else (fp.name, "")
        allowed_exts, allowed_prefixes = RESOURCE_CONTAINERS[container]
        if ext not in allowed_exts:
            res.errors.append(
                Violation(
                    location=rel_repo,
                    message=f"Extension '.{ext}' not allowed in '{container}/'",
                )
            )
            continue
        prefix = stem.split("_")[0]
        if prefix not in allowed_prefixes:
            res.errors.append(
                Violation(
                    location=rel_repo,
                    message=f"Prefix '{prefix}_' not allowed in '{container}/' (expect {sorted(allowed_prefixes)})",
                )
            )
    return count


def check_asset_governance(ctx: WorkspaceContext) -> RuleResult:
    """R14: Verify per-package asset/table topology, naming grammar, and cross-pack isolation."""
    res = RuleResult(
        rule_id="R14",
        title="Per-Package Asset & Resource Governance",
        pass_summary="Per-package asset & table topology, naming & ownership",
        fail_header="Asset/table topology, naming, or cross-package ownership violation",
    )

    asset_count = 0
    res_count = 0

    boot_configs_dir = ctx.root / "src" / "app" / "boot" / "configs"
    if boot_configs_dir.is_dir():
        for fp in sorted(boot_configs_dir.iterdir()):
            if not fp.is_file() or _is_ignored_meta(fp.name) or fp.suffix == ".gd":
                continue
            res_count += 1
            valid_boot_cfg = fp.name == "boot_config.tres"
            valid_env_cfg = fp.name.startswith("env_") and fp.suffix in {".tres", ".json"}
            if not (valid_boot_cfg or valid_env_cfg):
                res.errors.append(
                    Violation(
                        location=fp.relative_to(ctx.root).as_posix(),
                        message="Boot config asset must be boot_config.tres, env_*.tres, or env_*.json",
                    )
                )

    app_ui_assets = ctx.root / "src" / "app" / "ui" / "assets"
    if app_ui_assets.is_dir():
        asset_count += _audit_asset_root(ctx, app_ui_assets, "ui", res)

    asset_count += _audit_assets_pool(ctx, ctx.root / "src" / "assets", res)

    for _, mod_dir, _ in ctx.module_dirs:
        mod_assets = mod_dir / "assets"
        if mod_assets.is_dir() and any(
            fp.is_file() and not _is_ignored_meta(fp.name) for fp in mod_assets.rglob("*")
        ):
            res.errors.append(
                Violation(
                    location=mod_assets.relative_to(ctx.root).as_posix(),
                    message="Runtime assets must be placed under 'src/assets/' instead of 'src/features/*/assets/'",
                )
            )
        tables_dir = mod_dir / "tables"
        if tables_dir.is_dir():
            for fp in sorted(tables_dir.rglob("*")):
                if not fp.is_file() or _is_ignored_meta(fp.name):
                    continue
                res_count += 1
                stem, ext = fp.name.split(".", 1) if "." in fp.name else (fp.name, "")
                if ext not in {"json", "csv", "bin"} or not stem.startswith("tbl_"):
                    res.errors.append(
                        Violation(
                            location=fp.relative_to(ctx.root).as_posix(),
                            message="Data table must be tbl_*.json / .csv / .bin inside 'tables/'",
                        )
                    )

    re_asset_or_res = re.compile(r"res://src/(app|assets|features)/([A-Za-z0-9_\-./]+)")
    for sf in ctx.iter_files(prefixes=("src/framework/",), exts=(".gd", ".tscn", ".tres")):
        for ln, line in sf.code_lines:
            if re_asset_or_res.search(line) or "res://src/resources/" in line:
                res.errors.append(
                    Violation(location=f"{sf.rel_path}:{ln}", message="Framework references business asset or config")
                )

    for sf in ctx.iter_files(prefixes=("src/app/", "src/assets/", "src/features/"), exts=(".gd", ".tscn", ".tres")):
        src_pack = ctx.resolve_pack_owner(sf.rel_path)
        src_mod, src_sub = ("", "")
        if sf.rel_path.startswith("src/features/"):
            src_mod, src_sub = ctx.resolve_module_owner(sf.rel_path)
        for ln, line in sf.code_lines:
            for m in re_asset_or_res.finditer(line):
                tgt_layer = m.group(1)
                tgt_tail = m.group(2)
                tgt_rel = f"src/{tgt_layer}/{tgt_tail}"
                tgt_pack = ctx.resolve_pack_owner(tgt_rel)

                if tgt_layer == "app":
                    continue

                if tgt_layer == "assets":
                    if sf.rel_path.startswith("src/app/boot/"):
                        res.errors.append(
                            Violation(
                                location=f"{sf.rel_path}:{ln}",
                                message="Boot layer cannot statically reference runtime assets under 'src/assets/'",
                            )
                        )
                    elif src_sub.startswith(("domain/", "data/")):
                        res.errors.append(
                            Violation(
                                location=f"{sf.rel_path}:{ln}",
                                message="Headless system 'domain/' or 'data/' cannot reference media assets",
                            )
                        )
                    elif not ctx.is_pack_reachable(src_pack, tgt_pack):
                        res.errors.append(
                            Violation(
                                location=f"{sf.rel_path}:{ln}",
                                message=f"Pack firewall violation: '{src_pack}' cannot statically reference asset in isolated pack '{tgt_pack}'",
                            )
                        )
                    continue

                tgt_mod, tgt_sub = ctx.resolve_module_owner(tgt_rel)
                is_asset = tgt_sub == "assets" or tgt_sub.startswith("assets/")
                is_table = tgt_sub == "tables" or tgt_sub.startswith("tables/")
                if not (is_asset or is_table):
                    continue

                if sf.rel_path.startswith("src/app/"):
                    res.errors.append(
                        Violation(
                            location=f"{sf.rel_path}:{ln}",
                            message="App layer cannot directly reference module private asset or table",
                        )
                    )
                    continue

                if src_sub.startswith(("domain/", "data/")) and is_asset:
                    res.errors.append(
                        Violation(
                            location=f"{sf.rel_path}:{ln}",
                            message="Headless system 'domain/' or 'data/' cannot reference media assets",
                        )
                    )

                if tgt_mod and tgt_mod != src_mod:
                    allowed_shared_pack = ctx.is_pack_reachable(src_pack, tgt_pack) and tgt_mod == "core"
                    if not allowed_shared_pack:
                        res.errors.append(
                            Violation(
                                location=f"{sf.rel_path}:{ln}",
                                message=f"Cross-module asset/table reference to '{tgt_mod}' forbidden",
                            )
                        )

    res.pass_summary = f"Asset & table topology, naming & ownership ({asset_count} assets, {res_count} tables/envs verified)"
    return res
