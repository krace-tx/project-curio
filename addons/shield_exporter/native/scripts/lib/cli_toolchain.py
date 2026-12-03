"""
模块职责: shield-cli 工具链编译、源码时间戳检测、多态头文件生成与纯防御门禁调度器。

核心能力:
- 对比 C++ 源码与可执行文件时间戳，按需增量触发 CMake Release 构建。
- 提供 invalidate_targets 清理 Makefiles、Ninja 与 Windows MSVC 中间对象，消除 1 秒时间戳误差引起的漏编译。
- 封装 codegen 头文件刷新与 verify / audit 出厂安全审计调用。

边界与依赖:
- 依赖 lib.paths 与 lib.process，仅管理 shield-cli 套件本身，不负责 Godot 引擎源码与 SCons 编译。
"""

from __future__ import annotations

import platform
from collections.abc import Mapping, Sequence
from pathlib import Path
from typing import Final

from .paths import ShieldPaths
from .process import run

__all__: Final[tuple[str, ...]] = (
    "OBJECT_EXTENSIONS",
    "SOURCE_EXTENSIONS",
    "build_cli_targets",
    "ensure_cli_up_to_date",
    "find_cli_exe",
    "invalidate_targets",
    "latest_source_mtime",
    "resolve_cli_exe",
    "run_codegen",
    "run_defense_audit",
)

SOURCE_EXTENSIONS: Final[frozenset[str]] = frozenset({".cpp", ".cc", ".c", ".h", ".hpp"})
OBJECT_EXTENSIONS: Final[frozenset[str]] = frozenset({".o", ".obj"})


def latest_source_mtime(cli_src_dir: Path, mod_src_dir: Path) -> float:
    """扫描 CLI 与非生成安全模块源码修改时间，排除 generated 与 __pycache__ 目录。"""
    latest = 0.0
    for root in (cli_src_dir, mod_src_dir):
        if not root.is_dir():
            continue
        for path in root.rglob("*"):
            if not path.is_file():
                continue
            if path.suffix.lower() not in SOURCE_EXTENSIONS and path.name != "CMakeLists.txt":
                continue
            rel = path.relative_to(root).as_posix()
            if rel.startswith("generated/") or "/generated/" in rel or "__pycache__" in rel:
                continue
            latest = max(latest, path.stat().st_mtime)
    return latest


def find_cli_exe(cli_build_dir: Path, name: str) -> Path | None:
    """按单配置与 MSVC 多配置生成器目录布局探测编译后的可执行文件路径。"""
    suffix = ".exe" if platform.system() == "Windows" else ""
    target = name + suffix
    candidates = (cli_build_dir / target, cli_build_dir / "Release" / target)
    return next((cand for cand in candidates if cand.is_file()), None)


def resolve_cli_exe(cli_build_dir: Path, name: str) -> Path:
    """解析必需的 CLI 工具可执行路径，缺失时立即终止执行。"""
    if (found := find_cli_exe(cli_build_dir, name)) is None:
        raise SystemExit(f"[Error] Missing compiled CLI executable: {name} in {cli_build_dir}")
    return found


def invalidate_targets(paths: ShieldPaths, targets: Sequence[str]) -> None:
    """清理指定 CMake 目标编译出的对象文件与可执行产物，兼容 Makefiles、Ninja 与 Windows MSVC。"""
    for target in targets:
        candidate_dirs = (
            paths.cli_build_dir / "CMakeFiles" / f"{target}.dir",
            paths.cli_build_dir / f"{target}.dir",
        )
        for obj_dir in candidate_dirs:
            if not obj_dir.is_dir():
                continue
            for obj in obj_dir.rglob("*"):
                if obj.is_file() and obj.suffix.lower() in OBJECT_EXTENSIONS:
                    obj.unlink()
        if (exe := find_cli_exe(paths.cli_build_dir, target)) is not None and exe.is_file():
            exe.unlink()


def build_cli_targets(
    paths: ShieldPaths,
    env: Mapping[str, str],
    *,
    targets: Sequence[str] | None = None,
    quiet: bool = False,
    configure: bool = True,
) -> None:
    """调用 CMake 配置并按 Release 模式编译指定 CLI 工具目标。"""
    if configure:
        run(["cmake", "-S", str(paths.cli_src_dir), "-B", str(paths.cli_build_dir)], env=env, quiet=quiet)
    cmd = ["cmake", "--build", str(paths.cli_build_dir), "--config", "Release"]
    if targets:
        for target in targets:
            cmd.extend(["--target", target])
    cmd.append("-j4")
    run(cmd, env=env, quiet=quiet)


def ensure_cli_up_to_date(
    paths: ShieldPaths,
    env: Mapping[str, str],
    *,
    target: str = "shield-cli",
    quiet: bool = False,
) -> Path:
    """检测目标二进制是否存在且不早于 C++ 源码，缺失或过期时自动增量重编。"""
    cli_bin = find_cli_exe(paths.cli_build_dir, target)
    is_stale = cli_bin is None or latest_source_mtime(paths.cli_src_dir, paths.module_src_dir) > cli_bin.stat().st_mtime
    if is_stale:
        build_cli_targets(paths, env, targets=(target,), quiet=quiet, configure=True)
        cli_bin = resolve_cli_exe(paths.cli_build_dir, target)
    assert cli_bin is not None
    return cli_bin


def run_codegen(
    cli_bin: Path,
    key_file: Path,
    policy_file: Path,
    gen_dir: Path,
    env: Mapping[str, str],
    *,
    quiet: bool = False,
) -> None:
    """刷新白盒密钥网络、虚拟机指令集、API 网关与多态桥接生成头文件。"""
    run(
        [
            str(cli_bin),
            "codegen",
            "--key",
            str(key_file),
            "--policy",
            str(policy_file),
            "--out",
            str(gen_dir),
        ],
        env=env,
        quiet=quiet,
    )


def run_defense_audit(
    cli_bin: Path,
    cli_build_dir: Path,
    audit_bins: Sequence[Path],
    env: Mapping[str, str],
) -> None:
    """执行纯防御回归门禁 shield-verify 与目标二进制静态暴露审计 shield-cli audit。"""
    demo_bin = resolve_cli_exe(cli_build_dir, "shield-demo")
    verify_bin = resolve_cli_exe(cli_build_dir, "shield-verify")
    run([str(verify_bin), str(demo_bin)], env=env)
    for bin_path in audit_bins:
        run([str(cli_bin), "audit", "--binary", str(bin_path)], env=env)
