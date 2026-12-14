# Kindle Device Audit (Read-Only)

Captured live via KOReader SSH over local Wi-Fi on a stock Paperwhite 12th Gen running Véra jailbreak.

## Hardware & OS
- **Device:** Kindle Paperwhite 12th Gen (`PaperWhite 6` / `Sangria` / `Bellatrix4`), `deviceId=3199`
- **Kernel / Arch:** `Linux kindle 5.15.41-lab126 #1 SMP PREEMPT ... armv7l GNU/Linux`
- **Firmware:** `Kindle 5.19.6 (~~otaVersion~~)` (`042-juno_1906_sangria_bellatrix4-483216`)
- **Jailbreak / OTA Protection:** Véra jailbreak active; OTA binaries backed off (`/usr/bin/otaupd.bck`, `/usr/bin/otav3.bck`)
- **Storage:** `/` 85% used (`108.3M` free, mounted read-only — **never modify**); `/mnt/us` 8% used (`10.3G` free of `11.5G`)

## Display & Graphics (`fbink -e`)
- **Resolution:** `1272 × 1696` portrait (`1696 × 1272` landscape)
- **Density:** `300 DPI`
- **Pixel Format:** `Y8` (`BPP=8`), `FBID='hwtcon_v2'`, `isMTK=1`, `canHWInvert=1`, `hasEclipseWfm=1`

## Installed Software & Paths
- **Launcher:** KPM (`/var/local/kmc/bin/kpm`), document launcher `/mnt/us/documents/KOReader.sh` (`kpm launch koreader --asap`)
- **KOReader:** `v2026.07.1` at `/mnt/us/koreader`
  - Coexisting notable plugin: `simpleui.koplugin`
  - Bundled binaries: `luajit`, `fbink`, `dropbear`, `scp`, `sftp-server`
  - SSH `authorized_keys`: `/mnt/us/koreader/settings/SSH/authorized_keys`
- **System Tools:** `lipc-get-prop`, `lipc-set-prop`, `lipc-wait-event`, `curl`, `wget`, `sqlite3`, `lua`, `eips`
- **RTC Wakeup:** `/sys/class/rtc/rtc0/wakealarm` exists (usable for Phase 3 scheduled morning refresh)

## Power & Screensaver State (`com.lab126`)
- **`com.lab126.powerd preventScreenSaver`:** `0`
- **`com.lab126.blanket load`:** `screensaver langpicker blankwindow usb` *(no `ad_screensaver` — non-SO device, so KOReader `supportsScreensaver()` is `true`)*
- **KOReader defaults observed:** `screensaver_type = "disable"`, `screensaver_show_message = true`, `auto_suspend_timeout_seconds = 900`
