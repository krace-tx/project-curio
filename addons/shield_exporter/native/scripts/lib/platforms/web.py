"""
模块职责: Web Wasm 定制导出模板构建策略。

核心能力:
- 驱动 Emscripten 与 SCons 编译单线程精简体积 WebAssembly 发布模板并输出模板压缩包。

边界与依赖:
- 依赖 lib.platforms.common 与 lib.process，仅处理 platform=web 编译流程。
"""

from __future__ import annotations

from typing import Final

from ..process import run
from .common import PlatformBuildContext, PlatformBuildResult, build_base_scons_cmd, copy_glob

__all__: Final[tuple[str, ...]] = ("build_web",)


def build_web(ctx: PlatformBuildContext) -> PlatformBuildResult:
    """编译单线程精简体积 WebAssembly 定制导出模板。"""
    run(build_base_scons_cmd(ctx) + ["platform=web", "threads=no", "optimize=size"], env=ctx.env)
    outputs = copy_glob(ctx.godot_src / "bin", "*web*template_release*.zip", ctx.out_dir)
    return PlatformBuildResult(outputs=outputs, audit_bins=[])
