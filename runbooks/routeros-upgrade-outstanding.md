# Runbook: RouterOSUpgradeOutstanding

Fired when `mktxp_routerboard_firmware_upgrade_available == 1` for a device
for 7 days — an upgrade is available and unapplied.

## Decide

- Read the RouterOS changelog for the new version: https://mikrotik.com/download/changelogs
- If it's a feature-only point release, you can defer; silence this alert for
  a specific device via Alertmanager silence UI.
- If it fixes a security advisory (listed as such in the changelog header):
  schedule the upgrade window.

## Upgrade

1. Check current version: alert's `current_firmware` label.
2. Fetch backup first: confirm the matching `mikro-<device>-YYYYMMDD.*` files
   are present in `/home/ftp-files`.
3. SSH in: `/system/package/update/download install` then let the device
   reboot.
4. mkttxp will pick up the new version on the next scrape.

## Don't silence lightly

RouterOS CVEs are usually remote-exploit-able before an upgrade is applied —
treat with the same urgency as a kernel CVE.
