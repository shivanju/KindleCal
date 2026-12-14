# Architecture Decision Records (ADRs)

## ADR-001: KOReader Lua Plugin as Kindle Runtime
- **Status:** Accepted (Phase 0)
- **Context:** On Kindle Paperwhite 12th Gen (firmware `5.19.6`), options for running a custom interactive landscape app are: (a) KOReader Lua plugin, (b) standalone C/Go binary drawing via FBInk + custom touch/keyboard input, or (c) Mesquito/browser web app.
- **Decision:** Build the Kindle UI as a KOReader Lua plugin (`kindlecal.koplugin`).
- **Rationale:**
  - KOReader (`v2026.07.1`) is already installed and running smoothly on the user's device.
  - Provides native Carta 1300 partial & full waveform refreshes, 300 PPI FreeType text rendering, landscape rotation (`Screen:setRotationMode`), touch hit-testing, virtual e-ink keyboard, LuaSocket/HTTP, and a built-in Dropbear SSH server.
  - Eliminates months of low-level C/framebuffer/input/keyboard boilerplate so development focuses directly on planner UX and sync.

## ADR-002: Freeze-on-Sleep via True Deep Suspend + Framebuffer Retention
- **Status:** Accepted — Pending Phase 0 Hardware Verification
- **Context:** A desk calendar needs to hold its point-in-time state indefinitely when turned off while maximizing battery life. Calling `lipc-set-prop com.lab126.powerd preventScreenSaver 1` prevents sleep and drains the battery in days.
- **Decision:** Allow normal hardware deep sleep (power button / suspend) while suppressing KOReader's sleep overlay (`screensaver_type = "disable"`, `screensaver_show_message = false`) and verifying whether Amazon's `com.lab126.blanket` `screensaver` module needs explicit `unload`/`load` management on firmware `5.19.6`.
- **Rationale:** E-ink is bi-stable and uses zero power to hold pixels during true suspend. On wake, `onResume()` reconnects Wi-Fi and triggers sync.

## ADR-003: Decoupled Sync Server + Mobile PWA
- **Status:** Superseded for Phase 1 by ADR-007 (deferred to Phase 2/3 if remote access is needed)
- **Context:** Because the Kindle stays in deep sleep with Wi-Fi off most of the day, a phone cannot push updates directly to the Kindle.
- **Decision:** Place a lightweight REST JSON sync server + SQLite database between a minimalist mobile Web App (PWA) and the Kindle plugin, using `id`, `updated_at`, and `deleted_at` fields for offline-first bidirectional merge.
- **Rationale:** Lets the user capture tasks/events from their phone in seconds anytime (even when the Kindle is asleep) and edit directly on the Kindle offline, merging cleanly on the next sync.

## ADR-004: In-Process Lua Hot-Reload Development Loop
- **Status:** Accepted (Phase 0)
- **Context:** Restarting KOReader terminates Dropbear SSH, forcing manual menu taps on the Kindle after every edit. Also, the PW6 uses USB-C MTP, which is cumbersome on macOS.
- **Decision:** Keep `main.lua` as a minimal persistent wrapper that loads `kc_app.lua` dynamically via `loadfile()` inside `pcall`, paired with a `deploy.sh` script that pushes files over Wi-Fi SSH, validates syntax with `luajit -bl`, and touches `.reload_stamp`.
- **Rationale:** Preserves KOReader and Dropbear SSH across edits, enabling `< 2s` code-to-screen iteration over Wi-Fi.

## ADR-005: Dedicated Ed25519 SSH Key Pair Outside the Repository
- **Status:** Accepted (Phase 0)
- **Context:** Temporary "Login without password" in KOReader SSH exposes root access on the local network.
- **Decision:** Generate a dedicated key pair (`~/.ssh/kindlecal_ed25519`) stored outside the repo, install the public key into `/mnt/us/koreader/settings/SSH/authorized_keys`, and switch KOReader SSH to key-only authentication.
- **Rationale:** Keeps credentials out of version control and eliminates passwordless root access on the LAN.

## ADR-006: Non-Invasive Runtime Guard Against SimpleUI Resume Hijack
- **Status:** Accepted (Phase 0)
- **Context:** During Phase 0 sleep/wake testing, pressing Power froze the screen cleanly with zero Amazon lockscreen or `"Sleeping"` banner, confirming `screensaver_type = "disable"` works natively on Kindle `5.19.6` without unloading `blanket`. However, on wake-up, `SimpleUIPlugin:onResume()` saw `ReaderUI.instance == nil` and called `Patches.showHSAfterResume()` and `Topbar.scheduleRefresh()`, launching SimpleUI's Homescreen over KindleCal.
- **Decision:** While KindleCal is open, temporarily stub `package.loaded["infra/sui_patches"].showHSAfterResume` and `package.loaded["screens/sui_topbar"].scheduleRefresh` in memory, and restore the original functions in `restoreEnvironment()` when KindleCal closes.
- **Rationale:** Coexists cleanly with `simpleui.koplugin` without patching SimpleUI's own files or breaking SimpleUI updates, while keeping KindleCal on screen across sleep/wake cycles.

