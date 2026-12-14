# KindleCal Waterfall Development Plan

This document tracks the phased Waterfall roadmap, exit gates, and post-phase review notes for KindleCal.

---

## Phase 0: Prerequisites, Hardware Spike & Fast-Iteration Setup

**Goal:** Eliminate USB-MTP iteration friction, lock down key-only Wi-Fi SSH, verify PW6 landscape rendering (`1696 × 1272`) and true deep-sleep screen freeze before writing application features.

### Scope
- [x] Read-only Kindle audit (`docs/DEVICE_AUDIT.md`)
- [x] Initialize version-controlled repo, living docs, and ADRs (`docs/DECISIONS.md`)
- [x] Generate dedicated SSH key pair (`~/.ssh/kindlecal_ed25519`) and install public key on Kindle
- [x] Create Wi-Fi SSH tooling (`scripts/deploy.sh`, `scripts/logs.sh`, `scripts/ssh.sh`) with LuaJIT syntax validation
- [x] Build & deploy Phase 0 "Hello KindleCal" landscape test plugin (`kindlecal.koplugin`) with in-process hot-reload
- [x] **User Hardware Verification:**
  - Switch KOReader SSH to key-only authentication
  - Confirm `1696 × 1272` landscape orientation & button ergonomics (`Flip 180°`)
  - Press Power to test true sleep-freeze (no Amazon screensaver/banner), then wake and verify `onResume` counter increments

### Exit Gate
One command (`./scripts/deploy.sh`) deploys updated Lua files to the Kindle in `< 3s` without restarting KOReader/SSH, and pressing the power button freezes the planner display cleanly through deep sleep and wake.

### Phase 0 Review / Retrospective *(Completed)*
- **What worked well:** Freeze-on-sleep worked natively on Kindle `5.19.6` PW6 (`screensaver_type = "disable"`, `screensaver_show_message = false`) without needing `com.lab126.blanket` unloading; key-only SSH and `< 2s` hot-reload worked reliably.
- **Hardware / plugin quirks discovered:** `simpleui.koplugin` auto-opened its Homescreen on `Resume` when no document was open; resolved non-invasively via runtime SimpleUI resume guard while KindleCal is open (ADR-006).
- **Adjustments for Phase 1:** Adopted Kindle as single source of truth (`planner.json`) with an on-demand local HTTP Web Portal (`8090`, 6-digit code auth) and froze **Concept A (v7)** UI (ADR-007, ADR-008).

---

## Phase 1: Core Desk Planner MVP *(Frozen Spec)*

**Goal:** A reliable, pen-and-paper daily desk planner usable every day with Kindle as the single source of truth, an on-demand local web portal for mobile/laptop updates, and direct on-Kindle editing.

### Scope
- [x] **Atomic JSON Single Store (`kc_store.lua`):** Stored on Kindle at `/mnt/us/koreader/settings/kindlecal/planner.json` (Work, Personal, Upcoming, Someday, Events, Archive, Prefs) with transactional RAM rollback on write errors + LuaJIT unit tests.
- [x] **On-Demand Local Web Portal (`kc_server.lua` + `web/index.html`):**
  - Off by default (zero battery drain); toggled ON/OFF from Kindle header; auto-stops on suspend/close.
  - Opens Kindle `iptables` port `8090` cleanly; generates random 6-digit access code (`HttpOnly` cookie auth + rate-limiting) + QR code on Kindle.
  - Zero-CDN mobile/laptop web app (`Today`, `Upcoming`, `Someday`, `Events`, `Archive`, guided `Wind-Down`, 1-click `.json` `Backup`) with **bidirectional instant push** (Portal → Kindle live e-ink refresh & Kindle → Portal non-blocking SSE `/api/stream` push).
  - Companion `./scripts/backup.sh` and `./scripts/screenshot.sh` over SSH.
- [x] **Frozen Concept A (v7) Landscape UI (`kc_app.lua`, `1696 × 1272` full-bleed):**
  - Compact header: `NotoSerif-Bold` date, **bold** live clock (hidden cleanly right before suspend), custom battery icon + %, `Portal` toggle pill with vector globe icon, and frameless `⋯` button opening an anchored top-right popover with icons (`Refresh E-Ink`, `Rotate 180°`, `Calendar Side`, `Archive`, `Portal QR & Code`, live `Task Font -/+` 80%–140%, live native `Brightness -/+` 0/24–24/24 with hold ±4, `Close KindleCal`).
  - Reversible 30% temporal rail (`Monday-start` mini month calendar with `<`/`>`/`Today`, tap-date temporary single-day event filter restored by `Today`, hold-date direct Add Event, event dots, and `Planned · Next 2 Weeks` list with solid black Today badge, crisp `+`, and landscape-keyboard-safe compact Event dialog).
  - 70% living task canvas (`Work` & `Personal` with crisp vector `+`/`×`, in-place strike/undo, full `→ Upcoming` labels, conditional `Archive done`, pagination) + identical collapsed bottom `▸ Upcoming` / `▸ Someday` drawers that toggle expand/collapse on their own button tap as well as on tapping outside.
  - Fast, bounded, paginated `Archive` overlay with `↵ Restore`, crisp `×`, and instant partial `"ui"` open/close refresh.
