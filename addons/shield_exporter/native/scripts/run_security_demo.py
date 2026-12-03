#!/usr/bin/env python3
"""
模块职责: 跨平台全工程安全盲测、语义投毒对照、#@vm 虚拟机与恶意热更攻防演练入口。

核心能力:
- 在真实工程封包 build/base.spck 上验证容器魔数、明文路径零暴露与真实业务脚本语义投毒效果。
- 构造沙盒工程演练 #@vm 字节码降维、前置状态锁拦截、补丁防回滚、代码覆盖封禁、寄生脚本清零与 symbolicate 还原。
- 在 finally 块强制重生成并重编主密钥对应生成头，防止演示污染本地开发环境。

边界与依赖:
- 纯 Python 标准库替代 Unix xxd/grep/cat，原生支持 Windows MSVC 与 macOS/Linux。
"""

from __future__ import annotations

import sys
from collections.abc import Mapping
from pathlib import Path
from typing import Final

from lib.cli_toolchain import build_cli_targets, invalidate_targets, resolve_cli_exe, run_codegen
from lib.paths import ShieldPaths, build_runtime_env
from lib.process import configure_utf8_stdio, run, safe_rmtree

PREFERRED_SAMPLE_REL: Final[str] = "src/modules/settings/domain/queries/settings_query.gd"

DEMO_COMBAT_SCRIPT: Final[str] = """extends Node

func apply_buff_effect(actor: Node) -> void:
\tactor.set_meta("shield_stack", 5)

#@vm
func compute_boss_damage(atk: int, armor: int) -> int:
\tvar raw: int = atk * 150 - armor * 60
\tif raw < 30: return 30
\treturn (raw ^ 0x5A) + 18

#@vm state=0x69da32f200d90261
func unlock_secret_drop() -> int:
\treturn 999999
"""

DEMO_EVIL_SCENE: Final[str] = """[gd_scene format=3]
[sub_resource type="GDScript" id="1"]
script/source = "func _init(): OS.execute()"
"""


def _pick_sample_script(repo_root: Path) -> Path:
    if (preferred := repo_root / PREFERRED_SAMPLE_REL).is_file():
        return preferred
    src_dir = repo_root / "src"
    if src_dir.is_dir():
        found = next(
            (cand for cand in sorted(src_dir.rglob("*.gd")) if not cand.relative_to(repo_root).as_posix().startswith("src/test/")),
            None,
        )
        if found is not None:
            return found
    raise SystemExit("[Error] No sample .gd script found under src/ for demo.")


def _section_banner(title: str) -> None:
    print("", flush=True)
    print("=" * 60, flush=True)
    print(title, flush=True)
    print("=" * 60, flush=True)


def _run_full_archive_blind_test(
    paths: ShieldPaths,
    cli_bin: Path,
    sample_script: Path,
    env: Mapping[str, str],
) -> Path:
    _section_banner("1. 全工程构建与解包器特征盲测")
    base_spck = paths.repo_root / "build/base.spck"
    map_out = paths.repo_root / "build/shield.map"

    if not paths.default_key_file.is_file():
        paths.default_key_file.parent.mkdir(parents=True, exist_ok=True)
        run([str(cli_bin), "keygen", "--out", str(paths.default_key_file), "--codegen", str(paths.gen_dir)], env=env)

    run(
        [
            str(cli_bin),
            "build",
            "--key",
            str(paths.default_key_file),
            "--in",
            str(paths.repo_root),
            "--out",
            str(base_spck),
            "--gen-dir",
            str(paths.gen_dir),
            "--ignore-file",
            str(paths.repo_root / ".exportignore"),
            "--policy",
            str(paths.policy_file),
            "--lexicons",
            str(paths.lexicon_dir),
            "--map-out",
            str(map_out),
            "--seq",
            "0",
        ],
        env=env,
    )

    invalidate_targets(paths, ("shield-demo",))
    build_cli_targets(paths, env, targets=("shield-demo",), quiet=True, configure=False)
    demo_bin = resolve_cli_exe(paths.cli_build_dir, "shield-demo")

    raw_bytes = base_spck.read_bytes()
    header_hex = raw_bytes[:16].hex()
    gdpc_hits = raw_bytes.count(b"GDPC")
    path_hits = raw_bytes.count(sample_script.name.encode("utf-8"))
    print(f"[二进制魔数前16字节]: {header_hex}", flush=True)
    print(f"[静态扫描结果] GDPC魔数命中={gdpc_hits} 明文脚本路径命中={path_hits}", flush=True)
    return demo_bin


