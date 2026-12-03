"""
模块职责: 六端定制模板构建策略注册表与统一分发入口。

核心能力:
- 维护 macOS、Windows、LinuxBSD、Android、iOS、Web 六端构建器映射表 BUILDERS。
- 通过 dispatch_build_platform 消除巨型平台分支，支持按策略表开闭扩展新平台。

边界与依赖:
- 采用 PEP 420 隐式命名空间组织，仅汇总并转发 lib.platforms 下各具体策略模块。
"""

from __future__ import annotations

from collections.abc import Mapping
from typing import Final

from .common import PlatformBuildContext, PlatformBuildResult, PlatformBuilder
from .desktop import build_linuxbsd, build_macos, build_windows
from .mobile import build_android, build_ios
from .web import build_web

__all__: Final[tuple[str, ...]] = (
    "BUILDERS",
    "PlatformBuildContext",
    "PlatformBuildResult",
    "dispatch_build_platform",
)

BUILDERS: Final[Mapping[str, PlatformBuilder]] = {
    "macos": build_macos,
    "windows": build_windows,
    "linuxbsd": build_linuxbsd,
    "android": build_android,
    "ios": build_ios,
    "web": build_web,
}


def dispatch_build_platform(ctx: PlatformBuildContext) -> PlatformBuildResult:
    """按目标平台标识分派至对应平台编译策略并产出模板集合。"""
    if (builder := BUILDERS.get(ctx.platform)) is None:
        raise SystemExit(f"[Error] Unsupported target platform: {ctx.platform}")
    return builder(ctx)
