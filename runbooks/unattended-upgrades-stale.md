# Runbook: UnattendedUpgradesStale

Fired when `apt_package_cache_timestamp_seconds` for a host is > 48h stale —
the unattended-upgrades timer isn't running.

## First checks

1. SSH to the host.
2. `systemctl status apt-daily.timer apt-daily-upgrade.timer` — both active?
3. `systemctl status unattended-upgrades` — last successful run?
4. `journalctl -u unattended-upgrades --since '3 days ago' | tail -40` — look
   for errors (DPKG lock, held packages, network issue).

## Common causes

- Held package blocking the upgrade run (`apt-mark showhold`)
- Full disk — `df -h /var/cache/apt/archives`
- Network transient at upgrade time — usually self-recovers within a day

## Fix

- Resolve the underlying issue, then force a run: `sudo unattended-upgrade -v`
  and `sudo apt update`.
