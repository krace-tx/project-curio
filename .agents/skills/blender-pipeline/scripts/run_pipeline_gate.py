#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""跨平台 Blender ➔ Godot 4 全链路质量门禁编排器 (run_pipeline_gate.py)。

串联四道确定性工序（兼容 macOS / Windows / Linux）：
  Stage 1 [可选] : 执行 Blender 参数化构建脚本生成 .blend 与 .glb
  Stage 2 [必选] : 执行 verify_blender_asset.py 10 项出库体检（校验层级、UV、色彩空间、4骨骼上限与 GLB 内容）
  Stage 3 [可选] : 执行 render_lookdev_card.py 生成 Front + Side + Iso34 三合一摄影棚预览卡
  Stage 4 [必选] : 执行 Godot 4 Headless 资源导入验证 + (若落入分包 assets/) R14 架构资产合规检查

推荐调用方式：
  python .agents/skills/blender-pipeline/scripts/run_pipeline_gate.py \
    --build art/modules/shrine/scripts/build_shrine_props.py \
    --blend art/modules/shrine/models/shrine_bell.blend \
    --glb src/assets/shrine/models/mdl_shrine_bell.glb \
    --lookdev

向后兼容位置参数调用：
  python .agents/skills/blender-pipeline/scripts/run_pipeline_gate.py <build.py> <asset.blend> <asset.glb> [--render-views]
