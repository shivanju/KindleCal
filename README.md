# KindleCal

Turn a jailbroken Kindle Paperwhite into a calm, low-power landscape desk calendar and daily task planner—with an on-demand local web portal for quick edits from your phone or laptop.

![KindleCal main desk view on Paperwhite 12th Gen (mock data)](docs/screenshots/main-view.png)

## What It Does

- **Pen-and-paper desk layout:** A 30% static temporal rail (Monday-start month lookup calendar + next 2 weeks of planned events) beside a 70% living task canvas (`Work`, `Personal`, and collapsed `Upcoming` / `Someday` drawers).
- **Freeze-on-sleep battery savings:** Pressing Power blanks the live clock right before deep suspend and leaves your current planner state frozen on e-ink indefinitely with zero display power draw.
- **Kindle as single source of truth:** Everything is stored atomically in one local JSON file on the Kindle (`/mnt/us/koreader/settings/kindlecal/planner.json`). No cloud account, external server, or multi-device sync conflicts.
- **On-demand local web portal (instant 2-way sync):** Off by default to save battery. Toggle `Portal` ON from the header to spin up a local HTTP server (port `8090`) gated by a fresh 6-digit access code and QR code. Edits from your phone refresh the Kindle live, and edits on the Kindle push back to your browser immediately via Server-Sent Events. Auto-stops on sleep.
- **Direct on-Kindle editing:** Tap to strike/unstrike tasks in place (instant undo), archive completed items into a restorable history, tap any calendar date to inspect that day's events (tap `Today` to restore the 2-week view), long-press a calendar date to add an event directly, flip 180°, swap calendar side, or tune task font size and screen brightness from the `⋯` menu.

## Screenshots

*Rendered directly by KOReader on a Kindle Paperwhite 12th Gen (`1696 × 1272`, 300 PPI) using mock data.*

| Quick Controls & Active Portal | Expanded `Upcoming` Drawer |
| :---: | :---: |
| ![Active Portal pill and top-right menu with Task Font and Brightness steppers](docs/screenshots/menu-and-portal.png) | ![Expanded Upcoming drawer with move actions](docs/screenshots/upcoming-drawer.png) |

| Calendar Day Filter (`Today` restores 2-week view) | Landscape Event Entry (clears virtual keyboard) |
| :---: | :---: |
| ![Calendar day filter showing single-day events](docs/screenshots/calendar-day-filter.png) | ![Compact Add Event dialog above KOReader virtual keyboard](docs/screenshots/add-event-keyboard.png) |

## Requirements & Install

- A jailbroken Kindle running [KOReader](https://koreader.rocks/).
  - Built and verified on **Kindle Paperwhite 12th Gen (PW6)**, firmware `5.19.6`, KOReader `v2026.07.1`.
  - Other KOReader-supported e-readers should work, though layout geometry is tuned for `4:3` landscape (`1696 × 1272`, 300 PPI).

### Manual Install

1. Copy [`kindle-plugin/kindlecal.koplugin`](kindle-plugin/kindlecal.koplugin) to `/mnt/us/koreader/plugins/kindlecal.koplugin` on your Kindle.
2. Restart KOReader once so it registers the plugin.
3. Open **Tools → More tools → KindleCal Desk Planner** (or bind `KindleCal Desk Planner` to a gesture in KOReader's Gesture Manager).

## Developing (Human or AI Agent)

If you plan to customize or extend KindleCal—especially with an AI coding agent—start with **[AGENTS.md](AGENTS.md)**. It documents the exact file map, Kindle safety invariants, Wi-Fi SSH dev loop, hardware quirks, and automated on-device test and screenshot verification commands so your agent can replicate this setup cleanly.

### Quick Dev Loop

```bash
# 1. Configure your Kindle's LAN IP and dedicated SSH key (gitignored)
cp scripts/kindle.env.example scripts/kindle.env

# 2. Deploy plugin over Wi-Fi SSH, validate Lua syntax on Kindle LuaJIT, and touch reload stamp
./scripts/deploy.sh

# 3. Follow KindleCal's 7-day rolling diagnostic & crash logs
./scripts/logs.sh

# 4. Pull an on-demand JSON backup or live framebuffer screenshot
./scripts/backup.sh
./scripts/screenshot.sh /tmp/kindle.png 270
```

Once KindleCal is open on the device, **long-press `⋯`** in the header to hot-reload updated Lua files in place without restarting KOReader or dropping SSH.

## Project Documentation

- **[AGENTS.md](AGENTS.md)** — Agent-first engineering handbook, dev setup, invariants, and test commands
- **[docs/PLAN.md](docs/PLAN.md)** — Phased roadmap, exit gates, and Phase 1 retrospective
- **[docs/DECISIONS.md](docs/DECISIONS.md)** — Architecture Decision Records (ADRs)
- **[docs/DEVICE_AUDIT.md](docs/DEVICE_AUDIT.md)** — Verified Paperwhite 12th Gen hardware & KOReader profile
- **[docs/ui-mockups/index.html](docs/ui-mockups/index.html)** — Interactive HTML/CSS UI prototype

## License

[MIT](LICENSE)
