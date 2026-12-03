"""
模块职责: 六端定制模板构建公共契约模型、SCons 命令装配与产物拷贝辅助。

核心能力:
- 定义 TargetPlatform、PlatformBuildContext、PlatformBuildResult 与 PlatformBuilder 强类型协议。
- 提供 resolve_scons_prefix 跨平台探测 scons 可执行命令、Windows Scripts 目录或 python -m SCons 回退。
- 提供 copy_glob 严格校对并导出 Godot bin 构建产物。

边界与依赖:
- 不包含具体单平台构建逻辑，仅供 lib.platforms 下各端策略模块复用。
"""

from __future__ import annotations

import importlib.util
import platform
import shutil
import sys
from collections.abc import Callable, Mapping
from dataclasses import dataclass
from pathlib import Path
from typing import Final, Literal, TypeAlias

__all__: Final[tuple[str, ...]] = (
    "PlatformBuildContext",
    "PlatformBuildResult",
    "PlatformBuilder",
    "TargetPlatform",
    "build_base_scons_cmd",
    "copy_glob",
    "resolve_scons_prefix",
)

TargetPlatform: TypeAlias = Literal["macos", "windows", "linuxbsd", "android", "ios", "web"]


@dataclass(frozen=True, slots=True)
class PlatformBuildContext:
    """单平台模板编译所需的不可变上下文参数集合。"""

    platform: str
    arch: str
    branch: str
    jobs: str
    godot_src: Path
    out_dir: Path
    toolchain_root: str
    official_templates_dir: str
    android_sdk: str
    java_sdk: str
    vulkan_sdk: str
    env: Mapping[str, str]


@dataclass(frozen=True, slots=True)
class PlatformBuildResult:
    """单平台构建产出的模板文件列表与待执行二进制安全审计的可执行路径。"""

    outputs: list[Path]
    audit_bins: list[Path]


PlatformBuilder: TypeAlias = Callable[[PlatformBuildContext], PlatformBuildResult]


def resolve_scons_prefix(env: Mapping[str, str]) -> list[str]:
    """跨平台定位 SCons 调用前缀，兼容 macOS、Linux 与 Windows Python Scripts 目录。"""
    if found := shutil.which("scons", path=env.get("PATH")):
        return [found]
    if platform.system() == "Windows":
        scripts_dir = Path(sys.executable).resolve().parent / "Scripts"
        if (cand := next((scripts_dir / name for name in ("scons.exe", "scons.bat") if (scripts_dir / name).is_file()), None)) is not None:
            return [str(cand)]
    if importlib.util.find_spec("SCons") is not None:
        return [sys.executable, "-m", "SCons"]
    return ["scons"]


def build_base_scons_cmd(ctx: PlatformBuildContext) -> list[str]:
    """构建各平台共用的 SCons Release 模板基础命令参数。"""
    return [
        *resolve_scons_prefix(ctx.env),
        "-C",
        str(ctx.godot_src),
        "target=template_release",
        "debug_symbols=no",
        f"-j{ctx.jobs}",
    ]


def copy_glob(src_dir: Path, pattern: str, dst_dir: Path) -> list[Path]:
    """按通配模式从 Godot bin 目录复制模板产物到目标输出目录，未命中时立即报错。"""
    if not (matched := sorted(p for p in src_dir.glob(pattern) if p.is_file())):
        raise SystemExit(f"[Error] No build artifact matched {src_dir / pattern}")
    copied: list[Path] = []
    for item in matched:
        dst = dst_dir / item.name
        shutil.copy2(item, dst)
        copied.append(dst)
    return copied