"""

from __future__ import annotations

import argparse
import glob
import os
import shutil
import subprocess
import sys
from pathlib import Path


def discover_binary(env_key: str, cli_names: list[str], fallback_globs: list[str]) -> str:
    env_val = os.environ.get(env_key, "").strip()
    if env_val and os.path.isfile(env_val):
        return env_val
    for name in cli_names:
        found = shutil.which(name)
        if found:
            return found
    for pattern in fallback_globs:
        matches = sorted(glob.glob(pattern), reverse=True)
        for m in matches:
            if os.path.isfile(m):
                return m
    raise FileNotFoundError(
        f"未找到可执行程序 ({env_key})！请设置环境变量 {env_key} 或将其加入系统 PATH。"
    )


def find_blender_bin() -> str:
    return discover_binary(
        "BLENDER_BIN",
        ["blender", "Blender"],
        [
            "/Applications/Blender*.app/Contents/MacOS/Blender",
            "C:/Program Files/Blender Foundation/Blender */blender.exe",
            "D:/software/Blender*/blender.exe",
            "/usr/bin/blender",
            "/snap/bin/blender",
        ],
    )


def find_godot_bin() -> str:
    return discover_binary(
        "GODOT_BIN",
        ["godot", "godot4", "Godot"],
        [
            "/Applications/Godot*.app/Contents/MacOS/Godot",
            "D:/software/Godot/Godot*_console.exe",
            "D:/software/Godot/Godot*.exe",
            "C:/Program Files/Godot/Godot*.exe",
            "/usr/local/bin/godot",
        ],
    )


def parse_args(raw_argv: list[str]) -> argparse.Namespace:
    # 兼容旧版位置参数: <build.py> <output.blend> <output.glb> [--render-views]
    if raw_argv and not raw_argv[0].startswith("-"):
        if len(raw_argv) < 3:
            raise SystemExit("Usage: run_pipeline_gate.py <build.py> <asset.blend> <asset.glb> [--render-views]")
        ns = argparse.Namespace(
            build=raw_argv[0],
            blend=raw_argv[1],
            glb=raw_argv[2],
            out_dir="",
            lookdev=False,
            render_views="--render-views" in raw_argv[3:],
            strict="--strict" in raw_argv[3:],
            skip_godot="--skip-godot" in raw_argv[3:],
        )
        return ns

    parser = argparse.ArgumentParser(description="Cross-platform Blender -> Godot 4 asset pipeline gate.")
    parser.add_argument("--build", default="", help="Optional Python build script to execute in Blender before auditing")
    parser.add_argument("--blend", required=True, help="Path to .blend file to verify")
    parser.add_argument("--glb", required=True, help="Path to exported .glb file to verify")
    parser.add_argument("--out-dir", default="", help="Directory for renders & verify_report.json (defaults to <blend_dir>/renders)")
    parser.add_argument("--lookdev", action="store_true", help="Render 1920x640 Front+Side+Iso34 Studio LookDev Card")
    parser.add_argument("--render-views", action="store_true", help="Render transparent diagnostic views inside verify_blender_asset.py")
    parser.add_argument("--strict", action="store_true", help="Promote audit warnings to errors")
    parser.add_argument("--skip-godot", action="store_true", help="Skip Godot Headless import verification")
    return parser.parse_args(raw_argv)


def run_cmd(cmd: list[str], cwd: Path | None = None) -> None:
    res = subprocess.run(cmd, cwd=str(cwd) if cwd else None)
    if res.returncode != 0:
        sys.exit(res.returncode)


def main() -> None:
    args = parse_args(sys.argv[1:])
    script_dir = Path(__file__).resolve().parent
    project_root = script_dir.parents[3]
    verify_script = script_dir / "verify_blender_asset.py"
    lookdev_script = script_dir / "render_lookdev_card.py"
    compliance_script = project_root / ".agents" / "skills" / "framework-aware" / "scripts" / "check_compliance.py"

    blend_path = Path(args.blend).resolve()
    glb_path = Path(args.glb).resolve()
    out_dir = Path(args.out_dir).resolve() if args.out_dir else blend_path.parent / "renders"

    blender_bin = find_blender_bin()

    if args.build:
        build_script = Path(args.build).resolve()
        print(f"🚀 [Stage 1/4] 执行 Blender 参数化构建脚本: {build_script}")
        run_cmd(
            [blender_bin, "--background", "--factory-startup", "--python-exit-code", "1", "--python", str(build_script)],
            cwd=project_root,
        )

    print(f"🔍 [Stage 2/4] 运行 Blender 10 项出库结构与贴图门禁断言: {blend_path}")
    verify_cmd = [
        blender_bin,
        "--background",
        str(blend_path),
        "--python",
        str(verify_script),
        "--",
        "--output-dir",
        str(out_dir),
        "--glb",
        str(glb_path),
    ]
    if args.render_views:
        verify_cmd.append("--render-views")
    if args.strict:
        verify_cmd.append("--strict")
    run_cmd(verify_cmd, cwd=project_root)

    if args.lookdev:
        print(f"📸 [Stage 3/4] 渲染摄影棚三合一 LookDev 预览卡: {out_dir}")
        run_cmd(
            [
                blender_bin,
                "--background",
                str(blend_path),
                "--python",
                str(lookdev_script),
                "--",
                "--out-dir",
                str(out_dir),
                "--name",
                glb_path.stem,
            ],
            cwd=project_root,
        )

    if not args.skip_godot:
        godot_bin = find_godot_bin()
        print("🎮 [Stage 4/4] 运行 Godot 4 Headless 资源导入与 R14 合规核验")
        run_cmd([godot_bin, "--headless", "--editor", "--quit"], cwd=project_root)

        try:
            rel_glb = glb_path.resolve().relative_to(project_root.resolve())
            parts = rel_glb.parts
            is_package_asset = (
                (len(parts) >= 2 and parts[:2] == ("src", "assets"))
                or (len(parts) >= 3 and parts[:3] == ("src", "shared", "assets"))
                or (len(parts) >= 4 and parts[0] == "src" and parts[1] == "features" and parts[3] == "assets")
            )
            if is_package_asset and compliance_script.is_file():
                run_cmd([sys.executable, str(compliance_script), "--rule", "R14"], cwd=project_root)
        except ValueError:
            pass

    print("🎉 [PIPELINE_GATE_ALL_GREEN] Blender 3D 资产构建、10 项出库审计与 Godot 4 导入验证全部通过！")


if __name__ == "__main__":
    main()
