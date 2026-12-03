"""
模块职责: 移动双端导出模板构建策略，覆盖 Android 与 iOS。

核心能力:
- 自动探测并注入跨平台 Android SDK 与 OpenJDK 17 环境，支持 Windows 版本化 JDK 扫描与 cmd.exe 调用 gradlew.bat。
- 双架构编译 Android 原生共享库并通过 Gradle 生成 APK 与 android_source.zip。
- 在 macOS 宿主编译 iOS 真机与模拟器静态库，合并 libgodot.xcframework 并按需重打包 ios.zip。

边界与依赖:
- 依赖 lib.platforms.common、lib.archive_packager 与 lib.process，仅承担移动端构建逻辑。
"""

from __future__ import annotations

import os
import platform
import shutil
import subprocess
import tempfile
from pathlib import Path
from typing import Final

from ..archive_packager import find_official_ios_zip, package_ios_zip_if_available
from ..process import run, safe_rmtree
from .common import PlatformBuildContext, PlatformBuildResult, build_base_scons_cmd

__all__: Final[tuple[str, ...]] = (
    "WINDOWS_JDK_ROOTS",
    "build_android",
    "build_ios",
    "detect_android_env",
)

## Windows 平台扫描版本化 OpenJDK 17 安装目录的根路径列表。
WINDOWS_JDK_ROOTS: Final[tuple[Path, ...]] = (
    Path("C:/Program Files/Microsoft"),
    Path("C:/Program Files/Eclipse Adoptium"),
    Path("C:/Program Files/Java"),
)


def _resolve_android_sdk(env: dict[str, str], android_sdk: str) -> str:
    """按显式入参、环境变量与跨平台默认路径解析 Android SDK 根目录。"""
    if sdk := (android_sdk or env.get("ANDROID_HOME") or env.get("ANDROID_SDK_ROOT") or ""):
        if Path(sdk).is_dir():
            return sdk
    match platform.system():
        case "Windows":
            default_sdk = Path(env.get("LOCALAPPDATA", "")) / "Android/Sdk"
        case "Darwin":
            default_sdk = Path.home() / "Library/Android/sdk"
        case _:
            default_sdk = Path.home() / "Android/Sdk"
    if default_sdk.is_dir():
        return str(default_sdk)
    raise SystemExit("[Error] ANDROID_HOME not found. Configure Android SDK path first.")


def _windows_jdk_candidates() -> list[Path]:
    """收集 Windows 平台常见及版本化 OpenJDK 17 候选目录。"""
    candidates: list[Path] = [
        Path("C:/Program Files/Microsoft/jdk-17"),
        Path("C:/Program Files/Eclipse Adoptium/jdk-17"),
        Path("C:/Program Files/Android/Android Studio/jbr"),
    ]
    for base in WINDOWS_JDK_ROOTS:
        if base.is_dir():
            candidates.extend(sorted(base.glob("jdk-17*"), reverse=True))
    return candidates


def _resolve_java_home(env: dict[str, str], java_sdk: str) -> str:
    """解析 OpenJDK 17 安装根目录，支持显式入参、JAVA_HOME 与宿主自动探测。"""
    if explicit := (java_sdk or env.get("JAVA_HOME") or ""):
        return explicit if Path(explicit).is_dir() else ""
    if platform.system() == "Windows":
        candidates = _windows_jdk_candidates()
    else:
        candidates = [
            Path("/opt/homebrew/opt/openjdk@17/libexec/openjdk.jdk/Contents/Home"),
            Path("/usr/local/opt/openjdk@17/libexec/openjdk.jdk/Contents/Home"),
            Path("/Applications/Android Studio.app/Contents/jbr/Contents/Home"),
        ]
    return next((str(cand) for cand in candidates if cand.is_dir()), "")


def detect_android_env(env: dict[str, str], android_sdk: str, java_sdk: str) -> None:
    """解析并校验 Android SDK 与 OpenJDK 17 路径并注入子进程环境变量。"""
    sdk = _resolve_android_sdk(env, android_sdk)
    env["ANDROID_HOME"] = sdk
    env["ANDROID_SDK_ROOT"] = sdk
    if jdk := _resolve_java_home(env, java_sdk):
        env["JAVA_HOME"] = jdk
        env["PATH"] = str(Path(jdk) / "bin") + os.pathsep + env.get("PATH", "")


