# AGENTS.md

Operational guide for AI coding agents and contributors working on **KindleCal**. Read this before modifying plugin code, scripts, or tests.

## Repository Map

| Path | Responsibility |
|---|---|
| `kindle-plugin/kindlecal.koplugin/_meta.lua` | KOReader plugin descriptor |
| `kindle-plugin/kindlecal.koplugin/main.lua` | Persistent KOReader menu/dispatcher shell; dynamically loads modules via `loadfile()` for hot-reload |
| `kindle-plugin/kindlecal.koplugin/kc_logger.lua` | Daily rolling crash/event logger (`/mnt/us/koreader/settings/kindlecal/logs/`), 7-day auto-prune, `xpcall` stack-trace capture |
| `kindle-plugin/kindlecal.koplugin/kc_store.lua` | Atomic JSON single-source-of-truth store (`planner.json`), transactional RAM rollback on write error, monotonic revision |
| `kindle-plugin/kindlecal.koplugin/kc_server.lua` | On-demand non-blocking LuaSocket HTTP server (port `8090`), 6-digit code + `HttpOnly` cookie auth, SSE push stream (`/api/stream`) |
| `kindle-plugin/kindlecal.koplugin/kc_app.lua` | Fullscreen `1696×1272` landscape UI, custom vector icons, top-right popover, Archive modal, freeze-on-sleep, SimpleUI resume guard |
| `kindle-plugin/kindlecal.koplugin/web/index.html` | Zero-CDN mobile/laptop web portal with `EventSource` live sync and draft-input preservation |
| `scripts/` | Wi-Fi SSH tooling: `deploy.sh`, `ssh.sh`, `logs.sh`, `backup.sh`, `screenshot.sh`, `kindle.env.example` |
| `tests/` | On-Kindle LuaJIT tests: `test_logger.lua`, `test_store.lua`, `test_server_sse.lua`, `test_interactions.lua`, `render_snapshots.lua` |
| `docs/` | `PLAN.md` (roadmap), `DECISIONS.md` (ADRs), `DEVICE_AUDIT.md`, `ui-mockups/index.html`, `screenshots/` |

## Hard Safety Invariants

1. **Never touch Kindle rootfs (`/`).** Rootfs is mounted read-only; all persistent data, plugins, and logs belong under `/mnt/us/koreader/...`.
2. **Never modify third-party KOReader plugins on disk** (e.g., `simpleui.koplugin`). Keep coexistence hooks strictly runtime-only and restore them in `restoreEnvironment()`.
3. **Always preserve `COPYFILE_DISABLE=1`** in tarballs built on macOS (`scripts/deploy.sh`). AppleDouble `._*` files break KOReader's plugin loader.
4. **Never commit secrets, device identifiers, or user data:** keep `scripts/kindle.env`, SSH keys, `backups/`, and real `planner.json` untracked. Any screenshots committed to `docs/screenshots/` must use mock data and example IPs (`192.168.1.100`).
5. **Never ship UI changes blind.** Render and visually inspect the real KOReader PNG snapshots (`tests/render_snapshots.lua`) or live `/dev/fb0` capture (`scripts/screenshot.sh`) after every UI edit.

## Replicating the Dev Environment

1. **Enable KOReader SSH on the Kindle:**
   - Open KOReader → `Network` → `SSH server` (default port `2222`).
   - Generate a dedicated key pair on your dev machine (`ssh-keygen -t ed25519 -f ~/.ssh/kindlecal_ed25519 -N ""`), append the `.pub` key to `/mnt/us/koreader/settings/SSH/authorized_keys` on the Kindle, then disable passwordless login in KOReader SSH settings.
2. **Create local config (gitignored):**
   ```bash
   cp scripts/kindle.env.example scripts/kindle.env
   # Edit scripts/kindle.env with your Kindle's LAN IP and SSH key path
   ```
