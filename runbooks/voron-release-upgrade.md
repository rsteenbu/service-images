# Runbook: voron Raspberry Pi OS reflash

High-level plan for moving voron off unsupported Pi OS bullseye by
reflashing the SD with a fresh Pi OS image and rebuilding the klipper
stack on top. Fills in as we go — treat this as a skeleton, not a
definitive procedure.

Driver: clear the ~180+ `apt_security_upgrades_installable` figure voron
carries, and get onto a supported Debian base. See
`[[voron-expected-offline]]` for the dashboard carve-out (reachability
yes, apt metrics no).

Why reflash over in-place: Pi Foundation doesn't officially support
in-place major version upgrades of Pi OS; reflash is the supported path
and the SD backup makes it low-risk.

## State going in

- SD backup `.img` lives on the MBA (`/Users/rsteenbu/voron-sd-backup.img`)
  — keep until the upgrade has survived at least one full print.
- voron is Pi OS bullseye, armhf (confirm once by reading `/etc/os-release`
  from the mounted backup; if 32-bit, this reflash is also the chance to
  go 64-bit).
- Target release: Pi OS Bookworm Lite (or trixie-based if released and
  stable).

## Plan

1. **Write the new SD.** Pi Imager → Pi OS Lite (64-bit) → advanced
   options: hostname `voron`, user, ssh key, wifi if used, timezone.
2. **First boot + base patch.** Ssh in, `apt update && apt full-upgrade`,
   reboot.
3. **Host-level setup.** unattended-upgrades for `*-security`, auto-reboot
   window, Alloy or node_exporter textfile collector, log shipping to
   n100d. Pattern lives in the `pi-appliance-maintenance` memory.
4. **Printer stack.** Install KIAUH, then klipper + moonraker + mainsail
   (match what was running before — check the backup if unsure).
5. **klipper-exporter.** Redeploy our fork; see `klipper-exporter/`
   service directory for the pinned SHA and systemd unit.
6. **Restore config from backup.** Loopback-mount `voron-sd-backup.img`
   on the MBA, copy `~/printer_data/config/` (printer.cfg, macros,
   saved_variables) across. Gcode history optional.
7. **MCU firmware.** Build and flash from the new host — toolchain will
   differ from bullseye's, so expect to reflash the board.
8. **Validate.** Mainsail loads, temps read, home-all succeeds, short
   test print runs clean.
9. **Observability close-out.** Confirm:
   - `apt_security_upgrades_installable{hostname="voron"}` drops to
     single digits once `apt_installable.timer` runs.
   - Prometheus scrape of klipper-exporter on voron is green.
   - Fleet Status dashboard shows voron up.
   - Update `[[voron-expected-offline]]`: drop the "~180+" and
     "holding pending SD card backup" lines.
10. **Cleanup.** Keep the SD `.img` on the MBA for one full print cycle,
    then archive or delete.

## Fill-in log

(As each step is done, drop the actual commands/paths/caveats under its
heading below. Iterative — intentionally sparse now.)

### 1. Write the new SD
_Pending._

### 2. First boot + base patch
_Pending._

### 3. Host-level setup
_Pending._

### 4. Printer stack via KIAUH
_Pending._

### 5. klipper-exporter
_Pending._

### 6. Restore config from backup
_Pending._

### 7. MCU firmware
_Pending._

### 8. Validate
_Pending._

### 9. Observability close-out
_Pending._

### 10. Cleanup
_Pending._
