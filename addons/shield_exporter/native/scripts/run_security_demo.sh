#!/usr/bin/env bash
# Unix 与 Git Bash 转发壳，自动探测可用 Python 解释器并调用全工程攻防演练脚本
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
if command -v python3 >/dev/null 2>&1 && python3 -c "import sys" >/dev/null 2>&1; then
	exec python3 "${SCRIPT_DIR}/run_security_demo.py" "$@"
fi
exec python "${SCRIPT_DIR}/run_security_demo.py" "$@"
