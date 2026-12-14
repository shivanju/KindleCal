#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"

# Defaults (overridable via scripts/kindle.env)
KINDLE_IP="${KINDLE_IP:-192.168.1.100}"
KINDLE_PORT="${KINDLE_PORT:-2222}"
KINDLE_USER="${KINDLE_USER:-root}"
KINDLE_KEY="${KINDLE_KEY:-$HOME/.ssh/kindlecal_ed25519}"
KINDLE_PLUGIN_DIR="${KINDLE_PLUGIN_DIR:-/mnt/us/koreader/plugins/kindlecal.koplugin}"

if [ -f "$SCRIPT_DIR/kindle.env" ]; then
  # shellcheck disable=SC1091
  source "$SCRIPT_DIR/kindle.env"
fi

SRC_DIR="$ROOT_DIR/kindle-plugin/kindlecal.koplugin"
if [ ! -d "$SRC_DIR" ]; then
  echo "ERROR: Plugin source directory not found: $SRC_DIR" >&2
  exit 1
fi

if [ ! -f "$KINDLE_KEY" ]; then
  echo "ERROR: SSH key not found: $KINDLE_KEY" >&2
  exit 1
fi

SSH_OPTS=(
  -i "$KINDLE_KEY"
  -p "$KINDLE_PORT"
  -o BatchMode=yes
  -o IdentitiesOnly=yes
  -o ConnectTimeout=8
  -o StrictHostKeyChecking=accept-new
)

echo "-> Deploying kindlecal.koplugin to $KINDLE_USER@$KINDLE_IP:$KINDLE_PORT ..."

# COPYFILE_DISABLE=1 prevents macOS from creating ._* AppleDouble files in the tarball,
# which would otherwise break KOReader's plugin scanner.
COPYFILE_DISABLE=1 tar -cf - \
  --exclude='.DS_Store' \
  --exclude='._*' \
  --exclude='.reload_stamp' \
  -C "$SRC_DIR" . \
  | ssh "${SSH_OPTS[@]}" "$KINDLE_USER@$KINDLE_IP" "
    set -e
    mkdir -p '$KINDLE_PLUGIN_DIR'
    find '$KINDLE_PLUGIN_DIR' -name '._*' -delete 2>/dev/null || true
    tar -xf - -C '$KINDLE_PLUGIN_DIR'
    echo '-> Validating Lua syntax with KOReader LuaJIT...'
    for f in '$KINDLE_PLUGIN_DIR'/*.lua; do
      [ -f \"\$f\" ] || continue
      /mnt/us/koreader/luajit -e \"assert(loadfile([[\$f]]))\"
      echo \"   OK: \$(basename \"\$f\")\"
    done
    if [ -f '$KINDLE_PLUGIN_DIR/web/index.html' ]; then
      echo \"   OK: web/index.html\"
    fi
    date +%s > '$KINDLE_PLUGIN_DIR/.reload_stamp'
    echo '-> Triggered .reload_stamp'
  "

echo "Done! Deployed to $KINDLE_PLUGIN_DIR"
