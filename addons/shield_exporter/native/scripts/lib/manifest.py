"""
模块职责: 模板产物 SHA-256 指纹采集与 shield_template.manifest.json 增量清单写盘器。

核心能力:
- 流式计算单文件与目录下全部产物的 SHA-256 摘要，自动跳过 .DS_Store。
- 写盘时校验六项核心指纹，一致时合并同批次多平台制品哈希，漂移时自动重置清单避免混入旧批次模板。

边界与依赖:
- 仅依赖 Python 标准库，遵循 shield-cli doctor 定义的清单 schema_version 1 协议。
"""

from __future__ import annotations

import hashlib
import json
from collections.abc import Mapping, Sequence
from pathlib import Path
from typing import Any, Final, TypedDict

__all__: Final[tuple[str, ...]] = (
    "FINGERPRINT_KEYS",
    "FingerprintPayload",
    "HASH_CHUNK_BYTES",
    "MANIFEST_SCHEMA_VERSION",
    "collect_artifact_hashes",
    "sha256_file_raw",
    "write_manifest",
)

HASH_CHUNK_BYTES: Final[int] = 65536
MANIFEST_SCHEMA_VERSION: Final[int] = 1
FINGERPRINT_KEYS: Final[tuple[str, ...]] = (
    "build_id",
    "pubkey_sha256",
    "policy_sha256",
    "patches_sha256",
    "module_sha256",
)


class FingerprintPayload(TypedDict):
    """shield-cli doctor --fingerprint-json 返回的核心六方指纹负载契约。"""

    build_id: str
    pubkey_sha256: str
    policy_sha256: str
    patches_sha256: str
    module_sha256: str
    bridge_class: str


def sha256_file_raw(path: Path) -> str:
    """按固定块大小流式计算单个文件的原始 SHA-256 十六进制摘要。"""
    digest = hashlib.sha256()
    with path.open("rb") as rf:
        while chunk := rf.read(HASH_CHUNK_BYTES):
            digest.update(chunk)
    return digest.hexdigest()


def collect_artifact_hashes(out_dir: Path, items: Sequence[Path]) -> dict[str, str]:
    """递归收集文件或目录产物相对输出根目录的完整 SHA-256 指纹映射表。"""
    hashed: dict[str, str] = {}
    for item in items:
        if item.is_file():
            hashed[item.relative_to(out_dir).as_posix()] = sha256_file_raw(item)
        elif item.is_dir():
            for sub in sorted(item.rglob("*")):
                if sub.is_file() and sub.name != ".DS_Store":
                    hashed[sub.relative_to(out_dir).as_posix()] = sha256_file_raw(sub)
    return hashed


def write_manifest(
    out_dir: Path,
    branch: str,
    platform_name: str,
    fp: Mapping[str, Any],
    artifact_hashes: Mapping[str, str],
) -> Path:
    """写入或增量合并模板清单，仅当六项核心指纹完全一致时保留同批次其他平台制品条目。"""
    manifest_path = out_dir / "shield_template.manifest.json"
    existing_artifacts: dict[str, Any] = {}
    if manifest_path.is_file():
        try:
            old = json.loads(manifest_path.read_text(encoding="utf-8"))
            same_fp = old.get("godot_tag") == branch and all(old.get(k) == fp.get(k) for k in FINGERPRINT_KEYS)
            if same_fp and isinstance(old.get("artifacts"), dict):
                existing_artifacts = dict(old["artifacts"])
        except (OSError, json.JSONDecodeError):
            existing_artifacts = {}

    existing_artifacts[platform_name] = {"files": dict(artifact_hashes)}
    payload = {
        "schema_version": MANIFEST_SCHEMA_VERSION,
        "godot_tag": branch,
        "build_id": fp["build_id"],
        "pubkey_sha256": fp["pubkey_sha256"],
        "policy_sha256": fp["policy_sha256"],
        "patches_sha256": fp["patches_sha256"],
        "module_sha256": fp["module_sha256"],
        "bridge_class": fp["bridge_class"],
        "artifacts": existing_artifacts,
    }
    manifest_path.write_text(json.dumps(payload, indent=2, sort_keys=False) + "\n", encoding="utf-8")
    return manifest_path
