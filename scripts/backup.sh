#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"

KINDLE_IP="${KINDLE_IP:-192.168.1.100}"
KINDLE_PORT="${KINDLE_PORT:-2222}"
KINDLE_USER="${KINDLE_USER:-root}"
KINDLE_KEY="${KINDLE_KEY:-$HOME/.ssh/kindlecal_ed25519}"

if [ -f "$SCRIPT_DIR/kindle.env" ]; then
  # shellcheck disable=SC1091
  source "$SCRIPT_DIR/kindle.env"
fi

BACKUP_DIR="$ROOT_DIR/backups"
mkdir -p "$BACKUP_DIR"

STAMP="$(date +%Y-%m-%d-%H%M%S)"
OUT_FILE="$BACKUP_DIR/planner-$STAMP.json"
REMOTE_FILE="/mnt/us/koreader/settings/kindlecal/planner.json"

SSH_OPTS=(
  -i "$KINDLE_KEY"
  -p "$KINDLE_PORT"
  -o BatchMode=yes
  -o IdentitiesOnly=yes
  -o ConnectTimeout=8
  -o StrictHostKeyChecking=accept-new
)

echo "-> Pulling $REMOTE_FILE from $KINDLE_USER@$KINDLE_IP:$KINDLE_PORT ..."
if ! ssh "${SSH_OPTS[@]}" "$KINDLE_USER@$KINDLE_IP" "test -f '$REMOTE_FILE' && cat '$REMOTE_FILE'" > "$OUT_FILE"; then
  rm -f "$OUT_FILE"
  echo "ERROR: Could not read $REMOTE_FILE (has KindleCal been opened on the Kindle yet?)." >&2
  exit 1
fi

python3 -m json.tool "$OUT_FILE" > /dev/null
echo "Saved valid JSON backup: $OUT_FILE"
