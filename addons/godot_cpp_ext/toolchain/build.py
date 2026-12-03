#!/usr/bin/env python3
"""
官方 godot-cpp 扩展多平台 CMake 构建编排与纯 C++ 独立单测入口工具。

模块定位与核心流程：
1. 将命令行参数解析为强类型不可变 BuildOptions，委托 build_env 建立构建上下文；
2. 支持跳过 godot-cpp 秒级编译并执行 curio_native_tests 纯 C++ 核心单测；
3. 按宿主桌面、Android 与 iOS 目标驱动 CMake 编译，原子落位产物并同步指纹清单。

依赖边界与约束：
- 仅依赖 Python 3.12 标准库与同目录 build_env 模块；
- 锁定 CMake artifacts 产物输出目录，兼容 Ninja、Makefiles、MSVC 与 Xcode 生成器。
"""

import argparse
from collections.abc import Mapping, Sequence
from dataclasses import dataclass
from enum import StrEnum
from pathlib import Path
import platform
import shutil
import sys
from typing import Final

sys.path.insert(0, str(Path(__file__).resolve().parent))

from build_env import (  # noqa: E402
    BuildContext, ManifestEntry, compute_sha256, discover_addon_root, discover_workspace_root,
    install_binary_atomically, locate_android_ndk, merge_manifest, query_xcrun_sdk, run_cmd,
)

# Android 交叉编译目标 ABI 与 Godot 架构后缀映射表。
ANDROID_TARGETS: Final[tuple[tuple[str, str], ...]] = (("arm64-v8a", "arm64"), ("x86_64", "x86_64"))

# iOS 动态框架包内嵌的最小 Info.plist 元数据内容。
IOS_INFO_PLIST: Final[str] = (
    '<?xml version="1.0" encoding="UTF-8"?>\n'
    '<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">\n'
    '<plist version="1.0"><dict>'
    "<key>CFBundleExecutable</key><string>libgodot_cpp_ext.ios</string>"
    "<key>CFBundleIdentifier</key><string>org.godotengine.gdextension.godot-cpp-ext</string>"
    "<key>CFBundleInfoDictionaryVersion</key><string>6.0</string>"
    "<key>CFBundleName</key><string>godot_cpp_ext</string>"
    "<key>CFBundlePackageType</key><string>FMWK</string>"
    "<key>CFBundleShortVersionString</key><string>2.0.0</string>"
    "<key>CFBundleVersion</key><string>1</string>"
    "<key>DTPlatformName</key><string>iphoneos</string>"
    "<key>MinimumOSVersion</key><string>15.0</string>"
    "</dict></plist>\n"
)


class BuildTarget(StrEnum):
    """命令行可选构建目标模式枚举。"""

    HOST = "host"
    TEST = "test"
    ANDROID = "android"
    IOS = "ios"
    ALL = "all"


@dataclass(frozen=True, slots=True, kw_only=True)
class BuildOptions:
    """命令行解析后的强类型不可变构建参数集合。"""

    target: BuildTarget
    universal: bool
    release: bool
    workspace: Path | None
    build_root: Path | None


def _run_cmake_build(
    ctx: BuildContext,
    build_dir: Path,
    defines: Sequence[str],
    extra_env: Mapping[str, str] | None = None,
) -> Path:
    """配置并并行编译 CMake 目标，返回确定性产物输出目录。"""
    artifact_dir = build_dir / "artifacts"
    build_dir.mkdir(parents=True, exist_ok=True)
    generator = ("-G", "Ninja") if ctx.has_ninja else ()
    cfg_cmd: tuple[str | Path, ...] = (
        "cmake", "-S", ctx.addon_dir, "-B", build_dir, "-DCMAKE_BUILD_TYPE=Release",
        f"-DWORKSPACE_ROOT={ctx.workspace_root}", f"-DGODOT_CPP_EXT_ARTIFACT_DIR={artifact_dir}",
        f"-DGODOT_CPP_EXT_INCLUDE_TESTS={ctx.tests_flag}", *generator, *defines,
    )
    run_cmd(cfg_cmd, ctx.workspace_root, extra_env)
    run_cmd(("cmake", "--build", build_dir, "--config", "Release", "--parallel"), ctx.workspace_root, extra_env)
    return artifact_dir


def _resolve_desktop_artifact(sys_name: str, machine: str) -> tuple[str, str]:
    """按宿主操作系统与处理器架构模式匹配平台子目录名与动态库文件名。"""
    match (sys_name, machine.lower()):
        case ("Darwin", _):
            return "macos", "libgodot_cpp_ext.macos.universal.dylib"
        case ("Windows", _):
            return "windows", "libgodot_cpp_ext.windows.x86_64.dll"
        case (_, "aarch64" | "arm64"):
            return "linux", "libgodot_cpp_ext.linux.arm64.so"
        case _:
            return "linux", "libgodot_cpp_ext.linux.x86_64.so"


