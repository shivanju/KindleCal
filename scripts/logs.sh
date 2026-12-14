#!/usr/bin/env bash
set -euo pipefail

# Stream KindleCal diagnostic/crash logs from the Kindle over SSH.
# Usage:
#   ./scripts/logs.sh          # Show & follow KindleCal's 7-day rolling logs
#   ./scripts/logs.sh --crash  # Filter KOReader's crash.log for KindleCal/errors
#   ./scripts/logs.sh --all    # Follow full KOReader crash.log

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

KINDLE_IP="${KINDLE_IP:-192.168.1.100}"
KINDLE_PORT="${KINDLE_PORT:-2222}"
KINDLE_USER="${KINDLE_USER:-root}"
KINDLE_KEY="${KINDLE_KEY:-$HOME/.ssh/kindlecal_ed25519}"

if [ -f "$SCRIPT_DIR/kindle.env" ]; then
  # shellcheck disable=SC1091
  source "$SCRIPT_DIR/kindle.env"
fi

MODE="rolling"
if [ "${1:-}" = "--all" ]; then
  MODE="all"
elif [ "${1:-}" = "--crash" ]; then
  MODE="crash"
fi

SSH_OPTS=(
  -i "$KINDLE_KEY"
  -p "$KINDLE_PORT"
  -o BatchMode=yes
  -o IdentitiesOnly=yes
  -o ConnectTimeout=8
  -o StrictHostKeyChecking=accept-new
)

if [ "$MODE" = "all" ]; then
  exec ssh "${SSH_OPTS[@]}" "$KINDLE_USER@$KINDLE_IP" "tail -n 80 -f /mnt/us/koreader/crash.log"
elif [ "$MODE" = "crash" ]; then
  exec ssh "${SSH_OPTS[@]}" "$KINDLE_USER@$KINDLE_IP" "tail -n 120 -f /mnt/us/koreader/crash.log | grep --line-buffered -iE 'kindlecal|error|warn|suspend|resume|screensaver'"
else
  exec ssh "${SSH_OPTS[@]}" "$KINDLE_USER@$KINDLE_IP" '
    LOG_DIR="/mnt/us/koreader/settings/kindlecal/logs"
    if [ ! -d "$LOG_DIR" ] || [ -z "$(ls -A "$LOG_DIR"/kindlecal-*.log 2>/dev/null)" ]; then
      echo "No KindleCal rolling logs found yet in $LOG_DIR"
      exit 0
    fi
    echo "=== Available KindleCal rolling logs (max 7 days) ==="
    ls -lh "$LOG_DIR"/kindlecal-*.log
    LATEST="$(ls -1 "$LOG_DIR"/kindlecal-*.log | tail -n 1)"
    echo "=== Following $LATEST ==="
    tail -n 100 -f "$LATEST"
  '
fi
