#!/usr/bin/env bash
set -euo pipefail

# Capture a live PNG screenshot directly from the Kindle /dev/fb0 framebuffer over SSH.
# Usage:
#   ./scripts/screenshot.sh [output.png] [rotate: auto|0|90|180|270]
#
# Notes for Paperwhite 12th Gen (PW6 / Sangria):
#   Native /dev/fb0 is 1272x1696 8-bit grayscale (Y8), stride=1272.
#   KOReader renders landscape CW (rotation_mode=1) rotated 90° in software onto /dev/fb0,
#   or CCW (rotation_mode=3) rotated 270°. Default rotation '270' (or '90') turns landscape
#   buffer right-side-up into 1696x1272 PNG.

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
OUT_PATH="${1:-/tmp/kindle_screenshot.png}"
ROTATE="${2:-270}"

KINDLE_IP="${KINDLE_IP:-192.168.1.100}"
KINDLE_PORT="${KINDLE_PORT:-2222}"
KINDLE_USER="${KINDLE_USER:-root}"
KINDLE_KEY="${KINDLE_KEY:-$HOME/.ssh/kindlecal_ed25519}"

if [ -f "$SCRIPT_DIR/kindle.env" ]; then
  # shellcheck disable=SC1091
  source "$SCRIPT_DIR/kindle.env"
fi

if [ ! -f "$KINDLE_KEY" ]; then
  echo "ERROR: SSH key not found: $KINDLE_KEY" >&2
  exit 1
fi

mkdir -p "$(dirname "$OUT_PATH")"

TMP_GZ="$(mktemp /tmp/kindle_fb0.XXXXXX.gz)"
trap 'rm -f "$TMP_GZ"' EXIT

ssh \
  -i "$KINDLE_KEY" \
  -p "$KINDLE_PORT" \
  -o BatchMode=yes \
  -o IdentitiesOnly=yes \
  -o ConnectTimeout=8 \
  -o StrictHostKeyChecking=accept-new \
  "$KINDLE_USER@$KINDLE_IP" \
  "dd if=/dev/fb0 bs=1272 count=1696 2>/dev/null | gzip -1" > "$TMP_GZ"

python3 - "$TMP_GZ" "$OUT_PATH" "$ROTATE" <<'PY'
import gzip, struct, sys, zlib

gz_path, out_path, rot = sys.argv[1], sys.argv[2], sys.argv[3]
W, H = 1272, 1696

with gzip.open(gz_path, "rb") as f:
    buf = f.read()

expected = W * H
if len(buf) < expected:
    sys.stderr.write(f"ERROR: Short framebuffer read: got {len(buf)} bytes, expected {expected}\n")
    sys.exit(1)
buf = buf[:expected]

if rot == "0":
    out_w, out_h = W, H
    rows = [b"\x00" + buf[y * W:(y + 1) * W] for y in range(H)]
elif rot == "180":
    out_w, out_h = W, H
    rev = buf[::-1]
    rows = [b"\x00" + rev[y * W:(y + 1) * W] for y in range(H)]
elif rot == "90":
    # 90 deg clockwise: new (x', y') = (H-1-y, x) -> out_w = H, out_h = W
    out_w, out_h = H, W
    rows = []
    for y_new in range(out_h):
        # x_old = y_new; y_old goes from H-1 down to 0
        col = buf[y_new::W][::-1]
        rows.append(b"\x00" + col)
elif rot == "270":
    # 270 deg clockwise (90 deg CCW): new (x', y') = (y, W-1-x) -> out_w = H, out_h = W
    out_w, out_h = H, W
    rows = []
    for y_new in range(out_h):
        x_old = W - 1 - y_new
        col = buf[x_old::W]
        rows.append(b"\x00" + col)
else:
    sys.stderr.write(f"ERROR: Invalid rotate value '{rot}' (use 0, 90, 180, 270)\n")
    sys.exit(1)

def png_chunk(tag, data):
    return struct.pack("!I", len(data)) + tag + data + struct.pack("!I", zlib.crc32(tag + data) & 0xFFFFFFFF)

ihdr = struct.pack("!IIBBBBB", out_w, out_h, 8, 0, 0, 0, 0) # 8-bit grayscale
idat = zlib.compress(b"".join(rows), level=6)
png = b"\x89PNG\r\n\x1a\n" + png_chunk(b"IHDR", ihdr) + png_chunk(b"IDAT", idat) + png_chunk(b"IEND", b"")

with open(out_path, "wb") as f:
    f.write(png)

print(f"Saved {out_path} ({out_w}x{out_h}, {len(png)} bytes)")
PY
