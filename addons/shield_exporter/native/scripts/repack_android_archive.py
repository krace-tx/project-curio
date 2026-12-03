#!/usr/bin/env python3
"""
模块职责: Android APK 与 AAB 加密底包注入、明文资产剥离与零泄漏复检 CLI 入口。

核心流程:
1. 按白名单重写目标归档，仅保留宿主壳与 Android ART 配置，彻底剥离明文项目资产与旧 JAR 签名。
2. 将已通过审计的 .spck 以无压缩 STORE 模式注入 assets/assets.sparsepck 或 base/assets/assets.sparsepck。
3. 调度 lib.android_toolchain 完成页对齐与重签名，并在原子替换前执行零明文资产强门禁复检。

边界与依赖:
- 依赖 lib.android_toolchain 与 lib.process，原生兼容 macOS、Windows 与 Linux。
"""

from __future__ import annotations

import argparse
import shutil
import struct
import sys
import tempfile
import zipfile
from dataclasses import dataclass
from pathlib import Path

from lib.android_toolchain import (
    AndroidSigningSpec,
    align_apk,
    build_java_env,
    resolve_android_sdk,
    sign_aab,
    sign_and_verify_apk,
)
from lib.process import configure_utf8_stdio

## 流式拷贝归档条目的单块字节大小，控制重打包峰值内存占用。
STREAM_CHUNK_BYTES = 64 * 1024

## 视为旧版 JAR v1 签名的 META-INF 后缀集合，重打包时须剥离避免签名前冲突。
LEGACY_SIG_SUFFIXES = (".sf", ".rsa", ".dsa", ".ec")

## 允许在重写后继续保留于 assets/ 目录下的宿主条目相对路径前缀。
ALLOWED_ASSET_PREFIXES = ("dexopt/",)

## 允许在重写后继续保留于 assets/ 目录下的宿主精确文件名集合。
ALLOWED_ASSET_FILES = ("_cl_",)

## 禁止在最终产物 assets/ 中残留的源码、场景与明文包扩展名集合。
FORBIDDEN_ASSET_EXTS = (".gd", ".gdc", ".tscn", ".scn", ".tres", ".res", ".import")

## 禁止在最终产物 assets/ 中残留的项目目录与明文配置前缀集合。
FORBIDDEN_ASSET_PREFIXES = ("src/", ".godot/", "addons/", "project.binary", "project.godot")

## 仅 template_debug 支持且附带参数值的命令行标志，在 release 模板上会触发启动中止。
DEBUG_ONLY_VALUE_FLAGS = ("--remote-debug", "--remote-fs", "--remote-fs-password", "--breakpoints")

## 仅 template_debug 使用的无参数调试开关标志。
DEBUG_ONLY_SWITCH_FLAGS = ("--debug-collisions", "--debug-navigation", "--debug-paths", "--debug-canvas-item-redraw")


@dataclass
class RepackRequest:
    """单次 Android 归档重打包与重签名参数集合。"""

    archive_path: Path
    spck_path: Path
    signing: AndroidSigningSpec


def _assets_prefix_for(archive_path: Path) -> str:
    """返回目标归档内部的资产目录前缀，区分 APK 与 AAB 布局。"""
    return "base/assets/" if archive_path.suffix.lower() == ".aab" else "assets/"


def _is_legacy_signature_entry(entry_name: str) -> bool:
    """判断 ZIP 条目是否属于需要清除的旧版 JAR v1 签名元数据。"""
    if not entry_name.upper().startswith("META-INF/"):
        return False
    tail = entry_name[9:]
    if "/" in tail:
        return False
    lower_tail = tail.lower()
    return lower_tail == "manifest.mf" or lower_tail.endswith(LEGACY_SIG_SUFFIXES)


def _should_keep_entry(entry_name: str, assets_prefix: str) -> bool:
    """按白名单判定原归档条目是否保留，彻底剥离散装项目资产与旧签名。"""
    if _is_legacy_signature_entry(entry_name):
        return False
    if not entry_name.startswith(assets_prefix):
        return True
    rel = entry_name[len(assets_prefix):]
    return rel in ALLOWED_ASSET_FILES or any(rel.startswith(prefix) for prefix in ALLOWED_ASSET_PREFIXES)


def _copy_zip_entry(src_zip: zipfile.ZipFile, dst_zip: zipfile.ZipFile, info: zipfile.ZipInfo) -> None:
    """保持原压缩方式与权限标志流式复制单条 ZIP 记录。"""
    out_info = zipfile.ZipInfo(filename=info.filename, date_time=info.date_time)
    out_info.compress_type = info.compress_type
    out_info.external_attr = info.external_attr
    out_info.create_system = info.create_system
    with src_zip.open(info, "r") as reader, dst_zip.open(out_info, "w") as writer:
        shutil.copyfileobj(reader, writer, STREAM_CHUNK_BYTES)


