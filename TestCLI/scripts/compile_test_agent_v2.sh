#!/usr/bin/env bash
set -euo pipefail

TARGET="${1:-/Users/najongseong/git_repository/GoStop/TestCLI/agents/test_agent_v2.py}"
CACHE_DIR="${PYTHONPYCACHEPREFIX:-/tmp/python-cache}"

if [[ ! -f "$TARGET" ]]; then
  echo "ERROR: target not found: $TARGET" >&2
  exit 1
fi

PYTHONPYCACHEPREFIX="$CACHE_DIR" python3 -m py_compile "$TARGET"
echo "OK: py_compile passed for $TARGET"