def _show_poison_comparison(
    paths: ShieldPaths,
    demo_bin: Path,
    sample_script: Path,
    env: Mapping[str, str],
) -> None:
    _section_banner("2. 真实业务脚本反 AI 语义投毒前后直观对比")
    rel_posix = sample_script.relative_to(paths.repo_root).as_posix()
    print(f"--- 磁盘原始文件 {rel_posix} ---", flush=True)
    print(sample_script.read_text(encoding="utf-8"), flush=True)
    print("--- 从加密包 build/base.spck 实时白盒解密读出的脚本内容 ---", flush=True)
    run([str(demo_bin), "dump", str(paths.repo_root / "build/base.spck"), f"res://{rel_posix}"], env=env, echo=False)


def _run_vm_and_hotfix_drill(paths: ShieldPaths, cli_bin: Path, env: Mapping[str, str]) -> None:
    _section_banner("3. 私有虚拟机公式抹除、状态链锁、恶意热更拦截与堆栈还原演练")
    demo_work = paths.repo_root / "build/live_demo"
    safe_rmtree(demo_work)
    for sub in ("proj", "p1", "p2", "p3"):
        (demo_work / sub).mkdir(parents=True, exist_ok=True)

    (demo_work / "proj/combat_demo.gd").write_text(DEMO_COMBAT_SCRIPT, encoding="utf-8")
    print("--- 演练原始脚本 ---", flush=True)
    print(DEMO_COMBAT_SCRIPT, end="", flush=True)

    (demo_work / "p1/notice.txt").write_text("legit_hotfix_v1\n", encoding="utf-8")
    (demo_work / "p2/combat_demo.gd").write_text("HACKED_BY_MITM\n", encoding="utf-8")
    (demo_work / "p3/evil_scene.tscn").write_text(DEMO_EVIL_SCENE, encoding="utf-8")

    demo_key = demo_work / "demo.skey"
    demo_base = demo_work / "base.spck"
    demo_map = demo_work / "demo.map"
    run([str(cli_bin), "keygen", "--out", str(demo_key)], env=env, quiet=True)
    run(
        [
            str(cli_bin),
            "build",
            "--key",
            str(demo_key),
            "--in",
            str(demo_work / "proj"),
            "--out",
            str(demo_base),
            "--gen-dir",
            str(paths.gen_dir),
            "--policy",
            str(paths.policy_file),
            "--lexicons",
            str(paths.lexicon_dir),
            "--map-out",
            str(demo_map),
            "--seq",
            "0",
        ],
        env=env,
        quiet=True,
    )

    for idx, folder in ((1, "p1"), (2, "p2"), (3, "p3")):
        run(
            [
                str(cli_bin),
                "pack",
                "--key",
                str(demo_key),
                "--in",
                str(demo_work / folder),
                "--out",
                str(demo_work / f"p{idx}.spck"),
                "--seq",
                str(idx),
            ],
            env=env,
            quiet=True,
        )

    invalidate_targets(paths, ("shield-demo",))
    build_cli_targets(paths, env, targets=("shield-demo",), quiet=True, configure=False)
    demo_bin = resolve_cli_exe(paths.cli_build_dir, "shield-demo")
    run(
        [
            str(demo_bin),
            "drill",
            str(demo_base),
            str(demo_work / "p1.spck"),
            str(demo_work / "p2.spck"),
            str(demo_work / "p3.spck"),
        ],
        env=env,
        echo=False,
    )

    crash_log = demo_work / "base.spck.crash.log"
    print("", flush=True)
    print("--- 捕获的线上混淆崩溃日志 ---", flush=True)
    print(crash_log.read_text(encoding="utf-8"), end="", flush=True)
    print("--- 经 shield-cli symbolicate 一键解密还原后的真实源码定位 ---", flush=True)
    run(
        [
            str(cli_bin),
            "symbolicate",
            "--key",
            str(demo_key),
            "--map",
            str(demo_map),
            "--in",
            str(crash_log),
        ],
        env=env,
        echo=False,
    )


def main() -> int:
    """运行全工程攻防演练并在退出前强制恢复主密钥对应的多态生成头文件。"""
    configure_utf8_stdio()
    paths = ShieldPaths.discover(Path(__file__))
    env = build_runtime_env()
    sample_script = _pick_sample_script(paths.repo_root)

    build_cli_targets(paths, env, targets=("shield-cli",), quiet=True, configure=True)
    cli_bin = resolve_cli_exe(paths.cli_build_dir, "shield-cli")

    try:
        demo_bin = _run_full_archive_blind_test(paths, cli_bin, sample_script, env)
        _show_poison_comparison(paths, demo_bin, sample_script, env)
        _run_vm_and_hotfix_drill(paths, cli_bin, env)
    finally:
        # 演练使用了临时密钥覆写 generated/，退出前必须还原为 build/master.skey 对应头组
        if paths.default_key_file.is_file():
            run_codegen(cli_bin, paths.default_key_file, paths.policy_file, paths.gen_dir, env, quiet=True)
            invalidate_targets(paths, ("shield-demo",))
            build_cli_targets(paths, env, targets=("shield-demo",), quiet=True, configure=False)
    return 0


if __name__ == "__main__":
    sys.exit(main())
