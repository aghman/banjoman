#!/usr/bin/env bash
# serve-bead.sh — hand one ready beads work item to a Hermes agent profile.
#
#   scripts/serve-bead.sh <profile> <bead-id> [--print]
#
# Refuses epics, blocked beads, and beads already claimed by another actor.
# Launches a one-shot Hermes session in the background; its transcript lands in
# .build/agent-logs/<bead>.log. The prompt template is scripts/bead-prompt.md.
# The agent claims the bead itself with --actor <profile>, implements it,
# records evidence as a bd comment, and closes only when criteria are met.
set -euo pipefail

PROFILE="${1:-}"
BEAD="${2:-}"
MODE="${3:-}"

if [[ -z "$PROFILE" || -z "$BEAD" ]]; then
  echo "usage: $(basename "$0") <profile> <bead-id> [--print]" >&2
  exit 2
fi

REPO="$(git -C "$(dirname "$0")/.." rev-parse --show-toplevel)"
cd "$REPO"

for bin in bd hermes jq python3; do
  command -v "$bin" >/dev/null || { echo "$bin not on PATH" >&2; exit 1; }
done

json="$(bd show "$BEAD" --json)"
IFS=$'\t' read -r title status assignee itype < <(
  printf '%s' "$json" | jq -r '.[0] | [.title, .status, (.assignee // "-"), .issue_type] | @tsv'
)

if [[ "$itype" == "epic" ]]; then
  echo "refusing: $BEAD is an epic (epics are never dispatchable)" >&2
  exit 3
fi

blocked_ids="$(bd blocked --json | jq -r '.[].id')"
if grep -qxF "$BEAD" <<<"$blocked_ids"; then
  echo "refusing: $BEAD is blocked — check 'bd dep list $BEAD'" >&2
  exit 3
fi

if printf '%s' "$json" | jq -e '.[0].labels // [] | index("needs:hardware")' >/dev/null \
   && [[ "${FORCE:-0}" != "1" ]]; then
  echo "refusing: $BEAD needs real hardware (label needs:hardware); set FORCE=1 to override" >&2
  exit 3
fi

if [[ "$status" == "closed" ]]; then
  echo "refusing: $BEAD is already closed" >&2
  exit 3
fi

if [[ "$status" == "in_progress" && "$assignee" != "-" && "$assignee" != "$PROFILE" ]]; then
  echo "refusing: $BEAD is claimed by $assignee (lease may be live; use bd reclaim if abandoned)" >&2
  exit 3
fi

PROMPT="$(python3 - "$REPO/scripts/bead-prompt.md" "$PROFILE" "$BEAD" "$title" "$REPO" <<'PY'
import sys
template_path, profile, bead, title, repo = sys.argv[1:6]
text = open(template_path, encoding="utf-8").read()
for token, value in (
    ("@PROFILE@", profile),
    ("@BEAD@", bead),
    ("@TITLE@", title),
    ("@REPO@", repo),
):
    text = text.replace(token, value)
sys.stdout.write(text)
PY
)"

if [[ "$MODE" == "--print" ]]; then
  printf '%s\n' "$PROMPT"
  exit 0
fi

LOG_DIR="$REPO/.build/agent-logs"
mkdir -p "$LOG_DIR"
PIDFILE="$LOG_DIR/$PROFILE.pid"

# One live session per profile: bd state alone is not enough (a second launcher
# can read the store between the launch and the agent's claim).
if [[ -f "$PIDFILE" ]]; then
  holder="$(cat "$PIDFILE" 2>/dev/null || true)"
  if [[ -n "$holder" ]] && kill -0 "$holder" 2>/dev/null; then
    echo "refusing: $PROFILE already has a running session (pid $holder)" >&2
    exit 3
  fi
  rm -f "$PIDFILE"
fi

LOG="$LOG_DIR/$BEAD.log"
nohup bash -c 'hermes -p "$1" chat -q "$2" >"$4" 2>&1; rc=$?; rm -f "$3"; exit $rc' \
  _ "$PROFILE" "$PROMPT" "$PIDFILE" "$LOG" >/dev/null 2>&1 &
echo $! > "$PIDFILE"
echo "served $BEAD to $PROFILE (pid $(cat "$PIDFILE"), log $LOG)"
