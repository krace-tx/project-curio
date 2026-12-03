#!/usr/bin/env python3
"""
模块职责: 跨平台一键将 ShieldExporter 插件分发接入其他 Godot 4 工程。

核心能力:
- 复制全插件目录并自动剔除原项目私有的 generated/*.gen.h 与缓存目录。
- 自动确保目标工程具备 native/.gdignore，并幂等补全 .exportignore 白名单与 .gitignore 私钥防泄密规则。

边界与依赖:
- 仅使用 Python 标准库操作文件，不依赖 Unix rsync/grep，完整兼容 Windows 与 macOS/Linux。
"""

from __future__ import annotations

import argparse
import shutil
import sys
from collections.abc import Sequence
from pathlib import Path
from typing import Final

from lib.paths import ShieldPaths
from lib.process import configure_utf8_stdio, safe_rmtree

SKIPPED_CACHE_NAMES: Final[frozenset[str]] = frozenset({"__pycache__", ".DS_Store"})
EXPORTIGNORE_LINES: Final[tuple[str, ...]] = (
    "addons/shield_exporter/",
    "!addons/shield_exporter/runtime/",
)
GITIGNORE_RULES: Final[tuple[str, ...]] = (
    "*.spck",
    "*.skey",
    "*.vbc",
    "*.shield_tmp",
    "shield.map",
    "shield_template.manifest.json",
    "addons/shield_exporter/native/godot-module/shield/generated/*.gen.h",
    "__pycache__/",
    "*.py[cod]",
)


def _copy_ignore_filter(src_dir: str, entries: Sequence[str], gen_dir: Path) -> set[str]:
    is_gen_dir = Path(src_dir).resolve() == gen_dir.resolve()
    return {
        name
        for name in entries
        if name in SKIPPED_CACHE_NAMES or (is_gen_dir and name.endswith(".gen.h"))
    }


def _ensure_ignore_lines(
    target_file: Path,
    rules: Sequence[str],
    *,
    section_header: str,
    create_if_missing: bool,
) -> None:
    if not target_file.is_file():
        if not create_if_missing:
            return
        target_file.write_text("\n".join(rules) + "\n", encoding="utf-8")
        return

    content = target_file.read_text(encoding="utf-8")
    existing = {line.strip() for line in content.splitlines()}
    if not (missing := [rule for rule in rules if rule not in existing]):
        return

    prefix = "" if not content or content.endswith("\n") else "\n"
    header = f"{section_header}\n" if section_header and section_header not in existing else ""
    sep = "\n" if content and not content.endswith("\n\n") and header else ""
    target_file.write_text(f"{content}{prefix}{sep}{header}" + "\n".join(missing) + "\n", encoding="utf-8")


def install_to_project(src_paths: ShieldPaths, dst_root: Path) -> Path:
    """将插件同步至目标 Godot 工程，剔除旧生成头并补齐隔离与防泄密规则。"""
    if not (dst_root / "project.godot").is_file():
        raise SystemExit(f"目标路径未检出 project.godot: {dst_root}")

    dst_addon = dst_root / "addons/shield_exporter"
    safe_rmtree(dst_addon)
    dst_addon.parent.mkdir(parents=True, exist_ok=True)

    shutil.copytree(
        src_paths.addon_dir,
        dst_addon,
        ignore=lambda cur_dir, items: _copy_ignore_filter(cur_dir, items, src_paths.gen_dir),
    )
    (dst_addon / "native/.gdignore").touch()

    _ensure_ignore_lines(
        dst_root / ".exportignore",
        EXPORTIGNORE_LINES,
        section_header="",
        create_if_missing=True,
    )
    _ensure_ignore_lines(
        dst_root / ".gitignore",
        GITIGNORE_RULES,
        section_header="# Shield 离线私钥与生成产物",
        create_if_missing=False,
    )
    return dst_addon


def main() -> int:
    """解析目标工程目录并执行跨平台插件安装部署。"""
    configure_utf8_stdio()
    parser = argparse.ArgumentParser(description="Install ShieldExporter addon into a target Godot 4 project")
    parser.add_argument("target_project_dir", help="Target Godot 4 project root directory")
    args = parser.parse_args()

    src_paths = ShieldPaths.discover(Path(__file__))
    dst_root = Path(args.target_project_dir).resolve()
    dst_addon = install_to_project(src_paths, dst_root)
    print(f"install ok -> {dst_addon}", flush=True)
    return 0


if __name__ == "__main__":
    sys.exit(main())
