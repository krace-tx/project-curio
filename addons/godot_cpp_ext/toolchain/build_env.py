#!/usr/bin/env python3
"""
构建环境动态探测、跨平台工具链寻址、二进制原子落位与摘要归并模块。

模块定位与核心流程：
1. 动态向上探测 project.godot 与插件根目录，组装不可变 BuildContext；
2. 跨平台检索 Apple SDK 与 Android NDK 安装目录，消除操作系统固定路径硬编码；
3. 在目标目录临时文件上完成符号剥离与代码签名后原子覆盖，流式更新 manifest.sha256。

依赖边界与约束：
- 仅依赖 Python 3.12 标准库，供同目录 build.py 调用；
- 任意外部构建或签名子进程返回非零状态码时立即按原状态码终止。
"""

from collections.abc import Iterator, Mapping, Sequence
from contextlib import suppress
from dataclasses import dataclass
import hashlib
import os
from pathlib import Path
import platform
import shutil
import subprocess
import sys

# 单条构建产物的相对路径与十六进制 SHA-256 摘要二元组。
type ManifestEntry = tuple[str, str]


@dataclass(frozen=True, slots=True, kw_only=True)
class BuildContext:
    """跨平台编译共享的只读路径与构建模式上下文。"""

    addon_dir: Path
    workspace_root: Path
    build_root: Path
    include_tests: bool
    has_ninja: bool

    @property
    def tests_flag(self) -> str:
        """返回控制测试源码参与编译的 CMake 布尔开关字符串。"""
        return "ON" if self.include_tests else "OFF"

    def build_subdir(self, target_key: str) -> Path:
        """返回指定平台目标对应的独立构建缓存目录。"""
        mode = "dev" if self.include_tests else "release"
        return self.build_root / f"{target_key}_{mode}"


def discover_addon_root(script_path: Path) -> Path:
    """从脚本路径逐级向上定位包含 CMakeLists.txt 的插件根目录。"""
    resolved = script_path.resolve()
    for candidate in resolved.parents:
        if (candidate / "CMakeLists.txt").is_file() and (candidate / "godot_cpp_ext.gdextension").is_file():
            return candidate
    return resolved.parents[1]


def discover_workspace_root(start_dir: Path) -> Path:
    """从起始目录逐级向上定位包含 project.godot 的工作区根目录。"""
    for candidate in (start_dir, *start_dir.parents):
        if (candidate / "project.godot").is_file():
            return candidate
    return start_dir.parents[1] if len(start_dir.parents) >= 2 else start_dir


def run_cmd(cmd: Sequence[str | Path], cwd: Path, extra_env: Mapping[str, str] | None = None) -> None:
    """在指定目录执行外部子进程，返回码非零时立即按原状态码退出。"""
    merged_env = os.environ | dict(extra_env) if extra_env else None
    if (code := subprocess.run(cmd, cwd=cwd, env=merged_env, check=False).returncode) != 0:
        sys.exit(code)


def install_binary_atomically(
    src_bin: Path,
    dst_bin: Path,
    cwd: Path,
    *,
    strip_cmd: Sequence[str | Path] = (),
    sign_cmd: Sequence[str | Path] = (),
) -> None:
    """在同目录隐藏临时文件上完成剥离与签名后原子替换目标动态库。"""
    dst_bin.parent.mkdir(parents=True, exist_ok=True)
    staged = dst_bin.parent / f".tmp_{os.getpid()}_{dst_bin.name}"
    try:
        shutil.copy2(src_bin, staged)
        if strip_cmd:
            run_cmd([*strip_cmd, staged], cwd)
        if sign_cmd:
            run_cmd([*sign_cmd, staged], cwd)
        os.replace(staged, dst_bin)
    finally:
        with suppress(OSError):
            staged.unlink(missing_ok=True)


def compute_sha256(file_path: Path) -> str:
    """流式读取二进制文件并计算十六进制 SHA-256 指纹。"""
    with file_path.open("rb") as fh:
        return hashlib.file_digest(fh, "sha256").hexdigest()


def query_xcrun_sdk(sdk_name: str) -> str:
    """在 macOS 宿主上通过 xcrun 查询指定 Apple SDK 根目录路径。"""
    if platform.system() != "Darwin" or shutil.which("xcrun") is None:
        return ""
    res = subprocess.run(["xcrun", "--sdk", sdk_name, "--show-sdk-path"], capture_output=True, text=True, check=False)
    return res.stdout.strip() if res.returncode == 0 else ""


def _ndk_version_key(path: Path) -> tuple[int, ...]:
    """将 NDK 版本目录名拆解为整数元组用于语义化版本排序。"""
    return tuple(int(part) if part.isdigit() else 0 for part in path.name.split("."))


def _iter_ndk_dirs() -> Iterator[Path]:
    """按环境变量与跨平台默认 SDK 位置惰性枚举候选 NDK 版本目录。"""
    home = Path.home()
    env_roots = [Path(raw) for key in ("ANDROID_HOME", "ANDROID_SDK_ROOT") if (raw := os.environ.get(key))]
    default_roots = [home / "Library" / "Android" / "sdk", home / "Android" / "Sdk"]
    if local_app := os.environ.get("LOCALAPPDATA"):
        default_roots.append(Path(local_app) / "Android" / "Sdk")
    for sdk_root in (*env_roots, *default_roots):
        ndk_parent = sdk_root / "ndk"
        if ndk_parent.is_dir():
            yield from (entry for entry in ndk_parent.iterdir() if entry.is_dir())


def locate_android_ndk() -> Path | None:
    """定位宿主已安装的最高版本 Android NDK 目录，未安装时返回 None。"""
    for ndk_key in ("ANDROID_NDK_ROOT", "ANDROID_NDK_HOME"):
        if (raw_ndk := os.environ.get(ndk_key)) and (ndk_dir := Path(raw_ndk)).is_dir():
            return ndk_dir
    return max(_iter_ndk_dirs(), key=_ndk_version_key, default=None)


def merge_manifest(manifest_path: Path, updates: Sequence[ManifestEntry]) -> None:
    """归并已有清单与新增产物指纹，按相对路径字典序写回 manifest.sha256。"""
    raw_lines = manifest_path.read_text(encoding="utf-8").splitlines() if manifest_path.is_file() else ()
    existing = {parts[1]: parts[0] for line in raw_lines if len(parts := line.split()) >= 2}
    existing |= dict(updates)
    content = "".join(f"{dig}  {rel}\n" for rel, dig in sorted(existing.items()))
    manifest_path.parent.mkdir(parents=True, exist_ok=True)
    manifest_path.write_text(content, encoding="utf-8")