def _desktop_strip_and_sign_cmds(sys_name: str) -> tuple[tuple[str, ...], tuple[str, ...]]:
    """按宿主桌面系统返回剥离符号与代码签名命令前缀。"""
    strip_cmd: tuple[str, ...] = ()
    sign_cmd: tuple[str, ...] = ()
    if sys_name in {"Darwin", "Linux"} and shutil.which("strip"):
        strip_cmd = ("strip", "-x" if sys_name == "Darwin" else "--strip-unneeded")
    if sys_name == "Darwin" and shutil.which("codesign"):
        sign_cmd = ("codesign", "--force", "--sign", "-")
    return strip_cmd, sign_cmd


def _sync_compile_commands(build_dir: Path, build_root: Path) -> None:
    """同步最新 compile_commands.json 至构建根上级目录供 clangd 索引。"""
    if (compile_db := build_dir / "compile_commands.json").is_file():
        build_root.parent.mkdir(parents=True, exist_ok=True)
        shutil.copy2(compile_db, build_root.parent / "compile_commands.json")


def run_standalone_cpp_tests(ctx: BuildContext) -> None:
    """跳过 godot-cpp 编译纯 C++ 核心库与独立单测程序并立即运行断言。"""
    bdir = ctx.build_root / "standalone_tests"
    defines = ("-DGODOT_CPP_EXT_BUILD_BRIDGE=OFF", "-DGODOT_CPP_EXT_BUILD_STANDALONE_TESTS=ON")
    extra_env = {"SDKROOT": sdk} if (sdk := query_xcrun_sdk("macosx")) else None
    artifact_dir = _run_cmake_build(ctx, bdir, defines, extra_env)
    exe_name = "curio_native_tests.exe" if platform.system() == "Windows" else "curio_native_tests"
    run_cmd((artifact_dir / exe_name,), ctx.workspace_root)


def build_host_desktop(ctx: BuildContext, *, universal: bool) -> ManifestEntry:
    """编译当前宿主桌面动态库，经原子剥离与签名后返回清单条目。"""
    sys_name = platform.system()
    plat_dir, lib_name = _resolve_desktop_artifact(sys_name, platform.machine())
    build_dir = ctx.build_subdir(plat_dir)
    gd_target = "template_debug" if ctx.include_tests else "template_release"
    defines = [
        f"-DGODOTCPP_TARGET={gd_target}",
        f"-DGODOTCPP_USE_HOT_RELOAD={ctx.tests_flag}",
        f"-DGODOT_CPP_EXT_EMBED_DOCS={ctx.tests_flag}",
    ]
    extra_env: dict[str, str] = {}
    if sys_name == "Darwin":
        if macos_sdk := query_xcrun_sdk("macosx"):
            extra_env["SDKROOT"] = macos_sdk
        archs = "arm64;x86_64" if universal else platform.machine()
        defines.append(f"-DCMAKE_OSX_ARCHITECTURES={archs}")

    artifact_dir = _run_cmake_build(ctx, build_dir, defines, extra_env)
    _sync_compile_commands(build_dir, ctx.build_root)

    dst_lib = ctx.addon_dir / "bin" / plat_dir / lib_name
    strip_cmd, sign_cmd = _desktop_strip_and_sign_cmds(sys_name)
    install_binary_atomically(
        artifact_dir / lib_name,
        dst_lib,
        ctx.workspace_root,
        strip_cmd=strip_cmd,
        sign_cmd=sign_cmd,
    )
    rel = f"{plat_dir}/{lib_name}"
    print(f"[godot_cpp_ext] Built {plat_dir} -> bin/{rel} size={dst_lib.stat().st_size}B")
    return rel, compute_sha256(dst_lib)


def build_android_targets(ctx: BuildContext) -> list[ManifestEntry]:
    """交叉编译 Android 双架构动态库并原子落位，返回生成的清单条目列表。"""
    if (ndk := locate_android_ndk()) is None:
        print("[godot_cpp_ext] Android NDK not found; skipping Android build.")
        return []
    toolchain = ndk / "build" / "cmake" / "android.toolchain.cmake"
    llvm_strip = next(ndk.glob("toolchains/llvm/prebuilt/*/bin/llvm-strip"), None)
    strip_cmd: tuple[str | Path, ...] = (llvm_strip, "--strip-unneeded") if llvm_strip is not None else ()

    results: list[ManifestEntry] = []
    for abi, gd_arch in ANDROID_TARGETS:
        bdir = ctx.build_subdir(f"android_{gd_arch}")
        stem = f"libgodot_cpp_ext.android.{gd_arch}"
        defines = (
            f"-DCMAKE_TOOLCHAIN_FILE={toolchain}",
            f"-DANDROID_ABI={abi}",
            "-DANDROID_PLATFORM=android-24",
            "-DGODOTCPP_TARGET=template_release",
            "-DGODOTCPP_USE_HOT_RELOAD=OFF",
            "-DGODOT_CPP_EXT_EMBED_DOCS=OFF",
            f"-DGODOT_CPP_EXT_OUTPUT_STEM={stem}",
        )
        artifact_dir = _run_cmake_build(ctx, bdir, defines)
        so_name = f"{stem}.so"
        dst_so = ctx.addon_dir / "bin" / "android" / so_name
        install_binary_atomically(artifact_dir / so_name, dst_so, ctx.workspace_root, strip_cmd=strip_cmd)
        results.append((f"android/{so_name}", compute_sha256(dst_so)))
        print(f"[godot_cpp_ext] Built Android {abi} -> bin/android/{so_name} size={dst_so.stat().st_size}B")
    return results


