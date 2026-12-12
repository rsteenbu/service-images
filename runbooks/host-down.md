# Runbook: HostDown

Fired when `up{job="node"} == 0` for 5 min on a host.

## First checks

1. `ping <hostname>` from n100d — is the box reachable at all?
2. SSH in: `ssh <hostname>` — if login works, node_exporter crashed. Check
   `systemctl status prometheus-node-exporter` (Debian) or the launchctl job
   (macmini).
3. If SSH times out: the host is likely offline. For a Pi, check that it is
   powered and that the switch port LED is lit (`mikro-switch01 port map` in
   repo root CLAUDE.md).

## Common causes

- Pi SD card / NVMe failure after long uptime (see "Days since reboot" tile)
- node_exporter crashed after an apt upgrade — restart the service
- Host moved VLANs — Prometheus scrape target IP changed

## Cockpit

- `/d/home-cockpit`, Row 2 host vitals rows will go flat for the host.
