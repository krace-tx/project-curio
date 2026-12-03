#!/usr/bin/env bash
# ==============================================================================
# Cross-platform POSIX Wrapper for Industrial Blender 3D Asset Pipeline Gate
# ==============================================================================
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
exec python3 "$SCRIPT_DIR/run_pipeline_gate.py" "$@"