def _decode_cmdline_blob(raw: bytes) -> list[str] | None:
    """将 Godot Android assets/_cl_ 二进制参数表解码为字符串列表，格式不符返回 None。"""
    if len(raw) < 4:
        return None
    (count,) = struct.unpack_from("<I", raw, 0)
    offset = 4
    items: list[str] = []
    for _ in range(count):
        if offset + 4 > len(raw):
            return None
        (length,) = struct.unpack_from("<I", raw, offset)
        offset += 4
        if offset + length > len(raw):
            return None
        items.append(raw[offset:offset + length].decode("utf-8", errors="strict"))
        offset += length
    return items


def _sanitize_android_cmdline(raw: bytes) -> bytes:
    """剔除 Godot 一键部署注入的调试专用参数，防止无调试符号的发布模板在真机启动中止。"""
    args = _decode_cmdline_blob(raw)
    if args is None:
        return raw
    kept: list[str] = []
    idx = 0
    while idx < len(args):
        flag = args[idx]
        if flag in DEBUG_ONLY_VALUE_FLAGS:
            idx += 2
        elif flag in DEBUG_ONLY_SWITCH_FLAGS:
            idx += 1
        else:
            kept.append(flag)
            idx += 1
    out = bytearray(struct.pack("<I", len(kept)))
    for item in kept:
        encoded = item.encode("utf-8")
        out.extend(struct.pack("<I", len(encoded)))
        out.extend(encoded)
    return bytes(out)


def _write_sanitized_cmdline(src_zip: zipfile.ZipFile, dst_zip: zipfile.ZipFile, info: zipfile.ZipInfo) -> None:
    """清洗并无压缩写入 assets/_cl_ 启动参数文件。"""
    cleaned = _sanitize_android_cmdline(src_zip.read(info))
    out_info = zipfile.ZipInfo(filename=info.filename, date_time=info.date_time)
    out_info.compress_type = zipfile.ZIP_STORED
    out_info.external_attr = info.external_attr
    out_info.create_system = info.create_system
    dst_zip.writestr(out_info, cleaned)


def _rewrite_archive_with_spck(src_archive: Path, spck_path: Path, out_archive: Path, assets_prefix: str) -> tuple[int, int]:
    """重写 APK 或 AAB，剥离全部散装项目资产、清洗调试启动参数并以无压缩模式写入加密底包。"""
    kept_count = 0
    stripped_count = 0
    pack_entry_name = f"{assets_prefix}assets.sparsepck"
    cmdline_entry_name = f"{assets_prefix}_cl_"

    with zipfile.ZipFile(src_archive, "r") as src_zip, zipfile.ZipFile(out_archive, "w") as dst_zip:
        for info in src_zip.infolist():
            if info.is_dir():
                continue
            if info.filename == cmdline_entry_name:
                _write_sanitized_cmdline(src_zip, dst_zip, info)
                kept_count += 1
            elif _should_keep_entry(info.filename, assets_prefix):
                _copy_zip_entry(src_zip, dst_zip, info)
                kept_count += 1
            else:
                stripped_count += 1

        spck_info = zipfile.ZipInfo(filename=pack_entry_name)
        spck_info.compress_type = zipfile.ZIP_STORED
        with spck_path.open("rb") as spck_reader, dst_zip.open(spck_info, "w") as writer:
            shutil.copyfileobj(spck_reader, writer, STREAM_CHUNK_BYTES)

    return kept_count, stripped_count


def _verify_pack_entry(info: zipfile.ZipInfo, expected_size: int) -> None:
    """校验注入后的加密底包条目必须无压缩存储且字节长度与源 .spck 完全一致。"""
    if info.compress_type != zipfile.ZIP_STORED:
        raise RuntimeError(f"Audit failed: '{info.filename}' must be ZIP_STORED, got {info.compress_type}")
    if info.file_size != expected_size:
        raise RuntimeError(f"Audit failed: '{info.filename}' size mismatch: {info.file_size} != {expected_size}")


def _is_forbidden_asset_entry(name: str, assets_prefix: str) -> bool:
    """判定目标归档的资产条目是否包含禁止残留的明文项目路径或源码文件。"""
    if not name.startswith(assets_prefix):
        return False
    rel = name[len(assets_prefix):]
    return any(rel.startswith(p) for p in FORBIDDEN_ASSET_PREFIXES) or rel.lower().endswith(FORBIDDEN_ASSET_EXTS)