## ADR-007: Kindle as Single Source of Truth + On-Demand Local Web Portal (Port 8090)
- **Status:** Accepted (Phase 1)
- **Context:** Multi-device sync adds conflict/server complexity before validating daily desk-planner workflows, and keeping an always-on server drains battery.
- **Decision:** Store all data atomically on the Kindle (`planner.json` via `kc_store.lua`) as the single source of truth. Run an event-driven HTTP server (`kc_server.lua` on port `8090`, `UIManager:insertZMQ`) **only when toggled ON** from the Kindle header, protected by a fresh 6-digit code shown on the Kindle (`HttpOnly` cookie session + rate limiting), and auto-stopped on suspend or close.
- **Rationale:** Zero idle battery drain, zero external server dependencies, immediate live e-ink updates from mobile/laptop over home Wi-Fi, and clean on-demand JSON backup via portal or SSH.

## ADR-008: Frozen Concept A (v7) UI & Two-Stage Task Archive Lifecycle
- **Status:** Accepted (Phase 1)
- **Context:** Iterated interactive HTML/CSS mockups (`docs/ui-mockups/index.html`, v1–v7) to balance static reference data (calendar + 2-week events) against living task lists (`Work`, `Personal`, `Upcoming`, `Someday`) on `1696 × 1272` e-ink.
- **Decision:**
  - Use a compact header (`NotoSerif-Bold` date, `Portal` pill with globe icon, bold live clock blanked right before suspend, battery icon + %, frameless `⋯` anchored top-right popover with icons for `Refresh E-Ink`, `Rotate 180°`, `Calendar Side`, `Archive`, `Close`).
  - Split the body full-bleed 30% / 70% (reversible via `Calendar Side`), pairing a smaller-font Monday-start calendar + 2-week planned events rail with larger Work/Personal checklists (`→ Upcoming` full label, crisp vector `+`/`×` icons) and identical collapsed `▸ Upcoming` / `▸ Someday` drawers that collapse when tapping elsewhere on screen.
  - Keep tasks date-independent with a two-stage completion flow: tap strikes/unstrikes in place (instant 1-tap undo); `Archive done` moves finished items into a fast, bounded, paginated `Archive` modal with `↵ Restore` and explicit partial `"ui"` refresh hooks (`onShow`/`onCloseWidget`).
- **Rationale:** Keeps the desk display calm and realistic, prevents stale frozen timestamps during sleep, and gives full history without cluttering daily lists.

## ADR-009: Bidirectional SSE Push & Kindle Visual Snapshot Verification
- **Status:** Accepted (Phase 1)
- **Context:** Initial Phase 1 testing surfaced three issues: (1) `DataStorage:getSettingsDir()` on Kindle returns relative `"./settings"`, causing `ensureParentDir()` to target read-only `/` and fail writes while leaving dirty RAM state; (2) Web Portal updates refreshed the Kindle, but on-Kindle mutations did not push back to an open Web Portal; and (3) relying on KOReader's stock `Button`/`ButtonDialog` caused visual drift from the frozen Concept A (v7) mockup and slow modal open/close without `onShow`/`onCloseWidget` refresh hooks.
- **Decision:**
  - Resolve `planner.json` strictly via `DataStorage:getFullDataDir() .. "/settings/kindlecal/planner.json"` with relative/absolute-safe directory creation and transactional RAM rollback whenever `save()` fails.
  - Add a non-blocking Server-Sent Events endpoint (`GET /api/stream`) inside `kc_server.lua` (`self.server:settimeout(0)`, `EventSource` client in `web/index.html` with draft-input preservation) so mutations on **either** Kindle UI or Web Portal push live in both directions while Kindle storage remains the sole source of truth.
  - Render UI icons and chrome via custom 300-DPI vector `Blitbuffer` widgets (`VectorIcon`, `TapBox`, `OverflowPopover`, `ArchiveModal`) and require automated Kindle rendering (`tests/render_snapshots.lua` + `scripts/screenshot.sh`) and gesture/SSE verification (`tests/test_interactions.lua`, `tests/test_server_sse.lua`) before shipping UI changes.
- **Rationale:** Guarantees pixel-level fidelity to the frozen mockup, instant `< 200ms` modal and bidirectional sync responsiveness, and zero silent data-persistence failures.
