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


def _audit_assets_pool(ctx: WorkspaceContext, assets_root: Path, res: RuleResult) -> int:
    """Recursively audit unified src/assets/ pool supporting Addressables bundle subtrees."""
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
            elif child.is_file() and not _is_ignored_meta(child.name):
                res.errors.append(
                    Violation(
                        location=child.relative_to(ctx.root).as_posix(),
                        message="Loose file under 'src/assets/' must be placed inside a media container",
                    )
                )

    _walk(assets_root)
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

    boot_configs_dir = ctx.root / "src" / "game" / "bootstrap" / "configs"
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
                        message="Bootstrap config asset must be boot_config.tres, env_*.tres, or env_*.json",
                    )
                )

    composition_dir = ctx.root / "src" / "game" / "composition"
    if composition_dir.is_dir():
        for fp in sorted(composition_dir.iterdir()):
            if not fp.is_file() or _is_ignored_meta(fp.name) or fp.suffix == ".gd":
                continue
            res_count += 1
            if not (fp.name.endswith("_manifest.tres") or fp.name == "game_manifest.tres"):
                res.errors.append(
                    Violation(
                        location=fp.relative_to(ctx.root).as_posix(),
                        message="Composition resource inside 'src/game/composition/' must be '*_manifest.tres'",
                    )
                )

    asset_count += _audit_assets_pool(ctx, ctx.root / "src" / "assets", res)

    game_root = ctx.root / "src" / "game"
    if game_root.is_dir():
        for dir_fp in ctx.iter_active_dirs(game_root):
            if dir_fp.name == "assets" and any(
                fp.is_file() and not _is_ignored_meta(fp.name) for fp in dir_fp.rglob("*")
            ):
                res.errors.append(
                    Violation(
                        location=dir_fp.relative_to(ctx.root).as_posix(),
                        message="Runtime media assets must reside under 'src/assets/' instead of 'src/game/**/assets/'",
                    )
                )
            if dir_fp.name == "tables":
                for fp in sorted(dir_fp.rglob("*")):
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

    re_asset_or_res = re.compile(r"res://src/(assets|game)/([A-Za-z0-9_\-./]+)")
    for sf in ctx.iter_files(prefixes=("src/framework/",), exts=(".gd", ".tscn", ".tres")):
        for ln, line in sf.code_lines:
            if re_asset_or_res.search(line) or "res://src/resources/" in line:
                res.errors.append(
                    Violation(location=f"{sf.rel_path}:{ln}", message="Framework references business asset or config")
                )

    for sf in ctx.iter_files(prefixes=("src/assets/", "src/game/"), exts=(".gd", ".tscn", ".tres")):
        src_pack = ctx.resolve_pack_owner(sf.rel_path)
        for ln, line in sf.code_lines:
            for m in re_asset_or_res.finditer(line):
                tgt_layer = m.group(1)
                tgt_tail = m.group(2)
                tgt_rel = f"src/{tgt_layer}/{tgt_tail}"
                tgt_pack = ctx.resolve_pack_owner(tgt_rel)

                if tgt_layer == "assets":
                    if sf.rel_path.startswith(("src/game/bootstrap/", "src/game/composition/")):
                        res.errors.append(
                            Violation(
                                location=f"{sf.rel_path}:{ln}",
                                message="Bootstrap and composition layers cannot statically reference runtime assets under 'src/assets/'",
                            )
                        )
                    elif sf.rel_path.startswith("src/game/services/") or "/domain/" in sf.rel_path:
                        res.errors.append(
                            Violation(
                                location=f"{sf.rel_path}:{ln}",
                                message="Headless 'services/' or 'domain/' cannot reference media assets under 'src/assets/'",
                            )
                        )
                    elif not ctx.is_pack_reachable(src_pack, tgt_pack):
                        res.errors.append(
                            Violation(
                                location=f"{sf.rel_path}:{ln}",
                                message=f"Pack firewall violation: '{src_pack}' cannot statically reference asset in isolated pack '{tgt_pack}'",
                            )
                        )

    res.pass_summary = f"Asset & table topology, naming & ownership ({asset_count} assets, {res_count} configs/tables verified)"
    return res