def _audit_repacked_archive(archive_path: Path, expected_spck_size: int, assets_prefix: str) -> None:
    """对最终产物执行零明文路径与无压缩底包强门禁复检。"""
    pack_entry = f"{assets_prefix}assets.sparsepck"
    found_pack = False
    leaks: list[str] = []

    with zipfile.ZipFile(archive_path, "r") as zf:
        for info in zf.infolist():
            if info.filename == pack_entry:
                found_pack = True
                _verify_pack_entry(info, expected_spck_size)
            elif _is_forbidden_asset_entry(info.filename, assets_prefix):
                leaks.append(info.filename)

    if not found_pack:
        raise RuntimeError(f"Audit failed: encrypted base pack '{pack_entry}' missing from {archive_path.name}")
    if leaks:
        raise RuntimeError(f"Audit failed: {len(leaks)} plaintext project entries leaked: {', '.join(leaks[:5])}")


def _read_pass_from_args(pass_file: str, raw_pass: str) -> str:
    """优先从一次性口令文件读取签名密码并立即擦除临时文件，避免口令暴露于进程参数表。"""
    if pass_file:
        pf = Path(pass_file)
        if pf.is_file():
            try:
                return pf.read_text(encoding="utf-8").strip()
            finally:
                pf.unlink(missing_ok=True)
    return raw_pass


def repack_android_archive(req: RepackRequest) -> str:
    """执行完整的 Android 归档重写、页对齐、重签、审计与原子替换。"""
    if not req.archive_path.is_file():
        raise RuntimeError(f"Target Android archive missing: {req.archive_path}")
    if not req.spck_path.is_file():
        raise RuntimeError(f"Encrypted base .spck missing: {req.spck_path}")

    is_aab = req.archive_path.suffix.lower() == ".aab"
    assets_prefix = _assets_prefix_for(req.archive_path)
    expected_spck_size = req.spck_path.stat().st_size
    env = build_java_env(req.signing.java_sdk, req.signing.keystore_pass)

    with tempfile.TemporaryDirectory(prefix="shield_android_") as tmp_root:
        tmp_dir = Path(tmp_root)
        rewritten = tmp_dir / f"rewritten{req.archive_path.suffix}"
        kept, stripped = _rewrite_archive_with_spck(req.archive_path, req.spck_path, rewritten, assets_prefix)

        final_stage = rewritten
        if is_aab:
            if req.signing.signed:
                sign_aab(final_stage, req.signing, env)
        else:
            sdk_root = resolve_android_sdk(req.signing.android_sdk)
            aligned = tmp_dir / "aligned.apk"
            align_apk(sdk_root, rewritten, aligned, env)
            if req.signing.signed:
                sign_and_verify_apk(sdk_root, aligned, req.signing, env)
            final_stage = aligned

        _audit_repacked_archive(final_stage, expected_spck_size, assets_prefix)
        shutil.copy2(final_stage, req.archive_path)

    stale_idsig = Path(f"{req.archive_path}.idsig")
    if stale_idsig.is_file():
        stale_idsig.unlink()

    return (
        f"Android archive sealed -> {req.archive_path.name} "
        f"[kept={kept}, stripped={stripped}, spck={expected_spck_size}B, signed={req.signing.signed}]"
    )


def _parse_cli_args(argv: list[str]) -> RepackRequest:
    """解析命令行参数并构造 RepackRequest 参数对象。"""
    parser = argparse.ArgumentParser(description="Repack Godot Android APK/AAB with encrypted Shield .spck.")
    parser.add_argument("--archive", required=True, help="Target .apk or .aab path")
    parser.add_argument("--spck", required=True, help="Audited base .spck path")
    parser.add_argument("--signed", action="store_true", help="Re-sign output archive after repacking")
    parser.add_argument("--android-sdk", default="", help="Android SDK root directory")
    parser.add_argument("--java-sdk", default="", help="JDK home directory")
    parser.add_argument("--keystore", default="", help="Keystore path for signing")
    parser.add_argument("--ks-alias", default="", help="Keystore key alias")
    parser.add_argument("--ks-pass", default="", help="Keystore password")
    parser.add_argument("--ks-pass-file", default="", help="Temporary file containing keystore password")
    ns = parser.parse_args(argv)
    signing = AndroidSigningSpec(
        signed=bool(ns.signed),
        android_sdk=ns.android_sdk,
        java_sdk=ns.java_sdk,
        keystore_path=ns.keystore,
        keystore_alias=ns.ks_alias,
        keystore_pass=_read_pass_from_args(ns.ks_pass_file, ns.ks_pass),
    )
    return RepackRequest(
        archive_path=Path(ns.archive).resolve(),
        spck_path=Path(ns.spck).resolve(),
        signing=signing,
    )


def main(argv: list[str]) -> int:
    """命令行主入口，成功打印密封摘要并返回 0，失败向 stderr 输出原因并返回 1。"""
    configure_utf8_stdio()
    try:
        req = _parse_cli_args(argv)
        print(repack_android_archive(req))
        return 0
    except Exception as exc:
        print(f"[ShieldAndroid] {exc}", file=sys.stderr)
        return 1


if __name__ == "__main__":
    raise SystemExit(main(sys.argv[1:]))
