#!/usr/bin/env bash
# serve-ready.sh — thin wrapper around serve_ready.py (bash 3.2 chokes on the
# nested quoting the tick logic needs, so the logic lives in Python).
#
#   scripts/serve-ready.sh [--dry-run]
set -euo pipefail
exec python3 "$(dirname "$0")/serve_ready.py" "$@"
