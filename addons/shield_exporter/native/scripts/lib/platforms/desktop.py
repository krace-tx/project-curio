"""
模块职责: 桌面三端导出模板构建策略，覆盖 macOS、Windows 与 LinuxBSD。

核心能力:
- macOS 支持自动探测或脚本安装 Vulkan SDK，并按单架构或 lipo Universal 合并产出 macos.zip。
- Windows 自动识别本机 MSVC 与跨编译 MinGW/LLVM 工具链并按需探测可选依赖开关。
- LinuxBSD 编译 Release 模板并收集非 console 可执行体进入二进制安全审计。

边界与依赖:
- 依赖 lib.platforms.common、lib.archive_packager 与 lib.process，仅承担桌面端构建差异。
"""

from __future__ import annotations

import platform
import shutil
from collections.abc import Mapping, Sequence
from pathlib import Path
from typing import Final

from ..archive_packager import package_macos_zip
from ..process import run
from .common import PlatformBuildContext, PlatformBuildResult, build_base_scons_cmd, copy_glob

__all__: Final[tuple[str, ...]] = (
    "MACOS_OPTIONAL_DEPS",
    "WINDOWS_OPTIONAL_DEPS",
    "build_linuxbsd",
    "build_macos",
    "build_windows",
    "detect_vulkan_sdk",
)

MACOS_OPTIONAL_DEPS: Final[tuple[tuple[str, str], ...]] = (
    ("bin/build_deps/accesskit", "accesskit=no"),
    ("bin/build_deps/angle", "angle=no"),
)

WINDOWS_OPTIONAL_DEPS: Final[tuple[tuple[str, str], ...]] = (
    ("bin/build_deps/accesskit", "accesskit=no"),
    ("bin/build_deps/angle", "angle=no"),
    ("bin/build_deps/winrt_mingw", "winrt=no"),
    ("bin/build_deps/mesa_nir", "d3d12=no"),
)


def detect_vulkan_sdk(
    explicit: str,
    godot_src: Path,
    toolchain_root: str,
    env: Mapping[str, str],
) -> str:
    """按显式路径、环境变量、本地 SDK 目录顺序探测 macOS Vulkan SDK，缺失时调用官方脚本安装。"""
    candidates: list[Path] = []
    if explicit:
        candidates.append(Path(explicit))
    if env_vk := env.get("VULKAN_SDK", "").strip():
        candidates.append(Path(env_vk))

    search_bases: list[Path] = []
    if toolchain_root:
        search_bases.append(Path(toolchain_root) / "vulkan-sdk")
    search_bases.append(Path.home() / "VulkanSDK")
    for base in search_bases:
        if base.is_dir():
            if versions := sorted((p for p in base.iterdir() if p.is_dir() and not p.name.startswith(".")), key=lambda p: p.name):
                candidates.append(versions[-1])

    if found := next((cand for cand in candidates if cand.is_dir()), None):
        return str(found)

    install_sh = godot_src / "misc/scripts/install_vulkan_sdk_macos.sh"
    if install_sh.is_file():
        print("[Deps] Installing MoltenVK / Vulkan SDK via Godot official script...", flush=True)
        run(["sh", str(install_sh)], env=env)
        vk_base = Path.home() / "VulkanSDK"
        if vk_base.is_dir():
            if versions := sorted((p for p in vk_base.iterdir() if p.is_dir()), key=lambda p: p.name):
                return str(versions[-1])
    return ""


def _append_missing_optional_deps(
    godot_src: Path,
    extra: list[str],
    deps: Sequence[tuple[str, str]],
) -> None:
    for rel_dir, flag in deps:
        if not (godot_src / rel_dir).is_dir():
            extra.append(flag)


def build_macos(ctx: PlatformBuildContext) -> PlatformBuildResult:
    """编译 macOS 单架构或 Universal 模板，使用 lipo 合并并封装 macos.zip。"""
    if platform.system() != "Darwin":
        raise SystemExit("[Error] macOS export templates can only be built on a macOS host.")

    base_scons = build_base_scons_cmd(ctx)
    extra: list[str] = ["platform=macos", "lto=thin", "optimize=speed"]
    if vk := detect_vulkan_sdk(ctx.vulkan_sdk, ctx.godot_src, ctx.toolchain_root, ctx.env):
        extra.append(f"vulkan_sdk_path={vk}")
    _append_missing_optional_deps(ctx.godot_src, extra, MACOS_OPTIONAL_DEPS)

    if ctx.arch == "universal":
        run(base_scons + extra + ["arch=arm64"], env=ctx.env)
        run(base_scons + extra + ["arch=x86_64"], env=ctx.env)
        uni_bin = ctx.godot_src / "bin/godot.macos.template_release.universal"
        run(
            [
                "lipo",
                "-create",
                str(ctx.godot_src / "bin/godot.macos.template_release.arm64"),
                str(ctx.godot_src / "bin/godot.macos.template_release.x86_64"),
                "-output",
                str(uni_bin),
            ],
            env=ctx.env,
        )
        chosen_bin_name = uni_bin.name
    else:
        arch = ctx.arch or "arm64"
        run(base_scons + extra + [f"arch={arch}"], env=ctx.env)
        chosen_bin_name = f"godot.macos.template_release.{arch}"

    copied = copy_glob(ctx.godot_src / "bin", "*macos*template_release*", ctx.out_dir)
    outputs = list(copied)
    audit_bins: list[Path] = []
    chosen_out_bin = ctx.out_dir / chosen_bin_name
    if chosen_out_bin.is_file():
        audit_bins.append(chosen_out_bin)
        outputs.append(package_macos_zip(ctx.godot_src, chosen_out_bin, ctx.out_dir))
    return PlatformBuildResult(outputs=outputs, audit_bins=audit_bins)


def build_windows(ctx: PlatformBuildContext) -> PlatformBuildResult:
    """编译 Windows 原生 MSVC 或跨平台 MinGW 定制模板。"""
    arch = ctx.arch or "x86_64"
    is_win_host = platform.system() == "Windows"
    has_llvm_mingw = bool(shutil.which(f"{arch}-w64-mingw32-clang++", path=ctx.env.get("PATH")))
    lto_mode = "thin" if (is_win_host or has_llvm_mingw) else "none"
    extra = ["platform=windows", f"arch={arch}", f"lto={lto_mode}", "optimize=speed"]
    if not is_win_host:
        extra.append("use_mingw=yes")

    _append_missing_optional_deps(ctx.godot_src, extra, WINDOWS_OPTIONAL_DEPS)

    run(build_base_scons_cmd(ctx) + extra, env=ctx.env)
    copied = copy_glob(ctx.godot_src / "bin", "*windows*template_release*", ctx.out_dir)
    audit_bins = [p for p in copied if p.suffix == ".exe" and "console" not in p.name]
    return PlatformBuildResult(outputs=list(copied), audit_bins=audit_bins)


def build_linuxbsd(ctx: PlatformBuildContext) -> PlatformBuildResult:
    """编译 LinuxBSD 定制导出模板。"""
    arch = ctx.arch or "x86_64"
    run(
        build_base_scons_cmd(ctx) + ["platform=linuxbsd", f"arch={arch}", "lto=thin", "optimize=speed"],
        env=ctx.env,
    )
    copied = copy_glob(ctx.godot_src / "bin", "*linuxbsd*template_release*", ctx.out_dir)
    audit_bins = [p for p in copied if "console" not in p.name]
    return PlatformBuildResult(outputs=list(copied), audit_bins=audit_bins)