3. **Deploy & iterate:**
   - `./scripts/deploy.sh` pushes `kindlecal.koplugin`, validates every `.lua` file with `/mnt/us/koreader/luajit -e "assert(loadfile(...))"`, and updates `.reload_stamp`.
   - Long-press `⋯` in KindleCal's header to hot-reload Lua modules without restarting KOReader or killing Dropbear SSH.
   - Note: SSH traffic does **not** reset KOReader's screen-idle suspend timer (`auto_suspend_timeout_seconds`, typically 15 min). If SSH times out, wake the Kindle screen.

## Verification Workflow

Run local JS check on the host:
```bash
node -e '
const fs = require("fs");
for (const p of ["kindle-plugin/kindlecal.koplugin/web/index.html", "docs/ui-mockups/index.html"]) {
  new Function(fs.readFileSync(p, "utf8").match(/<script>([\s\S]*?)<\/script>/)[1]);
}
console.log("JS_OK");
'
```

Run the full on-Kindle LuaJIT test suite + offscreen UI snapshot renderer (does not disturb the live screen or `/dev/fb0`):
```bash
tar -cf - -C tests test_logger.lua test_store.lua test_server_sse.lua test_interactions.lua render_snapshots.lua \
  | ./scripts/ssh.sh 'mkdir -p /tmp/kc_tests && tar -xf - -C /tmp/kc_tests && cd /mnt/us/koreader \
      && ./luajit /tmp/kc_tests/test_logger.lua \
      && ./luajit /tmp/kc_tests/test_store.lua \
      && ./luajit /tmp/kc_tests/test_server_sse.lua \
      && ./luajit /tmp/kc_tests/test_interactions.lua \
      && ./luajit /tmp/kc_tests/render_snapshots.lua'
```

Inspect rendered PNGs from `/tmp/kc_snaps/` (especially `08_add_event_with_keyboard.png` whenever modifying dialogs, since it renders KOReader's real `MultiInputDialog` and `VirtualKeyboard` without stubs), then clean up `/tmp/kc_tests` and `/tmp/kc_snaps`.

To capture the **live physical screen** when KindleCal is open on the Kindle:
```bash
./scripts/screenshot.sh /tmp/kindle_live.png 270
```

## Kindle & KOReader Technical Gotchas

- **Relative `getSettingsDir()`:** On Kindle, `DataStorage:getSettingsDir()` returns `"./settings"`. Always anchor persistent paths to `DataStorage:getFullDataDir() .. "/settings/kindlecal/..."`.
- **Empty JSON arrays:** KOReader's `rapidjson.encode({})` encodes an empty Lua table as `{}`. Wrap every array field with `rapidjson.array(t)`.
- **DPI & screen geometry (PW6):** Native `/dev/fb0` is `1272×1696` `Y8`; landscape is `1696×1272` (`4:3`) with no accelerometer. KOReader's `Screen:scaleBySize(px)` uses `math.min(w, h) / 600` (`2.12x` on PW6). KOReader's landscape `VirtualKeyboard` is `679px` tall, leaving `593px` above it—keep input dialogs under `~450px` tall.
- **Hardware frontlight:** PW6 uses `0..24` integer steps (`powerd.fl_max = 24`), not `0..100%`. Step directly on the native scale to avoid rounding jumps.
- **Custom modal refresh & hit-testing:** Every `modal = true` overlay must implement `onShow()` and `onCloseWidget()` calling `UIManager:setDirty(..., function() return "ui", rect end)` or opening/closing stalls until an unrelated event repaints the screen. Because `InputContainer:onGesture` runs before child propagation, `onTapOutside` handlers must return `false` when the tap falls inside the card.
- **SimpleUI resume hijack:** `simpleui.koplugin` launches its homescreen on `Resume` when no book is open. `kc_app.lua` stubs `infra/sui_patches.showHSAfterResume` and `screens/sui_topbar.scheduleRefresh` in memory while open and restores them on close (see ADR-006).
- **Lua ternary trap:** Never write `cond and nil or fallback` (when `cond` is true, `nil` is falsy and evaluates to `fallback`). Use explicit `if/else`.
