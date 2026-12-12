# Runbook: MikrotikBackupStale

Fired when the newest `/home/ftp-files/<device>-<YYYYMMDD>.(rsc|backup)` file
for a Mikrotik device is > 36h old.

## First checks

1. `sudo ls -la /home/ftp-files/ | grep <device>` — most recent file's mtime.
2. SSH to the device: `ssh admin@<device> '/system/scheduler/print'` — is the
   backup schedule still present and enabled?
3. Device-side logs: `ssh admin@<device> '/log print where topics~"info"'`
   — search for "backup" or "sftp" errors.

## Common causes

- SFTP target (n100d `/home/ftp-files/`) permissions changed — see
  `service-images/sftp/`.
- Device scheduler reset after RouterOS upgrade.
- Device clock drifted and the dated filename regex in the backup exporter
  ([`backup-freshness-exporter/exporter.py`]) is skipping it.
