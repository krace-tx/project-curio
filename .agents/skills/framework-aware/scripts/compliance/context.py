# -*- coding: utf-8 -*-
"""Workspace single-pass file loader, GDScript comment lexer, and Godot class cache synchronizer."""

from __future__ import annotations

import json
import os
import re
from pathlib import Path
from typing import Dict, Iterable, List, Sequence, Set, Tuple

from .models import SourceFile

# Allowed standard subdirectory names inside any business feature module
MODULE_STRUCT_DIRS: Set[str] = {
    "api",
    "assets",
    "tables",
    "data",
    "model",
    "flows",
    "views",
    "sections",
    "widgets",
    "camera",
    "combat",
    "enemies",
    "hero",
    "hud",
    "props",
    "visuals",
    "world",
    "native",
}
# Feature domains that group multiple child feature modules
MODULE_CONTAINER_DOMAINS: Set[str] = {"meta", "gameplay", "content"}
# Feature domains that act as single standalone base modules
SINGLE_MODULES: Set[str] = {"core", "lobby"}


class WorkspaceContext:
    """Single-pass in-memory workspace snapshot and index."""

    SCAN_DIRS: Tuple[str, ...] = ("src", "addons", "addressables", "docs")
    TEXT_EXTS: Set[str] = {".gd", ".md", ".tscn", ".tres", ".cfg", ".json"}

    def __init__(self, root: Path, script_dir: Path) -> None:
        self.root = root
        self.script_dir = script_dir
        self.files: Tuple[SourceFile, ...] = self._load_files()
        self.global_classes: Dict[str, str] = self._extract_global_classes()
        self._slice_groups: Tuple[dict, ...] = self._load_slice_plan_groups()
        self.pack_defs: Tuple[Tuple[str, Path, str], ...] = self._discover_packs()
        self.boot_packs: Set[str] = self._discover_boot_packs()
        self.pack_deps: Dict[str, Tuple[str, ...]] = self._discover_pack_deps()
        self._pack_exact_files: Dict[str, str] = self._discover_pack_exact_files()
        self._pack_prefixes: Tuple[Tuple[str, str], ...] = tuple(
            sorted(
                ((rel_dir + "/", pack_id) for pack_id, _, rel_dir in self.pack_defs),
                key=lambda item: len(item[0]),
                reverse=True,
            )
        )
        self.module_dirs: Tuple[Tuple[str, Path, str], ...] = self._discover_modules()
        self._module_prefixes: Tuple[Tuple[str, str], ...] = tuple(
            sorted(
                ((rel_dir + "/", mod_id) for mod_id, _, rel_dir in self.module_dirs),
                key=lambda item: len(item[0]),
                reverse=True,
            )
        )

    @staticmethod
    def strip_gd_comment(line: str) -> str:
        """Strip '#' comments outside single/double-quoted string literals."""
        in_single = False
        in_double = False
        escaped = False
        for idx, ch in enumerate(line):
            if escaped:
                escaped = False
                continue
            if ch == "\\":
                escaped = True
                continue
            if ch == "'" and not in_double:
                in_single = not in_single
            elif ch == '"' and not in_single:
                in_double = not in_double
            elif ch == "#" and not in_single and not in_double:
                return line[:idx]
        return line

    @staticmethod
    def strip_gd_strings(line: str) -> str:
        """Replace contents of single and double quoted string literals with empty quotes."""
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

    @staticmethod
    def iter_active_dirs(base: Path) -> Iterable[Path]:
        """Yield active directories under base, pruning hidden dirs and any subtree with .gdignore."""
        if not base.is_dir():
            return
        for dirpath, dirnames, filenames in os.walk(base):
            cur = Path(dirpath)
            if cur != base and ".gdignore" in filenames:
                dirnames[:] = []
                continue
            dirnames[:] = sorted(
                d for d in dirnames if not d.startswith(".") and not (cur / d / ".gdignore").is_file()
            )
            if cur != base:
                yield cur

    @staticmethod
    def iter_active_files(base: Path) -> Iterable[Path]:
        """Yield active files under base, pruning hidden dirs and any subtree with .gdignore."""
        if not base.is_dir():
            return
        for dirpath, dirnames, filenames in os.walk(base):
            cur = Path(dirpath)
            if cur != base and ".gdignore" in filenames:
                dirnames[:] = []
                continue
            dirnames[:] = sorted(
                d for d in dirnames if not d.startswith(".") and not (cur / d / ".gdignore").is_file()
            )
            for fname in sorted(filenames):
                yield cur / fname

    def _load_files(self) -> Tuple[SourceFile, ...]:
        loaded: List[SourceFile] = []
        for folder in self.SCAN_DIRS:
            base = self.root / folder
            if not base.is_dir():
                continue
            for fp in self.iter_active_files(base):
                if not fp.is_file() or fp.suffix not in self.TEXT_EXTS:
                    continue
                try:
                    raw = fp.read_text(encoding="utf-8", errors="replace")
                except OSError:
                    continue
                lines = tuple(raw.splitlines())
                is_code_asset = fp.suffix in {".gd", ".tscn", ".tres"}
                code_lines: List[Tuple[int, str]] = []
                for ln, text in enumerate(lines, start=1):
                    s = text.strip()
                    if not s or (is_code_asset and s.startswith("#")):
                        continue
                    cleaned = self.strip_gd_comment(text) if fp.suffix == ".gd" else text
                    if cleaned.strip():
                        code_lines.append((ln, cleaned))
                loaded.append(
                    SourceFile(
                        path=fp,
                        rel_path=fp.relative_to(self.root).as_posix(),
                        ext=fp.suffix,
                        raw_text=raw,
                        lines=lines,
                        code_lines=tuple(code_lines),
                    )
                )
        return tuple(loaded)

    def iter_files(
        self,
        prefixes: Sequence[str] = ("src/",),
        exts: Sequence[str] = (".gd",),
        exclude_paths: Sequence[str] = (),
    ) -> Iterable[SourceFile]:
        ext_set = set(exts)
        excl_set = set(exclude_paths)
        for sf in self.files:
            if sf.ext not in ext_set or sf.rel_path in excl_set:
                continue
            if any(sf.rel_path.startswith(p) for p in prefixes):
                yield sf

    def _load_slice_plan_groups(self) -> Tuple[dict, ...]:
        """Load compiled Addressables group definitions from addressables/slice_plan.json."""
        plan_fp = self.root / "addressables" / "slice_plan.json"
        if not plan_fp.is_file():
            return ()
        try:
            data = json.loads(plan_fp.read_text(encoding="utf-8"))
        except (OSError, json.JSONDecodeError):
            return ()
        groups = data.get("groups", []) if isinstance(data, dict) else []
        if not isinstance(groups, list):
            return ()
        return tuple(g for g in groups if isinstance(g, dict) and isinstance(g.get("id"), str) and g["id"].strip())

    def _discover_packs(self) -> Tuple[Tuple[str, Path, str], ...]:
        """Discover all group prefix mappings from addressables/slice_plan.json."""
        found: List[Tuple[str, Path, str]] = []
        for grp in self._slice_groups:
            gid = grp["id"].strip()
            prefixes = grp.get("prefixes", [])
            if not isinstance(prefixes, list):
                continue
            for raw_pref in prefixes:
                if not isinstance(raw_pref, str):
                    continue
                rel = raw_pref.strip()
                if rel.startswith("res://"):
                    rel = rel[len("res://") :]
                rel = rel.strip("/")
                if rel:
                    found.append((gid, self.root / rel, rel))
        found.sort(key=lambda item: item[2])
        return tuple(found)

    def _discover_pack_exact_files(self) -> Dict[str, str]:
        """Map exact single-file claims in addressables/slice_plan.json to owning group ID."""
        exact: Dict[str, str] = {}
        for grp in self._slice_groups:
            gid = grp["id"].strip()
            files = grp.get("files", [])
            if not isinstance(files, list):
                continue
            for raw_fp in files:
                if not isinstance(raw_fp, str):
                    continue
                rel = raw_fp.strip()
                if rel.startswith("res://"):
                    rel = rel[len("res://") :]
                rel = rel.lstrip("/")
                if rel:
                    exact[rel] = gid
        return exact

    def _discover_boot_packs(self) -> Set[str]:
        """Collect group IDs shipped in the boot foundation (always includes 'base')."""
        boot: Set[str] = {"base"}
        for grp in self._slice_groups:
            gid = grp["id"].strip()
            stage = grp.get("stage", "on_demand")
            is_boot = stage == "boot"
            ship_in_base = bool(grp.get("ship_in_base", is_boot))
            if is_boot and ship_in_base:
                boot.add(gid)
        return boot

    def _discover_pack_deps(self) -> Dict[str, Tuple[str, ...]]:
        """Map each declared group ID to its direct dependencies from addressables/slice_plan.json."""
        deps_map: Dict[str, Tuple[str, ...]] = {}
        for grp in self._slice_groups:
            gid = grp["id"].strip()
            raw_deps = grp.get("dependencies", [])
            deps: List[str] = []
            if isinstance(raw_deps, list):
                deps = [item.strip() for item in raw_deps if isinstance(item, str) and item.strip()]
            deps_map[gid] = tuple(deps)
        return deps_map

    def is_pack_reachable(self, src_pack: str, tgt_pack: str) -> bool:
        """Return True when src_pack can statically depend on tgt_pack without violating on-demand isolation."""
        if tgt_pack in self.boot_packs or src_pack == tgt_pack:
            return True
        visited: Set[str] = {src_pack}
        stack: List[str] = [src_pack]
        while stack:
            cur = stack.pop()
            for dep in self.pack_deps.get(cur, ()):
                if dep == tgt_pack:
                    return True
                if dep not in visited:
                    visited.add(dep)
                    stack.append(dep)
        return False

    def resolve_pack_owner(self, rel_path: str) -> str:
        """Resolve owning .spck group ID via exact file or longest prefix in slice_plan.json; defaults to 'base'."""
        norm = rel_path.lstrip("/")
        if norm.startswith(("app/", "assets/", "features/", "framework/", "test/")):
            norm = "src/" + norm
        if norm in self._pack_exact_files:
            return self._pack_exact_files[norm]
        for prefix, pack_id in self._pack_prefixes:
            if norm.startswith(prefix) or norm + "/" == prefix:
                return pack_id
        return "base"

    @staticmethod
    def is_module_dir(directory: Path) -> bool:
        """A directory is a business module if it contains standard module subdirs."""
        for sub in MODULE_STRUCT_DIRS:
            if (directory / sub).is_dir():
                return True
        return False

    def _build_module_entry(self, mod_dir: Path, fallback_id: str) -> Tuple[str, Path, str]:
        """Build normalized module descriptor using owning Addressables group ID when mapped."""
        rel = mod_dir.relative_to(self.root).as_posix()
        mapped = self.resolve_pack_owner(rel)
        mod_id = mapped if mapped != "base" else fallback_id
        return mod_id, mod_dir, rel

    @staticmethod
    def _list_visible_subdirs(parent: Path) -> List[Path]:
        if not parent.is_dir():
            return []
        return [d for d in sorted(parent.iterdir()) if d.is_dir() and not d.name.startswith(".")]

    def _discover_modules(self) -> Tuple[Tuple[str, Path, str], ...]:
        """Discover business modules under src/features/ across flat and grouped domain folders."""
        modules_root = self.root / "src" / "features"
        found: List[Tuple[str, Path, str]] = []
        for child in self._list_visible_subdirs(modules_root):
            if child.name in MODULE_CONTAINER_DOMAINS and not self.is_module_dir(child):
                for sub in self._list_visible_subdirs(child):
                    found.append(self._build_module_entry(sub, f"{child.name}_{sub.name}"))
            else:
                found.append(self._build_module_entry(child, child.name))
        found.sort(key=lambda item: item[2])
        return tuple(found)

    def resolve_module_owner(self, rel_path: str) -> Tuple[str, str]:
        """Resolve owning module ID and module-relative subpath via longest directory prefix."""
        norm = rel_path.lstrip("/")
        if norm.startswith("features/"):
            norm = "src/" + norm
        for prefix, mod_id in self._module_prefixes:
            if norm.startswith(prefix):
                return mod_id, norm[len(prefix) :]
        return "", ""

    def _extract_global_classes(self) -> Dict[str, str]:
        re_class = re.compile(r"^class_name\s+([A-Za-z_][A-Za-z0-9_]*)")
        mapping: Dict[str, str] = {}
        for sf in self.iter_files(prefixes=("src/",), exts=(".gd",)):
            for _, line in sf.code_lines[:40]:
                m = re_class.match(line.strip())
                if m:
                    mapping[f"res://{sf.rel_path}"] = m.group(1)
                    break
        return mapping

    def sync_godot_class_cache(self) -> None:
        """Deterministically synchronize .godot/global_script_class_cache.cfg."""
        cache_file = self.root / ".godot" / "global_script_class_cache.cfg"
        if not cache_file.parent.is_dir():
            return

        re_tool = re.compile(r"^@tool\b")
        re_abstract = re.compile(r"^@abstract\b")
        re_class = re.compile(r"^class_name\s+([A-Za-z_][A-Za-z0-9_]*)")
        re_extends = re.compile(r"^extends\s+([A-Za-z_][A-Za-z0-9_]*)")

        entries: List[Tuple[str, str, str, str, str]] = []
        for sf in self.iter_files(prefixes=("src/", "addons/", "addressables/"), exts=(".gd",)):
            cls_name = ""
            base_name = "RefCounted"
            is_tool = False
            is_abstract = False
            for _, line in sf.code_lines[:40]:
                s = line.strip()
                if re_tool.match(s):
                    is_tool = True
                elif re_abstract.match(s):
                    is_abstract = True
                else:
                    m_c = re_class.match(s)
                    if m_c:
                        cls_name = m_c.group(1)
                    m_e = re_extends.match(s)
                    if m_e:
                        base_name = m_e.group(1)
            if cls_name:
                entries.append(
                    (
                        cls_name,
                        base_name,
                        "true" if is_abstract else "false",
                        "true" if is_tool else "false",
                        f"res://{sf.rel_path}",
                    )
                )

        entries.sort(key=lambda item: item[0])
        blocks = [
            "{\n"
            f'"base": &"{base}",\n'
            f'"class": &"{cls}",\n'
            '"icon": "",\n'
            f'"is_abstract": {abstract},\n'
            f'"is_tool": {tool},\n'
            '"language": &"GDScript",\n'
            f'"path": "{res_path}"\n'
            "}"
            for cls, base, abstract, tool, res_path in entries
        ]
        new_content = "list=[" + ", ".join(blocks) + "]\n"
        old_content = cache_file.read_text(encoding="utf-8", errors="replace") if cache_file.is_file() else ""
        if old_content != new_content:
            cache_file.write_text(new_content, encoding="utf-8", newline="\n")
