#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

KINDLE_IP="${KINDLE_IP:-192.168.1.100}"
KINDLE_PORT="${KINDLE_PORT:-2222}"
KINDLE_USER="${KINDLE_USER:-root}"
KINDLE_KEY="${KINDLE_KEY:-$HOME/.ssh/kindlecal_ed25519}"

if [ -f "$SCRIPT_DIR/kindle.env" ]; then
  # shellcheck disable=SC1091
  source "$SCRIPT_DIR/kindle.env"
fi

exec ssh \
  -i "$KINDLE_KEY" \
  -p "$KINDLE_PORT" \
  -o IdentitiesOnly=yes \
  -o ConnectTimeout=8 \
  -o StrictHostKeyChecking=accept-new \
  "$KINDLE_USER@$KINDLE_IP" "$@"