def build_android(ctx: PlatformBuildContext) -> PlatformBuildResult:
    """双架构编译 Android 原生共享库并通过 Gradle 封装 APK 与 android_source.zip。"""
    proc_env = dict(ctx.env)
    detect_android_env(proc_env, ctx.android_sdk, ctx.java_sdk)
    base_scons = build_base_scons_cmd(ctx)
    run(base_scons + ["platform=android", "arch=arm64", "lto=thin", "optimize=speed"], env=proc_env)
    run(base_scons + ["platform=android", "arch=x86_64", "lto=thin", "optimize=speed"], env=proc_env)

    java_dir = ctx.godot_src / "platform/android/java"
    is_win = platform.system() == "Windows"
    gradlew = str(java_dir / ("gradlew.bat" if is_win else "gradlew"))
    gradle_args = [gradlew, "generateGodotTemplates", "--no-daemon", "-Djava.net.useSystemProxies=true"]
    gradle_cmd = ["cmd.exe", "/c", *gradle_args] if is_win else gradle_args
    try:
        run(gradle_cmd, cwd=java_dir, env=proc_env)
    except subprocess.CalledProcessError:
        print("[Gradle] Retrying generateGodotTemplates after transient network error...", flush=True)
        run(gradle_cmd, cwd=java_dir, env=proc_env)

    outputs: list[Path] = []
    for name in ("android_release.apk", "android_source.zip"):
        src = ctx.godot_src / "bin" / name
        if not src.is_file():
            raise SystemExit(f"[Error] Expected artifact missing: {src}")
        dst = ctx.out_dir / name
        shutil.copy2(src, dst)
        outputs.append(dst)

    if (dbg_apk := ctx.godot_src / "bin/android_debug.apk").is_file():
        dst = ctx.out_dir / dbg_apk.name
        shutil.copy2(dbg_apk, dst)
        outputs.append(dst)

    return PlatformBuildResult(outputs=outputs, audit_bins=[])


def build_ios(ctx: PlatformBuildContext) -> PlatformBuildResult:
    """编译 iOS 真机与模拟器 arm64 静态库，封装 libgodot.xcframework 并按需重打包 ios.zip。"""
    if platform.system() != "Darwin":
        raise SystemExit("[Error] iOS export templates can only be built on a macOS host.")

    base_scons = build_base_scons_cmd(ctx)
    # 静态库开启 thin LTO 会产出 LLVM bitcode 导致 xcodebuild -create-xcframework 解析架构头失败
    ios_flags = ["platform=ios", "arch=arm64", "lto=none", "optimize=speed", "ccflags=-Wno-#warnings"]
    run(base_scons + [*ios_flags, "ios_simulator=no"], env=ctx.env)
    run(base_scons + [*ios_flags, "ios_simulator=yes"], env=ctx.env)

    xcfw = ctx.out_dir / "libgodot.xcframework"
    safe_rmtree(xcfw)
    with tempfile.TemporaryDirectory(prefix="shield_ios_fw_") as fw_stage:
        dev_dir = Path(fw_stage) / "device"
        sim_dir = Path(fw_stage) / "sim"
        dev_dir.mkdir(parents=True, exist_ok=True)
        sim_dir.mkdir(parents=True, exist_ok=True)
        shutil.copy2(ctx.godot_src / "bin/libgodot.ios.template_release.arm64.a", dev_dir / "libgodot.a")
        shutil.copy2(ctx.godot_src / "bin/libgodot.ios.template_release.arm64.simulator.a", sim_dir / "libgodot.a")
        run(
            [
                "xcodebuild",
                "-create-xcframework",
                "-library",
                str(dev_dir / "libgodot.a"),
                "-library",
                str(sim_dir / "libgodot.a"),
                "-output",
                str(xcfw),
            ],
            env=ctx.env,
        )

    outputs: list[Path] = [xcfw]
    if (official_ios := find_official_ios_zip(ctx.official_templates_dir, ctx.branch)) is not None:
        outputs.append(package_ios_zip_if_available(official_ios, xcfw, ctx.out_dir))
    else:
        print(
            "[Warn] Official ios.zip not found locally; skipped ios.zip repacking, emitted libgodot.xcframework.",
            flush=True,
        )
    return PlatformBuildResult(outputs=outputs, audit_bins=[])
