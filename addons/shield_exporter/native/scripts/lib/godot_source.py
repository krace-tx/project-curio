"""
模块职责: 官方 Godot 引擎源码同步、干净状态复位、微补丁预检应用与 Shield 安全核模块注入器。

核心能力:
- 校验并浅克隆或切换目标 Godot 标签分支，随后重置工作区并清理残留 modules/shield 目录。
- 按文件名升序严格执行 git apply --check 与 git apply 挂载全部引擎微补丁。
- 将插件内自包含 C++ 安全核目录完整复制进引擎源码树。

边界与依赖:
- 依赖 lib.process 执行 Git 命令与只读安全清理，不负责实际 SCons 编译与产物封包。
"""

from __future__ import annotations

import shutil
import subprocess
from collections.abc import Mapping
from pathlib import Path
from typing import Final

from .process import run, run_capture, safe_rmtree

__all__: Final[tuple[str, ...]] = (
    "GODOT_UPSTREAM_REPO",
    "align_godot_source",
    "apply_engine_patches",
    "sync_shield_module",
)

GODOT_UPSTREAM_REPO: Final[str] = "https://github.com/godotengine/godot.git"


def align_godot_source(
    godot_src: Path,
    branch: str,
    *,
    allow_clone: bool,
    env: Mapping[str, str],
) -> None:
    """对齐官方 Godot 源码标签并复位工作区历史改动，保障跨机与 CI 编译基线幂等。"""
    if not godot_src.is_dir():
        if not allow_clone:
            raise SystemExit(f"[Error] Godot source directory missing: {godot_src}. Pass --clone or run Env Sync.")
        godot_src.parent.mkdir(parents=True, exist_ok=True)
        run(["git", "clone", "--depth", "1", "--branch", branch, GODOT_UPSTREAM_REPO, str(godot_src)], env=env)

    try:
        cur_tag = run_capture(["git", "-C", str(godot_src), "describe", "--tags", "--exact-match"], env=env)
    except subprocess.CalledProcessError:
        cur_tag = ""

    if cur_tag != branch:
        if not allow_clone:
            raise SystemExit(
                f"[Error] Godot source tag mismatch: expected {branch}, got '{cur_tag}'. Pass --clone to sync."
            )
        run(["git", "-C", str(godot_src), "fetch", "--depth", "1", "origin", "tag", branch], env=env)
        run(["git", "-C", str(godot_src), "checkout", "-f", branch], env=env)

    # 先清理官方源码历史改动与旧模块目录，保证重复构建时微补丁可零冲突重新合入
    run(["git", "-C", str(godot_src), "checkout", "--", "."], env=env)
    safe_rmtree(godot_src / "modules/shield")


def apply_engine_patches(godot_src: Path, patch_dir: Path, env: Mapping[str, str]) -> None:
    """按编号顺序校验并应用引擎微补丁，任一冲突立即阻断构建。"""
    if not patch_dir.is_dir():
        return
    for patch_file in sorted(patch_dir.glob("*.patch")):
        run(["git", "-C", str(godot_src), "apply", "--check", str(patch_file)], env=env)
        run(["git", "-C", str(godot_src), "apply", str(patch_file)], env=env)


def sync_shield_module(module_src_dir: Path, godot_src: Path) -> Path:
    """将安全核模块源码完整复制至 Godot 引擎源码 modules/shield 目录。"""
    dst_module = godot_src / "modules/shield"
    shutil.copytree(module_src_dir, dst_module)
    return dst_module