def build_ios_framework(ctx: BuildContext) -> list[ManifestEntry]:
    """交叉编译 iOS arm64 动态框架并写入安装名与元数据，返回清单条目列表。"""
    if not (ios_sdk := query_xcrun_sdk("iphoneos")):
        return []
    bdir = ctx.build_subdir("ios_arm64")
    defines = (
        "-DCMAKE_SYSTEM_NAME=iOS",
        f"-DCMAKE_OSX_SYSROOT={ios_sdk}",
        "-DCMAKE_OSX_ARCHITECTURES=arm64",
        "-DCMAKE_OSX_DEPLOYMENT_TARGET=15.0",
        "-DGODOTCPP_TARGET=template_release",
        "-DGODOTCPP_USE_HOT_RELOAD=OFF",
        "-DGODOT_CPP_EXT_EMBED_DOCS=OFF",
        "-DGODOT_CPP_EXT_OUTPUT_STEM=libgodot_cpp_ext.ios",
        "-DCMAKE_INSTALL_NAME_DIR=@rpath/libgodot_cpp_ext.ios.framework",
    )
    artifact_dir = _run_cmake_build(ctx, bdir, defines, {"SDKROOT": ios_sdk})

    fw_dir = ctx.addon_dir / "bin" / "ios" / "libgodot_cpp_ext.ios.framework"
    if fw_dir.exists():
        shutil.rmtree(fw_dir)
    fw_dir.mkdir(parents=True, exist_ok=True)

    fw_bin = fw_dir / "libgodot_cpp_ext.ios"
    install_binary_atomically(
        artifact_dir / "libgodot_cpp_ext.ios.dylib",
        fw_bin,
        ctx.workspace_root,
        strip_cmd=("strip", "-x"),
    )
    run_cmd(("install_name_tool", "-id", "@rpath/libgodot_cpp_ext.ios.framework/libgodot_cpp_ext.ios", fw_bin), ctx.workspace_root)
    (fw_dir / "Info.plist").write_text(IOS_INFO_PLIST, encoding="utf-8")

    print(f"[godot_cpp_ext] Built iOS arm64 framework -> bin/ios/libgodot_cpp_ext.ios.framework size={fw_bin.stat().st_size}B")
    return [("ios/libgodot_cpp_ext.ios.framework/libgodot_cpp_ext.ios", compute_sha256(fw_bin))]


def _parse_options(argv: Sequence[str] | None = None) -> BuildOptions:
    """解析命令行参数并封装为不可变 BuildOptions 实例。"""
    parser = argparse.ArgumentParser(description="Build godot-cpp GDExtension and standalone C++ tests")
    parser.add_argument("--universal", action="store_true", help="Build macOS arm64+x86_64 universal binary")
    parser.add_argument("--release", action="store_true", help="Exclude src/test/**/native sources from production binaries")
    parser.add_argument("--target", type=BuildTarget, choices=tuple(BuildTarget), default=BuildTarget.HOST)
    parser.add_argument("--workspace", type=Path, default=None, help="Explicit workspace root override")
    parser.add_argument("--build-root", type=Path, default=None, help="Explicit build cache directory override")
    ns = parser.parse_args(argv)
    return BuildOptions(
        target=ns.target,
        universal=bool(ns.universal),
        release=bool(ns.release),
        workspace=ns.workspace,
        build_root=ns.build_root,
    )


def main(argv: Sequence[str] | None = None) -> None:
    """脚本主入口，按目标模式执行纯 C++ 单测或平台构建并更新指纹清单。"""
    opts = _parse_options(argv)
    addon_dir = discover_addon_root(Path(__file__))
    ws_root = opts.workspace.resolve() if opts.workspace is not None else discover_workspace_root(addon_dir)
    build_root = opts.build_root.resolve() if opts.build_root is not None else (ws_root / "build" / "godot_cpp_ext")
    ctx = BuildContext(
        addon_dir=addon_dir,
        workspace_root=ws_root,
        build_root=build_root,
        include_tests=not opts.release,
        has_ninja=shutil.which("ninja") is not None,
    )

    if opts.target is BuildTarget.TEST:
        run_standalone_cpp_tests(ctx)
        return

    entries: list[ManifestEntry] = []
    if opts.target in {BuildTarget.HOST, BuildTarget.ALL}:
        entries.append(build_host_desktop(ctx, universal=opts.universal or opts.target is BuildTarget.ALL))
    if opts.target in {BuildTarget.ANDROID, BuildTarget.ALL}:
        entries.extend(build_android_targets(ctx))
    if opts.target in {BuildTarget.IOS, BuildTarget.ALL}:
        entries.extend(build_ios_framework(ctx))
    if entries:
        merge_manifest(addon_dir / "bin" / "manifest.sha256", entries)


if __name__ == "__main__":
    main()
