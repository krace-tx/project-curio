"""
模块职责: Android SDK 工具链定位、页对齐与 APK / AAB 重签名执行器。

核心能力:
- 按入参、环境变量与跨平台默认路径解析 Android SDK 与最高版本 Build-Tools。
- 执行 zipalign 4KB 或 16KB 页对齐，以及 apksigner 与 jarsigner 签名和验签门禁。

边界与依赖:
- 仅依赖 Python 标准库，通过环境变量传递密钥库口令，不向进程参数表暴露敏感口令。
"""

from __future__ import annotations

import os
import re
import shutil
import subprocess
from dataclasses import dataclass
from pathlib import Path
from typing import Iterable

## 启用 16KB 页对齐选项所需的最低 Android Build-Tools 主版本号。
MIN_BUILD_TOOLS_16K_MAJOR = 35


@dataclass
class AndroidSigningSpec:
    """Android 归档签名所需的密钥库与工具链配置快照。"""

    signed: bool
    android_sdk: str
    java_sdk: str
    keystore_path: str
    keystore_alias: str
    keystore_pass: str


def _parse_version_tuple(name: str) -> tuple[int, ...]:
    """将 build-tools 目录名解析为可比较的整型版本元组。"""
    nums = [int(part) for part in re.findall(r"\d+", name)]
    return tuple(nums) if nums else (0,)


def resolve_android_sdk(configured_sdk: str) -> Path:
    """按显式入参、环境变量与各操作系统默认目录顺序定位 Android SDK 根目录。"""
    local_app = os.environ.get("LOCALAPPDATA", "")
    candidates = [
        configured_sdk.strip(),
        os.environ.get("ANDROID_HOME", "").strip(),
        os.environ.get("ANDROID_SDK_ROOT", "").strip(),
        str(Path.home() / "Library/Android/sdk"),
        str(Path(local_app) / "Android/Sdk") if local_app else "",
        str(Path.home() / "Android/Sdk"),
    ]
    for raw in candidates:
        if raw and Path(raw).is_dir():
            return Path(raw)
    raise RuntimeError("Android SDK directory not found; configure export/android/android_sdk_path or ANDROID_HOME.")


def find_build_tool(sdk_root: Path, tool_name: str) -> tuple[Path, int]:
    """在已安装的 build-tools 中选择包含目标工具的最高版本，返回工具路径与主版本号。"""
    bt_root = sdk_root / "build-tools"
    if not bt_root.is_dir():
        raise RuntimeError(f"Android build-tools directory missing: {bt_root}")

    suffixes = (".bat", ".exe", "") if os.name == "nt" else ("",)
    versions = sorted((p for p in bt_root.iterdir() if p.is_dir()), key=lambda p: _parse_version_tuple(p.name), reverse=True)
    for ver_dir in versions:
        major = _parse_version_tuple(ver_dir.name)[0]
        for sfx in suffixes:
            candidate = ver_dir / f"{tool_name}{sfx}"
            if candidate.is_file():
                return candidate, major
    raise RuntimeError(f"Required Android build-tool '{tool_name}' not found under {bt_root}")


def build_java_env(java_sdk: str, keystore_pass: str) -> dict[str, str]:
    """组装注入 JAVA_HOME、PATH 与签名口令环境变量的子进程环境字典。"""
    env = os.environ.copy()
    clean_java = java_sdk.strip()
    if clean_java and Path(clean_java).is_dir():
        env["JAVA_HOME"] = clean_java
        env["PATH"] = f"{Path(clean_java) / 'bin'}{os.pathsep}{env.get('PATH', '')}"
    if keystore_pass:
        env["SHIELD_KS_PASS"] = keystore_pass
    return env


def run_tool_checked(cmd: Iterable[str], env: dict[str, str], label: str) -> str:
    """执行外部工具命令，非零退出时抛出含诊断输出的异常。"""
    proc = subprocess.run(list(cmd), env=env, capture_output=True, text=True, check=False)
    output = (proc.stdout + "\n" + proc.stderr).strip()
    if proc.returncode != 0:
        raise RuntimeError(f"{label} failed, rc={proc.returncode}: {output}")
    return output


def align_apk(sdk_root: Path, in_apk: Path, out_apk: Path, env: dict[str, str]) -> None:
    """对重写后的 APK 执行页对齐，Build-Tools 35 及以上启用 16KB 页对齐。"""
    zipalign, major = find_build_tool(sdk_root, "zipalign")
    align_flags = ["-P", "16", "-f", "4"] if major >= MIN_BUILD_TOOLS_16K_MAJOR else ["-p", "-f", "4"]
    run_tool_checked([str(zipalign), *align_flags, str(in_apk), str(out_apk)], env, "zipalign")


def sign_and_verify_apk(sdk_root: Path, apk_path: Path, spec: AndroidSigningSpec, env: dict[str, str]) -> None:
    """使用 apksigner 重签 APK 并立即执行签名验证门禁。"""
    if not spec.keystore_path or not Path(spec.keystore_path).is_file():
        raise RuntimeError(f"Android keystore file missing: '{spec.keystore_path}'")

    apksigner, _ = find_build_tool(sdk_root, "apksigner")
    sign_cmd = [
        str(apksigner),
        "sign",
        "--ks", spec.keystore_path,
        "--ks-pass", "env:SHIELD_KS_PASS",
        "--v4-signing-enabled", "false",
    ]
    if spec.keystore_alias:
        sign_cmd.extend(["--ks-key-alias", spec.keystore_alias])
    sign_cmd.append(str(apk_path))
    run_tool_checked(sign_cmd, env, "apksigner sign")
    run_tool_checked([str(apksigner), "verify", "--print-certs", str(apk_path)], env, "apksigner verify")


def sign_aab(aab_path: Path, spec: AndroidSigningSpec, env: dict[str, str]) -> None:
    """使用 JDK jarsigner 重签 AAB 归档包。"""
    if not spec.keystore_path or not Path(spec.keystore_path).is_file():
        raise RuntimeError(f"Android keystore file missing for AAB signing: '{spec.keystore_path}'")
    if not spec.keystore_alias:
        raise RuntimeError("Android keystore alias is required for AAB signing.")
    jarsigner = shutil.which("jarsigner", path=env.get("PATH"))
    if not jarsigner:
        raise RuntimeError("jarsigner not found; configure export/android/java_sdk_path or JAVA_HOME.")
    cmd = [
        jarsigner,
        "-sigalg", "SHA256withRSA",
        "-digestalg", "SHA-256",
        "-keystore", spec.keystore_path,
        "-storepass:env", "SHIELD_KS_PASS",
        str(aab_path),
        spec.keystore_alias,
    ]
    run_tool_checked(cmd, env, "jarsigner")