- [x] **7-Day Rolling Crash & Event Logs (`kc_logger.lua` + `scripts/logs.sh`):** Writes daily timestamped logs + `xpcall` stack traces to `/mnt/us/koreader/settings/kindlecal/logs/kindlecal-YYYY-MM-DD.log` and automatically prunes files older than 7 days.
- [x] **Automated Kindle Verification:** `tests/test_logger.lua`, `tests/test_store.lua`, `tests/test_server_sse.lua`, `tests/test_interactions.lua`, and real 1696×1272 KOReader visual snapshots including live landscape `VirtualKeyboard` clearance (`tests/render_snapshots.lua`).

### Exit Gate
Add/toggle/move/archive/restore works directly on Kindle; `Portal` QR/URL + 6-digit code gates mobile & laptop access; mobile edits refresh Kindle live; JSON backup downloads cleanly; pressing Power stops the portal, blanks the clock, and freezes the screen indefinitely through sleep/wake.

### Phase 1 Review / Retrospective *(Completed)*
- **What worked well:**
  - Single-source-of-truth atomic JSON store (`planner.json`) with transactional RAM rollback eliminated sync complexity and silent persistence errors.
  - On-demand local HTTP portal with 6-digit code auth and non-blocking Server-Sent Events (`/api/stream`) delivered instant two-way updates with zero idle battery drain.
  - Custom 300-DPI vector `Blitbuffer` widgets (`VectorIcon`, `TapBox`, `OverflowPopover`, `ArchiveModal`) achieved faithful alignment with the frozen Concept A (v7) mockup and snappy partial `"ui"` refreshes.
  - Offscreen on-Kindle rendering (`tests/render_snapshots.lua` including real `MultiInputDialog` + `VirtualKeyboard`) and automated gesture tests (`tests/test_interactions.lua`) made UI regressions verifiable before touching the physical display.
- **Hardware / KOReader quirks solved:**
  - `DataStorage:getSettingsDir()` returns relative `"./settings"` on Kindle; resolved cleanly via `DataStorage:getFullDataDir()`.
  - KOReader's landscape `VirtualKeyboard` consumes `679px` of `1272px` height; compacting `Add/Edit Event` (`414px`, Title auto-focused first) eliminated occlusion with `179px` spare clearance.
  - PW6 frontlight uses `24` discrete hardware steps (`0..24`); stepping natively (`±1` tap, `±4` hold) eliminated uneven `%` rounding jumps.
  - Added 7-day rolling crash/event logging (`kc_logger.lua`) with `xpcall` stack traces for future diagnostics (~10–15 KB over 7 days).
- **Adjustments for Phase 2:**
  - Evaluate remote/cloud sync only after real daily desk use validates the local workflow.
  - Consider optional per-file byte cap on daily rolling logs, Daily Notes / Scratchpad, recurring tasks/habits, and auto-launch on KOReader start.

---

## Phase 2: Rich Pen-and-Paper Layout & Anywhere Access

**Goal:** Expand paper-planner utility and move sync hosting to anywhere-accessible cloud if Phase 1 used local LAN.

### Scope
- [ ] Cloud deployment of sync server + PWA (if Phase 1 ran on Mac LAN)
- [ ] Mini monthly calendar widget (highlights active dates; tap to jump)
- [ ] "Top 3 Priorities" box + freeform Daily Notes / Scratchpad
- [ ] Unfinished task carry-over from previous days
- [ ] Daily habits / recurring tasks strip
- [ ] Auto-launch KindleCal on KOReader start & optional frontlight auto-off in desk mode

### Exit Gate
Planner is accessible over mobile data from anywhere and delivers a complete daily paper-planner workflow on the desk.

---

## Phase 3: Automation & External Integrations

**Goal:** Zero-touch morning refresh and optional external calendar feeds.

### Scope
- [ ] Scheduled morning auto-wake via `/sys/class/rtc/rtc0/wakealarm` (wake → Wi-Fi sync → clean e-ink refresh → deep sleep)
- [ ] External calendar integration (Google Calendar / ICS feeds alongside manual blocks)
- [ ] Weekly Grid & Monthly Overview views + optional minimal weather strip
