#!/usr/bin/env python3
"""
模块职责: 脱离 Godot 编辑器的五方一致性体检离线调度入口。

核心能力:
- 自动检测 C++ 源码时间戳并按需增量重编 shield-cli，支持 --json 静默模式无杂音输出。
- 透传全部 CLI 参数执行 shield-cli doctor，自动补全 --project 工程根目录。

边界与依赖:
- 依赖 lib.cli_toolchain、lib.paths 与 lib.process，原生兼容 macOS、Windows 与 Linux。
"""

from __future__ import annotations

import subprocess
import sys
from pathlib import Path

from lib.cli_toolchain import ensure_cli_up_to_date
from lib.paths import ShieldPaths, build_runtime_env
from lib.process import configure_utf8_stdio


def main() -> int:
    """增量对齐 shield-cli 二进制并透传参数运行五方体检。"""
    configure_utf8_stdio()
    paths = ShieldPaths.discover(Path(__file__))
    env = build_runtime_env()
    cli_bin = ensure_cli_up_to_date(paths, env, target="shield-cli", quiet="--json" in sys.argv)

    forward_args = list(sys.argv[1:])
    if "--project" not in forward_args:
        forward_args.extend(["--project", str(paths.repo_root)])
    proc = subprocess.run([str(cli_bin), "doctor", *forward_args], env=env, check=False)
    return proc.returncode


if __name__ == "__main__":
    sys.exit(main())
