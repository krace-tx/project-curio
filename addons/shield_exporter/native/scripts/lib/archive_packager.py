"""
模块职责: 苹果端导出模板 ZIP 封装器，完整保留 Unix 可执行权限位与软链接结构。

核心能力:
- 提供 zip_directory_preserve_perms 原子打包能力，防止重新封装模板后丢失 macOS 与 iOS 可执行权限或软链接。
- 提供 package_macos_zip 基于官方应用骨架产出 macos.zip。
- 提供 find_official_ios_zip 与 package_ios_zip_if_available 替换官方 ios.zip 内的静态框架并重打包。

边界与依赖:
- 依赖 lib.process.safe_rmtree 清理临时框架目录，不直接触发编译动作。
"""

from __future__ import annotations

import os
import platform
import shutil
import stat
import tempfile
import zipfile
from pathlib import Path
from typing import Final

from .process import safe_rmtree

__all__: Final[tuple[str, ...]] = (
    "IOS_XCFRAMEWORK_TARGETS",
    "MACOS_TEMPLATE_BINARIES",
    "find_official_ios_zip",
    "package_ios_zip_if_available",
    "package_macos_zip",
    "zip_directory_preserve_perms",
)

MACOS_TEMPLATE_BINARIES: Final[tuple[str, ...]] = (
    "godot_macos_release.universal",
    "godot_macos_debug.universal",
)

IOS_XCFRAMEWORK_TARGETS: Final[tuple[str, ...]] = (
    "libgodot.ios.release.xcframework",
    "libgodot.ios.debug.xcframework",
)


def zip_directory_preserve_perms(root_dir: Path, out_zip: Path) -> None:
    """将目录打包为 ZIP 并写入 Unix 权限模式与符号链接属性，通过临时文件原子替换落盘。"""
    tmp_zip = out_zip.with_suffix(".zip.tmp")
    with zipfile.ZipFile(tmp_zip, "w", compression=zipfile.ZIP_DEFLATED) as zf:
        for item in sorted(root_dir.rglob("*")):
            rel = item.relative_to(root_dir).as_posix()
            if item.is_symlink():
                zi = zipfile.ZipInfo(rel)
                zi.create_system = 3
                zi.external_attr = (stat.S_IFLNK | 0o777) << 16
                zf.writestr(zi, os.readlink(item))
            elif item.is_dir():
                zi = zipfile.ZipInfo(rel.rstrip("/") + "/")
                zi.external_attr = (stat.S_IFDIR | 0o755) << 16
                zf.writestr(zi, b"")
            elif item.is_file():
                mode = item.stat().st_mode
                zi = zipfile.ZipInfo.from_file(item, rel)
                zi.create_system = 3
                zi.external_attr = ((stat.S_IFREG | stat.S_IMODE(mode)) & 0xFFFF) << 16
                with item.open("rb") as rf:
                    zf.writestr(zi, rf.read(), compress_type=zipfile.ZIP_DEFLATED)
    tmp_zip.replace(out_zip)


def package_macos_zip(godot_src: Path, built_bin: Path, out_dir: Path) -> Path:
    """基于官方 macos_template.app 骨架注入定制可执行文件并打包为 macos.zip。"""
    skeleton = godot_src / "misc/dist/macos_template.app"
    if not skeleton.is_dir():
        raise SystemExit(f"[Error] Missing macos_template.app skeleton: {skeleton}")
    with tempfile.TemporaryDirectory(prefix="shield_macos_tpl_") as tmp_dir:
        app_dir = Path(tmp_dir) / "macos_template.app"
        shutil.copytree(skeleton, app_dir)
        macos_dir = app_dir / "Contents/MacOS"
        macos_dir.mkdir(parents=True, exist_ok=True)
        for target_name in MACOS_TEMPLATE_BINARIES:
            dst = macos_dir / target_name
            shutil.copy2(built_bin, dst)
            os.chmod(dst, 0o755)
        out_zip = out_dir / "macos.zip"
        zip_directory_preserve_perms(Path(tmp_dir), out_zip)
    return out_zip


def find_official_ios_zip(explicit_dir: str, branch: str) -> Path | None:
    """按显式目录与各操作系统 Godot 标准模板目录查找官方 ios.zip 骨架包。"""
    tags = (branch, branch.replace("-", "."))
    bases: list[Path] = []
    if explicit_dir:
        bases.append(Path(explicit_dir))

    match platform.system():
        case "Darwin":
            root = Path.home() / "Library/Application Support/Godot/export_templates"
            bases.extend(root / tag for tag in tags)
        case "Windows":
            if appdata := os.environ.get("APPDATA", ""):
                root = Path(appdata) / "Godot/export_templates"
                bases.extend(root / tag for tag in tags)
        case _:
            root = Path.home() / ".local/share/godot/export_templates"
            bases.extend(root / tag for tag in tags)

    return next((cand for base in bases if (cand := base / "ios.zip").is_file()), None)


def package_ios_zip_if_available(official_ios_zip: Path, xcfw_dir: Path, out_dir: Path) -> Path:
    """基于官方 ios.zip 替换内置 libgodot.xcframework 后重打包生成定制 ios.zip。"""
    out_zip = out_dir / "ios.zip"
    with tempfile.TemporaryDirectory(prefix="shield_ios_tpl_") as tmp_dir:
        work = Path(tmp_dir)
        with zipfile.ZipFile(official_ios_zip, "r") as zin:
            for zi in zin.infolist():
                out_path = work / zi.filename
                if zi.is_dir():
                    out_path.mkdir(parents=True, exist_ok=True)
                else:
                    out_path.parent.mkdir(parents=True, exist_ok=True)
                    with zin.open(zi, "r") as src_f, out_path.open("wb") as dst_f:
                        shutil.copyfileobj(src_f, dst_f)
        for target_fw in IOS_XCFRAMEWORK_TARGETS:
            dst_fw = work / target_fw
            safe_rmtree(dst_fw)
            shutil.copytree(xcfw_dir, dst_fw)
        zip_directory_preserve_perms(work, out_zip)
    return out_zip
