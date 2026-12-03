#!/usr/bin/env python3
"""
模块职责: Godot 定制 Shield 加密导出模板统一构建主入口，供命令行、Env Sync 与 GitHub Actions CI 共用。

核心能力:
- 解析六端构建参数为强类型请求对象 TemplateBuildRequest。
- 串联主密钥安全解析、shield-cli 编译与多态头生成、验证套件同步重编、官方源码对齐与微补丁应用。
- 分派六端构建策略生成模板产物，写入 shield_template.manifest.json 指纹清单并运行出厂审计。

边界与依赖:
- 仅作流程总控入口，所有重逻辑委托 lib/ 与 lib/platforms/，原生支持 macOS、Windows 与 Linux。
"""

from __future__ import annotations

import argparse
import json
import sys
from collections.abc import Mapping
from dataclasses import dataclass
from pathlib import Path

from lib.cli_toolchain import build_cli_targets, invalidate_targets, resolve_cli_exe, run_codegen, run_defense_audit
from lib.godot_source import align_godot_source, apply_engine_patches, sync_shield_module
from lib.manifest import FingerprintPayload, collect_artifact_hashes, write_manifest
from lib.paths import ShieldPaths, build_runtime_env, resolve_toolchain_root
from lib.platforms.common import PlatformBuildContext
from lib.platforms.registry import dispatch_build_platform
from lib.process import configure_utf8_stdio, run, run_capture, temporary_key_file


@dataclass(frozen=True, slots=True)
class TemplateBuildRequest:
    """定制模板构建命令行请求强类型契约。"""

    godot_src: str
    branch: str
    platform: str
    arch: str
    out: str
    key: str
    policy: str
    jobs: str
    clone: bool
    init_key: bool
    skip_audit: bool
    official_templates_dir: str
    android_sdk: str
    java_sdk: str
    vulkan_sdk: str
    toolchain_root: str

    @classmethod
    def from_cli(cls) -> TemplateBuildRequest:
        """从命令行参数解析不可变构建请求对象。"""
        parser = argparse.ArgumentParser(description="Build custom Godot Shield export templates")
        parser.add_argument("--godot-src", default="")
        parser.add_argument("--branch", default="4.7.1-stable")
        parser.add_argument("--platform", default="macos")
        parser.add_argument("--arch", default="")
        parser.add_argument("--out", default="")
        parser.add_argument("--key", default="")
        parser.add_argument("--policy", default="")
        parser.add_argument("--jobs", default="8")
        parser.add_argument("--clone", action="store_true")
        parser.add_argument("--init-key", action="store_true")
        parser.add_argument("--skip-audit", action="store_true")
        parser.add_argument("--official-templates-dir", default="")
        parser.add_argument("--android-sdk", default="")
        parser.add_argument("--java-sdk", default="")
        parser.add_argument("--vulkan-sdk", default="")
        parser.add_argument("--toolchain-root", default="")
        ns = parser.parse_args()
        return cls(**vars(ns))


def _resolve_or_init_key(
    cli_bin: Path,
    key_file: Path,
    *,
    init_key: bool,
    env: Mapping[str, str],
) -> None:
    if key_file.is_file():
        return
    if not init_key:
        raise SystemExit(
            f"[Error] Shield master key missing: {key_file}. "
            "Provide --key, SHIELD_KEY_FILE, SHIELD_KEY_B64, or pass --init-key for initial bootstrap."
        )
    key_file.parent.mkdir(parents=True, exist_ok=True)
    run([str(cli_bin), "keygen", "--out", str(key_file)], env=env)


def _fetch_fingerprint(
    cli_bin: Path,
    key_file: Path,
    policy_file: Path,
    native_dir: Path,
    env: Mapping[str, str],
) -> FingerprintPayload:
    fp_raw = run_capture(
        [
            str(cli_bin),
            "doctor",
            "--fingerprint-json",
            "--key",
            str(key_file),
            "--policy",
            str(policy_file),
            "--native-dir",
            str(native_dir),
        ],
        env=env,
    )
    return json.loads(fp_raw)


def main() -> int:
    """串联 CLI 编译、多态头生成、引擎补丁构建、清单写盘与出厂验证。"""
    configure_utf8_stdio()
    req = TemplateBuildRequest.from_cli()
    paths = ShieldPaths.discover(Path(__file__))
    env = build_runtime_env()
    toolchain_root = resolve_toolchain_root(req.toolchain_root)

    policy_file = Path(req.policy) if req.policy else paths.policy_file
    out_dir = Path(req.out) if req.out else (paths.templates_base_dir / req.branch)
    godot_src = Path(req.godot_src) if req.godot_src else (Path(toolchain_root) / "godot-src" / req.branch)

    with temporary_key_file(req.key, env, paths.default_key_file) as key_file:
        build_cli_targets(paths, env, targets=("shield-cli",))
        cli_bin = resolve_cli_exe(paths.cli_build_dir, "shield-cli")
        _resolve_or_init_key(cli_bin, key_file, init_key=req.init_key, env=env)

        run_codegen(cli_bin, key_file, policy_file, paths.gen_dir, env)
        # 刷新多态头后失效验证目标对象，避免秒级时间戳相等导致跳过重编
        invalidate_targets(paths, ("shield-demo", "shield-verify"))
        build_cli_targets(paths, env, targets=("shield-demo", "shield-verify"), configure=False)

        align_godot_source(godot_src, req.branch, allow_clone=req.clone, env=env)
        apply_engine_patches(godot_src, paths.patch_dir, env)
        sync_shield_module(paths.module_src_dir, godot_src)

        out_dir.mkdir(parents=True, exist_ok=True)
        ctx = PlatformBuildContext(
            platform=req.platform,
            arch=req.arch,
            branch=req.branch,
            jobs=req.jobs,
            godot_src=godot_src,
            out_dir=out_dir,
            toolchain_root=toolchain_root,
            official_templates_dir=req.official_templates_dir,
            android_sdk=req.android_sdk,
            java_sdk=req.java_sdk,
            vulkan_sdk=req.vulkan_sdk,
            env=env,
        )
        build_res = dispatch_build_platform(ctx)

        fp = _fetch_fingerprint(cli_bin, key_file, policy_file, paths.native_dir, env)
        artifact_hashes = collect_artifact_hashes(out_dir, build_res.outputs)
        manifest_path = write_manifest(out_dir, req.branch, req.platform, fp, artifact_hashes)

        if not req.skip_audit:
            run_defense_audit(cli_bin, paths.cli_build_dir, build_res.audit_bins, env)

        print(f"template build ok platform={req.platform} manifest={manifest_path}", flush=True)
        return 0


if __name__ == "__main__":
    sys.exit(main())
