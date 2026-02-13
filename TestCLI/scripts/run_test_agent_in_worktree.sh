#!/usr/bin/env bash
set -euo pipefail

ROOT="$(git rev-parse --show-toplevel)"

MODE="in-process"
ROUNDS=100
POLL_MS=250
STEP_TIMEOUT_MS=12000
SEED_BASE=""
HOST="127.0.0.1"
PORT=8080
WORKTREE_MODE="auto"
WORKTREE_PATH="$ROOT/.worktrees"
WORKTREE_KEEP="on-failure"
STOP_ON_FAILURE="true"
WATCH="false"

while [[ $# -gt 0 ]]; do
  case "$1" in
    --mode)
      MODE="$2"
      shift 2
      ;;
    --rounds)
      ROUNDS="$2"
      shift 2
      ;;
    --poll-ms)
      POLL_MS="$2"
      shift 2
      ;;
    --step-timeout)
      STEP_TIMEOUT_MS="$2"
      shift 2
      ;;
    --seed-base)
      SEED_BASE="$2"
      shift 2
      ;;
    --host)
      HOST="$2"
      shift 2
      ;;
    --port)
      PORT="$2"
      shift 2
      ;;
    --worktree-mode)
      WORKTREE_MODE="$2"
      shift 2
      ;;
    --worktree-path)
      WORKTREE_PATH="$2"
      shift 2
      ;;
    --worktree-keep)
      WORKTREE_KEEP="$2"
      shift 2
      ;;
    --stop-on-failure)
      STOP_ON_FAILURE="$2"
      shift 2
      ;;
    --watch)
      WATCH="$2"
      shift 2
      ;;
    *)
      echo "Unknown argument: $1" >&2
      exit 2
      ;;
  esac
done

if [[ "$WORKTREE_MODE" != "off" && "$WORKTREE_MODE" != "auto" && "$WORKTREE_MODE" != "path" ]]; then
  echo "Invalid --worktree-mode: $WORKTREE_MODE" >&2
  exit 2
fi

if [[ "$WORKTREE_KEEP" != "never" && "$WORKTREE_KEEP" != "on-failure" && "$WORKTREE_KEEP" != "always" ]]; then
  echo "Invalid --worktree-keep: $WORKTREE_KEEP" >&2
  exit 2
fi

if [[ "$WATCH" != "true" && "$WATCH" != "false" ]]; then
  echo "Invalid --watch: $WATCH (expected true|false)" >&2
  exit 2
fi

if [[ "$WORKTREE_MODE" == "off" ]]; then
  ARGS=(
    --mode "$MODE"
    --rounds "$ROUNDS"
    --poll-ms "$POLL_MS"
    --step-timeout "$STEP_TIMEOUT_MS"
    --host "$HOST"
    --port "$PORT"
    --worktree off
    --stop-on-failure "$STOP_ON_FAILURE"
    --watch "$WATCH"
  )
  if [[ -n "$SEED_BASE" ]]; then
    ARGS+=(--seed-base "$SEED_BASE")
  fi
  GOSTOP_WORKTREE_ACTIVE=1 \
  GOSTOP_ARTIFACT_BASE="$ROOT/.artifacts/debug" \
  SWIFTPM_MODULECACHE_OVERRIDE="$ROOT/.build/module-cache" \
  CLANG_MODULE_CACHE_PATH="$ROOT/.build/module-cache" \
  swift run GoStopAgentRunner "${ARGS[@]}"
  exit $?
fi

BASE_COMMIT="$(git -C "$ROOT" rev-parse --verify HEAD)"
RUN_ID="${GOSTOP_RUN_ID:-test-agent-$(date +%Y%m%d%H%M%S)-$$}"

if [[ "$WORKTREE_MODE" == "path" ]]; then
  if [[ "${WORKTREE_PATH:0:1}" != "/" ]]; then
    echo "--worktree-path must be absolute in path mode: $WORKTREE_PATH" >&2
    exit 2
  fi
  WORKTREE_DIR="$WORKTREE_PATH"
else
  mkdir -p "$WORKTREE_PATH"
  WORKTREE_DIR="$WORKTREE_PATH/test-agent-$RUN_ID"
fi

if [[ -e "$WORKTREE_DIR" ]]; then
  echo "Refusing to reuse existing worktree path: $WORKTREE_DIR" >&2
  exit 2
fi

echo "[worktree] adding detached worktree at $WORKTREE_DIR (base=$BASE_COMMIT)"
git -C "$ROOT" worktree add --detach "$WORKTREE_DIR" "$BASE_COMMIT" >/dev/null

echo "[worktree] syncing current workspace snapshot"
rsync -a --delete \
  --exclude ".git" \
  --exclude ".worktrees" \
  --exclude ".build" \
  --exclude ".artifacts" \
  --exclude ".swiftpm" \
  "$ROOT/" "$WORKTREE_DIR/"

STATUS=0
(
  cd "$WORKTREE_DIR"
  rm -rf .build .swiftpm
  ARGS=(
    --mode "$MODE"
    --rounds "$ROUNDS"
    --poll-ms "$POLL_MS"
    --step-timeout "$STEP_TIMEOUT_MS"
    --host "$HOST"
    --port "$PORT"
    --worktree off
    --stop-on-failure "$STOP_ON_FAILURE"
    --watch "$WATCH"
  )
  if [[ -n "$SEED_BASE" ]]; then
    ARGS+=(--seed-base "$SEED_BASE")
  fi

  GOSTOP_WORKTREE_ACTIVE=1 \
  GOSTOP_ARTIFACT_BASE="$ROOT/.artifacts/debug" \
  GOSTOP_RUN_ID="$RUN_ID" \
  SWIFTPM_MODULECACHE_OVERRIDE="$WORKTREE_DIR/.build/module-cache" \
  CLANG_MODULE_CACHE_PATH="$WORKTREE_DIR/.build/module-cache" \
  swift run GoStopAgentRunner "${ARGS[@]}"
) || STATUS=$?

KEEP_WORKTREE=0
case "$WORKTREE_KEEP" in
  always)
    KEEP_WORKTREE=1
    ;;
  on-failure)
    if [[ "$STATUS" -ne 0 ]]; then
      KEEP_WORKTREE=1
    fi
    ;;
  never)
    KEEP_WORKTREE=0
    ;;
esac

if [[ "$KEEP_WORKTREE" -eq 1 ]]; then
  echo "[worktree] kept at $WORKTREE_DIR (status=$STATUS)"
else
  echo "[worktree] removing $WORKTREE_DIR"
  git -C "$ROOT" worktree remove --force "$WORKTREE_DIR" >/dev/null || true
fi

exit "$STATUS"
