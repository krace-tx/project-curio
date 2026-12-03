"""
模块职责: Shield 工程路径契约与跨平台子进程环境变量解析器。

核心能力:
- 通过 ShieldPaths.discover 自动向上定位仓库根目录，统一派生 CLI、安全核、策略词库与模板输出路径。
- 通过 build_runtime_env 统一注入 UTF-8 编码环境变量，并按 Windows 与 macOS/Linux 规则补全工具链搜索路径。

边界与依赖:
- 只做只读路径计算与环境变量字典构建，不执行磁盘写入或子进程调度。
"""

from __future__ import annotations

import os
import platform
import sys
from dataclasses import dataclass
from pathlib import Path
from typing import Final

__all__: Final[tuple[str, ...]] = (
    "MACOS_EXTRA_PATHS",
    "ShieldPaths",
    "build_runtime_env",
    "resolve_toolchain_root",
)

MACOS_EXTRA_PATHS: Final[tuple[str, ...]] = (
    "/opt/homebrew/bin",
    "/usr/local/bin",
    "/Library/Frameworks/Python.framework/Versions/3.12/bin",
)


@dataclass(frozen=True, slots=True)
class ShieldPaths:
    """Shield 工程常用目录与契约文件只读路径集合。"""

    repo_root: Path
    addon_dir: Path
    native_dir: Path
    cli_src_dir: Path
    cli_build_dir: Path
    module_src_dir: Path
    gen_dir: Path
    patch_dir: Path
    policy_file: Path
    lexicon_dir: Path
    default_key_file: Path
    templates_base_dir: Path

    @classmethod
    def discover(cls, start_path: Path | None = None) -> ShieldPaths:
        """从起始路径向上探测包含 addons/shield_exporter/native 的工程根目录。"""
        probe = (start_path or Path(__file__)).resolve()
        if (repo_root := next((p for p in (probe, *probe.parents) if (p / "addons/shield_exporter/native").is_dir()), None)) is None:
            raise SystemExit("[Error] Unable to locate addons/shield_exporter/native from script path.")
        return cls.from_repo_root(repo_root)

    @classmethod
    def from_repo_root(cls, repo_root: Path) -> ShieldPaths:
        """根据指定仓库根目录构建完整的 Shield 路径契约实例。"""
        addon_dir = repo_root / "addons/shield_exporter"
        native_dir = addon_dir / "native"
        module_src_dir = native_dir / "godot-module/shield"
        return cls(
            repo_root=repo_root,
            addon_dir=addon_dir,
            native_dir=native_dir,
            cli_src_dir=native_dir / "shield-cli",
            cli_build_dir=repo_root / "build/shield-cli",
            module_src_dir=module_src_dir,
            gen_dir=module_src_dir / "generated",
            patch_dir=native_dir / "engine-patches",
            policy_file=native_dir / "profiles/default_policy.toml",
            lexicon_dir=native_dir / "profiles/poison_lexicons",
            default_key_file=repo_root / "build/master.skey",
            templates_base_dir=repo_root / "build/templates",
        )


def resolve_toolchain_root(explicit: str) -> str:
    """按显式参数、GODOT_TOOLCHAIN_HOME 环境变量与默认工具目录顺序解析引擎工具链根目录。"""
    if cleaned := explicit.strip():
        return cleaned
    if env_root := os.environ.get("GODOT_TOOLCHAIN_HOME", "").strip():
        return env_root
    return str(Path.home() / "Tools/godot-tools")


def build_runtime_env() -> dict[str, str]:
    """构建跨平台子进程环境变量，统一 UTF-8 I/O 编码并补全 Windows/macOS 工具链 PATH。"""
    env = os.environ.copy()
    env.setdefault("PYTHONUTF8", "1")
    env.setdefault("PYTHONIOENCODING", "utf-8")
    match platform.system():
        case "Windows":
            py_dir = Path(sys.executable).resolve().parent
            extra_paths: tuple[str, ...] = (str(py_dir), str(py_dir / "Scripts"))
        case _:
            extra_paths = MACOS_EXTRA_PATHS
    env["PATH"] = os.pathsep.join(extra_paths) + os.pathsep + env.get("PATH", "")
    return env
