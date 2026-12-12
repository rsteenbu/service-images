# Runbook: HighDiskUsage

Fired when root `/` is > 85% full for 10 min.

## First checks

1. SSH to host.
2. `df -h /` — confirm.
3. `sudo du -sh /var /home /opt /tmp /root 2>/dev/null | sort -h` — where is
   it coming from?
4. Common large consumers on these hosts:
   - n100d: `/var/lib/docker` (prune old images: `docker image prune -a`)
   - rpi-dns01: `/var/log` (rotate; syslog from CAPsMAN can grow)
   - voron: `/home/pi/printer_data/logs` (klipper logs)

## If on n100d

- Prometheus data is on `/ext/prometheus/data` — NOT root. If that fills, add
  a separate HighDiskUsage-ext alert.
- Docker image prune often reclaims 5–20 GB.

## Longer term

- Set up `/var/log` logrotate with aggressive compression if it's logs.
- If Docker-related, consider retention policy on bind-mounted volumes.
